import React,{useEffect,useRef,useState} from 'react';
import {eventApi} from './eventApi';
import {edge,readMedia,type EventMediaItem} from './EventMedia';

const photoKinds=new Set(['BANNER','GALLERY']);
const activeStatuses=new Set(['PENDING','FINALIZING','VERIFIED']);
const acceptedTypes=new Set(['image/jpeg','image/png','image/webp']);

type UploadStatus='selected'|'uploading'|'verifying'|'completed'|'failed';
interface UploadItem{
 id:string;
 file:File;
 status:UploadStatus;
 progress:number;
 error?:string;
 mediaId?:string;
 replaceMediaId?:string;
}

function activePhotos(items:EventMediaItem[]){
 return items.filter(item=>photoKinds.has(item.kind)&&activeStatuses.has(item.status));
}

function photoError(error:unknown){
 return error instanceof Error?error.message:'Event photo operation failed.';
}

async function sha256(file:File){
 const buffer=await file.arrayBuffer();
 const digest=await crypto.subtle.digest('SHA-256',buffer);
 return Array.from(new Uint8Array(digest)).map(value=>value.toString(16).padStart(2,'0')).join('');
}

function UploadPreview({file}:{file:File}){
 const [url,setUrl]=useState('');
 useEffect(()=>{const value=URL.createObjectURL(file);setUrl(value);return()=>URL.revokeObjectURL(value);},[file]);
 return <img src={url} alt=""/>;
}

function putFile(url:string,file:File,onProgress:(value:number)=>void){
 return new Promise<void>((resolve,reject)=>{
  const request=new XMLHttpRequest();
  request.open('PUT',url);
  request.setRequestHeader('Content-Type',file.type);
  request.upload.onprogress=event=>{
   if(event.lengthComputable)onProgress(Math.round(event.loaded/event.total*100));
  };
  request.onload=()=>request.status>=200&&request.status<300?resolve():reject(new Error(`Image upload failed (${request.status}).`));
  request.onerror=()=>reject(new Error('Image upload failed. Check your connection and retry.'));
  request.onabort=()=>reject(new Error('Image upload was cancelled.'));
  request.send(file);
 });
}

