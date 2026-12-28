import {createClient} from 'npm:@supabase/supabase-js@2';
import {DeleteObjectCommand,GetObjectCommand,PutObjectCommand} from 'npm:@aws-sdk/client-s3@3.1189.0';
import {getSignedUrl} from 'npm:@aws-sdk/s3-request-presigner@3.1189.0';
import {authenticate,isActiveSuperAdmin} from '../_shared/auth.ts';
import {preflight,isAllowedOrigin,jsonResponse,errorResponse,readJson} from '../_shared/http.ts';
import {createR2Clients,detectImage,isMissingObjectError} from '../_shared/r2.ts';

const MAX_UPLOAD_URL_SECONDS=300;
const R2_TIMEOUT_MS=30000;
const CLEANUP_TIMEOUT_MS=8000;
const CLEANUP_BATCH_LIMIT=50;
const CLEANUP_CONCURRENCY=5;

class MediaRequestError extends Error {
 constructor(readonly status:number,readonly code:string,message:string){super(message);}
}

function storage(){
 const accountId=Deno.env.get('R2_ACCOUNT_ID')||'';
 const staging=Deno.env.get('R2_EVENTS_STAGING_BUCKET')||'';
 const approved=Deno.env.get('R2_EVENTS_APPROVED_BUCKET')||'';
 const region=Deno.env.get('R2_REGION')||'auto';
 const endpoint=Deno.env.get('R2_ENDPOINT')||'';
 const accessKeyId=Deno.env.get('R2_EVENTS_ACCESS_KEY_ID')||'';
 const secretAccessKey=Deno.env.get('R2_EVENTS_SECRET_ACCESS_KEY')||'';
 if(!accountId||!staging||!approved||staging===approved||!endpoint||!accessKeyId||!secretAccessKey)throw new Error('Startup event R2 configuration is incomplete');
 return createR2Clients({accountId,stagingBucket:staging,approvedBucket:approved,region,endpoint,publicBaseUrl:'https://unused.invalid',accessKeyId,secretAccessKey});
}

const uuid=(v:unknown)=>typeof v==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(v);

function constantTimeEqual(candidate:string,expected:string):boolean{
 if(!candidate||expected.length<32||candidate.length>1024||expected.length>1024)return false;
 let mismatch=candidate.length^expected.length;
 const length=Math.max(candidate.length,expected.length);
 for(let i=0;i<length;i++)mismatch|=(candidate.charCodeAt(i)||0)^(expected.charCodeAt(i)||0);
 return mismatch===0;
}

function uploadUrlLifetime(expiresAt:unknown,now=Date.now()):number{
 const expiration=typeof expiresAt==='string'?Date.parse(expiresAt):NaN;
 const remaining=expiration-now;
 if(!Number.isFinite(expiration)||remaining<=0)throw new MediaRequestError(410,'upload_expired','Upload reservation expired; choose the file again');
 const lifetime=Math.min(MAX_UPLOAD_URL_SECONDS,Math.floor(remaining/1000));
 if(lifetime<1)throw new MediaRequestError(410,'upload_expired','Upload reservation expires too soon; choose the file again');
 return lifetime;
}

function validLease(row:any,status:string,token:string,minimumRemainingMs=0):boolean{
 return row?.status===status&&row.claim_token===token
  &&typeof row.claim_expires_at==='string'
  &&Date.parse(row.claim_expires_at)>Date.now()+minimumRemainingMs;
}

