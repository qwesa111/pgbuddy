-- M47 notification push foundation. Local, additive, and not approved for hosted execution.
begin;

alter table public.app_notifications
  add column if not exists priority text not null default 'NORMAL'
    check (priority in ('LOW','NORMAL','HIGH','URGENT')),
  add column if not exists property_id uuid,
  add column if not exists event_type text,
  add column if not exists dismissed_at timestamptz,
  add column if not exists expires_at timestamptz,
  add column if not exists in_app_visible boolean not null default true;

create table if not exists public.notification_device_tokens (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  installation_id text not null,
  installation_secret_hash text,
  fcm_token text not null,
  token_generation uuid not null default gen_random_uuid(),
  platform text not null default 'ANDROID' check (platform in ('ANDROID')),
  app_version text check (app_version is null or char_length(app_version)<=40),
  permission_status text not null default 'UNKNOWN'
    check (permission_status in ('UNKNOWN','PROMPT','GRANTED','DENIED')),
  is_active boolean not null default true,
  registered_at timestamptz not null default now(),
  last_successful_registration_at timestamptz,
  last_activity_at timestamptz not null default now(),
  revoked_at timestamptz,
  revoke_reason text,
  unique(user_id,installation_id)
);
create unique index if not exists notification_device_tokens_installation_unique
  on public.notification_device_tokens(installation_id);
create unique index if not exists notification_device_tokens_active_token
  on public.notification_device_tokens(fcm_token) where is_active;
create index if not exists notification_device_tokens_active_lookup
  on public.notification_device_tokens(user_id,is_active,permission_status,last_activity_at desc);

create table if not exists public.notification_preferences (
  user_id uuid primary key references public.profiles(id) on delete cascade,
  push_enabled boolean not null default true,
  in_app_enabled boolean not null default true,
  transactional_enabled boolean not null default true,
  announcements_enabled boolean not null default true,
  rent_reminders_enabled boolean not null default true,
  startup_events_enabled boolean not null default true,
  promotional_enabled boolean not null default false,
  updated_at timestamptz not null default now()
);

create table if not exists public.notification_rate_limits (
  user_id uuid not null references public.profiles(id) on delete cascade,
  action text not null,
  window_started_at timestamptz not null,
  requests integer not null default 0,
  primary key(user_id,action)
);

create table if not exists public.notification_push_queue (
  id bigint generated always as identity primary key,
  app_notification_id uuid not null references public.app_notifications(id) on delete cascade,
  campaign_id uuid,
  recipient_id uuid,
  user_id uuid not null references public.profiles(id) on delete cascade,
  device_token_id uuid not null references public.notification_device_tokens(id) on delete cascade,
  token_generation uuid not null,
  channel_id text not null check (channel_id in ('pgbuddy_transactional_v1','pgbuddy_announcements_v1')),
  state text not null default 'PENDING'
    check (state in ('PENDING','PROCESSING','FCM_ACCEPTED','FAILED','INVALID_TOKEN','SUPPRESSED','CANCELLED')),
  priority integer not null default 50 check (priority between 1 and 100),
  logical_notification_id uuid not null,
  attempts integer not null default 0,
  next_attempt_at timestamptz not null default now(),
  expires_at timestamptz,
  claim_token uuid,
  claim_until timestamptz,
  last_error_code text,
  fcm_message_id text,
  sent_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique(app_notification_id,device_token_id)
);
create index if not exists notification_push_pending_claim
  on public.notification_push_queue(priority desc,next_attempt_at,created_at,id)
  where state='PENDING';
create index if not exists notification_push_expired_lease
  on public.notification_push_queue(claim_until,id)
  where state='PROCESSING';
create index if not exists notification_push_campaign
  on public.notification_push_queue(campaign_id,state,next_attempt_at);

