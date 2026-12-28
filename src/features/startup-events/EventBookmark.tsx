import React,{useState} from 'react';
import {Bookmark} from 'lucide-react';
import {eventApi} from './eventApi';
export function EventBookmark({id,saved,onChanged}:{id:string;saved:boolean;onChanged:()=>void}){
 const[busy,setBusy]=useState(false);const[error,setError]=useState('');
 return <><button type="button" className="event-bookmark-action" disabled={busy} aria-pressed={saved} aria-label={saved?'Remove saved event':'Save event'} onClick={()=>{setBusy(true);setError('');void eventApi.bookmark(id,!saved).then(onChanged).catch(e=>setError(e.message)).finally(()=>setBusy(false));}}><Bookmark size={18} fill={saved?'currentColor':'none'}/></button>{error&&<span role="alert" className="event-error">{error}</span>}</>;
}