Deno.serve(async request=>{
 const options=preflight(request);if(options)return options;
 if(request.method!=='POST'||!isAllowedOrigin(request.headers.get('origin')))return errorResponse(request,403,'denied','Request denied');
 try{
 const body=await readJson(request);
 if(!body)return errorResponse(request,400,'invalid_request','Invalid request');

 const schedulerHeader=request.headers.get('x-startup-event-media-cleanup-secret');
 const schedulerSecret=Deno.env.get('STARTUP_EVENT_MEDIA_CLEANUP_SECRET')||'';
 let scheduledCleanup=false;
 if(schedulerHeader!==null){
  if(body.action!=='cleanup'||!constantTimeEqual(schedulerHeader,schedulerSecret)){
   return errorResponse(request,403,'scheduler_denied','Scheduled cleanup request denied');
  }
  scheduledCleanup=true;
 }
 if(scheduledCleanup&&body.action!=='cleanup')return errorResponse(request,403,'scheduler_denied','Scheduled cleanup request denied');

 const context=scheduledCleanup?null:await authenticate(request);
 if(!context&&!scheduledCleanup)return errorResponse(request,401,'authentication_required','Sign in to continue');
 const admin=context?await isActiveSuperAdmin(context):false;
 const serviceClient=context?.serviceClient??createClient(
  Deno.env.get('SUPABASE_URL')||'',
  Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')||'',
  {auth:{persistSession:false,autoRefreshToken:false}}
 );
 const {client,config}=storage();
 const invoke=async(action:string,args:Record<string,unknown>,actor:string|null=context?.user.id??null)=>{
  const {data,error}=await serviceClient.rpc('_startup_media_service_v1',{p_actor:actor,p_action:action,p_args:args});
  if(error)throw new Error(error.message);
  return data;
 };
 const readMedia=async(id:string)=>{
  const {data,error}=await serviceClient.from('startup_event_media')
   .select('status,claim_token,claim_expires_at').eq('id',id).maybeSingle();
  if(error)throw new MediaRequestError(503,'media_state_unavailable','Media state could not be reconciled');
  return data;
 };

 if(body.action==='read'){
  if(!context)return errorResponse(request,401,'authentication_required','Sign in to continue');
  if(!uuid(body.id))throw new MediaRequestError(400,'invalid_media_id','Invalid media ID');
  const {data:m,error}=await context.serviceClient.from('startup_event_media')
   .select('event_id,object_key,status').eq('id',body.id).single();
  if(error||!m||m.status!=='VERIFIED')throw new MediaRequestError(404,'media_unavailable','Media unavailable');
  const visible=await context.userClient.rpc('startup_event_detail_v1',{p_event_id:m.event_id,p_admin:admin});
  if(visible.error)throw new MediaRequestError(404,'event_unavailable','Event unavailable');
  const rate=await context.serviceClient.rpc('_startup_rate_v1',{p_user:context.user.id});
  if(rate.error)throw new MediaRequestError(503,'rate_limit_unavailable','Media request could not be validated');
  return jsonResponse(request,{url:await getSignedUrl(client,new GetObjectCommand({Bucket:config.approvedBucket,Key:m.object_key}),{expiresIn:60}),expiresIn:60});
 }

 if(!scheduledCleanup&&!admin)return errorResponse(request,403,'admin_required','Active AAL2 Super Admin required');

 if(body.action==='upload'){
  const m=await invoke('RESERVE',body);
  const expiresIn=uploadUrlLifetime(m.upload_expires_at);
  const url=await getSignedUrl(client,new PutObjectCommand({Bucket:config.stagingBucket,Key:m.upload_key,ContentType:m.mime}),{expiresIn});
  return jsonResponse(request,{id:m.id,url,expiresAt:m.upload_expires_at});
 }

 if(body.action==='confirm'){
  if(!context)return errorResponse(request,401,'authentication_required','Sign in to continue');
  if(!uuid(body.id))throw new MediaRequestError(400,'invalid_media_id','Invalid media ID');
  const m=await invoke('BEGIN',{id:body.id});
  if(m.status==='VERIFIED')return jsonResponse(request,{id:m.id,status:'VERIFIED'});
  const response=await client.send(new GetObjectCommand({Bucket:config.stagingBucket,Key:m.upload_key}),{abortSignal:AbortSignal.timeout(R2_TIMEOUT_MS)});
  if(!response.Body||response.ContentLength!==m.bytes)throw new Error('Image size mismatch');
  const reader=response.Body.transformToWebStream().getReader();const chunks:Uint8Array[]=[];let length=0;
  try{while(true){const part=await reader.read();if(part.done)break;length+=part.value.length;if(length>5242880||length>m.bytes)throw new Error('Image too large');chunks.push(part.value);}}finally{await reader.cancel();}
  const bytes=new Uint8Array(length);let offset=0;for(const chunk of chunks){bytes.set(chunk,offset);offset+=chunk.length;}
  const image=detectImage(bytes);const digest=Array.from(new Uint8Array(await crypto.subtle.digest('SHA-256',bytes))).map(v=>v.toString(16).padStart(2,'0')).join('');
  if(length!==m.bytes||digest!==m.sha256||!image||image.contentType!==m.mime||image.width>12000||image.height>12000)throw new Error('Image content validation failed');

  const requiredLeaseMs=R2_TIMEOUT_MS+5000;
  if(!validLease(await readMedia(m.id),'FINALIZING',m.claim_token,requiredLeaseMs)){
   throw new MediaRequestError(409,'finalization_claim_lost','Media finalization lease expired; cleanup will reconcile the upload');
  }
  await client.send(new PutObjectCommand({Bucket:config.approvedBucket,Key:m.object_key,Body:bytes,ContentType:m.mime,CacheControl:'private, no-store'}),{abortSignal:AbortSignal.timeout(R2_TIMEOUT_MS)});

  try{
   await invoke('FINISH',{id:m.id,token:m.claim_token});
  }catch{
   let state=await readMedia(m.id);
   if(state?.status!=='VERIFIED'&&validLease(state,'FINALIZING',m.claim_token)){
    try{await invoke('FINISH',{id:m.id,token:m.claim_token});}catch{state=await readMedia(m.id);}
    if(state?.status!=='VERIFIED')state=await readMedia(m.id);
   }
   if(state?.status!=='VERIFIED'){
    const newerClaim=state?.status==='FINALIZING'&&state.claim_token!==m.claim_token
     &&Date.parse(state.claim_expires_at)>Date.now();
    throw new MediaRequestError(newerClaim?409:503,newerClaim?'finalization_claim_lost':'finalization_reconciliation_pending',
     newerClaim?'A newer media finalization claim is active':'Media finalization outcome is pending safe cleanup reconciliation');
   }
  }
  return jsonResponse(request,{id:m.id,status:'VERIFIED'});
 }

 if(body.action==='remove'){
  if(!context)return errorResponse(request,401,'authentication_required','Sign in to continue');
  if(!uuid(body.id))throw new MediaRequestError(400,'invalid_media_id','Invalid media ID');
  await invoke('REMOVE',{id:body.id});return jsonResponse(request,{removed:true});
 }

 if(body.action==='cleanup'){
  if(!scheduledCleanup&&body.confirm!=='CLEANUP_EVENT_MEDIA')throw new MediaRequestError(400,'cleanup_confirmation_required','Explicit cleanup confirmation required');
  const rows=await invoke('CLEANUP',{},null);
  if(!Array.isArray(rows)||rows.length>CLEANUP_BATCH_LIMIT)throw new MediaRequestError(503,'cleanup_batch_invalid','Cleanup batch exceeded its safe limit');
  let cleaned=0,failed=0;
  let nextIndex=0;
  const cleanOne=async(m:any)=>{
   try{
    if(!uuid(m.id)||!uuid(m.claim_token)||!['CLEANING','VERIFIED'].includes(m.status))throw new Error('Invalid cleanup lease');
    const expectedStatus=m.status;
    const assertLease=async()=>{
     const current=await readMedia(m.id);
     if(!validLease(current,expectedStatus,m.claim_token,CLEANUP_TIMEOUT_MS+5000))throw new Error('Cleanup lease lost');
    };
    const deleteIfPresent=async(bucket:string,key:string)=>{
     try{await client.send(new DeleteObjectCommand({Bucket:bucket,Key:key}),{abortSignal:AbortSignal.timeout(CLEANUP_TIMEOUT_MS)});}
     catch(error){if(!isMissingObjectError(error))throw error;}
    };
    await assertLease();
    await deleteIfPresent(config.stagingBucket,m.upload_key);
    if(expectedStatus!=='VERIFIED'){
     await assertLease();
     await deleteIfPresent(config.approvedBucket,m.object_key);
    }
    await assertLease();
    await invoke('CLEANED',{id:m.id,token:m.claim_token},null);
    cleaned++;
   }catch(error){
    failed++;
    console.error('Startup event media cleanup item failed',m?.id,error);
   }
  };
  const workers=Array.from({length:Math.min(CLEANUP_CONCURRENCY,rows.length)},async()=>{
   while(nextIndex<rows.length){const index=nextIndex++;await cleanOne(rows[index]);}
  });
  await Promise.all(workers);
  return jsonResponse(request,{cleaned,failed},failed?503:200);
 }

 throw new MediaRequestError(400,'unsupported_action','Unsupported action');
 }catch(error){
  if(error instanceof MediaRequestError)return errorResponse(request,error.status,error.code,error.message);
  return errorResponse(request,400,'event_media_failed',error instanceof Error?error.message:'Media request failed');
 }
});
