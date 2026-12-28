begin;

alter table public.referral_attributions
  add column if not exists id uuid,
  add column if not exists referrer_role text,
  add column if not exists referred_role text,
  add column if not exists registration_completed_at timestamptz,
  add column if not exists status text,
  add column if not exists registration_source text,
  add column if not exists updated_at timestamptz;

update public.referral_attributions
set id = gen_random_uuid()
where id is null;

alter table public.referral_attributions
  alter column id set default gen_random_uuid(),
  alter column id set not null,
  alter column status set default 'PENDING',
  alter column registration_source set default 'WEB',
  alter column updated_at set default now();

update public.referral_attributions ra
set status = case
      when ra.status = 'COMPLETED' then 'COMPLETED'
      when p.registration_status = 'COMPLETED' then 'COMPLETED'
      else 'PENDING'
    end,
    registration_completed_at = case
      when ra.status = 'COMPLETED' then ra.registration_completed_at
      when p.registration_status = 'COMPLETED' then coalesce(ra.registration_completed_at, p.updated_at, ra.created_at)
      else ra.registration_completed_at
    end,
    referrer_role = (
      select ur.role
      from public.user_roles ur
      where ur.user_id = ra.referrer_user_id
    ),
    referred_role = (
      select ur.role
      from public.user_roles ur
      where ur.user_id = ra.referred_user_id
    ),
    registration_source = coalesce(ra.registration_source, 'WEB'),
    updated_at = coalesce(ra.updated_at, ra.created_at)
from public.profiles p
where p.id = ra.referred_user_id
  and ra.status is null;

update public.referral_attributions
set status = coalesce(status, 'PENDING'),
    registration_source = coalesce(registration_source, 'WEB'),
    updated_at = coalesce(updated_at, created_at);

update public.referral_attributions ra
set status = 'COMPLETED',
    registration_completed_at = coalesce(ra.registration_completed_at, p.updated_at, ra.created_at),
    updated_at = coalesce(p.updated_at, now())
from public.profiles p
where p.id = ra.referred_user_id
  and p.registration_status = 'COMPLETED'
  and ra.status = 'PENDING';

alter table public.referral_attributions
  alter column status set not null,
  alter column updated_at set not null;

do $$
begin
  if not exists (
    select 1
    from pg_constraint
    where conname = 'referral_attributions_id_key'
      and conrelid = 'public.referral_attributions'::regclass
  ) then
    alter table public.referral_attributions
      add constraint referral_attributions_id_key unique (id);
  end if;
end;
$$;

create or replace function public.complete_registration(
  p_requested_role text,
  p_full_name text,
  p_mobile_number text,
  p_gender text default null,
  p_preferred_language text default 'en',
  p_city text default null,
  p_referral_code text default null,
  p_terms_version text default '1.0',
  p_privacy_version text default '1.0'
)
returns public.profiles
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_user_id uuid := auth.uid();
  v_email_confirmed timestamptz;
  v_password_hash text;
  v_auth_email text;
  v_google_identity_verified boolean;
  v_profile public.profiles;
  v_existing_role text;
  v_requested_role text;
  v_mobile text;
  v_generated_code text;
  v_referrer uuid;
  v_attempt integer;
  v_submitted_referral_code text;
  v_alias_code text;
