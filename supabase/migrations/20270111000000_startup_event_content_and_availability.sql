begin;

create or replace function public._startup_maps_url_v1(p_url text) returns boolean
language sql immutable set search_path=pg_catalog,public as $$
 select coalesce(public._startup_https_v1(p_url),false)
   and position(chr(92) in p_url)=0
   and (
    p_url ~* '^https://(www\.)?google\.com(:443)?/maps([/?#]|$)'
    or p_url ~* '^https://maps\.google\.com(:443)?([/?#]|$)'
    or p_url ~* '^https://maps\.app\.goo\.gl(:443)?([/?#]|$)'
    or p_url ~* '^https://goo\.gl(:443)?/maps([/?#]|$)'
 )
$$;

create or replace function public._startup_availability_v1(e public.startup_events) returns text
language plpgsql stable security definer set search_path=pg_catalog,public as $$
declare external_status text; registration_opens_at timestamptz; registration_closes_at timestamptz;
begin
 if e.cancelled_at is not null or e.ends_at<=now() then return 'CLOSED'; end if;
 if e.source='EXTERNAL' then
  if not e.registration_enabled then return 'CLOSED'; end if;
  registration_opens_at:=nullif(e.content->>'external_registration_opens_at','')::timestamptz;
  registration_closes_at:=nullif(e.content->>'external_registration_closes_at','')::timestamptz;
  if registration_opens_at is not null and now()<registration_opens_at then return 'OPENS_SOON'; end if;
  if registration_closes_at is not null and now()>=registration_closes_at then return 'CLOSED'; end if;
  external_status:=coalesce(nullif(e.content->>'external_availability',''),'UNKNOWN');
  return case external_status
   when 'OPEN' then 'OPEN'
   when 'OPENS_SOON' then 'OPENS_SOON'
   when 'CLOSED' then 'CLOSED'
   when 'SOLD_OUT' then 'SOLD_OUT'
   else 'UNKNOWN'
  end;
 end if;
 if e.price_inr<>0 or not e.registration_enabled or now()>=e.closes_at then return 'CLOSED'; end if;
 if now()<e.opens_at then return 'NOT_OPEN'; end if;
 if e.capacity is not null and (select count(*) from public.startup_event_registrations where event_id=e.id and status='CONFIRMED')>=e.capacity then
  return case when e.waitlist then 'WAITLIST_AVAILABLE' else 'SOLD_OUT' end;
 end if;
 return 'OPEN';
end $$;

