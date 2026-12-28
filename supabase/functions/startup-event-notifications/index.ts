import {createClient} from 'npm:@supabase/supabase-js@2';
import {authenticate,isActiveSuperAdmin} from '../_shared/auth.ts';
import {preflight,isAllowedOrigin,errorResponse,jsonResponse} from '../_shared/http.ts';
function constantTimeEqual(candidate:string,expected:string):boolean{
 if(!candidate||!expected||candidate.length>1024||expected.length>1024)return false;
 let mismatch=candidate.length^expected.length;
 const length=Math.max(candidate.length,expected.length);
 for(let i=0;i<length;i++)mismatch|=(candidate.charCodeAt(i)||0)^(expected.charCodeAt(i)||0);
 return mismatch===0;
}
Deno.serve(async request=>{
 const options=preflight(request);if(options)return options;
 if(request.method!=='POST'||!isAllowedOrigin(request.headers.get('origin')))return errorResponse(request,403,'denied','Request denied');
 try{
 const jobSecret=Deno.env.get('STARTUP_EVENT_JOB_SECRET');
 const jobHeader=request.headers.get('x-event-job-secret');
 if(jobHeader!==null&&(!jobSecret||!constantTimeEqual(jobHeader,jobSecret)))return errorResponse(request,403,'scheduler_denied','Scheduled notification request denied');
 const scheduled=jobHeader!==null;
 if(!scheduled){const context=await authenticate(request);if(!context||!await isActiveSuperAdmin(context))return errorResponse(request,403,'admin_required','Active AAL2 Super Admin required');}
 const client=createClient(Deno.env.get('SUPABASE_URL')!,Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!,{auth:{persistSession:false,autoRefreshToken:false}});
 const prepared=await client.rpc('_startup_notifications_prepare_v1');if(prepared.error)throw prepared.error;
 let sent=0,failed=0;
 // Fail closed: development/default execution never sends real email.
 if(Deno.env.get('STARTUP_EVENT_EMAIL_ENABLED')==='true'){
 const key=Deno.env.get('RESEND_API_KEY');const from=Deno.env.get('STARTUP_EVENT_EMAIL_FROM');
 if(!key||!from)throw new Error('Event email configuration missing');
 const claimed=await client.rpc('_startup_email_claim_v1');if(claimed.error)throw claimed.error;
 for(const item of claimed.data||[]){let success=false;try{
 const response=await fetch('https://api.resend.com/emails',{method:'POST',headers:{Authorization:`Bearer ${key}`,'Content-Type':'application/json','Idempotency-Key':`startup-event/${item.id}/${item.lifecycle_id}`},body:JSON.stringify({from,to:[item.email],subject:'PG Buddy Startup Events',text:item.body+'\n\nOpen PG Buddy → Startup Events → My Registrations for current details. You can change event notification preferences on the Startup Events page.'}),signal:AbortSignal.timeout(15000)});
 success=response.ok;
 }catch{success=false;}
 const completed=await client.rpc('_startup_email_complete_v1',{p_id:item.id,p_token:item.claim_token,p_success:success});if(completed.error)throw completed.error;
 if(success)sent++;else failed++;
 }
 }
 return jsonResponse(request,{prepared:prepared.data,sent,failed});
 }catch{return errorResponse(request,500,'notification_job_failed','Event notifications could not be processed. Check server configuration and delivery status.');}
});
