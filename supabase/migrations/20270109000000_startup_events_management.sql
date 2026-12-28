-- M43. Local review artifact only; reconcile hosted history before applying.
begin;

create table public.startup_events (
 id uuid primary key default gen_random_uuid(),
 version integer not null default 1 check(version > 0),
 title text not null check(length(btrim(title)) between 2 and 160),
 source text not null check(source in ('PG_BUDDY','EXTERNAL')),
 category text not null check(length(category) between 1 and 80),
 organizer text not null check(length(btrim(organizer)) between 2 and 160),
 mode text not null check(mode in ('ONLINE','OFFLINE','HYBRID')),
 city text not null default '' check(length(city)<=80),
 state text not null default '' check(length(state)<=80),
 starts_at timestamptz not null,
 ends_at timestamptz not null,
 opens_at timestamptz not null,
 closes_at timestamptz not null,
 timezone text not null default 'Asia/Kolkata',
 price_inr numeric(12,2) not null default 0 check(price_inr>=0),
 capacity integer check(capacity between 1 and 1000000),
 waitlist boolean not null default true,
 registration_enabled boolean not null default true,
 audience text not null default 'ALL' check(audience in ('ALL','TENANT','PG_OWNER')),
 show_events boolean not null default true,
 show_explore boolean not null default true,
 featured boolean not null default false,
 publication text not null default 'DRAFT' check(publication in ('DRAFT','SCHEDULED','PUBLISHED','UNPUBLISHED','ARCHIVED')),
 publish_at timestamptz,
 ever_published boolean not null default false,
 cancelled_at timestamptz,
 cancellation_reason text check(length(cancellation_reason)<=1000),
 content jsonb not null default '{}' check(jsonb_typeof(content)='object' and octet_length(content::text)<=64000),
 meeting_url text,
 created_by uuid not null references public.profiles(id),
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 check(ends_at>starts_at and opens_at<closes_at and closes_at<=ends_at),
 check(publication<>'SCHEDULED' or publish_at is not null)
);
create table public.startup_event_registrations (
 id uuid primary key default gen_random_uuid(),
 event_id uuid not null references public.startup_events(id),
 user_id uuid not null references public.profiles(id),
 status text not null check(status in ('CONFIRMED','WAITLISTED','CANCELLED')),
 pass_token uuid not null default gen_random_uuid() unique,
 request_key uuid not null,
 checked_in_at timestamptz,
 checked_in_by uuid references public.profiles(id),
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 unique(event_id,user_id), unique(user_id,request_key)
);
create table public.startup_event_bookmarks (
 event_id uuid not null references public.startup_events(id),
 user_id uuid not null references public.profiles(id),
 created_at timestamptz not null default now(), primary key(event_id,user_id)
);
create table public.startup_event_audit_events (
 id uuid primary key default gen_random_uuid(), event_id uuid not null,
 actor_id uuid not null references public.profiles(id), action text not null,
 previous_state jsonb not null default '{}', updated_state jsonb not null default '{}',
 reason text check(length(reason)<=1000), created_at timestamptz not null default now()
);
create table public.startup_event_analytics (
 event_id uuid not null references public.startup_events(id),
 user_id uuid not null references public.profiles(id),
 kind text not null check(kind in ('VIEW','EXTERNAL_CLICK')),
 day date not null default (now() at time zone 'Asia/Kolkata')::date,
 primary key(event_id,user_id,kind,day)
);
-- Explicit opt-in; no assumptions about consent from Auth metadata.
create table public.startup_event_preferences (
 user_id uuid primary key references public.profiles(id),
 in_app boolean not null default false, email boolean not null default false,
 consent_at timestamptz not null default now()
);
create table public.startup_event_media (
 id uuid primary key default gen_random_uuid(), event_id uuid not null references public.startup_events(id),
 request_key uuid not null unique, kind text not null check(kind in ('BANNER','LOGO','SPEAKER','GALLERY')),
 caption text not null default '' check(length(caption)<=160),
 mime text not null check(mime in ('image/jpeg','image/png','image/webp')),
 bytes integer not null check(bytes between 1 and 5242880),
 sha256 text not null check(sha256 ~ '^[a-f0-9]{64}$'),
 upload_key text not null unique, object_key text not null unique,
 status text not null default 'PENDING' check(status in ('PENDING','FINALIZING','VERIFIED','REMOVED','CLEANING','DELETED')),
 upload_expires_at timestamptz not null default now()+interval '5 minutes',
 claim_token uuid, claim_expires_at timestamptz,
 created_by uuid not null references public.profiles(id), created_at timestamptz not null default now(),
 verified_at timestamptz, removed_at timestamptz, staging_cleaned boolean not null default false
);
create index startup_event_media_event_idx on public.startup_event_media(event_id,status,created_at);
create index startup_event_media_cleanup_idx on public.startup_event_media(status,upload_expires_at,claim_expires_at);
create table public.startup_event_rate_limits (
 user_id uuid primary key references public.profiles(id), window_at timestamptz not null, requests integer not null
);
-- Delivery receipts/outbox reuse app_notifications for the actual in-app message.
create table public.startup_event_deliveries (
 id uuid primary key default gen_random_uuid(), event_id uuid not null references public.startup_events(id),
 user_id uuid not null references public.profiles(id), kind text not null, body text not null,
 lifecycle_id text not null check(length(lifecycle_id) between 3 and 128),
 email_status text not null check(email_status in ('DISABLED','QUEUED','SENDING','SENT','FAILED')),
 attempts integer not null default 0, claim_token uuid, claim_expires_at timestamptz,
 created_at timestamptz not null default now(), sent_at timestamptz,
 unique(event_id,user_id,kind,lifecycle_id)
);
create index startup_event_delivery_queue_idx on public.startup_event_deliveries(email_status,created_at);

create function public._startup_rate_v1(p_user uuid) returns void language plpgsql security definer set search_path=pg_catalog,public as $$
declare n integer;
begin
 insert into public.startup_event_rate_limits values(p_user,now(),1) on conflict(user_id) do update set
 requests=case when startup_event_rate_limits.window_at<now()-interval '1 minute' then 1 else startup_event_rate_limits.requests+1 end,
 window_at=case when startup_event_rate_limits.window_at<now()-interval '1 minute' then now() else startup_event_rate_limits.window_at end returning requests into n;
 if n>120 then raise exception 'Too many event requests. Try again in a minute.'; end if;
end $$;
create index startup_events_discovery_idx on public.startup_events(publication,starts_at,id);
create index startup_events_location_idx on public.startup_events(state,city,starts_at);
create index startup_events_source_idx on public.startup_events(source,category,starts_at);
create index startup_event_registration_queue_idx on public.startup_event_registrations(event_id,status,created_at,id);
create index startup_event_registration_user_idx on public.startup_event_registrations(user_id,created_at desc,id);
create index startup_event_bookmark_user_idx on public.startup_event_bookmarks(user_id,created_at desc);
create index startup_event_audit_time_idx on public.startup_event_audit_events(event_id,created_at desc,id);