create or replace function public._startup_validate_v1(e public.startup_events) returns void
language plpgsql stable set search_path=pg_catalog,public as $$
declare k text; a jsonb; item jsonb; field_name text; max_items integer; external_open timestamptz; external_close timestamptz;
begin
 if not exists(select 1 from pg_timezone_names where name=e.timezone) then raise exception 'Invalid time zone'; end if;
 if nullif(e.content->>'latitude','') is not null and not ((e.content->>'latitude')::numeric between -90 and 90) then raise exception 'Invalid latitude'; end if;
 if nullif(e.content->>'longitude','') is not null and not ((e.content->>'longitude')::numeric between -180 and 180) then raise exception 'Invalid longitude'; end if;
 if (nullif(e.content->>'latitude','') is null)<>(nullif(e.content->>'longitude','') is null) then raise exception 'Latitude and longitude must be supplied together'; end if;
 if nullif(e.content->>'pin_code','') is not null and e.content->>'pin_code' !~ '^[0-9]{6}$' then raise exception 'Invalid PIN code'; end if;
 if e.category not in ('Startup Networking','Hackathons','Investor Meetups','Startup Pitch Competitions','Workshops','Conferences','Incubator Programs','Accelerator Programs','Government Startup Programs','Webinars','Startup Exhibitions','Career Events','Mentorship Programs','Funding Opportunities','Entrepreneurship','AI and Technology','Other') then raise exception 'Invalid category'; end if;
 for k in select jsonb_object_keys(e.content) loop
  if k not in ('short_description','description','organizer_website','tags','venue','address','locality','pin_code','latitude','longitude','maps_url','about','objectives','attendees','eligibility','benefits','skills','agenda','speakers','faqs','contact_email','contact_mobile','contact_person','contact_phones','community_links','organizer_description','organizer_followers','organizer_events_hosted','organizer_hosting_duration','organizer_total_attendees','organizer_source_attribution','terms','cancellation_policy','instructions','source_url','registration_url','platform','attribution','verification','verified_at','verified_by','source_verification_confirmed','external_availability','external_registration_dates_known','external_registration_opens_at','external_registration_closes_at','external_price_type','ticket_price_label','notify_in_app','notify_email') then raise exception 'Unsupported content field: %',k; end if;
  if length(e.content->>k)>12000 then raise exception 'Content field too long: %',k; end if;
  if k not in ('agenda','speakers','faqs','contact_phones','community_links') and jsonb_typeof(e.content->k) not in ('string','null') then raise exception 'Content must be plain text: %',k; end if;
 end loop;
 foreach k in array array['organizer_website','source_url','registration_url'] loop
  if nullif(e.content->>k,'') is not null and not public._startup_https_v1(e.content->>k) then raise exception 'Invalid HTTPS URL: %',k; end if;
 end loop;
 if nullif(e.content->>'maps_url','') is not null and not public._startup_maps_url_v1(e.content->>'maps_url') then raise exception 'Invalid Google Maps URL'; end if;
 if nullif(e.meeting_url,'') is not null and not public._startup_https_v1(e.meeting_url) then raise exception 'Invalid meeting URL'; end if;
 if nullif(e.content->>'contact_email','') is not null and e.content->>'contact_email' !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$' then raise exception 'Invalid contact email'; end if;
 if nullif(e.content->>'contact_mobile','') is not null and e.content->>'contact_mobile' !~ '^\+?[0-9][0-9 ()-]{5,24}$' then raise exception 'Invalid contact phone'; end if;
 if coalesce(e.content->>'external_registration_dates_known','false') not in ('true','false') then raise exception 'Invalid external registration date flag'; end if;
 if coalesce(e.content->>'external_availability','UNKNOWN') not in ('OPEN','OPENS_SOON','CLOSED','SOLD_OUT','UNKNOWN') then raise exception 'Invalid external availability'; end if;
 external_open:=nullif(e.content->>'external_registration_opens_at','')::timestamptz;
 external_close:=nullif(e.content->>'external_registration_closes_at','')::timestamptz;
 if external_open is not null and external_open>=e.ends_at then raise exception 'External registration opening must be before the event ends'; end if;
 if external_close is not null and external_close>e.ends_at then raise exception 'External registration closing must be no later than event end'; end if;
 if external_open is not null and external_close is not null and external_close<=external_open then raise exception 'External registration close must follow its opening'; end if;
 if e.source='EXTERNAL' and coalesce(e.content->>'external_price_type',case when e.price_inr>0 then 'PAID' else 'FREE' end) not in ('FREE','PAID') then raise exception 'Invalid external price type'; end if;
 if e.source='EXTERNAL' and coalesce(e.content->>'external_price_type',case when e.price_inr>0 then 'PAID' else 'FREE' end)='FREE' and e.price_inr<>0 then raise exception 'Free external events must have zero price'; end if;
 if nullif(e.content->>'organizer_followers','') is not null and e.content->>'organizer_followers' !~ '^[0-9]{1,9}$' then raise exception 'Invalid organizer followers count'; end if;
 if nullif(e.content->>'organizer_events_hosted','') is not null and e.content->>'organizer_events_hosted' !~ '^[0-9]{1,9}$' then raise exception 'Invalid organizer events count'; end if;
 if nullif(e.content->>'organizer_total_attendees','') is not null and e.content->>'organizer_total_attendees' !~ '^[0-9]{1,9}$' then raise exception 'Invalid organizer attendees count'; end if;
 if e.content->>'description' ~* '<[[:space:]]*(script|style|iframe|object|embed|svg|math|template)([[:space:]>])'
  or e.content->>'description' ~* '[[:space:]]on[a-z]+[[:space:]]*='
  or e.content->>'description' ~* '(href|src)[[:space:]]*=[^>]*(javascript|data):' then
  raise exception 'Event overview contains unsafe markup';
 end if;
 foreach k in array array['agenda','speakers','faqs','contact_phones','community_links'] loop
  a:=case when e.content->k='null'::jsonb then '[]'::jsonb else coalesce(e.content->k,'[]'::jsonb) end;
  if jsonb_typeof(a)<>'array' then raise exception 'Invalid structured content'; end if;
  max_items:=case when k='contact_phones' then 8 when k='community_links' then 20 else 30 end;
  if jsonb_array_length(a)>max_items then raise exception 'Too many items in section %',k; end if;
  for item in select value from jsonb_array_elements(a) loop
   if jsonb_typeof(item)<>'object' or octet_length(item::text)>3000 then raise exception 'Invalid content item'; end if;
   for field_name in select jsonb_object_keys(item) loop
    if jsonb_typeof(item->field_name)<>'string' or length(item->>field_name)>1000 then raise exception 'Invalid structured text'; end if;
    if (k='agenda' and field_name not in ('title','start_time','end_time','description','speaker'))
     or (k='speakers' and field_name not in ('name','designation','organization','biography','linkedin_url'))
     or (k='faqs' and field_name not in ('question','answer'))
     or (k='contact_phones' and field_name not in ('phone','label'))
     or (k='community_links' and field_name not in ('label','url','kind')) then raise exception 'Invalid structured field'; end if;
   end loop;
   if k='speakers' and nullif(item->>'linkedin_url','') is not null and not public._startup_https_v1(item->>'linkedin_url') then raise exception 'Invalid speaker URL'; end if;
   if k='community_links' and (nullif(btrim(item->>'label'),'') is null or nullif(btrim(item->>'url'),'') is null or not public._startup_https_v1(item->>'url')) then raise exception 'Community links require a label and valid HTTPS URL'; end if;
   if k='contact_phones' and nullif(item->>'phone','') is not null and item->>'phone' !~ '^\+?[0-9][0-9 ()-]{5,24}$' then raise exception 'Invalid contact phone'; end if;
   if k='agenda' and nullif(item->>'start_time','') is not null and (item->>'start_time' !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$' or item->>'end_time' !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$' or item->>'end_time'<=item->>'start_time') then raise exception 'Agenda times must be HH:MM with end after start'; end if;
  end loop;
 end loop;
 if e.publication in ('PUBLISHED','SCHEDULED') then
  if e.source='PG_BUDDY' and e.price_inr<>0 then raise exception 'PG Buddy events must be free'; end if;
  if length(btrim(regexp_replace(regexp_replace(coalesce(e.content->>'description',''),'<[^>]*>','','g'),'&[^;]+;','x','g')))<10 then raise exception 'Event overview required for publication'; end if;
  if nullif(e.content->>'short_description','') is not null and length(e.content->>'short_description')>500 then raise exception 'Event summary exceeds 500 characters'; end if;
  if e.mode<>'ONLINE' and (length(e.city)<2 or length(e.state)<2 or length(coalesce(e.content->>'venue',''))<2) then raise exception 'Venue, city and state required'; end if;
  if (e.source='EXTERNAL' or e.price_inr>0) and not coalesce(public._startup_https_v1(e.content->>'registration_url'),false) then raise exception 'Official registration URL required'; end if;
  if e.source='EXTERNAL' and (
   not coalesce(public._startup_https_v1(coalesce(nullif(e.content->>'source_url',''),nullif(e.content->>'registration_url',''))),false)
   or not (
    coalesce(e.content->>'source_verification_confirmed'='true',false)
    or (coalesce(e.content->>'verification','')='VERIFIED' and nullif(e.content->>'verified_at','') is not null and nullif(e.content->>'verified_by','') is not null)
   )
  ) then raise exception 'Verified official source required'; end if;
 end if;
