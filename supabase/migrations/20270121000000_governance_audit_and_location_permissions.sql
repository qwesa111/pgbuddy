-- Prepared M54. No hosted changes performed.
begin;

-- Fail the migration, not a later auth request, on an incompatible managed schema.
-- Hosted ownership/trigger behavior still requires the separately documented staging checks.
do $$ begin
  if current_user <> 'postgres' then raise exception 'M54 must be reviewed and applied as postgres'; end if;
  if (select count(*) from information_schema.columns where table_schema='auth' and table_name='sessions'
    and ((column_name in ('id','user_id') and udt_name='uuid') or (column_name='created_at' and udt_name='timestamptz'))) <> 3
    then raise exception 'Unsupported auth.sessions schema'; end if;
  if not exists(select 1 from pg_roles where rolname='supabase_auth_admin') then raise exception 'Auth role is unavailable'; end if;
end $$;

create table public.governance_audit_events (
  id uuid primary key default gen_random_uuid(),
  -- No profile FK: account deletion cannot mutate append-only history.
  actor_id uuid,
  actor_role text not null check(actor_role in ('SUPER_ADMIN','OWNER','TENANT','SYSTEM','UNKNOWN')),
  category text not null, action text not null, target_type text, target_id uuid,
  outcome text not null check(outcome in ('SUCCESS','FAILED','BLOCKED')),
  summary text not null, metadata jsonb not null default '{}',
  occurred_at timestamptz not null default now(), event_key text unique
);
create index governance_audit_occurred_idx on public.governance_audit_events(occurred_at desc,id);
create index governance_audit_actor_idx on public.governance_audit_events(actor_id,occurred_at desc,id);
create index governance_audit_category_idx on public.governance_audit_events(category,occurred_at desc,id);
create table public.governance_location_permission_events (
  id uuid primary key default gen_random_uuid(), user_id uuid not null,
  login_event_id uuid references public.governance_audit_events(id),
  event_type text not null, permission_status text not null,
  consent_status text not null, purpose text not null default 'OPTIONAL_LOGIN_AREA',
  location_expires_at timestamptz,
  occurred_at timestamptz not null default now()
);
create index governance_location_user_idx on public.governance_location_permission_events(user_id,occurred_at desc,id);
create index governance_permission_login_idx on public.governance_location_permission_events(login_event_id,occurred_at desc);
create table public.governance_login_consents (
  user_id uuid primary key references public.profiles(id) on delete cascade,
  id uuid not null unique, enabled boolean not null,
  version text not null default 'login-area-v1' check(version='login-area-v1'),
  updated_at timestamptz not null default now()
);
create table public.governance_login_capture_claims (
  login_event_id uuid primary key references public.governance_audit_events(id),
  user_id uuid not null references public.profiles(id) on delete cascade,
  received_expires_at timestamptz, consent_id uuid not null, claimed_at timestamptz not null default now(), expires_at timestamptz not null
);
create table public.user_login_location_events (
  id uuid primary key, login_event_id uuid not null unique references public.governance_audit_events(id),
  user_id uuid not null references public.profiles(id) on delete cascade,
  latitude_cell integer not null check(latitude_cell between -900 and 899),
  longitude_cell integer not null check(longitude_cell between -1800 and 1799),
  captured_at timestamptz not null, received_at timestamptz not null default now(),
  consent_id uuid not null, consent_version text not null check(consent_version='login-area-v1'),
  source text not null default 'CLIENT_REPORTED_APPROXIMATE' check(source='CLIENT_REPORTED_APPROXIMATE'),
  expires_at timestamptz not null
);
create index governance_login_location_user_idx on public.user_login_location_events(user_id,captured_at desc,id);
create index governance_login_location_expiry_idx on public.user_login_location_events(expires_at);
create index governance_login_claim_expiry_idx on public.governance_login_capture_claims(expires_at);
-- Proposed defaults. No scheduling or archive activation until explicitly approved.
create table public.governance_retention_policy (
  singleton boolean primary key default true check(singleton),
  local_hours integer not null default 24 check(local_hours between 1 and 24),
  location_days integer not null default 30 check(location_days between 1 and 30),
  archive_after_days integer not null default 90 check(archive_after_days between 30 and 365),
  archive_days integer not null default 365 check(archive_days between 1 and 3650),
  cleanup_batch_size integer not null default 1000 check(cleanup_batch_size between 100 and 10000),
  auxiliary_batch_size integer not null default 1000 check(auxiliary_batch_size between 100 and 10000),
  consent_enable_daily_limit integer not null default 6 check(consent_enable_daily_limit between 1 and 100),
  permission_daily_limit integer not null default 24 check(permission_daily_limit between 1 and 100),
  archive_enabled boolean not null default false
);
insert into public.governance_retention_policy(singleton) values(true);
create table public.governance_sync_limits (
  user_id uuid primary key references public.profiles(id) on delete cascade,
  window_at timestamptz not null, requests integer not null
);
create index governance_sync_limits_window_idx on public.governance_sync_limits(window_at,user_id);
create table public.governance_client_event_limits (
  user_id uuid not null references public.profiles(id) on delete cascade,
  operation text not null check(operation in ('ENABLE','PERMISSION')),
  window_at timestamptz not null, requests integer not null,
  primary key(user_id,operation)
);
create index governance_client_event_window_idx on public.governance_client_event_limits(window_at,user_id,operation);
create table public.governance_location_purge_requests (
  user_id uuid primary key references public.profiles(id) on delete cascade,
  requested_at timestamptz not null default now()
);
create index governance_location_purge_requested_idx on public.governance_location_purge_requests(requested_at,user_id);
create table public.governance_cleanup_state (
  singleton boolean primary key default true check(singleton),
  last_completed_at timestamptz, last_result jsonb not null default '{}'
);
insert into public.governance_cleanup_state(singleton) values(true);
create function public._governance_client_event_allow_v1(p_operation text) returns boolean
language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare v_limit integer; v_requests integer; v_day timestamptz:=date_trunc('day',now() at time zone 'UTC') at time zone 'UTC';
begin
  if auth.uid() is null or p_operation not in ('ENABLE','PERMISSION') then raise exception 'Invalid event limit'; end if;
  select case p_operation when 'ENABLE' then consent_enable_daily_limit else permission_daily_limit end into v_limit from public.governance_retention_policy;
  insert into public.governance_client_event_limits values(auth.uid(),p_operation,v_day,1)
  on conflict(user_id,operation) do update set window_at=v_day,
    requests=case when governance_client_event_limits.window_at<v_day then 1 else least(governance_client_event_limits.requests+1,v_limit+1) end
  returning requests into v_requests;
  return v_requests<=v_limit;
end;
$$;
create function public._governance_append_only_v1() returns trigger
language plpgsql set search_path=pg_catalog as $$
begin raise exception 'Governance events are append-only' using errcode='42501'; end;
$$;
create trigger governance_audit_append_only before update or delete on public.governance_audit_events
for each row execute function public._governance_append_only_v1();
create trigger governance_permission_append_only before update or delete on public.governance_location_permission_events
for each row execute function public._governance_append_only_v1();
create function public._governance_admin_v1() returns void
language plpgsql stable security definer set search_path=pg_catalog,public,auth as $$
begin
  if auth.uid() is null or coalesce(auth.jwt()->>'aal','')<>'aal2' or not exists(
    select 1 from public.profiles p join public.user_roles r on r.user_id=p.id
    where p.id=auth.uid() and r.role='SUPER_ADMIN' and p.account_status='ACTIVE' and p.registration_status='COMPLETED'
  ) then raise exception 'Active AAL2 Super Admin required' using errcode='42501'; end if;
