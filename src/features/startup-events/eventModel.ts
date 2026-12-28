export const categories = ['Startup Networking','Hackathons','Investor Meetups','Startup Pitch Competitions','Workshops','Conferences','Incubator Programs','Accelerator Programs','Government Startup Programs','Webinars','Startup Exhibitions','Career Events','Mentorship Programs','Funding Opportunities','Entrepreneurship','AI and Technology','Other'];

export type EventSource = 'PG_BUDDY'|'EXTERNAL';
export type EventMode = 'ONLINE'|'OFFLINE'|'HYBRID';
export type EventContentItem = Record<string,string>;
export interface EventContent {
 [key:string]:string|EventContentItem[]|undefined;
 agenda?:EventContentItem[];
 speakers?:EventContentItem[];
 faqs?:EventContentItem[];
 contact_phones?:EventContentItem[];
 community_links?:EventContentItem[];
}
export interface EventRecord {
 id:string;version:number;title:string;source:EventSource;category:string;banner_id?:string;created_at?:string;registration_count?:number;external_clicks?:number;
 organizer:string;mode:EventMode;city:string;state:string;
 starts_at:string;ends_at:string;opens_at:string;closes_at:string;timezone:string;
 price_inr:number;capacity:number|null;waitlist:boolean;registration_enabled:boolean;
 audience:string;show_events:boolean;show_explore:boolean;featured:boolean;
 publication:string;publish_at:string|null;event_status:string;availability:string;
 content:EventContent;short_description?:string;meeting_url:string|null;
 cancellation_reason?:string;saved:boolean;
 registration?:{id:string;status:string;pass_token:string;checked_in_at:string|null};
}
export interface Page<T>{items:T[];total:number}
export interface Participant{id:string;event_id:string;event_title:string;full_name:string;role:string;email:string;mobile_number:string;status:string;created_at:string;checked_in_at:string|null}
export interface EventValidationIssue{field:string;message:string}

function isRecord(value:unknown):value is Record<string,unknown>{
 return value!==null&&typeof value==='object'&&!Array.isArray(value);
}

export function normalizeEventResponse(value:unknown):EventRecord{
 if(!isRecord(value)||typeof value.id!=='string'||!value.id||typeof value.title!=='string'||!['EXTERNAL','PG_BUDDY'].includes(String(value.source))){
  throw new Error('Invalid Startup Events response.');
 }
 const raw=value;
 const rawContent=isRecord(raw.content)?raw.content:{};
 const content={...rawContent} as EventContent;
 if(content.short_description===undefined&&typeof raw.short_description==='string')content.short_description=raw.short_description;
 if(content.external_price_type===undefined&&typeof raw.external_price_type==='string')content.external_price_type=raw.external_price_type;
 if(content.ticket_price_label===undefined&&typeof raw.ticket_price_label==='string')content.ticket_price_label=raw.ticket_price_label;
 const rawRegistration=isRecord(raw.registration)?raw.registration:null;
 const registration=rawRegistration&&typeof rawRegistration.id==='string'&&typeof rawRegistration.status==='string'
  &&typeof rawRegistration.pass_token==='string'
  ?{id:rawRegistration.id,status:rawRegistration.status,pass_token:rawRegistration.pass_token,checked_in_at:typeof rawRegistration.checked_in_at==='string'?rawRegistration.checked_in_at:null}
  :undefined;
 const startsAt=typeof raw.starts_at==='string'?raw.starts_at:'';
 const endsAt=typeof raw.ends_at==='string'?raw.ends_at:'';
 const numericPrice=typeof raw.price_inr==='number'&&Number.isFinite(raw.price_inr)?raw.price_inr:Number.NaN;
 return {
  id:typeof raw.id==='string'?raw.id:'',
  version:typeof raw.version==='number'?raw.version:1,
  title:typeof raw.title==='string'?raw.title:'',
  source:raw.source==='EXTERNAL'?'EXTERNAL':'PG_BUDDY',
  category:typeof raw.category==='string'?raw.category:'',
  banner_id:typeof raw.banner_id==='string'?raw.banner_id:undefined,
  created_at:typeof raw.created_at==='string'?raw.created_at:undefined,
  registration_count:typeof raw.registration_count==='number'?raw.registration_count:undefined,
  external_clicks:typeof raw.external_clicks==='number'?raw.external_clicks:undefined,
  organizer:typeof raw.organizer==='string'?raw.organizer:'',
  mode:raw.mode==='ONLINE'||raw.mode==='HYBRID'?raw.mode:'OFFLINE',
  city:typeof raw.city==='string'?raw.city:'',
  state:typeof raw.state==='string'?raw.state:'',
  starts_at:startsAt,
  ends_at:endsAt,
  opens_at:typeof raw.opens_at==='string'?raw.opens_at:startsAt,
  closes_at:typeof raw.closes_at==='string'?raw.closes_at:endsAt,
  timezone:typeof raw.timezone==='string'?raw.timezone:'Asia/Kolkata',
  price_inr:numericPrice,
  capacity:typeof raw.capacity==='number'?raw.capacity:null,
  waitlist:raw.waitlist===true,
  registration_enabled:raw.registration_enabled===true,
  audience:typeof raw.audience==='string'?raw.audience:'ALL',
  show_events:raw.show_events===true,
  show_explore:raw.show_explore===true,
  featured:raw.featured===true,
  publication:typeof raw.publication==='string'?raw.publication:'DRAFT',
  publish_at:typeof raw.publish_at==='string'?raw.publish_at:null,
  event_status:typeof raw.event_status==='string'?raw.event_status:'UPCOMING',
  availability:typeof raw.availability==='string'?raw.availability:'UNKNOWN',
  content,
  short_description:typeof raw.short_description==='string'?raw.short_description:undefined,
  meeting_url:typeof raw.meeting_url==='string'?raw.meeting_url:null,
  cancellation_reason:typeof raw.cancellation_reason==='string'?raw.cancellation_reason:undefined,
  saved:raw.saved===true,
  registration,
 };
}