end $$;

create or replace function public._startup_event_verification_guard_v1() returns trigger
language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare verified_now boolean; source_changed boolean; trusted_verified_at timestamptz; trusted_verified_by uuid;
begin
 verified_now:=coalesce(new.content->>'source_verification_confirmed'='true',false);
 new.content:=new.content-'source_verification_confirmed'-'verification'-'verified_at'-'verified_by';
  if new.source<>'EXTERNAL' then
   if tg_op='UPDATE' and old.source='EXTERNAL' then
    new.content:=jsonb_set(new.content,'{verification}','"UNVERIFIED"'::jsonb,true)-'verified_at'-'verified_by';
   end if;
   return new;
  end if;

 if tg_op='UPDATE' then
  source_changed:=old.source is distinct from new.source
   or old.title is distinct from new.title or old.organizer is distinct from new.organizer
   or old.category is distinct from new.category or old.mode is distinct from new.mode
   or old.city is distinct from new.city or old.state is distinct from new.state
   or old.starts_at is distinct from new.starts_at or old.ends_at is distinct from new.ends_at
   or old.opens_at is distinct from new.opens_at or old.closes_at is distinct from new.closes_at
   or old.timezone is distinct from new.timezone
   or old.price_inr is distinct from new.price_inr
   or old.content->>'short_description' is distinct from new.content->>'short_description'
   or old.content->>'organizer_website' is distinct from new.content->>'organizer_website'
   or old.content->>'source_url' is distinct from new.content->>'source_url'
   or old.content->>'registration_url' is distinct from new.content->>'registration_url'
   or old.content->>'description' is distinct from new.content->>'description'
   or old.content->>'venue' is distinct from new.content->>'venue'
   or old.content->>'address' is distinct from new.content->>'address'
   or old.content->>'locality' is distinct from new.content->>'locality'
   or old.content->>'pin_code' is distinct from new.content->>'pin_code'
   or old.content->>'maps_url' is distinct from new.content->>'maps_url'
   or nullif(btrim(old.content->>'latitude'),'') is distinct from nullif(btrim(new.content->>'latitude'),'')
   or nullif(btrim(old.content->>'longitude'),'') is distinct from nullif(btrim(new.content->>'longitude'),'')
   or nullif(btrim(old.content->>'contact_person'),'') is distinct from nullif(btrim(new.content->>'contact_person'),'')
   or nullif(btrim(old.content->>'contact_email'),'') is distinct from nullif(btrim(new.content->>'contact_email'),'')
   or nullif(btrim(old.content->>'contact_mobile'),'') is distinct from nullif(btrim(new.content->>'contact_mobile'),'')
   or coalesce(nullif(old.content->'contact_phones','null'::jsonb),'[]'::jsonb) is distinct from coalesce(nullif(new.content->'contact_phones','null'::jsonb),'[]'::jsonb)
   or coalesce(nullif(old.content->'community_links','null'::jsonb),'[]'::jsonb) is distinct from coalesce(nullif(new.content->'community_links','null'::jsonb),'[]'::jsonb)
   or old.content->>'external_availability' is distinct from new.content->>'external_availability'
   or old.content->>'external_registration_opens_at' is distinct from new.content->>'external_registration_opens_at'
   or old.content->>'external_registration_closes_at' is distinct from new.content->>'external_registration_closes_at'
   or old.content->>'external_price_type' is distinct from new.content->>'external_price_type'
   or old.content->>'ticket_price_label' is distinct from new.content->>'ticket_price_label';
 else
  source_changed:=true;
 end if;

 if tg_op='UPDATE' and source_changed and old.publication in ('PUBLISHED','SCHEDULED') and not verified_now then
  raise exception 'Re-verify the official source before changing a published event';
 end if;

 if verified_now then
  if auth.uid() is null then raise exception 'Authenticated source verification required'; end if;
  new.content:=jsonb_set(jsonb_set(jsonb_set(new.content,'{verification}','"VERIFIED"'::jsonb,true),'{verified_at}',to_jsonb(now()::text),true),'{verified_by}',to_jsonb(auth.uid()::text),true);
 elsif tg_op='UPDATE' and not source_changed then
  if old.content ? 'verification' then new.content:=jsonb_set(new.content,'{verification}',old.content->'verification',true); else new.content:=new.content-'verification'; end if;
  if old.content ? 'verified_at' then new.content:=jsonb_set(new.content,'{verified_at}',old.content->'verified_at',true); else new.content:=new.content-'verified_at'; end if;
  if old.content ? 'verified_by' then new.content:=jsonb_set(new.content,'{verified_by}',old.content->'verified_by',true); else new.content:=new.content-'verified_by'; end if;
 else
  new.content:=jsonb_set(new.content,'{verification}','"UNVERIFIED"'::jsonb,true)-'verified_at'-'verified_by';
 end if;

 if new.source='EXTERNAL' and new.publication in ('PUBLISHED','SCHEDULED') and new.cancelled_at is null then
  trusted_verified_at:=nullif(btrim(coalesce(new.content->>'verified_at','')),'')::timestamptz;
  trusted_verified_by:=nullif(btrim(coalesce(new.content->>'verified_by','')),'')::uuid;
  if coalesce(new.content->>'verification','')<>'VERIFIED'
   or trusted_verified_at is null
   or trusted_verified_at>now()
   or trusted_verified_by is null then
   raise exception 'External publication requires trusted source verification metadata';
  end if;
 end if;
 return new;