end;
$$;
create function public._governance_member_v1() returns void
language plpgsql stable security definer set search_path=pg_catalog,public,auth as $$
begin
  if auth.uid() is null or not exists(
    select 1 from public.profiles p join public.user_roles r on r.user_id=p.id
    where p.id=auth.uid() and r.role in ('OWNER','TENANT') and p.account_status='ACTIVE' and p.registration_status='COMPLETED'
  ) then raise exception 'Active completed owner or tenant required' using errcode='42501'; end if;
end;
$$;
-- A new session is not evidence of a completed interactive login, auth method or AAL2.
-- Trusted session establishment only; refresh updates never fire this trigger.
-- Verify auth.sessions id/user_id/created_at and trigger privileges in staging.
create function public._governance_session_created_v1() returns trigger
language plpgsql security definer set search_path=pg_catalog,public as $$
begin
  insert into public.governance_audit_events(id,actor_id,actor_role,category,action,target_type,target_id,outcome,summary,occurred_at,event_key)
  values(new.id,new.user_id,coalesce((select role from public.user_roles where user_id=new.user_id and role in ('OWNER','TENANT','SUPER_ADMIN')),'UNKNOWN'),
    'Authentication','SESSION_ESTABLISHED','User',new.user_id,'SUCCESS','Authentication session established.',coalesce(new.created_at,statement_timestamp()),'session:'||new.id)
  on conflict(id) do nothing;
  return new;
end;
$$;
alter function public._governance_session_created_v1() owner to postgres;
revoke all on function public._governance_session_created_v1() from public,anon,authenticated,service_role;
grant execute on function public._governance_session_created_v1() to supabase_auth_admin;
create trigger governance_session_created after insert on auth.sessions
for each row execute function public._governance_session_created_v1();
create function public._governance_registration_v1() returns trigger
language plpgsql security definer set search_path=pg_catalog,public as $$
begin
  if new.registration_status='COMPLETED' and old.registration_status is distinct from new.registration_status then
    insert into public.governance_audit_events(actor_id,actor_role,category,action,target_type,target_id,outcome,summary,event_key)
    values(new.id,coalesce((select role from public.user_roles where user_id=new.id),'SYSTEM'),
      'Registration','REGISTRATION_COMPLETED','User',new.id,'SUCCESS','Account registration completed.','registration:'||new.id)
    on conflict(event_key) do nothing;
  end if;
  return new;
end;
$$;
create trigger governance_registration after update of registration_status on public.profiles
for each row execute function public._governance_registration_v1();
create function public.governance_login_consent_read_v1(p_expected_user_id uuid) returns jsonb
language plpgsql stable security definer set search_path=pg_catalog,public,auth as $$
begin
  if auth.uid() is null or p_expected_user_id is distinct from auth.uid() then raise exception 'Account changed' using errcode='42501'; end if;
  return (select jsonb_build_object('id',id,'enabled',enabled,'version',version) from public.governance_login_consents where user_id=auth.uid());
end;
$$;
create function public.governance_login_consent_v1(p_enabled boolean,p_consent_id uuid,p_expected_user_id uuid,p_previous_consent_id uuid default null) returns jsonb
language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare v_old public.governance_login_consents; v_login uuid; v_permission text;
begin
  if auth.uid() is null or p_expected_user_id is distinct from auth.uid() then raise exception 'Account changed' using errcode='42501'; end if;
  if p_enabled is null or p_consent_id is null then raise exception 'Invalid consent' using errcode='22023'; end if;
  -- Withdrawal remains available for suspended/incomplete accounts and is never rate-limited.
  if p_enabled then perform public._governance_member_v1(); end if;
  perform pg_advisory_xact_lock(hashtextextended(auth.uid()::text,54));
  select * into v_old from public.governance_login_consents where user_id=auth.uid() for update;
  if v_old.id=p_consent_id and v_old.enabled=p_enabled then return public.governance_login_consent_read_v1(auth.uid()); end if;
  if p_enabled then
    if v_old.enabled then return public.governance_login_consent_read_v1(auth.uid()); end if;
    if v_old.id is distinct from p_previous_consent_id then raise exception 'Consent changed; reload preferences' using errcode='40001'; end if;
    if not public._governance_client_event_allow_v1('ENABLE') then raise exception 'Consent enable limit reached; withdrawal remains available' using errcode='P0001'; end if;
  end if;
  insert into public.governance_login_consents(user_id,id,enabled) values(auth.uid(),p_consent_id,p_enabled)
  on conflict(user_id) do update set id=excluded.id,enabled=excluded.enabled,updated_at=now();
  -- Changing the reference hides all old payloads immediately and invalidates uploads.
  -- Physical removal is bounded here and resumed by the cleanup worker.
  if not p_enabled then
    insert into public.governance_location_purge_requests(user_id) values(auth.uid())
    on conflict(user_id) do nothing;
    delete from public.user_login_location_events where id in(
      select id from public.user_login_location_events where user_id=auth.uid() order by received_at,id limit 1000 for update skip locked);
    -- Repeated Not Now/withdrawals rotate the cancellation reference, but append no duplicate event.
    if v_old.enabled is false then return public.governance_login_consent_read_v1(auth.uid()); end if;
  end if;
  select id into v_login from public.governance_audit_events where id=(auth.jwt()->>'session_id')::uuid and actor_id=auth.uid() and action='SESSION_ESTABLISHED';
  select permission_status into v_permission from public.user_location_preferences where user_id=auth.uid();
  insert into public.governance_location_permission_events(user_id,login_event_id,event_type,permission_status,consent_status)
  values(auth.uid(),v_login,case when p_enabled then 'CONSENT_ACCEPTED' else 'CONSENT_DECLINED' end,
    coalesce(v_permission,'UNKNOWN'),case when p_enabled then 'ACCEPTED' when v_old.enabled then 'REVOKED' else 'DECLINED' end);
  return public.governance_login_consent_read_v1(auth.uid());
end;
$$;
create function public.governance_login_capture_claim_v1(p_session_id uuid,p_consent_id uuid) returns jsonb
language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare v_id uuid;
begin
  perform public._governance_member_v1();
  perform pg_advisory_xact_lock(hashtextextended(auth.uid()::text,54));
  if p_session_id is distinct from (auth.jwt()->>'session_id')::uuid or not exists(
    select 1 from public.governance_login_consents where user_id=auth.uid() and enabled and id=p_consent_id
  ) then raise exception 'Consent or session mismatch' using errcode='42501'; end if;
  insert into public.governance_login_capture_claims(login_event_id,user_id,consent_id,expires_at)
  select id,auth.uid(),p_consent_id,occurred_at+make_interval(hours=>policy.local_hours)
  from public.governance_audit_events cross join public.governance_retention_policy policy
  where id=p_session_id and actor_id=auth.uid() and action='SESSION_ESTABLISHED' and occurred_at>now()-interval '10 minutes'
  on conflict(login_event_id) do nothing returning login_event_id into v_id;
  return jsonb_build_object('id',v_id);