begin
  if v_user_id is null then
    raise exception 'AUTH_REQUIRED';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtext(v_user_id::text));

  select u.email_confirmed_at, u.encrypted_password, u.email
  into v_email_confirmed, v_password_hash, v_auth_email
  from auth.users u
  where u.id = v_user_id;

  if v_email_confirmed is null then
    raise exception 'EMAIL_NOT_VERIFIED';
  end if;

  select exists (
    select 1
    from auth.identities i
    where i.user_id = v_user_id
      and i.provider = 'google'
      and lower(i.identity_data ->> 'email') = lower(v_auth_email)
      and lower(coalesce(i.identity_data ->> 'email_verified', 'false')) = 'true'
  )
  into v_google_identity_verified;

  if (v_password_hash is null or btrim(v_password_hash) = '')
     and not coalesce(v_google_identity_verified, false) then
    raise exception 'PASSWORD_NOT_CONFIGURED';
  end if;

  v_requested_role := upper(btrim(coalesce(p_requested_role, '')));
  if v_requested_role not in ('OWNER', 'TENANT') then
    raise exception 'INVALID_ROLE';
  end if;

  select p.*
  into v_profile
  from public.profiles p
  where p.id = v_user_id
  for update;

  select r.role
  into v_existing_role
  from public.user_roles r
  where r.user_id = v_user_id
  for update;

  if v_profile.id is not null
     and v_profile.registration_status = 'COMPLETED' then
    if v_profile.account_status <> 'ACTIVE' then
      raise exception 'ACCOUNT_NOT_ACTIVE';
    end if;
    if v_existing_role is null then
      raise exception 'ROLE_MISSING';
    end if;
    if v_existing_role = 'SUPER_ADMIN' then
      raise exception 'ADMIN_ROLE_PROTECTED';
    end if;
    if v_existing_role <> v_requested_role then
      raise exception 'ROLE_ALREADY_ASSIGNED';
    end if;
    return v_profile;
  end if;

  if v_existing_role is not null then
    if v_existing_role = 'SUPER_ADMIN' then
      raise exception 'ADMIN_ROLE_PROTECTED';
    end if;
    if v_existing_role <> v_requested_role then
      raise exception 'ROLE_ALREADY_ASSIGNED';
    end if;
  end if;

  if v_profile.id is not null
     and v_profile.account_status in ('SUSPENDED', 'DEACTIVATED') then
    raise exception 'ACCOUNT_NOT_ACTIVE';
  end if;

  if char_length(btrim(coalesce(p_full_name, ''))) not between 2 and 100 then
    raise exception 'INVALID_FULL_NAME';
  end if;
  if p_preferred_language not in ('en', 'te', 'hi') then
    raise exception 'INVALID_LANGUAGE';
  end if;
  if p_terms_version <> '1.0' or p_privacy_version <> '1.0' then
    raise exception 'CONSENT_VERSION_UNSUPPORTED';
  end if;
  if p_gender is not null
     and upper(btrim(p_gender)) not in ('MALE', 'FEMALE', 'NON_BINARY', 'OTHER', 'PREFER_NOT_TO_SAY') then
    raise exception 'INVALID_GENDER';
  end if;

  v_mobile := regexp_replace(btrim(coalesce(p_mobile_number, '')), '[^0-9]', '', 'g');
  if v_mobile ~ '^91[6-9][0-9]{9}$' then
    v_mobile := '+' || v_mobile;
  elsif v_mobile ~ '^[6-9][0-9]{9}$' then
    v_mobile := '+91' || v_mobile;
  else
    raise exception 'INVALID_MOBILE';
  end if;

  if v_requested_role = 'OWNER' then
    if p_city is null or char_length(btrim(p_city)) not between 2 and 100 then
      raise exception 'CITY_REQUIRED_FOR_OWNER';
    end if;
  elsif p_city is not null and char_length(btrim(p_city)) not between 2 and 100 then
    raise exception 'INVALID_CITY';
  end if;

  insert into public.profiles (
    id, full_name, mobile_number, gender, city, preferred_language,
    registration_status, account_status, created_at, updated_at
  ) values (
    v_user_id,
    btrim(p_full_name),
    v_mobile,
    case when p_gender is null then null else upper(btrim(p_gender)) end,
    case when p_city is null then null else btrim(p_city) end,
    p_preferred_language,
    'COMPLETED',
    'ACTIVE',
    now(),
    now()
  )
  on conflict (id) do update set
    full_name = excluded.full_name,
    mobile_number = excluded.mobile_number,
    gender = excluded.gender,
    city = excluded.city,
    preferred_language = excluded.preferred_language,
    registration_status = 'COMPLETED',
    account_status = 'ACTIVE',
    updated_at = now();

  if v_existing_role is null then
    insert into public.user_roles(user_id, role, created_at)
    values (v_user_id, v_requested_role, now());
  end if;

  if v_requested_role = 'OWNER' then
    insert into public.owner_profiles(user_id, created_at, updated_at)
    values (v_user_id, now(), now())
    on conflict (user_id) do nothing;
  else
    insert into public.tenant_profiles(user_id, created_at, updated_at)
    values (v_user_id, now(), now())
    on conflict (user_id) do nothing;
  end if;

  insert into public.user_consents(
    user_id, terms_version, privacy_version, accepted_at
  ) values (
    v_user_id, '1.0', '1.0', now()
  )
  on conflict (user_id, terms_version, privacy_version) do nothing;

  if not exists (
    select 1
    from public.user_referral_codes
    where user_id = v_user_id
  ) then
    v_attempt := 0;
    loop
      v_attempt := v_attempt + 1;
      v_generated_code := public.generate_referral_code(v_requested_role);
      begin
        insert into public.user_referral_codes(
          user_id, referral_code, is_active, created_at, updated_at
        ) values (
          v_user_id, v_generated_code, true, now(), now()
        );
        exit;
      exception
        when unique_violation then
          if v_attempt >= 20 then
            raise exception 'REFERRAL_CODE_GENERATION_FAILED';
          end if;
      end;
    end loop;
  end if;

  v_submitted_referral_code := upper(btrim(coalesce(p_referral_code, '')));
  if v_submitted_referral_code <> '' then
    select alias.current_code
    into v_alias_code
    from public.referral_code_aliases alias
    where upper(alias.old_code) = v_submitted_referral_code;

    if v_alias_code is not null then
      v_submitted_referral_code := upper(v_alias_code);
    end if;

    select urc.user_id
    into v_referrer
    from public.user_referral_codes urc
    join public.profiles rp on rp.id = urc.user_id
    join public.user_roles rr on rr.user_id = urc.user_id
    where urc.referral_code = v_submitted_referral_code
      and urc.is_active = true
      and rp.registration_status = 'COMPLETED'
      and rp.account_status = 'ACTIVE'
      and rr.role in ('OWNER', 'TENANT');

    if v_referrer is not null
       and v_referrer <> v_user_id then
      insert into public.referral_attributions(
        referred_user_id, referrer_user_id, referral_code,
        status, referred_role, referrer_role, created_at, updated_at
      ) values (
        v_user_id, v_referrer, upper(btrim(coalesce(p_referral_code, ''))),
        'COMPLETED', v_requested_role,
        (select ur.role from public.user_roles ur where ur.user_id = v_referrer),
        now(), now()
      )
      on conflict (referred_user_id) do nothing;
    end if;
  end if;

  select p.*
  into v_profile
  from public.profiles p
  where p.id = v_user_id;
  return v_profile;