create function public._startup_actor_v1(p_admin boolean default false) returns uuid
language plpgsql stable security definer set search_path=pg_catalog,public,auth as $$
begin
 if p_admin is null or auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if p_admin then return public._property_review_require_admin_v1(); end if;
 if not exists(select 1 from public.profiles p join public.user_roles r on r.user_id=p.id
   where p.id=auth.uid() and p.account_status='ACTIVE' and p.registration_status='COMPLETED' and r.role in ('TENANT','OWNER'))
 then raise exception 'Active Tenant or Owner required' using errcode='42501'; end if;
 return auth.uid();
end $$;

create function public._startup_https_v1(p_url text) returns boolean
language sql immutable set search_path=pg_catalog as $$
 select p_url is not null and length(p_url)<=2048 and p_url ~ '^https://[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?)+(:443)?([/?#][^[:space:]\\]*)?$'
 and p_url !~* '^https://(localhost|127\.|10\.|192\.168\.|169\.254\.|172\.(1[6-9]|2[0-9]|3[01])\.)'
$$;

create function public._startup_visible_v1(e public.startup_events,p_user uuid) returns boolean
language sql stable security definer set search_path=pg_catalog,public as $$
 select (e.publication='PUBLISHED' or (e.publication='SCHEDULED' and e.publish_at<=now()))
 and (e.audience='ALL' or exists(
   select 1 from public.user_roles r
   where r.user_id=p_user
   and (
     (e.audience='PG_OWNER' and r.role='OWNER')
     or (e.audience='TENANT' and r.role='TENANT')
   )
 ))
$$;

create function public._startup_event_state_v1(e public.startup_events) returns text
language sql stable set search_path=pg_catalog as $$
 select case when e.cancelled_at is not null then 'CANCELLED' when now()<e.starts_at then 'UPCOMING' when now()<e.ends_at then 'ONGOING' else 'COMPLETED' end
$$;
create function public._startup_availability_v1(e public.startup_events) returns text
language sql stable security definer set search_path=pg_catalog,public as $$
 select case when e.cancelled_at is not null or not e.registration_enabled or now()>=e.closes_at then 'CLOSED'
 when now()<e.opens_at then 'NOT_OPEN'
 when e.source='PG_BUDDY' and e.price_inr=0 and e.capacity is not null and
 (select count(*) from public.startup_event_registrations where event_id=e.id and status='CONFIRMED')>=e.capacity
 then case when e.waitlist then 'WAITLIST_AVAILABLE' else 'SOLD_OUT' end else 'OPEN' end
$$;
create function public._startup_card_v1(e public.startup_events) returns jsonb
language sql stable security definer set search_path=pg_catalog,public as $$
 select jsonb_build_object('id',e.id,'version',e.version,'title',e.title,'source',e.source,'category',e.category,
 'organizer',e.organizer,'mode',e.mode,'city',e.city,'state',e.state,'starts_at',e.starts_at,'ends_at',e.ends_at,
 'closes_at',e.closes_at,'timezone',e.timezone,'price_inr',e.price_inr,'featured',e.featured,
 'publication',case when e.publication='SCHEDULED' and e.publish_at<=now() then 'PUBLISHED' else e.publication end,
 'event_status',public._startup_event_state_v1(e),'availability',public._startup_availability_v1(e),
 'short_description',e.content->>'short_description','cancellation_reason',e.cancellation_reason,
 'banner_id',(select id from public.startup_event_media where event_id=e.id and kind='BANNER' and status='VERIFIED' order by created_at desc limit 1),
 'created_at',e.created_at,'registration_count',(select count(*) from public.startup_event_registrations where event_id=e.id and status='CONFIRMED'),
 'external_clicks',(select count(*) from public.startup_event_analytics where event_id=e.id and kind='EXTERNAL_CLICK'),
 'saved',exists(select 1 from public.startup_event_bookmarks where event_id=e.id and user_id=auth.uid()))
$$;

create function public.startup_events_list_v1(p_filters jsonb default '{}',p_page integer default 0,p_admin boolean default false) returns jsonb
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
 and (coalesce(p_filters->>'price','')='' or (p_filters->>'price'='FREE' and e.price_inr=0) or (p_filters->>'price'='PAID' and e.price_inr>0))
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

create function public.startup_event_detail_v1(p_event_id uuid,p_admin boolean default false) returns jsonb
language plpgsql stable security definer set search_path=pg_catalog,public,auth as $$
declare u uuid:=public._startup_actor_v1(p_admin); e public.startup_events; r public.startup_event_registrations;
begin
 select * into e from public.startup_events where id=p_event_id;
 select * into r from public.startup_event_registrations where event_id=p_event_id and user_id=u;
 if e.id is null or (not p_admin and not public._startup_visible_v1(e,u) and r.id is null) then raise exception 'Event unavailable' using errcode='42501'; end if;
 return public._startup_card_v1(e)||jsonb_build_object('content',e.content,'opens_at',e.opens_at,
 'capacity',e.capacity,'waitlist',e.waitlist,'registration_enabled',e.registration_enabled,'audience',e.audience,
 'show_events',e.show_events,'show_explore',e.show_explore,'publish_at',e.publish_at,
 'meeting_url',case when p_admin or (r.status='CONFIRMED' and e.cancelled_at is null) then e.meeting_url else null end,
 'registration',case when r.id is null then null else to_jsonb(r)-'user_id'-'request_key'-'checked_in_by' end);
end $$;