end;
$$;
create function public.governance_login_permission_v1(p_session_id uuid,p_status text,p_consent_id uuid,p_expected_user_id uuid) returns void
language plpgsql security definer set search_path=pg_catalog,public,auth as $$
begin
  perform public._governance_member_v1();
  if p_expected_user_id is distinct from auth.uid() or p_session_id is distinct from (auth.jwt()->>'session_id')::uuid
    or p_status is null or p_status not in ('GRANTED','DENIED','UNKNOWN') then raise exception 'Invalid permission observation' using errcode='22023'; end if;
  perform pg_advisory_xact_lock(hashtextextended(auth.uid()::text,54));
  if not exists(select 1 from public.governance_login_consents where user_id=auth.uid() and id=p_consent_id and enabled) then
    raise exception 'Current recording consent required' using errcode='42501'; end if;
  if not exists(select 1 from public.governance_audit_events where id=p_session_id and actor_id=auth.uid() and action='SESSION_ESTABLISHED') then return; end if;
  -- One observation of each state per authenticated session, even if the client alternates states.
  if exists(select 1 from public.governance_location_permission_events where login_event_id=p_session_id and event_type='CLIENT_PERMISSION_OBSERVED' and permission_status=p_status) then return; end if;
  if not public._governance_client_event_allow_v1('PERMISSION') then return; end if;
  insert into public.governance_location_permission_events(user_id,login_event_id,event_type,permission_status,consent_status)
  values(auth.uid(),p_session_id,'CLIENT_PERMISSION_OBSERVED',p_status,'ACCEPTED');
end;
$$;
create function public.governance_login_location_sync_v1(p_records jsonb) returns jsonb
language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare r jsonb; v_id uuid; v_login uuid; v_consent uuid; v_capture timestamptz; v_lat integer; v_lon integer;
  v_claim public.governance_login_capture_claims; v_current public.governance_login_consents;
  v_status text; v_results jsonb:='[]'; v_count integer; v_days integer; v_received integer;
begin
  perform public._governance_member_v1();
  if p_records is null or jsonb_typeof(p_records)<>'array' then raise exception 'Invalid batch' using errcode='22023'; end if;
  if jsonb_array_length(p_records) not between 1 and 20 or octet_length(p_records::text)>16384 then raise exception 'Invalid batch size' using errcode='22023'; end if;
  perform pg_advisory_xact_lock(hashtextextended(auth.uid()::text,54));
  insert into public.governance_sync_limits values(auth.uid(),now(),1)
  on conflict(user_id) do update set window_at=case when governance_sync_limits.window_at<now()-interval '1 minute' then now() else governance_sync_limits.window_at end,
    requests=case when governance_sync_limits.window_at<now()-interval '1 minute' then 1 else governance_sync_limits.requests+1 end returning requests into v_count;
  if v_count>10 then return jsonb_build_object('rateLimited',true); end if;
  select * into v_current from public.governance_login_consents where user_id=auth.uid() for update;
  select location_days into v_days from public.governance_retention_policy;
  for r in select value from jsonb_array_elements(p_records) loop
    v_status:='INVALID';
    begin
      if jsonb_typeof(r)<>'object' or (r - array['id','loginEventId','userId','latitudeCell','longitudeCell','capturedAt','consentId','consentVersion'])<>'{}'::jsonb
        or not (r ?& array['id','loginEventId','userId','latitudeCell','longitudeCell','capturedAt','consentId','consentVersion'])
        then raise exception 'Unexpected fields' using errcode='22023'; end if;
      v_id:=(r->>'id')::uuid; v_login:=(r->>'loginEventId')::uuid; v_consent:=(r->>'consentId')::uuid;
      v_capture:=(r->>'capturedAt')::timestamptz;
      if jsonb_typeof(r->'latitudeCell') is distinct from 'number' or jsonb_typeof(r->'longitudeCell') is distinct from 'number'
        or (r->>'latitudeCell') !~ '^-?[0-9]+$' or (r->>'longitudeCell') !~ '^-?[0-9]+$' then raise exception 'Integer cells required' using errcode='22023'; end if;
      v_lat:=(r->>'latitudeCell')::integer; v_lon:=(r->>'longitudeCell')::integer;
      select * into v_claim from public.governance_login_capture_claims where login_event_id=v_login and user_id=auth.uid();
      if (r->>'userId')::uuid is distinct from auth.uid() or v_claim.login_event_id is null then v_status:='UNAUTHORIZED';
      elsif v_current.enabled is distinct from true or v_current.id is distinct from v_consent or v_claim.consent_id is distinct from v_consent then v_status:='REVOKED';
      elsif v_claim.expires_at<=now() or v_capture+make_interval(days=>v_days)<=now() then v_status:='EXPIRED';
      elsif v_id is null or v_capture is null or not isfinite(v_capture) or v_capture<v_claim.claimed_at-interval '1 minute' or v_capture>least(now()+interval '1 minute',v_claim.claimed_at+interval '5 minutes')
        or v_lat not between -900 and 899 or v_lon not between -1800 and 1799 or r->>'consentVersion' is distinct from 'login-area-v1' then v_status:='INVALID';
      else
        insert into public.user_login_location_events(id,login_event_id,user_id,latitude_cell,longitude_cell,captured_at,consent_id,consent_version,expires_at)
        values(v_id,v_login,auth.uid(),v_lat,v_lon,v_capture,v_consent,'login-area-v1',v_capture+make_interval(days=>v_days)) on conflict do nothing;
        if exists(select 1 from public.user_login_location_events where id=v_id and login_event_id=v_login and user_id=auth.uid() and consent_id=v_consent
          and latitude_cell=v_lat and longitude_cell=v_lon and captured_at=v_capture and expires_at>now()) then
          update public.governance_login_capture_claims set received_expires_at=v_capture+make_interval(days=>v_days) where login_event_id=v_login and received_expires_at is null;
          get diagnostics v_received=row_count;
          if v_received=1 then
            insert into public.governance_location_permission_events(user_id,login_event_id,event_type,permission_status,consent_status,location_expires_at)
            values(auth.uid(),v_login,'CLIENT_LOCATION_RECEIVED','GRANTED','ACCEPTED',v_capture+make_interval(days=>v_days));
          end if;
          v_status:='ACKNOWLEDGED';
        end if;
      end if;
    exception when invalid_text_representation or datetime_field_overflow or invalid_datetime_format or numeric_value_out_of_range or invalid_parameter_value or not_null_violation then v_status:='INVALID';
    end;
    v_results:=v_results||jsonb_build_array(jsonb_build_object('id',left(r->>'id',36),'status',v_status));
  end loop;
  return jsonb_build_object('results',v_results);
end;
$$;
create function public._governance_location_status_v1(p_id uuid) returns text
language sql stable security definer set search_path=pg_catalog,public as $$
  select case when exists(select 1 from public.user_login_location_events l join public.governance_login_consents c on c.user_id=l.user_id and c.id=l.consent_id and c.enabled where l.login_event_id=p_id and l.expires_at>now()) then 'Available'
    when exists(select 1 from public.governance_location_permission_events where login_event_id=p_id and (consent_status in ('DECLINED','REVOKED') or permission_status='DENIED')) then 'Permission declined'
    when exists(select 1 from public.governance_location_permission_events where login_event_id=p_id and event_type='CLIENT_LOCATION_RECEIVED' and location_expires_at<=now()) then 'Expired'
    else 'Not provided' end;