export function EventPhotoManager({eventId,onEnsureEvent}:{eventId?:string;onEnsureEvent?:()=>Promise<string>}){
 const [items,setItems]=useState<EventMediaItem[]>([]);
 const [urls,setUrls]=useState<Record<string,string>>({});
 const [queue,setQueue]=useState<UploadItem[]>([]);
 const [error,setError]=useState('');
 const [busy,setBusy]=useState(false);
 const [refresh,setRefresh]=useState(0);
 const [replaceTarget,setReplaceTarget]=useState<string|null>(null);
 const fileInput=useRef<HTMLInputElement>(null);
 const cameraInput=useRef<HTMLInputElement>(null);
 const replaceInput=useRef<HTMLInputElement>(null);
 const busyRef=useRef(false);
 const eventIdRef=useRef(eventId);
 const photos=activePhotos(items);
 const photoCount=photos.length;
 const replacementItems=items.filter(item=>item.kind==='REPLACEMENT'&&item.status!=='REMOVED'&&item.status!=='DELETED');

 useEffect(()=>{
  let live=true;
  if(eventId)eventIdRef.current=eventId;
  if(!eventId){setItems([]);setUrls({});return()=>{live=false;};}
  setError('');
  void eventApi.mediaList(eventId,true).then(async records=>{
   const visible=records.filter(item=>photoKinds.has(item.kind)||item.kind==='REPLACEMENT');
   const ready=visible.filter(item=>item.status==='VERIFIED');
   const previews=await Promise.all(ready.map(async item=>{
    try{return [item.id,await readMedia(item.id)] as const;}
    catch{return [item.id,''] as const;}
   }));
   if(live){setItems(visible);setUrls(Object.fromEntries(previews));}
  }).catch(reason=>{if(live)setError(photoError(reason));});
  return()=>{live=false;};
 },[eventId,refresh]);

 function updateQueue(id:string,patch:Partial<UploadItem>){
  setQueue(current=>current.map(item=>item.id===id?{...item,...patch}:item));
 }

 async function refreshList(id:string){
  setRefresh(value=>value+1);
  const records=await eventApi.mediaList(id,true);
  const visible=records.filter(item=>photoKinds.has(item.kind)||item.kind==='REPLACEMENT');
  const previews=await Promise.all(visible.filter(item=>item.status==='VERIFIED').map(async item=>{
   try{return [item.id,await readMedia(item.id)] as const;}
   catch{return [item.id,''] as const;}
  }));
  setItems(visible);
  setUrls(Object.fromEntries(previews));
 }

 async function processItem(item:UploadItem){
  let currentEventId=eventId||eventIdRef.current;
  let mediaId=item.mediaId;
  try{
   if(!currentEventId){
    if(!onEnsureEvent)throw new Error('Save the event draft before adding photos.');
    currentEventId=await onEnsureEvent();
    eventIdRef.current=currentEventId;
   }
   if(!currentEventId)throw new Error('Save the event draft before adding photos.');

   if(mediaId&&item.replaceMediaId){
    const records=await eventApi.mediaList(currentEventId,true);
    if(records.some(record=>record.id===mediaId&&record.status==='VERIFIED')){
     await eventApi.replacePhoto(currentEventId,mediaId,item.replaceMediaId);
     updateQueue(item.id,{status:'completed',progress:100,error:undefined});
     await refreshList(currentEventId);
     return;
    }
    await edge({action:'remove',id:mediaId});
    mediaId=undefined;
   }else if(mediaId){
    const records=await eventApi.mediaList(currentEventId,true);
    if(records.some(record=>record.id===mediaId&&record.status==='VERIFIED')){
     updateQueue(item.id,{status:'completed',progress:100,error:undefined});
     await refreshList(currentEventId);
     return;
    }
    await edge({action:'remove',id:mediaId});
    mediaId=undefined;
   }

   updateQueue(item.id,{status:'uploading',progress:0,error:undefined,mediaId:undefined});
   const records=await eventApi.mediaList(currentEventId,true);
   const kind=item.replaceMediaId?'REPLACEMENT':activePhotos(records).length===0?'BANNER':'GALLERY';
   const hash=await sha256(item.file);
   const reserved=await edge({
    action:'upload',
    event_id:currentEventId,
    request_key:crypto.randomUUID(),
    kind,
    caption:'',
    mime:item.file.type,
    bytes:item.file.size,
    sha256:hash,
   });
   if(typeof reserved?.id!=='string'||typeof reserved?.url!=='string')throw new Error('The secure upload reservation was incomplete.');
   const uploadedMediaId=reserved.id;
   mediaId=uploadedMediaId;
   updateQueue(item.id,{mediaId,progress:0});
   await putFile(reserved.url,item.file,value=>updateQueue(item.id,{progress:value}));
   updateQueue(item.id,{status:'verifying',progress:100});
   await edge({action:'confirm',id:uploadedMediaId});
   if(item.replaceMediaId)await eventApi.replacePhoto(currentEventId,uploadedMediaId,item.replaceMediaId);
   updateQueue(item.id,{status:'completed',progress:100,error:undefined});
   await refreshList(currentEventId);
  }catch(reason){
   const message=photoError(reason);
   if(mediaId&&currentEventId){
    try{
     const records=await eventApi.mediaList(currentEventId,true);
     if(records.some(record=>record.id===mediaId&&record.status==='VERIFIED')){
      if(item.replaceMediaId)await eventApi.replacePhoto(currentEventId,mediaId,item.replaceMediaId);
      updateQueue(item.id,{status:'completed',progress:100,error:undefined});
      await refreshList(currentEventId);
      return;
     }
     await edge({action:'remove',id:mediaId});
    }catch(cleanupError){
     updateQueue(item.id,{status:'failed',error:`${message} Cleanup or replacement confirmation failed: ${photoError(cleanupError)}`});
     try{await refreshList(currentEventId);}catch{}
     return;
    }
    try{await refreshList(currentEventId);}catch{}
   }
   updateQueue(item.id,{status:'failed',error:message,mediaId:undefined});
  }
 }

 async function begin(files:FileList|File[],replaceMediaId?:string){
  if(busyRef.current)return;
  const chosen=Array.from(files);
  if(chosen.length===0)return;
  if(replaceMediaId&&chosen.length!==1){setError('Choose one image to replace the selected photo.');return;}
  const invalid=chosen.find(file=>!acceptedTypes.has(file.type)||file.size<1||file.size>5242880);
  if(invalid){setError(`${invalid.name}: choose JPEG, PNG or WebP up to 5 MB.`);return;}
  if(!replaceMediaId&&photoCount+chosen.length>5){
   setError(`Only ${Math.max(0,5-photoCount)} more event photo${5-photoCount===1?'':'s'} can be added.`);
   return;
  }
  const uploads=chosen.map(file=>({
   id:crypto.randomUUID(),
   file,
   status:'selected' as const,
   progress:0,
   replaceMediaId,
  }));
  setQueue(current=>[...current,...uploads]);
  setError('');
  busyRef.current=true;
  setBusy(true);
  try{
   for(const upload of uploads)await processItem(upload);
  }finally{
   busyRef.current=false;
   setBusy(false);
   setReplaceTarget(null);
  }
 }

 async function retry(item:UploadItem){
  if(busyRef.current)return;
  busyRef.current=true;
  setBusy(true);
  try{await processItem(item);}finally{busyRef.current=false;setBusy(false);}
 }

 async function removePhoto(photo:EventMediaItem){
  if(!window.confirm('Remove this event photo?'))return;
  setBusy(true);setError('');
  try{
   await edge({action:'remove',id:photo.id});
   setQueue(current=>current.filter(item=>item.mediaId!==photo.id));
   if(eventId)await refreshList(eventId);
  }catch(reason){setError(photoError(reason));}
  finally{setBusy(false);}
 }

 async function setCover(photo:EventMediaItem){
  if(!eventId)return;
  setBusy(true);setError('');
  try{await eventApi.setPhotoCover(eventId,photo.id);await refreshList(eventId);}
  catch(reason){setError(photoError(reason));}
  finally{setBusy(false);}
 }

 function handleDrop(event:React.DragEvent<HTMLElement>){
  event.preventDefault();
  if(!busy)void begin(event.dataTransfer.files);
 }

 function chooseReplacement(photoId:string){
  setReplaceTarget(photoId);
  requestAnimationFrame(()=>replaceInput.current?.click());
 }

 return <section className="startup event-photos" onDragOver={event=>event.preventDefault()} onDrop={handleDrop}>
  <div className="event-photos-heading">
   <div><h3>Event Photos</h3><p className="event-muted">Upload verified JPEG, PNG or WebP images. Maximum 5 MB each.</p></div>
   <strong aria-live="polite">{photoCount}/5</strong>
  </div>
  <div className="event-photo-grid">
   {photos.map(photo=><figure className="event-photo-item" key={photo.id}>
    {urls[photo.id]?<img src={urls[photo.id]} alt={photo.caption||'Event photo'} loading="lazy"/>:<div className="event-photo-placeholder">{photo.status==='VERIFIED'?'Preview unavailable':photo.status}</div>}
    <figcaption>{photo.kind==='BANNER'?'Cover photo':'Gallery photo'} · {photo.status.toLowerCase()}</figcaption>
    <div className="event-row">
     {photo.kind!=='BANNER'&&photo.status==='VERIFIED'&&<button type="button" disabled={busy} onClick={()=>void setCover(photo)}>Set as cover</button>}
     <button type="button" disabled={busy} onClick={()=>chooseReplacement(photo.id)}>Replace</button>
     <button type="button" disabled={busy} onClick={()=>void removePhoto(photo)}>Remove</button>
    </div>
   </figure>)}
  </div>
  {replacementItems.length>0&&<div className="event-panel"><strong>Replacement upload not yet assigned</strong>{replacementItems.map(photo=><div key={photo.id} className="event-row"><span>{photo.status.toLowerCase()}</span><button type="button" disabled={busy} onClick={()=>void removePhoto(photo)}>Remove temporary upload</button></div>)}</div>}
  <div className="event-photo-dropzone" onClick={()=>{if(!busy&&photoCount<5)fileInput.current?.click();}}>
   <strong>{photoCount>=5?'Maximum of 5 photos reached':'Drop event photos here or choose files'}</strong>
   <span>Each uploaded photo is verified before it appears. The first photo is the cover by default.</span>
   <div className="event-row">
    <button type="button" disabled={busy||photoCount>=5} onClick={event=>{event.stopPropagation();fileInput.current?.click();}}>Choose photos</button>
    <button type="button" disabled={busy||photoCount>=5} onClick={event=>{event.stopPropagation();cameraInput.current?.click();}}>Use camera</button>
   </div>
  </div>
  <input ref={fileInput} className="event-photo-file" type="file" accept="image/jpeg,image/png,image/webp" multiple disabled={busy||photoCount>=5} onChange={event=>{if(event.target.files)void begin(event.target.files);event.currentTarget.value='';}}/>
  <input ref={cameraInput} className="event-photo-file" type="file" accept="image/jpeg,image/png,image/webp" capture="environment" disabled={busy||photoCount>=5} onChange={event=>{if(event.target.files)void begin(event.target.files);event.currentTarget.value='';}}/>
  <input ref={replaceInput} className="event-photo-file" type="file" accept="image/jpeg,image/png,image/webp" disabled={busy} onChange={event=>{if(event.target.files&&replaceTarget)void begin(event.target.files,replaceTarget);event.currentTarget.value='';}}/>
  {queue.length>0&&<div className="event-photo-uploads" aria-label="Photo upload status">
   {queue.map(item=><div className="event-photo-upload" key={item.id}>
    <UploadPreview file={item.file}/>
    <div><strong>{item.file.name}</strong><span>{item.status==='selected'?'Ready':item.status==='uploading'?`Uploading · ${item.progress}%`:item.status==='verifying'?'Verifying':item.status==='completed'?'Completed':'Failed'}</span>
     {item.status==='uploading'&&<progress max={100} value={item.progress}/>}
     {item.error&&<span className="event-error">{item.error}</span>}
    </div>
    {item.status==='failed'&&<button type="button" disabled={busy} onClick={()=>void retry(item)}>Retry</button>}
    {item.status!=='completed'&&<button type="button" disabled={busy} onClick={()=>{if(item.mediaId)void edge({action:'remove',id:item.mediaId}).then(()=>{setQueue(current=>current.filter(row=>row.id!==item.id));if(eventIdRef.current)void refreshList(eventIdRef.current);}).catch(reason=>setError(photoError(reason)));else setQueue(current=>current.filter(row=>row.id!==item.id));}}>Remove</button>}
   </div>)}
  </div>}
  {busy&&<p role="status">Saving and verifying event photos…</p>}
  {error&&<p role="alert" className="event-error">{error}</p>}
 </section>;
}