create function public._startup_validate_v1(e public.startup_events) returns void
language plpgsql stable set search_path=pg_catalog,public as $$
declare k text; a jsonb; item jsonb; field_name text;
begin
 if not exists(select 1 from pg_timezone_names where name=e.timezone) then raise exception 'Invalid time zone'; end if;
 if nullif(e.content->>'verified_at','') is not null and (e.content->>'verified_at')::date>current_date then raise exception 'Verification date cannot be in the future'; end if;
 if nullif(e.content->>'latitude','') is not null and not ((e.content->>'latitude')::numeric between -90 and 90) then raise exception 'Invalid latitude'; end if;
 if nullif(e.content->>'longitude','') is not null and not ((e.content->>'longitude')::numeric between -180 and 180) then raise exception 'Invalid longitude'; end if;
 if nullif(e.content->>'pin_code','') is not null and e.content->>'pin_code' !~ '^[0-9]{6}$' then raise exception 'Invalid PIN code'; end if;
 if e.category not in ('Startup Networking','Hackathons','Investor Meetups','Startup Pitch Competitions','Workshops','Conferences','Incubator Programs','Accelerator Programs','Government Startup Programs','Webinars','Startup Exhibitions','Career Events','Mentorship Programs','Funding Opportunities','Entrepreneurship','AI and Technology','Other') then raise exception 'Invalid category'; end if;
 for k in select jsonb_object_keys(e.content) loop
 if k not in ('short_description','description','organizer_website','tags','venue','address','locality','pin_code','latitude','longitude','maps_url','about','objectives','attendees','eligibility','benefits','skills','agenda','speakers','faqs','contact_email','contact_mobile','terms','cancellation_policy','instructions','source_url','registration_url','platform','attribution','verification','verified_at','notify_in_app','notify_email') then raise exception 'Unsupported content field: %',k; end if;
 if length(e.content->>k)>12000 then raise exception 'Content field too long: %',k; end if;
 if k not in ('agenda','speakers','faqs') and jsonb_typeof(e.content->k)<>'string' then raise exception 'Content must be plain text: %',k; end if;
 end loop;
 foreach k in array array['organizer_website','maps_url','source_url','registration_url'] loop
 if nullif(e.content->>k,'') is not null and not public._startup_https_v1(e.content->>k) then raise exception 'Invalid HTTPS URL: %',k; end if;
 end loop;
 if nullif(e.meeting_url,'') is not null and not public._startup_https_v1(e.meeting_url) then raise exception 'Invalid meeting URL'; end if;
 foreach k in array array['agenda','speakers','faqs'] loop
 a:=coalesce(e.content->k,'[]');
 if jsonb_typeof(a)<>'array' then raise exception 'Invalid structured content'; end if;
 if jsonb_array_length(a)>30 then raise exception 'Maximum 30 items per section'; end if;
 for item in select value from jsonb_array_elements(a) loop
 if jsonb_typeof(item)<>'object' or octet_length(item::text)>3000 then raise exception 'Invalid content item'; end if;
 for field_name in select jsonb_object_keys(item) loop
 if jsonb_typeof(item->field_name)<>'string' or length(item->>field_name)>1000 then raise exception 'Invalid structured text'; end if;
 if (k='agenda' and field_name not in ('title','start_time','end_time','description','speaker')) or (k='speakers' and field_name not in ('name','designation','organization','biography','linkedin_url')) or (k='faqs' and field_name not in ('question','answer')) then raise exception 'Invalid structured field'; end if;
 end loop;
 if k='speakers' and nullif(item->>'linkedin_url','') is not null and not public._startup_https_v1(item->>'linkedin_url') then raise exception 'Invalid speaker URL'; end if;
 if k='agenda' and nullif(item->>'start_time','') is not null and (item->>'start_time' !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$' or item->>'end_time' !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$' or item->>'end_time'<=item->>'start_time') then raise exception 'Agenda times must be HH:MM with end after start'; end if;
 end loop;
 end loop;
 if e.publication in ('PUBLISHED','SCHEDULED') then
 if length(coalesce(e.content->>'short_description','')) not between 10 and 500 or length(coalesce(e.content->>'description',''))<10 then raise exception 'Descriptions required for publication'; end if;
 if e.mode<>'ONLINE' and (length(e.city)<2 or length(coalesce(e.content->>'venue',''))<2) then raise exception 'City and venue required'; end if;
 if (e.source='EXTERNAL' or e.price_inr>0) and not public._startup_https_v1(e.content->>'registration_url') then raise exception 'Official registration URL required'; end if;
 if e.source='EXTERNAL' and (not public._startup_https_v1(e.content->>'source_url') or coalesce(e.content->>'verification','')<>'VERIFIED' or nullif(e.content->>'verified_at','') is null) then raise exception 'Verified official source required'; end if;
 end if;
end $$;

create function public.admin_startup_event_save_v1(p_event_id uuid,p_expected_version integer,p_document jsonb) returns uuid
language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare u uuid:=public._startup_actor_v1(true); e public.startup_events; old public.startup_events; n bigint;
begin
 if p_event_id is null or p_expected_version is null or p_document is null or jsonb_typeof(p_document)<>'object' or octet_length(p_document::text)>70000 then raise exception 'Invalid event document'; end if;
 perform pg_advisory_xact_lock(hashtextextended(p_event_id::text,43));
 select * into old from public.startup_events where id=p_event_id for update;
 if (old.id is null and p_expected_version<>0) or (old.id is not null and old.version<>p_expected_version) then raise exception 'Event changed. Reload before saving.' using errcode='40001'; end if;
 e:=jsonb_populate_record(null::public.startup_events,p_document);
 e.id:=p_event_id; e.created_by:=coalesce(old.created_by,u); e.created_at:=coalesce(old.created_at,now()); e.updated_at:=now(); e.version:=coalesce(old.version,0)+1;
 e.publication:=coalesce(old.publication,'DRAFT'); e.ever_published:=coalesce(old.ever_published,false); e.cancelled_at:=old.cancelled_at; e.cancellation_reason:=old.cancellation_reason;
 if e.source='PG_BUDDY' and e.price_inr<>0 then raise exception 'PG Buddy events must be free'; end if;
 perform public._startup_validate_v1(e);
 select count(*) into n from public.startup_event_registrations where event_id=e.id and status='CONFIRMED';
 if e.capacity is not null and e.capacity<n then raise exception 'Capacity is below confirmed registrations'; end if;
 if exists(select 1 from public.startup_event_registrations where event_id=e.id) and (e.source is distinct from old.source or e.price_inr is distinct from old.price_inr or e.audience is distinct from old.audience) then raise exception 'Source, pricing and audience are locked after registration'; end if;
 if old.id is null then insert into public.startup_events select e.*;
 else update public.startup_events set (version,title,source,category,organizer,mode,city,state,starts_at,ends_at,opens_at,closes_at,timezone,price_inr,capacity,waitlist,registration_enabled,audience,show_events,show_explore,featured,publish_at,content,meeting_url,updated_at)=
 (e.version,e.title,e.source,e.category,e.organizer,e.mode,e.city,e.state,e.starts_at,e.ends_at,e.opens_at,e.closes_at,e.timezone,e.price_inr,e.capacity,e.waitlist,e.registration_enabled,e.audience,e.show_events,e.show_explore,e.featured,e.publish_at,e.content,e.meeting_url,e.updated_at) where id=e.id; end if;
 insert into public.startup_event_audit_events(event_id,actor_id,action,previous_state,updated_state) values(e.id,u,case when old.id is null then 'CREATED' when old.starts_at<>e.starts_at then 'RESCHEDULED' else 'UPDATED' end,
 jsonb_build_object('version',old.version,'starts_at',old.starts_at),jsonb_build_object('version',e.version,'starts_at',e.starts_at));
 if old.id is not null then perform public._startup_promote_v1(e.id); end if;
 return e.id;
end $$;