export function normalizeEventPageResponse(value:unknown):Page<EventRecord>{
 if(!isRecord(value)){
  throw new Error('Invalid Startup Events list response.');
 }
 const items=value.items;
 const total=value.total;
 if(!Array.isArray(items)||typeof total!=='number'||!Number.isFinite(total)){
  throw new Error('Invalid Startup Events list response.');
 }
 return {
  items:items.map(normalizeEventResponse),
  total,
 };
}

export function safeHttps(value:string):boolean{
 try{const u=new URL(value);return value.length<=2048&&u.protocol==='https:'&&!u.username&&!u.password&&(!u.port||u.port==='443')&&/^[a-z0-9-]+(?:\.[a-z0-9-]+)+$/i.test(u.hostname)&&!/^(localhost|127\.|10\.|192\.168\.|169\.254\.|172\.(1[6-9]|2\d|3[01])\.)/i.test(u.hostname);}catch{return false;}
}

export function safeMapsUrl(value:string):boolean{
 if(!safeHttps(value))return false;
 try{
  const url=new URL(value);const host=url.hostname.toLowerCase();
  return (host==='google.com'||host==='www.google.com')&&url.pathname.toLowerCase().startsWith('/maps')
   ||host==='maps.google.com'
   ||host==='maps.app.goo.gl'
   ||host==='goo.gl'&&url.pathname.toLowerCase().startsWith('/maps');
 }catch{return false;}
}

export function modeLabel(mode:string):string{return mode==='ONLINE'?'Online':mode==='HYBRID'?'Hybrid':'In person';}
export function sourceLabel(source:string):string{return source==='EXTERNAL'?'External Event':'PG Buddy Event';}
export function eventStateLabel(status:string):string{
 return ({UPCOMING:'Upcoming',ONGOING:'Ongoing',COMPLETED:'Event Ended',CANCELLED:'Cancelled'} as Record<string,string>)[status]||'Upcoming';
}
export function availabilityLabel(status:string):string{
 return ({OPEN:'Open for Registration',NOT_OPEN:'Opens Soon',OPENS_SOON:'Opens Soon',CLOSED:'Registration Closed',SOLD_OUT:'Sold Out',WAITLIST_AVAILABLE:'Join Waitlist',UNKNOWN:'Availability Unknown'} as Record<string,string>)[status]||'Availability Unknown';
}
export function priceLabel(event:EventRecord):string{
 const amount=typeof event?.price_inr==='number'&&Number.isFinite(event.price_inr)?event.price_inr:undefined;
 const content=event?.content&&typeof event.content==='object'?event.content:{};
 if(event.source==='EXTERNAL'){
  const priceType=content.external_price_type;
  if(priceType==='PAID'){
   if(amount===undefined||amount<=0)return 'Check Official Website for Pricing';
   const label=content.ticket_price_label;
   if(typeof label==='string'&&label.trim())return label;
   return `₹${amount.toLocaleString('en-IN')}`;
  }
  if(priceType==='FREE')return 'Free';
  if(amount===undefined)return 'Check Official Website for Pricing';
  if(amount>0)return `₹${amount.toLocaleString('en-IN')}`;
  if(priceType===undefined)return 'Free';
  return 'Check Official Website for Pricing';
 }
 if(amount===undefined)return 'Pricing unavailable';
 return amount>0?`₹${amount.toLocaleString('en-IN')}`:'Free';
}

