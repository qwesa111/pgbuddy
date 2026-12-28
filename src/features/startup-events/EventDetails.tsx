import React,{useEffect,useRef,useState} from 'react';
import QRCode from 'qrcode';
import {ArrowLeft,Bell,Bookmark,Building2,CalendarDays,ExternalLink,FileText,Link2,MapPin,Moon,Share2,Sun,Ticket} from 'lucide-react';
import {EventMedia} from './EventMedia';
import {EventPhotoGallery} from './EventPhotos';
import {eventApi} from './eventApi';
import {availabilityLabel,calendarFile,downloadText,eventStateLabel,normalizeEventResponse,priceLabel,safeHttps,safeMapsUrl,type EventContentItem,type EventRecord} from './eventModel';
import {SafeOverview} from './RichOverview';
import {useTheme} from '../../context/ThemeContext';
import {usePGFinder} from '../../context/PGFinderContext';
import {useNavigate} from 'react-router-dom';
import {publicAppUrl} from '../../lib/appUrl';
import {HomeEntranceContext,HomeText} from '../../pages/tenant/tenantHomeMotion';

import {EventMotionEnabled,EventSection} from './EventMotion';
import '../../pages/tenant/tenantHome.css';
import './eventMotion.css';

function formatDate(value:string,timeZone:string){
 return new Intl.DateTimeFormat('en-IN',{timeZone,weekday:'short',day:'numeric',month:'long',year:'numeric',hour:'numeric',minute:'2-digit'}).format(new Date(value));
}
function formatDateOnly(value:string,timeZone:string){
 return new Intl.DateTimeFormat('en-IN',{timeZone,weekday:'short',day:'numeric',month:'long',year:'numeric'}).format(new Date(value));
}
function formatTime(value:string,timeZone:string){
 return new Intl.DateTimeFormat('en-IN',{timeZone,hour:'numeric',minute:'2-digit'}).format(new Date(value));
}
function formatEventRange(start:string,end:string,timeZone:string){
 const startDate=formatDateOnly(start,timeZone);
 const endDate=formatDateOnly(end,timeZone);
 if(startDate===endDate)return {date:startDate,time:`${formatTime(start,timeZone)} – ${formatTime(end,timeZone)}`};
 return {date:`${startDate} – ${endDate}`,time:`${formatTime(start,timeZone)} – ${formatTime(end,timeZone)}`};
}
function directionsLink(event:EventRecord):string|null{
 const mapUrl=String(event.content.maps_url||'');
 if(safeMapsUrl(mapUrl))return mapUrl;
 const destination=[event.content.venue,event.content.address,event.city,event.state,event.content.pin_code].filter(Boolean).map(String).join(', ');
 return destination?`https://www.google.com/maps/dir/?api=1&destination=${encodeURIComponent(destination)}`:null;
}