create function public.admin_startup_event_action_v1(p_event_id uuid,p_expected_version integer,p_action text,p_reason text default null) returns uuid
language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare u uuid:=public._startup_actor_v1(true); e public.startup_events; old jsonb; new_id uuid;
begin
 select * into e from public.startup_events where id=p_event_id for update;
 if e.id is null or p_expected_version is null or e.version<>p_expected_version then raise exception 'Event changed or missing. Reload.'; end if;
 if p_action is null or p_action not in ('PUBLISH','SCHEDULE','UNPUBLISH','CANCEL','ARCHIVE','DELETE','FEATURE','UNFEATURE','DUPLICATE') then raise exception 'Invalid action'; end if;
 if p_action in ('CANCEL','ARCHIVE') and (p_reason is null or length(btrim(p_reason)) not between 3 and 1000) then raise exception 'Reason required'; end if;
 old:=jsonb_build_object('publication',e.publication,'featured',e.featured,'cancelled_at',e.cancelled_at);
 if p_action='DUPLICATE' then
 new_id:=gen_random_uuid(); e.id:=new_id; e.title:=left(e.title,150)||' (copy)'; e.version:=1; e.publication:='DRAFT'; e.ever_published:=false; e.cancelled_at:=null; e.cancellation_reason:=null; e.featured:=false; e.publish_at:=null; e.created_by:=u; e.created_at:=now(); e.updated_at:=now();
 insert into public.startup_events select e.*;
 elsif p_action='DELETE' then
 if e.publication<>'DRAFT' or e.ever_published or exists(select 1 from public.startup_event_registrations where event_id=e.id) or exists(select 1 from public.startup_event_analytics where event_id=e.id) or exists(select 1 from public.startup_event_media where event_id=e.id and status<>'DELETED') then raise exception 'Only unused drafts with cleaned media can be deleted'; end if;
 delete from public.startup_event_media where event_id=e.id and status='DELETED';
 delete from public.startup_event_bookmarks where event_id=e.id;
 delete from public.startup_events where id=e.id;
 else
 if p_action in ('PUBLISH','SCHEDULE') then
 if e.cancelled_at is not null or e.ends_at<=now() then raise exception 'Cancelled or completed event cannot be published'; end if;
 if e.source='PG_BUDDY' and e.price_inr<>0 then raise exception 'PG Buddy events must be free; paid PG Buddy publication is not available'; end if;
 e.publication:=case when p_action='PUBLISH' then 'PUBLISHED' else 'SCHEDULED' end;
 if p_action='SCHEDULE' and (e.publish_at is null or e.publish_at<=now() or e.publish_at>=e.starts_at) then raise exception 'Schedule must be in the future before event start'; end if;
 perform public._startup_validate_v1(e); e.ever_published:=true;
 elsif p_action='UNPUBLISH' then e.publication:='UNPUBLISHED';
 elsif p_action='ARCHIVE' then e.publication:='ARCHIVED';
 elsif p_action='CANCEL' then e.cancelled_at:=coalesce(e.cancelled_at,now()); e.cancellation_reason:=p_reason;
 else e.featured:=(p_action='FEATURE'); end if;
 update public.startup_events set publication=e.publication,ever_published=e.ever_published,cancelled_at=e.cancelled_at,cancellation_reason=e.cancellation_reason,featured=e.featured,version=version+1,updated_at=now() where id=e.id;
 end if;
 insert into public.startup_event_audit_events(event_id,actor_id,action,previous_state,updated_state,reason) values(e.id,u,p_action,old,jsonb_build_object('publication',e.publication,'featured',e.featured,'cancelled_at',e.cancelled_at),p_reason);
 if p_action='PUBLISH' then perform public._startup_promote_v1(e.id); end if;
 return e.id;
end $$;

create function public._startup_notify_v1(p_user uuid,p_event uuid,p_kind text,p_lifecycle_id text,p_body text) returns void
language plpgsql security definer set search_path=pg_catalog,public as $$
declare receipt uuid; preference public.startup_event_preferences; e public.startup_events; participant_role text; notification_title text;
begin
 if p_lifecycle_id is null or length(p_lifecycle_id) not between 3 and 128 or p_kind is null or length(p_kind)>80 then raise exception 'Invalid notification lifecycle'; end if;
 select * into preference from public.startup_event_preferences where user_id=p_user;
 select * into e from public.startup_events where id=p_event;
 if preference.user_id is null then return; end if;
 select ur.role into participant_role from public.user_roles ur
 where ur.user_id=p_user and ur.role in ('OWNER','TENANT')
 and (e.audience='ALL'
   or (e.audience='PG_OWNER' and ur.role='OWNER')
   or (e.audience='TENANT' and ur.role='TENANT'))
 order by case ur.role when 'OWNER' then 1 when 'TENANT' then 2 else 3 end,ur.role
 limit 1;
 if participant_role is null then return; end if;
 notification_title:=case
  when p_kind='PROMOTED' then 'Startup Events: Seat confirmed'
  when p_kind='CONFIRMED' then 'Startup Events: Registration confirmed'
  when p_kind='WAITLISTED' then 'Startup Events: Added to waitlist'
  when p_kind='REGISTRATION_CANCELLED' then 'Startup Events: Registration cancelled'
  when p_kind='EVENT_CANCELLED' then 'Startup Events: Event cancelled'
  when p_kind='PUBLISHED' then 'Startup Events: New event'
  when p_kind='RESCHEDULED' then 'Startup Events: Event rescheduled'
  when p_kind='REMINDER' then 'Startup Events: Event reminder'
  when p_kind='CLOSING' then 'Startup Events: Registration closing'
  else 'Startup Events: Update'
 end;
 insert into public.startup_event_deliveries(event_id,user_id,kind,lifecycle_id,body,email_status)
 values(p_event,p_user,p_kind,p_lifecycle_id,left(p_body,1000),case when preference.email and e.content->>'notify_email'='true' then 'QUEUED' else 'DISABLED' end)
 on conflict do nothing returning id into receipt;
 if receipt is null then return; end if;
 if preference.in_app and coalesce(e.content->>'notify_in_app','true')='true' then
 insert into public.app_notifications(user_id,target_role,title,body,route,category,reference_type,reference_id)
 values(p_user,case when participant_role='OWNER' then 'PG_OWNER' else 'TENANT' end,
 notification_title,left(p_body,1000),
 case when participant_role='OWNER' then '/owner/events?event=' else '/tenant/events?event=' end||p_event::text,
 'STARTUP_EVENTS','STARTUP_EVENTS',receipt)
 on conflict (user_id,target_role,title,reference_type,reference_id)
 where reference_type is not null and reference_id is not null do nothing;
 end if;
end $$;

create function public._startup_promote_v1(p_event_id uuid) returns integer
language plpgsql security definer set search_path=pg_catalog,public as $$
declare e public.startup_events; r record; seats bigint; promoted integer:=0;
begin
 select * into e from public.startup_events where id=p_event_id for update;
 if e.id is null or e.cancelled_at is not null or now()<e.opens_at or now()>=e.closes_at or not e.registration_enabled or not (e.publication='PUBLISHED' or e.publication='SCHEDULED' and e.publish_at<=now()) then return 0; end if;
 if e.source<>'PG_BUDDY' or e.price_inr<>0 then return 0; end if;
 select coalesce(e.capacity,1000000)-count(*) into seats from public.startup_event_registrations where event_id=e.id and status='CONFIRMED';
 if seats<=0 then return 0; end if;
 for r in select q.* from public.startup_event_registrations q join public.profiles p on p.id=q.user_id
 where q.event_id=e.id and q.status='WAITLISTED' and p.account_status='ACTIVE' and p.registration_status='COMPLETED'
 and exists(select 1 from public.user_roles ur
   where ur.user_id=q.user_id and ur.role in ('OWNER','TENANT')
   and (e.audience='ALL' or (e.audience='PG_OWNER' and ur.role='OWNER') or (e.audience='TENANT' and ur.role='TENANT')))
 order by q.created_at,q.id limit least(seats,1000) for update of q loop
 update public.startup_event_registrations set status='CONFIRMED',updated_at=now() where id=r.id;
 perform public._startup_notify_v1(r.user_id,e.id,'PROMOTED','PROMOTION:'||r.id::text||':'||(extract(epoch from now()))::text,'A seat is confirmed for '||e.title||'.');promoted:=promoted+1;
 end loop; return promoted;