export function plainOverview(value:string):string{
 if(typeof DOMParser!=='undefined')return new DOMParser().parseFromString(value,'text/html').body.textContent?.replace(/\s+/g,' ').trim()||'';
 return value.replace(/<[^>]*>/g,' ').replace(/&nbsp;/gi,' ').replace(/&amp;/gi,'&').replace(/&lt;/gi,'<').replace(/&gt;/gi,'>').replace(/\s+/g,' ').trim();
}

export function deriveShortDescription(value:string):string{
 const text=plainOverview(value);
 return text.length<=500?text:`${text.slice(0,497).trimEnd()}...`;
}

export function normalizeEventForSave(event:EventRecord):EventRecord{
 const content={...event.content};
 content.short_description=deriveShortDescription(String(content.description||''));
 if(event.source==='EXTERNAL')content.source_url=String(content.registration_url||'').trim();
 for(const key of ['agenda','speakers','faqs','contact_phones','community_links'] as const){
  const rows=content[key];
  if(Array.isArray(rows)){
   const cleaned=rows.filter(row=>Object.values(row).some(value=>String(value||'').trim().length>0));
   content[key]=cleaned;
  }
 }
 for(const key of ['external_registration_opens_at','external_registration_closes_at']){
  if(!String(content[key]||'').trim())delete content[key];
 }
 delete content.external_registration_dates_known;
 return {...event,content};
}

export function blankEvent():EventRecord{
 const start=new Date(Date.now()+86400000*7);
 return {id:crypto.randomUUID(),version:0,title:'',source:'EXTERNAL',category:categories[0],organizer:'',mode:'OFFLINE',city:'',state:'',starts_at:start.toISOString(),ends_at:new Date(+start+7200000).toISOString(),opens_at:new Date(+start-60000).toISOString(),closes_at:new Date(+start+7200000).toISOString(),timezone:'Asia/Kolkata',price_inr:0,capacity:100,waitlist:true,registration_enabled:true,audience:'ALL',show_events:true,show_explore:true,featured:false,publication:'DRAFT',publish_at:null,event_status:'UPCOMING',availability:'UNKNOWN',content:{description:'',external_availability:'UNKNOWN',external_price_type:'FREE',notify_in_app:'false',notify_email:'false',agenda:[],speakers:[],faqs:[],contact_phones:[],community_links:[]},meeting_url:null,saved:false};
}