end;
$$;

create table if not exists public.referral_code_aliases (
  old_code text primary key,
  current_code text not null,
  created_at timestamptz not null default now()
);

alter table public.referral_code_aliases
  drop constraint if exists referral_code_aliases_current_code_fkey;
alter table public.referral_code_aliases
  add constraint referral_code_aliases_current_code_fkey
  foreign key (current_code)
  references public.user_referral_codes(referral_code)
  on update cascade
  on delete cascade;

alter table public.referral_code_aliases enable row level security;
revoke all on table public.referral_code_aliases from anon, authenticated;

alter table public.user_referral_codes enable row level security;
alter table public.referral_attributions enable row level security;

revoke insert, update, delete on table public.user_referral_codes from anon, authenticated;
revoke insert, update, delete on table public.referral_attributions from anon, authenticated;

create or replace function public.admin_referral_summary_v1()
returns jsonb
language plpgsql
security definer
stable
set search_path = pg_catalog, public, auth
as $$
declare
  v_admin uuid := auth.uid();
begin
  if v_admin is null
    or coalesce(auth.jwt() ->> 'aal', '') <> 'aal2'
    or not exists (
      select 1
      from public.user_roles r
      join public.profiles p on p.id = r.user_id
      where r.user_id = v_admin
        and r.role = 'SUPER_ADMIN'
        and p.registration_status = 'COMPLETED'
        and p.account_status = 'ACTIVE'
    ) then
    raise exception 'Active AAL2 Super Admin required' using errcode = '42501';
  end if;

  return jsonb_build_object(
    'totalRegisteredUsers',
      (select count(*)::integer
       from public.profiles p
       join public.user_roles r on r.user_id = p.id
       where r.role in ('OWNER', 'TENANT')
         and p.registration_status = 'COMPLETED'),
    'totalReferralCodes',
      (select count(*)::integer
       from public.user_referral_codes urc
       join public.user_roles r on r.user_id = urc.user_id
       join public.profiles p on p.id = urc.user_id
       where r.role in ('OWNER', 'TENANT')
         and p.registration_status = 'COMPLETED'),
    'totalAttributedReferrals',
      (select count(*)::integer from public.referral_attributions),
    'successfulRegistrations',
      (select count(*)::integer from public.referral_attributions where status = 'COMPLETED'),
    'pendingRegistrations',
      (select count(*)::integer from public.referral_attributions where status = 'PENDING'),
    'activeReferrers',
      (select count(distinct referrer_user_id)::integer from public.referral_attributions),
    'successfulTenantReferrals',
      (select count(*)::integer from public.referral_attributions
       where status = 'COMPLETED' and referred_role = 'TENANT'),
    'successfulOwnerReferrals',
      (select count(*)::integer from public.referral_attributions
       where status = 'COMPLETED' and referred_role = 'OWNER')
  );
end;
$$;

