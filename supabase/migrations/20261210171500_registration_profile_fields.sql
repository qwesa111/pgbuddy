begin;

alter table public.profiles
  add column if not exists gender text;

do $$
begin
  if not exists (
    select 1
    from pg_constraint
    where conrelid = 'public.profiles'::regclass
      and conname = 'profiles_gender_allowed'
  ) then
    alter table public.profiles
      add constraint profiles_gender_allowed
      check (gender is null or gender in ('MALE', 'FEMALE', 'OTHER', 'PREFER_NOT_TO_SAY'));
  end if;
end;
$$;

create table if not exists public.user_referral_codes (
  user_id uuid primary key references auth.users (id) on delete cascade,
  referral_code text not null unique,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create unique index if not exists user_referral_codes_upper_code_idx
  on public.user_referral_codes (upper(referral_code));

drop trigger if exists user_referral_codes_touch_updated_at on public.user_referral_codes;
create trigger user_referral_codes_touch_updated_at
before update on public.user_referral_codes
for each row execute function public.touch_updated_at();

insert into public.user_referral_codes (user_id, referral_code, created_at, updated_at)
select tp.user_id, upper(trim(tp.referral_code)), tp.created_at, tp.updated_at
from public.tenant_profiles tp
on conflict do nothing;

do $$
declare
  v_user record;
  v_code text;
  v_attempt integer;
begin
  for v_user in
    select ur.user_id, ur.role
    from public.user_roles ur
    where ur.role in ('OWNER', 'TENANT')
      and not exists (
        select 1
        from public.user_referral_codes rc
        where rc.user_id = ur.user_id
      )
  loop
    v_code := null;
    for v_attempt in 1..10 loop
      v_code := (case when v_user.role = 'OWNER' then 'OWN-' else 'TEN-' end)
        || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 12));
      insert into public.user_referral_codes (user_id, referral_code)
      values (v_user.user_id, v_code)
      on conflict do nothing;
      if found then
        exit;
      end if;
      v_code := null;
    end loop;

    if v_code is null then
      raise exception 'Could not generate a unique referral code for user %', v_user.user_id;
    end if;
  end loop;
end;
$$;

alter table public.user_referral_codes enable row level security;
revoke all on public.user_referral_codes from anon, authenticated;
grant select on public.user_referral_codes to authenticated;

drop policy if exists user_referral_codes_select_self on public.user_referral_codes;
create policy user_referral_codes_select_self
  on public.user_referral_codes for select to authenticated
  using (user_id = auth.uid());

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
    'gender', p.gender,
    'preferred_language', p.preferred_language,
    'city', p.city,
    'registration_status', p.registration_status,
    'account_status', p.account_status,
    'password_set', nullif(u.encrypted_password, '') is not null,
    'created_at', p.created_at,
    'role', ur.role,
    'owner_approval_status', op.approval_status,
    'admin_permissions', coalesce(ap.permissions, '{}'::text[]),
    'is_super_admin', coalesce(ap.is_super_admin, false),
    'referral_code', rc.referral_code,
    'aal', auth.jwt() ->> 'aal'
  )
  from auth.users u
  left join public.profiles p on p.id = u.id
  left join public.user_roles ur on ur.user_id = u.id
  left join public.owner_profiles op on op.user_id = u.id
  left join public.admin_profiles ap on ap.user_id = u.id
  left join public.user_referral_codes rc on rc.user_id = u.id
  where u.id = auth.uid();
$$;

drop function if exists public.complete_registration(
  text, text, text, text, text, text, text, text
);