export function EventPhotoGallery({eventId}:{eventId:string}){
 const [photos,setPhotos]=useState<EventMediaItem[]>([]);
 const [urls,setUrls]=useState<Record<string,string>>({});
 const [active,setActive]=useState(0);
 const [lightbox,setLightbox]=useState(false);
 const [error,setError]=useState('');
 const [startX,setStartX]=useState<number|null>(null);
 useEffect(()=>{
  let live=true;
  setError('');
  void eventApi.mediaList(eventId,false).then(async records=>{
   const visible=records.filter(item=>photoKinds.has(item.kind)&&item.status==='VERIFIED')
    .sort((a,b)=>a.kind===b.kind?(a.created_at||'').localeCompare(b.created_at||''):a.kind==='BANNER'?-1:1);
   const pairs=await Promise.all(visible.map(async photo=>[photo.id,await readMedia(photo.id)] as const));
   if(live){setPhotos(visible);setUrls(Object.fromEntries(pairs));setActive(0);}
  }).catch(reason=>{if(live)setError(photoError(reason));});
  return()=>{live=false;};
 },[eventId]);
 useEffect(()=>{
  if(!lightbox)return;
  const close=(event:KeyboardEvent)=>{if(event.key==='Escape')setLightbox(false);};
  window.addEventListener('keydown',close);
  return()=>window.removeEventListener('keydown',close);
 },[lightbox]);
 if(photos.length===0)return error?<p role="status" className="event-muted">{error}</p>:null;
 const move=(step:number)=>setActive(index=>(index+step+photos.length)%photos.length);
 const photo=photos[active];
 return <section className="event-photo-gallery" aria-label="Event photos">
  <div className="event-photo-gallery-frame" onTouchStart={event=>setStartX(event.touches[0]?.clientX??null)} onTouchEnd={event=>{const end=event.changedTouches[0]?.clientX;if(startX!==null&&end!==undefined&&Math.abs(end-startX)>40)move(end<startX?1:-1);setStartX(null);}}>
   {urls[photo.id]&&<button type="button" className="event-photo-open" aria-label="Open photo full screen" onClick={()=>setLightbox(true)}><img src={urls[photo.id]} alt={photo.caption||'Event photo'}/></button>}
   {photos.length>1&&<><button type="button" className="event-photo-nav event-photo-prev" aria-label="Previous photo" onClick={()=>move(-1)}>‹</button><button type="button" className="event-photo-nav event-photo-next" aria-label="Next photo" onClick={()=>move(1)}>›</button></>}
  </div>
  <div className="event-photo-gallery-caption"><span>{photo.caption||`Event photo ${active+1}`}</span><span>{active+1}/{photos.length}</span></div>
  {lightbox&&<div className="event-photo-lightbox" role="dialog" aria-modal="true" aria-label="Event photo viewer" onClick={()=>setLightbox(false)}>
   <button type="button" className="event-photo-lightbox-close" onClick={()=>setLightbox(false)} aria-label="Close full-screen photo">×</button>
   {photos.length>1&&<button type="button" className="event-photo-nav event-photo-prev" aria-label="Previous photo" onClick={event=>{event.stopPropagation();move(-1);}}>‹</button>}
   <img src={urls[photo.id]} alt={photo.caption||'Event photo'} onClick={event=>event.stopPropagation()}/>
   {photos.length>1&&<button type="button" className="event-photo-nav event-photo-next" aria-label="Next photo" onClick={event=>{event.stopPropagation();move(1);}}>›</button>}
   <span>{active+1}/{photos.length}</span>
  </div>}
 </section>;
}