create or replace function public.admin_referral_users_v1(
  p_limit integer default 25,
  p_offset integer default 0,
  p_search text default null,
  p_role text default null,
  p_account_status text default null,
  p_activity text default null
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
    or coalesce(auth.jwt() ->> 'aal', '') <> 'aal2'
    or not exists (
      select 1
      from public.user_roles r
      join public.profiles p on p.id = r.user_id
      where r.user_id = v_admin
        and r.role = 'SUPER_ADMIN'
        and p.registration_status = 'COMPLETED'
        and p.account_status = 'ACTIVE'
    ) then
    raise exception 'Active AAL2 Super Admin required' using errcode = '42501';
  end if;

  if p_limit is null or p_limit not between 1 and 100
    or p_offset is null or p_offset < 0 then
    raise exception 'Invalid pagination' using errcode = '22023';
  end if;

  with base as (
    select
      p.id,
      p.full_name,
      p.mobile_number,
      u.email,
      ur.role,
      p.registration_status,
      p.account_status,
      p.created_at,
      urc.referral_code,
      (select count(*)::integer
       from public.referral_attributions ra
       where ra.referrer_user_id = p.id) as total_referrals,
      (select count(*)::integer
       from public.referral_attributions ra
       where ra.referrer_user_id = p.id
         and ra.status = 'COMPLETED') as successful_referrals,
      (select count(*)::integer
       from public.referral_attributions ra
       where ra.referrer_user_id = p.id
         and ra.status = 'PENDING') as pending_referrals,
      (select count(*)::integer
       from public.referral_attributions ra
       where ra.referrer_user_id = p.id
         and ra.referred_role = 'TENANT') as tenant_referrals,
      (select count(*)::integer
       from public.referral_attributions ra
       where ra.referrer_user_id = p.id
         and ra.referred_role = 'OWNER') as owner_referrals
    from public.profiles p
    join public.user_roles ur on ur.user_id = p.id
    join auth.users u on u.id = p.id
    left join public.user_referral_codes urc on urc.user_id = p.id
    where ur.role in ('OWNER', 'TENANT')
      and p.registration_status = 'COMPLETED'
      and (p_role is null or p_role = 'ALL' or ur.role = p_role)
      and (p_account_status is null or p_account_status = 'ALL'
           or p.account_status = p_account_status)
  ), filtered as (
    select *
    from base b
    where (
      p_search is null
      or b.full_name ilike '%' || left(btrim(p_search), 160) || '%'
      or b.mobile_number ilike '%' || left(btrim(p_search), 160) || '%'
      or b.email ilike '%' || left(btrim(p_search), 160) || '%'
      or b.referral_code ilike '%' || upper(left(btrim(p_search), 8)) || '%'
    )
      and (
        p_activity is null
        or p_activity = 'ALL'
        or (p_activity = 'WITH_REFERRALS' and b.total_referrals > 0)
        or (p_activity = 'WITHOUT_REFERRALS' and b.total_referrals = 0)
      )
  )
  select jsonb_build_object(
    'items', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', f.id,
        'fullName', f.full_name,
        'mobileNumber', f.mobile_number,
        'email', f.email,
        'role', f.role,
        'referralCode', f.referral_code,
        'totalReferrals', f.total_referrals,
        'successfulReferrals', f.successful_referrals,
        'pendingReferrals', f.pending_referrals,
        'tenantReferrals', f.tenant_referrals,
        'ownerReferrals', f.owner_referrals,
        'registeredAt', f.created_at,
        'accountStatus', f.account_status,
        'registrationStatus', f.registration_status
      ) order by f.created_at desc, f.id)
      from (
        select *
        from filtered
        order by created_at desc, id
        limit p_limit offset p_offset
      ) f
    ), '[]'::jsonb),
    'totalCount', (select count(*)::integer from filtered)
  ) into v_result;
  return v_result;
end;
$$;

create or replace function public.admin_referral_user_details_v1(p_user_id uuid)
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
    or coalesce(auth.jwt() ->> 'aal', '') <> 'aal2'
    or not exists (
      select 1
      from public.user_roles r
      join public.profiles p on p.id = r.user_id
      where r.user_id = v_admin
        and r.role = 'SUPER_ADMIN'
        and p.registration_status = 'COMPLETED'
        and p.account_status = 'ACTIVE'
    ) then
    raise exception 'Active AAL2 Super Admin required' using errcode = '42501';
  end if;

  if p_user_id is null then
    raise exception 'Invalid user id' using errcode = '22023';
  end if;

  select jsonb_build_object(
    'referrer', (
      select jsonb_build_object(
        'id', p.id,
        'fullName', p.full_name,
        'mobileNumber', p.mobile_number,
        'email', u.email,
        'role', ur.role,
        'referralCode', urc.referral_code,
        'registeredAt', p.created_at,
        'accountStatus', p.account_status,
        'registrationStatus', p.registration_status
      )
      from public.profiles p
      join public.user_roles ur on ur.user_id = p.id
      join auth.users u on u.id = p.id
      left join public.user_referral_codes urc on urc.user_id = p.id
      where p.id = p_user_id
    ),
    'referredBy', (
      select jsonb_build_object(
        'id', rp.id,
        'fullName', rp.full_name,
        'mobileNumber', rp.mobile_number,
        'email', ru.email,
        'role', rr.role,
        'referralCode', ra.referral_code
      )
      from public.referral_attributions ra
      join public.profiles rp on rp.id = ra.referrer_user_id
      join public.user_roles rr on rr.user_id = rp.id
      join auth.users ru on ru.id = rp.id
      where ra.referred_user_id = p_user_id
    ),
    'summary', jsonb_build_object(
      'totalReferrals', (select count(*)::integer from public.referral_attributions where referrer_user_id = p_user_id),
      'successfulReferrals', (select count(*)::integer from public.referral_attributions where referrer_user_id = p_user_id and status = 'COMPLETED'),
      'pendingReferrals', (select count(*)::integer from public.referral_attributions where referrer_user_id = p_user_id and status = 'PENDING'),
      'tenantReferrals', (select count(*)::integer from public.referral_attributions where referrer_user_id = p_user_id and referred_role = 'TENANT'),
      'ownerReferrals', (select count(*)::integer from public.referral_attributions where referrer_user_id = p_user_id and referred_role = 'OWNER')
    ),
    'referredPeople', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', p.id,
        'fullName', p.full_name,
        'mobileNumber', p.mobile_number,
        'email', u.email,
        'role', ra.referred_role,
        'referralCodeUsed', ra.referral_code,
        'registeredAt', p.created_at,
        'attributedAt', ra.created_at,
        'completedAt', ra.registration_completed_at,
        'status', ra.status,
        'accountStatus', p.account_status
      ) order by ra.created_at desc)
      from public.referral_attributions ra
      join public.profiles p on p.id = ra.referred_user_id
      join auth.users u on u.id = p.id
      where ra.referrer_user_id = p_user_id
    ), '[]'::jsonb)
  ) into v_result;
  return v_result;
