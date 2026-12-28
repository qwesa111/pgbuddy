begin;

-- Phase 7: location discovery and tenant checkout management

create table if not exists public.user_location_preferences (
  user_id uuid primary key references public.profiles(id) on delete cascade,
  permission_status text not null default 'UNKNOWN'
    check (permission_status in ('UNKNOWN','PROMPT','GRANTED','DENIED','UNSUPPORTED')),
  source text check (source is null or source in ('GPS','MANUAL','CAPACITOR')),
  latitude double precision check (latitude is null or latitude between -90 and 90),
  longitude double precision check (longitude is null or longitude between -180 and 180),
  accuracy_meters double precision check (
    accuracy_meters is null or (
      accuracy_meters >= 0
      and accuracy_meters::text not in ('NaN','Infinity','-Infinity')
    )
  ),
  captured_at timestamptz,
  checkin_storage_consent_at timestamptz,
  updated_at timestamptz not null default now()
);

create table if not exists public.user_location_checkins (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  latitude double precision not null check (latitude between -90 and 90),
  longitude double precision not null check (longitude between -180 and 180),
  accuracy_meters double precision check (
    accuracy_meters is null or (
      accuracy_meters >= 0
      and accuracy_meters::text not in ('NaN','Infinity','-Infinity')
    )
  ),
  captured_at timestamptz not null,
  source text not null check (source in ('GPS','MANUAL','CAPACITOR')),
  idempotency_key uuid,
  received_at timestamptz not null default now(),
  expires_at timestamptz not null default (now() + interval '1 day'),
  removed_at timestamptz,
  check (expires_at>received_at and expires_at<=received_at+interval '1 day')
);
create index if not exists user_location_checkins_active
  on public.user_location_checkins(user_id,received_at desc) where removed_at is null;
create index if not exists user_location_checkins_expires
  on public.user_location_checkins(expires_at);
create unique index if not exists user_location_checkins_idempotency
  on public.user_location_checkins(user_id,idempotency_key) where idempotency_key is not null;

update public.user_location_preferences
set source=null,latitude=null,longitude=null,accuracy_meters=null,captured_at=null,updated_at=now()
where source is not null or latitude is not null or longitude is not null
  or accuracy_meters is not null or captured_at is not null;