end $$;

create function public.startup_event_register_v1(p_event_id uuid,p_request_key uuid) returns jsonb
language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare u uuid:=public._startup_actor_v1(false); e public.startup_events; r public.startup_event_registrations; n bigint;
begin
 if p_event_id is null or p_request_key is null then raise exception 'Event and request key required'; end if;
 perform public._startup_rate_v1(u);
 -- Every seat mutation locks the event first; no client-side allocation.
 select * into e from public.startup_events where id=p_event_id for update;
 perform public._startup_promote_v1(p_event_id);
 select * into r from public.startup_event_registrations where event_id=p_event_id and user_id=u;
 if r.id is not null and (r.status<>'CANCELLED' or r.request_key=p_request_key) then return to_jsonb(r)-'pass_token'-'request_key'-'user_id'; end if;
 if e.id is null or not public._startup_visible_v1(e,u) or e.source<>'PG_BUDDY' or e.price_inr<>0 or public._startup_availability_v1(e) not in ('OPEN','WAITLIST_AVAILABLE') then raise exception 'Registration unavailable'; end if;
 select count(*) into n from public.startup_event_registrations where event_id=e.id and status='CONFIRMED';
 insert into public.startup_event_registrations(event_id,user_id,status,request_key) values(e.id,u,case when e.capacity is null or n<e.capacity then 'CONFIRMED' else 'WAITLISTED' end,p_request_key)
 on conflict(event_id,user_id) do update set status=excluded.status,request_key=excluded.request_key,pass_token=gen_random_uuid(),created_at=now(),updated_at=now() returning * into r;
 perform public._startup_notify_v1(u,e.id,r.status,
   case when r.status='CONFIRMED' then 'REGISTRATION:'||p_request_key::text else 'WAITLIST:'||p_request_key::text end,
   'Your registration for '||e.title||' is '||lower(r.status)||'.');
 return to_jsonb(r)-'pass_token'-'request_key'-'user_id';
end $$;

create function public.startup_event_cancel_registration_v1(p_event_id uuid) returns void
language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare u uuid:=public._startup_actor_v1(false); e public.startup_events; r public.startup_event_registrations;
begin
 select * into e from public.startup_events where id=p_event_id for update;
 select * into r from public.startup_event_registrations where event_id=p_event_id and user_id=u;
 if r.id is null or r.status='CANCELLED' then return; end if;
 if r.checked_in_at is not null then raise exception 'Checked-in registration cannot be cancelled'; end if;
 update public.startup_event_registrations set status='CANCELLED',pass_token=gen_random_uuid(),updated_at=now() where id=r.id;
 perform public._startup_notify_v1(u,e.id,'REGISTRATION_CANCELLED','CANCELLATION:'||r.id::text||':'||(extract(epoch from now()))::text,'Your registration for '||e.title||' was cancelled.');
 if r.status='CONFIRMED' then perform public._startup_promote_v1(p_event_id); end if;
end $$;

create function public.startup_event_bookmark_v1(p_event_id uuid,p_saved boolean) returns void
language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare u uuid:=public._startup_actor_v1(false);
begin
 perform public._startup_rate_v1(u);
 if p_saved is null then raise exception 'Saved flag required'; end if;
 if not p_saved then delete from public.startup_event_bookmarks where event_id=p_event_id and user_id=u; return; end if;
 if not exists(select 1 from public.startup_events e where e.id=p_event_id and public._startup_visible_v1(e,u)) then raise exception 'Event unavailable'; end if;
 insert into public.startup_event_bookmarks(event_id,user_id) values(p_event_id,u) on conflict do nothing;
end $$;
create function public.startup_event_track_v1(p_event_id uuid,p_kind text) returns text
language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare u uuid:=public._startup_actor_v1(false); e public.startup_events;
begin
 perform public._startup_rate_v1(u);
 select * into e from public.startup_events where id=p_event_id;
 if e.id is null or not public._startup_visible_v1(e,u) or p_kind is null or p_kind not in ('VIEW','EXTERNAL_CLICK') then raise exception 'Invalid tracking request'; end if;
 if p_kind='EXTERNAL_CLICK' and (e.source='PG_BUDDY' and e.price_inr=0 or public._startup_availability_v1(e)<>'OPEN' or not public._startup_https_v1(e.content->>'registration_url')) then raise exception 'External registration unavailable'; end if;
 insert into public.startup_event_analytics(event_id,user_id,kind,day)
 values(e.id,u,p_kind,(now() at time zone 'Asia/Kolkata')::date) on conflict do nothing;
 return case when p_kind='EXTERNAL_CLICK' then e.content->>'registration_url' else null end;
end $$;
create function public.startup_event_preferences_v1(p_in_app boolean,p_email boolean) returns void
language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare u uuid:=public._startup_actor_v1(false);
begin
 if p_in_app is null or p_email is null then raise exception 'Explicit preferences required'; end if;
 insert into public.startup_event_preferences(user_id,in_app,email) values(u,p_in_app,p_email)
 on conflict(user_id) do update set in_app=excluded.in_app,email=excluded.email,consent_at=now();
end $$;
create function public.startup_event_preferences_get_v1() returns jsonb
language plpgsql stable security definer set search_path=pg_catalog,public,auth as $$
declare u uuid:=public._startup_actor_v1(false);
begin return coalesce((select jsonb_build_object('in_app',in_app,'email',email) from public.startup_event_preferences where user_id=u),'{"in_app":false,"email":false}'::jsonb); end $$;

