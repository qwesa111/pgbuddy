begin;

create table if not exists public.profiles (
  id uuid primary key references auth.users (id) on delete cascade,
  full_name text,
  mobile_number text,
  mobile_verified_at timestamptz,
  preferred_language text not null default 'en'
    check (preferred_language in ('en', 'te', 'hi')),
  city text,
  avatar_url text,
  registration_status text not null default 'INCOMPLETE'
    check (registration_status in ('INCOMPLETE', 'COMPLETED')),
  account_status text not null default 'ACTIVE'
    check (account_status in ('ACTIVE', 'SUSPENDED', 'DEACTIVATED')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint profiles_mobile_india check (
    mobile_number is null or mobile_number ~ '^\+91[6-9][0-9]{9}$'
  )
);

create table if not exists public.user_roles (
  user_id uuid primary key references auth.users (id) on delete cascade,
  role text not null check (role in ('OWNER', 'TENANT', 'SUPER_ADMIN')),
  assigned_by uuid references auth.users (id) on delete set null,
  created_at timestamptz not null default now()
);

create index if not exists user_roles_role_user_id_idx
  on public.user_roles (role, user_id);

create table if not exists public.owner_profiles (
  user_id uuid primary key references public.profiles (id) on delete cascade,
  approval_status text not null default 'PENDING'
    check (approval_status in ('PENDING', 'APPROVED', 'REJECTED', 'SUSPENDED')),
  rejection_reason text,
  verified_at timestamptz,
  verified_by uuid references auth.users (id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.tenant_profiles (
  user_id uuid primary key references public.profiles (id) on delete cascade,
  referral_code text not null unique,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.admin_profiles (
  user_id uuid primary key references public.profiles (id) on delete cascade,
  invited_by uuid references auth.users (id) on delete set null,
  permissions text[] not null default '{}',
  is_super_admin boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.user_consents (
  id bigint generated always as identity primary key,
  user_id uuid not null references auth.users (id) on delete cascade,
  terms_version text not null,
  privacy_version text not null,
  accepted_at timestamptz not null default now(),
  unique (user_id, terms_version, privacy_version)
);

create index if not exists user_consents_user_id_idx
  on public.user_consents (user_id, accepted_at desc);

create table if not exists public.referral_attributions (
  referred_user_id uuid primary key references auth.users (id) on delete cascade,
  referrer_user_id uuid not null references auth.users (id) on delete restrict,
  referral_code text not null,
  created_at timestamptz not null default now(),
  constraint referral_attributions_not_self check (referred_user_id <> referrer_user_id)
);

create table if not exists public.auth_audit_logs (
  id bigint generated always as identity primary key,
  actor_user_id uuid references auth.users (id) on delete set null,
  target_user_id uuid references auth.users (id) on delete set null,
  action text not null,
  details jsonb not null default '{}',
  created_at timestamptz not null default now()
);

create index if not exists auth_audit_logs_target_created_idx
  on public.auth_audit_logs (target_user_id, created_at desc);

create table if not exists public.admin_invitations (
  id uuid primary key default gen_random_uuid(),
  intended_email text not null,
  invited_by uuid not null references auth.users (id) on delete restrict,
  permissions text[] not null default '{}',
  token_hash text not null unique check (token_hash ~ '^[0-9a-f]{64}$'),
  expires_at timestamptz not null,
  consumed_at timestamptz,
  revoked_at timestamptz,
  created_at timestamptz not null default now(),
  constraint admin_invitation_permissions check (
    permissions <@ array['properties:read', 'properties:review', 'users:read',
      'users:suspend', 'support:manage', 'audit:read']::text[]
  )
);

create unique index if not exists admin_invitations_pending_email_idx
  on public.admin_invitations (lower(intended_email))
  where consumed_at is null and revoked_at is null;

create index if not exists admin_invitations_inviter_idx
  on public.admin_invitations (invited_by, created_at desc);

create or replace function public.touch_updated_at()
returns trigger
language plpgsql
set search_path = pg_catalog, public
as $$
begin
  new.updated_at := now();
  return new;
end;
$$;

drop trigger if exists profiles_touch_updated_at on public.profiles;
create trigger profiles_touch_updated_at
before update on public.profiles
for each row execute function public.touch_updated_at();

drop trigger if exists owner_profiles_touch_updated_at on public.owner_profiles;
create trigger owner_profiles_touch_updated_at
before update on public.owner_profiles
for each row execute function public.touch_updated_at();

drop trigger if exists tenant_profiles_touch_updated_at on public.tenant_profiles;
create trigger tenant_profiles_touch_updated_at
before update on public.tenant_profiles
for each row execute function public.touch_updated_at();

drop trigger if exists admin_profiles_touch_updated_at on public.admin_profiles;
create trigger admin_profiles_touch_updated_at
before update on public.admin_profiles
for each row execute function public.touch_updated_at();

create or replace function public.create_incomplete_profile()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
begin
  insert into public.profiles (id)
  values (new.id)
  on conflict (id) do nothing;
  return new;
end;
$$;

drop trigger if exists on_auth_user_created_profile on auth.users;
create trigger on_auth_user_created_profile
after insert on auth.users
for each row execute function public.create_incomplete_profile();

create or replace function public.has_auth_role(p_role text)
returns boolean
language sql
stable
security definer
set search_path = pg_catalog, public, auth
as $$
  select exists (
    select 1
    from public.user_roles ur
    join public.profiles p on p.id = ur.user_id
    where ur.user_id = auth.uid()
      and ur.role = p_role
      and p.account_status = 'ACTIVE'
      and p.registration_status = 'COMPLETED'
  );
$$;

create or replace function public.has_admin_access()
returns boolean
language sql
stable
security definer
set search_path = pg_catalog, public, auth
as $$
  select coalesce(auth.jwt() ->> 'aal', '') = 'aal2'
    and public.has_auth_role('SUPER_ADMIN')
    and exists (
      select 1 from public.admin_profiles ap where ap.user_id = auth.uid()
    );
$$;

create or replace function public.has_super_admin_access()
returns boolean
language sql
stable
security definer
set search_path = pg_catalog, public, auth
as $$
  select public.has_admin_access()
    and exists (
      select 1 from public.admin_profiles ap
      where ap.user_id = auth.uid() and ap.is_super_admin
    );
$$;

create or replace function public.has_admin_permission(p_permission text)
returns boolean
language sql
stable
security definer
set search_path = pg_catalog, public, auth
as $$
  select public.has_admin_access()
    and exists (
      select 1 from public.admin_profiles ap
      where ap.user_id = auth.uid()
        and (ap.is_super_admin or p_permission = any(ap.permissions))
    );
$$;

create or replace function public.get_my_account_context()
returns jsonb
language sql
stable
security definer
set search_path = pg_catalog, public, auth
as $$
  select jsonb_build_object(
    'user_id', u.id,
    'email', u.email,
    'email_confirmed', u.email_confirmed_at is not null,
    'full_name', p.full_name,
    'mobile_number', p.mobile_number,
    'preferred_language', p.preferred_language,
    'city', p.city,
    'registration_status', p.registration_status,
    'account_status', p.account_status,
    'created_at', p.created_at,
    'role', ur.role,
    'owner_approval_status', op.approval_status,
    'admin_permissions', coalesce(ap.permissions, '{}'::text[]),
    'is_super_admin', coalesce(ap.is_super_admin, false),
    'aal', auth.jwt() ->> 'aal'
  )
  from auth.users u
  left join public.profiles p on p.id = u.id
  left join public.user_roles ur on ur.user_id = u.id
  left join public.owner_profiles op on op.user_id = u.id
  left join public.admin_profiles ap on ap.user_id = u.id
  where u.id = auth.uid();
$$;

create or replace function public.complete_registration(
  p_requested_role text,
  p_full_name text,
  p_mobile_number text,
  p_preferred_language text,
  p_city text,
  p_referral_code text,
  p_terms_version text,
  p_privacy_version text
)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_user_id uuid := auth.uid();
  v_email_confirmed boolean;
  v_status text;
  v_role text;
  v_mobile text;
  v_referrer_id uuid;
begin
  if v_user_id is null then
    raise exception 'Authentication required' using errcode = '28000';
  end if;

  if p_requested_role is null or p_requested_role not in ('OWNER', 'TENANT') then
    raise exception 'Unsupported public role' using errcode = '22023';
  end if;

  if length(trim(coalesce(p_full_name, ''))) not between 2 and 120 then
    raise exception 'Full name is required' using errcode = '22023';
  end if;

  if p_preferred_language is null or p_preferred_language not in ('en', 'te', 'hi') then
    raise exception 'Unsupported language' using errcode = '22023';
  end if;

  if length(trim(coalesce(p_city, ''))) not between 2 and 100 then
    raise exception 'City is required' using errcode = '22023';
  end if;

  if length(trim(coalesce(p_terms_version, ''))) = 0
    or length(trim(coalesce(p_privacy_version, ''))) = 0 then
    raise exception 'Consent versions are required' using errcode = '22023';
  end if;

  select (u.email_confirmed_at is not null)
  into v_email_confirmed
  from auth.users u
  where u.id = v_user_id
  for update;

  if not found or not v_email_confirmed then
    raise exception 'Verified email is required' using errcode = '42501';
  end if;

  select p.registration_status
  into v_status
  from public.profiles p
  where p.id = v_user_id
  for update;

  if not found then
    raise exception 'Registration profile is unavailable' using errcode = 'P0002';
  end if;

  select ur.role into v_role
  from public.user_roles ur
  where ur.user_id = v_user_id;

  if v_status = 'COMPLETED' then
    if v_role <> p_requested_role then
      raise exception 'Account is already registered' using errcode = '23505';
    end if;
    return public.get_my_account_context();
  end if;

  if v_role is not null then
    raise exception 'Existing account role cannot be changed' using errcode = '23505';
  end if;

  v_mobile := regexp_replace(trim(coalesce(p_mobile_number, '')), '[[:space:]()-]', '', 'g');
  if v_mobile ~ '^[6-9][0-9]{9}$' then
    v_mobile := '+91' || v_mobile;
  elsif v_mobile !~ '^\+91[6-9][0-9]{9}$' then
    raise exception 'Valid Indian mobile number is required' using errcode = '22023';
  end if;

  if nullif(trim(coalesce(p_referral_code, '')), '') is not null then
    select tp.user_id
    into v_referrer_id
    from public.tenant_profiles tp
    where upper(tp.referral_code) = upper(trim(p_referral_code))
    for update;

    if not found or v_referrer_id = v_user_id then
      raise exception 'Referral code is invalid' using errcode = '22023';
    end if;

    insert into public.referral_attributions (referred_user_id, referrer_user_id, referral_code)
    values (v_user_id, v_referrer_id, upper(trim(p_referral_code)));
  end if;

  update public.profiles
  set full_name = trim(p_full_name),
      mobile_number = v_mobile,
      preferred_language = p_preferred_language,
      city = trim(p_city),
      registration_status = 'COMPLETED'
  where id = v_user_id;

  insert into public.user_roles (user_id, role)
  values (v_user_id, p_requested_role);

  if p_requested_role = 'OWNER' then
    insert into public.owner_profiles (user_id) values (v_user_id);
  else
    insert into public.tenant_profiles (user_id, referral_code)
    values (v_user_id, 'TEN-' || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 12)));
  end if;

  insert into public.user_consents (user_id, terms_version, privacy_version)
  values (v_user_id, trim(p_terms_version), trim(p_privacy_version));

  insert into public.auth_audit_logs (actor_user_id, target_user_id, action, details)
  values (v_user_id, v_user_id, 'REGISTRATION_COMPLETED',
    jsonb_build_object('role', p_requested_role));

  return public.get_my_account_context();
end;
$$;

create or replace function public.create_admin_invitation(
  p_email text,
  p_permissions text[],
  p_token_hash text,
  p_expires_at timestamptz
)
returns uuid
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_invitation_id uuid;
begin
  if not public.has_super_admin_access() then
    raise exception 'Administrative MFA session required' using errcode = '42501';
  end if;

  if p_email is null
    or p_email !~* '^[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}$'
    or p_token_hash is null
    or p_token_hash !~ '^[0-9a-f]{64}$'
    or p_expires_at is null
    or p_expires_at <= now()
    or p_expires_at > now() + interval '48 hours'
    or cardinality(coalesce(p_permissions, '{}'::text[])) = 0
    or array_position(coalesce(p_permissions, '{}'::text[]), null) is not null
    or not (coalesce(p_permissions, '{}'::text[]) <@ array[
      'properties:read', 'properties:review', 'users:read',
      'users:suspend', 'support:manage', 'audit:read'
    ]::text[]) then
    raise exception 'Invalid invitation details' using errcode = '22023';
  end if;

  update public.admin_invitations
  set revoked_at = now()
  where lower(intended_email) = lower(trim(p_email))
    and consumed_at is null and revoked_at is null and expires_at <= now();

  insert into public.admin_invitations (
    intended_email, invited_by, permissions, token_hash, expires_at
  )
  values (
    lower(trim(p_email)), auth.uid(), coalesce(p_permissions, '{}'::text[]),
    p_token_hash, p_expires_at
  )
  returning id into v_invitation_id;

  insert into public.auth_audit_logs (actor_user_id, action, details)
  values (auth.uid(), 'ADMIN_INVITATION_CREATED',
    jsonb_build_object('invitation_id', v_invitation_id, 'email', lower(trim(p_email))));

  return v_invitation_id;
end;
$$;

create or replace function public.revoke_admin_invitation(p_invitation_id uuid)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
begin
  if not public.has_super_admin_access() then
    raise exception 'Administrative MFA session required' using errcode = '42501';
  end if;

  update public.admin_invitations
  set revoked_at = now()
  where id = p_invitation_id and consumed_at is null and revoked_at is null;

  if not found then
    raise exception 'Invitation is not available' using errcode = 'P0002';
  end if;

  insert into public.auth_audit_logs (actor_user_id, action, details)
  values (auth.uid(), 'ADMIN_INVITATION_REVOKED',
    jsonb_build_object('invitation_id', p_invitation_id));
end;
$$;

create or replace function public.accept_admin_invitation(
  p_token_hash text,
  p_full_name text,
  p_terms_version text,
  p_privacy_version text
)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_user_id uuid := auth.uid();
  v_email text;
  v_invitation public.admin_invitations%rowtype;
  v_profile_status text;
begin
  if v_user_id is null then
    raise exception 'Authentication required' using errcode = '28000';
  end if;

  select lower(u.email), p.registration_status
  into v_email, v_profile_status
  from auth.users u
  join public.profiles p on p.id = u.id
  where u.id = v_user_id and u.email_confirmed_at is not null
  for update of u, p;

  if not found then
    raise exception 'Verified email is required' using errcode = '42501';
  end if;

  select *
  into v_invitation
  from public.admin_invitations i
  where i.token_hash = p_token_hash
    and i.consumed_at is null and i.revoked_at is null and i.expires_at > now()
  for update;

  if not found or v_invitation.intended_email <> v_email then
    raise exception 'Invitation is invalid or expired' using errcode = '42501';
  end if;

  if exists (select 1 from public.user_roles where user_id = v_user_id) then
    raise exception 'Account already has an assigned role' using errcode = '23505';
  end if;

  if length(trim(coalesce(p_full_name, ''))) not between 2 and 120
    or length(trim(coalesce(p_terms_version, ''))) = 0
    or length(trim(coalesce(p_privacy_version, ''))) = 0 then
    raise exception 'Required invitation details are missing' using errcode = '22023';
  end if;

  if v_profile_status = 'COMPLETED' then
    raise exception 'Account registration is already complete' using errcode = '23505';
  end if;

  update public.profiles
  set full_name = trim(p_full_name), registration_status = 'COMPLETED'
  where id = v_user_id;

  insert into public.user_roles (user_id, role, assigned_by)
  values (v_user_id, 'SUPER_ADMIN', v_invitation.invited_by);

  insert into public.admin_profiles (user_id, invited_by, permissions)
  values (v_user_id, v_invitation.invited_by, v_invitation.permissions);

  insert into public.user_consents (user_id, terms_version, privacy_version)
  values (v_user_id, trim(p_terms_version), trim(p_privacy_version));

  update public.admin_invitations
  set consumed_at = now()
  where id = v_invitation.id;

  insert into public.auth_audit_logs (actor_user_id, target_user_id, action, details)
  values (v_user_id, v_user_id, 'ADMIN_INVITATION_ACCEPTED',
    jsonb_build_object('invitation_id', v_invitation.id));

  return public.get_my_account_context();
end;
$$;

create or replace function public.set_account_status(
  p_user_id uuid,
  p_account_status text,
  p_reason text
)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
begin
  if not public.has_admin_permission('users:suspend') then
    raise exception 'Administrative MFA session required' using errcode = '42501';
  end if;
  if p_user_id is null
    or p_account_status is null
    or p_account_status not in ('ACTIVE', 'SUSPENDED', 'DEACTIVATED')
    or (p_account_status <> 'ACTIVE' and length(trim(coalesce(p_reason, ''))) < 5) then
    raise exception 'Invalid account status or reason' using errcode = '22023';
  end if;

  update public.profiles
  set account_status = p_account_status
  where id = p_user_id;

  if not found then
    raise exception 'Account was not found' using errcode = 'P0002';
  end if;

  insert into public.auth_audit_logs (actor_user_id, target_user_id, action, details)
  values (auth.uid(), p_user_id, 'ACCOUNT_STATUS_CHANGED',
    jsonb_build_object('status', p_account_status, 'reason', trim(coalesce(p_reason, ''))));
end;
$$;

alter table public.profiles enable row level security;
alter table public.user_roles enable row level security;
alter table public.owner_profiles enable row level security;
alter table public.tenant_profiles enable row level security;
alter table public.admin_profiles enable row level security;
alter table public.user_consents enable row level security;
alter table public.referral_attributions enable row level security;
alter table public.auth_audit_logs enable row level security;
alter table public.admin_invitations enable row level security;

revoke all on public.profiles, public.user_roles, public.owner_profiles,
  public.tenant_profiles, public.admin_profiles, public.user_consents,
  public.referral_attributions, public.auth_audit_logs, public.admin_invitations
  from anon, authenticated;

grant select on public.profiles, public.user_roles, public.owner_profiles,
  public.tenant_profiles, public.admin_profiles, public.user_consents,
  public.referral_attributions, public.auth_audit_logs, public.admin_invitations
  to authenticated;

grant update (full_name, mobile_number, preferred_language, city, avatar_url)
  on public.profiles to authenticated;

create policy profiles_select_self_or_admin
  on public.profiles for select to authenticated
  using (id = auth.uid() or public.has_admin_permission('users:read'));

create policy profiles_update_self
  on public.profiles for update to authenticated
  using (id = auth.uid() and account_status = 'ACTIVE')
  with check (id = auth.uid() and account_status = 'ACTIVE');

create policy user_roles_select_self_or_admin
  on public.user_roles for select to authenticated
  using (user_id = auth.uid() or public.has_admin_permission('users:read'));

create policy owner_profiles_select_self_or_admin
  on public.owner_profiles for select to authenticated
  using (user_id = auth.uid() or public.has_admin_permission('users:read')
    or public.has_admin_permission('properties:read'));

create policy tenant_profiles_select_self_or_admin
  on public.tenant_profiles for select to authenticated
  using (user_id = auth.uid() or public.has_admin_permission('users:read'));

create policy admin_profiles_select_self_or_admin
  on public.admin_profiles for select to authenticated
  using (user_id = auth.uid() or public.has_admin_permission('users:read'));

create policy user_consents_select_self_or_admin
  on public.user_consents for select to authenticated
  using (user_id = auth.uid() or public.has_admin_permission('users:read'));

create policy referral_attributions_select_participant
  on public.referral_attributions for select to authenticated
  using (referred_user_id = auth.uid() or referrer_user_id = auth.uid());

create policy auth_audit_logs_select_admin
  on public.auth_audit_logs for select to authenticated
  using (public.has_admin_permission('audit:read'));

create policy admin_invitations_select_admin
  on public.admin_invitations for select to authenticated
  using (public.has_super_admin_access());

revoke all on function public.touch_updated_at() from public, anon, authenticated;
revoke all on function public.create_incomplete_profile() from public, anon, authenticated;
revoke all on function public.has_auth_role(text) from public, anon;
revoke all on function public.has_admin_access() from public, anon;
revoke all on function public.has_super_admin_access() from public, anon;
revoke all on function public.has_admin_permission(text) from public, anon;
revoke all on function public.get_my_account_context() from public, anon;
revoke all on function public.complete_registration(text, text, text, text, text, text, text, text)
  from public, anon;
revoke all on function public.create_admin_invitation(text, text[], text, timestamptz)
  from public, anon;
revoke all on function public.revoke_admin_invitation(uuid) from public, anon;
revoke all on function public.accept_admin_invitation(text, text, text, text)
  from public, anon;
revoke all on function public.set_account_status(uuid, text, text) from public, anon;

grant execute on function public.has_auth_role(text) to authenticated;
grant execute on function public.has_admin_access() to authenticated;
grant execute on function public.has_super_admin_access() to authenticated;
grant execute on function public.has_admin_permission(text) to authenticated;
grant execute on function public.get_my_account_context() to authenticated;
grant execute on function public.complete_registration(text, text, text, text, text, text, text, text)
  to authenticated;
grant execute on function public.create_admin_invitation(text, text[], text, timestamptz)
  to authenticated;
grant execute on function public.revoke_admin_invitation(uuid) to authenticated;
grant execute on function public.accept_admin_invitation(text, text, text, text)
  to authenticated;
grant execute on function public.set_account_status(uuid, text, text) to authenticated;

commit;