end;
$$;

create or replace function public.admin_referral_leaderboard_v1(p_limit integer default 25)
returns jsonb
language plpgsql
security definer
stable
set search_path = pg_catalog, public, auth
as $$
declare
  v_admin uuid := auth.uid();
begin
  if v_admin is null
    or coalesce(auth.jwt() ->> 'aal', '') <> 'aal2'
    or not exists (
      select 1
      from public.user_roles r
      join public.profiles p on p.id = r.user_id
      where r.user_id = v_admin
        and r.role = 'SUPER_ADMIN'
        and p.registration_status = 'COMPLETED'
        and p.account_status = 'ACTIVE'
    ) then
    raise exception 'Active AAL2 Super Admin required' using errcode = '42501';
  end if;

  if p_limit is null or p_limit not between 1 and 100 then
    raise exception 'Invalid limit' using errcode = '22023';
  end if;

  return coalesce((
    select jsonb_agg(jsonb_build_object(
      'id', l.id,
      'fullName', l.full_name,
      'role', l.role,
      'referralCode', l.referral_code,
      'total', l.total,
      'successful', l.successful,
      'pending', l.pending,
      'tenantSuccessful', l.tenant_successful,
      'ownerSuccessful', l.owner_successful
    ) order by l.successful desc, l.total desc, l.full_name, l.id)
    from (
      select
        p.id,
        p.full_name,
        ur.role,
        urc.referral_code,
        count(ra.id)::integer as total,
        count(ra.id) filter (where ra.status = 'COMPLETED')::integer as successful,
        count(ra.id) filter (where ra.status = 'PENDING')::integer as pending,
        count(ra.id) filter (where ra.status = 'COMPLETED' and ra.referred_role = 'TENANT')::integer as tenant_successful,
        count(ra.id) filter (where ra.status = 'COMPLETED' and ra.referred_role = 'OWNER')::integer as owner_successful
      from public.referral_attributions ra
      join public.profiles p on p.id = ra.referrer_user_id
      join public.user_roles ur on ur.user_id = p.id
      left join public.user_referral_codes urc on urc.user_id = p.id
      group by p.id, p.full_name, ur.role, urc.referral_code
      order by successful desc, total desc, p.full_name, p.id
      limit p_limit
    ) l
  ), '[]'::jsonb);
end;
$$;

create or replace function public.referral_attribution_completion_trigger_fn()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_profile public.profiles%rowtype;
  v_referrer_role text;
  v_referred_role text;
begin
  if new.referrer_user_id = new.referred_user_id then
    raise exception 'SELF_REFERRAL_NOT_ALLOWED';
  end if;

  if tg_op = 'UPDATE'
    and (
      new.referrer_user_id <> old.referrer_user_id
      or new.referred_user_id <> old.referred_user_id
    ) then
    raise exception 'REFERRAL_ATTRIBUTION_IS_IMMUTABLE';
  end if;

  if tg_op = 'INSERT' and exists (
    select 1
    from public.referral_attributions
    where referrer_user_id = new.referred_user_id
      and referred_user_id = new.referrer_user_id
  ) then
    raise exception 'CIRCULAR_REFERRAL_NOT_ALLOWED';
  end if;

  select p.*
  into v_profile
  from public.profiles p
  where p.id = new.referred_user_id;

  if tg_op = 'INSERT' then
    select ur.role
    into v_referrer_role
    from public.user_roles ur
    where ur.user_id = new.referrer_user_id;

    select ur.role
    into v_referred_role
    from public.user_roles ur
    where ur.user_id = new.referred_user_id;

    new.referrer_role := v_referrer_role;
    new.referred_role := v_referred_role;

    if v_profile.registration_status = 'COMPLETED' then
      new.status := 'COMPLETED';
      new.registration_completed_at := coalesce(v_profile.updated_at, now());
    else
      new.status := 'PENDING';
    end if;
  else
    new.referrer_role := old.referrer_role;
    new.referred_role := old.referred_role;

    if old.status = 'COMPLETED' then
      new.status := 'COMPLETED';
      new.registration_completed_at := old.registration_completed_at;
    elsif v_profile.registration_status = 'COMPLETED' then
      new.status := 'COMPLETED';
      new.registration_completed_at := coalesce(old.registration_completed_at, v_profile.updated_at, now());
    else
      new.status := 'PENDING';
      new.registration_completed_at := null;
    end if;
  end if;
  new.updated_at := now();
  return new;