create function public._startup_notifications_prepare_v1() returns integer
language plpgsql security definer set search_path=pg_catalog,public as $$
declare candidate record; processed integer:=0;
begin
 -- Bounded fanout. A subsequent run resumes through unique delivery receipts.
 for candidate in
 select e.id event_id,p.user_id,k.kind,k.lifecycle_id,k.body from public.startup_events e
 join public.startup_event_preferences p on p.in_app or p.email
 join public.profiles account on account.id=p.user_id and account.account_status='ACTIVE' and account.registration_status='COMPLETED'
 left join public.startup_event_registrations r on r.event_id=e.id and r.user_id=p.user_id
 cross join lateral (
 select 'PUBLISHED' kind,'PUBLISHED:'||e.id::text lifecycle_id,'New startup event: '||e.title body where public._startup_visible_v1(e,p.user_id) and e.cancelled_at is null and e.starts_at>now()
 union all select 'EVENT_CANCELLED','EVENT_CANCELLED:'||e.id::text||':'||(extract(epoch from coalesce(e.cancelled_at,now())))::text,'Event cancelled: '||e.title||'. '||coalesce(e.cancellation_reason,'') where r.id is not null and e.cancelled_at is not null
 union all select 'REMINDER','REMINDER:'||e.id::text||':'||(now() at time zone 'Asia/Kolkata')::date::text,'Upcoming event: '||e.title where r.status='CONFIRMED' and e.cancelled_at is null and e.starts_at between now() and now()+interval '24 hours'
 union all select 'CLOSING','CLOSING:'||e.id::text||':'||(now() at time zone 'Asia/Kolkata')::date::text,'Registration closes soon: '||e.title where public._startup_visible_v1(e,p.user_id) and e.cancelled_at is null and e.closes_at between now() and now()+interval '24 hours' and exists(select 1 from public.startup_event_bookmarks b where b.event_id=e.id and b.user_id=p.user_id)
 union all select 'RESCHEDULED',a.id::text,'Event rescheduled: '||e.title||'. Check the latest date in your registration.' from public.startup_event_audit_events a where a.event_id=e.id and a.action='RESCHEDULED' and r.id is not null and r.created_at<a.created_at and a.created_at>now()-interval '7 days'
 ) k
 where exists(select 1 from public.user_roles ur where ur.user_id=p.user_id and ur.role in ('OWNER','TENANT'))
 and not exists(select 1 from public.startup_event_deliveries d where d.event_id=e.id and d.user_id=p.user_id and d.kind=k.kind and d.lifecycle_id=k.lifecycle_id)
 order by e.created_at,p.user_id,k.kind limit 200
 loop perform public._startup_notify_v1(candidate.user_id,candidate.event_id,candidate.kind,candidate.lifecycle_id,candidate.body);processed:=processed+1;end loop;
 return processed;
end $$;
create function public._startup_email_claim_v1() returns jsonb
language plpgsql security definer set search_path=pg_catalog,public as $$
declare result jsonb;
begin
 -- Do not retry uncertain deliveries outside the provider's idempotency window.
 update public.startup_event_deliveries set email_status='FAILED' where email_status in ('QUEUED','SENDING') and created_at<now()-interval '23 hours';
 with chosen as (select d.id from public.startup_event_deliveries d join public.startup_event_preferences p on p.user_id=d.user_id and p.email
 join public.profiles account on account.id=d.user_id and account.account_status='ACTIVE'
 where (d.email_status='QUEUED' or d.email_status='SENDING' and d.claim_expires_at<now()) and d.attempts<5 and d.created_at>now()-interval '23 hours'
 order by d.created_at limit 20 for update of d skip locked), claimed as (
 update public.startup_event_deliveries d set email_status='SENDING',attempts=attempts+1,claim_token=gen_random_uuid(),claim_expires_at=now()+interval '10 minutes' from chosen c where d.id=c.id returning d.*)
 select coalesce(jsonb_agg(to_jsonb(c)||jsonb_build_object('email',u.email)),'[]') into result from claimed c join auth.users u on u.id=c.user_id;return result;
end $$;
create function public._startup_email_complete_v1(p_id uuid,p_token uuid,p_success boolean) returns void
language plpgsql security definer set search_path=pg_catalog,public as $$
begin
 if p_id is null or p_token is null or p_success is null then raise exception 'Invalid delivery completion'; end if;
 update public.startup_event_deliveries set email_status=case when p_success then 'SENT' when attempts>=5 then 'FAILED' else 'QUEUED' end,sent_at=case when p_success then now() else null end,claim_token=null,claim_expires_at=null
 where id=p_id and claim_token=p_token and email_status='SENDING' and claim_expires_at>now();
 if not found then raise exception 'Delivery lease lost'; end if;
end $$;

create function public.admin_startup_participants_v1(p_event_id uuid,p_search text default '',p_status text default '',p_page integer default 0) returns jsonb
language plpgsql stable security definer set search_path=pg_catalog,public,auth as $$
declare u uuid:=public._startup_actor_v1(true); result jsonb;
begin
 if p_page is null or p_page not between 0 and 10000 or length(p_search)>160 then raise exception 'Invalid page or search'; end if;
 with rows as (select r.id,r.event_id,e.title event_title,p.full_name,ur.role,a.email,p.mobile_number,r.status,r.created_at,r.checked_in_at
 from public.startup_event_registrations r join public.startup_events e on e.id=r.event_id join public.profiles p on p.id=r.user_id
 join auth.users a on a.id=r.user_id
 left join lateral (select ur.role from public.user_roles ur where ur.user_id=r.user_id and ur.role in ('OWNER','TENANT','SUPER_ADMIN')
 order by case ur.role when 'OWNER' then 1 when 'TENANT' then 2 when 'SUPER_ADMIN' then 3 else 4 end,ur.role limit 1) ur on true
 where (p_event_id is null or r.event_id=p_event_id) and (coalesce(p_status,'')='' or r.status=p_status or p_status='CHECKED_IN' and r.checked_in_at is not null)
 and (coalesce(p_search,'')='' or p.full_name ilike '%'||p_search||'%' or r.id::text=p_search or a.email ilike '%'||p_search||'%')),
 page as (select * from rows order by created_at desc,id limit 50 offset p_page*50)
 select jsonb_build_object('items',coalesce((select jsonb_agg(to_jsonb(page)) from page),'[]'),'total',(select count(*) from rows)) into result; return result;
end $$;
create function public.admin_startup_checkin_v1(p_event_id uuid,p_credential uuid,p_manual boolean,p_identity_verified boolean,p_reason text default null) returns jsonb
language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare u uuid:=public._startup_actor_v1(true); e public.startup_events; r public.startup_event_registrations;
begin
 if p_event_id is null or p_credential is null or p_manual is null or p_identity_verified is distinct from true then raise exception 'Event, credential and identity verification required'; end if;
 if p_manual and (p_reason is null or length(btrim(p_reason)) not between 3 and 1000) then raise exception 'Manual check-in reason required'; end if;
 select * into e from public.startup_events where id=p_event_id for update;
 if e.id is null or e.cancelled_at is not null or now()<e.starts_at-interval '2 hours' or now()>e.ends_at+interval '2 hours' then raise exception 'Outside attendance window'; end if;
 select * into r from public.startup_event_registrations where event_id=e.id and case when p_manual then id=p_credential else pass_token=p_credential end for update;
 if r.id is null or r.status<>'CONFIRMED' then raise exception 'Confirmed registration not found'; end if;
 if r.checked_in_at is null then
 update public.startup_event_registrations set checked_in_at=now(),checked_in_by=u where id=r.id returning * into r;
 insert into public.startup_event_audit_events(event_id,actor_id,action,updated_state,reason) values(e.id,u,case when p_manual then 'MANUAL_CHECKIN' else 'QR_CHECKIN' end,jsonb_build_object('registration_id',r.id),p_reason);
 end if;
 return jsonb_build_object('registration_id',r.id,'checked_in_at',r.checked_in_at);