end $$;

drop trigger if exists startup_event_verification_guard_m45 on public.startup_events;
create trigger startup_event_verification_guard_m45
before insert or update on public.startup_events
for each row execute function public._startup_event_verification_guard_v1();

create or replace function public.startup_events_list_v1(p_filters jsonb default '{}',p_page integer default 0,p_admin boolean default false) returns jsonb
language plpgsql stable security definer set search_path=pg_catalog,public,auth as $$
declare u uuid:=public._startup_actor_v1(p_admin); result jsonb;
begin
 if p_filters is null or jsonb_typeof(p_filters)<>'object' or octet_length(p_filters::text)>4000 or p_page is null or p_page not between 0 and 10000 then raise exception 'Invalid filters or page'; end if;
 with filtered as (
 select e.* from public.startup_events e where
 (p_admin or (public._startup_visible_v1(e,u) and case when p_filters->>'surface'='explore' then e.show_explore else e.show_events end)
 or (p_filters->>'collection'='registrations' and exists(select 1 from public.startup_event_registrations r where r.event_id=e.id and r.user_id=u)))
 and (coalesce(p_filters->>'search','')='' or e.title ilike '%'||(p_filters->>'search')||'%' or e.organizer ilike '%'||(p_filters->>'search')||'%')
 and (coalesce(p_filters->>'source','')='' or e.source=p_filters->>'source')
 and (coalesce(p_filters->>'category','')='' or e.category=p_filters->>'category')
 and (coalesce(p_filters->>'city','')='' or lower(e.city)=lower(p_filters->>'city'))
 and (coalesce(p_filters->>'state','')='' or lower(e.state)=lower(p_filters->>'state'))
 and (coalesce(p_filters->>'mode','')='' or e.mode=p_filters->>'mode')
 and (coalesce(p_filters->>'audience','')='' or e.audience=p_filters->>'audience')
 and (coalesce(p_filters->>'publication','')='' or (case when e.publication='SCHEDULED' and e.publish_at<=now() then 'PUBLISHED' else e.publication end)=p_filters->>'publication')
 and (coalesce(p_filters->>'event_status','')='' or public._startup_event_state_v1(e)=p_filters->>'event_status')
 and (coalesce(p_filters->>'availability','')='' or public._startup_availability_v1(e)=p_filters->>'availability')
 and (
  coalesce(p_filters->>'price','')=''
  or (p_filters->>'price'='FREE' and case when e.source='EXTERNAL'
   then coalesce(nullif(e.content->>'external_price_type',''),case when e.price_inr>0 then 'PAID' else 'FREE' end)='FREE'
   else e.price_inr=0 end)
  or (p_filters->>'price'='PAID' and case when e.source='EXTERNAL'
   then coalesce(nullif(e.content->>'external_price_type',''),case when e.price_inr>0 then 'PAID' else 'FREE' end)='PAID'
   else e.price_inr>0 end)
 )
 and (coalesce(p_filters->>'featured','')='' or e.featured=(p_filters->>'featured')::boolean)
 and (nullif(p_filters->>'from','') is null or e.starts_at>=((p_filters->>'from')::date::timestamp at time zone 'Asia/Kolkata'))
 and (nullif(p_filters->>'to','') is null or e.starts_at<(((p_filters->>'to')::date+1)::timestamp at time zone 'Asia/Kolkata'))
 and (nullif(p_filters->>'created_from','') is null or e.created_at>=((p_filters->>'created_from')::date::timestamp at time zone 'Asia/Kolkata'))
 and (nullif(p_filters->>'created_to','') is null or e.created_at<(((p_filters->>'created_to')::date+1)::timestamp at time zone 'Asia/Kolkata'))
 and (coalesce(p_filters->>'collection','')<>'saved' or exists(select 1 from public.startup_event_bookmarks b where b.event_id=e.id and b.user_id=u))
 and (coalesce(p_filters->>'collection','')<>'registrations' or exists(select 1 from public.startup_event_registrations r where r.event_id=e.id and r.user_id=u))
 and (nullif(p_filters->>'radius','') is null or
 ((p_filters->>'radius')::integer in (5,25,50,100) and nullif(e.content->>'latitude','') is not null and nullif(e.content->>'longitude','') is not null and
 6371*2*asin(sqrt(least(1.0,power(sin(radians((e.content->>'latitude')::double precision-(p_filters->>'latitude')::double precision)/2),2)+cos(radians((p_filters->>'latitude')::double precision))*cos(radians((e.content->>'latitude')::double precision))*power(sin(radians((e.content->>'longitude')::double precision-(p_filters->>'longitude')::double precision)/2),2))))<=(p_filters->>'radius')::integer))
 ), page as (select * from filtered order by
 case when p_filters->>'sort'='created' then created_at end desc, starts_at,id limit 24 offset p_page*24)
 select jsonb_build_object('items',coalesce((select jsonb_agg(public._startup_card_v1(page)) from page),'[]'),
 'total',(select count(*) from filtered),'server_time',now()) into result;
 return result;