$$;

create or replace function public.governance_audit_list_v1(
  p_limit integer default 10,
  p_offset integer default 0,
  p_search text default null,
  p_category text default null,
  p_role text default null,
  p_outcome text default null,
  p_user_id uuid default null,
  p_property_id uuid default null,
  p_permission_status text default null,
  p_consent_status text default null,
  p_date_from timestamptz default null,
  p_date_to timestamptz default null
)
returns jsonb
language plpgsql
security definer
stable
set search_path = pg_catalog, public, auth
as $$
declare
  v_admin uuid := auth.uid();
  v_result jsonb;
begin
  if v_admin is null
    or coalesce(auth.jwt() ->> 'aal','') <> 'aal2'
    or not exists (
      select 1
      from public.user_roles r
      join public.profiles p on p.id=r.user_id
      where r.user_id=v_admin and r.role='SUPER_ADMIN'
        and p.account_status='ACTIVE' and p.registration_status='COMPLETED'
    ) then
    raise exception 'Active AAL2 Super Admin required' using errcode='42501';
  end if;
  if p_limit is null or p_limit not between 1 and 100
    or p_offset is null or p_offset < 0
    or (p_search is not null and char_length(p_search)>160)
    or (p_role is not null and p_role not in ('SUPER_ADMIN','OWNER','TENANT','SYSTEM','UNKNOWN'))
    or (p_permission_status is not null and p_permission_status not in ('UNKNOWN','PROMPT','GRANTED','DENIED','UNSUPPORTED','RESTRICTED','REVOKED'))
    or (p_consent_status is not null and p_consent_status not in ('NOT_REQUESTED','PENDING','ACCEPTED','DECLINED','REVOKED','EXPIRED'))
    or (p_outcome is not null and p_outcome not in ('SUCCESS','FAILED','BLOCKED'))
    or (p_category is not null and p_category not in (
      'Authentication','Registration','PG Owner','Tenant','Property','Administrator',
      'Financial','Document Access','Location Verification','Location Permission',
      'Location Sharing Requests','Security Events'
    ))
    or (p_date_from is not null and p_date_to is not null and p_date_to <= p_date_from) then
    raise exception 'Invalid audit filter parameters' using errcode='22023';
  end if;

  -- Explicit per-source metadata allowlists below; raw JSON, reasons and document references are never returned.
  with events as (
    select g.id::text as id,'governance' as source,g.occurred_at,g.category,
      g.actor_id,g.actor_role,g.action,g.target_type,g.target_id,
      case g.action when 'SESSION_ESTABLISHED' then 'Authentication session established; interactive login completion is not inferred.'
        when 'REGISTRATION_COMPLETED' then 'Account registration completed.' else 'Governance event recorded.' end as summary,g.outcome,
      '{}'::jsonb as metadata,lp.permission_status as location_permission,lp.consent_status as location_consent
    from public.governance_audit_events g
    left join lateral(select permission_status,consent_status from public.governance_location_permission_events
      where login_event_id=g.id order by occurred_at desc,id limit 1) lp on true
    union all
    select 'permission:'||l.id::text,'location_permission',l.occurred_at,case when l.event_type in ('CONSENT_ACCEPTED','CONSENT_DECLINED') then 'Location Sharing Requests' else 'Location Permission' end,l.user_id,
      coalesce((select role from public.user_roles where user_id=l.user_id),'SYSTEM'),l.event_type,'User',l.user_id,
      'Optional login recording preference or client permission observation.','SUCCESS',jsonb_build_object('purpose','OPTIONAL_LOGIN_AREA'),l.permission_status,l.consent_status
    from public.governance_location_permission_events l
    union all
    select 'property_status:'||h.id::text,'property_status',h.created_at,case when h.action_type='APPROVED_AND_LOCATION_VERIFIED' then 'Location Verification' else 'Property' end,
      h.actor_user_id,
      coalesce((select r.role from public.user_roles r where r.user_id=h.actor_user_id limit 1),'SYSTEM'),
      h.action_type,'Property',h.property_id,
      'Property workflow transition recorded.','SUCCESS',
      jsonb_build_object('previousStatus',case when h.previous_status in ('DRAFT','SUBMITTED','UNDER_REVIEW','PENDING','REQUESTED','APPROVED','REJECTED','CANCELLED','CORRECTIONS_REQUIRED','PUBLISHED','UNPUBLISHED','ARCHIVED','DELETED','DISPUTED','RESOLVED','COMPLETED','DISPUTE_SUBMITTED','ADMIN_RESOLVED') then h.previous_status end,'newStatus',case when h.new_status in ('DRAFT','SUBMITTED','UNDER_REVIEW','PENDING','REQUESTED','APPROVED','REJECTED','CANCELLED','CORRECTIONS_REQUIRED','PUBLISHED','UNPUBLISHED','ARCHIVED','DELETED','DISPUTED','RESOLVED','COMPLETED','DISPUTE_SUBMITTED','ADMIN_RESOLVED') then h.new_status end),
      null,null
    from public.property_status_history h
    union all
    select 'tenant_onboarding:'||e.id::text,'tenant_onboarding',e.created_at,
      case when e.event='PRIVATE_MEDIA_ACCESSED' then 'Document Access' else 'Tenant' end,
      e.actor_id,
      coalesce((select r.role from public.user_roles r where r.user_id=e.actor_id limit 1),'SYSTEM'),
      e.event,'Onboarding',e.onboarding_id,
      'Tenant onboarding operation recorded.','SUCCESS',
      '{}'::jsonb,null,null
    from public.tenant_onboarding_events e
    union all
    select 'tenant_checkout:'||c.id::text,'tenant_checkout',c.created_at,'Tenant',
      c.actor_id,
      coalesce((select r.role from public.user_roles r where r.user_id=c.actor_id limit 1),'SYSTEM'),
      c.event,'Stay',c.stay_id,c.event,
      'SUCCESS',
      jsonb_build_object('previousStatus',case when c.previous_status in ('DRAFT','SUBMITTED','UNDER_REVIEW','PENDING','REQUESTED','APPROVED','REJECTED','CANCELLED','CORRECTIONS_REQUIRED','PUBLISHED','UNPUBLISHED','ARCHIVED','DELETED','DISPUTED','RESOLVED','COMPLETED','DISPUTE_SUBMITTED','ADMIN_RESOLVED') then c.previous_status end,'newStatus',case when c.new_status in ('DRAFT','SUBMITTED','UNDER_REVIEW','PENDING','REQUESTED','APPROVED','REJECTED','CANCELLED','CORRECTIONS_REQUIRED','PUBLISHED','UNPUBLISHED','ARCHIVED','DELETED','DISPUTED','RESOLVED','COMPLETED','DISPUTE_SUBMITTED','ADMIN_RESOLVED') then c.new_status end),null,null
    from public.tenant_checkout_audit_events c
    union all
    select 'tenant_billing:'||b.id::text,'tenant_billing',b.created_at,'Financial',
      b.actor_id,
      coalesce((select r.role from public.user_roles r where r.user_id=b.actor_id limit 1),'SYSTEM'),
      b.event,'Property',b.property_id,'Billing operation recorded.','SUCCESS',jsonb_build_object('invoiceId',b.invoice_id,'agreementId',b.agreement_id),null,null
    from public.tenant_billing_events b
    union all
    select 'payment_correction:'||p.id::text,'payment_correction',p.edited_at,'Financial',
      p.edited_by,
      coalesce((select r.role from public.user_roles r where r.user_id=p.edited_by limit 1),'SYSTEM'),
      'PAYMENT_CORRECTED','Property',p.property_id,'Payment correction recorded.','SUCCESS',
      jsonb_build_object('stayId',p.stay_id),
      null,null
    from public.tenant_payment_corrections p
    union all
    select 'expense:'||e.id::text,'expense',e.created_at,'Financial',
      e.actor_id,
      coalesce((select r.role from public.user_roles r where r.user_id=e.actor_id limit 1),'SYSTEM'),
      e.event,'Expense',e.expense_id,'Expense operation recorded.','SUCCESS',
      jsonb_build_object('scope',e.scope),null,null
    from public.expense_audit_events e
    union all
    select 'property_review:'||r.id::text,'property_review',r.created_at,'Property',
      r.actor_user_id,
      coalesce((select ur.role from public.user_roles ur where ur.user_id=r.actor_user_id limit 1),'SYSTEM'),
      r.event_type,'Review',r.review_id,r.event_type,'SUCCESS',
      jsonb_strip_nulls(jsonb_build_object('revisionNumber',case when jsonb_typeof(r.updated_values->'revisionNumber')='number' and r.updated_values->>'revisionNumber' ~ '^[0-9]{1,6}$' then r.updated_values->'revisionNumber' end,
        'deleted',case when jsonb_typeof(r.updated_values->'deleted')='boolean' then r.updated_values->'deleted' end)),null,null
    from public.property_review_audit_events r
    union all
    select 'startup_event:'||s.id::text,'startup_event',s.created_at,'Property',
      s.actor_id,
      coalesce((select r.role from public.user_roles r where r.user_id=s.actor_id limit 1),'UNKNOWN'),
      s.action,'Startup Event',s.event_id,'Startup event operation recorded.','SUCCESS',
      jsonb_strip_nulls(jsonb_build_object('version',case when jsonb_typeof(s.updated_state->'version')='number' and s.updated_state->>'version' ~ '^[0-9]{1,6}$' then s.updated_state->'version' end,
        'featured',case when jsonb_typeof(s.updated_state->'featured')='boolean' then s.updated_state->'featured' end)),null,null
    from public.startup_event_audit_events s
    union all
    select 'notification:'||n.id::text,'notification',n.created_at,'Administrator',
      n.actor_id,
      coalesce((select r.role from public.user_roles r where r.user_id=n.actor_id limit 1),'SYSTEM'),
      n.event,'Notification',n.campaign_id,'Notification operation recorded.','SUCCESS',jsonb_build_object('noticeId',n.notice_id),null,null
    from public.notification_audit_events n
    union all
    -- M36 records current consent, not historical sharing requests. Never synthesize a withdrawal.
    select 'checkin_consent_state:'||pref.user_id::text,'checkin_consent_state',pref.checkin_storage_consent_at,
      'Location Sharing Requests',pref.user_id,coalesce((select role from public.user_roles where user_id=pref.user_id),'UNKNOWN'),
      'CHECKIN_STORAGE_CONSENT_CURRENT','User',pref.user_id,'Current check-in storage consent; not a sharing request or historical permission record.',
      'SUCCESS',jsonb_build_object('recordKind','CURRENT_STATE','purpose','CHECKIN_STORAGE'),pref.permission_status,'ACCEPTED'
    from public.user_location_preferences pref where pref.checkin_storage_consent_at is not null
    union all
    select 'property_location_state:'||loc.property_id::text,'property_location_state',loc.verified_at,'Location Verification',loc.verified_by,
      coalesce((select role from public.user_roles where user_id=loc.verified_by),'UNKNOWN'),
      'PROPERTY_LOCATION_VERIFICATION_CURRENT','Property',loc.property_id,'Current verified property location; no matching history event is available.',
      'SUCCESS',jsonb_build_object('recordKind','CURRENT_STATE','verificationStatus','VERIFIED'),null,null
    from public.property_locations loc where loc.verification_status='VERIFIED' and loc.verified_at is not null
      and not exists(select 1 from public.property_status_history h where h.property_id=loc.property_id and h.action_type='APPROVED_AND_LOCATION_VERIFIED' and h.created_at=loc.verified_at)
    union all
    select 'policy_consent:'||uc.id::text,'policy_consent',uc.accepted_at,'Registration',uc.user_id,
      coalesce((select role from public.user_roles where user_id=uc.user_id),'UNKNOWN'),
      'POLICY_CONSENT_ACCEPTED','User',uc.user_id,'Terms and privacy policy acceptance recorded; this does not grant location recording consent.',
      'SUCCESS',jsonb_build_object('termsAccepted',true,'privacyAccepted',true),null,null
    from public.user_consents uc
  ), filtered as (
    select e.*
    from events e
    where (p_category is null or e.category=p_category)
      and (p_role is null or e.actor_role=p_role)
      and (p_outcome is null or e.outcome=p_outcome)
      and (p_user_id is null or e.actor_id=p_user_id)
      and (p_property_id is null or (e.target_type='Property' and e.target_id=p_property_id))
      and (p_permission_status is null or e.location_permission=p_permission_status)
      and (p_consent_status is null or e.location_consent=p_consent_status)
      and (p_date_from is null or e.occurred_at>=p_date_from)
      and (p_date_to is null or e.occurred_at<p_date_to)
      and (
        p_search is null
        or e.id ilike '%'||left(p_search,160)||'%'
        or e.action ilike '%'||left(p_search,160)||'%'
        or e.summary ilike '%'||left(p_search,160)||'%'
        or e.target_id::text ilike '%'||left(p_search,160)||'%'
        or exists (
          select 1 from public.profiles pr
          where pr.id=e.actor_id
            and pr.full_name ilike '%'||left(p_search,160)||'%'
        )
      )
  ), paged as (
    select f.* from filtered f
    order by f.occurred_at desc,f.id
    limit p_limit offset p_offset
  )
  select jsonb_build_object(
    'items',coalesce((
      select jsonb_agg(
        jsonb_build_object(
          'id',p.id,'source',p.source,'occurredAt',p.occurred_at,
          'category',p.category,'actorId',p.actor_id,
          'actorName',(select pr.full_name from public.profiles pr where pr.id=p.actor_id),
          'actorRole',p.actor_role,'action',p.action,'targetType',p.target_type,
          'targetId',p.target_id,'summary',p.summary,'outcome',p.outcome,
          'metadata',p.metadata,'locationPermission',p.location_permission,
          'locationConsent',p.location_consent,
          'locationAvailability',case when p.source='governance' and p.action='SESSION_ESTABLISHED' then public._governance_location_status_v1(p.id::uuid) else 'Not provided' end
        ) order by p.occurred_at desc,p.id
      ) from paged p
    ),'[]'::jsonb),
    'totalCount',(select count(*) from filtered),
    'summary',jsonb_build_object(
      'total',(select count(*) from filtered),
      'superAdminActions',(select count(*) from filtered where actor_role='SUPER_ADMIN'),
      'ownerActivity',(select count(*) from filtered where actor_role='OWNER'),
      'tenantActivity',(select count(*) from filtered where actor_role='TENANT'),
      'authentication',(select count(*) from filtered where category='Authentication'),
      'documentAccess',(select count(*) from filtered where category='Document Access'),
      'locationPermission',(select count(*) from filtered where category='Location Permission'),
      'locationConsent',(select count(*) from filtered where category='Location Sharing Requests'),
      'locationAudits',(select count(*) from filtered where category='Location Verification'),
      'security',(select count(*) from filtered where category='Security Events' or (source='governance' and category='Authentication' and action in ('AUTHENTICATION_FAILED','MFA_VERIFICATION_FAILED','AUTHORIZATION_DENIED') and outcome in ('FAILED','BLOCKED')))
    )
  ) into v_result;
  return v_result;