create function public.complete_registration(
  p_requested_role text,
  p_full_name text,
  p_mobile_number text,
  p_gender text,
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
  v_password_set boolean;
  v_status text;
  v_account_status text;
  v_role text;
  v_mobile text;
  v_referrer_id uuid;
  v_referrer_code text;
  v_own_code text;
  v_attempt integer;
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

  if p_gender is not null
    and p_gender not in ('MALE', 'FEMALE', 'OTHER', 'PREFER_NOT_TO_SAY') then
    raise exception 'Unsupported gender value' using errcode = '22023';
  end if;

  if p_preferred_language is null or p_preferred_language not in ('en', 'te', 'hi') then
    raise exception 'Unsupported language' using errcode = '22023';
  end if;

  if p_requested_role = 'OWNER'
    and length(trim(coalesce(p_city, ''))) not between 2 and 100 then
    raise exception 'City is required for Owners' using errcode = '22023';
  end if;

  if p_city is not null and length(trim(p_city)) not between 2 and 100 then
    raise exception 'City must contain between 2 and 100 characters' using errcode = '22023';
  end if;

  if length(trim(coalesce(p_terms_version, ''))) = 0
    or length(trim(coalesce(p_privacy_version, ''))) = 0 then
    raise exception 'Consent versions are required' using errcode = '22023';
  end if;

  select u.email_confirmed_at is not null,
    nullif(u.encrypted_password, '') is not null
  into v_email_confirmed, v_password_set
  from auth.users u
  where u.id = v_user_id
  for update;

  if not found or not v_email_confirmed then
    raise exception 'Verified email is required' using errcode = '42501';
  end if;

  select p.registration_status, p.account_status
  into v_status, v_account_status
  from public.profiles p
  where p.id = v_user_id
  for update;

  if not found then
    raise exception 'Registration profile is unavailable' using errcode = 'P0002';
  end if;

  if v_account_status <> 'ACTIVE' then
    raise exception 'Account is not active' using errcode = '42501';
  end if;

  select ur.role into v_role
  from public.user_roles ur
  where ur.user_id = v_user_id
  for update;

  if v_status = 'COMPLETED' then
    if v_role <> p_requested_role then
      raise exception 'Account is already registered with another role' using errcode = '23505';
    end if;
    return public.get_my_account_context();
  end if;

  if v_role is not null and v_role <> p_requested_role then
    raise exception 'Existing account role cannot be changed' using errcode = '23505';
  end if;

  if not v_password_set then
    raise exception 'Password setup is required before registration completion' using errcode = '42501';
  end if;

  v_mobile := regexp_replace(trim(coalesce(p_mobile_number, '')), '[[:space:]()-]', '', 'g');
  if v_mobile ~ '^[6-9][0-9]{9}$' then
    v_mobile := '+91' || v_mobile;
  elsif v_mobile !~ '^\+91[6-9][0-9]{9}$' then
    raise exception 'Valid Indian mobile number is required' using errcode = '22023';
  end if;

  if nullif(trim(coalesce(p_referral_code, '')), '') is not null then
    select rc.user_id, rc.referral_code
    into v_referrer_id, v_referrer_code
    from public.user_referral_codes rc
    where rc.is_active
      and upper(rc.referral_code) = upper(trim(p_referral_code))
    for update;

    if not found or v_referrer_id = v_user_id then
      raise exception 'Referral code is invalid' using errcode = '22023';
    end if;
  end if;

  update public.profiles
  set full_name = trim(p_full_name),
      mobile_number = v_mobile,
      gender = p_gender,
      preferred_language = p_preferred_language,
      city = nullif(trim(coalesce(p_city, '')), '')
  where id = v_user_id;

  if v_role is null then
    insert into public.user_roles (user_id, role)
    values (v_user_id, p_requested_role);
  end if;

  if p_requested_role = 'OWNER' then
    insert into public.owner_profiles (user_id)
    values (v_user_id)
    on conflict (user_id) do nothing;
  end if;

  select rc.referral_code
  into v_own_code
  from public.user_referral_codes rc
  where rc.user_id = v_user_id
  for update;

  if not found then
    for v_attempt in 1..10 loop
      v_own_code := (case when p_requested_role = 'OWNER' then 'OWN-' else 'TEN-' end)
        || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 12));
      insert into public.user_referral_codes (user_id, referral_code)
      values (v_user_id, v_own_code)
      on conflict do nothing;
      if found then
        exit;
      end if;
      v_own_code := null;
    end loop;

    if v_own_code is null then
      raise exception 'Could not generate a unique referral code' using errcode = '23505';
    end if;
  end if;

  if p_requested_role = 'TENANT' then
    insert into public.tenant_profiles (user_id, referral_code)
    values (v_user_id, v_own_code)
    on conflict (user_id) do nothing;
  end if;

  if v_referrer_id is not null then
    insert into public.referral_attributions (referred_user_id, referrer_user_id, referral_code)
    values (v_user_id, v_referrer_id, v_referrer_code)
    on conflict (referred_user_id) do nothing;
  end if;

  insert into public.user_consents (user_id, terms_version, privacy_version)
  values (v_user_id, trim(p_terms_version), trim(p_privacy_version))
  on conflict (user_id, terms_version, privacy_version) do nothing;

  insert into public.auth_audit_logs (actor_user_id, target_user_id, action, details)
  values (v_user_id, v_user_id, 'REGISTRATION_COMPLETED',
    jsonb_build_object('role', p_requested_role));

  update public.profiles
  set registration_status = 'COMPLETED'
  where id = v_user_id;

  return public.get_my_account_context();
end;
$$;

revoke all on function public.get_my_account_context() from public, anon;
grant execute on function public.get_my_account_context() to authenticated;

revoke all on function public.complete_registration(text, text, text, text, text, text, text, text, text)
  from public, anon;
grant execute on function public.complete_registration(text, text, text, text, text, text, text, text, text)
  to authenticated;

commit;
