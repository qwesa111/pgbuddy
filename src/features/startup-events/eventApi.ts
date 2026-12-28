import { supabase } from '../../lib/supabase';
import {normalizeEventPageResponse,normalizeEventResponse,type EventRecord,type Page,type Participant} from './eventModel';
async function rpc<T>(name:string,args:Record<string,unknown>):Promise<T> { const {data,error}=await supabase.rpc(name,args); if(error) throw new Error(error.code==='PGRST202'?'Startup Events is awaiting backend deployment.':error.message); return data as T; }
export const eventApi={
 list:async(filters:Record<string,string>,page=0,admin=false)=>normalizeEventPageResponse(await rpc<unknown>('startup_events_list_v1',{p_filters:filters,p_page:page,p_admin:admin})),
 detail:async(id:string,admin=false)=>normalizeEventResponse(await rpc<unknown>('startup_event_detail_v1',{p_event_id:id,p_admin:admin})),
 save:(event:EventRecord)=>rpc<string>('admin_startup_event_save_v1',{p_event_id:event.id,p_expected_version:event.version,p_document:event}),
 action:(event:EventRecord,action:string,reason:string|null=null)=>rpc<string>('admin_startup_event_action_v1',{p_event_id:event.id,p_expected_version:event.version,p_action:action,p_reason:reason}),
 mediaList:(id:string,admin=false)=>rpc<Array<{id:string;kind:string;caption:string;status:string;created_at?:string}>>('startup_event_media_list_v1',{p_event_id:id,p_admin:admin}),
 setPhotoCover:(eventId:string,mediaId:string)=>rpc<string>('admin_startup_event_photo_cover_v1',{p_event_id:eventId,p_media_id:mediaId}),
 replacePhoto:(eventId:string,newMediaId:string,replaceMediaId:string)=>rpc<string>('admin_startup_event_photo_replace_v1',{p_event_id:eventId,p_new_media_id:newMediaId,p_replace_media_id:replaceMediaId}),
 register:(id:string,key:string)=>rpc('startup_event_register_v1',{p_event_id:id,p_request_key:key}),
 cancel:(id:string)=>rpc('startup_event_cancel_registration_v1',{p_event_id:id}),
 bookmark:(id:string,saved:boolean)=>rpc('startup_event_bookmark_v1',{p_event_id:id,p_saved:saved}),
 track:(id:string,kind:'VIEW'|'EXTERNAL_CLICK')=>rpc<string|null>('startup_event_track_v1',{p_event_id:id,p_kind:kind}),
 preferences:(inApp:boolean,email:boolean)=>rpc('startup_event_preferences_v1',{p_in_app:inApp,p_email:email}),
 summary:(id:string|null=null)=>rpc<Record<string,number>>('admin_startup_summary_v1',{p_event_id:id}),
 breakdown:(id:string|null=null)=>rpc<Record<string,{label:string;value:number}[]>>('admin_startup_breakdown_v1',{p_event_id:id}),
 participants:(id:string|null,search='',status='',page=0)=>rpc<Page<Participant>>('admin_startup_participants_v1',{p_event_id:id,p_search:search,p_status:status,p_page:page}),
 history:(id:string|null,page=0,filters:Record<string,string>={})=>rpc<Page<Record<string,unknown>>>('admin_startup_history_v1',{p_event_id:id,p_page:page,p_filters:filters}),
 checkin:(id:string,credential:string,manual:boolean,identity:boolean,reason:string|null)=>rpc('admin_startup_checkin_v1',{p_event_id:id,p_credential:credential,p_manual:manual,p_identity_verified:identity,p_reason:reason}),
};