end;
$$;

revoke all on function public.governance_audit_list_v1(
  integer,integer,text,text,text,text,uuid,uuid,text,text,timestamptz,timestamptz
) from public,anon;
grant execute on function public.governance_audit_list_v1(
  integer,integer,text,text,text,text,uuid,uuid,text,text,timestamptz,timestamptz
) to authenticated;

create function public.governance_login_history_v1(
  p_user_id uuid,p_limit integer default 10,p_offset integer default 0,
  p_search text default null,p_date_from timestamptz default null,p_date_to timestamptz default null
) returns jsonb language plpgsql stable security definer set search_path=pg_catalog,public,auth as $$
declare v_result jsonb;
begin
  perform public._governance_admin_v1();
  if p_user_id is null or p_limit is null or p_limit not between 1 and 100 or p_offset is null or p_offset<0
    or length(p_search)>160 or p_date_to<=p_date_from then raise exception 'Invalid history filters' using errcode='22023'; end if;
  with history as (
    select g.id,g.occurred_at,l.captured_at,l.received_at,l.expires_at,
      case when l.id is not null then (l.latitude_cell::numeric/10+0.05)::text||','||(l.longitude_cell::numeric/10+0.05)::text end as area,
      coalesce(lp.permission_status,case when l.id is not null then 'GRANTED' else 'UNKNOWN' end) as permission,
      coalesce(lp.consent_status,case when l.id is not null then 'ACCEPTED' else 'NOT_REQUESTED' end) as consent,
      public._governance_location_status_v1(g.id) as availability
    from public.governance_audit_events g
    left join public.user_login_location_events l on l.login_event_id=g.id and l.expires_at>now()
      and exists(select 1 from public.governance_login_consents c where c.user_id=l.user_id and c.id=l.consent_id and c.enabled)
    left join lateral(select permission_status,consent_status from public.governance_location_permission_events
      where login_event_id=g.id order by occurred_at desc,id limit 1) lp on true
    where g.actor_id=p_user_id and g.action='SESSION_ESTABLISHED' and g.category='Authentication'
      and (p_date_from is null or g.occurred_at>=p_date_from) and (p_date_to is null or g.occurred_at<p_date_to)
  ), filtered as (
    select * from history where p_search is null or id::text ilike '%'||p_search||'%'
      or area ilike '%'||p_search||'%' or availability ilike '%'||p_search||'%'
  ), paged as (select * from filtered order by occurred_at desc,id limit p_limit offset p_offset)
  select jsonb_build_object(
    'profile',(select jsonb_build_object('id',p.id,'name',p.full_name,'role',r.role,'accountStatus',p.account_status,'registrationStatus',p.registration_status)
      from public.profiles p left join public.user_roles r on r.user_id=p.id where p.id=p_user_id),
    'totalCount',(select count(*) from filtered),
    'items',coalesce((select jsonb_agg(jsonb_build_object('id',id,'occurredAt',occurred_at,'capturedAt',captured_at,'receivedAt',received_at,
      'expiresAt',expires_at,'area',area,'permission',permission,'consent',consent,'availability',availability) order by occurred_at desc,id) from paged),'[]'::jsonb)
  ) into v_result;
  return v_result;
