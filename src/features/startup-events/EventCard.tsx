import React from 'react';
import {CalendarDays,MapPin,Ticket} from 'lucide-react';
import {availabilityLabel,eventStateLabel,modeLabel,normalizeEventResponse,priceLabel,sourceLabel,type EventRecord} from './eventModel';
import {HomeSection,HomeText} from '../../pages/tenant/tenantHomeMotion';
import {EventBanner} from './EventMedia';

function eventDate(value:string,timeZone:string){
 return new Intl.DateTimeFormat('en-IN',{timeZone,day:'numeric',month:'short',year:'numeric',hour:'numeric',minute:'2-digit'}).format(new Date(value));
}

export function EventCard({event:rawEvent,onOpen,children,index=0,animate=false,entranceDelay=750}:{event:EventRecord;onOpen:()=>void;children?:React.ReactNode;index?:number;animate?:boolean;entranceDelay?:number}){
 const event=normalizeEventResponse(rawEvent);
 const location=event.mode==='ONLINE'?'Online event':[event.city,event.state].filter(Boolean).join(', ')||'Location details available';
 const summary=String(event.short_description||event.content?.short_description||'');
 const content=<article className={`event-card event-card-enter event-card-${index%2===0?'left':'right'}`}>
  <div className="event-card-visual"><EventBanner id={event.banner_id} title={event.title}/><div className="event-card-badges">
   <span className="event-badge">{sourceLabel(event.source)}</span>{event.featured&&<span className="event-badge event-featured">Featured</span>}
  </div>{children&&<div className="event-card-save">{children}</div>}</div>
  <div className="event-card-body">
   <div className="event-row"><span className="event-muted">{event.category}</span><span className="event-state">{eventStateLabel(event.event_status)}</span></div>
   <h2>{animate?<HomeText>{event.title}</HomeText>:event.title}</h2><p className="event-card-organizer">{event.organizer}</p>
   {summary&&<p className="event-card-summary">{summary}</p>}
   <div className="event-card-facts"><span><CalendarDays size={16}/>{eventDate(event.starts_at,event.timezone)}</span><span><MapPin size={16}/>{location} · {modeLabel(event.mode)}</span><span><Ticket size={16}/>{priceLabel(event)}</span></div>
   <p className={`event-availability event-availability-${event.availability.toLowerCase()}`}>{availabilityLabel(event.availability)}</p>
   <div className="event-row event-card-actions"><button type="button" className="event-primary" onClick={onOpen}>View Event</button></div>
  </div>
 </article>;
 return animate?<HomeSection delay={entranceDelay+Math.min(index,5)*55} className={`event-card-reveal event-reveal-${index%2===0?'left':'right'}`}>{content}</HomeSection>:content;
}