end;
$$;

drop trigger if exists referral_attribution_completion_trigger on public.referral_attributions;
create trigger referral_attribution_completion_trigger
before insert or update on public.referral_attributions
for each row execute function public.referral_attribution_completion_trigger_fn();

create or replace function public.referral_profile_completion_trigger_fn()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
begin
  if new.registration_status = 'COMPLETED'
    and coalesce(old.registration_status, 'INCOMPLETE') <> 'COMPLETED' then
    update public.referral_attributions ra
    set status = 'COMPLETED',
        registration_completed_at = coalesce(new.updated_at, now()),
        referred_role = coalesce(
          (select ur.role
           from public.user_roles ur
           where ur.user_id = ra.referred_user_id),
          ra.referred_role
        ),
        updated_at = now()
    where ra.referred_user_id = new.id
      and ra.status = 'PENDING';
  end if;
  return new;
end;
$$;

drop trigger if exists referral_profile_completion_trigger on public.profiles;
create trigger referral_profile_completion_trigger
after update of registration_status, updated_at on public.profiles
for each row execute function public.referral_profile_completion_trigger_fn();

alter table public.referral_attributions drop constraint if exists referral_attributions_status_check;
alter table public.referral_attributions add constraint referral_attributions_status_check
  check (status in ('PENDING', 'COMPLETED'));

alter table public.referral_attributions drop constraint if exists referral_attributions_roles_check;
alter table public.referral_attributions add constraint referral_attributions_roles_check
  check (
    (referrer_role is null or referrer_role in ('OWNER', 'TENANT'))
    and (referred_role is null or referred_role in ('OWNER', 'TENANT'))
  );

alter table public.referral_attributions drop constraint if exists referral_attributions_not_self;
alter table public.referral_attributions add constraint referral_attributions_not_self
  check (referred_user_id <> referrer_user_id);

alter table public.user_referral_codes drop constraint if exists user_referral_codes_format_check;

do $$
declare
  r record;
  v_clean text;
  v_prefix text;
  v_digits text;
  v_suffix text;
  v_code text;
  v_old_code text;
  v_attempt integer;
begin
  for r in
    select urc.user_id, urc.referral_code, p.full_name
    from public.user_referral_codes urc
    join public.profiles p on p.id = urc.user_id
    where urc.referral_code !~ '^[A-Z]{3}[0-9]{3}[A-Z]{2}$'
  loop
    v_old_code := r.referral_code;
    v_clean := regexp_replace(upper(coalesce(r.full_name, '')), '[^A-Z]', '', 'g');
    if char_length(v_clean) >= 3 then
      v_prefix := substr(v_clean, 1, 3);
    elsif char_length(v_clean) > 0 then
      v_prefix := rpad(v_clean, 3, 'X');
    else
      v_prefix := 'USR';
    end if;

    v_attempt := 0;
    loop
      v_attempt := v_attempt + 1;
      v_digits := lpad(floor(random() * 1000)::integer::text, 3, '0');
      v_suffix := chr(65 + floor(random() * 26)::integer)
        || chr(65 + floor(random() * 26)::integer);
      v_code := v_prefix || v_digits || v_suffix;
      begin
        update public.user_referral_codes
        set referral_code = v_code,
            updated_at = now()
        where user_id = r.user_id;

        insert into public.referral_code_aliases(old_code, current_code, created_at)
        values (v_old_code, v_code, now())
        on conflict (old_code) do update
        set current_code = excluded.current_code;

        exit;
      exception
        when unique_violation then
          if v_attempt >= 100 then
            raise exception 'REFERRAL_CODE_MIGRATION_FAILED';
          end if;
      end;
    end loop;
  end loop;
end;
$$;

alter table public.user_referral_codes add constraint user_referral_codes_format_check
  check (referral_code ~ '^[A-Z]{3}[0-9]{3}[A-Z]{2}$');