end $$;

create or replace function public.startup_event_track_v1(p_event_id uuid,p_kind text) returns text
language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare u uuid:=public._startup_actor_v1(false); e public.startup_events; current_availability text; official_url text;
begin
 perform public._startup_rate_v1(u);
 select * into e from public.startup_events where id=p_event_id;
 if e.id is null or not public._startup_visible_v1(e,u) or p_kind is null or p_kind not in ('VIEW','EXTERNAL_CLICK') then raise exception 'Invalid tracking request'; end if;
 if p_kind='EXTERNAL_CLICK' then
  current_availability:=public._startup_availability_v1(e);
  official_url:=case when current_availability='OPEN'
   then coalesce(nullif(e.content->>'registration_url',''),nullif(e.content->>'source_url',''))
   else coalesce(nullif(e.content->>'source_url',''),nullif(e.content->>'registration_url','')) end;
  if e.source<>'EXTERNAL' or current_availability not in ('OPEN','UNKNOWN') or not coalesce(public._startup_https_v1(official_url),false) then
   raise exception 'External registration unavailable';
  end if;
 end if;
 insert into public.startup_event_analytics(event_id,user_id,kind,day)
 values(e.id,u,p_kind,(now() at time zone 'Asia/Kolkata')::date) on conflict do nothing;
 return case when p_kind='EXTERNAL_CLICK' then official_url else null end;
end $$;

revoke all on function public._startup_maps_url_v1(text) from public,anon,authenticated;
revoke all on function public._startup_event_verification_guard_v1() from public,anon,authenticated;

commit;