end $$;

create function public.admin_startup_summary_v1(p_event_id uuid default null) returns jsonb
language plpgsql stable security definer set search_path=pg_catalog,public,auth as $$
declare u uuid:=public._startup_actor_v1(true); result jsonb;
begin
 with e as (select * from public.startup_events where p_event_id is null or id=p_event_id), r as (select * from public.startup_event_registrations where p_event_id is null or event_id=p_event_id), a as (select * from public.startup_event_analytics where p_event_id is null or event_id=p_event_id)
 select jsonb_build_object('Total Events',(select count(*) from e),'Upcoming Events',(select count(*) from e where public._startup_event_state_v1(e)='UPCOMING'),
 'Ongoing Events',(select count(*) from e where public._startup_event_state_v1(e)='ONGOING'),'Completed Events',(select count(*) from e where public._startup_event_state_v1(e)='COMPLETED'),
 'PG Buddy Events',(select count(*) from e where source='PG_BUDDY'),'External Events',(select count(*) from e where source='EXTERNAL'),
 'Published Events',(select count(*) from e where publication='PUBLISHED' or publication='SCHEDULED' and publish_at<=now()),'Draft Events',(select count(*) from e where publication='DRAFT'),
 'Cancelled Events',(select count(*) from e where cancelled_at is not null),'Confirmed Registrations',(select count(*) from r where status='CONFIRMED'),
 'Waitlisted Participants',(select count(*) from r where status='WAITLISTED'),'Registration Cancellations',(select count(*) from r where status='CANCELLED'),
 'Total Attendance',(select count(*) from r where checked_in_at is not null),'Event Views',(select count(*) from a where kind='VIEW'),
 'Unique Authenticated Viewers',(select count(distinct user_id) from a where kind='VIEW'),'External Registration Clicks',(select count(*) from a where kind='EXTERNAL_CLICK')) into result;
 return result;
end $$;
create function public.admin_startup_history_v1(p_event_id uuid default null,p_page integer default 0,p_filters jsonb default '{}') returns jsonb
language plpgsql stable security definer set search_path=pg_catalog,public,auth as $$
declare u uuid:=public._startup_actor_v1(true); result jsonb;
begin
 if p_page is null or p_page not between 0 and 10000 then raise exception 'Invalid page'; end if;
 if p_filters is null or jsonb_typeof(p_filters)<>'object' or octet_length(p_filters::text)>2000 then raise exception 'Invalid history filters'; end if;
 with rows as (select a.*,p.full_name administrator from public.startup_event_audit_events a join public.profiles p on p.id=a.actor_id
 where (p_event_id is null or a.event_id=p_event_id)
 and (coalesce(p_filters->>'search','')='' or a.action ilike '%'||(p_filters->>'search')||'%' or p.full_name ilike '%'||(p_filters->>'search')||'%')
 and (nullif(p_filters->>'from','') is null or a.created_at>=((p_filters->>'from')::date::timestamp at time zone 'Asia/Kolkata'))
 and (nullif(p_filters->>'to','') is null or a.created_at<(((p_filters->>'to')::date+1)::timestamp at time zone 'Asia/Kolkata'))),
 page as (select * from rows order by created_at desc,id limit 50 offset p_page*50)
 select jsonb_build_object('items',coalesce((select jsonb_agg(to_jsonb(page)) from page),'[]'),'total',(select count(*) from rows)) into result; return result;
end $$;

create function public.admin_startup_breakdown_v1(p_event_id uuid default null) returns jsonb
language plpgsql stable security definer set search_path=pg_catalog,public,auth as $$
declare u uuid:=public._startup_actor_v1(true); result jsonb;
begin
 select jsonb_build_object(
 'Most viewed events',coalesce((select jsonb_agg(to_jsonb(x)) from (select e.title label,count(*) value from public.startup_event_analytics a join public.startup_events e on e.id=a.event_id where a.kind='VIEW' and (p_event_id is null or e.id=p_event_id) group by e.id,e.title order by count(*) desc limit 10)x),'[]'),
 'Popular categories',coalesce((select jsonb_agg(to_jsonb(x)) from (select e.category label,count(*) value from public.startup_event_analytics a join public.startup_events e on e.id=a.event_id where a.kind='VIEW' and (p_event_id is null or e.id=p_event_id) group by e.category order by count(*) desc limit 17)x),'[]'),
 'Participation by role',coalesce((select jsonb_agg(to_jsonb(x)) from (
 select ur.role label,count(*) value
 from public.startup_event_registrations r
 left join lateral (select ur.role from public.user_roles ur where ur.user_id=r.user_id
 order by case ur.role when 'OWNER' then 1 when 'TENANT' then 2 when 'SUPER_ADMIN' then 3 else 4 end,ur.role limit 1) ur on true
 where r.status='CONFIRMED' and ur.role is not null and (p_event_id is null or r.event_id=p_event_id)
 group by ur.role)x),'[]'),
 'Interest by event city',coalesce((select jsonb_agg(to_jsonb(x)) from (select coalesce(nullif(e.city,''),'Online') label,count(*) value from public.startup_event_analytics a join public.startup_events e on e.id=a.event_id where a.kind='VIEW' and (p_event_id is null or e.id=p_event_id) group by e.city order by count(*) desc limit 20)x),'[]'),
 'Upcoming registrations',coalesce((select jsonb_agg(to_jsonb(x)) from (select e.title label,count(r.id) value from public.startup_events e left join public.startup_event_registrations r on r.event_id=e.id and r.status='CONFIRMED' where e.starts_at>now() and e.cancelled_at is null and (p_event_id is null or e.id=p_event_id) group by e.id,e.title order by count(r.id) desc limit 10)x),'[]')) into result;
 return result;
end $$;

create function public.startup_event_media_list_v1(p_event_id uuid,p_admin boolean default false) returns jsonb
language plpgsql stable security definer set search_path=pg_catalog,public,auth as $$
begin
 perform public.startup_event_detail_v1(p_event_id,p_admin);
 return coalesce((select jsonb_agg(jsonb_build_object('id',id,'kind',kind,'caption',caption,'status',status) order by created_at)
 from public.startup_event_media where event_id=p_event_id and (status='VERIFIED' or p_admin and status in ('PENDING','FINALIZING'))),'[]');
end $$;