end;
$$;

create table public.governance_audit_archive_batches (
  id uuid primary key default gen_random_uuid(), bucket_name text not null default 'pgbuddy-governance-archive' check(bucket_name='pgbuddy-governance-archive'),
  object_path text not null unique, period_start timestamptz not null, period_end timestamptz not null,
  record_count integer not null check(record_count between 1 and 500), checksum text,
  created_at timestamptz not null default now(), verified_at timestamptz,
  status text not null default 'PENDING' check(status in ('PENDING','VERIFIED','DELETING','DELETED')),
  retention_expiry timestamptz not null, lease_token uuid, lease_until timestamptz not null default now()
);
create index governance_archive_period_idx on public.governance_audit_archive_batches(period_start,period_end);
create index governance_archive_expiry_idx on public.governance_audit_archive_batches(retention_expiry);
create table public.governance_archive_members (
  event_id uuid primary key references public.governance_audit_events(id),
  batch_id uuid not null references public.governance_audit_archive_batches(id)
);
create index governance_archive_members_batch on public.governance_archive_members(batch_id);
insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values('pgbuddy-governance-archive','pgbuddy-governance-archive',false,1048576,array['application/gzip'])
on conflict(id) do update set public=false,file_size_limit=1048576,allowed_mime_types=array['application/gzip'];
-- Restrictive policy prevents even preexisting permissive policies from exposing this bucket.
create policy governance_archive_client_deny on storage.objects as restrictive for all to anon,authenticated
using(bucket_id<>'pgbuddy-governance-archive') with check(bucket_id<>'pgbuddy-governance-archive');

create function public.governance_archive_claim_v1() returns jsonb
language plpgsql security definer set search_path=pg_catalog,public as $$
declare v_batch public.governance_audit_archive_batches; v_ids uuid[]; v_start timestamptz; v_end timestamptz; v_policy public.governance_retention_policy;
begin
  perform pg_advisory_xact_lock(545454);
  select * into v_policy from public.governance_retention_policy;
  if not v_policy.archive_enabled then return null; end if;
  select * into v_batch from public.governance_audit_archive_batches where status='PENDING' and retention_expiry>clock_timestamp() and lease_until<clock_timestamp() order by created_at,id limit 1 for update;
  if v_batch.id is null then
    select array_agg(id),min(occurred_at),max(occurred_at) into v_ids,v_start,v_end from (
      select g.id,g.occurred_at from public.governance_audit_events g
      where g.action='SESSION_ESTABLISHED' and g.occurred_at<now()-make_interval(days=>v_policy.archive_after_days)
        and not exists(select 1 from public.governance_archive_members m where m.event_id=g.id)
      order by g.occurred_at,g.id limit 500
    ) eligible;
    if v_ids is null then return null; end if;
    v_batch.id:=gen_random_uuid();
    insert into public.governance_audit_archive_batches(id,object_path,period_start,period_end,record_count,retention_expiry)
    values(v_batch.id,'governance/'||to_char(now() at time zone 'UTC','"year="YYYY/"month="MM/"day="DD/')||'batch-'||v_batch.id||'.json.gz',v_start,v_end,cardinality(v_ids),now()+make_interval(days=>v_policy.archive_days)) returning * into v_batch;
    insert into public.governance_archive_members(event_id,batch_id) select unnest(v_ids),v_batch.id;
  end if;
  update public.governance_audit_archive_batches set lease_token=gen_random_uuid(),lease_until=clock_timestamp()+interval '5 minutes' where id=v_batch.id returning * into v_batch;
  return jsonb_build_object('batch',to_jsonb(v_batch),'records',(
    select jsonb_agg(jsonb_build_object('id',g.id,'occurredAt',g.occurred_at,'action',g.action,'outcome',g.outcome,'role',g.actor_role) order by g.occurred_at,g.id)
    from public.governance_audit_events g join public.governance_archive_members m on m.event_id=g.id where m.batch_id=v_batch.id
  ));