create index if not exists referral_attributions_status_idx
  on public.referral_attributions(status);
create index if not exists referral_attributions_referred_role_idx
  on public.referral_attributions(referred_role);
create index if not exists referral_attributions_created_idx
  on public.referral_attributions(created_at desc);
create index if not exists referral_codes_active_idx
  on public.user_referral_codes(is_active, referral_code);

create or replace function public.generate_referral_code(p_role text)
returns text
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_name text;
  v_clean text;
  v_prefix text;
  v_digits text;
  v_suffix text;
  v_code text;
  v_attempt integer := 0;
begin
  if p_role not in ('OWNER', 'TENANT') then
    raise exception 'INVALID_REFERRAL_ROLE';
  end if;

  select upper(coalesce(full_name, ''))
  into v_name
  from public.profiles
  where id = auth.uid();

  v_clean := regexp_replace(coalesce(v_name, ''), '[^A-Z]', '', 'g');
  if char_length(v_clean) >= 3 then
    v_prefix := substr(v_clean, 1, 3);
  elsif char_length(v_clean) > 0 then
    v_prefix := rpad(v_clean, 3, 'X');
  else
    v_prefix := 'USR';
  end if;

  loop
    v_attempt := v_attempt + 1;
    v_digits := lpad(floor(random() * 1000)::integer::text, 3, '0');
    v_suffix := chr(65 + floor(random() * 26)::integer)
      || chr(65 + floor(random() * 26)::integer);
    v_code := v_prefix || v_digits || v_suffix;

    if not exists (
      select 1
      from public.user_referral_codes
      where referral_code = v_code
    ) then
      return v_code;
    end if;

    if v_attempt >= 100 then
      raise exception 'REFERRAL_CODE_GENERATION_FAILED';
    end if;
  end loop;
end;
$$;

do $$
declare
  r record;
  v_clean text;
  v_prefix text;
  v_digits text;
  v_suffix text;
  v_code text;
  v_attempt integer;
begin
  for r in
    select p.id, p.full_name
    from public.profiles p
    join public.user_roles ur on ur.user_id = p.id
    where ur.role in ('OWNER', 'TENANT')
      and p.registration_status = 'COMPLETED'
      and p.account_status = 'ACTIVE'
      and not exists (
        select 1
        from public.user_referral_codes urc
        where urc.user_id = p.id
      )
  loop
    v_clean := regexp_replace(upper(coalesce(r.full_name, '')), '[^A-Z]', '', 'g');
    if char_length(v_clean) >= 3 then
      v_prefix := substr(v_clean, 1, 3);
    elsif char_length(v_clean) > 0 then
      v_prefix := rpad(v_clean, 3, 'X');
    else
      v_prefix := 'USR';
    end if;

    v_attempt := 0;
    loop
      v_attempt := v_attempt + 1;
      v_digits := lpad(floor(random() * 1000)::integer::text, 3, '0');
      v_suffix := chr(65 + floor(random() * 26)::integer)
        || chr(65 + floor(random() * 26)::integer);
      v_code := v_prefix || v_digits || v_suffix;
      begin
        insert into public.user_referral_codes(
          user_id, referral_code, is_active, created_at, updated_at
        ) values (
          r.id, v_code, true, now(), now()
        );
        exit;
      exception
        when unique_violation then
          if v_attempt >= 100 then
            raise exception 'REFERRAL_CODE_BACKFILL_FAILED';
          end if;
      end;
    end loop;
  end loop;
end;
$$;

create or replace function public.referral_validate_code(p_code text)
returns jsonb
language plpgsql
security definer
stable
set search_path = pg_catalog, public
as $$
declare
  v_code text := upper(regexp_replace(btrim(coalesce(p_code, '')), '\s+', '', 'g'));
  v_alias_code text;
  v_referrer uuid;
  v_profile public.profiles%rowtype;
  v_role text;
begin
  select alias.current_code
  into v_alias_code
  from public.referral_code_aliases alias
  where upper(alias.old_code) = v_code;
  if v_alias_code is not null then
    v_code := upper(v_alias_code);
  end if;

  if char_length(v_code) <> 8 or v_code !~ '^[A-Z]{3}[0-9]{3}[A-Z]{2}$' then
    return jsonb_build_object('valid', false, 'displayName', null);
  end if;

  select urc.user_id
  into v_referrer
  from public.user_referral_codes urc
  where urc.referral_code = v_code
    and urc.is_active = true;

  if v_referrer is null or v_referrer = auth.uid() then
    return jsonb_build_object('valid', false, 'displayName', null);
  end if;

  select p.*
  into v_profile
  from public.profiles p
  where p.id = v_referrer
    and p.registration_status = 'COMPLETED'
    and p.account_status = 'ACTIVE';

  if v_profile.id is null then
    return jsonb_build_object('valid', false, 'displayName', null);
  end if;

  select ur.role
  into v_role
  from public.user_roles ur
  where ur.user_id = v_referrer
    and ur.role in ('OWNER', 'TENANT');

  if v_role is null then
    return jsonb_build_object('valid', false, 'displayName', null);
  end if;

  return jsonb_build_object(
    'valid', true,
    'code', v_code,
    'displayName', split_part(btrim(v_profile.full_name), ' ', 1)
  );