-- Called only by the authenticated Edge handler using the service role.
-- Immutable keys and leases keep late PUTs and expired finalizers isolated.
create function public._startup_media_service_v1(p_actor uuid,p_action text,p_args jsonb) returns jsonb
language plpgsql security definer set search_path=pg_catalog,public as $$
declare m public.startup_event_media; v_id uuid; v_token uuid; result jsonb;
begin
 if p_action is null or p_args is null or jsonb_typeof(p_args)<>'object' then raise exception 'Invalid media request'; end if;
 if p_action not in ('CLEANUP','CLEANED') then
 if p_actor is null or not exists(select 1 from public.profiles p join public.user_roles r on r.user_id=p.id where p.id=p_actor and p.account_status='ACTIVE' and p.registration_status='COMPLETED' and r.role='SUPER_ADMIN') then raise exception 'Administrator required'; end if;
 perform public._startup_rate_v1(p_actor);
 end if;
 if p_action='RESERVE' then
 if nullif(p_args->>'request_key','') is null or nullif(p_args->>'kind','') is null or
 coalesce(p_args->>'mime','') not in ('image/jpeg','image/png','image/webp') or
 nullif(p_args->>'sha256','') is null or p_args->>'sha256' !~ '^[a-f0-9]{64}$' or
 nullif(p_args->>'bytes','') is null or (p_args->>'bytes')::integer not between 1 and 5242880 or
 length(coalesce(p_args->>'caption',''))>160 then raise exception 'Invalid media reservation'; end if;
 perform 1 from public.startup_events where id=(p_args->>'event_id')::uuid for update;
 if not found then raise exception 'Save event before uploading'; end if;
 select * into m from public.startup_event_media where request_key=(p_args->>'request_key')::uuid;
 if m.id is not null then
 if m.event_id<>(p_args->>'event_id')::uuid or m.sha256<>p_args->>'sha256' or m.kind<>p_args->>'kind' then raise exception 'Upload request key reused'; end if;
 if m.status='PENDING' and m.upload_expires_at<=now() then raise exception 'Upload reservation expired; choose the file again'; end if;
 if m.status in ('REMOVED','DELETED','CLEANING') or m.status='FINALIZING' and m.claim_expires_at<=now() then raise exception 'Upload reservation is no longer reusable'; end if;
 return to_jsonb(m); end if;
 if (select count(*) from public.startup_event_media where event_id=(p_args->>'event_id')::uuid and status not in ('REMOVED','DELETED'))>=24 then raise exception 'Maximum 24 media files'; end if;
 v_id:=gen_random_uuid();
 insert into public.startup_event_media(id,event_id,request_key,kind,caption,mime,bytes,sha256,upload_key,object_key,created_by)
 values(v_id,(p_args->>'event_id')::uuid,(p_args->>'request_key')::uuid,p_args->>'kind',coalesce(p_args->>'caption',''),p_args->>'mime',(p_args->>'bytes')::integer,p_args->>'sha256','events/uploads/'||v_id::text,'events/verified/'||v_id::text,p_actor) returning * into m;
 return to_jsonb(m);
 elsif p_action='CLEANUP' then
 with chosen as (select id from public.startup_event_media where
 ((status in ('PENDING','REMOVED') and upload_expires_at<now()-interval '10 minutes') or (status in ('FINALIZING','CLEANING') and claim_expires_at<now()-interval '10 minutes') or (status='VERIFIED' and not staging_cleaned and upload_expires_at<now()-interval '10 minutes' and (claim_expires_at is null or claim_expires_at<now())))
 order by created_at limit 50 for update skip locked), claimed as (
 update public.startup_event_media m set claim_token=gen_random_uuid(),claim_expires_at=now()+interval '10 minutes',status=case when m.status='VERIFIED' then 'VERIFIED' else 'CLEANING' end from chosen c where m.id=c.id returning m.*)
 select coalesce(jsonb_agg(to_jsonb(claimed)),'[]') into result from claimed; return result;
 end if;
 select * into m from public.startup_event_media where id=(p_args->>'id')::uuid for update;
 if m.id is null then raise exception 'Media not found'; end if;
 if p_action='BEGIN' then
 if m.status='VERIFIED' then return to_jsonb(m); end if;
 if m.status<>'PENDING' or m.upload_expires_at<now() then raise exception 'Upload expired or already processing'; end if;
 update public.startup_event_media set status='FINALIZING',claim_token=gen_random_uuid(),claim_expires_at=now()+interval '2 minutes' where id=m.id returning * into m;
 elsif p_action='FINISH' then
 if m.status<>'FINALIZING' or m.claim_token is distinct from (p_args->>'token')::uuid or m.claim_expires_at<now() then raise exception 'Finalization lease lost'; end if;
 update public.startup_event_media set status='VERIFIED',verified_at=now(),claim_token=null,claim_expires_at=null where id=m.id returning * into m;
 elsif p_action='REMOVE' then
 if m.status in ('REMOVED','DELETED') then return to_jsonb(m); end if;
 if m.claim_expires_at>now() then raise exception 'Media operation in progress'; end if;
 if m.status='FINALIZING' and m.claim_expires_at>now() then raise exception 'Upload finalization in progress'; end if;
 update public.startup_event_media set status='REMOVED',removed_at=now() where id=m.id returning * into m;
 insert into public.startup_event_audit_events(event_id,actor_id,action,updated_state) values(m.event_id,p_actor,'MEDIA_REMOVED',jsonb_build_object('media_id',m.id));
 elsif p_action='CLEANED' then
 if m.claim_token is distinct from (p_args->>'token')::uuid or m.claim_expires_at<now() then raise exception 'Cleanup lease lost'; end if;
 if m.status='VERIFIED' then
 if m.staging_cleaned then raise exception 'Approved media staging already reconciled'; end if;
 update public.startup_event_media set staging_cleaned=true,claim_token=null,claim_expires_at=null where id=m.id returning * into m;
 elsif m.status='CLEANING' then
 update public.startup_event_media set status=case when status='VERIFIED' then 'VERIFIED' else 'DELETED' end,staging_cleaned=true,claim_token=null,claim_expires_at=null where id=m.id returning * into m;
 else raise exception 'Cleanup operation not applicable'; end if;
 else raise exception 'Unknown media action'; end if;
 return to_jsonb(m);
end $$;

-- RPC-only data boundary: no direct client table grants or permissive policies.
do $$ declare t text; f record; begin
 foreach t in array array['startup_events','startup_event_registrations','startup_event_bookmarks','startup_event_audit_events','startup_event_analytics','startup_event_preferences','startup_event_media','startup_event_rate_limits','startup_event_deliveries'] loop
 execute format('alter table public.%I enable row level security',t);
 execute format('revoke all on public.%I from public,anon,authenticated',t);
 end loop;
 for f in select oid::regprocedure signature,proname from pg_proc where pronamespace='public'::regnamespace and (proname like '\_startup\_%' escape '\' or proname like 'startup\_event%' escape '\' or proname like 'admin\_startup\_%' escape '\') loop
 execute format('revoke all on function %s from public,anon,authenticated',f.signature);
 if left(f.proname,1)<>'_' then execute format('grant execute on function %s to authenticated',f.signature); end if;
 end loop;
end $$;
grant execute on function public._startup_media_service_v1(uuid,text,jsonb) to service_role;
grant execute on function public._startup_rate_v1(uuid) to service_role;
grant execute on function public._startup_notifications_prepare_v1() to service_role;
grant execute on function public._startup_email_claim_v1() to service_role;
grant execute on function public._startup_email_complete_v1(uuid,uuid,boolean) to service_role;
grant select on public.startup_event_media to service_role;
notify pgrst,'reload schema';
commit;