create table if not exists public.owner_notices (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references public.profiles(id),
  property_id uuid not null references public.properties(id),
  title text not null check (char_length(btrim(title)) between 3 and 160),
  description text not null check (char_length(btrim(description)) between 3 and 4000),
  category text not null,
  priority text not null default 'NORMAL' check (priority in ('NORMAL','IMPORTANT','URGENT')),
  status text not null default 'PUBLISHED' check (status in ('PUBLISHED','CANCELLED','ARCHIVED')),
  published_at timestamptz,
  cancelled_at timestamptz,
  recipient_count integer not null default 0,
  idempotency_key text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create unique index if not exists owner_notices_owner_idempotency
  on public.owner_notices(owner_id,idempotency_key) where idempotency_key is not null;
create index if not exists owner_notices_property_history
  on public.owner_notices(property_id,status,published_at desc,id);

create table if not exists public.owner_notice_recipients (
  notice_id uuid not null references public.owner_notices(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  stay_id uuid,
  created_at timestamptz not null default now(),
  primary key(notice_id,user_id)
);

create table if not exists public.admin_notifications (
  id uuid primary key default gen_random_uuid(),
  admin_id uuid not null references public.profiles(id),
  title text not null check (char_length(btrim(title)) between 3 and 160),
  message text not null check (char_length(btrim(message)) between 3 and 4000),
  category text not null,
  audience_mode text not null
    check (audience_mode in (
      'ALL_ELIGIBLE_USERS','ALL_OWNERS','ALL_TENANTS','SELECTED_USERS',
      'SELECTED_OWNERS','SELECTED_TENANTS','PROPERTY_OWNERS','PROPERTY_TENANTS',
      'PROPERTY_OWNERS_AND_TENANTS','SELECTED_PROPERTIES','INDIVIDUAL_USER',
      'SPECIFIC_CITY_USERS','EXISTING_SUPPORTED_USERS'
    )),
  audience_ids uuid[] not null default '{}',
  filter_value text,
  channels text[] not null default array['IN_APP']::text[],
  status text not null default 'DRAFT'
    check (status in ('DRAFT','SCHEDULED','EXPANDING','PUBLISHED','CANCELLED','WITHDRAWN','FAILED')),
  scheduled_at timestamptz,
  published_at timestamptz,
  recipient_count integer not null default 0,
  devices_expanded integer not null default 0,
  progress_cursor uuid,
  processing_started_at timestamptz,
  processing_lease_until timestamptz,
  processing_error text,
  idempotency_key text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create unique index if not exists admin_notifications_admin_idempotency
  on public.admin_notifications(admin_id,idempotency_key) where idempotency_key is not null;

create table if not exists public.admin_notification_recipients (
  campaign_id uuid not null references public.admin_notifications(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  in_app_created boolean not null default false,
  push_enqueued boolean not null default false,
  suppressed boolean not null default false,
  created_at timestamptz not null default now(),
  primary key(campaign_id,user_id)
);
create index if not exists admin_notification_recipients_cursor
  on public.admin_notification_recipients(campaign_id,created_at,user_id);

create table if not exists public.notification_audit_events (
  id bigint generated always as identity primary key,
  campaign_id uuid references public.admin_notifications(id),
  notice_id uuid references public.owner_notices(id),
  actor_id uuid,
  event text not null,
  detail jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);

alter table public.notification_device_tokens enable row level security;
alter table public.notification_preferences enable row level security;
alter table public.notification_push_queue enable row level security;
alter table public.owner_notices enable row level security;
alter table public.owner_notice_recipients enable row level security;
alter table public.admin_notifications enable row level security;
alter table public.admin_notification_recipients enable row level security;
alter table public.notification_audit_events enable row level security;
alter table public.notification_rate_limits enable row level security;

revoke all on public.notification_device_tokens, public.notification_preferences,
  public.notification_push_queue, public.notification_rate_limits,
  public.owner_notices, public.owner_notice_recipients,
  public.admin_notifications, public.admin_notification_recipients,
  public.notification_audit_events
  from public, anon, authenticated;

create policy notification_preferences_own_read on public.notification_preferences
  for select to authenticated
  using (user_id=auth.uid() and public._tenant_actor() is true);

drop policy if exists app_notifications_read on public.app_notifications;
create policy app_notifications_read on public.app_notifications
  for select to authenticated
  using (user_id=auth.uid() and coalesce(in_app_visible,true)=true and public._tenant_actor() is true);

create policy owner_notice_owner_read on public.owner_notices
  for select to authenticated
  using (owner_id=auth.uid());

grant select on public.notification_preferences to authenticated;

create or replace function public.notification_register_device_v1(
  p_installation_id text,
  p_installation_secret text,
  p_fcm_token text,
  p_permission_status text default 'UNKNOWN',
  p_app_version text default null
) returns jsonb
language plpgsql security definer set search_path=pg_catalog,public,auth
as $$
declare
  v_user uuid:=auth.uid();
  v_profile public.profiles;
  v_role text;
  v_id uuid;
  v_secret_hash text;
  v_installation public.notification_device_tokens;
  v_token_owner public.notification_device_tokens;
  v_installation_id uuid;
  v_token_owner_id uuid;
  v_old_token_lock bigint;
  v_new_token_lock bigint;
  v_lock record;
  v_changed boolean:=false;
  v_new_generation uuid;
begin
  if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
  select * into v_profile from public.profiles where id=v_user;
  if v_profile.account_status is distinct from 'ACTIVE' or v_profile.registration_status is distinct from 'COMPLETED'
  then raise exception 'Active completed account required' using errcode='42501'; end if;
  select r.role into v_role from public.user_roles r
  where r.user_id=v_user and r.role in ('OWNER','TENANT','SUPER_ADMIN');
  if v_role is null then raise exception 'Supported account role required' using errcode='42501'; end if;
  if char_length(coalesce(btrim(p_installation_id),'')) not between 8 and 128
     or char_length(coalesce(btrim(p_installation_secret),'')) not between 32 and 128
     or char_length(coalesce(btrim(p_fcm_token),'')) not between 20 and 4096
     or upper(coalesce(p_permission_status,'UNKNOWN')) not in ('UNKNOWN','PROMPT','GRANTED','DENIED')
     or char_length(coalesce(p_app_version,''))>40
  then raise exception 'Invalid device registration' using errcode='22023'; end if;
  v_secret_hash:=encode(sha256(convert_to(btrim(p_installation_secret),'UTF8')),'hex');

  perform pg_advisory_xact_lock(
    hashtextextended('notification-installation:'||btrim(p_installation_id),0)
  );
  select d.* into v_installation from public.notification_device_tokens d
  where d.installation_id=btrim(p_installation_id);
  v_new_token_lock:=hashtextextended('notification-token:'||btrim(p_fcm_token),0);
  if v_installation.id is not null
     and v_installation.fcm_token is distinct from btrim(p_fcm_token) then
    v_old_token_lock:=hashtextextended('notification-token:'||v_installation.fcm_token,0);
    if v_old_token_lock<v_new_token_lock then
      perform pg_advisory_xact_lock(v_old_token_lock);
      perform pg_advisory_xact_lock(v_new_token_lock);
    else
      perform pg_advisory_xact_lock(v_new_token_lock);
      perform pg_advisory_xact_lock(v_old_token_lock);
    end if;
  else
    perform pg_advisory_xact_lock(v_new_token_lock);
  end if;

  insert into public.notification_rate_limits(user_id,action,window_started_at,requests)
  values(v_user,'DEVICE_REGISTER',date_trunc('minute',now()),1)
  on conflict(user_id,action) do update set
    requests=case when notification_rate_limits.window_started_at=date_trunc('minute',now())
                  then notification_rate_limits.requests+1 else 1 end,
    window_started_at=date_trunc('minute',now());
  if (select requests from public.notification_rate_limits
      where user_id=v_user and action='DEVICE_REGISTER')>30
  then raise exception 'Too many device registrations' using errcode='42900'; end if;

  select d.id into v_installation_id from public.notification_device_tokens d
  where d.installation_id=btrim(p_installation_id);
  select d.id into v_token_owner_id from public.notification_device_tokens d
  where d.fcm_token=btrim(p_fcm_token) and d.is_active;
  for v_lock in
    select d.id
    from public.notification_device_tokens d
    where d.id=v_installation_id or d.id=v_token_owner_id
    order by d.id
    for update
  loop
    null;
  end loop;
  if v_installation_id is not null then
    select d.* into v_installation from public.notification_device_tokens d
    where d.id=v_installation_id;
  end if;
  if v_installation.id is not null then
    if v_installation.installation_secret_hash is distinct from v_secret_hash
    then raise exception 'Installation credential rejected' using errcode='42501'; end if;
  end if;

  if v_token_owner_id is not null then
    select d.* into v_token_owner from public.notification_device_tokens d
    where d.id=v_token_owner_id and d.fcm_token=btrim(p_fcm_token) and d.is_active;
  end if;

  if v_token_owner.id is not null
     and (v_installation.id is null or v_token_owner.id<>v_installation.id) then
    raise exception 'FCM token is registered to another installation' using errcode='42501';
  end if;

  if v_installation.id is null then
    insert into public.notification_device_tokens(
      user_id,installation_id,installation_secret_hash,fcm_token,platform,app_version,
      permission_status,is_active,registered_at,last_successful_registration_at,last_activity_at
    ) values(
      v_user,btrim(p_installation_id),v_secret_hash,btrim(p_fcm_token),'ANDROID',
      nullif(btrim(coalesce(p_app_version,'')),''),
      upper(coalesce(p_permission_status,'UNKNOWN')),true,now(),now(),now()
    )
    returning id,token_generation into v_id,v_new_generation;
  else
    v_changed:=v_installation.user_id is distinct from v_user
      or v_installation.fcm_token is distinct from btrim(p_fcm_token)
      or not v_installation.is_active;
    update public.notification_device_tokens d
    set user_id=v_user,
        fcm_token=btrim(p_fcm_token),
        installation_secret_hash=v_secret_hash,
        app_version=nullif(btrim(coalesce(p_app_version,'')),''),
        permission_status=upper(coalesce(p_permission_status,'UNKNOWN')),
        is_active=true,
        revoked_at=null,
        revoke_reason=null,
        token_generation=case when v_changed then gen_random_uuid() else d.token_generation end,
        last_successful_registration_at=now(),
        last_activity_at=now()
    where d.id=v_installation.id
    returning d.id,d.token_generation into v_id,v_new_generation;
    if v_changed then
      update public.notification_push_queue q
      set state='CANCELLED',claim_token=null,claim_until=null,
          last_error_code='DEVICE_OWNERSHIP_CHANGED',updated_at=now()
      where q.device_token_id=v_id
        and q.state in ('PENDING','PROCESSING')
        and q.token_generation is distinct from v_new_generation;
    end if;
  end if;
  insert into public.notification_preferences(user_id) values(v_user)
  on conflict(user_id) do update set updated_at=now();
  return jsonb_build_object('id',v_id,'registered',true,'tokenGeneration',v_new_generation);
end $$;

create or replace function public.notification_revoke_device_v1(
  p_installation_id text,
  p_installation_secret text,
  p_reason text default 'USER_LOGOUT'
) returns jsonb
language plpgsql security definer set search_path=pg_catalog,public,auth
as $$
declare
  v_user uuid:=auth.uid();
  v_profile public.profiles;
  v_installation public.notification_device_tokens;
  v_secret_hash text;
  v_count integer:=0;
begin
  if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
  select * into v_profile from public.profiles where id=v_user;
  if v_profile.account_status is distinct from 'ACTIVE'
     or v_profile.registration_status is distinct from 'COMPLETED'
     or not exists(select 1 from public.user_roles r
                   where r.user_id=v_user and r.role in ('OWNER','TENANT','SUPER_ADMIN'))
  then raise exception 'Active completed account with supported role required' using errcode='42501'; end if;
  if char_length(coalesce(btrim(p_installation_id),'')) not between 8 and 128
     or char_length(coalesce(btrim(p_installation_secret),'')) not between 32 and 128
  then raise exception 'Invalid installation credentials' using errcode='22023'; end if;
  v_secret_hash:=encode(sha256(convert_to(btrim(p_installation_secret),'UTF8')),'hex');
  perform pg_advisory_xact_lock(
    hashtextextended('notification-installation:'||btrim(p_installation_id),0)
  );
  select d.* into v_installation
  from public.notification_device_tokens d
  where d.installation_id=btrim(p_installation_id)
  for update;
  if v_installation.id is null then
    return jsonb_build_object('revoked',0);
  end if;
  if v_installation.installation_secret_hash is distinct from v_secret_hash then
    raise exception 'Installation credential rejected' using errcode='42501';
  end if;
  if v_installation.user_id<>v_user or not v_installation.is_active then
    return jsonb_build_object('revoked',0);
  end if;
  update public.notification_device_tokens
  set is_active=false,revoked_at=now(),
      revoke_reason=left(coalesce(p_reason,'USER_LOGOUT'),100),
      token_generation=gen_random_uuid(),last_activity_at=now()
  where id=v_installation.id and user_id=v_user and is_active;
  get diagnostics v_count=row_count;
  if v_count>0 then
    update public.notification_push_queue q
    set state='CANCELLED',claim_token=null,claim_until=null,
        last_error_code='DEVICE_REVOKED',updated_at=now()
    where q.device_token_id=v_installation.id and q.state in ('PENDING','PROCESSING');
  end if;
  return jsonb_build_object('revoked',v_count);
end $$;

create or replace function public.notification_register_device_v2(
  p_installation_id text,
  p_installation_secret text,
  p_expected_user_id uuid,
  p_fcm_token text,
  p_permission_status text,
  p_app_version text
) returns jsonb
language plpgsql security definer set search_path=pg_catalog,public,auth
as $$
begin
  if p_expected_user_id is null or p_expected_user_id is distinct from auth.uid() then
    raise exception 'Authenticated account changed before device registration' using errcode='42501';
  end if;
  return public.notification_register_device_v1(
    p_installation_id,p_installation_secret,p_fcm_token,p_permission_status,p_app_version
  );
end $$;

create or replace function public.notification_revoke_device_v2(
  p_installation_id text,
  p_installation_secret text,
  p_expected_user_id uuid,
  p_reason text default 'USER_LOGOUT'
) returns jsonb
language plpgsql security definer set search_path=pg_catalog,public,auth
as $$
begin
  if p_expected_user_id is null or p_expected_user_id is distinct from auth.uid() then
    raise exception 'Authenticated account changed before device revocation' using errcode='42501';
  end if;
  return public.notification_revoke_device_v1(
    p_installation_id,p_installation_secret,p_reason
  );
end $$;

create or replace function public.notification_update_preferences_v1(
  p_push_enabled boolean,
  p_in_app_enabled boolean,
  p_transactional_enabled boolean,
  p_announcements_enabled boolean,
  p_rent_reminders_enabled boolean,
  p_startup_events_enabled boolean,
  p_promotional_enabled boolean
) returns jsonb
language plpgsql security definer set search_path=pg_catalog,public,auth
as $$
declare v_user uuid:=auth.uid();
begin
  if v_user is null or not public._tenant_actor() then
    raise exception 'Active completed account required' using errcode='42501';
  end if;
  insert into public.notification_preferences(
    user_id,push_enabled,in_app_enabled,transactional_enabled,announcements_enabled,
    rent_reminders_enabled,startup_events_enabled,promotional_enabled
  ) values(v_user,p_push_enabled,p_in_app_enabled,p_transactional_enabled,p_announcements_enabled,
           p_rent_reminders_enabled,p_startup_events_enabled,coalesce(p_promotional_enabled,false))
  on conflict(user_id) do update set
    push_enabled=excluded.push_enabled,
    in_app_enabled=excluded.in_app_enabled,
    transactional_enabled=excluded.transactional_enabled,
    announcements_enabled=excluded.announcements_enabled,
    rent_reminders_enabled=excluded.rent_reminders_enabled,
    startup_events_enabled=excluded.startup_events_enabled,
    promotional_enabled=excluded.promotional_enabled,
    updated_at=now();
  return jsonb_build_object('updated',true);
end $$;

create or replace function public.owner_notice_recipient_count_v1(p_property_id uuid)
returns integer language sql security definer stable set search_path=pg_catalog,public,auth
as $$
  select count(distinct s.user_id)::integer
  from public.tenant_stays s
  join public.properties p on p.id=s.property_id
  where s.property_id=p_property_id and s.status='ACTIVE' and s.user_id is not null
    and p.owner_id=auth.uid() and p.deleted_at is null
    and p.approval_status='APPROVED'
    and public._tenant_actor('OWNER') is true;
$$;

create or replace function public.owner_notice_publish_v1(
  p_property_id uuid,p_title text,p_description text,p_category text,p_priority text,
  p_idempotency_key uuid
) returns jsonb
language plpgsql security definer set search_path=pg_catalog,public,auth
as $$
declare v_owner uuid:=auth.uid(); v_notice public.owner_notices; v_count integer:=0;
begin
  if v_owner is null or public._tenant_actor('OWNER') is distinct from true
  then raise exception 'Active PG owner required' using errcode='42501'; end if;
  if p_idempotency_key is null then raise exception 'Idempotency key required' using errcode='22023'; end if;
  if char_length(btrim(coalesce(p_title,''))) not between 3 and 160
     or char_length(btrim(coalesce(p_description,''))) not between 3 and 4000
     or char_length(btrim(coalesce(p_category,''))) not between 2 and 100
     or upper(p_priority) not in ('NORMAL','IMPORTANT','URGENT')
  then raise exception 'Invalid notice content' using errcode='22023'; end if;
  select * into v_notice from public.owner_notices
    where owner_id=v_owner and idempotency_key=p_idempotency_key::text;
  if v_notice.id is not null then
    if v_notice.property_id<>p_property_id or v_notice.title<>btrim(p_title)
       or v_notice.description<>btrim(p_description) or v_notice.priority<>upper(p_priority)
    then raise exception 'Idempotency key reused with different notice content' using errcode='40001'; end if;
    return jsonb_build_object('id',v_notice.id,'recipientCount',v_notice.recipient_count,'duplicate',true);
  end if;
  if not exists(select 1 from public.properties p
                where p.id=p_property_id and p.owner_id=v_owner
                  and p.deleted_at is null and p.approval_status='APPROVED')
  then raise exception 'Property not found or access denied' using errcode='42501'; end if;
  insert into public.owner_notices(owner_id,property_id,title,description,category,priority,status,published_at,idempotency_key)
  values(v_owner,p_property_id,btrim(p_title),btrim(p_description),left(btrim(p_category),100),upper(p_priority),'PUBLISHED',now(),p_idempotency_key::text)
  returning * into v_notice;
  insert into public.owner_notice_recipients(notice_id,user_id,stay_id)
  select v_notice.id,s.user_id,s.id
  from public.tenant_stays s
  where s.property_id=p_property_id and s.status='ACTIVE' and s.user_id is not null
  on conflict do nothing;
  get diagnostics v_count=row_count;
  update public.owner_notices set recipient_count=v_count,updated_at=now() where id=v_notice.id;

  insert into public.app_notifications(
    user_id,target_role,title,body,route,category,priority,property_id,event_type,reference_type,reference_id,expires_at
  )
  select r.user_id,'TENANT',
    'A new notice is available from your PG',
    'Open PG Buddy to read the notice from your property.',
    '/tenant/notices?notice='||v_notice.id::text,
    'NOTICE',
    case when v_notice.priority='URGENT' then 'URGENT' when v_notice.priority='IMPORTANT' then 'HIGH' else 'NORMAL' end,
    v_notice.property_id,'OWNER_NOTICE','OWNER_NOTICE',v_notice.id,
    now()+interval '30 days'
  from public.owner_notice_recipients r
  where r.notice_id=v_notice.id
  on conflict(
    user_id,target_role,title,reference_type,reference_id
  ) where reference_type is not null and reference_id is not null
  do nothing;
  return jsonb_build_object('id',v_notice.id,'recipientCount',v_count,'duplicate',false);
end $$;

create or replace function public.owner_notice_cancel_v1(p_notice_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public,auth
as $$
declare v_notice public.owner_notices;
begin
  if public._tenant_actor('OWNER') is distinct from true then raise exception 'Active PG owner required' using errcode='42501'; end if;
  select * into v_notice from public.owner_notices where id=p_notice_id and owner_id=auth.uid() for update;
  if v_notice.id is null then raise exception 'Notice not found or access denied' using errcode='42501'; end if;
  update public.owner_notices set status='CANCELLED',cancelled_at=now(),updated_at=now() where id=p_notice_id;
  update public.notification_push_queue set state='CANCELLED',claim_token=null,claim_until=null,updated_at=now()
  where app_notification_id in (
    select id from public.app_notifications where reference_type='OWNER_NOTICE' and reference_id=p_notice_id
  ) and state in ('PENDING','PROCESSING');
  insert into public.notification_audit_events(notice_id,actor_id,event,detail)
  values(p_notice_id,auth.uid(),'NOTICE_CANCELLED',jsonb_build_object());
  return jsonb_build_object('cancelled',true);
end $$;

create or replace function public.owner_notice_detail_v1(p_notice_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public,auth
as $$
declare v_notice public.owner_notices;
begin
  if public._tenant_actor('TENANT') is distinct from true then
    raise exception 'Active tenant required' using errcode='42501';
  end if;
  select n.* into v_notice
  from public.owner_notices n
  join public.owner_notice_recipients r on r.notice_id=n.id
  where n.id=p_notice_id and r.user_id=auth.uid();
  if v_notice.id is null then
    raise exception 'Notice not found or access denied' using errcode='42501';
  end if;
  return jsonb_build_object(
    'id',v_notice.id,'title',v_notice.title,'description',v_notice.description,
    'category',v_notice.category,'priority',v_notice.priority,'status',v_notice.status,
    'publishedAt',v_notice.published_at,'propertyId',v_notice.property_id
  );
end $$;

create or replace function public.admin_notification_publish_v1(
  p_title text,p_message text,p_category text,p_audience_mode text,
  p_audience_ids uuid[] default '{}',p_filter_value text default null,
  p_channels text[] default array['IN_APP']::text[],
  p_status text default 'PUBLISHED',p_scheduled_at timestamptz default null,
  p_idempotency_key uuid default null
) returns jsonb
language plpgsql security definer set search_path=pg_catalog,public,auth
as $$
declare v_admin uuid:=auth.uid(); v_campaign public.admin_notifications;
begin
  if v_admin is null or coalesce(auth.jwt()->>'aal','')<>'aal2'
     or public._tenant_actor('SUPER_ADMIN') is distinct from true
  then raise exception 'Active AAL2 Super Admin required' using errcode='42501'; end if;
  if char_length(btrim(coalesce(p_title,''))) not between 3 and 160
     or char_length(btrim(coalesce(p_message,''))) not between 3 and 4000
     or char_length(btrim(coalesce(p_category,''))) not between 2 and 100
  then raise exception 'Invalid campaign content' using errcode='22023'; end if;
  if p_audience_mode not in (
    'ALL_ELIGIBLE_USERS','ALL_OWNERS','ALL_TENANTS','SELECTED_USERS',
    'SELECTED_OWNERS','SELECTED_TENANTS','PROPERTY_OWNERS','PROPERTY_TENANTS',
    'PROPERTY_OWNERS_AND_TENANTS','SELECTED_PROPERTIES','INDIVIDUAL_USER',
    'SPECIFIC_CITY_USERS','EXISTING_SUPPORTED_USERS'
  ) then raise exception 'Invalid audience type' using errcode='22023'; end if;
  if p_status not in ('DRAFT','SCHEDULED','PUBLISHED')
     or (p_status='SCHEDULED' and (p_scheduled_at is null or p_scheduled_at<=now()+interval '1 minute'))
     or coalesce(array_length(p_channels,1),0)=0
  then raise exception 'Invalid campaign state' using errcode='22023'; end if;
  if exists(select 1 from unnest(p_channels) c where c not in ('IN_APP','PUSH'))
  then raise exception 'Invalid campaign channel' using errcode='22023'; end if;
  if p_audience_mode in ('SELECTED_USERS','SELECTED_OWNERS','SELECTED_TENANTS','INDIVIDUAL_USER')
     and p_audience_mode<>'INDIVIDUAL_USER'
     and exists(select 1 from unnest(p_audience_ids) id
                where not exists(select 1 from public.profiles pr where pr.id=id))
  then raise exception 'Invalid selected user id' using errcode='22023'; end if;
  if p_audience_mode='INDIVIDUAL_USER'
     and not exists(select 1 from public.profiles pr where pr.id::text=p_filter_value)
  then raise exception 'Invalid individual user' using errcode='22023'; end if;
  if p_audience_mode in ('PROPERTY_OWNERS','PROPERTY_TENANTS','PROPERTY_OWNERS_AND_TENANTS','SELECTED_PROPERTIES')
     and exists(select 1 from unnest(p_audience_ids) id
                where not exists(select 1 from public.properties p where p.id=id and p.deleted_at is null))
  then raise exception 'Invalid selected property id' using errcode='22023'; end if;
  if p_idempotency_key is not null then
    select * into v_campaign from public.admin_notifications
      where admin_id=v_admin and idempotency_key=p_idempotency_key::text;
    if v_campaign.id is not null then
      if v_campaign.title<>btrim(p_title)
         or v_campaign.message<>btrim(p_message)
         or v_campaign.category<>btrim(p_category)
         or v_campaign.audience_mode<>p_audience_mode
         or v_campaign.audience_ids<>coalesce(p_audience_ids,'{}')
         or coalesce(v_campaign.filter_value,'')<>coalesce(nullif(btrim(coalesce(p_filter_value,'')),''),'')
         or v_campaign.channels<>p_channels
      then raise exception 'Idempotency key reused with different campaign content' using errcode='40001'; end if;
      return jsonb_build_object('id',v_campaign.id,'recipientCount',v_campaign.recipient_count,'duplicate',true);
    end if;
  end if;
  insert into public.admin_notifications(
    admin_id,title,message,category,audience_mode,audience_ids,filter_value,channels,status,
    scheduled_at,published_at,idempotency_key
  ) values(
    v_admin,btrim(p_title),btrim(p_message),btrim(p_category),p_audience_mode,
    coalesce(p_audience_ids,'{}'),nullif(btrim(coalesce(p_filter_value,'')),''),
    p_channels,
    case when p_status='PUBLISHED' then 'EXPANDING' else p_status end,
    p_scheduled_at,
    null,p_idempotency_key::text
  ) returning * into v_campaign;
  insert into public.notification_audit_events(campaign_id,actor_id,event,detail)
  values(v_campaign.id,v_admin,'CAMPAIGN_'||p_status,jsonb_build_object('audience',p_audience_mode));
  return jsonb_build_object('id',v_campaign.id,'recipientCount',0,'duplicate',false,
    'status',v_campaign.status);
end $$;

create or replace function public.admin_notification_preview_v1(
  p_audience_mode text,p_audience_ids uuid[] default '{}',p_filter_value text default null,
  p_limit integer default 100
) returns jsonb
language plpgsql security definer set search_path=pg_catalog,public,auth
as $$
declare v_count integer; v_sample jsonb;
begin
  if public._tenant_actor('SUPER_ADMIN') is distinct from true or coalesce(auth.jwt()->>'aal','')<>'aal2'
  then raise exception 'Active AAL2 Super Admin required' using errcode='42501'; end if;
  if p_audience_mode not in (
    'ALL_ELIGIBLE_USERS','ALL_OWNERS','ALL_TENANTS','SELECTED_USERS',
    'SELECTED_OWNERS','SELECTED_TENANTS','PROPERTY_OWNERS','PROPERTY_TENANTS',
    'PROPERTY_OWNERS_AND_TENANTS','SELECTED_PROPERTIES','INDIVIDUAL_USER',
    'SPECIFIC_CITY_USERS','EXISTING_SUPPORTED_USERS'
  ) then raise exception 'Invalid audience type' using errcode='22023'; end if;
  select count(distinct pr.id) into v_count
  from public.profiles pr
  where public.notification_audience_eligible_v1(p_audience_mode,p_audience_ids,p_filter_value,pr.id);
  select coalesce(jsonb_agg(user_id),'[]'::jsonb) into v_sample
  from (
  select distinct pr.id as user_id
  from public.profiles pr
  where public.notification_audience_eligible_v1(p_audience_mode,p_audience_ids,p_filter_value,pr.id)
  limit greatest(1,least(p_limit,100))
  ) s;
  return jsonb_build_object('uniqueUsers',v_count,'sample',v_sample);
end $$;

create or replace function public.admin_notification_cancel_v1(p_campaign_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public,auth
as $$
declare v_campaign public.admin_notifications;
begin
  if public._tenant_actor('SUPER_ADMIN') is distinct from true or coalesce(auth.jwt()->>'aal','')<>'aal2'
  then raise exception 'Active AAL2 Super Admin required' using errcode='42501'; end if;
  select * into v_campaign from public.admin_notifications where id=p_campaign_id and admin_id=auth.uid() for update;
  if v_campaign.id is null then raise exception 'Campaign not found or access denied' using errcode='42501'; end if;
  update public.admin_notifications set status='CANCELLED',updated_at=now() where id=p_campaign_id;
  update public.notification_push_queue set state='CANCELLED',claim_token=null,claim_until=null,updated_at=now()
  where campaign_id=p_campaign_id and state in ('PENDING','PROCESSING');
  insert into public.notification_audit_events(campaign_id,actor_id,event,detail)
  values(p_campaign_id,auth.uid(),'CAMPAIGN_CANCELLED',jsonb_build_object());
  return jsonb_build_object('cancelled',true);
end $$;

create or replace function public.admin_notification_detail_v1(p_campaign_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public,auth
as $$
declare v_campaign public.admin_notifications;
begin
  if public._tenant_actor('SUPER_ADMIN') is distinct from true
     or coalesce(auth.jwt()->>'aal','')<> 'aal2'
  then raise exception 'Active AAL2 Super Admin required' using errcode='42501'; end if;
  select c.* into v_campaign
  from public.admin_notifications c
  where c.id=p_campaign_id and c.admin_id=auth.uid();
  if v_campaign.id is null then
    raise exception 'Campaign not found or access denied' using errcode='42501';
  end if;
  return to_jsonb(v_campaign);
end $$;

create or replace function public.notification_audience_eligible_v1(
  p_audience_mode text,
  p_audience_ids uuid[] default '{}',
  p_filter_value text default null,
  p_user_id uuid default null
) returns boolean
language sql
stable
security definer
set search_path=pg_catalog,public,auth
as $$
  select exists (
    select 1
    from public.profiles pr
    join public.user_roles ur on ur.user_id=pr.id
    where pr.id=p_user_id
      and pr.account_status='ACTIVE'
      and pr.registration_status='COMPLETED'
      and ur.role in ('OWNER','TENANT')
      and (
        p_audience_mode='ALL_ELIGIBLE_USERS'
        or (p_audience_mode='ALL_OWNERS' and ur.role='OWNER')
        or (p_audience_mode='ALL_TENANTS' and ur.role='TENANT')
        or (p_audience_mode='SELECTED_USERS' and pr.id=any(coalesce(p_audience_ids,'{}')))
        or (p_audience_mode='SELECTED_OWNERS' and ur.role='OWNER' and pr.id=any(coalesce(p_audience_ids,'{}')))
        or (p_audience_mode='SELECTED_TENANTS' and ur.role='TENANT' and pr.id=any(coalesce(p_audience_ids,'{}')))
        or (p_audience_mode='INDIVIDUAL_USER' and pr.id::text=p_filter_value)
        or (p_audience_mode='SPECIFIC_CITY_USERS' and pr.city=p_filter_value)
        or (p_audience_mode='PROPERTY_OWNERS' and ur.role='OWNER'
          and exists(select 1 from public.properties p
                     where p.id=any(coalesce(p_audience_ids,'{}'))
                       and p.owner_id=pr.id and p.deleted_at is null))
        or (p_audience_mode='PROPERTY_TENANTS' and ur.role='TENANT'
          and exists(select 1 from public.tenant_stays s
                     where s.property_id=any(coalesce(p_audience_ids,'{}'))
                       and s.status='ACTIVE' and s.user_id=pr.id))
        or (p_audience_mode='PROPERTY_OWNERS_AND_TENANTS'
          and (
            (ur.role='OWNER' and exists(select 1 from public.properties p
                                       where p.id=any(coalesce(p_audience_ids,'{}'))
                                         and p.owner_id=pr.id and p.deleted_at is null))
            or (ur.role='TENANT' and exists(select 1 from public.tenant_stays s
                                             where s.property_id=any(coalesce(p_audience_ids,'{}'))
                                               and s.status='ACTIVE' and s.user_id=pr.id))
          ))
        or (p_audience_mode='SELECTED_PROPERTIES'
          and (
            (ur.role='OWNER' and exists(select 1 from public.properties p
                                       where p.id=any(coalesce(p_audience_ids,'{}'))
                                         and p.owner_id=pr.id and p.deleted_at is null))
            or (ur.role='TENANT' and exists(select 1 from public.tenant_stays s
                                             where s.property_id=any(coalesce(p_audience_ids,'{}'))
                                               and s.status='ACTIVE' and s.user_id=pr.id))
          ))
      )
  );
$$;

create or replace function public.notification_campaign_expand_v1(p_batch_size integer default 100)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public
as $$
declare v_campaign public.admin_notifications; v_count integer:=0; v_done boolean:=false;
begin
  if auth.role() is distinct from 'service_role' then
    raise exception 'Service role required' using errcode='42501';
  end if;

  update public.admin_notifications
  set status='EXPANDING',processing_started_at=coalesce(processing_started_at,now()),
      processing_lease_until=now()+interval '2 minutes',updated_at=now()
  where id in (
    select c.id from public.admin_notifications c
    where c.status='EXPANDING'
       and (c.processing_lease_until is null or c.processing_lease_until<now())
    order by c.updated_at,c.id limit 1
  );

  select c.* into v_campaign
  from public.admin_notifications c
  where (
    (c.status='SCHEDULED' and c.scheduled_at<=now())
    or (c.status='EXPANDING')
  )
  and c.status<> 'CANCELLED'
  order by c.scheduled_at nulls last,c.created_at,c.id
  limit 1 for update skip locked;

  if v_campaign.id is null then
    return jsonb_build_object('expanded',0,'complete',true);
  end if;

  if v_campaign.status='SCHEDULED' then
    update public.admin_notifications
    set status='EXPANDING',processing_started_at=now(),processing_lease_until=now()+interval '2 minutes',updated_at=now()
    where id=v_campaign.id;
  end if;

  insert into public.admin_notification_recipients(campaign_id,user_id)
  select v_campaign.id,pr.id
  from public.profiles pr
  join public.user_roles ur on ur.user_id=pr.id
  where pr.account_status='ACTIVE' and pr.registration_status='COMPLETED'
    and ur.role in ('OWNER','TENANT')
    and (v_campaign.progress_cursor is null or pr.id>v_campaign.progress_cursor)
    and public.notification_audience_eligible_v1(
      v_campaign.audience_mode,v_campaign.audience_ids,v_campaign.filter_value,pr.id)
  group by pr.id
  order by pr.id
  limit greatest(1,least(coalesce(p_batch_size,100),500))
  on conflict(campaign_id,user_id) do nothing;
  get diagnostics v_count=row_count;

  select r.user_id into v_campaign.progress_cursor
  from public.admin_notification_recipients r
  where r.campaign_id=v_campaign.id
  order by r.user_id desc
  limit 1;

  update public.admin_notifications c
  set progress_cursor=v_campaign.progress_cursor,
      recipient_count=(select count(*) from public.admin_notification_recipients r where r.campaign_id=c.id),
      processing_lease_until=now()+interval '2 minutes',
      updated_at=now()
  where c.id=v_campaign.id;

  if v_count>0 then
    insert into public.app_notifications(
      user_id,target_role,title,body,route,category,priority,event_type,
      reference_type,reference_id,expires_at,in_app_visible
    )
    select r.user_id,
      case ur.role when 'OWNER' then 'PG_OWNER' when 'TENANT' then 'TENANT' else 'ALL' end,
      v_campaign.title,
      left(v_campaign.message,1000),
      case ur.role
        when 'TENANT' then '/tenant/notifications'
        when 'OWNER' then '/owner/dashboard'
        else '/admin/notifications' end,
      'ANNOUNCEMENT',
      'NORMAL',
      'ADMIN_ANNOUNCEMENT',
      'ADMIN_ANNOUNCEMENT',
      v_campaign.id,
      now()+interval '30 days',
      'IN_APP'=any(v_campaign.channels)
    from public.admin_notification_recipients r
    join public.user_roles ur on ur.user_id=r.user_id
    where r.campaign_id=v_campaign.id
      and not r.in_app_created
      and (r.user_id>'00000000-0000-0000-0000-000000000000')
    on conflict(
      user_id,target_role,title,reference_type,reference_id
    ) where reference_type is not null and reference_id is not null
    do nothing;

    update public.admin_notification_recipients r
    set in_app_created=true
    where r.campaign_id=v_campaign.id
      and r.in_app_created=false
      and (
        'IN_APP'=any(v_campaign.channels)
        and exists(select 1 from public.app_notifications n
                   where n.reference_type='ADMIN_ANNOUNCEMENT' and n.reference_id=v_campaign.id and n.user_id=r.user_id)
        or 'IN_APP'<>all(v_campaign.channels)
      );
  end if;

  select count(*)=0 into v_done
  from public.profiles pr
  join public.user_roles ur on ur.user_id=pr.id
  where pr.account_status='ACTIVE' and pr.registration_status='COMPLETED'
    and ur.role in ('OWNER','TENANT')
    and pr.id>coalesce(v_campaign.progress_cursor,'00000000-0000-0000-0000-000000000000')
    and public.notification_audience_eligible_v1(
      v_campaign.audience_mode,v_campaign.audience_ids,v_campaign.filter_value,pr.id);

  if v_done then
    update public.admin_notifications set status='PUBLISHED',published_at=coalesce(published_at,now()),
      processing_lease_until=null,updated_at=now()
    where id=v_campaign.id;
  end if;
  return jsonb_build_object('campaignId',v_campaign.id,'expanded',v_count,'complete',v_done);
end $$;

create or replace function public.notification_push_enqueue_existing_v1(p_notification_id uuid)
returns integer language plpgsql security definer set search_path=pg_catalog,public
as $$
declare v_notification public.app_notifications; v_count integer:=0;
begin
  if auth.role() is distinct from 'service_role' then raise exception 'Service role required' using errcode='42501'; end if;
  select * into v_notification from public.app_notifications where id=p_notification_id;
  if v_notification.id is null or coalesce(v_notification.dismissed_at) is not null
     or (v_notification.expires_at is not null and v_notification.expires_at<=now())
  then return 0; end if;
  if coalesce(v_notification.event_type,'')='ADMIN_ANNOUNCEMENT'
     and not exists(select 1 from public.admin_notifications c
                    where c.id=v_notification.reference_id
                      and 'PUSH'=any(c.channels)
                      and c.status not in ('CANCELLED','WITHDRAWN'))
  then return 0; end if;
  if coalesce(v_notification.event_type,'')='OWNER_NOTICE'
     and not exists(select 1 from public.owner_notices n
                    join public.owner_notice_recipients r on r.notice_id=n.id
                    join public.properties p on p.id=n.property_id
                    join public.tenant_stays s on s.property_id=n.property_id and s.user_id=r.user_id
                    where n.id=v_notification.reference_id and r.user_id=v_notification.user_id
                      and n.status='PUBLISHED' and s.status='ACTIVE'
                      and p.owner_id=n.owner_id and p.deleted_at is null
                      and p.approval_status='APPROVED')
  then return 0; end if;
  insert into public.notification_preferences(user_id) values(v_notification.user_id)
  on conflict(user_id) do nothing;
  insert into public.notification_push_queue(
    app_notification_id,campaign_id,recipient_id,user_id,device_token_id,token_generation,channel_id,priority,
    logical_notification_id,expires_at
  )
  select v_notification.id,
    case when coalesce(v_notification.event_type,'')='ADMIN_ANNOUNCEMENT' then v_notification.reference_id end,
    v_notification.user_id,
    v_notification.user_id,d.id,d.token_generation,
    case when coalesce(v_notification.category,'') in ('ANNOUNCEMENT','STARTUP_EVENTS','STARTUP_EVENT','EVENT')
         then 'pgbuddy_announcements_v1' else 'pgbuddy_transactional_v1' end,
    case v_notification.priority when 'URGENT' then 90 when 'HIGH' then 75 else 50 end,
    v_notification.id,v_notification.expires_at
  from public.notification_device_tokens d
  join public.notification_preferences p on p.user_id=d.user_id
  join public.profiles pr on pr.id=d.user_id
  where d.user_id=v_notification.user_id and d.is_active=true
    and d.permission_status='GRANTED' and pr.account_status='ACTIVE' and pr.registration_status='COMPLETED'
    and p.push_enabled=true
    and case
      when coalesce(v_notification.event_type,'') in ('ADMIN_ANNOUNCEMENT','OWNER_NOTICE')
        or coalesce(v_notification.category,'') in ('ANNOUNCEMENT','STARTUP_EVENTS','STARTUP_EVENT','EVENT')
      then p.announcements_enabled
      else p.transactional_enabled
    end
    and not (coalesce(v_notification.category,'')='RENT_REMINDER' and p.rent_reminders_enabled=false)
    and not (coalesce(v_notification.category,'') in ('STARTUP_EVENTS','STARTUP_EVENT','EVENT') and p.startup_events_enabled=false)
    and not (
      coalesce(v_notification.category,'') in ('ANNOUNCEMENT','STARTUP_EVENTS','STARTUP_EVENT','EVENT')
      and p.announcements_enabled=false
    )
    and not (
      coalesce(v_notification.event_type,'')='ADMIN_ANNOUNCEMENT'
      and exists(select 1 from public.admin_notifications c
                 where c.id=v_notification.reference_id
                   and upper(c.category) in ('PROMO','PROMOTION','PROMOTIONAL'))
      and p.promotional_enabled=false
    )
  on conflict(app_notification_id,device_token_id) do nothing;
  get diagnostics v_count=row_count;
  return v_count;
end $$;

create or replace function public._app_notification_enqueue_push_trigger_v1()
returns trigger language plpgsql security definer set search_path=pg_catalog,public
as $$
begin
  insert into public.notification_push_queue(
    app_notification_id,campaign_id,recipient_id,user_id,device_token_id,token_generation,channel_id,priority,
    logical_notification_id,expires_at
  )
  select new.id,
    case when coalesce(new.event_type,'')='ADMIN_ANNOUNCEMENT' then new.reference_id end,
    new.user_id,
    new.user_id,d.id,d.token_generation,
    case when coalesce(new.category,'') in ('ANNOUNCEMENT','STARTUP_EVENTS','STARTUP_EVENT','EVENT')
         then 'pgbuddy_announcements_v1' else 'pgbuddy_transactional_v1' end,
    case new.priority when 'URGENT' then 90 when 'HIGH' then 75 else 50 end,
    new.id,new.expires_at
  from public.notification_device_tokens d
  join public.notification_preferences p on p.user_id=d.user_id
  join public.profiles pr on pr.id=d.user_id
  where d.user_id=new.user_id and d.is_active=true
    and d.permission_status='GRANTED' and pr.account_status='ACTIVE' and pr.registration_status='COMPLETED'
    and p.push_enabled=true
    and case
      when coalesce(new.event_type,'') in ('ADMIN_ANNOUNCEMENT','OWNER_NOTICE')
        or coalesce(new.category,'') in ('ANNOUNCEMENT','STARTUP_EVENTS','STARTUP_EVENT','EVENT')
      then p.announcements_enabled
      else p.transactional_enabled
    end
    and not (coalesce(new.category,'')='RENT_REMINDER' and p.rent_reminders_enabled=false)
    and not (coalesce(new.category,'') in ('STARTUP_EVENTS','STARTUP_EVENT','EVENT') and p.startup_events_enabled=false)
    and not (
      coalesce(new.category,'')='ANNOUNCEMENT'
      and p.promotional_enabled=false
      and coalesce(new.event_type,'')='ADMIN_PROMO'
    )
    and not (
      coalesce(new.event_type,'')='ADMIN_ANNOUNCEMENT'
      and exists(select 1 from public.admin_notifications c
                 where c.id=new.reference_id
                   and upper(c.category) in ('PROMO','PROMOTION','PROMOTIONAL'))
      and p.promotional_enabled=false
    )
    and (
      coalesce(new.event_type,'')<> 'ADMIN_ANNOUNCEMENT'
      or exists(select 1 from public.admin_notifications c
                where c.id=new.reference_id and 'PUSH'=any(c.channels)
                  and c.status not in ('CANCELLED','WITHDRAWN'))
    )
    and (
      coalesce(new.event_type,'')<> 'OWNER_NOTICE'
      or exists(select 1 from public.owner_notices n
                join public.owner_notice_recipients r on r.notice_id=n.id
                join public.properties p on p.id=n.property_id
                join public.tenant_stays s on s.property_id=n.property_id and s.user_id=r.user_id
                where n.id=new.reference_id and r.user_id=new.user_id
                  and n.status='PUBLISHED' and s.status='ACTIVE'
                  and p.owner_id=n.owner_id and p.deleted_at is null
                  and p.approval_status='APPROVED')
    )
    and not (
      coalesce(new.category,'') in ('ANNOUNCEMENT','STARTUP_EVENTS','STARTUP_EVENT','EVENT')
      and p.announcements_enabled=false
    )
  on conflict(app_notification_id,device_token_id) do nothing;
  return new;
end $$;
drop trigger if exists app_notification_enqueue_push on public.app_notifications;
create trigger app_notification_enqueue_push
after insert on public.app_notifications
for each row execute function public._app_notification_enqueue_push_trigger_v1();

create or replace function public.notification_push_recover_leases_v1()
returns integer language plpgsql security definer set search_path=pg_catalog,public
as $$
declare v_count integer;
begin
  if auth.role() is distinct from 'service_role' then raise exception 'Service role required' using errcode='42501'; end if;
  update public.notification_push_queue
  set state='PENDING',
      attempts=greatest(attempts-1,0),
      next_attempt_at=now()+interval '1 minute',
      claim_token=null,claim_until=null,updated_at=now()
  where state='PROCESSING' and claim_until<now();
  get diagnostics v_count=row_count;
  return v_count;
end $$;

create or replace function public.notification_push_suppress_ineligible_v1(p_claim_token uuid)
returns integer language plpgsql security definer set search_path=pg_catalog,public
as $$
declare v_count integer;
begin
  if auth.role() is distinct from 'service_role' then
    raise exception 'Service role required' using errcode='42501';
  end if;
  update public.notification_push_queue q
  set state='SUPPRESSED',claim_token=null,claim_until=null,
      last_error_code='INELIGIBLE',updated_at=now()
  where q.claim_token=p_claim_token
    and q.state='PROCESSING'
    and not exists (
      select 1
      from public.notification_push_claim_rows_v1(p_claim_token,100) r
      where r.queue_id=q.id
    );
  get diagnostics v_count=row_count;
  return v_count;
end $$;

create or replace function public.notification_push_cleanup_expired_v1(p_batch_limit integer default 500)
returns integer language plpgsql security definer set search_path=pg_catalog,public
as $$
declare v_count integer;
begin
  if auth.role() is distinct from 'service_role' then
    raise exception 'Service role required' using errcode='42501';
  end if;
  update public.notification_push_queue q
  set state='SUPPRESSED',updated_at=now(),last_error_code='EXPIRED'
  where q.id in (
    select q2.id
    from public.notification_push_queue q2
    join public.app_notifications n on n.id=q2.app_notification_id
    where q2.state='PENDING'
      and n.expires_at is not null
      and n.expires_at<=now()
    order by q2.created_at,q2.id
    limit greatest(1,least(coalesce(p_batch_limit,500),1000))
  );
  get diagnostics v_count=row_count;
  return v_count;
end $$;

create or replace function public.notification_push_claim_v1(p_limit integer default 50)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public
as $$
declare v_token uuid:=gen_random_uuid(); v_count integer; v_claim_until timestamptz:=now()+interval '2 minutes';
begin
  if auth.role() is distinct from 'service_role' then raise exception 'Service role required' using errcode='42501'; end if;
  perform public.notification_push_recover_leases_v1();
  update public.notification_push_queue q
  set state='PROCESSING',claim_token=v_token,claim_until=v_claim_until,
      attempts=q.attempts+1,updated_at=now()
  where q.id in (
    select q2.id from public.notification_push_queue q2
    where q2.state='PENDING' and q2.next_attempt_at<=now()
      and (q2.expires_at is null or q2.expires_at>now())
    order by q2.priority desc,q2.created_at,q2.id
    limit greatest(1,least(coalesce(p_limit,50),100))
    for update skip locked
  );
  get diagnostics v_count=row_count;
  return jsonb_build_object('claimToken',v_token,'count',v_count,'claimUntil',v_claim_until);
end $$;

create or replace function public.notification_push_claim_rows_v2(p_claim_token uuid,p_limit integer default 50)
returns table(
  queue_id bigint, app_notification_id uuid, logical_notification_id uuid,
  fcm_token text, token_generation uuid, category text, event_type text,
  priority text, channel_id text, route_authorization_key text, claim_until timestamptz,
  expires_at timestamptz
) language sql security definer stable set search_path=pg_catalog,public
as $$
  select q.id,q.app_notification_id,q.logical_notification_id,d.fcm_token,q.token_generation,
         n.category,n.event_type,n.priority,q.channel_id,
         coalesce(n.reference_type,'GENERAL')||':'||coalesce(n.reference_id::text,''),
         q.claim_until,coalesce(q.expires_at,n.expires_at)
  from public.notification_push_queue q
  join public.notification_device_tokens d on d.id=q.device_token_id
  join public.app_notifications n on n.id=q.app_notification_id
  where auth.role()='service_role'
    and q.claim_token=p_claim_token and q.state='PROCESSING' and q.claim_until>now()
  order by q.priority desc,q.created_at,q.id
  limit greatest(1,least(coalesce(p_limit,50),100));
$$;

create or replace function public._notification_rent_reminder_reference_id_v1(
  p_invoice_id uuid,p_stage text
) returns uuid
language sql immutable strict set search_path=pg_catalog,public
as $$
  select (
    substr(v.hash,1,8)||'-'||substr(v.hash,9,4)||'-'||substr(v.hash,13,4)||'-'||
    substr(v.hash,17,4)||'-'||substr(v.hash,21,12)
  )::uuid
  from (
    select encode(
      sha256(convert_to(p_invoice_id::text||':'||p_stage,'UTF8')),'hex'
    ) as hash
  ) v;
$$;
revoke all on function public._notification_rent_reminder_reference_id_v1(uuid,text)
  from public,anon,authenticated;

create or replace function public._notification_rent_reminder_is_current_v1(
  p_user_id uuid,p_property_id uuid,p_reference_id uuid
) returns boolean
language sql stable set search_path=pg_catalog,public
as $$
  select exists (
    select 1
    from public.tenant_rent_invoices i
    join public.tenant_stays s on s.id=i.stay_id
    cross join lateral (
      select case
        when i.final_payment_deadline=timezone('Asia/Kolkata',now())::date then 'DUE_TODAY'
        when i.final_payment_deadline=timezone('Asia/Kolkata',now())::date-1 then 'OVERDUE'
        when i.original_due_date=timezone('Asia/Kolkata',now())::date then 'DUE'
        when i.final_payment_deadline=timezone('Asia/Kolkata',now())::date+3 then 'DUE_SOON'
      end as stage
    ) stage
    where s.status='ACTIVE' and s.user_id=p_user_id
      and i.property_id=p_property_id and i.lifecycle_status='ISSUED'
      and stage.stage is not null
      and p_reference_id=public._notification_rent_reminder_reference_id_v1(i.id,stage.stage)
      and greatest(0,i.invoice_amount-coalesce((
        select sum(a.amount)
        from public.tenant_payment_allocations a
        join public.tenant_rent_payments p on p.id=a.payment_id
        where a.invoice_id=i.id and p.reversed_at is null
      ),0))>0
  );
$$;
revoke all on function public._notification_rent_reminder_is_current_v1(uuid,uuid,uuid)
  from public,anon,authenticated;

create or replace function public.notification_push_claim_rows_v1(p_claim_token uuid,p_limit integer default 50)
returns table(
  queue_id bigint, app_notification_id uuid, logical_notification_id uuid,
  fcm_token text, token_generation uuid, category text, event_type text,
  priority text, channel_id text, route_authorization_key text
) language sql security definer stable set search_path=pg_catalog,public
as $$
  select q.id,q.app_notification_id,q.logical_notification_id,d.fcm_token,q.token_generation,
         n.category,n.event_type,n.priority,q.channel_id,
         coalesce(n.reference_type,'GENERAL')||':'||coalesce(n.reference_id::text,'')
  from public.notification_push_queue q
  join public.notification_device_tokens d on d.id=q.device_token_id
  join public.app_notifications n on n.id=q.app_notification_id
  join public.profiles pr on pr.id=q.user_id
  join public.notification_preferences pref on pref.user_id=q.user_id
  left join public.owner_notices notice on notice.id=n.reference_id
    and coalesce(n.event_type,'')='OWNER_NOTICE'
  left join public.admin_notifications campaign on campaign.id=n.reference_id
    and coalesce(n.event_type,'')='ADMIN_ANNOUNCEMENT'
  where auth.role()='service_role'
    and q.claim_token=p_claim_token and q.state='PROCESSING' and q.claim_until>now()
    and d.is_active=true and d.permission_status='GRANTED'
    and d.token_generation=q.token_generation
    and pr.account_status='ACTIVE' and pr.registration_status='COMPLETED'
    and pref.push_enabled=true
    and case
      when coalesce(n.event_type,'') in ('ADMIN_ANNOUNCEMENT','OWNER_NOTICE')
        or coalesce(n.category,'') in ('ANNOUNCEMENT','STARTUP_EVENTS','STARTUP_EVENT','EVENT')
      then pref.announcements_enabled
      else pref.transactional_enabled
    end
    and not (coalesce(n.category,'')='RENT_REMINDER' and not pref.rent_reminders_enabled)
    and not (coalesce(n.category,'') in ('STARTUP_EVENTS','STARTUP_EVENT','EVENT') and not pref.startup_events_enabled)
    and not (coalesce(n.category,'') in ('ANNOUNCEMENT','STARTUP_EVENTS','STARTUP_EVENT','EVENT')
             and not pref.announcements_enabled)
    and not (coalesce(n.event_type,'')='ADMIN_PROMO' and not pref.promotional_enabled)
    and not (
      coalesce(n.event_type,'')='ADMIN_ANNOUNCEMENT'
      and upper(campaign.category) in ('PROMO','PROMOTION','PROMOTIONAL')
      and not pref.promotional_enabled
    )
    and (n.expires_at is null or n.expires_at>now())
    and n.dismissed_at is null
    and (coalesce(n.event_type,'')<>'OWNER_NOTICE' or (
      notice.status='PUBLISHED'
      and exists(select 1 from public.tenant_stays s
                 where s.property_id=notice.property_id and s.user_id=q.user_id and s.status='ACTIVE')
      and exists(select 1 from public.properties p
                 where p.id=notice.property_id and p.owner_id=notice.owner_id
                   and p.deleted_at is null and p.approval_status='APPROVED')))
    and (coalesce(n.event_type,'')<>'ADMIN_ANNOUNCEMENT' or (
      campaign.status in ('PUBLISHED','EXPANDING')
      and 'PUSH'=any(campaign.channels)
      and public.notification_audience_eligible_v1(
        campaign.audience_mode,campaign.audience_ids,campaign.filter_value,q.user_id)))
    and (coalesce(n.category,'')<>'RENT_REMINDER'
      or public._notification_rent_reminder_is_current_v1(n.user_id,n.property_id,n.reference_id))
  order by q.priority desc,q.created_at,q.id
  limit greatest(1,least(coalesce(p_limit,50),100));
$$;

create or replace function public.notification_push_revalidate_v2(p_queue_id bigint,p_claim_token uuid)
returns jsonb language plpgsql security definer stable set search_path=pg_catalog,public,auth
as $$
declare
  v_queue public.notification_push_queue;
  v_notification public.app_notifications;
  v_device public.notification_device_tokens;
  v_profile public.profiles;
  v_preferences public.notification_preferences;
  v_campaign public.admin_notifications;
  v_notice public.owner_notices;
  v_role text;
  v_uses_announcement_preference boolean:=false;
  v_is_promotional boolean:=false;
begin
  if auth.role() is distinct from 'service_role' then
    raise exception 'Service role required' using errcode='42501';
  end if;
  select * into v_queue from public.notification_push_queue q where q.id=p_queue_id;
  if v_queue.id is null then
    return jsonb_build_object('status','EXPIRED_CLAIM');
  end if;
  if v_queue.state='CANCELLED' then
    return jsonb_build_object('status','QUEUE_CANCELLED');
  end if;
  if v_queue.state<>'PROCESSING' or v_queue.claim_token is distinct from p_claim_token
     or v_queue.claim_until is null or v_queue.claim_until<=now() then
    return jsonb_build_object('status','EXPIRED_CLAIM');
  end if;

  select * into v_notification from public.app_notifications n where n.id=v_queue.app_notification_id;
  select * into v_device from public.notification_device_tokens d where d.id=v_queue.device_token_id;
  select * into v_profile from public.profiles p where p.id=v_queue.user_id;
  select * into v_preferences from public.notification_preferences p where p.user_id=v_queue.user_id;
  if v_notification.id is null or v_device.id is null or v_profile.id is null
     or v_preferences.user_id is null then
    return jsonb_build_object('status','INELIGIBLE');
  end if;
  v_uses_announcement_preference:=
    v_notification.event_type in ('ADMIN_ANNOUNCEMENT','OWNER_NOTICE')
    or v_notification.category in ('ANNOUNCEMENT','STARTUP_EVENTS','STARTUP_EVENT','EVENT');

  if v_notification.event_type='ADMIN_ANNOUNCEMENT' then
    select * into v_campaign from public.admin_notifications c
    where c.id=v_notification.reference_id;
    if v_campaign.id is null or v_campaign.status in ('CANCELLED','WITHDRAWN','FAILED') then
      return jsonb_build_object('status','CANCELLED');
    end if;
    v_is_promotional:=upper(v_campaign.category) in ('PROMO','PROMOTION','PROMOTIONAL');
    if v_campaign.status not in ('PUBLISHED','EXPANDING')
       or not ('PUSH'=any(v_campaign.channels)) then
      return jsonb_build_object('status','INELIGIBLE');
    end if;
    if public.notification_audience_eligible_v1(
      v_campaign.audience_mode,v_campaign.audience_ids,v_campaign.filter_value,v_queue.user_id
    ) is distinct from true then
      return jsonb_build_object('status','INELIGIBLE');
    end if;
  end if;
  if v_notification.event_type='OWNER_NOTICE' then
    select * into v_notice from public.owner_notices n where n.id=v_notification.reference_id;
    if v_notice.id is null or v_notice.status<>'PUBLISHED' then
      return jsonb_build_object('status','CANCELLED');
    end if;
    if not exists(
      select 1 from public.properties p
      where p.id=v_notice.property_id and p.owner_id=v_notice.owner_id
        and p.deleted_at is null and p.approval_status='APPROVED'
    ) or not exists(
      select 1 from public.tenant_stays s
      where s.property_id=v_notice.property_id and s.user_id=v_queue.user_id and s.status='ACTIVE'
    ) then
      return jsonb_build_object('status','INELIGIBLE');
    end if;
  end if;
  if v_notification.category='RENT_REMINDER'
     and not public._notification_rent_reminder_is_current_v1(
       v_notification.user_id,v_notification.property_id,v_notification.reference_id
     ) then
    return jsonb_build_object('status','INELIGIBLE');
  end if;

  select r.role into v_role from public.user_roles r
  where r.user_id=v_queue.user_id
    and (v_notification.target_role='ALL'
      or (v_notification.target_role='PG_OWNER' and r.role='OWNER')
      or (v_notification.target_role='TENANT' and r.role='TENANT')
      or (v_notification.target_role='SUPER_ADMIN' and r.role='SUPER_ADMIN'));
  if v_role is null
     or v_profile.account_status is distinct from 'ACTIVE'
     or v_profile.registration_status is distinct from 'COMPLETED'
     or not v_device.is_active
     or v_device.user_id is distinct from v_queue.user_id
     or v_device.permission_status is distinct from 'GRANTED'
     or v_device.token_generation is distinct from v_queue.token_generation
     or not v_preferences.push_enabled
     or (case when v_uses_announcement_preference
           then not v_preferences.announcements_enabled
           else not v_preferences.transactional_enabled end)
     or (v_notification.category='RENT_REMINDER' and not v_preferences.rent_reminders_enabled)
     or (v_notification.category in ('STARTUP_EVENTS','STARTUP_EVENT','EVENT')
         and not v_preferences.startup_events_enabled)
     or (v_is_promotional and not v_preferences.promotional_enabled)
     or (v_notification.event_type='ADMIN_PROMO' and not v_preferences.promotional_enabled)
     or v_notification.dismissed_at is not null
     or (v_notification.expires_at is not null and v_notification.expires_at<=now())
     or (v_queue.expires_at is not null and v_queue.expires_at<=now()) then
    return jsonb_build_object('status','INELIGIBLE');
  end if;
  return jsonb_build_object('status','ELIGIBLE');
end $$;

create or replace function public.notification_push_revalidate_v1(p_queue_id bigint,p_claim_token uuid)
returns boolean language sql security definer stable set search_path=pg_catalog,public
as $$
 select exists (
   select 1
   from public.notification_push_queue q
   join public.notification_device_tokens d on d.id=q.device_token_id
   join public.app_notifications n on n.id=q.app_notification_id
   join public.profiles pr on pr.id=q.user_id
   join public.notification_preferences pref on pref.user_id=q.user_id
   left join public.owner_notices on_notice on on_notice.id=n.reference_id
     and coalesce(n.event_type,'')='OWNER_NOTICE'
   left join public.admin_notifications campaign on campaign.id=n.reference_id
     and coalesce(n.event_type,'')='ADMIN_ANNOUNCEMENT'
   where auth.role()='service_role'
     and q.id=p_queue_id
     and q.claim_token=p_claim_token
     and q.state='PROCESSING'
     and q.claim_until>now()
     and d.is_active=true
     and d.permission_status='GRANTED'
     and d.token_generation=q.token_generation
     and pr.account_status='ACTIVE'
     and pr.registration_status='COMPLETED'
     and pref.push_enabled=true
     and case
       when coalesce(n.event_type,'') in ('ADMIN_ANNOUNCEMENT','OWNER_NOTICE')
         or coalesce(n.category,'') in ('ANNOUNCEMENT','STARTUP_EVENTS','STARTUP_EVENT','EVENT')
       then pref.announcements_enabled
       else pref.transactional_enabled
     end
     and not (coalesce(n.category,'')='RENT_REMINDER' and pref.rent_reminders_enabled=false)
     and not (coalesce(n.category,'') in ('STARTUP_EVENTS','STARTUP_EVENT','EVENT') and pref.startup_events_enabled=false)
     and not (coalesce(n.category,'')='ANNOUNCEMENT' and pref.announcements_enabled=false)
     and not (coalesce(n.event_type,'')='ADMIN_PROMO' and pref.promotional_enabled=false)
     and not (
       coalesce(n.event_type,'')='ADMIN_ANNOUNCEMENT'
       and upper(campaign.category) in ('PROMO','PROMOTION','PROMOTIONAL')
       and pref.promotional_enabled=false
     )
     and (n.expires_at is null or n.expires_at>now())
     and n.dismissed_at is null
     and (coalesce(n.event_type,'')<> 'OWNER_NOTICE' or (
       on_notice.status='PUBLISHED'
       and exists(select 1 from public.tenant_stays s
                  where s.property_id=on_notice.property_id
                    and s.status='ACTIVE' and s.user_id=q.user_id)
       and exists(select 1 from public.properties p
                  where p.id=on_notice.property_id
                    and p.owner_id=on_notice.owner_id
                    and p.deleted_at is null
                    and p.approval_status='APPROVED')))
     and (coalesce(n.event_type,'')<> 'ADMIN_ANNOUNCEMENT' or (
       campaign.status in ('PUBLISHED','EXPANDING')
       and campaign.status not in ('CANCELLED','WITHDRAWN')
       and 'PUSH'=any(campaign.channels)
       and public.notification_audience_eligible_v1(
         campaign.audience_mode,campaign.audience_ids,campaign.filter_value,q.user_id)))
     and (coalesce(n.category,'')<>'RENT_REMINDER'
       or public._notification_rent_reminder_is_current_v1(n.user_id,n.property_id,n.reference_id))
 );
$$;

create or replace function public.notification_push_complete_v1(
  p_queue_id bigint,p_claim_token uuid,p_outcome text,p_error_code text default null,
  p_fcm_message_id text default null,p_retry_after_seconds integer default null
) returns jsonb language plpgsql security definer set search_path=pg_catalog,public
as $$
declare
  v_queue public.notification_push_queue;
  v_device public.notification_device_tokens;
  v_device_id uuid;
  v_state text;
begin
  if auth.role() is distinct from 'service_role' then raise exception 'Service role required' using errcode='42501'; end if;
  if p_outcome not in ('FCM_ACCEPTED','INVALID_TOKEN','PERMANENT_FAILURE','RETRY','SUPPRESS','CANCEL')
  then raise exception 'Invalid push outcome' using errcode='22023'; end if;
  select q.device_token_id into v_device_id
  from public.notification_push_queue q
  where q.id=p_queue_id;
  if v_device_id is null then return jsonb_build_object('updated',false); end if;
  select * into v_device
  from public.notification_device_tokens d
  where d.id=v_device_id
  for update;
  if v_device.id is null then return jsonb_build_object('updated',false); end if;
  select * into v_queue from public.notification_push_queue
  where id=p_queue_id and device_token_id=v_device_id
    and claim_token=p_claim_token and state='PROCESSING'
    and claim_until>now() for update;
  if v_queue.id is null then
    select q.state into v_state from public.notification_push_queue q where q.id=p_queue_id;
    if v_state='CANCELLED' then
      return jsonb_build_object('updated',false,'terminal',true,'state','CANCELLED');
    end if;
    return jsonb_build_object('updated',false,'terminal',false,'state',coalesce(v_state,'MISSING'));
  end if;
  if p_outcome='FCM_ACCEPTED' then
    update public.notification_push_queue set state='FCM_ACCEPTED',sent_at=now(),
      fcm_message_id=nullif(left(coalesce(p_fcm_message_id,''),512),''),
      claim_token=null,claim_until=null,last_error_code=null,updated_at=now()
    where id=p_queue_id;
  elsif p_outcome='INVALID_TOKEN' then
    update public.notification_push_queue set state='INVALID_TOKEN',claim_token=null,claim_until=null,
      last_error_code='UNREGISTERED',updated_at=now() where id=p_queue_id;
    update public.notification_device_tokens d set is_active=false,revoked_at=now(),
      revoke_reason='FCM_UNREGISTERED',last_activity_at=now()
    where d.id=v_queue.device_token_id and d.token_generation=v_queue.token_generation;
  elsif p_outcome='SUPPRESS' then
    update public.notification_push_queue set state='SUPPRESSED',claim_token=null,claim_until=null,
      last_error_code=nullif(left(coalesce(p_error_code,''),100),''),updated_at=now()
    where id=p_queue_id;
  elsif p_outcome='CANCEL' then
    update public.notification_push_queue set state='CANCELLED',claim_token=null,claim_until=null,
      last_error_code=nullif(left(coalesce(p_error_code,''),100),''),updated_at=now()
    where id=p_queue_id;
  elsif p_outcome='PERMANENT_FAILURE' then
    update public.notification_push_queue set state='FAILED',claim_token=null,claim_until=null,
      last_error_code=nullif(left(coalesce(p_error_code,''),100),''),updated_at=now()
    where id=p_queue_id;
  else
    update public.notification_push_queue set
      state=case when v_queue.attempts>=5 then 'FAILED' else 'PENDING' end,
      next_attempt_at=now()+make_interval(secs=>greatest(coalesce(p_retry_after_seconds,0),
        (power(2,least(v_queue.attempts,5))*10)::integer)),
      claim_token=null,claim_until=null,last_error_code=nullif(left(coalesce(p_error_code,''),100),''),
      updated_at=now()
    where id=p_queue_id;
  end if;
  return jsonb_build_object('updated',true);
end $$;

create or replace function public.notification_push_release_claims_v1(
  p_claim_token uuid,p_queue_ids bigint[] default null,p_retry_after_seconds integer default 30
) returns integer language plpgsql security definer set search_path=pg_catalog,public
as $$
declare v_count integer;
begin
  if auth.role() is distinct from 'service_role' then
    raise exception 'Service role required' using errcode='42501';
  end if;
  if p_claim_token is null or (p_queue_ids is not null and cardinality(p_queue_ids)>100) then
    raise exception 'Invalid claim release request' using errcode='22023';
  end if;
  update public.notification_push_queue q
  set state='PENDING',
      attempts=greatest(q.attempts-1,0),
      next_attempt_at=now()+make_interval(secs=>greatest(5,least(coalesce(p_retry_after_seconds,30),900))),
      claim_token=null,claim_until=null,last_error_code='WORKER_DEFERRED',updated_at=now()
  where (p_queue_ids is null or q.id=any(p_queue_ids))
    and q.claim_token=p_claim_token
    and q.state='PROCESSING'
    and q.attempts>0;
  get diagnostics v_count=row_count;
  return v_count;
end $$;

create or replace function public.notification_deep_link_resolve_v1(p_notification_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public,auth
as $$
declare v_notification public.app_notifications; v_role text;
begin
  if public._tenant_actor() is distinct from true then
    raise exception 'Active completed account required' using errcode='42501';
  end if;
  select * into v_notification
  from public.app_notifications
  where id=p_notification_id and user_id=auth.uid();
  if v_notification.id is null then
    raise exception 'Notification not found or access denied' using errcode='42501';
  end if;
  select role into v_role from public.user_roles where user_id=auth.uid();
  if coalesce(v_notification.category,'')='NOTICE' or coalesce(v_notification.event_type,'')='OWNER_NOTICE' then
    if v_role='TENANT' then
      return jsonb_build_object('route','/tenant/notices?notice='||v_notification.reference_id::text);
    end if;
  elsif coalesce(v_notification.category,'')='COMPLAINT' then
    return jsonb_build_object('route',case v_role
      when 'TENANT' then '/tenant/complaints?complaint='||coalesce(v_notification.reference_id::text,'')
      when 'OWNER' then '/owner/more?section=complaints&complaint='||coalesce(v_notification.reference_id::text,'')
      else '/admin/support' end);
  elsif coalesce(v_notification.category,'')='CHECKOUT' then
    return jsonb_build_object('route',case v_role
      when 'TENANT' then '/tenant/my-pg?tab=checkout'
      when 'OWNER' then '/owner/tenants?tab=checkouts'
      else '/admin/checkout-disputes' end);
  elsif coalesce(v_notification.category,'') in ('RENT','RENT_PAYMENT') then
    return jsonb_build_object('route',case v_role when 'TENANT' then '/tenant/rent' else '/owner/finance?tab=rent' end);
  elsif coalesce(v_notification.category,'') in ('STARTUP_EVENTS','STARTUP_EVENT','EVENT') then
    return jsonb_build_object('route',case v_role
      when 'TENANT' then '/tenant/events'
      when 'OWNER' then '/owner/events'
      else '/admin/startup-events' end);
  elsif coalesce(v_notification.category,'')='REVIEWS' then
    return jsonb_build_object('route',case v_role
      when 'TENANT' then '/tenant/reviews/mine'
      else '/owner/reviews' end);
  elsif coalesce(v_notification.category,'')='ANNOUNCEMENT' then
    return jsonb_build_object('route',case v_role
      when 'TENANT' then '/tenant/notifications'
      when 'OWNER' then '/owner/dashboard'
      else '/admin/notifications' end);
  end if;
  return jsonb_build_object('route',case v_role
    when 'TENANT' then '/tenant/notifications'
    when 'OWNER' then '/owner/dashboard'
    else '/admin/notifications' end);
end $$;

create or replace function public.app_notifications_mark_all_read_v1()
returns jsonb language plpgsql security definer set search_path=pg_catalog,public,auth
as $$
declare v_count integer;
begin
  if public._tenant_actor() is distinct from true then
    raise exception 'Active completed account required' using errcode='42501';
  end if;
  update public.app_notifications set read_at=coalesce(read_at,now())
  where user_id=auth.uid() and read_at is null;
  get diagnostics v_count=row_count;
  return jsonb_build_object('markedRead',v_count);
end $$;

create or replace function public._notification_rent_payment_trigger_v1()
returns trigger language plpgsql security definer set search_path=pg_catalog,public
as $$
declare v_tenant uuid;
begin
  if exists (
    select 1 from public.tenant_payment_corrections c
    where c.replacement_payment_id=new.id
  ) then
    return new;
  end if;
  select s.user_id into v_tenant
  from public.tenant_stays s
  where s.id=new.stay_id;
  if v_tenant is not null then
    insert into public.app_notifications(
      user_id,target_role,title,body,route,category,priority,property_id,event_type,
      reference_type,reference_id,expires_at
    ) values(
      v_tenant,'TENANT','Rent payment recorded','Your rent payment record has been updated.',
      '/tenant/rent','RENT_PAYMENT','NORMAL',new.property_id,'RENT_PAYMENT',
      'RENT_PAYMENT',new.id,now()+interval '90 days'
    ) on conflict(
      user_id,target_role,title,reference_type,reference_id
    ) where reference_type is not null and reference_id is not null
    do nothing;
  end if;
  return new;
end $$;
drop trigger if exists notification_rent_payment_insert on public.tenant_rent_payments;
create constraint trigger notification_rent_payment_insert
after insert on public.tenant_rent_payments
deferrable initially deferred
for each row execute function public._notification_rent_payment_trigger_v1();

create or replace function public._notification_rent_reversal_trigger_v1()
returns trigger language plpgsql security definer set search_path=pg_catalog,public
as $$
declare v_tenant uuid;
begin
  if old.reversed_at is null and new.reversed_at is not null then
    if exists (
      select 1 from public.tenant_payment_corrections c
      where c.previous_payment_id=new.id
    ) then
      return new;
    end if;
    select s.user_id into v_tenant from public.tenant_stays s where s.id=new.stay_id;
    if v_tenant is not null then
      insert into public.app_notifications(
        user_id,target_role,title,body,route,category,priority,property_id,event_type,
        reference_type,reference_id,expires_at
      ) values(
        v_tenant,'TENANT','Rent payment reversed','Your rent payment has been reversed.',
        '/tenant/rent','RENT_PAYMENT','HIGH',new.property_id,'RENT_PAYMENT_REVERSE',
        'RENT_PAYMENT_REVERSE',new.id,now()+interval '90 days'
      ) on conflict(
        user_id,target_role,title,reference_type,reference_id
      ) where reference_type is not null and reference_id is not null
      do nothing;
    end if;
  end if;
  return new;
end $$;
drop trigger if exists notification_rent_reversal_update on public.tenant_rent_payments;
create constraint trigger notification_rent_reversal_update
after update of reversed_at on public.tenant_rent_payments
deferrable initially deferred
for each row execute function public._notification_rent_reversal_trigger_v1();

create or replace function public._notification_rent_correction_trigger_v1()
returns trigger language plpgsql security definer set search_path=pg_catalog,public
as $$
declare v_tenant uuid;
begin
  select s.user_id into v_tenant from public.tenant_stays s where s.id=new.stay_id;
  if v_tenant is not null then
    insert into public.app_notifications(
      user_id,target_role,title,body,route,category,priority,property_id,event_type,
      reference_type,reference_id,expires_at
    ) values(
      v_tenant,'TENANT','Rent payment corrected','Your rent payment record was corrected.',
      '/tenant/rent','RENT_PAYMENT','HIGH',new.property_id,'RENT_PAYMENT_CORRECTED',
      'RENT_PAYMENT_CORRECTED',new.id,now()+interval '90 days'
    ) on conflict(
      user_id,target_role,title,reference_type,reference_id
    ) where reference_type is not null and reference_id is not null
    do nothing;
  end if;
  return new;
end $$;
drop trigger if exists notification_rent_correction_insert on public.tenant_payment_corrections;
create trigger notification_rent_correction_insert
after insert on public.tenant_payment_corrections
for each row execute function public._notification_rent_correction_trigger_v1();

create or replace function public._notification_onboarding_status_trigger_v1()
returns trigger language plpgsql security definer set search_path=pg_catalog,public
as $$
declare v_owner uuid;
begin
  if old.status is distinct from new.status then
    if new.status='PENDING' then
      select owner_id into v_owner from public.properties where id=new.property_id;
      if v_owner is not null then
        insert into public.app_notifications(
          user_id,target_role,title,body,route,category,priority,property_id,event_type,
          reference_type,reference_id,expires_at
        ) values(
          v_owner,'PG_OWNER','New joining request','A tenant submitted a joining request.',
          '/owner/tenant-onboarding','JOINING','NORMAL',new.property_id,'JOINING_REQUEST',
          'JOINING_REQUEST',new.id,now()+interval '30 days'
        ) on conflict(
          user_id,target_role,title,reference_type,reference_id
        ) where reference_type is not null and reference_id is not null
        do nothing;
      end if;
    elsif new.status='APPROVED' and new.user_id is not null then
      insert into public.app_notifications(
        user_id,target_role,title,body,route,category,priority,property_id,event_type,
        reference_type,reference_id,expires_at
      ) values(
        new.user_id,'TENANT','Joining request approved','Your joining request has been approved.',
        '/tenant/requests/'||new.id::text,'JOINING','HIGH',new.property_id,'JOINING_APPROVED',
        'JOINING_APPROVED',new.id,now()+interval '30 days'
      ) on conflict(
        user_id,target_role,title,reference_type,reference_id
      ) where reference_type is not null and reference_id is not null
      do nothing;
    elsif new.status='REJECTED' and new.user_id is not null then
      insert into public.app_notifications(
        user_id,target_role,title,body,route,category,priority,property_id,event_type,
        reference_type,reference_id,expires_at
      ) values(
        new.user_id,'TENANT','Joining request rejected','Your joining request was not approved.',
        '/tenant/requests/'||new.id::text,'JOINING','NORMAL',new.property_id,'JOINING_REJECTED',
        'JOINING_REJECTED',new.id,now()+interval '30 days'
      ) on conflict(
        user_id,target_role,title,reference_type,reference_id
      ) where reference_type is not null and reference_id is not null
      do nothing;
    end if;
  end if;
  return new;
end $$;
drop trigger if exists notification_onboarding_status on public.tenant_onboardings;
create trigger notification_onboarding_status
after update of status on public.tenant_onboardings
for each row execute function public._notification_onboarding_status_trigger_v1();

create or replace function public._notification_property_status_trigger_v1()
returns trigger language plpgsql security definer set search_path=pg_catalog,public
as $$
begin
  if old.approval_status is distinct from new.approval_status
     and new.approval_status in ('APPROVED','REJECTED','CORRECTIONS_REQUIRED')
  then
    insert into public.app_notifications(
      user_id,target_role,title,body,route,category,priority,property_id,event_type,
      reference_type,reference_id,expires_at
    ) values(
      new.owner_id,'PG_OWNER',
      case new.approval_status
        when 'APPROVED' then 'Property approved'
        when 'REJECTED' then 'Property rejected'
        else 'Property revision requested' end,
      'Your property approval status has been updated.',
      '/owner/properties/'||new.id::text,'PROPERTY','HIGH',new.id,
      'PROPERTY_APPROVAL','PROPERTY_APPROVAL',new.id,now()+interval '90 days'
    ) on conflict(
      user_id,target_role,title,reference_type,reference_id
    ) where reference_type is not null and reference_id is not null
    do nothing;
  end if;
  return new;
end $$;
drop trigger if exists notification_property_status on public.properties;
create trigger notification_property_status
after update of approval_status on public.properties
for each row execute function public._notification_property_status_trigger_v1();

create or replace function public.notification_rent_reminders_v1(p_batch_limit integer default 500)
returns integer language plpgsql security definer set search_path=pg_catalog,public
as $$
declare v_count integer:=0; v_today date:=timezone('Asia/Kolkata',now())::date;
begin
  if auth.role() is distinct from 'service_role' then
    raise exception 'Service role required' using errcode='42501';
  end if;
  with obsolete as (
    select q.id
    from public.notification_push_queue q
    join public.app_notifications n on n.id=q.app_notification_id
    where q.state='PENDING' and n.category='RENT_REMINDER'
      and not public._notification_rent_reminder_is_current_v1(
        n.user_id,n.property_id,n.reference_id
      )
    order by q.created_at,q.id
    limit greatest(1,least(coalesce(p_batch_limit,500),1000))
  )
  update public.notification_push_queue q
  set state='SUPPRESSED',claim_token=null,claim_until=null,
      last_error_code='RENT_NO_LONGER_DUE',updated_at=now()
  where q.id in (select obsolete.id from obsolete)
    and q.state='PENDING';

  with eligible as (
    select s.user_id,i.property_id,i.id as invoice_id,i.invoice_amount,
      i.final_payment_deadline,i.original_due_date,
      stage.stage,
      greatest(0,i.invoice_amount-coalesce((
        select sum(a.amount) from public.tenant_payment_allocations a
        join public.tenant_rent_payments p on p.id=a.payment_id
        where a.invoice_id=i.id and p.reversed_at is null
      ),0)) as outstanding
    from public.tenant_rent_invoices i
    join public.tenant_stays s on s.id=i.stay_id
    cross join lateral (
      select case
        when i.final_payment_deadline=v_today then 'DUE_TODAY'
        when i.final_payment_deadline=v_today-1 then 'OVERDUE'
        when i.original_due_date=v_today then 'DUE'
        when i.final_payment_deadline=v_today+3 then 'DUE_SOON'
      end as stage
    ) stage
    where s.status='ACTIVE' and s.user_id is not null
      and i.lifecycle_status='ISSUED'
      and stage.stage is not null
  ), candidates as (
    select e.user_id,e.property_id,e.invoice_id,e.final_payment_deadline,
      e.original_due_date,e.stage,
      public._notification_rent_reminder_reference_id_v1(e.invoice_id,e.stage) as reference_id,
      case e.stage
        when 'DUE_SOON' then timezone('Asia/Kolkata',(e.final_payment_deadline+1)::timestamp)
        when 'DUE' then timezone('Asia/Kolkata',(e.original_due_date+1)::timestamp)
        when 'DUE_TODAY' then timezone('Asia/Kolkata',(e.final_payment_deadline+1)::timestamp)
        when 'OVERDUE' then timezone('Asia/Kolkata',(e.final_payment_deadline+2)::timestamp)
      end as expires_at
    from eligible e
    where e.outstanding>0
      and not exists (
        select 1
        from public.app_notifications n
        where n.user_id=e.user_id and n.target_role='TENANT'
          and n.title='Rent reminder'
          and n.reference_type='RENT_REMINDER_STAGE'
          and n.reference_id=public._notification_rent_reminder_reference_id_v1(
            e.invoice_id,e.stage
          )
      )
  ), batch as (
    select c.*
    from candidates c
    where c.expires_at>now()
    order by c.final_payment_deadline,c.invoice_id
    limit greatest(1,least(coalesce(p_batch_limit,500),1000))
  )
  insert into public.app_notifications(
    user_id,target_role,title,body,route,category,priority,property_id,event_type,
    reference_type,reference_id,expires_at
  )
  select c.user_id,'TENANT','Rent reminder',
    case c.stage
      when 'DUE_TODAY' then 'Your rent payment is due today.'
      when 'DUE_SOON' then 'Your rent payment deadline is approaching.'
      when 'OVERDUE' then 'Your rent payment is overdue.'
      else 'Your rent payment is due.' end,
    '/tenant/rent','RENT_REMINDER','NORMAL',c.property_id,'RENT_REMINDER',
    'RENT_REMINDER_STAGE',c.reference_id,
    c.expires_at
  from batch c
  on conflict(
    user_id,target_role,title,reference_type,reference_id
  ) where reference_type is not null and reference_id is not null
  do nothing;
  get diagnostics v_count=row_count;
  return v_count;
end $$;

revoke all on function public.notification_register_device_v1(text,text,text,text,text) from public,anon,authenticated;
revoke all on function public.notification_register_device_v2(text,text,uuid,text,text,text) from public,anon,authenticated;
revoke all on function public.notification_revoke_device_v1(text,text,text) from public,anon,authenticated;
revoke all on function public.notification_revoke_device_v2(text,text,uuid,text) from public,anon,authenticated;
revoke all on function public.notification_update_preferences_v1(boolean,boolean,boolean,boolean,boolean,boolean,boolean) from public,anon,authenticated;
revoke all on function public.owner_notice_recipient_count_v1(uuid) from public,anon,authenticated;
revoke all on function public.owner_notice_publish_v1(uuid,text,text,text,text,uuid) from public,anon,authenticated;
revoke all on function public.owner_notice_cancel_v1(uuid) from public,anon,authenticated;
revoke all on function public.owner_notice_detail_v1(uuid) from public,anon,authenticated;
revoke all on function public.admin_notification_publish_v1(text,text,text,text,uuid[],text,text[],text,timestamptz,uuid) from public,anon,authenticated;
revoke all on function public.admin_notification_preview_v1(text,uuid[],text,integer) from public,anon,authenticated;
revoke all on function public.admin_notification_cancel_v1(uuid) from public,anon,authenticated;
revoke all on function public.notification_campaign_expand_v1(integer) from public,anon,authenticated;
revoke all on function public.notification_push_enqueue_existing_v1(uuid) from public,anon,authenticated;
revoke all on function public._app_notification_enqueue_push_trigger_v1() from public,anon,authenticated;
revoke all on function public.notification_push_recover_leases_v1() from public,anon,authenticated;
revoke all on function public.notification_push_claim_v1(integer) from public,anon,authenticated;
revoke all on function public.notification_push_claim_rows_v1(uuid,integer) from public,anon,authenticated;
revoke all on function public.notification_push_claim_rows_v2(uuid,integer) from public,anon,authenticated;
revoke all on function public.notification_push_revalidate_v1(bigint,uuid) from public,anon,authenticated;
revoke all on function public.notification_push_revalidate_v2(bigint,uuid) from public,anon,authenticated;
revoke all on function public.notification_push_complete_v1(bigint,uuid,text,text,text,integer) from public,anon,authenticated;
revoke all on function public.notification_push_release_claims_v1(uuid,bigint[],integer) from public,anon,authenticated;
revoke all on function public.notification_deep_link_resolve_v1(uuid) from public,anon,authenticated;
revoke all on function public.app_notifications_mark_all_read_v1() from public,anon,authenticated;
revoke all on function public._notification_rent_payment_trigger_v1() from public,anon,authenticated;
revoke all on function public._notification_rent_reversal_trigger_v1() from public,anon,authenticated;
revoke all on function public._notification_rent_correction_trigger_v1() from public,anon,authenticated;
revoke all on function public._notification_onboarding_status_trigger_v1() from public,anon,authenticated;
revoke all on function public._notification_property_status_trigger_v1() from public,anon,authenticated;
revoke all on function public.notification_rent_reminders_v1(integer) from public,anon,authenticated;
revoke all on function public.notification_audience_eligible_v1(text,uuid[],text,uuid) from public,anon,authenticated;
revoke all on function public.admin_notification_detail_v1(uuid) from public,anon,authenticated;
revoke all on function public.notification_push_suppress_ineligible_v1(uuid) from public,anon,authenticated;
revoke all on function public.notification_push_cleanup_expired_v1(integer) from public,anon,authenticated;

grant execute on function public.notification_register_device_v2(text,text,uuid,text,text,text) to authenticated;
grant execute on function public.notification_revoke_device_v2(text,text,uuid,text) to authenticated;
grant execute on function public.notification_update_preferences_v1(boolean,boolean,boolean,boolean,boolean,boolean,boolean) to authenticated;
grant execute on function public.owner_notice_recipient_count_v1(uuid) to authenticated;
grant execute on function public.owner_notice_publish_v1(uuid,text,text,text,text,uuid) to authenticated;
grant execute on function public.owner_notice_cancel_v1(uuid) to authenticated;
grant execute on function public.owner_notice_detail_v1(uuid) to authenticated;
grant execute on function public.admin_notification_publish_v1(text,text,text,text,uuid[],text,text[],text,timestamptz,uuid) to authenticated;
grant execute on function public.admin_notification_preview_v1(text,uuid[],text,integer) to authenticated;
grant execute on function public.admin_notification_cancel_v1(uuid) to authenticated;
grant execute on function public.admin_notification_detail_v1(uuid) to authenticated;
grant execute on function public.notification_campaign_expand_v1(integer) to service_role;
grant execute on function public.notification_push_enqueue_existing_v1(uuid) to service_role;
grant execute on function public.notification_push_recover_leases_v1() to service_role;
grant execute on function public.notification_push_claim_v1(integer) to service_role;
grant execute on function public.notification_push_claim_rows_v1(uuid,integer) to service_role;
grant execute on function public.notification_push_claim_rows_v2(uuid,integer) to service_role;
grant execute on function public.notification_push_revalidate_v1(bigint,uuid) to service_role;
grant execute on function public.notification_push_revalidate_v2(bigint,uuid) to service_role;
grant execute on function public.notification_push_complete_v1(bigint,uuid,text,text,text,integer) to service_role;
grant execute on function public.notification_push_release_claims_v1(uuid,bigint[],integer) to service_role;
grant execute on function public.notification_push_suppress_ineligible_v1(uuid) to service_role;
grant execute on function public.notification_push_cleanup_expired_v1(integer) to service_role;
grant execute on function public.notification_deep_link_resolve_v1(uuid) to authenticated;
grant execute on function public.app_notifications_mark_all_read_v1() to authenticated;
grant execute on function public.notification_rent_reminders_v1(integer) to service_role;

notify pgrst,'reload schema';
commit;