export function eventIssues(e:EventRecord,publish=false):EventValidationIssue[]{
 const issues:EventValidationIssue[]=[];const issue=(field:string,message:string)=>issues.push({field,message});
 if(e.title.trim().length<2)issue('title','Enter an event title.');
 if(e.organizer.trim().length<2)issue('organizer','Enter an organizer.');
 if(!categories.includes(e.category))issue('category','Choose a valid event category.');
 if(!(Date.parse(e.ends_at)>Date.parse(e.starts_at)))issue('ends_at','End must follow start.');
 if(e.source==='PG_BUDDY'&&(!(Date.parse(e.opens_at)<Date.parse(e.closes_at))||Date.parse(e.closes_at)>Date.parse(e.ends_at)))issue('opens_at','Registration dates must be ordered and close before the event ends.');
 if(e.capacity!==null&&(!Number.isInteger(e.capacity)||e.capacity<1))issue('capacity','Capacity must be a positive whole number.');
 for(const key of ['source_url','registration_url','organizer_website'])if(e.content[key]&&!safeHttps(String(e.content[key])))issue(key,`Enter a valid HTTPS ${key.replaceAll('_',' ')}.`);
 if(e.content.maps_url&&!safeMapsUrl(String(e.content.maps_url)))issue('maps_url','Enter a valid official Google Maps link.');
 if(e.meeting_url&&!safeHttps(e.meeting_url))issue('meeting_url','Enter a valid HTTPS meeting link.');
 const overview=plainOverview(String(e.content.description||''));
 if(e.content.description&&String(e.content.description).length>12000)issue('description','Event overview must be 12,000 characters or fewer.');
 if(e.content.contact_email&&!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(String(e.content.contact_email)))issue('contact_email','Enter a valid contact email or leave it blank.');
 if((e.content.contact_phones||[]).length>8)issue('contact_phones','Add no more than eight phone numbers.');
 if((e.content.community_links||[]).length>20)issue('community_links','Add no more than twenty community links.');
 for(const [index,row] of (e.content.contact_phones||[]).entries())if(row.phone&&!/^\+?[0-9][0-9 ()-]{5,24}$/.test(row.phone))issue(`contact_phones.${index}.phone`,'Enter a valid phone number or leave it blank.');
 for(const [key,value] of [['organizer_followers',e.content.organizer_followers],['organizer_events_hosted',e.content.organizer_events_hosted],['organizer_total_attendees',e.content.organizer_total_attendees]] as const)if(value&&!/^[0-9]{1,9}$/.test(String(value)))issue(key,'Enter a whole number or leave it blank.');
 for(const [index,row] of (e.content.community_links||[]).entries()){
  const supplied=Object.values(row).some(value=>String(value||'').trim().length>0);
  if(supplied&&!safeHttps(String(row.url||'')))issue(`community_links.${index}.url`,'Use a valid HTTPS community link.');
  if(supplied&&!row.label?.trim())issue(`community_links.${index}.label`,'Add a label for this link.');
 }
 if(e.source==='EXTERNAL'){
  const externalPriceType=String(e.content.external_price_type||(e.price_inr>0?'PAID':'FREE'));
  if(e.content.external_availability!==undefined&&!['OPEN','OPENS_SOON','CLOSED','SOLD_OUT','UNKNOWN'].includes(String(e.content.external_availability)))issue('external_availability','Choose a valid registration availability.');
  if(!['FREE','PAID'].includes(externalPriceType))issue('external_price_type','Choose whether the event is free or paid.');
  if(externalPriceType==='FREE'&&e.price_inr!==0)issue('price_inr','Free external events must have a ticket price of zero.');
  const externalOpen=String(e.content.external_registration_opens_at||'').trim();
  const externalClose=String(e.content.external_registration_closes_at||'').trim();
  const openTime=externalOpen?Date.parse(externalOpen):undefined;
  const closeTime=externalClose?Date.parse(externalClose):undefined;
  if(externalOpen&&(openTime===undefined||!Number.isFinite(openTime)||openTime>=Date.parse(e.ends_at)))issue('external_registration_opens_at','Choose a valid registration opening before the event ends.');
  if(externalClose&&(closeTime===undefined||!Number.isFinite(closeTime)||closeTime>Date.parse(e.ends_at)))issue('external_registration_closes_at','Choose a valid registration closing no later than the event ends.');
  if(openTime!==undefined&&closeTime!==undefined&&Number.isFinite(openTime)&&Number.isFinite(closeTime)&&closeTime<=openTime)issue('external_registration_closes_at','Registration must close after it opens.');
 }
 if(publish){
  if(e.source==='PG_BUDDY'&&e.price_inr!==0)issue('price_inr','PG Buddy events must be free.');
  if(overview.length<10)issue('description','Add an event overview with at least 10 meaningful characters.');
  if(e.mode!=='ONLINE'&&(!e.city.trim()||!e.state.trim()||String(e.content.venue||'').trim().length<2)){
   if(!String(e.content.venue||'').trim())issue('venue','Enter the venue name.');
   if(!e.city.trim())issue('city','Enter the event city.');
   if(!e.state.trim())issue('state','Enter the event state.');
  }
  if(e.source==='EXTERNAL'){
   if(!safeHttps(String(e.content.registration_url||'')))issue('registration_url','Add the official event registration URL.');
   if(!safeHttps(String(e.content.source_url||e.content.registration_url||'')))issue('source_url','Add the official event listing or registration URL.');
   if(e.content.source_verification_confirmed!=='true'&&!(e.content.verification==='VERIFIED'&&Boolean(e.content.verified_at)&&Boolean(e.content.verified_by)))issue('source_verification_confirmed','Verify the official source before publishing.');
  }
  if(e.source==='PG_BUDDY'&&e.mode!=='ONLINE'&&e.meeting_url&&!safeHttps(e.meeting_url))issue('meeting_url','Enter a valid private meeting link.');
 }
 return issues;
}

export function validateEvent(e:EventRecord,publish=false):string[]{return eventIssues(e,publish).map(value=>value.message);}

export function csvCell(value:unknown):string{const s=String(value??'');return '"'+(/^[\s]*[=+@-]/.test(s)?"'":'')+s.replaceAll('"','""')+'"';}
export function calendarFile(e:EventRecord):string{const escape=(v:string)=>v.replaceAll('\\','\\\\').replaceAll('\n','\\n').replaceAll(',','\\,').replaceAll(';','\\;').replaceAll('\r','');const date=(v:string)=>new Date(v).toISOString().replace(/[-:]/g,'').replace(/\.\d{3}/,'');return ['BEGIN:VCALENDAR','VERSION:2.0','PRODID:-//PG Buddy//Startup Events//EN','BEGIN:VEVENT',`UID:${e.id}@pgbuddy`,`DTSTAMP:${date(new Date().toISOString())}`,`DTSTART:${date(e.starts_at)}`,`DTEND:${date(e.ends_at)}`,`SUMMARY:${escape(e.title)}`,`LOCATION:${escape([String(e.content.venue||''),e.city,e.state].filter(Boolean).join(', '))}`,'END:VEVENT','END:VCALENDAR'].join('\r\n');}
export function downloadText(name:string,value:string,type='text/csv'){const url=URL.createObjectURL(new Blob([value],{type}));const a=document.createElement('a');a.href=url;a.download=name;a.click();setTimeout(()=>URL.revokeObjectURL(url),1000);}