end;
$$;
-- Storage objects are create-only (upsert=false). A stale uploader cannot overwrite another attempt.
create function public.governance_archive_upload_guard_v1(p_id uuid,p_lease_token uuid) returns text
language plpgsql security definer set search_path=pg_catalog,public as $$
declare v_path text;
begin
  select object_path into v_path from public.governance_audit_archive_batches
  where id=p_id and status='PENDING' and lease_token=p_lease_token
    and lease_until>clock_timestamp() and retention_expiry>clock_timestamp() for update;
  if v_path is null then raise exception 'Archive lease lost' using errcode='40001'; end if;
  return v_path;
end;
$$;
create function public.governance_archive_verify_v1(p_id uuid,p_lease_token uuid,p_checksum text) returns void
language plpgsql security definer set search_path=pg_catalog,public as $$
begin
  if p_checksum is null or p_checksum !~ '^[0-9a-f]{64}$' then raise exception 'Invalid checksum'; end if;
  update public.governance_audit_archive_batches set status='VERIFIED',checksum=p_checksum,verified_at=clock_timestamp(),lease_until=clock_timestamp()
  where id=p_id and status='PENDING' and lease_token=p_lease_token
    and lease_until>clock_timestamp() and retention_expiry>clock_timestamp();
  if not found then raise exception 'Archive lease lost or retention expired' using errcode='40001'; end if;
  -- No source deletion. A separate finite-payload retention design requires approval.
end;
$$;
create function public.governance_archive_delete_claim_v1() returns jsonb
language plpgsql security definer set search_path=pg_catalog,public as $$
declare v_result jsonb;
begin
  perform pg_advisory_xact_lock(545454);
  with eligible as (
    select id from public.governance_audit_archive_batches
    where retention_expiry<=clock_timestamp() and lease_until<=clock_timestamp()
      and status in ('PENDING','VERIFIED','DELETING','DELETED')
    order by lease_until,id limit 20 for update skip locked
  ), claimed as (
    update public.governance_audit_archive_batches b set status='DELETING',lease_token=gen_random_uuid(),lease_until=clock_timestamp()+interval '5 minutes'
    from eligible e where b.id=e.id returning b.id,b.object_path,b.lease_token
  ) select coalesce(jsonb_agg(to_jsonb(c)),'[]'::jsonb) into v_result from claimed c;
  return v_result;
end;
$$;
create function public.governance_archive_delete_finish_v1(p_id uuid,p_lease_token uuid) returns void
language plpgsql security definer set search_path=pg_catalog,public as $$
begin
  update public.governance_audit_archive_batches set status='DELETED',lease_until=clock_timestamp()+interval '1 day'
  where id=p_id and status='DELETING' and lease_token=p_lease_token and lease_until>clock_timestamp() and retention_expiry<=clock_timestamp();
  if not found then raise exception 'Archive deletion lease lost' using errcode='40001'; end if;
  -- Retain a tombstone for bounded daily reconciliation of a late create-only upload.
  -- Expired manifests can never be reclaimed for upload or served to administrators.
end;
$$;
create function public.governance_archive_list_v1(p_from timestamptz default null,p_to timestamptz default null,p_offset integer default 0) returns jsonb
language plpgsql stable security definer set search_path=pg_catalog,public as $$
begin
  perform public._governance_admin_v1();
  if p_offset is null or p_offset<0 or p_to<=p_from then raise exception 'Invalid archive filters'; end if;
  return coalesce((select jsonb_agg(to_jsonb(b) order by b.period_start desc,b.id) from (
    select id,period_start,period_end,record_count,verified_at,retention_expiry from public.governance_audit_archive_batches
    where status='VERIFIED' and retention_expiry>now() and (p_from is null or period_end>=p_from) and (p_to is null or period_start<p_to)
    order by period_start desc,id limit 20 offset p_offset
  ) b),'[]'::jsonb);
end;
$$;
create function public.governance_retention_cleanup_v1() returns jsonb
language plpgsql security definer set search_path=pg_catalog,public as $$
declare v_batch integer; v_aux integer; v_locations integer; v_claims integer; v_limits integer; v_event_limits integer;
  v_revoked integer:=0; v_deleted integer; v_user uuid; v_result jsonb; v_started timestamptz:=clock_timestamp();
begin
  -- One worker at a time; bounded work per table, never an unbounded delete loop.
  if not pg_try_advisory_xact_lock(545455) then return jsonb_build_object('busy',true); end if;
  select cleanup_batch_size,auxiliary_batch_size into v_batch,v_aux from public.governance_retention_policy;
  delete from public.user_login_location_events where id in(
    select id from public.user_login_location_events where expires_at<=now() order by expires_at,id limit v_batch for update skip locked);
  get diagnostics v_locations=row_count;
  -- Short-lived claims are no longer needed once uploads expire. Receipt expiry is in immutable metadata.
  delete from public.governance_login_capture_claims where login_event_id in(
    select login_event_id from public.governance_login_capture_claims where expires_at<=now() order by expires_at,login_event_id limit v_batch for update skip locked);
  get diagnostics v_claims=row_count;
  delete from public.governance_sync_limits where user_id in(
    select user_id from public.governance_sync_limits where window_at<now()-interval '2 days' order by window_at,user_id limit v_aux for update skip locked);
  get diagnostics v_limits=row_count;
  delete from public.governance_client_event_limits where (user_id,operation) in(
    select user_id,operation from public.governance_client_event_limits where window_at<now()-interval '2 days'
    order by window_at,user_id,operation limit v_aux for update skip locked);
  get diagnostics v_event_limits=row_count;
  -- Indexed per-account purge requests avoid repeatedly scanning all unexpired locations.
  for v_user in select user_id from public.governance_location_purge_requests order by requested_at,user_id limit 20 for update skip locked loop
    exit when v_revoked>=v_aux;
    delete from public.user_login_location_events where id in(
      select l.id from public.user_login_location_events l where l.user_id=v_user
        and not exists(select 1 from public.governance_login_consents c where c.user_id=l.user_id and c.id=l.consent_id and c.enabled)
      order by l.captured_at,l.id limit (v_aux-v_revoked) for update of l skip locked);
    get diagnostics v_deleted=row_count;
    v_revoked:=v_revoked+v_deleted;
    if not exists(select 1 from public.user_login_location_events l where l.user_id=v_user
      and not exists(select 1 from public.governance_login_consents c where c.user_id=l.user_id and c.id=l.consent_id and c.enabled)) then
      delete from public.governance_location_purge_requests where user_id=v_user;
    else
      update public.governance_location_purge_requests set requested_at=now() where user_id=v_user;
    end if;
  end loop;
  v_result:=jsonb_build_object('expiredLocationsRemoved',v_locations,'claimsRemoved',v_claims,'syncLimitsRemoved',v_limits,
    'eventLimitsRemoved',v_event_limits,'revokedLocationsRemoved',v_revoked,'batchSize',v_batch,'auxiliaryBatchSize',v_aux,
    'durationMs',round(extract(epoch from clock_timestamp()-v_started)*1000));
  update public.governance_cleanup_state set last_completed_at=clock_timestamp(),last_result=v_result where singleton;
  return v_result;