end;
$$;

create or replace function public.referral_my_summary_v1()
returns jsonb
language plpgsql
security definer
stable
set search_path = pg_catalog, public
as $$
declare
  v_user uuid := auth.uid();
  v_code text;
begin
  if v_user is null then
    raise exception 'AUTH_REQUIRED' using errcode = '42501';
  end if;

  select referral_code
  into v_code
  from public.user_referral_codes
  where user_id = v_user
    and is_active = true;

  return jsonb_build_object(
    'code', v_code,
    'totalReferrals', (select count(*)::integer from public.referral_attributions where referrer_user_id = v_user),
    'successfulRegistrations', (select count(*)::integer from public.referral_attributions where referrer_user_id = v_user and status = 'COMPLETED'),
    'pendingRegistrations', (select count(*)::integer from public.referral_attributions where referrer_user_id = v_user and status = 'PENDING'),
    'tenantReferrals', (select count(*)::integer from public.referral_attributions where referrer_user_id = v_user and referred_role = 'TENANT'),
    'ownerReferrals', (select count(*)::integer from public.referral_attributions where referrer_user_id = v_user and referred_role = 'OWNER'),
    'successfulTenantReferrals', (select count(*)::integer from public.referral_attributions where referrer_user_id = v_user and referred_role = 'TENANT' and status = 'COMPLETED'),
    'successfulOwnerReferrals', (select count(*)::integer from public.referral_attributions where referrer_user_id = v_user and referred_role = 'OWNER' and status = 'COMPLETED')
  );
end;
$$;

create or replace function public.referral_my_history_v1(p_limit integer default 20, p_offset integer default 0)
returns jsonb
language plpgsql
security definer
stable
set search_path = pg_catalog, public
as $$
declare
  v_user uuid := auth.uid();
  v_result jsonb;
begin
  if v_user is null then
    raise exception 'AUTH_REQUIRED' using errcode = '42501';
  end if;
  if p_limit is null or p_limit not between 1 and 50
    or p_offset is null or p_offset < 0 then
    raise exception 'Invalid pagination' using errcode = '22023';
  end if;

  select jsonb_build_object(
    'items', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', ra.id,
        'displayName', split_part(btrim(p.full_name), ' ', 1),
        'role', ra.referred_role,
        'status', ra.status,
        'attributedAt', ra.created_at,
        'completedAt', ra.registration_completed_at
      ) order by ra.created_at desc)
      from (
        select *
        from public.referral_attributions
        where referrer_user_id = v_user
        order by created_at desc
        limit p_limit offset p_offset
      ) ra
      join public.profiles p on p.id = ra.referred_user_id
    ), '[]'::jsonb),
    'totalCount', (select count(*)::integer
                   from public.referral_attributions
                   where referrer_user_id = v_user)
  ) into v_result;
  return v_result;
end;
$$;

revoke all on function public.referral_validate_code(text) from public;
grant execute on function public.referral_validate_code(text) to anon, authenticated;

revoke all on function public.referral_my_summary_v1() from public, anon;
grant execute on function public.referral_my_summary_v1() to authenticated;

revoke all on function public.referral_my_history_v1(integer, integer) from public, anon;
grant execute on function public.referral_my_history_v1(integer, integer) to authenticated;

revoke all on function public.admin_referral_summary_v1() from public, anon, authenticated;
grant execute on function public.admin_referral_summary_v1() to authenticated;

revoke all on function public.admin_referral_users_v1(integer, integer, text, text, text, text) from public, anon, authenticated;
grant execute on function public.admin_referral_users_v1(integer, integer, text, text, text, text) to authenticated;

revoke all on function public.admin_referral_user_details_v1(uuid) from public, anon, authenticated;
grant execute on function public.admin_referral_user_details_v1(uuid) to authenticated;

revoke all on function public.admin_referral_leaderboard_v1(integer) from public, anon, authenticated;
grant execute on function public.admin_referral_leaderboard_v1(integer) to authenticated;

revoke all on function public.generate_referral_code(text) from public, anon, authenticated;

revoke all on function public.complete_registration(text,text,text,text,text,text,text,text,text) from public, anon;
grant execute on function public.complete_registration(text,text,text,text,text,text,text,text,text) to authenticated;

revoke all on function public.referral_attribution_completion_trigger_fn() from public, anon, authenticated;
revoke all on function public.referral_profile_completion_trigger_fn() from public, anon, authenticated;

commit;