create table if not exists public.local_services (
  id uuid primary key default gen_random_uuid(),
  name text not null check (char_length(btrim(name)) between 2 and 160),
  category text not null,
  address text not null check (char_length(btrim(address)) between 3 and 500),
  city text not null check (char_length(btrim(city)) between 2 and 80),
  locality text check (locality is null or char_length(locality)<=120),
  latitude double precision not null check (latitude between -90 and 90),
  longitude double precision not null check (longitude between -180 and 180),
  phone text check (phone is null or char_length(phone)<=30),
  website text check (website is null or char_length(website)<=2048),
  rating numeric(3,2) check (rating is null or rating between 0 and 5),
  is_verified boolean not null default false,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists local_services_nearby
  on public.local_services(is_active,is_verified,category,latitude,longitude);

create table if not exists public.app_notifications (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  target_role text not null check (target_role in ('TENANT','PG_OWNER','SUPER_ADMIN','ALL')),
  title text not null check (char_length(btrim(title)) between 1 and 160),
  body text not null check (char_length(btrim(body)) between 1 and 1000),
  route text check (route is null or char_length(route)<=500),
  category text,
  reference_type text,
  reference_id uuid,
  read_at timestamptz,
  created_at timestamptz not null default now()
);
create unique index if not exists app_notifications_retry_unique
  on public.app_notifications(user_id,target_role,title,reference_type,reference_id)
  where reference_type is not null and reference_id is not null;
create index if not exists app_notifications_user_feed
  on public.app_notifications(user_id,read_at,created_at desc,id);

create table if not exists public.tenant_checkout_requests (
  id uuid primary key default gen_random_uuid(),
  tenant_user_id uuid not null references public.profiles(id),
  stay_id uuid not null,
  property_id uuid not null,
  requested_checkout_date date not null,
  actual_checkout_date date,
  checkout_reason text not null check (char_length(btrim(checkout_reason)) between 2 and 120),
  additional_notes text check (additional_notes is null or char_length(additional_notes)<=2000),
  status text not null default 'PENDING'
    check (status in ('PENDING','DISPUTED','APPROVED','REJECTED','CANCELLED')),
  submitted_at timestamptz not null default now(),
  reviewed_by uuid references public.profiles(id),
  reviewed_at timestamptz,
  rejection_reason text check (rejection_reason is null or char_length(btrim(rejection_reason)) between 3 and 2000),
  owner_remarks text check (owner_remarks is null or char_length(owner_remarks)<=2000),
  tenant_dispute_reason text check (tenant_dispute_reason is null or char_length(btrim(tenant_dispute_reason)) between 3 and 2000),
  dispute_previous_status text check (dispute_previous_status is null or dispute_previous_status in ('PENDING','REJECTED')),
  disputed_at timestamptz,
  admin_resolved_by uuid references public.profiles(id),
  admin_resolved_at timestamptz,
  admin_resolution_reason text check (admin_resolution_reason is null or char_length(btrim(admin_resolution_reason)) between 3 and 2000),
  admin_resolution text check (admin_resolution is null or admin_resolution in ('APPROVE','REJECT')),
  cancelled_at timestamptz,
  idempotency_key text check (idempotency_key is null or char_length(idempotency_key) between 8 and 100),
  idempotency_payload jsonb,
  cancel_idempotency_key text check (cancel_idempotency_key is null or char_length(cancel_idempotency_key) between 8 and 100),
  cancel_idempotency_payload jsonb,
  approve_idempotency_key text check (approve_idempotency_key is null or char_length(approve_idempotency_key) between 8 and 100),
  approve_idempotency_payload jsonb,
  reject_idempotency_key text check (reject_idempotency_key is null or char_length(reject_idempotency_key) between 8 and 100),
  reject_idempotency_payload jsonb,
  dispute_idempotency_key text check (dispute_idempotency_key is null or char_length(dispute_idempotency_key) between 8 and 100),
  dispute_idempotency_payload jsonb,
  admin_resolution_idempotency_key text check (admin_resolution_idempotency_key is null or char_length(admin_resolution_idempotency_key) between 8 and 100),
  admin_resolution_idempotency_payload jsonb,
  updated_at timestamptz not null default now(),
  foreign key(stay_id,property_id) references public.tenant_stays(id,property_id),
  unique(id,property_id),
  unique(tenant_user_id,idempotency_key),
  unique(tenant_user_id,cancel_idempotency_key),
  unique(tenant_user_id,approve_idempotency_key),
  unique(tenant_user_id,reject_idempotency_key),
  unique(tenant_user_id,dispute_idempotency_key),
  unique(admin_resolved_by,admin_resolution_idempotency_key),
  check (
    (status='DISPUTED' and tenant_dispute_reason is not null and disputed_at is not null
      and dispute_previous_status in ('PENDING','REJECTED'))
    or status<>'DISPUTED'
  ),
  check (
    (admin_resolved_at is null and admin_resolved_by is null and admin_resolution is null)
    or (admin_resolved_at is not null and admin_resolved_by is not null and admin_resolution is not null)
  )
);
alter table public.tenant_stays
  add column if not exists actual_checkout_date date;
drop index if exists public.tenant_checkout_one_pending;
drop index if exists public.tenant_checkout_one_disputed;
create unique index if not exists tenant_checkout_one_unresolved
  on public.tenant_checkout_requests(stay_id) where status in ('PENDING','DISPUTED');
create index if not exists tenant_checkout_owner_page
  on public.tenant_checkout_requests(property_id,status,submitted_at desc,id);
create index if not exists tenant_checkout_tenant_page
  on public.tenant_checkout_requests(tenant_user_id,submitted_at desc,id);

create table if not exists public.tenant_checkout_audit_events (
  id bigint generated always as identity primary key,
  checkout_request_id uuid not null references public.tenant_checkout_requests(id),
  property_id uuid not null,
  stay_id uuid not null,
  tenant_user_id uuid not null,
  actor_id uuid,
  event text not null check (event in ('REQUESTED','CANCELLED','APPROVED','REJECTED','DISPUTE_SUBMITTED','ADMIN_RESOLVED')),
  previous_status text,
  new_status text,
  detail jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);
create index if not exists tenant_checkout_audit_request
  on public.tenant_checkout_audit_events(checkout_request_id,id desc);

create or replace function public._tenant_checkout_audit_immutable_v1()
returns trigger
language plpgsql
set search_path=pg_catalog,public
as $$
begin
  raise exception 'Checkout audit events are immutable' using errcode='42501';
end $$;
drop trigger if exists tenant_checkout_audit_immutable on public.tenant_checkout_audit_events;
create trigger tenant_checkout_audit_immutable
before update or delete on public.tenant_checkout_audit_events
for each row execute function public._tenant_checkout_audit_immutable_v1();

alter table public.user_location_preferences enable row level security;
alter table public.user_location_checkins enable row level security;
alter table public.local_services enable row level security;
alter table public.app_notifications enable row level security;
alter table public.tenant_checkout_requests enable row level security;
alter table public.tenant_checkout_audit_events enable row level security;

revoke all on public.user_location_preferences,
  public.user_location_checkins,
  public.local_services,
  public.app_notifications,
  public.tenant_checkout_requests,
  public.tenant_checkout_audit_events
  from public, anon, authenticated;

create policy user_location_preferences_read
  on public.user_location_preferences for select to authenticated
  using (user_id=auth.uid() and public._tenant_actor() is true);
create policy user_location_checkins_read
  on public.user_location_checkins for select to authenticated
  using (
    user_id=auth.uid()
    and removed_at is null
    and expires_at>now()
    and public._tenant_actor() is true
    and exists (
      select 1 from public.user_location_preferences pref
      where pref.user_id=auth.uid() and pref.checkin_storage_consent_at is not null
    )
  );

create policy local_services_public_read
  on public.local_services for select to anon, authenticated
  using (is_active and is_verified);

create policy app_notifications_read
  on public.app_notifications for select to authenticated
  using (user_id=auth.uid() and public._tenant_actor() is true);

create policy tenant_checkout_tenant_read
  on public.tenant_checkout_requests for select to authenticated
  using (tenant_user_id=auth.uid() and public._tenant_actor('TENANT') is true);
create policy tenant_checkout_owner_read
  on public.tenant_checkout_requests for select to authenticated
  using (exists (
    select 1 from public.properties p
    where p.id=property_id and p.owner_id=auth.uid()
      and public._tenant_actor('OWNER') is true
  ));
create policy tenant_checkout_admin_read
  on public.tenant_checkout_requests for select to authenticated
  using (exists (
    select 1 from public.user_roles r
    join public.profiles pr on pr.id=r.user_id
    where r.user_id=auth.uid() and r.role='SUPER_ADMIN'
      and pr.account_status='ACTIVE' and pr.registration_status='COMPLETED'
      and auth.jwt()->>'aal'='aal2'
  ));

create policy tenant_checkout_audit_tenant_read
  on public.tenant_checkout_audit_events for select to authenticated
  using (tenant_user_id=auth.uid() and public._tenant_actor('TENANT') is true);
create policy tenant_checkout_audit_owner_read
  on public.tenant_checkout_audit_events for select to authenticated
  using (exists (
    select 1 from public.properties p
    where p.id=property_id and p.owner_id=auth.uid()
      and public._tenant_actor('OWNER') is true
  ));
create policy tenant_checkout_audit_admin_read
  on public.tenant_checkout_audit_events for select to authenticated
  using (exists (
    select 1 from public.user_roles r
    join public.profiles pr on pr.id=r.user_id
    where r.user_id=auth.uid() and r.role='SUPER_ADMIN'
      and pr.account_status='ACTIVE' and pr.registration_status='COMPLETED'
      and auth.jwt()->>'aal'='aal2'
  ));

create or replace function public.app_notification_mark_read_v1(p_notification_id uuid)
returns jsonb
language plpgsql
security definer
set search_path=pg_catalog,public,auth
as $$
declare v_id uuid;
begin
  if auth.uid() is null or public._tenant_actor() is distinct from true then
    raise exception 'Authentication required' using errcode='42501';
  end if;
  update public.app_notifications
  set read_at=coalesce(read_at,now())
  where id=p_notification_id and user_id=auth.uid()
  returning id into v_id;
  if v_id is null then
    raise exception 'Notification not found or access denied' using errcode='42501';
  end if;
  return jsonb_build_object('id',v_id,'read',true);
end $$;

create or replace function public.location_save_preferences_v1(
  p_permission_status text,
  p_latitude double precision default null,
  p_longitude double precision default null,
  p_accuracy_meters double precision default null,
  p_captured_at timestamptz default null,
  p_source text default null
) returns jsonb
language plpgsql
security definer
set search_path=pg_catalog,public,auth
as $$
begin
  if auth.uid() is null or public._tenant_actor() is distinct from true then raise exception 'Active account required' using errcode='42501'; end if;
  if p_permission_status is null or p_permission_status not in ('UNKNOWN','PROMPT','GRANTED','DENIED','UNSUPPORTED') then
    raise exception 'Invalid permission status';
  end if;
  -- Keep legacy RPC parameters for compatibility; permission status is not storage consent.
  insert into public.user_location_preferences(
    user_id,permission_status,source,latitude,longitude,accuracy_meters,captured_at,updated_at
  ) values (
    auth.uid(),p_permission_status,null,null,null,null,null,now()
  )
  on conflict(user_id) do update set
    permission_status=excluded.permission_status,
    source=null,
    latitude=null,
    longitude=null,
    accuracy_meters=null,
    captured_at=null,
    updated_at=now();
  return (
    select jsonb_build_object(
      'permission_status',p.permission_status,
      'checkin_storage_consent_at',p.checkin_storage_consent_at
    )
    from public.user_location_preferences p where p.user_id=auth.uid()
  );
end $$;

create or replace function public.location_set_checkin_storage_consent_v1(p_consent boolean)
returns jsonb
language plpgsql
security definer
set search_path=pg_catalog,public,auth
as $$
declare v_removed integer:=0;
begin
  if auth.uid() is null or public._tenant_actor() is distinct from true then
    raise exception 'Active account required' using errcode='42501';
  end if;
  if p_consent is null then raise exception 'A consent choice is required'; end if;
  insert into public.user_location_preferences(user_id,permission_status,checkin_storage_consent_at,updated_at)
  values(auth.uid(),'UNKNOWN',case when p_consent then now() else null end,now())
  on conflict(user_id) do update set
    checkin_storage_consent_at=case when p_consent then now() else null end,
    source=null,latitude=null,longitude=null,accuracy_meters=null,captured_at=null,
    updated_at=now();
  if not p_consent then
    delete from public.user_location_checkins where user_id=auth.uid();
    get diagnostics v_removed=row_count;
  end if;
  return jsonb_build_object('consented',p_consent,'removed',v_removed);
end $$;

create or replace function public.location_save_checkin_v1(
  p_latitude double precision,
  p_longitude double precision,
  p_accuracy_meters double precision default null,
  p_captured_at timestamptz default null,
  p_source text default 'GPS',
  p_idempotency_key uuid default null
) returns jsonb
language plpgsql
security definer
set search_path=pg_catalog,public,auth
as $$
declare
  v_id uuid;
  v_existing public.user_location_checkins;
  v_consent timestamptz;
  v_permission_status text;
  v_inserted boolean:=false;
begin
  if auth.uid() is null or public._tenant_actor() is distinct from true then raise exception 'Active account required' using errcode='42501'; end if;
  if p_latitude is null or p_longitude is null
    or p_latitude not between -90 and 90 or p_latitude::text in ('NaN','Infinity','-Infinity')
    or p_longitude not between -180 and 180 or p_longitude::text in ('NaN','Infinity','-Infinity') then
    raise exception 'Coordinates out of range';
  end if;
  if p_accuracy_meters is not null and (
    p_accuracy_meters<0 or p_accuracy_meters::text in ('NaN','Infinity','-Infinity')
  ) then raise exception 'Invalid accuracy'; end if;
  if p_captured_at is null or p_captured_at > now()+interval '5 minutes' or p_captured_at < now()-interval '24 hours' then raise exception 'Invalid capture timestamp'; end if;
  if p_source is null or p_source not in ('GPS','MANUAL','CAPACITOR') then raise exception 'Invalid location source'; end if;
  if p_idempotency_key is null then raise exception 'An idempotency key is required'; end if;
  select checkin_storage_consent_at,permission_status into v_consent,v_permission_status
  from public.user_location_preferences where user_id=auth.uid() for update;
  if v_consent is null or v_consent>now() then
    raise exception 'Explicit location check-in storage consent is required' using errcode='42501';
  end if;
  if p_source in ('GPS','CAPACITOR') and v_permission_status is distinct from 'GRANTED' then
    raise exception 'Location permission is not granted for this check-in source' using errcode='42501';
  end if;
  select * into v_existing from public.user_location_checkins
  where user_id=auth.uid() and idempotency_key=p_idempotency_key for update;
  if found then
    if v_existing.latitude is distinct from p_latitude
      or v_existing.longitude is distinct from p_longitude
      or v_existing.accuracy_meters is distinct from p_accuracy_meters
      or v_existing.captured_at is distinct from p_captured_at
      or v_existing.source is distinct from p_source then
      raise exception 'Idempotency key was already used with a different location payload';
    end if;
    return jsonb_build_object('id',v_existing.id,'idempotent',true);
  end if;
  if exists(
    select 1 from public.user_location_checkins
    where user_id=auth.uid() and removed_at is null
      and received_at>now()-interval '5 minutes'
  ) then raise exception 'A location check-in was stored recently; wait before creating another'; end if;
  insert into public.user_location_checkins(user_id,latitude,longitude,accuracy_meters,captured_at,source,idempotency_key)
  values(auth.uid(),p_latitude,p_longitude,p_accuracy_meters,p_captured_at,p_source,p_idempotency_key)
  on conflict(user_id,idempotency_key) where idempotency_key is not null do nothing
  returning id into v_id;
  v_inserted:=v_id is not null;
  if v_id is null then
    select * into v_existing from public.user_location_checkins
    where user_id=auth.uid() and idempotency_key=p_idempotency_key for update;
    if not found or v_existing.latitude is distinct from p_latitude
      or v_existing.longitude is distinct from p_longitude
      or v_existing.accuracy_meters is distinct from p_accuracy_meters
      or v_existing.captured_at is distinct from p_captured_at
      or v_existing.source is distinct from p_source then
      raise exception 'Idempotency key was already used with a different location payload';
    end if;
    v_id:=v_existing.id;
  end if;
  return jsonb_build_object('id',v_id,'idempotent',not v_inserted);
end $$;

create or replace function public.location_purge_expired_checkins_v1()
returns integer
language plpgsql
security definer
set search_path=pg_catalog,public
as $$
declare
  v_removed integer:=0;
  v_coordinates_removed integer:=0;
  v_now timestamptz:=now();
begin
  perform 1
  from public.user_location_preferences pref
  where pref.user_id in (
    select expired.user_id
    from public.user_location_checkins expired
    where expired.expires_at<=v_now
    union
    select stale.user_id
    from public.user_location_preferences stale
    where stale.captured_at<=v_now-interval '24 hours'
  )
  order by pref.user_id
  for update;
  delete from public.user_location_checkins
  where expires_at<=v_now;
  get diagnostics v_removed=row_count;
  update public.user_location_preferences
  set source=null,latitude=null,longitude=null,accuracy_meters=null,captured_at=null,updated_at=now()
  where captured_at<=v_now-interval '24 hours';
  get diagnostics v_coordinates_removed=row_count;
  return v_removed+v_coordinates_removed;
end $$;

revoke all on function public.location_purge_expired_checkins_v1() from public,anon,authenticated;
grant execute on function public.location_purge_expired_checkins_v1() to service_role;

do $schedule$
declare
  v_job_id bigint;
begin
  if exists(select 1 from pg_extension where extname='pg_cron') then
    execute 'select jobid from cron.job where jobname=$1 order by jobid limit 1'
      into v_job_id using 'pgbuddy-expired-location-checkins';
    if v_job_id is null then
      execute 'select cron.schedule($1,$2,$3)'
        using 'pgbuddy-expired-location-checkins','17 * * * *',
          'select public.location_purge_expired_checkins_v1();';
    else
      execute 'update cron.job set schedule=$1,command=$2,active=true where jobid=$3'
        using '17 * * * *','select public.location_purge_expired_checkins_v1();',v_job_id;
    end if;
  end if;
end $schedule$;

create or replace function public.location_remove_checkins_v1() returns jsonb
language plpgsql
security definer
set search_path=pg_catalog,public,auth
as $$
declare v_removed integer;
begin
  if auth.uid() is null or public._tenant_actor() is distinct from true then raise exception 'Active account required' using errcode='42501'; end if;
  insert into public.user_location_preferences(user_id,permission_status)
  values(auth.uid(),'UNKNOWN')
  on conflict(user_id) do nothing;
  perform 1 from public.user_location_preferences
  where user_id=auth.uid()
  for update;
  if not found then raise exception 'Location preferences could not be locked'; end if;
  update public.user_location_preferences
  set source=null,latitude=null,longitude=null,accuracy_meters=null,captured_at=null,
      checkin_storage_consent_at=null,updated_at=now()
  where user_id=auth.uid();
  if not found then raise exception 'Location preferences could not be cleared'; end if;
  delete from public.user_location_checkins where user_id=auth.uid();
  get diagnostics v_removed=row_count;
  return jsonb_build_object('removed',v_removed,'consentWithdrawn',true);
end $$;

create or replace function public.nearby_properties_v1(
  p_latitude double precision,
  p_longitude double precision,
  p_radius_meters integer default 5000,
  p_filters jsonb default '{}',
  p_offset integer default 0,
  p_limit integer default 24
) returns jsonb
language plpgsql
stable
security definer
set search_path=pg_catalog,public
as $$
declare
  v_lat_delta double precision;
  v_lng_delta double precision;
  v_angular_radius double precision;
  v_unsupported_filter text;
  v_result jsonb;
begin
  if p_latitude is null or p_longitude is null
    or p_latitude not between -90 and 90 or p_latitude::text in ('NaN','Infinity','-Infinity')
    or p_longitude not between -180 and 180 or p_longitude::text in ('NaN','Infinity','-Infinity') then raise exception 'Coordinates out of range'; end if;
  if p_radius_meters is null or p_radius_meters<1 or p_radius_meters>5000 then raise exception 'Nearby radius must be between 1 and 5000 metres'; end if;
  if p_offset is null or p_limit is null or p_offset<0 or p_limit<1 or p_limit>50 then raise exception 'Invalid pagination'; end if;
  if p_filters is not null and (jsonb_typeof(p_filters)<>'object' or length(p_filters::text)>1000) then raise exception 'Invalid filters'; end if;
  select key into v_unsupported_filter
  from jsonb_object_keys(coalesce(p_filters,'{}'::jsonb)) as filter_keys(key)
  where filter_keys.key not in (
    'category','search','city','locality','amenityCode','foodAvailable',
    'foodType','nearbyFacilityCode','nearbyDistanceCode'
  )
  limit 1;
  if v_unsupported_filter is not null then
    raise exception 'Unsupported nearby property filter: %',v_unsupported_filter using errcode='22023';
  end if;
  if p_filters->>'foodAvailable' is not null and p_filters->>'foodAvailable' not in ('true','false') then raise exception 'Invalid food filter'; end if;
  if p_filters->>'foodType' is not null and p_filters->>'foodType' not in ('VEGETARIAN','NON_VEGETARIAN','BOTH') then raise exception 'Invalid food type filter'; end if;
  if p_filters->>'nearbyDistanceCode' is not null and p_filters->>'nearbyDistanceCode' not in ('WITHIN_500M','FROM_500M_TO_1KM','FROM_1KM_TO_3KM','FROM_3KM_TO_5KM','ABOVE_5KM','NOT_SPECIFIED') then raise exception 'Invalid nearby distance filter'; end if;
  if nullif(p_filters->>'nearbyDistanceCode','') is not null
    and nullif(p_filters->>'nearbyFacilityCode','') is null then
    raise exception 'Nearby distance requires a nearby facility filter' using errcode='22023';
  end if;
  v_angular_radius:=p_radius_meters/6371000.0;
  v_lat_delta:=degrees(v_angular_radius);
  if abs(p_latitude)+v_lat_delta>=90 then
    v_lng_delta:=180.0;
  else
    v_lng_delta:=degrees(asin(least(1.0,sin(v_angular_radius)/cos(radians(p_latitude)))));
  end if;
  with candidates as (
    select p.id,r.snapshot,p.owner_id,l.latitude,l.longitude,
      r.snapshot->>'property_name' property_name,
      r.snapshot->>'property_category' property_category,
      r.snapshot->'location'->>'complete_address' complete_address,
      r.snapshot->'location'->>'city' city,
      r.snapshot->'location'->>'locality' locality,
      (6371000.0 * 2 * asin(sqrt(least(1.0,greatest(0.0,
        pow(sin(radians(l.latitude-p_latitude)/2),2)
        + cos(radians(p_latitude))*cos(radians(l.latitude))*pow(
          sin(radians((mod((l.longitude-p_longitude)::numeric+540,360)-180)::double precision)/2),2)
      )))))::double precision distance_m
    from public.properties p
    join public.property_revisions r on r.id=p.approved_revision_id and r.status='APPROVED'
    join public.property_locations l on l.property_id=p.id
    join public.profiles owner_profile on owner_profile.id=p.owner_id
    join public.user_roles owner_role on owner_role.user_id=p.owner_id and owner_role.role='OWNER'
    where p.approval_status='APPROVED'
      and p.listing_status='PUBLISHED'
      and p.publication_status='PUBLISHED'
      and p.deleted_at is null
      and l.verification_status='VERIFIED'
      and owner_profile.registration_status='COMPLETED'
      and owner_profile.account_status='ACTIVE'
      and l.latitude is not null and l.longitude is not null
      and l.latitude between greatest(-90.0,p_latitude-v_lat_delta) and least(90.0,p_latitude+v_lat_delta)
      and (
        v_lng_delta>=180
        or (
          p_longitude-v_lng_delta < -180
          and (l.longitude >= p_longitude-v_lng_delta+360 or l.longitude <= p_longitude+v_lng_delta)
        )
        or (
          p_longitude+v_lng_delta > 180
          and (l.longitude >= p_longitude-v_lng_delta or l.longitude <= p_longitude+v_lng_delta-360)
        )
        or (
          p_longitude-v_lng_delta >= -180 and p_longitude+v_lng_delta <= 180
          and l.longitude between p_longitude-v_lng_delta and p_longitude+v_lng_delta
        )
      )
      and (nullif(p_filters->>'category','') is null or r.snapshot->>'property_category'=p_filters->>'category')
      and (nullif(p_filters->>'city','') is null or r.snapshot->'location'->>'city' ilike p_filters->>'city')
      and (nullif(p_filters->>'locality','') is null or r.snapshot->'location'->>'locality' ilike p_filters->>'locality')
      and (nullif(p_filters->>'search','') is null or concat_ws(' ',
        r.snapshot->>'property_name',r.snapshot->'location'->>'city',r.snapshot->'location'->>'locality'
      ) ilike '%'||left(p_filters->>'search',100)||'%')
      and (nullif(p_filters->>'amenityCode','') is null or r.snapshot->'amenity_codes' @> jsonb_build_array(p_filters->>'amenityCode'))
      and (p_filters->>'foodAvailable' is null or coalesce(
        (r.snapshot->'food'->>'food_available')::boolean,
        (r.snapshot->'food'->>'foodAvailable')::boolean
      )=(p_filters->>'foodAvailable')::boolean)
      and (nullif(p_filters->>'foodType','') is null or coalesce(
        r.snapshot->'food'->>'food_type',r.snapshot->'food'->>'foodType'
      )=p_filters->>'foodType')
      and (nullif(p_filters->>'nearbyFacilityCode','') is null or exists(
        select 1
        from jsonb_array_elements(coalesce(r.snapshot->'nearby_facilities',r.snapshot->'nearbyFacilities','[]'::jsonb)) n
        where coalesce(n->>'facility_code',n->>'facilityCode')=p_filters->>'nearbyFacilityCode'
          and (nullif(p_filters->>'nearbyDistanceCode','') is null or coalesce(n->>'distance_code',n->>'distanceCode')=p_filters->>'nearbyDistanceCode')
      ))
  ), filtered as (
    select * from candidates c
    where c.distance_m<=p_radius_meters
  ), paged as (
    select * from filtered order by distance_m,id limit p_limit offset p_offset
  )
  select jsonb_build_object(
    'totalCount',(select count(*) from filtered),
    'items',coalesce(jsonb_agg(jsonb_build_object(
      'id',paged.id,'propertyName',paged.property_name,'propertyCategory',paged.property_category,
      'address',paged.complete_address,'city',paged.city,'locality',paged.locality,
      'distanceMetres',round(paged.distance_m::numeric,1),
      'photos',coalesce((select jsonb_agg(jsonb_build_object('mediaUrl',rp.media_url,'isCover',rp.is_cover) order by rp.sort_order,rp.photo_id)
        from public.property_revision_photos rp
        join public.property_photos ph on ph.id=rp.photo_id
        where rp.revision_id=(select p.approved_revision_id from public.properties p where p.id=paged.id)
          and ph.upload_status='VERIFIED'
          and rp.media_url is not null and rp.public_object_key=ph.object_key
          and ph.public_object_key=ph.object_key),'[]'::jsonb),
      'amenities',coalesce((select jsonb_agg(jsonb_build_object('code',am.amenity_code,'name',am.amenity_name) order by am.display_order)
        from public.amenities_master am
        where am.amenity_code in (select value from jsonb_array_elements_text(coalesce(paged.snapshot->'amenity_codes','[]'::jsonb)))
          and am.is_active),'[]'::jsonb),
      'foodAvailable',coalesce(
        (paged.snapshot->'food'->>'food_available')::boolean,
        (paged.snapshot->'food'->>'foodAvailable')::boolean
      )
    ) order by paged.distance_m,paged.id),'[]'::jsonb)
  ) into v_result from paged;
  return v_result;
end $$;

create or replace function public.nearby_local_services_v1(
  p_latitude double precision,
  p_longitude double precision,
  p_radius_meters integer default 5000,
  p_category text default null,
  p_offset integer default 0,
  p_limit integer default 24
) returns jsonb
language plpgsql
stable
security definer
set search_path=pg_catalog,public
as $$
declare v_lat_delta double precision; v_lng_delta double precision;
  v_angular_radius double precision;
begin
  if p_latitude is null or p_longitude is null
    or p_latitude not between -90 and 90 or p_latitude::text in ('NaN','Infinity','-Infinity')
    or p_longitude not between -180 and 180 or p_longitude::text in ('NaN','Infinity','-Infinity') then raise exception 'Coordinates out of range'; end if;
  if p_radius_meters is null or p_radius_meters<1 or p_radius_meters>5000 then raise exception 'Invalid radius'; end if;
  if p_offset is null or p_limit is null or p_offset<0 or p_limit<1 or p_limit>50 then raise exception 'Invalid pagination'; end if;
  v_angular_radius:=p_radius_meters/6371000.0;
  v_lat_delta:=degrees(v_angular_radius);
  if abs(p_latitude)+v_lat_delta>=90 then
    v_lng_delta:=180.0;
  else
    v_lng_delta:=degrees(asin(least(1.0,sin(v_angular_radius)/cos(radians(p_latitude)))));
  end if;
  return (
    with candidates as (
      select s.*,(6371000.0*2*asin(sqrt(least(1.0,greatest(0.0,
        pow(sin(radians(s.latitude-p_latitude)/2),2)
        + cos(radians(p_latitude))*cos(radians(s.latitude))*pow(
          sin(radians((mod((s.longitude-p_longitude)::numeric+540,360)-180)::double precision)/2),2)
      )))))::double precision distance_m
      from public.local_services s
      where s.is_active and s.is_verified
        and s.latitude between greatest(-90.0,p_latitude-v_lat_delta) and least(90.0,p_latitude+v_lat_delta)
        and (
          v_lng_delta>=180
          or (
            p_longitude-v_lng_delta < -180
            and (s.longitude >= p_longitude-v_lng_delta+360 or s.longitude <= p_longitude+v_lng_delta)
          )
          or (
            p_longitude+v_lng_delta > 180
            and (s.longitude >= p_longitude-v_lng_delta or s.longitude <= p_longitude+v_lng_delta-360)
          )
          or (
            p_longitude-v_lng_delta >= -180 and p_longitude+v_lng_delta <= 180
            and s.longitude between p_longitude-v_lng_delta and p_longitude+v_lng_delta
          )
        )
        and (p_category is null or s.category=p_category)
    ), filtered as (
      select * from candidates where distance_m<=p_radius_meters
    )
    select jsonb_build_object(
      'totalCount',(select count(*) from filtered),
      'items',coalesce((select jsonb_agg(jsonb_build_object(
        'id',f.id,'name',f.name,'category',f.category,'address',f.address,'city',f.city,
        'locality',f.locality,'phone',f.phone,'website',f.website,'rating',f.rating,
        'distanceMetres',round(f.distance_m::numeric,1)
      ) order by f.distance_m,f.id) from (select * from filtered order by distance_m,id limit p_limit offset p_offset) f),'[]'::jsonb)
    )
  );
end $$;

create or replace function public.local_services_list_v1(
  p_city text,
  p_locality text default null,
  p_category text default null,
  p_offset integer default 0,
  p_limit integer default 24
) returns jsonb
language plpgsql
stable
security definer
set search_path=pg_catalog,public
as $$
begin
  if p_city is null or char_length(btrim(p_city)) not between 2 and 80 then raise exception 'A valid city is required'; end if;
  if p_offset is null or p_limit is null or p_offset<0 or p_limit<1 or p_limit>50 then raise exception 'Invalid pagination'; end if;
  if p_locality is not null and char_length(p_locality)>120 then raise exception 'Locality filter is too long'; end if;
  return (
    with filtered as (
      select s.*
      from public.local_services s
      where s.is_active and s.is_verified
        and lower(s.city)=lower(btrim(p_city))
        and (nullif(btrim(p_locality),'') is null or lower(coalesce(s.locality,'')) like '%'||lower(btrim(p_locality))||'%')
        and (p_category is null or s.category=p_category)
    )
    select jsonb_build_object(
      'totalCount',(select count(*) from filtered),
      'items',coalesce((
        select jsonb_agg(jsonb_build_object(
          'id',page.id,'name',page.name,'category',page.category,'address',page.address,
          'city',page.city,'locality',page.locality,'phone',page.phone,'website',page.website,'rating',page.rating
        ) order by page.name,page.id)
        from (select * from filtered order by name,id limit p_limit offset p_offset) page
      ),'[]'::jsonb)
    )
  );
end $$;

create or replace function public.tenant_checkout_request_create_v1(
  p_stay_id uuid,
  p_requested_checkout_date date,
  p_checkout_reason text,
  p_additional_notes text default null,
  p_idempotency_key text default null
) returns jsonb
language plpgsql
security definer
set search_path=pg_catalog,public,auth
as $$
declare
  v_stay public.tenant_stays;
  v_property public.properties;
  v_existing public.tenant_checkout_requests;
  v_request uuid;
  v_status text;
  v_owner_available boolean;
  v_dispute_reason text;
  v_admin_notification_count integer:=0;
  v_today date:=timezone('Asia/Kolkata',now())::date;
begin
  if auth.uid() is null or public._tenant_actor('TENANT') is distinct from true then
    raise exception 'Active tenant account required' using errcode='42501';
  end if;
  if p_checkout_reason is null or char_length(btrim(p_checkout_reason))<2 or char_length(p_checkout_reason)>120 then raise exception 'Checkout reason is required'; end if;
  if p_additional_notes is not null and char_length(p_additional_notes)>2000 then raise exception 'Additional notes are too long'; end if;
  if p_idempotency_key is not null and (char_length(p_idempotency_key)<8 or char_length(p_idempotency_key)>100) then raise exception 'Invalid idempotency key'; end if;
  if p_idempotency_key is not null then
    select * into v_existing from public.tenant_checkout_requests
    where idempotency_key=p_idempotency_key and tenant_user_id=auth.uid();
    if found then
      if v_existing.stay_id is distinct from p_stay_id
        or v_existing.requested_checkout_date is distinct from p_requested_checkout_date
        or v_existing.checkout_reason is distinct from btrim(p_checkout_reason)
        or v_existing.additional_notes is distinct from nullif(btrim(p_additional_notes),'') then
        raise exception 'Idempotency key was already used with a different checkout payload';
      end if;
      return jsonb_build_object(
        'status',v_existing.status,'requestId',v_existing.id,
        'requiresAdminReview',v_existing.status='DISPUTED',
        'tenantDisputeReason',v_existing.tenant_dispute_reason,'idempotent',true
      );
    end if;
  end if;
  select * into v_stay from public.tenant_stays where id=p_stay_id;
  if v_stay.id is null or v_stay.user_id is distinct from auth.uid() then raise exception 'Active stay not found or access denied' using errcode='42501'; end if;
  select * into v_property from public.properties where id=v_stay.property_id for no key update;
  if v_property.id is null or v_property.deleted_at is not null
    or exists(select 1 from public.property_admin_deletion_jobs j where j.property_id=v_property.id) then
    raise exception 'Property is unavailable for checkout requests';
  end if;
  perform 1 from public.profiles where id=auth.uid() for update;
  select * into v_stay from public.tenant_stays where id=p_stay_id for update;
  if v_stay.id is null or v_stay.user_id is distinct from auth.uid()
    or v_stay.property_id is distinct from v_property.id then
    raise exception 'Active stay not found or access denied' using errcode='42501';
  end if;
  if p_idempotency_key is not null then
    select * into v_existing from public.tenant_checkout_requests
    where idempotency_key=p_idempotency_key and tenant_user_id=auth.uid();
    if found then
      if v_existing.stay_id is distinct from p_stay_id
        or v_existing.requested_checkout_date is distinct from p_requested_checkout_date
        or v_existing.checkout_reason is distinct from btrim(p_checkout_reason)
        or v_existing.additional_notes is distinct from nullif(btrim(p_additional_notes),'') then
        raise exception 'Idempotency key was already used with a different checkout payload';
      end if;
      return jsonb_build_object(
        'status',v_existing.status,'requestId',v_existing.id,
        'requiresAdminReview',v_existing.status='DISPUTED',
        'tenantDisputeReason',v_existing.tenant_dispute_reason,'idempotent',true
      );
    end if;
  end if;
  if p_requested_checkout_date is null or p_requested_checkout_date<greatest(v_today,v_stay.joining_date) then
    raise exception 'Checkout date must be on or after today and the stay joining date';
  end if;
  if v_stay.status<> 'ACTIVE' then raise exception 'Checkout requires an active stay'; end if;
  if exists(select 1 from public.tenant_checkout_requests where stay_id=p_stay_id and status in ('PENDING','DISPUTED')) then raise exception 'An unresolved checkout request already exists'; end if;
  select exists(
    select 1 from public.profiles owner_profile
    join public.user_roles owner_role on owner_role.user_id=owner_profile.id
    where owner_profile.id=v_property.owner_id
      and owner_profile.registration_status='COMPLETED'
      and owner_profile.account_status='ACTIVE'
      and owner_role.role='OWNER'
  ) into v_owner_available;
  v_status:=case when v_owner_available then 'PENDING' else 'DISPUTED' end;
  if not v_owner_available then
    v_dispute_reason:=left(
      'Owner account is unavailable. Tenant checkout reason: '||btrim(p_checkout_reason)
      ||case when nullif(btrim(p_additional_notes),'') is null then ''
        else '. Additional details: '||btrim(p_additional_notes) end,
      2000
    );
  end if;
  insert into public.tenant_checkout_requests(
    tenant_user_id,stay_id,property_id,requested_checkout_date,checkout_reason,additional_notes,
    status,tenant_dispute_reason,dispute_previous_status,disputed_at,idempotency_key,idempotency_payload
  ) values(auth.uid(),p_stay_id,v_stay.property_id,p_requested_checkout_date,btrim(p_checkout_reason),
    nullif(btrim(p_additional_notes),''),v_status,v_dispute_reason,
    case when v_status='DISPUTED' then 'PENDING' else null end,
    case when v_status='DISPUTED' then now() else null end,p_idempotency_key,
    jsonb_build_object('stayId',p_stay_id,'requestedCheckoutDate',p_requested_checkout_date,
      'checkoutReason',btrim(p_checkout_reason),'additionalNotes',nullif(btrim(p_additional_notes),'')))
  returning id into v_request;
  if v_request is null then raise exception 'Checkout request was not created'; end if;
  insert into public.tenant_checkout_audit_events(checkout_request_id,property_id,stay_id,tenant_user_id,actor_id,event,new_status,detail)
  values(v_request,v_stay.property_id,p_stay_id,auth.uid(),auth.uid(),'REQUESTED',v_status,
    jsonb_build_object(
      'requestedCheckoutDate',p_requested_checkout_date,
      'administratorAssisted',not v_owner_available
    ));
  if v_owner_available then
    insert into public.app_notifications(user_id,target_role,title,body,route,category,reference_type,reference_id)
    values(v_property.owner_id,'PG_OWNER','New checkout request',
      'A tenant submitted a checkout request.',
      '/owner/tenants?tab=checkouts','CHECKOUT','tenant_checkout_request',v_request)
    on conflict(user_id,target_role,title,reference_type,reference_id)
      where reference_type is not null and reference_id is not null do nothing;
  else
    insert into public.app_notifications(user_id,target_role,title,body,route,category,reference_type,reference_id)
    select admin_profile.id,'SUPER_ADMIN','Checkout request needs review',
      'A tenant submitted a checkout request because the property owner account is unavailable.',
      '/admin/checkout-disputes','CHECKOUT','tenant_checkout_dispute_admin',v_request
    from public.user_roles admin_role
    join public.profiles admin_profile on admin_profile.id=admin_role.user_id
    where admin_role.role='SUPER_ADMIN'
      and admin_profile.account_status='ACTIVE'
      and admin_profile.registration_status='COMPLETED'
    on conflict(user_id,target_role,title,reference_type,reference_id)
      where reference_type is not null and reference_id is not null do nothing;
    get diagnostics v_admin_notification_count=row_count;
    if v_admin_notification_count=0 then
      raise exception 'No active Super Admin is available to receive checkout review';
    end if;
  end if;
  insert into public.app_notifications(user_id,target_role,title,body,route,category,reference_type,reference_id)
  values(auth.uid(),'TENANT','Checkout request submitted',
    case when v_owner_available then 'Your checkout request is awaiting owner review.'
      else 'Your checkout request is awaiting Super Admin review because the owner account is unavailable.' end,
    '/tenant/my-pg?tab=checkout','CHECKOUT','tenant_checkout_request',v_request)
  on conflict(user_id,target_role,title,reference_type,reference_id)
    where reference_type is not null and reference_id is not null do nothing;
  return jsonb_build_object(
    'requestId',v_request,'status',v_status,
    'requiresAdminReview',not v_owner_available,
    'tenantDisputeReason',v_dispute_reason,'idempotent',false
  );
end $$;

create or replace function public.tenant_checkout_request_cancel_v1(p_request_id uuid,p_idempotency_key text default null)
returns jsonb
language plpgsql
security definer
set search_path=pg_catalog,public,auth
as $$
declare
  r public.tenant_checkout_requests;
  v_property public.properties;
  v_rows integer;
begin
  if auth.uid() is null or public._tenant_actor('TENANT') is distinct from true then raise exception 'Active tenant account required' using errcode='42501'; end if;
  if p_idempotency_key is not null and char_length(p_idempotency_key) not between 8 and 100 then raise exception 'Invalid idempotency key'; end if;
  select * into r from public.tenant_checkout_requests where id=p_request_id;
  if r.id is null or r.tenant_user_id is distinct from auth.uid() then raise exception 'Request not found or access denied' using errcode='42501'; end if;
  select * into v_property from public.properties where id=r.property_id for no key update;
  if v_property.id is null then raise exception 'Property not found'; end if;
  select * into r from public.tenant_checkout_requests where id=p_request_id for update;
  if r.id is null or r.tenant_user_id is distinct from auth.uid() then raise exception 'Request not found or access denied' using errcode='42501'; end if;
  if p_idempotency_key is not null and exists(
    select 1 from public.tenant_checkout_requests other
    where other.tenant_user_id=auth.uid() and other.cancel_idempotency_key=p_idempotency_key and other.id<>r.id
  ) then raise exception 'Idempotency key was already used for a different cancellation'; end if;
  if r.status='CANCELLED' then return jsonb_build_object('requestId',r.id,'status','CANCELLED','idempotent',true); end if;
  if r.status<> 'PENDING' then raise exception 'Only pending checkout requests can be cancelled'; end if;
  update public.tenant_checkout_requests
  set status='CANCELLED',cancelled_at=now(),cancel_idempotency_key=coalesce(p_idempotency_key,cancel_idempotency_key),
      cancel_idempotency_payload=case when p_idempotency_key is null then cancel_idempotency_payload
        else jsonb_build_object('requestId',r.id) end,updated_at=now()
  where id=r.id and status='PENDING';
  get diagnostics v_rows=row_count;
  if v_rows<>1 then raise exception 'Checkout cancellation did not update exactly one request'; end if;
  insert into public.tenant_checkout_audit_events(checkout_request_id,property_id,stay_id,tenant_user_id,actor_id,event,previous_status,new_status)
  values(r.id,r.property_id,r.stay_id,auth.uid(),auth.uid(),'CANCELLED','PENDING','CANCELLED');
  insert into public.app_notifications(user_id,target_role,title,body,route,category,reference_type,reference_id)
  select p.owner_id,'PG_OWNER','Checkout request cancelled','A tenant cancelled a pending checkout request.',
    '/owner/tenants?tab=checkouts','CHECKOUT','tenant_checkout_request',r.id
  from public.properties p where p.id=r.property_id
  on conflict(user_id,target_role,title,reference_type,reference_id)
    where reference_type is not null and reference_id is not null do nothing;
  return jsonb_build_object('requestId',r.id,'status','CANCELLED');
end $$;

create or replace function public.tenant_checkout_dispute_submit_v1(
  p_request_id uuid,
  p_dispute_reason text,
  p_idempotency_key text default null
) returns jsonb
language plpgsql
security definer
set search_path=pg_catalog,public,auth
as $$
declare
  r public.tenant_checkout_requests;
  s public.tenant_stays;
  p public.properties;
  v_previous_status text;
  v_rows integer;
  v_admin_notification_count integer:=0;
begin
  if auth.uid() is null or public._tenant_actor('TENANT') is distinct from true then raise exception 'Active tenant account required' using errcode='42501'; end if;
  if p_dispute_reason is null or char_length(btrim(p_dispute_reason)) not between 3 and 2000 then
    raise exception 'A dispute reason of 3 to 2000 characters is required';
  end if;
  if p_idempotency_key is not null and char_length(p_idempotency_key) not between 8 and 100 then
    raise exception 'Invalid idempotency key';
  end if;
  select * into r from public.tenant_checkout_requests where id=p_request_id;
  if r.id is null or r.tenant_user_id is distinct from auth.uid() then
    raise exception 'Request not found or access denied' using errcode='42501';
  end if;
  select * into p from public.properties where id=r.property_id for no key update;
  if p.id is null or p.deleted_at is not null
    or exists(select 1 from public.property_admin_deletion_jobs j where j.property_id=p.id) then
    raise exception 'Property is unavailable for dispute escalation';
  end if;
  select * into r from public.tenant_checkout_requests where id=p_request_id for update;
  if r.id is null or r.tenant_user_id is distinct from auth.uid() or r.property_id is distinct from p.id then
    raise exception 'Request not found or access denied' using errcode='42501';
  end if;
  if p_idempotency_key is not null and exists(
    select 1 from public.tenant_checkout_requests other
    where other.tenant_user_id=auth.uid()
      and other.dispute_idempotency_key=p_idempotency_key
      and other.id<>r.id
  ) then raise exception 'Idempotency key was already used for a different action'; end if;
  if r.status='DISPUTED' then
    if r.tenant_dispute_reason is distinct from btrim(p_dispute_reason) then
      raise exception 'This request is already disputed with a different reason';
    end if;
    if p_idempotency_key is not null and r.dispute_idempotency_key=p_idempotency_key
      and r.dispute_idempotency_payload is distinct from jsonb_build_object('reason',btrim(p_dispute_reason)) then
      raise exception 'Idempotency key was already used with a different dispute payload';
    end if;
    return jsonb_build_object('requestId',r.id,'status','DISPUTED','idempotent',true);
  end if;
  if r.status='REJECTED' and r.admin_resolved_at is not null then
    raise exception 'This dispute was already resolved; submit a new checkout request for further review';
  end if;
  if r.status not in ('PENDING','REJECTED') then raise exception 'Only pending or rejected requests can be escalated'; end if;
  if exists(
    select 1 from public.tenant_checkout_requests other
    where other.stay_id=r.stay_id
      and other.status in ('PENDING','DISPUTED')
      and other.id<>r.id
  ) then
    raise exception 'Another unresolved checkout request already exists for this stay';
  end if;
  select * into s from public.tenant_stays where id=r.stay_id for update;
  if s.id is null or s.property_id is distinct from r.property_id
    or s.user_id is distinct from auth.uid() or s.status is distinct from 'ACTIVE' then
    raise exception 'An active stay relationship is required for dispute escalation';
  end if;
  v_previous_status:=r.status;
  update public.tenant_checkout_requests
  set status='DISPUTED',tenant_dispute_reason=btrim(p_dispute_reason),
      dispute_previous_status=v_previous_status,disputed_at=now(),
      dispute_idempotency_key=p_idempotency_key,
      dispute_idempotency_payload=jsonb_build_object('reason',btrim(p_dispute_reason)),
      updated_at=now()
  where id=r.id and status=v_previous_status;
  get diagnostics v_rows=row_count;
  if v_rows<>1 then raise exception 'Dispute escalation did not update exactly one request'; end if;
  insert into public.tenant_checkout_audit_events(
    checkout_request_id,property_id,stay_id,tenant_user_id,actor_id,event,previous_status,new_status,detail
  ) values(r.id,r.property_id,r.stay_id,r.tenant_user_id,auth.uid(),'DISPUTE_SUBMITTED',v_previous_status,'DISPUTED',
    jsonb_build_object('disputeReason',btrim(p_dispute_reason)));
  insert into public.app_notifications(user_id,target_role,title,body,route,category,reference_type,reference_id)
  values(p.owner_id,'PG_OWNER','Checkout dispute escalated','A tenant escalated a checkout request for administrator review.',
    '/owner/tenants?tab=checkouts','CHECKOUT','tenant_checkout_dispute_owner',r.id)
  on conflict(user_id,target_role,title,reference_type,reference_id)
    where reference_type is not null and reference_id is not null do nothing;
  insert into public.app_notifications(user_id,target_role,title,body,route,category,reference_type,reference_id)
  select ur.user_id,'SUPER_ADMIN','Checkout dispute needs review','A tenant escalated a checkout request for administrator review.',
    '/admin/checkout-disputes','CHECKOUT','tenant_checkout_dispute_admin',r.id
  from public.user_roles ur
  join public.profiles admin_profile on admin_profile.id=ur.user_id
  where ur.role='SUPER_ADMIN' and admin_profile.account_status='ACTIVE'
    and admin_profile.registration_status='COMPLETED'
  on conflict(user_id,target_role,title,reference_type,reference_id)
    where reference_type is not null and reference_id is not null do nothing;
  get diagnostics v_admin_notification_count=row_count;
  if v_admin_notification_count=0 then
    raise exception 'No active Super Admin is available to receive checkout review';
  end if;
  return jsonb_build_object('requestId',r.id,'status','DISPUTED');
end $$;

create or replace function public.tenant_checkout_requests_list_v1(p_offset integer default 0,p_limit integer default 20)
returns jsonb
language plpgsql
stable
security definer
set search_path=pg_catalog,public,auth
as $$
begin
  if auth.uid() is null or public._tenant_actor('TENANT') is distinct from true then raise exception 'Active tenant account required' using errcode='42501'; end if;
  if p_offset is null or p_limit is null or p_offset<0 or p_limit<1 or p_limit>50 then raise exception 'Invalid pagination'; end if;
  return (
    select jsonb_build_object(
      'totalCount',(select count(*) from public.tenant_checkout_requests r where r.tenant_user_id=auth.uid()),
      'items',coalesce((select jsonb_agg(row_to_json(q) order by submitted_at desc,id)
        from (select r.*,p.property_name,p.property_category,
          s.joining_date,s.stay_type,s.agreed_rent,s.security_deposit
          from public.tenant_checkout_requests r
          join public.properties p on p.id=r.property_id
          join public.tenant_stays s on s.id=r.stay_id
          where r.tenant_user_id=auth.uid()
          order by r.submitted_at desc,r.id limit p_limit offset p_offset) q),'[]'::jsonb)
    )
  );
end $$;

create or replace function public.owner_checkout_requests_list_v1(
  p_property_id uuid default null,
  p_filters jsonb default '{}',
  p_offset integer default 0,
  p_limit integer default 20
) returns jsonb
language plpgsql
stable
security definer
set search_path=pg_catalog,public,auth
as $$
begin
  if auth.uid() is null or public._tenant_actor('OWNER') is distinct from true then raise exception 'Active owner account required' using errcode='42501'; end if;
  if nullif(p_filters->>'status','') is not null and p_filters->>'status' not in ('PENDING','DISPUTED','APPROVED','REJECTED','CANCELLED') then raise exception 'Invalid status'; end if;
  if p_offset is null or p_limit is null or p_offset<0 or p_limit<1 or p_limit>50 then raise exception 'Invalid pagination'; end if;
  if length(coalesce(p_filters::text,''))>1000 then raise exception 'Invalid filters'; end if;
  return (
    with base_scoped as (
      select r.*,p.property_name,
        s.joining_date,s.stay_type,s.agreed_rent,s.security_deposit,
        prof.full_name tenant_name,prof.mobile_number tenant_mobile,
        f.name floor_name,room.room_number,b.code bed_code,
        coalesce((select sum(greatest(0,i.invoice_amount-coalesce((
          select sum(pa.amount)
          from public.tenant_payment_allocations pa
          join public.tenant_rent_payments pay on pay.id=pa.payment_id
          where pa.invoice_id=i.id and pay.reversed_at is null
        ),0))) from public.tenant_rent_invoices i
        where i.stay_id=r.stay_id and i.lifecycle_status='ISSUED'),0) outstanding_rent
      from public.tenant_checkout_requests r
      join public.properties p on p.id=r.property_id
      join public.tenant_stays s on s.id=r.stay_id and s.property_id=r.property_id
      join public.profiles prof on prof.id=r.tenant_user_id
      left join lateral (
        select assignment.*
        from public.tenant_bed_assignments assignment
        where assignment.stay_id=s.id
        order by (assignment.ended_at is null) desc,assignment.started_at desc,assignment.id
        limit 1
      ) ba on true
      left join public.property_beds b on b.id=ba.bed_id
      left join public.property_rooms room on room.id=b.room_id
      left join public.property_floors f on f.id=room.floor_id
      where p.owner_id=auth.uid()
        and (p_property_id is null or r.property_id=p_property_id)
        and (nullif(p_filters->>'tenantSearch','') is null
          or position(lower(p_filters->>'tenantSearch') in lower(coalesce(prof.full_name,'')||' '||coalesce(prof.mobile_number,'')))>0)
        and (nullif(p_filters->>'fromDate','') is null or r.requested_checkout_date>=(p_filters->>'fromDate')::date)
        and (nullif(p_filters->>'toDate','') is null or r.requested_checkout_date<=(p_filters->>'toDate')::date)
    ), filtered as (
      select * from base_scoped
      where nullif(p_filters->>'status','') is null or status=p_filters->>'status'
    )
    select jsonb_build_object(
      'totalCount',(select count(*) from filtered),
      'counts',jsonb_build_object(
        'PENDING',(select count(*) from base_scoped where status='PENDING'),
        'DISPUTED',(select count(*) from base_scoped where status='DISPUTED'),
        'APPROVED',(select count(*) from base_scoped where status='APPROVED'),
        'REJECTED',(select count(*) from base_scoped where status='REJECTED'),
        'CANCELLED',(select count(*) from base_scoped where status='CANCELLED')
      ),
      'items',coalesce((
        select jsonb_agg(row_to_json(q) order by submitted_at desc,id)
        from (select * from filtered order by submitted_at desc,id limit p_limit offset p_offset) q
      ),'[]'::jsonb)
    )
  );
end $$;

create or replace function public.owner_checkout_request_details_v1(p_request_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path=pg_catalog,public,auth
as $$
declare v_request public.tenant_checkout_requests; v_property public.properties;
begin
  if auth.uid() is null or public._tenant_actor('OWNER') is distinct from true then raise exception 'Active owner account required' using errcode='42501'; end if;
  select * into v_request from public.tenant_checkout_requests request_row where request_row.id=p_request_id;
  if v_request.id is null then raise exception 'Request not found'; end if;
  select * into v_property from public.properties property_row where property_row.id=v_request.property_id;
  if v_property.owner_id is distinct from auth.uid() then raise exception 'Request not found or access denied' using errcode='42501'; end if;
  return (
    select jsonb_build_object(
      'request',to_jsonb(v_request),
      'tenant',(select jsonb_build_object('id',pr.id,'name',pr.full_name,'mobile',pr.mobile_number,'avatarUrl',pr.avatar_url) from public.profiles pr where pr.id=v_request.tenant_user_id),
      'stay',(select to_jsonb(s) from public.tenant_stays s where s.id=v_request.stay_id),
      'assignment',(select jsonb_build_object('bed_id',a.bed_id,'bed_code',b.code,'room_number',room.room_number,'floor_name',f.name)
        from public.tenant_bed_assignments a
        join public.property_beds b on b.id=a.bed_id
        join public.property_rooms room on room.id=b.room_id
        join public.property_floors f on f.id=room.floor_id
        where a.stay_id=v_request.stay_id
        order by (a.ended_at is null) desc,a.started_at desc,a.id
        limit 1),
      'property',jsonb_build_object('id',v_property.id,'name',v_property.property_name),
      'outstandingRent',(select coalesce(sum(greatest(0,i.invoice_amount - coalesce((select sum(pa.amount) from public.tenant_payment_allocations pa join public.tenant_rent_payments pay on pay.id=pa.payment_id where pa.invoice_id=i.id and pay.reversed_at is null),0))),0) from public.tenant_rent_invoices i where i.stay_id=v_request.stay_id and i.lifecycle_status='ISSUED')
    )
  );
end $$;

create or replace function public._checkout_review_v1(
  p_request_id uuid,
  p_resolution text,
  p_actual_checkout_date date,
  p_reason text,
  p_owner_remarks text,
  p_idempotency_key text,
  p_actor_kind text
) returns jsonb
language plpgsql
security definer
set search_path=pg_catalog,public,auth
as $$
declare
  r public.tenant_checkout_requests;
  s public.tenant_stays;
  p public.properties;
  v_bed public.property_beds;
  v_assignment record;
  v_assignment_id uuid;
  v_bed_id uuid;
  v_room_id uuid;
  v_agreement_id uuid;
  v_actual_date date;
  v_today date:=timezone('Asia/Kolkata',now())::date;
  v_expected_status text;
  v_final_status text;
  v_assignment_count integer:=0;
  v_rows integer;
  v_existing_key boolean;
  v_payload jsonb;
begin
  if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
  if p_actor_kind='OWNER' then
    if public._tenant_actor('OWNER') is distinct from true then raise exception 'Active owner account required' using errcode='42501'; end if;
    v_expected_status:='PENDING';
  elsif p_actor_kind='ADMIN' then
    if public._tenant_actor('SUPER_ADMIN') is distinct from true
      or auth.jwt()->>'aal' is distinct from 'aal2' then
      raise exception 'Active AAL2 Super Admin required' using errcode='42501';
    end if;
    v_expected_status:='DISPUTED';
  else
    raise exception 'Invalid checkout reviewer';
  end if;
  if p_resolution is null or p_resolution not in ('APPROVE','REJECT') then raise exception 'Invalid checkout resolution'; end if;
  if (p_actor_kind='ADMIN' or p_resolution='REJECT')
    and (p_reason is null or char_length(btrim(p_reason)) not between 3 and 2000) then
    raise exception 'A resolution or rejection reason of 3 to 2000 characters is required';
  end if;
  if p_owner_remarks is not null and char_length(p_owner_remarks)>2000 then raise exception 'Owner remarks are too long'; end if;
  if p_idempotency_key is not null and char_length(p_idempotency_key) not between 8 and 100 then raise exception 'Invalid idempotency key'; end if;
  if p_resolution='REJECT' and p_actual_checkout_date is not null then raise exception 'A rejected request cannot have an actual checkout date'; end if;
  v_payload:=jsonb_build_object(
    'resolution',p_resolution,
    'actualCheckoutDate',p_actual_checkout_date,
    'reason',nullif(btrim(p_reason),''),
    'ownerRemarks',nullif(btrim(p_owner_remarks),'')
  );
  select * into r from public.tenant_checkout_requests where id=p_request_id;
  if r.id is null then raise exception 'Checkout request not found'; end if;
  select * into p from public.properties where id=r.property_id for no key update;
  if p.id is null then raise exception 'Checkout request not found'; end if;
  if p_actor_kind='OWNER' and p.owner_id is distinct from auth.uid() then
    raise exception 'Request not found or access denied' using errcode='42501';
  end if;
  select * into r from public.tenant_checkout_requests where id=p_request_id for update;
  if r.id is null or r.property_id is distinct from p.id then raise exception 'Checkout request not found'; end if;

  if p_idempotency_key is not null then
    if p_actor_kind='OWNER' and p_resolution='APPROVE' then
      select exists(select 1 from public.tenant_checkout_requests other
        where other.tenant_user_id=r.tenant_user_id and other.approve_idempotency_key=p_idempotency_key and other.id<>r.id)
        into v_existing_key;
    elsif p_actor_kind='OWNER' then
      select exists(select 1 from public.tenant_checkout_requests other
        where other.tenant_user_id=r.tenant_user_id and other.reject_idempotency_key=p_idempotency_key and other.id<>r.id)
        into v_existing_key;
    else
      select exists(select 1 from public.tenant_checkout_requests other
        where other.admin_resolved_by=auth.uid() and other.admin_resolution_idempotency_key=p_idempotency_key and other.id<>r.id)
        into v_existing_key;
    end if;
    if v_existing_key then raise exception 'Idempotency key was already used for a different checkout action'; end if;
  end if;

  if p_actor_kind='OWNER' and p_resolution='APPROVE' and r.status='APPROVED' then
    if p_idempotency_key is not null and r.approve_idempotency_key=p_idempotency_key
      and r.approve_idempotency_payload is distinct from v_payload then
      raise exception 'Idempotency key was already used with a different approval payload';
    end if;
    if p_actual_checkout_date is not null and r.actual_checkout_date is distinct from p_actual_checkout_date then
      raise exception 'Checkout was already approved with a different actual date';
    end if;
    if p_owner_remarks is not null and r.owner_remarks is distinct from nullif(btrim(p_owner_remarks),'') then
      raise exception 'Checkout was already approved with different remarks';
    end if;
    return jsonb_build_object('requestId',r.id,'status','APPROVED','bedReleased',true,'idempotent',true);
  elsif p_actor_kind='OWNER' and p_resolution='REJECT' and r.status='REJECTED'
    and r.admin_resolved_at is null then
    if r.rejection_reason is distinct from btrim(p_reason)
      or (p_owner_remarks is not null and r.owner_remarks is distinct from nullif(btrim(p_owner_remarks),'')) then
      raise exception 'Checkout was already rejected with a different reason or remarks';
    end if;
    if p_idempotency_key is not null and r.reject_idempotency_key=p_idempotency_key
      and r.reject_idempotency_payload is distinct from v_payload then
      raise exception 'Idempotency key was already used with a different rejection payload';
    end if;
    return jsonb_build_object('requestId',r.id,'status','REJECTED','idempotent',true);
  elsif p_actor_kind='ADMIN' and r.admin_resolved_at is not null then
    if r.admin_resolved_by is distinct from auth.uid() or r.admin_resolution is distinct from p_resolution
      or r.admin_resolution_reason is distinct from btrim(p_reason) then
      raise exception 'Checkout dispute was already resolved with a different decision';
    end if;
    if p_idempotency_key is not null and r.admin_resolution_idempotency_key=p_idempotency_key
      and r.admin_resolution_idempotency_payload is distinct from v_payload then
      raise exception 'Idempotency key was already used with a different resolution payload';
    end if;
    if p_resolution='APPROVE' and p_actual_checkout_date is not null
      and r.actual_checkout_date is distinct from p_actual_checkout_date then
      raise exception 'Checkout dispute was already resolved with a different actual date';
    end if;
    return jsonb_build_object('requestId',r.id,'status',r.status,'bedReleased',p_resolution='APPROVE','idempotent',true,'resolvedByAdministrator',true);
  end if;

  if r.status is distinct from v_expected_status then
    raise exception 'Checkout request is not eligible for this review action';
  end if;
  if p.deleted_at is not null
    or exists(select 1 from public.property_admin_deletion_jobs j where j.property_id=p.id) then
    raise exception 'Property is unavailable for checkout review';
  end if;
  perform 1 from public.profiles where id=r.tenant_user_id for update;
  select * into s from public.tenant_stays
  where id=r.stay_id and property_id=r.property_id and user_id=r.tenant_user_id
  for update;
  if s.id is null or s.status is distinct from 'ACTIVE' then
    raise exception 'Active stay relationship is invalid';
  end if;

  if p_resolution='REJECT' then
    if p_actor_kind='OWNER' then
      update public.tenant_checkout_requests
      set status='REJECTED',reviewed_by=auth.uid(),reviewed_at=now(),
          rejection_reason=btrim(p_reason),owner_remarks=nullif(btrim(p_owner_remarks),''),
          reject_idempotency_key=p_idempotency_key,reject_idempotency_payload=v_payload,updated_at=now()
      where id=r.id and status='PENDING';
    else
      update public.tenant_checkout_requests
      set status='REJECTED',admin_resolved_by=auth.uid(),admin_resolved_at=now(),
          admin_resolution_reason=btrim(p_reason),admin_resolution='REJECT',
          admin_resolution_idempotency_key=p_idempotency_key,
          admin_resolution_idempotency_payload=v_payload,updated_at=now()
      where id=r.id and status='DISPUTED';
    end if;
    get diagnostics v_rows=row_count;
    if v_rows<>1 then raise exception 'Checkout rejection did not update exactly one request'; end if;
    insert into public.tenant_checkout_audit_events(
      checkout_request_id,property_id,stay_id,tenant_user_id,actor_id,event,previous_status,new_status,detail
    ) values(
      r.id,r.property_id,r.stay_id,r.tenant_user_id,auth.uid(),
      case when p_actor_kind='ADMIN' then 'ADMIN_RESOLVED' else 'REJECTED' end,
      r.status,'REJECTED',
      jsonb_build_object(
        'resolution',p_resolution,
        'reason',btrim(p_reason),
        'statusBeforeEscalation',r.dispute_previous_status,
        'ownerRejectionReason',r.rejection_reason,
        'ownerReviewer',r.reviewed_by,
        'ownerReviewedAt',r.reviewed_at
      )
    );
    insert into public.app_notifications(user_id,target_role,title,body,route,category,reference_type,reference_id)
    values(r.tenant_user_id,'TENANT',
      case when p_actor_kind='ADMIN' then 'Checkout dispute resolved' else 'Checkout request rejected' end,
      case when p_actor_kind='ADMIN'
        then 'An administrator rejected your checkout dispute: '||left(btrim(p_reason),850)
        else 'The owner rejected your checkout request: '||left(btrim(p_reason),850) end,
      '/tenant/my-pg?tab=checkout','CHECKOUT',
      case when p_actor_kind='ADMIN' then 'tenant_checkout_admin' else 'tenant_checkout_request' end,r.id)
    on conflict(user_id,target_role,title,reference_type,reference_id)
      where reference_type is not null and reference_id is not null do nothing;
    insert into public.app_notifications(user_id,target_role,title,body,route,category,reference_type,reference_id)
    values(p.owner_id, 'PG_OWNER',
      case when p_actor_kind='ADMIN' then 'Checkout dispute resolved' else 'Checkout request rejected' end,
      case when p_actor_kind='ADMIN' then 'An administrator rejected the escalated checkout dispute.'
        else 'You rejected the tenant checkout request.' end,
      '/owner/tenants?tab=checkouts','CHECKOUT',
      case when p_actor_kind='ADMIN' then 'tenant_checkout_admin_owner' else 'tenant_checkout_request_owner' end,r.id)
    on conflict(user_id,target_role,title,reference_type,reference_id)
      where reference_type is not null and reference_id is not null do nothing;
    return jsonb_build_object('requestId',r.id,'status','REJECTED','bedReleased',false,'resolvedByAdministrator',p_actor_kind='ADMIN');
  end if;

  select id into v_agreement_id
  from public.tenant_billing_agreements
  where stay_id=r.stay_id and property_id=r.property_id and status='ACTIVE'
  for update;
  v_actual_date:=coalesce(p_actual_checkout_date,v_today);
  if v_actual_date<s.joining_date then
    raise exception 'Actual checkout date must be on or after the stay joining date';
  end if;
  if v_actual_date>v_today then raise exception 'Actual checkout date cannot be in the future'; end if;
  if p_actor_kind='OWNER' and v_actual_date<v_today
    and nullif(btrim(p_owner_remarks),'') is null then
    raise exception 'A reason is required when recording a backdated checkout';
  end if;

  select a.id,a.bed_id,b.room_id into v_assignment_id,v_bed_id,v_room_id
  from public.tenant_bed_assignments a
  join public.property_beds b on b.id=a.bed_id and b.property_id=a.property_id
  where a.stay_id=s.id and a.property_id=s.property_id and a.ended_at is null
  order by a.started_at desc,a.id desc
  limit 1;
  if v_assignment_id is null or v_bed_id is null or v_room_id is null then
    raise exception 'Exactly one active bed assignment is required';
  end if;
  perform 1 from public.property_rooms
  where id=v_room_id and property_id=r.property_id
  for update;
  if not found then raise exception 'Assigned room is not part of the checkout property'; end if;
  for v_assignment in
    select id,bed_id,property_id from public.tenant_bed_assignments
    where stay_id=s.id and property_id=s.property_id and ended_at is null
    order by id for update
  loop
    v_assignment_count:=v_assignment_count+1;
    if v_assignment.id is distinct from v_assignment_id
      or v_assignment.bed_id is distinct from v_bed_id
      or v_assignment.property_id is distinct from r.property_id then
      raise exception 'Active bed assignment relationship changed during checkout';
    end if;
  end loop;
  if v_assignment_count<>1 then raise exception 'Exactly one active bed assignment is required'; end if;
  select * into v_bed from public.property_beds
  where id=v_bed_id and property_id=r.property_id
  for update;
  if v_bed.id is null or v_bed.status is distinct from 'OCCUPIED'
    or v_bed.archived_at is not null then
    raise exception 'Assigned bed is not occupied by the active stay';
  end if;
  if exists(select 1 from public.tenant_bed_assignments other
    where other.bed_id=v_bed_id and other.property_id=r.property_id
      and other.ended_at is null and other.id<>v_assignment_id) then
    raise exception 'Assigned bed has a conflicting active assignment';
  end if;

  if p_actor_kind='OWNER' then
    update public.tenant_checkout_requests
    set status='APPROVED',actual_checkout_date=v_actual_date,
        reviewed_by=auth.uid(),reviewed_at=now(),
        owner_remarks=nullif(btrim(p_owner_remarks),''),
        approve_idempotency_key=p_idempotency_key,
        approve_idempotency_payload=v_payload,updated_at=now()
    where id=r.id and status='PENDING';
  else
    update public.tenant_checkout_requests
    set status='APPROVED',actual_checkout_date=v_actual_date,
        admin_resolved_by=auth.uid(),admin_resolved_at=now(),
        admin_resolution_reason=btrim(p_reason),admin_resolution='APPROVE',
        admin_resolution_idempotency_key=p_idempotency_key,
        admin_resolution_idempotency_payload=v_payload,updated_at=now()
    where id=r.id and status='DISPUTED';
  end if;
  get diagnostics v_rows=row_count;
  if v_rows<>1 then raise exception 'Checkout approval did not update exactly one request'; end if;

  update public.tenant_stays
  set status='ENDED',actual_checkout_date=v_actual_date,ended_at=now()
  where id=s.id and property_id=r.property_id and user_id=r.tenant_user_id and status='ACTIVE';
  get diagnostics v_rows=row_count;
  if v_rows<>1 then raise exception 'Checkout did not end exactly one active stay'; end if;

  if v_agreement_id is not null then
    update public.tenant_billing_agreements
    set status='CANCELLED',updated_by=auth.uid(),updated_at=now()
    where id=v_agreement_id and stay_id=s.id and property_id=r.property_id and status='ACTIVE';
    get diagnostics v_rows=row_count;
    if v_rows<>1 then raise exception 'Checkout did not close the active rent agreement'; end if;
  end if;

  update public.tenant_bed_assignments set ended_at=now()
  where id=v_assignment_id and stay_id=s.id and property_id=r.property_id
    and bed_id=v_bed_id and ended_at is null;
  get diagnostics v_rows=row_count;
  if v_rows<>1 then raise exception 'Checkout did not close exactly one active bed assignment'; end if;

  perform set_config('app.tenant_checkout',s.id::text,true);
  perform set_config('app.tenant_checkout_request',r.id::text,true);
  perform set_config('app.tenant_checkout_assignment',v_assignment_id::text,true);
  update public.property_beds set status='AVAILABLE',updated_at=now()
  where id=v_bed_id and property_id=r.property_id and status='OCCUPIED';
  get diagnostics v_rows=row_count;
  if v_rows<>1 then raise exception 'Checkout did not release exactly one occupied bed'; end if;

  insert into public.tenant_checkout_audit_events(
    checkout_request_id,property_id,stay_id,tenant_user_id,actor_id,event,previous_status,new_status,detail
  ) values(
    r.id,r.property_id,r.stay_id,r.tenant_user_id,auth.uid(),
    case when p_actor_kind='ADMIN' then 'ADMIN_RESOLVED' else 'APPROVED' end,
    r.status,'APPROVED',
    jsonb_build_object(
      'resolution',p_resolution,'actualCheckoutDate',v_actual_date,
      'assignmentId',v_assignment_id,'bedId',v_bed_id,
      'resolutionReason',case when p_actor_kind='ADMIN' then btrim(p_reason) else null end,
      'statusBeforeEscalation',r.dispute_previous_status,
      'ownerRejectionReason',r.rejection_reason,
      'ownerReviewer',r.reviewed_by,'ownerReviewedAt',r.reviewed_at,
      'ownerRemarks',nullif(btrim(p_owner_remarks),''),
      'backdated',v_actual_date<v_today
    )
  );
  insert into public.app_notifications(user_id,target_role,title,body,route,category,reference_type,reference_id)
  values(r.tenant_user_id,
    'TENANT',
    case when p_actor_kind='ADMIN' then 'Checkout dispute resolved' else 'Checkout approved' end,
    case when p_actor_kind='ADMIN' then 'An administrator approved your checkout dispute and released your bed.'
      else 'Your checkout has been approved and your bed has been released.' end,
    '/tenant/my-pg','CHECKOUT',
    case when p_actor_kind='ADMIN' then 'tenant_checkout_admin' else 'tenant_checkout_request' end,r.id)
  on conflict(user_id,target_role,title,reference_type,reference_id)
    where reference_type is not null and reference_id is not null do nothing;
  insert into public.app_notifications(user_id,target_role,title,body,route,category,reference_type,reference_id)
  values(p.owner_id,'PG_OWNER',
    case when p_actor_kind='ADMIN' then 'Checkout dispute resolved' else 'Checkout approved' end,
    case when p_actor_kind='ADMIN' then 'An administrator approved the escalated checkout dispute.'
      else 'The tenant stay and bed occupancy were updated.' end,
    '/owner/tenants?tab=checkouts','CHECKOUT',
    case when p_actor_kind='ADMIN' then 'tenant_checkout_admin_owner' else 'tenant_checkout_request_owner' end,r.id)
  on conflict(user_id,target_role,title,reference_type,reference_id)
    where reference_type is not null and reference_id is not null do nothing;
  return jsonb_build_object(
    'requestId',r.id,'status','APPROVED','bedReleased',true,
    'resolvedByAdministrator',p_actor_kind='ADMIN','actualCheckoutDate',v_actual_date
  );
end $$;

create or replace function public.owner_checkout_request_approve_v1(
  p_request_id uuid,
  p_actual_checkout_date date default null,
  p_owner_remarks text default null,
  p_idempotency_key text default null
) returns jsonb
language sql
security definer
set search_path=pg_catalog,public,auth
as $$
  select public._checkout_review_v1(
    p_request_id,'APPROVE',p_actual_checkout_date,null,p_owner_remarks,p_idempotency_key,'OWNER'
  )
$$;

create or replace function public.owner_checkout_request_reject_v1(
  p_request_id uuid,
  p_rejection_reason text,
  p_owner_remarks text default null,
  p_idempotency_key text default null
) returns jsonb
language sql
security definer
set search_path=pg_catalog,public,auth
as $$
  select public._checkout_review_v1(
    p_request_id,'REJECT',null,p_rejection_reason,p_owner_remarks,p_idempotency_key,'OWNER'
  )
$$;

create or replace function public.admin_checkout_disputes_list_v1(
  p_offset integer default 0,
  p_limit integer default 20
) returns jsonb
language plpgsql
stable
security definer
set search_path=pg_catalog,public,auth
as $$
begin
  if auth.uid() is null or public._tenant_actor('SUPER_ADMIN') is distinct from true
    or auth.jwt()->>'aal' is distinct from 'aal2' then
    raise exception 'Active AAL2 Super Admin required' using errcode='42501';
  end if;
  if p_offset is null or p_limit is null or p_offset<0 or p_limit<1 or p_limit>50 then
    raise exception 'Invalid pagination';
  end if;
  return (
    with eligible as (
      select c.*,p.property_name,owner.full_name owner_name,
        reviewer.full_name owner_reviewer_name,
        tenant.full_name tenant_name,tenant.mobile_number tenant_mobile,
        s.joining_date,s.stay_type,s.agreed_rent,s.security_deposit,s.actual_checkout_date stay_actual_checkout_date,
        f.name floor_name,room.room_number,b.code bed_code,b.id bed_id,
        coalesce(audit.audit_history,'[]'::jsonb) audit_history,
        coalesce((select sum(greatest(0,i.invoice_amount-coalesce((
          select sum(pa.amount) from public.tenant_payment_allocations pa
          join public.tenant_rent_payments pay on pay.id=pa.payment_id
          where pa.invoice_id=i.id and pay.reversed_at is null
        ),0))) from public.tenant_rent_invoices i
        where i.stay_id=c.stay_id and i.lifecycle_status='ISSUED'),0) outstanding_rent
      from public.tenant_checkout_requests c
      join public.properties p on p.id=c.property_id
      join public.tenant_stays s on s.id=c.stay_id and s.property_id=c.property_id
        and s.user_id=c.tenant_user_id and s.status='ACTIVE'
      join public.profiles tenant on tenant.id=c.tenant_user_id
      join public.profiles owner on owner.id=p.owner_id
      left join public.profiles reviewer on reviewer.id=c.reviewed_by
      left join lateral (
        select jsonb_agg(jsonb_build_object(
          'event',event,'actorId',actor_id,'previousStatus',previous_status,
          'newStatus',new_status,'detail',detail,'createdAt',created_at
        ) order by id) audit_history
        from public.tenant_checkout_audit_events
        where checkout_request_id=c.id
      ) audit on true
      left join lateral (
        select a.bed_id from public.tenant_bed_assignments a
        where a.stay_id=s.id and a.property_id=s.property_id and a.ended_at is null
        order by a.started_at desc,a.id desc limit 1
      ) active_assignment on true
      left join public.property_beds b on b.id=active_assignment.bed_id and b.property_id=c.property_id
      left join public.property_rooms room on room.id=b.room_id and room.property_id=c.property_id
      left join public.property_floors f on f.id=room.floor_id and f.property_id=c.property_id
      where c.status='DISPUTED' and p.deleted_at is null
        and not exists(select 1 from public.property_admin_deletion_jobs j where j.property_id=p.id)
    )
    select jsonb_build_object(
      'totalCount',(select count(*) from eligible),
      'items',coalesce((select jsonb_agg(row_to_json(page) order by disputed_at desc,id)
        from (select * from eligible order by disputed_at desc,id limit p_limit offset p_offset) page),'[]'::jsonb)
    )
  );
end $$;

create or replace function public.admin_checkout_dispute_resolve_v1(
  p_request_id uuid,
  p_resolution text,
  p_resolution_reason text,
  p_actual_checkout_date date default null,
  p_idempotency_key text default null
) returns jsonb
language sql
security definer
set search_path=pg_catalog,public,auth
as $$
  select public._checkout_review_v1(
    p_request_id,p_resolution,p_actual_checkout_date,p_resolution_reason,null,p_idempotency_key,'ADMIN'
  )
$$;

create or replace function public.tenant_current_stay_v1()
returns jsonb
language plpgsql
stable
security definer
set search_path=pg_catalog,public,auth
as $$
begin
  if auth.uid() is null or public._tenant_actor('TENANT') is distinct from true then raise exception 'Active tenant account required' using errcode='42501'; end if;
  return coalesce((
    select to_jsonb(q) from (
      select s.*,p.property_name,p.property_category,
        l.complete_address,l.city,l.locality,
        ba.bed_id,b.code bed_code,r.room_number,r.floor_id,f.name floor_name
      from public.tenant_stays s
      join public.properties p on p.id=s.property_id
      left join public.property_locations l on l.property_id=p.id
      left join public.tenant_bed_assignments ba on ba.stay_id=s.id and ba.ended_at is null
      left join public.property_beds b on b.id=ba.bed_id
      left join public.property_rooms r on r.id=b.room_id
      left join public.property_floors f on f.id=r.floor_id
      where s.user_id=auth.uid() and s.status='ACTIVE'
      limit 1
    ) q
  ),'null'::jsonb);
end
$$;

create or replace function public.tenant_stay_history_v1(p_offset integer default 0,p_limit integer default 20)
returns jsonb
language plpgsql
stable
security definer
set search_path=pg_catalog,public,auth
as $$
begin
  if auth.uid() is null or public._tenant_actor('TENANT') is distinct from true then raise exception 'Active tenant account required' using errcode='42501'; end if;
  if p_offset is null or p_limit is null or p_offset<0 or p_limit<1 or p_limit>50 then raise exception 'Invalid pagination'; end if;
  return (
    with scoped as (
      select s.*,p.property_name,p.property_category,l.complete_address,l.city,l.locality,
        ba.bed_id,b.code bed_code,r.room_number,r.floor_id,f.name floor_name,
        c.requested_checkout_date,c.status checkout_status,c.rejection_reason
      from public.tenant_stays s
      join public.properties p on p.id=s.property_id
      left join public.property_locations l on l.property_id=p.id
      left join lateral (
        select assignment.id,assignment.bed_id
        from public.tenant_bed_assignments assignment
        where assignment.stay_id=s.id and assignment.property_id=s.property_id
        order by assignment.started_at desc,assignment.id desc
        limit 1
      ) ba on true
      left join public.property_beds b on b.id=ba.bed_id
      left join public.property_rooms r on r.id=b.room_id
      left join public.property_floors f on f.id=r.floor_id
      left join lateral (
        select * from public.tenant_checkout_requests c
        where c.stay_id=s.id and c.property_id=s.property_id
        order by c.submitted_at desc,c.id desc limit 1
      ) c on true
      where s.user_id=auth.uid()
    )
    select jsonb_build_object(
      'totalCount',(select count(*) from scoped),
      'items',coalesce((select jsonb_agg(row_to_json(q) order by joining_date desc,id)
        from (select * from scoped order by joining_date desc,id desc limit p_limit offset p_offset) q),'[]'::jsonb)
    )
  );
end $$;

create or replace function public.rent_generate_due_invoices_v1(
  p_property_id uuid, p_through_date date, p_limit integer default 100,
  p_after_stay_id uuid default null, p_after_period_start date default null
) returns jsonb language plpgsql security definer set search_path='' as $$
declare
  v_today date:=timezone('Asia/Kolkata',now())::date;
  v_candidate record;
  v_stay public.tenant_stays%rowtype;
  v_agreement record;
  v_period_start date; v_period_end date; v_natural_end date;
  v_days integer; v_amount numeric(12,2); v_invoice_number text; v_count integer:=0;
  v_due date; v_deadline date; v_full_cycle boolean; v_period_count integer;
  v_last_stay_id uuid; v_next_period_start date; v_skipped integer:=0;
  v_has_invoice boolean; v_has_more boolean:=false; r record;
begin
  if auth.role() is distinct from 'service_role'
    and not public._rent_owner_authorized(p_property_id) then
    raise exception 'Owner access required' using errcode='42501';
  end if;
  if p_through_date is null or p_through_date>v_today
    or p_limit is null or p_limit not between 1 and 500 then
    raise exception 'Invalid invoice generation date or limit';
  end if;

  perform 1
  from public.properties property_row
  where property_row.id=p_property_id
  for key share;

  for v_candidate in
    select s.id as stay_id
    from public.tenant_billing_agreements a
    join public.tenant_stays s on s.id=a.stay_id and s.property_id=a.property_id
    where a.property_id=p_property_id and a.status='ACTIVE' and s.status='ACTIVE'
      and a.effective_date<=p_through_date
      and (
        (a.billing_model='DAILY'
          and not exists(select 1 from public.tenant_rent_invoices i
            where i.agreement_id=a.id and i.lifecycle_status='ISSUED'))
        or (a.billing_model<>'DAILY'
          and coalesce((select max(i.period_end) from public.tenant_rent_invoices i
            where i.agreement_id=a.id and i.lifecycle_status='ISSUED'),a.effective_date)
            <=p_through_date
            and (s.planned_checkout is null
              or coalesce((select max(i.period_end) from public.tenant_rent_invoices i
                where i.agreement_id=a.id and i.lifecycle_status='ISSUED'),a.effective_date)
                <s.planned_checkout))
      )
      and (
        p_after_stay_id is null
        or s.id>p_after_stay_id
        or (s.id=p_after_stay_id and p_after_period_start is not null)
      )
    order by s.id
    limit p_limit
    for update of s
  loop
    v_last_stay_id:=v_candidate.stay_id;

    select stay_row.* into v_stay
    from public.tenant_stays stay_row
    where stay_row.id=v_candidate.stay_id
    for update;
    if not found or v_stay.property_id is distinct from p_property_id
      or v_stay.status is distinct from 'ACTIVE' then
      v_skipped:=v_skipped+1;
      continue;
    end if;

    select a.*,s.stay_type,s.joining_date,s.planned_checkout,s.days as stay_days
    into v_agreement
    from public.tenant_billing_agreements a
    join public.tenant_stays s on s.id=a.stay_id and s.property_id=a.property_id
    where a.stay_id=v_stay.id and a.property_id=p_property_id
      and a.status='ACTIVE' and s.status='ACTIVE'
    for update of a;
    if not found or v_agreement.stay_id is distinct from v_stay.id
      or v_agreement.property_id is distinct from p_property_id
      or v_agreement.status is distinct from 'ACTIVE' then
      v_skipped:=v_skipped+1;
      continue;
    end if;

    if p_through_date<v_agreement.effective_date then
      v_skipped:=v_skipped+1;
      continue;
    end if;
    if v_agreement.billing_model='DAILY' then
      if exists(select 1 from public.tenant_rent_invoices
          where agreement_id=v_agreement.id and lifecycle_status='ISSUED') then
        v_skipped:=v_skipped+1;
        continue;
      end if;
      if p_through_date<v_agreement.joining_date then
        v_skipped:=v_skipped+1;
        continue;
      end if;
      v_period_start:=v_agreement.billing_start_date;
      v_period_end:=coalesce(v_agreement.planned_checkout,v_period_start+v_agreement.stay_days);
      v_days:=v_period_end-v_period_start;
      if v_days<=0 then
        v_skipped:=v_skipped+1;
        continue;
      end if;
      v_due:=case v_agreement.deadline_policy
        when 'JOINING_DATE' then v_period_start
        when 'CHECKOUT_DATE' then v_period_end
        else v_agreement.deadline_date end;
      v_deadline:=v_due+v_agreement.grace_days;
      v_invoice_number:=concat('INV-',to_char(now(),'YYYYMMDD'),'-',
        upper(replace(v_agreement.id::text,'-','')));
      insert into public.tenant_rent_invoices(invoice_number,agreement_id,stay_id,property_id,
        invoice_type,billing_model,period_start,period_end,chargeable_days,agreed_rent,
        discount_snapshot,invoice_amount,original_due_date,final_payment_deadline,calculation_snapshot)
      values(v_invoice_number,v_agreement.id,v_agreement.stay_id,v_agreement.property_id,
        'DAILY_STAY','DAILY',v_period_start,v_period_end,v_days,v_agreement.agreed_rent,
        greatest(0,coalesce((v_agreement.terms_snapshot->>'baseRent')::numeric,v_agreement.agreed_rent)-v_agreement.agreed_rent),
        v_agreement.agreed_rent*v_days,v_due,v_deadline,
        jsonb_build_object('method','DAILY','days',v_days,'rent',v_agreement.agreed_rent))
      on conflict do nothing;
      if found then v_count:=v_count+1;
      else v_skipped:=v_skipped+1; end if;
    else
      select coalesce(max(i.period_end),v_agreement.effective_date),
        exists(select 1 from public.tenant_rent_invoices i
          where i.agreement_id=v_agreement.id and i.lifecycle_status='ISSUED')
      into v_period_start,v_has_invoice
      from public.tenant_rent_invoices i
      where i.agreement_id=v_agreement.id and i.lifecycle_status='ISSUED';
      v_period_start:=greatest(v_period_start,v_agreement.effective_date);
      if v_period_start>p_through_date then
        v_skipped:=v_skipped+1;
        continue;
      end if;
      if not v_has_invoice then
        r:=public._rent_first_invoice_period(
          v_agreement.billing_model,v_agreement.anchor_day,v_agreement.proration_method,
          v_period_start,v_agreement.agreed_rent,v_agreement.planned_checkout);
        v_period_end:=r.f2;
      elsif v_agreement.billing_model='MONTHLY_FIXED_DATE' then
        v_period_end:=public._rent_fixed_first(v_period_start,v_agreement.anchor_day);
        if v_period_end=v_period_start then
          v_period_end:=public._rent_next_anchor(v_period_start,v_agreement.anchor_day);
        end if;
      else
        v_period_end:=public._rent_next_anchor(v_period_start,v_agreement.anchor_day);
      end if;
      v_period_count:=0;
      loop
        exit when v_count>=p_limit;
        exit when v_period_start>p_through_date;
        exit when v_period_count>=120;
        exit when v_period_end<=v_period_start;
        exit when v_agreement.planned_checkout is not null
          and v_period_start>=v_agreement.planned_checkout;
        v_natural_end:=v_period_end;
        v_period_end:=least(v_period_end,coalesce(v_agreement.planned_checkout,v_period_end));
        v_days:=v_period_end-v_period_start;
        v_full_cycle:=(
          (v_agreement.billing_model='MONTHLY_JOINING_DATE'
            and v_period_start=public._rent_anchor_on_or_after(
              v_period_start,v_agreement.anchor_day)
            and v_period_end=v_natural_end)
          or (v_agreement.billing_model='MONTHLY_FIXED_DATE'
            and public._rent_fixed_first(v_period_start,v_agreement.anchor_day)=v_period_start
            and v_period_end=v_natural_end)
        );
        v_amount:=case
          when v_full_cycle then v_agreement.agreed_rent
          when v_agreement.proration_method='STANDARD_30'
            then round(v_agreement.agreed_rent*v_days/30,2)
          else public._rent_actual_proration(v_agreement.agreed_rent,v_period_start,v_period_end)
        end;
        v_due:=v_period_start;
        v_deadline:=v_due+v_agreement.grace_days;
        v_invoice_number:=concat('INV-',to_char(now(),'YYYYMMDD'),'-',
          upper(replace(v_agreement.id::text,'-','')),'-',to_char(v_period_start,'YYYYMMDD'));
        insert into public.tenant_rent_invoices(invoice_number,agreement_id,stay_id,property_id,
          invoice_type,billing_model,period_start,period_end,chargeable_days,agreed_rent,
          discount_snapshot,invoice_amount,original_due_date,final_payment_deadline,calculation_snapshot)
        values(v_invoice_number,v_agreement.id,v_agreement.stay_id,v_agreement.property_id,
          case when v_full_cycle then 'MONTHLY_FULL' else 'MONTHLY_PRORATED' end,
          v_agreement.billing_model,v_period_start,v_period_end,v_days,v_agreement.agreed_rent,0,
          v_amount,v_due,v_deadline,
          jsonb_build_object('method',v_agreement.proration_method,'days',v_days,'rent',v_agreement.agreed_rent))
        on conflict do nothing;
        if found then v_count:=v_count+1;
        else v_skipped:=v_skipped+1; end if;
        v_period_start:=v_period_end;
        v_period_end:=public._rent_next_anchor(v_period_start,v_agreement.anchor_day);
        v_period_count:=v_period_count+1;
      end loop;
      if (v_count>=p_limit or v_period_count>=120)
        and v_period_start<=p_through_date
        and (v_agreement.planned_checkout is null
          or v_period_start<v_agreement.planned_checkout)
        and v_period_end>v_period_start then
        v_has_more:=true;
        v_next_period_start:=v_period_start;
      end if;
      if v_period_count>=120 then
        exit;
      end if;
    end if;

    if v_count>=p_limit then
      if not v_has_more then
        select exists(
          select 1 from public.tenant_billing_agreements a
          join public.tenant_stays s on s.id=a.stay_id and s.property_id=a.property_id
          where a.property_id=p_property_id and a.status='ACTIVE' and s.status='ACTIVE'
            and a.effective_date<=p_through_date
            and s.id>v_last_stay_id
            and (
              (a.billing_model='DAILY'
                and not exists(select 1 from public.tenant_rent_invoices i
                  where i.agreement_id=a.id and i.lifecycle_status='ISSUED'))
              or (a.billing_model<>'DAILY'
                and coalesce((select max(i.period_end) from public.tenant_rent_invoices i
                  where i.agreement_id=a.id and i.lifecycle_status='ISSUED'),a.effective_date)
                  <=p_through_date
                and (s.planned_checkout is null
                  or coalesce((select max(i.period_end) from public.tenant_rent_invoices i
                    where i.agreement_id=a.id and i.lifecycle_status='ISSUED'),a.effective_date)
                    <s.planned_checkout))
            )
        ) into v_has_more;
      end if;
      exit;
    end if;
  end loop;

  if not v_has_more and v_last_stay_id is not null then
    select exists(
      select 1 from public.tenant_billing_agreements a
      join public.tenant_stays s on s.id=a.stay_id and s.property_id=a.property_id
      where a.property_id=p_property_id and a.status='ACTIVE' and s.status='ACTIVE'
        and a.effective_date<=p_through_date
        and s.id>v_last_stay_id
        and (
          (a.billing_model='DAILY'
            and not exists(select 1 from public.tenant_rent_invoices i
              where i.agreement_id=a.id and i.lifecycle_status='ISSUED'))
          or (a.billing_model<>'DAILY'
            and coalesce((select max(i.period_end) from public.tenant_rent_invoices i
              where i.agreement_id=a.id and i.lifecycle_status='ISSUED'),a.effective_date)
              <=p_through_date
            and (s.planned_checkout is null
              or coalesce((select max(i.period_end) from public.tenant_rent_invoices i
                where i.agreement_id=a.id and i.lifecycle_status='ISSUED'),a.effective_date)
                <s.planned_checkout))
        )
    ) into v_has_more;
  end if;
  return jsonb_build_object(
    'generated',v_count,'skipped',v_skipped,'throughDate',p_through_date,
    'lastStayId',v_last_stay_id,'nextPeriodStart',v_next_period_start,
    'hasMore',v_has_more
  );
end $$;

revoke all on function public.rent_generate_due_invoices_v1(uuid,date,integer,uuid,date) from public,anon;
grant execute on function public.rent_generate_due_invoices_v1(uuid,date,integer,uuid,date) to authenticated,service_role;

-- Extend the M24 inventory guard to permit the single authorized checkout release.
create or replace function public._guard_property_inventory()
returns trigger
language plpgsql
security definer
set search_path=pg_catalog,public,auth
as $$
declare
  v_property_id uuid;
  v_room public.property_rooms;
  v_count integer;
  v_capacity integer;
  v_checkout_release boolean:=false;
begin
  v_property_id := case when TG_OP = 'DELETE' then old.property_id else new.property_id end;
  if TG_OP = 'DELETE' then
    if auth.role() = 'service_role'
      and exists (
        select 1
        from public.property_admin_deletion_jobs j
        join public.properties p on p.id = j.property_id
        where j.id::text = current_setting('app.property_delete_job', true)
          and j.property_id = v_property_id
          and j.status = 'PENDING_MEDIA_CLEANUP'
          and p.deleted_at is not null
      ) then
      return old;
    end if;
    raise exception 'Archive inventory; physical deletion requires the property finalizer'
      using errcode='42501';
  end if;
  if TG_TABLE_NAME='property_beds' and TG_OP='UPDATE'
    and old.status='OCCUPIED' and new.status='AVAILABLE'
    and (to_jsonb(new)-array['status','updated_at']) is not distinct from (to_jsonb(old)-array['status','updated_at']) then
    select exists (
      select 1
      from public.tenant_checkout_requests c
      join public.tenant_stays s on s.id=c.stay_id and s.property_id=c.property_id
      join public.tenant_bed_assignments a on a.stay_id=s.id and a.property_id=s.property_id
      join public.properties p on p.id=c.property_id
      where c.id::text=current_setting('app.tenant_checkout_request',true)
        and s.id::text=current_setting('app.tenant_checkout',true)
        and a.id::text=current_setting('app.tenant_checkout_assignment',true)
        and a.bed_id=new.id and a.property_id=v_property_id and a.ended_at is not null
        and s.status='ENDED' and s.actual_checkout_date is not null
        and s.actual_checkout_date=c.actual_checkout_date
        and c.status='APPROVED' and c.tenant_user_id=s.user_id
        and p.approval_status='APPROVED' and p.deleted_at is null
        and not exists(select 1 from public.property_admin_deletion_jobs j where j.property_id=p.id)
        and not exists(select 1 from public.tenant_bed_assignments active
          where active.bed_id=new.id and active.property_id=v_property_id and active.ended_at is null)
        and not exists(select 1 from public.tenant_bed_assignments active
          where active.stay_id=s.id and active.property_id=s.property_id and active.ended_at is null)
        and (
          (p.owner_id=auth.uid() and c.reviewed_by=auth.uid()
            and c.admin_resolved_at is null and public._tenant_actor('OWNER') is true)
          or (
            c.admin_resolved_by=auth.uid()
            and c.admin_resolution='APPROVE'
            and exists(
              select 1 from public.user_roles ur join public.profiles pr on pr.id=ur.user_id
              where ur.user_id=auth.uid() and ur.role='SUPER_ADMIN'
                and pr.account_status='ACTIVE' and pr.registration_status='COMPLETED'
                and auth.jwt()->>'aal'='aal2'
            )
          )
        )
    ) into v_checkout_release;
  end if;
  if not v_checkout_release then
    perform public._inventory_authorize(v_property_id, true);
  end if;
  if TG_OP = 'UPDATE' then
    if new.property_id <> old.property_id
      or (to_jsonb(new)->>'id') is distinct from (to_jsonb(old)->>'id') then
      raise exception 'Inventory identity cannot change' using errcode='22023';
    end if;
    if to_jsonb(old)->>'archived_at' is not null then
      raise exception 'Archived inventory is read only';
    end if;
  end if;
  new.updated_at := clock_timestamp();
  if TG_TABLE_NAME = 'property_beds' then
    select * into v_room
    from public.property_rooms
    where id = new.room_id and property_id = v_property_id
    for update;
    if not found or v_room.archived_at is not null then raise exception 'Room unavailable'; end if;
    if TG_OP='UPDATE' and old.status='OCCUPIED' and new.status='AVAILABLE' then
      if not v_checkout_release
        or (to_jsonb(new)-array['status','updated_at']) is distinct from (to_jsonb(old)-array['status','updated_at'])
        or exists(select 1 from public.tenant_bed_assignments active
          where active.bed_id=new.id and active.property_id=new.property_id and active.ended_at is null) then
        raise exception 'Checkout bed release requires an approved checkout transition';
      end if;
    elsif new.status = 'OCCUPIED' or (TG_OP = 'UPDATE' and old.status = 'OCCUPIED') then
      if TG_OP <> 'UPDATE' then raise exception 'Occupied beds require validated allocation'; end if;
      if old.status <> 'AVAILABLE' or new.status <> 'OCCUPIED'
        or (to_jsonb(new)-array['status','updated_at']) is distinct from (to_jsonb(old)-array['status','updated_at'])
        or not exists (
          select 1 from public.tenant_bed_assignments a join public.tenant_stays s on s.id=a.stay_id
          where a.bed_id=new.id and a.property_id=new.property_id and a.ended_at is null
          and s.status='ACTIVE' and s.created_by=auth.uid()
          and s.id::text=current_setting('app.tenant_allocation',true)
        ) then raise exception 'Occupied status requires validated tenant allocation; checkout and transfer are not available'; end if;
    end if;
    if TG_OP = 'UPDATE' and (new.room_id <> old.room_id or new.code <> old.code) then
      raise exception 'Bed room and code are permanent; edit the label instead';
    end if;
    if TG_OP = 'INSERT'
      and (v_room.status <> 'ACTIVE'
        or not exists (
          select 1 from public.property_floors
          where id=v_room.floor_id and active and archived_at is null
        )) then raise exception 'New beds require an active room and floor'; end if;
    if TG_OP = 'UPDATE'
      and new.archived_at is null
      and (v_room.status <> 'ACTIVE' or v_room.archived_at is not null
        or not exists (
          select 1 from public.property_floors
          where id=v_room.floor_id and active and archived_at is null
        ))
      and (old.archived_at is not null or old.status = 'INACTIVE') then
      raise exception 'Cannot reactivate a bed while its room or floor is inactive or archived';
    end if;
    select count(*) into v_count
    from public.property_beds
    where room_id=new.room_id and archived_at is null and id<>new.id;
    if new.archived_at is null and v_count >= v_room.capacity then raise exception 'Room capacity exceeded'; end if;
    if TG_OP='UPDATE' and new.archived_at is not null and old.status in ('OCCUPIED','RESERVED') then
      raise exception 'Occupied or reserved beds cannot be archived';
    end if;
  elsif TG_TABLE_NAME='property_rooms' then
    if TG_OP='UPDATE' and (new.sharing_type_id<>old.sharing_type_id or new.status<>'ACTIVE' or new.archived_at is not null)
      and exists(
        select 1 from public.tenant_bed_assignments a
        join public.property_beds b on b.id=a.bed_id
        where b.room_id=new.id and a.ended_at is null
      ) then raise exception 'Active tenant assignments protect this room'; end if;
    select capacity into v_capacity
    from public.property_sharing_types
    where id=new.sharing_type_id and property_id=v_property_id and archived_at is null and active;
    if not found
      or not exists (
        select 1 from public.property_floors
        where id=new.floor_id and property_id=v_property_id and archived_at is null and active
      ) then raise exception 'Floor/sharing configuration does not belong to this active property inventory'; end if;
    if new.capacity>v_capacity then raise exception 'Room capacity cannot exceed sharing capacity'; end if;
    if TG_OP='UPDATE' then
      if new.floor_id<>old.floor_id then raise exception 'Room floor cannot change; transfers require a dedicated contract'; end if;
      select count(*) into v_count from public.property_beds where room_id=new.id and archived_at is null;
      if new.capacity<v_count then raise exception 'Capacity is below the existing bed count'; end if;
      if new.status='INACTIVE' and exists(
        select 1 from public.property_beds where room_id=new.id and archived_at is null and status not in ('INACTIVE','MAINTENANCE')
      ) then raise exception 'Inactive rooms cannot retain available or occupied beds'; end if;
      if new.archived_at is not null and exists(
        select 1 from public.property_beds where room_id=new.id and archived_at is null
      ) then raise exception 'Archive all beds in this room before archiving the room'; end if;
    end if;
  elsif TG_TABLE_NAME='property_floors' then
    if TG_OP='UPDATE' and (new.archived_at is not null or not new.active)
      and exists(select 1 from public.property_rooms r where r.floor_id=new.id and r.archived_at is null and r.status='ACTIVE')
    then raise exception 'Inactive or archived floors cannot retain active rooms'; end if;
    if TG_OP='UPDATE' and new.archived_at is not null
      and exists(select 1 from public.property_rooms r where r.floor_id=new.id and r.archived_at is null)
    then raise exception 'Archive all rooms on this floor before archiving the floor'; end if;
    if TG_OP='UPDATE' and (new.archived_at is not null or not new.active)
      and exists(
        select 1 from public.property_beds b
        join public.property_rooms r on r.id=b.room_id
        where r.floor_id=new.id and b.archived_at is null and b.status<>'INACTIVE'
      ) then raise exception 'Inactive or archived floors cannot retain active beds'; end if;
  elsif TG_TABLE_NAME='property_sharing_types' then
    if TG_OP='UPDATE' and new.capacity < (
      select coalesce(max(r.capacity),0) from public.property_rooms r
      where r.sharing_type_id=new.id and r.archived_at is null
    ) then raise exception 'Sharing capacity cannot be below existing room capacity'; end if;
    if TG_OP='UPDATE' and (new.archived_at is not null or not new.active)
      and exists(select 1 from public.property_rooms where sharing_type_id=new.id and archived_at is null)
    then raise exception 'Sharing type is used by existing rooms'; end if;
  end if;
  return new;
end $$;

do $permissions$
declare f record;
begin
  for f in
    select oid::regprocedure signature,proname
    from pg_proc
    where pronamespace='public'::regnamespace
      and proname in (
        'location_save_preferences_v1','location_set_checkin_storage_consent_v1',
        'location_save_checkin_v1','location_remove_checkins_v1',
        'location_purge_expired_checkins_v1','nearby_properties_v1','nearby_local_services_v1','local_services_list_v1',
        'app_notification_mark_read_v1','tenant_checkout_request_create_v1',
        'tenant_checkout_request_cancel_v1','tenant_checkout_dispute_submit_v1','tenant_checkout_requests_list_v1',
        'owner_checkout_requests_list_v1','owner_checkout_request_details_v1',
        'owner_checkout_request_approve_v1','owner_checkout_request_reject_v1',
        'admin_checkout_disputes_list_v1','admin_checkout_dispute_resolve_v1',
        'tenant_current_stay_v1','tenant_stay_history_v1',
        '_checkout_review_v1','_tenant_checkout_audit_immutable_v1'
      )
  loop
    execute format('revoke all on function %s from public, anon, authenticated', f.signature);
  end loop;
end $permissions$;

revoke all on function public._guard_property_inventory() from public,anon,authenticated;
revoke all on function public._inventory_authorize(uuid,boolean) from public,anon,authenticated;

grant execute on function public.location_save_preferences_v1(text,double precision,double precision,double precision,timestamptz,text) to authenticated;
grant execute on function public.location_set_checkin_storage_consent_v1(boolean) to authenticated;
grant execute on function public.location_save_checkin_v1(double precision,double precision,double precision,timestamptz,text,uuid) to authenticated;
grant execute on function public.location_remove_checkins_v1() to authenticated;
grant execute on function public.app_notification_mark_read_v1(uuid) to authenticated;
grant execute on function public.nearby_properties_v1(double precision,double precision,integer,jsonb,integer,integer) to anon,authenticated;
grant execute on function public.nearby_local_services_v1(double precision,double precision,integer,text,integer,integer) to anon,authenticated;
grant execute on function public.local_services_list_v1(text,text,text,integer,integer) to anon,authenticated;
grant execute on function public.tenant_checkout_request_create_v1(uuid,date,text,text,text) to authenticated;
grant execute on function public.tenant_checkout_request_cancel_v1(uuid,text) to authenticated;
grant execute on function public.tenant_checkout_dispute_submit_v1(uuid,text,text) to authenticated;
grant execute on function public.tenant_checkout_requests_list_v1(integer,integer) to authenticated;
grant execute on function public.owner_checkout_requests_list_v1(uuid,jsonb,integer,integer) to authenticated;
grant execute on function public.owner_checkout_request_details_v1(uuid) to authenticated;
grant execute on function public.owner_checkout_request_approve_v1(uuid,date,text,text) to authenticated;
grant execute on function public.owner_checkout_request_reject_v1(uuid,text,text,text) to authenticated;
grant execute on function public.admin_checkout_disputes_list_v1(integer,integer) to authenticated;
grant execute on function public.admin_checkout_dispute_resolve_v1(uuid,text,text,date,text) to authenticated;
grant execute on function public.tenant_current_stay_v1() to authenticated;
grant execute on function public.tenant_stay_history_v1(integer,integer) to authenticated;

grant execute on function public._tenant_actor(text),public._tenant_can_read(uuid) to authenticated;
grant select on public.user_location_preferences,public.user_location_checkins,public.app_notifications,public.tenant_checkout_requests,public.tenant_checkout_audit_events to authenticated;
grant select on public.local_services to anon,authenticated;

notify pgrst,'reload schema';
commit;
