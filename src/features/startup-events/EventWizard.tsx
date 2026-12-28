import React,{useState} from 'react';
import {eventApi} from './eventApi';
import {categories,normalizeEventForSave,normalizeEventResponse,validateEvent,type EventContentItem,type EventRecord} from './eventModel';
import {EventDetails} from './EventDetails';
import {EventMedia} from './EventMedia';
import {EventPhotoManager} from './EventPhotos';
import {RichOverviewEditor} from './RichOverview';

const sourceMaterialFields=new Set(['title','organizer','category','mode','city','state','starts_at','ends_at','opens_at','closes_at','timezone','price_inr']);
const sourceMaterialContent=new Set(['description','source_url','registration_url','organizer_website','venue','address','locality','pin_code','maps_url','external_availability','external_registration_opens_at','external_registration_closes_at','external_price_type','ticket_price_label']);

export function EventWizard({initial,onSaved,onClose}:{initial:EventRecord;onSaved:(id:string)=>void;onClose:()=>void}) {
 const [event,setEvent]=useState<EventRecord>(()=>{const normalized=normalizeEventForSave(normalizeEventResponse(initial));return {...normalized,content:{...normalized.content,agenda:normalized.content.agenda||[],speakers:normalized.content.speakers||[],faqs:normalized.content.faqs||[],contact_phones:normalized.content.contact_phones||[],community_links:normalized.content.community_links||[]}};});const [errors,setErrors]=useState<string[]>([]);const [busy,setBusy]=useState(false);const [preview,setPreview]=useState(false);const [savedMessage,setSavedMessage]=useState('');
 const update=(key:keyof EventRecord,value:unknown)=>setEvent(current=>{
  const next={...current,[key]:value} as EventRecord;
  if(current.source==='EXTERNAL'&&sourceMaterialFields.has(key)){
   next.content={...current.content,source_verification_confirmed:'false',verification:'UNVERIFIED'};
   delete next.content.verified_at;delete next.content.verified_by;
  }
  if(key==='source'){
   next.content={...current.content,source_verification_confirmed:'false',verification:'UNVERIFIED'};
   delete next.content.verified_at;delete next.content.verified_by;
   if(value==='PG_BUDDY')next.price_inr=0;
  }
  if(key==='price_inr'&&current.source==='EXTERNAL'&&current.content.external_price_type==='FREE'&&Number(value)!==0){
   next.content={...next.content,external_price_type:'PAID'};
  }
  return next;
 });
 const content=(key:string,value:string|EventContentItem[])=>setEvent(current=>{
  const next={...current,content:{...current.content,[key]:value}};
  if(current.source==='EXTERNAL'&&sourceMaterialContent.has(key)){
   next.content.source_verification_confirmed='false';next.content.verification='UNVERIFIED';
   delete next.content.verified_at;delete next.content.verified_by;
  }
  if(key==='external_price_type'&&value==='FREE')next.price_inr=0;
  return next;
 });
 const text=(key:keyof EventRecord,label:string,type='text',maxLength=200)=> <label key={String(key)}>{label}<input type={type} maxLength={maxLength} value={String(event[key]??'')} onChange={e=>update(key,type==='number'?(e.target.value===''?(key==='capacity'?null:0):Number(e.target.value)):e.target.value)}/></label>;
 const field=(key:string,label:string,type='text',maxLength=2000)=> <label key={key}>{label}<input type={type} maxLength={maxLength} value={String(event.content[key]??'')} onChange={e=>content(key,e.target.value)}/></label>;
 const numberField=(key:string,label:string)=> <label key={key}>{label}<input type="number" min={0} step={1} value={String(event.content[key]??'')} onChange={e=>content(key,e.target.value)}/></label>;
 const area=(key:string,label:string,maxLength=2000)=> <label key={key}>{label}<textarea maxLength={maxLength} value={String(event.content[key]??'')} onChange={e=>content(key,e.target.value)}/></label>;
 const select=(key:string,label:string,options:string[],nested=false)=> {
  const nestedValue=event.content[key];
  const fallback=key==='external_price_type'?(event.price_inr>0?'PAID':'FREE'):key==='external_availability'?event.availability==='NOT_OPEN'?'OPENS_SOON':event.availability==='WAITLIST_AVAILABLE'?'OPEN':event.availability||'UNKNOWN':'';
  return <label key={key}>{label}<select value={String(nested?(nestedValue||fallback):event[key as keyof EventRecord]??'')} onChange={e=>nested?content(key,e.target.value):update(key as keyof EventRecord,e.target.value)}>{options.map(option=><option key={option} value={option}>{option.replaceAll('_',' ')}</option>)}</select></label>;
 };
 const checkbox=(key:keyof EventRecord,label:string)=> <label className="event-row" key={String(key)}><input type="checkbox" checked={Boolean(event[key])} onChange={e=>update(key,e.target.checked)}/>{label}</label>;
 const contentCheckbox=(key:string,label:string,defaultValue=false)=> <label className="event-row" key={key}><input type="checkbox" checked={event.content[key]===undefined?defaultValue:event.content[key]==='true'} onChange={e=>content(key,String(e.target.checked))}/>{label}</label>;
 const date=(key:keyof EventRecord,label:string)=> <label key={String(key)}>{label}<input type="datetime-local" value={localTime(String(event[key]||''))} onChange={e=>{try{update(key,fromLocal(e.target.value));}catch{setErrors(['Enter a valid date and time.']);}}}/></label>;
 const contentDate=(key:string,label:string)=> <label key={key}>{label}<input type="datetime-local" value={localTime(String(event.content[key]||''))} onChange={e=>{try{content(key,fromLocal(e.target.value)||'');}catch{setErrors(['Enter a valid date and time.']);}}}/></label>;
 const repeat=(key:string,columns:string[],limit:number)=> {
  const rows=(Array.isArray(event.content[key])?event.content[key]:[]) as EventContentItem[];
  return <section className="event-repeat" key={key}><h3>{key.replaceAll('_',' ')}</h3>{rows.map((row,index)=><div key={`${key}-${index}`} className="event-repeat-row">
   {columns.map(column=><label key={column}>{column.replaceAll('_',' ')}<input maxLength={column==='biography'||column==='answer'?1000:column==='url'||column==='linkedin_url'?2048:300} type={column.includes('url')?'url':'text'} value={row[column]||''} onChange={e=>content(key,rows.map((item,itemIndex)=>itemIndex===index?{...item,[column]:e.target.value}:item))}/></label>)}
   <button type="button" onClick={()=>content(key,rows.filter((_,itemIndex)=>itemIndex!==index))}>Remove</button>
  </div>)}<button type="button" disabled={rows.length>=limit} onClick={()=>content(key,[...rows,{}])}>Add {key.replaceAll('_',' ')}</button></section>;
 };
 function localTime(value:string) {if(!value)return '';try{return new Intl.DateTimeFormat('sv-SE',{timeZone:event.timezone,year:'numeric',month:'2-digit',day:'2-digit',hour:'2-digit',minute:'2-digit',hourCycle:'h23'}).format(new Date(value)).replace(' ','T');}catch{return '';}}
 function fromLocal(value:string) {if(!value)return null;let instant=Date.parse(value+'Z');for(let i=0;i<3;i++){const rendered=localTime(new Date(instant).toISOString());instant+=Date.parse(value+'Z')-Date.parse(rendered+'Z');}return new Date(instant).toISOString();}
 async function save(action?:string) {
  const prepared=normalizeEventForSave(event);
  const problems=validateEvent(prepared,!!action);
  if(problems.length){setErrors(problems);return;}
  setBusy(true);setErrors([]);setSavedMessage('');
  try{
   await eventApi.save(prepared);
   const saved=await eventApi.detail(prepared.id,true);
   setEvent(saved);
   if(action){
    const media=await eventApi.mediaList(saved.id,true);
    if(!media.some(item=>['BANNER','GALLERY'].includes(item.kind)&&item.status==='VERIFIED')){
     setErrors(['Add at least one verified event photo before publishing or scheduling.']);
     return;
    }
    await eventApi.action(saved,action);onSaved(prepared.id);
   }
   else setSavedMessage('Draft saved. You can now add event media or continue editing.');
  }catch(error){setErrors([error instanceof Error?error.message:'Unable to save event']);}
  finally{setBusy(false);}
 }
 async function ensureEventDraft(){
  if(event.version>0)return event.id;
  const prepared=normalizeEventForSave(event);
  const problems=validateEvent(prepared,false);
  if(problems.length){setErrors(problems);throw new Error('Complete the required event information before uploading photos.');}
  setBusy(true);setErrors([]);setSavedMessage('');
  try{
   await eventApi.save(prepared);
   const saved=await eventApi.detail(prepared.id,true);
   setEvent(saved);
   setSavedMessage('Draft saved. Continue adding photos and event details.');
   return saved.id;
  }finally{setBusy(false);}
 }
 return <div className="startup event-editor">
  <header className="event-editor-header"><div><p className="event-eyebrow">STARTUP EVENTS · ADMIN</p><h1>{event.version?'Edit event':'Create event'}</h1><p className="event-muted">One clear form. Add optional details only when they help attendees.</p></div><div className="event-row"><span className="event-badge">{event.publication.replaceAll('_',' ')}</span><button type="button" onClick={()=>{if(window.confirm('Close the editor? Unsaved changes will be lost.'))onClose();}}>Close</button></div></header>
  {savedMessage&&<p role="status" className="event-panel">{savedMessage}</p>}
  {errors.length>0&&<div role="alert" className="event-error">{errors.map((error,index)=><p key={`${error}-${index}`}>{error}</p>)}</div>}
  {preview?<EventDetails event={normalizeEventForSave(event)} admin/>:<>
   <details className="event-panel event-form-section" open><summary>Event basics</summary><div className="event-grid">
    {select('source','Event source',['EXTERNAL','PG_BUDDY'])}{text('title','Event title','text',160)}{select('category','Category',categories)}
    {text('organizer','Organizer','text',160)}{field('organizer_website','Organizer website','url',2048)}
    <div className="event-full-width"><span className="event-field-label">Event overview</span><RichOverviewEditor value={String(event.content.description||'')} onChange={value=>content('description',value)} error={event.content.description&&String(event.content.description).length>12000?'Keep the overview under 12,000 characters.':undefined}/><small className="event-muted">A short event summary is generated automatically from this overview.</small></div>
    {field('tags','Search tags (comma separated)', 'text',300)}
   </div></details>

   <details className="event-panel event-form-section" open><summary>Date and location</summary><div className="event-grid">
    {select('mode','Event format',['OFFLINE','ONLINE','HYBRID'])}
    <label>Event time zone<select value={event.timezone} onChange={e=>update('timezone',e.target.value)}>{['Asia/Kolkata','UTC','Asia/Dubai','Asia/Singapore','Europe/London','America/New_York','America/Los_Angeles'].map(zone=><option key={zone}>{zone}</option>)}</select></label>
    {date('starts_at','Event starts')}{date('ends_at','Event ends')}
    {event.mode!=='ONLINE'&&<>{field('venue','Venue name','text',200)}{area('address','Full address',500)}{text('city','City','text',80)}{text('state','State','text',80)}{field('locality','Locality','text',120)}{field('pin_code','PIN code','text',6)}{field('maps_url','Google Maps link','url',2048)}</>}
    {event.mode!=='OFFLINE'&&field('meeting_url','Private meeting link','url',2048)}
   </div><p className="event-muted">Location is shown only when supplied. Opening event details does not request device location.</p></details>

   <details className="event-panel event-form-section" open><summary>Registration and pricing</summary><div className="event-grid">
    {event.source==='PG_BUDDY'?<div className="event-price-note"><strong>Free PG Buddy event</strong><span>Internal registration and waitlist are available. Paid PG Buddy events cannot be published.</span></div>:<>
     {select('external_price_type','Official ticket price',['FREE','PAID'],true)}
     {event.content.external_price_type==='PAID'&&<>{text('price_inr','Starting ticket price (INR)','number')}{field('ticket_price_label','Price note (optional)','text',100)}</>}
     <div className="event-price-note"><strong>Register on the official website</strong><span>External ticketing and payment remain on the organizer’s website. PG Buddy does not sell external tickets.</span></div>
    </>}
    {event.source==='PG_BUDDY'&&<>{checkbox('registration_enabled','Allow internal registrations')}{text('capacity','Maximum attendees (leave blank for unlimited)','number')}{checkbox('waitlist','Enable waitlist')}</>}
    {event.source==='EXTERNAL'&&field('registration_url','Official event and registration website','url',2048)}
    {event.source==='PG_BUDDY'&&area('instructions','Registration instructions',2000)}
    {event.source==='EXTERNAL'&&<>
     {contentDate('external_registration_opens_at','Registration opens (optional)')}
     {contentDate('external_registration_closes_at','Registration closes (optional)')}
     {select('external_availability','Availability on the official website',['UNKNOWN','OPEN','OPENS_SOON','CLOSED','SOLD_OUT'],true)}
    </>}
   </div></details>

   {event.source==='EXTERNAL'&&<details className="event-panel event-form-section" open><summary>Official source and verification</summary><div className="event-grid">
    {field('platform','Ticketing platform (optional)','text',100)}{field('attribution','Organizer attribution (optional)','text',300)}
    <label className="event-verify-control"><input type="checkbox" checked={event.content.source_verification_confirmed==='true'||(event.content.verification==='VERIFIED'&&Boolean(event.content.verified_at)&&Boolean(event.content.verified_by))} onChange={e=>content('source_verification_confirmed',e.target.checked?'true':'false')}/><span><strong>I checked the official event and registration website</strong><small>Required before publishing. Any material source change clears this verification.</small></span></label>
    {event.content.verification==='VERIFIED'&&event.content.verified_at&&<p className="event-muted">Last verified {new Date(String(event.content.verified_at)).toLocaleDateString('en-IN')}.</p>}
   </div></details>}

   <details className="event-panel event-form-section"><summary>About the organizer (optional)</summary><div className="event-grid">
    {area('organizer_description','Organizer introduction',2000)}{numberField('organizer_followers','Followers')}{numberField('organizer_events_hosted','Events hosted')}{field('organizer_hosting_duration','Hosting experience','text',100)}{numberField('organizer_total_attendees','Total attendees')}{field('organizer_source_attribution','Source for organizer statistics','text',200)}
   </div></details>

   <details className="event-panel event-form-section"><summary>Contact and community (optional)</summary><div className="event-grid">
    {field('contact_person','Contact person','text',100)}{field('contact_email','Contact email','email',160)}{field('contact_mobile','Primary phone','tel',30)}
    {repeat('contact_phones',['label','phone'],8)}{repeat('community_links',['label','url','kind'],20)}
   </div></details>

   <details className="event-panel event-form-section"><summary>Schedule, speakers and FAQs (optional)</summary>
    {repeat('agenda',['title','start_time','end_time','description','speaker'],30)}
    {repeat('speakers',['name','designation','organization','biography','linkedin_url'],30)}
    {repeat('faqs',['question','answer'],30)}
   </details>

   <details className="event-panel event-form-section" open><summary>Event Photos</summary><EventPhotoManager eventId={event.version>0?event.id:undefined} onEnsureEvent={ensureEventDraft}/></details>
   {event.version>0&&<details className="event-panel event-form-section"><summary>Other event media (optional)</summary><EventMedia eventId={event.id} admin editable/></details>}

   <details className="event-panel event-form-section"><summary>Publishing and visibility</summary><div className="event-grid">
    {select('audience','Audience',['ALL','TENANT','PG_OWNER'])}{checkbox('show_events','Show on Startup Events page')}{checkbox('show_explore','Show in Explore')}{checkbox('featured','Feature this event')}
    {date('publish_at','Schedule publication at')}
    {contentCheckbox('notify_in_app','Send an in-app notification to opted-in users',false)}
    {contentCheckbox('notify_email','Send email to consenting users',false)}
   </div><p className="event-muted">Only confirmed internal participants and administrators can access a private meeting link.</p></details>
  </>}
  <footer className="event-actions event-row">
   <button type="button" disabled={busy} onClick={()=>setPreview(value=>!value)}>{preview?'Return to editor':'Preview event'}</button>
   <button type="button" disabled={busy} onClick={()=>void save()}>{event.publication==='DRAFT'?'Save draft':'Save changes'}</button>
   {!preview&&<><button type="button" className="event-primary" disabled={busy} onClick={()=>void save('PUBLISH')}>Publish now</button><button type="button" disabled={busy||!event.publish_at} onClick={()=>void save('SCHEDULE')}>Schedule</button></>}
  </footer>
 </div>;
}