export function EventDetails({event,admin=false,onChanged,tenantFullScreen=false,onClose}:{event:EventRecord;admin?:boolean;onChanged?:()=>void;tenantFullScreen?:boolean;onClose?:()=>void}) {
 const e=normalizeEventResponse(event);
 const [qr,setQr]=useState('');const [error,setError]=useState('');const [busy,setBusy]=useState(false);
 const [enteredAt]=useState(()=>performance.now());const [leaving,setLeaving]=useState(false);const tabTimer=useRef<ReturnType<typeof setTimeout>|null>(null);
 const [tab,setTab]=useState<'About'|'Organizer'|'Links'>('About');const [expanded,setExpanded]=useState(false);
 const {resolvedTheme,setPreference}=useTheme();const {notifications,notificationsLoading,notificationsError}=usePGFinder();const navigate=useNavigate();
 const unread=notifications.filter(n=>(n.targetRole==='TENANT'||n.targetRole==='ALL')&&!n.read).length;
 useEffect(()=>{let live=true;setQr('');if(e.registration?.status==='CONFIRMED')void QRCode.toDataURL(`pgbuddy:event:${e.id}:${e.registration.pass_token}`,{width:240,margin:2}).then(value=>{if(live)setQr(value);});return()=>{live=false;};},[e.id,e.registration?.status,e.registration?.pass_token]);
 useEffect(()=>()=>{if(tabTimer.current)clearTimeout(tabTimer.current);},[]);
 function selectTab(next:typeof tab){if(next===tab&&!leaving)return;if(tabTimer.current)clearTimeout(tabTimer.current);setLeaving(true);tabTimer.current=setTimeout(()=>{setTab(next);setLeaving(false);},window.matchMedia('(prefers-reduced-motion: reduce)').matches?0:140);}
 async function run(action:()=>Promise<unknown>){setBusy(true);setError('');try{await action();onChanged?.();}catch(err){setError(err instanceof Error?err.message:'Request failed');}finally{setBusy(false);}}
 const external=e.source==='EXTERNAL';
 const eventActive=e.event_status!=='CANCELLED'&&e.event_status!=='COMPLETED';
 const canRegister=e.registration_enabled&&['OPEN','WAITLIST_AVAILABLE'].includes(e.availability)&&eventActive;
 const canOpenExternal=e.registration_enabled&&['OPEN','UNKNOWN'].includes(e.availability)&&eventActive;
 const organizerDescription=String(e.content.organizer_description||'');
 const organizerFacts=([['Followers',e.content.organizer_followers],['Events hosted',e.content.organizer_events_hosted],['Experience',e.content.organizer_hosting_duration],['Attendees',e.content.organizer_total_attendees]] as Array<[string,string|EventContentItem[]|undefined]>).filter(([,value])=>Boolean(value));
 const hasOrganizerDetails=Boolean(organizerDescription||organizerFacts.length||e.content.organizer_website);
 const phones=(Array.isArray(e.content.contact_phones)?e.content.contact_phones:[]) as EventContentItem[];
 const links=(Array.isArray(e.content.community_links)?e.content.community_links:[]) as EventContentItem[];
 const agenda=(Array.isArray(e.content.agenda)?e.content.agenda:[]) as EventContentItem[];
 const speakers=(Array.isArray(e.content.speakers)?e.content.speakers:[]) as EventContentItem[];
 const faqs=(Array.isArray(e.content.faqs)?e.content.faqs:[]) as EventContentItem[];
 const direction=directionsLink(e);
 async function register(){
  if(external){
   const url=await eventApi.track(e.id,'EXTERNAL_CLICK');
   if(!url||!safeHttps(url))throw new Error('The official registration page is currently unavailable.');
   window.location.assign(url);return;
  }
  await eventApi.register(e.id,crypto.randomUUID());
 }
 async function shareEvent(){
  const route=window.location.hash.slice(1).split('?')[0]||'/tenant/events';
  const url=publicAppUrl(`${route}?event=${encodeURIComponent(e.id)}`);
  if(navigator.share)await navigator.share({title:e.title,url});else await navigator.clipboard.writeText(url);
 }
 const publicLinks=links.filter(link=>link.url&&safeHttps(link.url));
 const description=String(e.content.description||'');
 const eventRange=formatEventRange(e.starts_at,e.ends_at,e.timezone);
 const registerLabel=e.availability==='WAITLIST_AVAILABLE'?'Join Waitlist':external?'Register on Official Website':'Register Now';
 const ended=e.event_status==='COMPLETED'||e.event_status==='CANCELLED';
 const content=<article className={`startup event-detail${tenantFullScreen?' event-detail-fullscreen event-motion':''}`}>
  {tenantFullScreen&&<header className="event-mobile-header event-detail-header"><button type="button" onClick={onClose} aria-label="Back"><ArrowLeft/></button><h1><HomeText>Event Details</HomeText></h1><div className="event-mobile-header-actions"><button type="button" className="tenant-home-theme" aria-label={`Switch to ${resolvedTheme==='dark'?'light':'dark'} mode`} onClick={()=>setPreference(resolvedTheme==='dark'?'light':'dark')}><Sun size={22} className={resolvedTheme==='dark'?'is-active':''}/><Moon size={22} className={resolvedTheme==='light'?'is-active':''}/></button><button type="button" className="event-mobile-bell" aria-label={`Notifications${unread?`, ${unread} unread`:''}`} onClick={()=>navigate('/tenant/notifications')}><Bell/>{!notificationsLoading&&!notificationsError&&unread>0&&<span className="has-unread">{unread>9?'9+':unread}</span>}</button></div></header>}
  <main className={tenantFullScreen?'event-detail-scroll':''}>
   {e.version>0&&<EventSection delay={500} className="event-gallery-reveal"><EventPhotoGallery eventId={e.id}/></EventSection>}
   <EventSection delay={650} className="event-detail-overview"><div className="event-detail-statuses"><span className="event-badge">{external?'External Event':'PG Buddy Event'}</span><span className="event-badge">{e.category||'Event'}</span><span className="event-state-badge">{ended?'Event Ended':eventStateLabel(e.event_status)}</span><span className="event-state-badge">{availabilityLabel(e.availability)}</span></div><h2><HomeText>{e.title}</HomeText></h2><p className="event-detail-organizer"><Building2/>{e.organizer}</p></EventSection>
   <EventSection delay={800} className="event-info-card">
    <div className="event-info-row"><CalendarDays/><div><strong>When</strong><span>{eventRange.date}</span><span>{eventRange.time}</span><small>{e.timezone}</small></div></div>
    <div className="event-info-row"><MapPin/><div><strong>Where</strong><span>{e.mode==='ONLINE'?'Online':String(e.content.venue||e.city||'Location details available')}</span>{e.mode!=='ONLINE'&&<small>{[e.content.address,e.city,e.state,e.content.pin_code].filter(Boolean).map(String).join(', ')}</small>}{e.mode==='HYBRID'&&<small>Hybrid event</small>}{direction&&e.mode!=='ONLINE'&&<a href={direction} target="_blank" rel="noopener noreferrer">Get Directions <ExternalLink size={14}/></a>}</div></div>
    <div className="event-info-register"><div><Ticket/><div><strong>Price</strong><span>{priceLabel(e)}</span></div></div><div><CalendarDays/><div><strong>Registration</strong><span>{availabilityLabel(e.availability)}</span></div></div></div>
   </EventSection>
   {!admin&&!ended&&canRegister&&<button type="button" className="event-detail-register" disabled={busy} onClick={()=>void run(register)}>{registerLabel}</button>}
   {external&&<p className="event-external-note">Registration and ticketing are handled by the official organizer website.</p>}
   {e.cancellation_reason&&<div role="alert" className="event-error">Event cancelled: {e.cancellation_reason}</div>}
   <EventSection delay={950}><nav className="event-detail-tabs" aria-label="Event sections">{(['About','Organizer','Links'] as const).map(name=><button type="button" key={name} aria-selected={tab===name} onClick={()=>selectTab(name)}>{name}</button>)}</nav></EventSection>
   <div className={leaving?'event-tab-switch event-content-leaving':'event-tab-switch'}>
   {tab==='About'&&<EventSection delay={1050} key={tab} className="event-detail-tab-panel event-panel event-tab-enter"><h3><FileText/>About this event</h3><div className={expanded?'event-description event-description-expanded':'event-description event-description-preview'}>{description?<SafeOverview value={description}/>:<p className="event-muted">No event description is available.</p>}</div>{description&&<button type="button" className="event-read-more" onClick={()=>setExpanded(v=>!v)}>{expanded?'Read Less ↑':'Read More ↓'}</button>}</EventSection>}
   {tab==='Organizer'&&<EventSection delay={1050} key={tab} className="event-detail-tab-panel event-panel event-tab-enter"><h3><Building2/>Organizer</h3><p className="event-organizer-name"><strong>{e.organizer}</strong></p>{organizerDescription&&<p>{organizerDescription}</p>}{organizerFacts.map(([label,value])=><div className="event-organizer-fact" key={label}><span>{label}</span><strong>{String(value)}</strong></div>)}{e.content.organizer_source_attribution&&<small className="event-muted">Organizer statistics: {String(e.content.organizer_source_attribution)}</small>}{e.content.organizer_website&&safeHttps(String(e.content.organizer_website))&&<a className="event-outline-action" href={String(e.content.organizer_website)} target="_blank" rel="noopener noreferrer">Visit Organizer Website <ExternalLink/></a>}{!organizerDescription&&!organizerFacts.length&&!e.content.organizer_website&&<p className="event-muted">No additional organizer information is available.</p>}</EventSection>}
   {tab==='Links'&&<EventSection delay={1050} key={tab} className="event-detail-tab-panel event-panel event-tab-enter"><h3><Link2/>Public event links</h3>{publicLinks.length?publicLinks.map((link,index)=><a className="event-public-link" key={index} href={link.url} target="_blank" rel="noopener noreferrer"><span><strong>{link.label||link.kind||'Event link'}</strong><small>{new URL(link.url).hostname.replace(/^www\./,'')}</small></span><ExternalLink/></a>):e.meeting_url&&safeHttps(e.meeting_url)&&e.mode==='ONLINE'?<a className="event-public-link" href={e.meeting_url} target="_blank" rel="noopener noreferrer"><span><strong>Join online meeting</strong><small>Authorized meeting link</small></span><ExternalLink/></a>:<p className="event-muted">No public event links are available.</p>}</EventSection>}
   </div>
   {e.registration&&<EventSection delay={1100} className="event-panel event-registration-pass"><h3>Your registration · {e.registration.status.replaceAll('_',' ')}</h3>{qr&&<img src={qr} alt="Secure registration QR pass" width={240} height={240}/>}</EventSection>}
   {error&&<p role="alert" className="event-error">{error}</p>}
  </main>
  {tenantFullScreen&&!admin&&<footer className="event-detail-actions"><button type="button" disabled={busy} onClick={()=>void run(()=>eventApi.bookmark(e.id,!e.saved))} aria-label={e.saved?'Remove saved event':'Save event'}><Bookmark fill={e.saved?'currentColor':'none'}/><span>{e.saved?'Saved':'Save'}</span></button><button type="button" onClick={()=>downloadText('event.ics',calendarFile(e),'text/calendar')}><CalendarDays/><span>Calendar</span></button><button type="button" className="event-share" onClick={()=>void shareEvent()}><Share2/><span>Share</span></button></footer>}
 </article>;
 return <HomeEntranceContext.Provider value={enteredAt}><EventMotionEnabled.Provider value={tenantFullScreen}>{content}</EventMotionEnabled.Provider></HomeEntranceContext.Provider>;
}