end;
$$;
create function public.governance_retention_status_v1() returns jsonb
language plpgsql stable security definer set search_path=pg_catalog,public,auth as $$
begin
  if coalesce(auth.role(),'')<>'service_role' then perform public._governance_admin_v1(); end if;
  -- Counts are capped lower bounds, not an expensive full-table census.
  return jsonb_build_object(
    'sampleLimit',100001,'sampledAt',now(),
    'lastRun',(select jsonb_build_object('completedAt',last_completed_at,'result',last_result) from public.governance_cleanup_state),
    'policy',(select to_jsonb(p) from public.governance_retention_policy p),
    'expiredLocationsAtLeast',(select count(*) from(select id from public.user_login_location_events where expires_at<=now() order by expires_at,id limit 100001) s),
    'oldestExpiredLocation',(select expires_at from public.user_login_location_events where expires_at<=now() order by expires_at,id limit 1),
    'expiredClaimsAtLeast',(select count(*) from(select login_event_id from public.governance_login_capture_claims where expires_at<=now() order by expires_at,login_event_id limit 100001) s),
    'staleSyncLimitsAtLeast',(select count(*) from(select user_id from public.governance_sync_limits where window_at<now()-interval '2 days' order by window_at,user_id limit 100001) s),
    'staleEventLimitsAtLeast',(select count(*) from(select user_id from public.governance_client_event_limits where window_at<now()-interval '2 days' order by window_at,user_id,operation limit 100001) s),
    'pendingPurgeAccountsAtLeast',(select count(*) from(select user_id from public.governance_location_purge_requests order by requested_at,user_id limit 100001) s),
    'oldestPurgeRequest',(select requested_at from public.governance_location_purge_requests order by requested_at,user_id limit 1),
    'captureClaimsAtLeast',(select count(*) from(select login_event_id from public.governance_login_capture_claims order by expires_at,login_event_id limit 100001) s),
    'oldestCaptureClaim',(select expires_at from public.governance_login_capture_claims order by expires_at,login_event_id limit 1),
    'loginLocationsAtLeast',(select count(*) from(select id from public.user_login_location_events order by expires_at,id limit 100001) s),
    'approximateTableRows',(select jsonb_object_agg(relname,n_live_tup) from pg_stat_user_tables where schemaname='public'
      and relname in ('governance_audit_events','governance_location_permission_events','governance_login_capture_claims','governance_sync_limits',
        'governance_client_event_limits','user_login_location_events','governance_archive_members','governance_audit_archive_batches'))
  );
end;
$$;

-- Default-deny table access; explicit RPC grants only.
do $$ declare t text; begin
  foreach t in array array[
    'governance_audit_events',
    'governance_location_permission_events',
    'governance_login_consents',
    'governance_login_capture_claims',
    'user_login_location_events',
    'governance_retention_policy',
    'governance_sync_limits',
    'governance_client_event_limits',
    'governance_location_purge_requests',
    'governance_cleanup_state',
    'governance_audit_archive_batches',
    'governance_archive_members'
  ] loop
    execute format('alter table public.%I enable row level security',t);
    execute format('revoke all on public.%I from public,anon,authenticated',t);
  end loop;
end $$;

-- Exact M54 internal function restrictions. No wildcard pg_proc matching.
revoke all on function public._governance_client_event_allow_v1(text) from public,anon,authenticated,service_role;
revoke all on function public._governance_append_only_v1() from public,anon,authenticated,service_role;
revoke all on function public._governance_admin_v1() from public,anon,authenticated,service_role;
revoke all on function public._governance_member_v1() from public,anon,authenticated,service_role;
revoke all on function public._governance_location_status_v1(uuid) from public,anon,authenticated,service_role;
revoke all on function public._governance_session_created_v1() from public,anon,authenticated,service_role;
revoke all on function public._governance_registration_v1() from public,anon,authenticated,service_role;

-- Preserve the authenticated trigger helper required by Supabase auth.
grant execute on function public._governance_session_created_v1() to supabase_auth_admin;

-- Exact M54 public RPC restrictions; then add only the grants required below.
revoke all on function public.governance_login_consent_read_v1(uuid) from public,anon,authenticated,service_role;
revoke all on function public.governance_login_consent_v1(boolean,uuid,uuid,uuid) from public,anon,authenticated,service_role;
revoke all on function public.governance_login_capture_claim_v1(uuid,uuid) from public,anon,authenticated,service_role;
revoke all on function public.governance_login_permission_v1(uuid,text,uuid,uuid) from public,anon,authenticated,service_role;
revoke all on function public.governance_login_location_sync_v1(jsonb) from public,anon,authenticated,service_role;
revoke all on function public.governance_audit_list_v1(integer,integer,text,text,text,text,uuid,uuid,text,text,timestamptz,timestamptz) from public,anon,authenticated,service_role;
revoke all on function public.governance_login_history_v1(uuid,integer,integer,text,timestamptz,timestamptz) from public,anon,authenticated,service_role;
revoke all on function public.governance_archive_list_v1(timestamptz,timestamptz,integer) from public,anon,authenticated,service_role;
revoke all on function public.governance_archive_claim_v1() from public,anon,authenticated,service_role;
revoke all on function public.governance_archive_upload_guard_v1(uuid,uuid) from public,anon,authenticated,service_role;
revoke all on function public.governance_archive_verify_v1(uuid,uuid,text) from public,anon,authenticated,service_role;
revoke all on function public.governance_archive_delete_claim_v1() from public,anon,authenticated,service_role;
revoke all on function public.governance_archive_delete_finish_v1(uuid,uuid) from public,anon,authenticated,service_role;
revoke all on function public.governance_retention_cleanup_v1() from public,anon,authenticated,service_role;
revoke all on function public.governance_retention_status_v1() from public,anon,authenticated,service_role;

grant execute on function
  public.governance_login_consent_read_v1(uuid),
  public.governance_login_consent_v1(boolean,uuid,uuid,uuid),
  public.governance_login_permission_v1(uuid,text,uuid,uuid),
  public.governance_login_capture_claim_v1(uuid,uuid),public.governance_login_location_sync_v1(jsonb),
  public.governance_login_history_v1(uuid,integer,integer,text,timestamptz,timestamptz),
  public.governance_archive_list_v1(timestamptz,timestamptz,integer),
  public.governance_audit_list_v1(integer,integer,text,text,text,text,uuid,uuid,text,text,timestamptz,timestamptz),
  public.governance_retention_status_v1() to authenticated;

grant execute on function
  public.governance_archive_claim_v1(),
  public.governance_archive_upload_guard_v1(uuid,uuid),
  public.governance_archive_verify_v1(uuid,uuid,text),
  public.governance_archive_delete_claim_v1(),
  public.governance_archive_delete_finish_v1(uuid,uuid),
  public.governance_retention_cleanup_v1(),
  public.governance_retention_status_v1() to service_role;

grant select,update on public.governance_audit_archive_batches to service_role;
notify pgrst,'reload schema';
commit;

