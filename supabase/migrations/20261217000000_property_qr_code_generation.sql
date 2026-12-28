begin;

create extension if not exists pgcrypto with schema extensions;

alter table public.properties
  add column if not exists qr_status text not null default 'NOT_GENERATED',
  add column if not exists qr_token text,
  add column if not exists qr_object_key text,
  add column if not exists qr_image_url text,
  add column if not exists qr_onboarding_url text,
  add column if not exists qr_claim_token uuid,
  add column if not exists qr_claim_expires_at timestamptz,
  add column if not exists qr_generated_at timestamptz;

alter table public.properties
  add constraint properties_qr_status_check
    check (qr_status in ('NOT_GENERATED', 'PENDING', 'READY', 'FAILED')),
  add constraint properties_qr_metadata_consistency_check
    check (
      (qr_status = 'NOT_GENERATED'
        and qr_token is null and qr_object_key is null and qr_image_url is null
        and qr_onboarding_url is null
        and qr_claim_token is null and qr_claim_expires_at is null and qr_generated_at is null)
      or (qr_status = 'PENDING'
        and qr_token is not null and qr_object_key is not null and qr_image_url is null
        and qr_onboarding_url is not null
        and qr_claim_token is not null and qr_claim_expires_at is not null and qr_generated_at is null)
      or (qr_status = 'FAILED'
        and qr_token is not null and qr_object_key is not null and qr_image_url is null
        and qr_onboarding_url is not null
        and qr_claim_token is null and qr_claim_expires_at is null and qr_generated_at is null)
      or (qr_status = 'READY'
        and qr_token is not null and qr_object_key is not null and qr_image_url is not null
        and qr_onboarding_url is not null
        and qr_claim_token is null and qr_claim_expires_at is null and qr_generated_at is not null)
    ),
  add constraint properties_qr_token_format_check
    check (qr_token is null or qr_token ~ '^[0-9a-f]{32}$'),
  add constraint properties_qr_object_key_check
    check (qr_object_key is null or qr_object_key = 'properties/' || id::text || '/qr/' || qr_token || '.png'),
  add constraint properties_qr_onboarding_url_check
    check (qr_onboarding_url is null or qr_onboarding_url ~ '^https://[^/?#]+/#/join-pg/[0-9a-f]{32}$');

create unique index if not exists properties_qr_token_unique_idx
  on public.properties(qr_token) where qr_token is not null;
create index if not exists properties_qr_pending_claim_idx
  on public.properties(qr_claim_expires_at) where qr_status = 'PENDING';

create or replace function public._guard_property_qr_metadata()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
begin
  if tg_op = 'INSERT' then
    if coalesce(auth.role(), '') <> 'service_role'
      and (new.qr_status <> 'NOT_GENERATED'
        or new.qr_token is not null
        or new.qr_object_key is not null
        or new.qr_image_url is not null
        or new.qr_onboarding_url is not null
        or new.qr_claim_token is not null
        or new.qr_claim_expires_at is not null
        or new.qr_generated_at is not null) then
      raise exception 'QR metadata is managed by the server'
        using errcode = '42501';
    end if;
    return new;
  end if;

  if row(new.qr_status, new.qr_token, new.qr_object_key, new.qr_image_url,
         new.qr_onboarding_url, new.qr_claim_token, new.qr_claim_expires_at, new.qr_generated_at)
     is distinct from
     row(old.qr_status, old.qr_token, old.qr_object_key, old.qr_image_url,
         old.qr_onboarding_url, old.qr_claim_token, old.qr_claim_expires_at, old.qr_generated_at)
    and coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'QR metadata is managed by the server'
      using errcode = '42501';
  end if;

  if old.deleted_at is null and new.deleted_at is not null
    and old.qr_status = 'PENDING' then
    if old.qr_claim_expires_at > clock_timestamp() - interval '60 seconds' then
      raise exception 'Active QR upload operation; retry after its recovery window'
        using errcode = '55000';
    end if;
    new.qr_status := 'FAILED';
    new.qr_image_url := null;
    new.qr_claim_token := null;
    new.qr_claim_expires_at := null;
    new.qr_generated_at := null;
  end if;
  return new;
end;
$$;

drop trigger if exists properties_guard_qr_metadata on public.properties;
create trigger properties_guard_qr_metadata
before insert or update on public.properties
for each row execute function public._guard_property_qr_metadata();

create or replace function public._guard_property_qr_deletion_job_insert()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_qr_status text;
  v_claim_expires_at timestamptz;
begin
  select p.qr_status, p.qr_claim_expires_at
    into v_qr_status, v_claim_expires_at
  from public.properties p
  where p.id = new.property_id
  for update;
  if found and v_qr_status = 'PENDING'
    and v_claim_expires_at > clock_timestamp() - interval '60 seconds' then
    raise exception 'Active QR upload operation; retry after its recovery window'
      using errcode = '55000';
  end if;
  return new;
end;
$$;

drop trigger if exists property_delete_jobs_guard_qr_claim on public.property_admin_deletion_jobs;
create trigger property_delete_jobs_guard_qr_claim
before insert on public.property_admin_deletion_jobs
for each row execute function public._guard_property_qr_deletion_job_insert();

create or replace function public.service_reserve_property_qr_generation_v1(
  p_property_id uuid,
  p_app_base_url text
)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, auth, extensions
as $$
declare
  v_property public.properties;
  v_token text;
  v_claim uuid;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Service role required' using errcode = '42501';
  end if;
  if p_app_base_url is null or p_app_base_url !~ '^https://[^/?#]+/?$' then
    raise exception 'A canonical HTTPS application origin is required' using errcode = '22023';
  end if;

  select p.* into v_property
  from public.properties p
  where p.id = p_property_id
  for update;
  if not found then
    raise exception 'Property not found' using errcode = 'P0002';
  end if;
  if v_property.deleted_at is not null
    or v_property.approval_status <> 'APPROVED'
    or v_property.listing_status <> 'PUBLISHED'
    or v_property.publication_status <> 'PUBLISHED'
    or not exists (
      select 1 from public.user_roles owner_role
      join public.profiles owner_profile on owner_profile.id = owner_role.user_id
      where owner_role.user_id = v_property.owner_id
        and owner_role.role = 'OWNER'
        and owner_profile.registration_status = 'COMPLETED'
        and owner_profile.account_status = 'ACTIVE'
    )
    or not exists (
      select 1 from public.property_locations l
      where l.property_id = p_property_id and l.verification_status = 'VERIFIED'
    )
    or exists (
      select 1 from public.property_admin_deletion_jobs j
      where j.property_id = p_property_id
    ) then
    raise exception 'Only active, approved, verified, published properties can receive a QR code'
      using errcode = '55000';
  end if;

  if v_property.qr_status = 'READY' then
    return jsonb_build_object('status', 'READY', 'propertyId', p_property_id,
      'token', v_property.qr_token, 'objectKey', v_property.qr_object_key,
      'imageUrl', v_property.qr_image_url, 'onboardingUrl', v_property.qr_onboarding_url,
      'generatedAt', v_property.qr_generated_at);
  end if;
  if v_property.qr_status = 'PENDING'
    and v_property.qr_claim_expires_at > clock_timestamp() - interval '60 seconds' then
    return jsonb_build_object('status', 'GENERATING', 'propertyId', p_property_id);
  end if;

  v_token := coalesce(v_property.qr_token, encode(gen_random_bytes(16), 'hex'));
  v_claim := gen_random_uuid();
  v_property.qr_onboarding_url := coalesce(
    v_property.qr_onboarding_url,
    rtrim(p_app_base_url, '/') || '/#/join-pg/' || v_token
  );
  update public.properties
  set qr_status = 'PENDING',
      qr_token = v_token,
      qr_object_key = 'properties/' || p_property_id::text || '/qr/' || v_token || '.png',
      qr_image_url = null,
      qr_onboarding_url = v_property.qr_onboarding_url,
      qr_claim_token = v_claim,
      qr_claim_expires_at = clock_timestamp() + interval '10 minutes',
      qr_generated_at = null
  where id = p_property_id;
  return jsonb_build_object('status', 'CLAIMED', 'propertyId', p_property_id,
    'token', v_token, 'objectKey', 'properties/' || p_property_id::text || '/qr/' || v_token || '.png',
    'onboardingUrl', v_property.qr_onboarding_url, 'claimToken', v_claim);
end;
$$;

create or replace function public.service_begin_property_qr_upload_v1(
  p_property_id uuid,
  p_claim_token uuid
)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_property public.properties;
  v_claim_expires_at timestamptz;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Service role required' using errcode = '42501';
  end if;
  select p.* into v_property
  from public.properties p
  where p.id = p_property_id
  for update;
  if not found or v_property.qr_status <> 'PENDING'
    or v_property.qr_claim_token is distinct from p_claim_token
    or v_property.qr_claim_expires_at <= clock_timestamp() then
    raise exception 'QR upload claim is expired or no longer current' using errcode = '55000';
  end if;
  if v_property.deleted_at is not null
    or v_property.approval_status <> 'APPROVED'
    or v_property.listing_status <> 'PUBLISHED'
    or v_property.publication_status <> 'PUBLISHED'
    or not exists (
      select 1 from public.property_locations l
      where l.property_id = p_property_id and l.verification_status = 'VERIFIED'
    )
    or not exists (
      select 1 from public.user_roles owner_role
      join public.profiles owner_profile on owner_profile.id = owner_role.user_id
      where owner_role.user_id = v_property.owner_id
        and owner_role.role = 'OWNER'
        and owner_profile.registration_status = 'COMPLETED'
        and owner_profile.account_status = 'ACTIVE'
    )
    or exists (
      select 1 from public.property_admin_deletion_jobs j
      where j.property_id = p_property_id
    ) then
    raise exception 'Property is no longer eligible for QR upload'
      using errcode = '55000';
  end if;
  v_claim_expires_at := clock_timestamp() + interval '2 minutes';
  update public.properties
  set qr_claim_expires_at = v_claim_expires_at
  where id = p_property_id;
  return jsonb_build_object(
    'propertyId', p_property_id,
    'token', v_property.qr_token,
    'objectKey', v_property.qr_object_key,
    'onboardingUrl', v_property.qr_onboarding_url,
    'claimToken', p_claim_token,
    'claimExpiresAt', v_claim_expires_at
  );
end;
$$;

create or replace function public.service_complete_property_qr_generation_v1(
  p_property_id uuid,
  p_claim_token uuid,
  p_image_url text
)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_property public.properties;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Service role required' using errcode = '42501';
  end if;
  if p_image_url is null or p_image_url !~ '^https://[^?#]+$' then
    raise exception 'A non-expiring public PNG URL is required' using errcode = '22023';
  end if;

  select p.* into v_property
  from public.properties p
  where p.id = p_property_id
  for update;
  if not found or v_property.qr_status <> 'PENDING'
    or v_property.qr_claim_token is distinct from p_claim_token
    or v_property.qr_claim_expires_at <= clock_timestamp() then
    raise exception 'QR generation claim is no longer current' using errcode = '55000';
  end if;
  if v_property.deleted_at is not null
    or v_property.approval_status <> 'APPROVED'
    or v_property.listing_status <> 'PUBLISHED'
    or v_property.publication_status <> 'PUBLISHED'
    or not exists (
      select 1 from public.property_locations l
      where l.property_id = p_property_id and l.verification_status = 'VERIFIED'
    ) then
    raise exception 'Property is no longer eligible for QR publication' using errcode = '55000';
  end if;
  if not exists (
    select 1 from public.user_roles owner_role
    join public.profiles owner_profile on owner_profile.id = owner_role.user_id
    where owner_role.user_id = v_property.owner_id
      and owner_role.role = 'OWNER'
      and owner_profile.registration_status = 'COMPLETED'
      and owner_profile.account_status = 'ACTIVE'
  ) or exists (
    select 1 from public.property_admin_deletion_jobs j
    where j.property_id = p_property_id
  ) then
    raise exception 'Property owner or deletion state is no longer eligible for QR publication'
      using errcode = '55000';
  end if;

  update public.properties
  set qr_status = 'READY', qr_image_url = p_image_url,
      qr_claim_token = null, qr_claim_expires_at = null,
      qr_generated_at = clock_timestamp()
  where id = p_property_id;
  return jsonb_build_object('status', 'READY', 'propertyId', p_property_id,
    'token', v_property.qr_token, 'objectKey', v_property.qr_object_key,
    'imageUrl', p_image_url, 'onboardingUrl', v_property.qr_onboarding_url,
    'generatedAt', clock_timestamp());
end;
$$;

create or replace function public.service_fail_property_qr_generation_v1(
  p_property_id uuid,
  p_claim_token uuid,
  p_upload_started boolean
)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Service role required' using errcode = '42501';
  end if;
  if p_upload_started is distinct from false then
    return;
  end if;
  update public.properties
  set qr_status = 'FAILED', qr_image_url = null,
      qr_claim_token = null, qr_claim_expires_at = null,
      qr_generated_at = null
  where id = p_property_id and qr_status = 'PENDING'
    and qr_claim_token = p_claim_token;
end;
$$;

create or replace function public.get_property_qr_status_v1(p_property_ids uuid[])
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_user_id uuid := auth.uid();
  v_is_admin boolean;
  v_result jsonb;
begin
  if v_user_id is null or p_property_ids is null
    or cardinality(p_property_ids) > 50 then
    raise exception 'An authenticated user and at most 50 property ids are required'
      using errcode = '22023';
  end if;
  select exists (
    select 1 from public.user_roles r
    join public.profiles profile on profile.id = r.user_id
    where r.user_id = v_user_id and r.role = 'SUPER_ADMIN'
      and profile.registration_status = 'COMPLETED'
      and profile.account_status = 'ACTIVE'
      and coalesce(auth.jwt() ->> 'aal', '') = 'aal2'
  ) into v_is_admin;

  select coalesce(jsonb_agg(jsonb_build_object(
    'propertyId', p.id,
    'status', p.qr_status,
    'onboardingEligible', (
      p.qr_status = 'READY' and p.deleted_at is null
      and p.approval_status = 'APPROVED' and p.listing_status = 'PUBLISHED'
      and p.publication_status = 'PUBLISHED'
      and l.verification_status = 'VERIFIED'
      and exists (
        select 1 from public.user_roles owner_role
        join public.profiles owner_profile on owner_profile.id = owner_role.user_id
        where owner_role.user_id = p.owner_id and owner_role.role = 'OWNER'
          and owner_profile.registration_status = 'COMPLETED'
          and owner_profile.account_status = 'ACTIVE'
      )
    )
  ) order by p.id), '[]'::jsonb)
  into v_result
  from public.properties p
  left join public.property_locations l on l.property_id = p.id
  where p.id = any(p_property_ids)
    and (v_is_admin or (
      p.owner_id = v_user_id and exists (
        select 1 from public.user_roles r
        join public.profiles profile on profile.id = r.user_id
        where r.user_id = v_user_id and r.role = 'OWNER'
          and profile.registration_status = 'COMPLETED'
          and profile.account_status = 'ACTIVE'
      )
    ));
  return v_result;
end;
$$;

create or replace function public.get_property_qr_metadata_v1(p_property_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_property public.properties;
  v_user_id uuid := auth.uid();
begin
  if v_user_id is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;
  select p.* into v_property
  from public.properties p
  where p.id = p_property_id
    and ((p.owner_id = v_user_id and exists (
      select 1 from public.user_roles owner_role
      join public.profiles owner_profile on owner_profile.id = owner_role.user_id
      where owner_role.user_id = v_user_id and owner_role.role = 'OWNER'
        and owner_profile.registration_status = 'COMPLETED'
        and owner_profile.account_status = 'ACTIVE'
    )) or exists (
      select 1 from public.user_roles r
      join public.profiles profile on profile.id = r.user_id
      where r.user_id = v_user_id and r.role = 'SUPER_ADMIN'
        and profile.registration_status = 'COMPLETED'
        and profile.account_status = 'ACTIVE'
        and coalesce(auth.jwt() ->> 'aal', '') = 'aal2'
    ));
  if not found then
    raise exception 'Property not found or access denied' using errcode = '42501';
  end if;
  return jsonb_build_object(
    'propertyId', v_property.id,
    'propertyCode', v_property.property_code,
    'propertyName', v_property.property_name,
    'status', v_property.qr_status,
    'token', v_property.qr_token,
    'imageUrl', v_property.qr_image_url,
    'onboardingUrl', v_property.qr_onboarding_url,
    'generatedAt', v_property.qr_generated_at,
    'onboardingEligible', (
      v_property.qr_status = 'READY' and v_property.deleted_at is null
      and v_property.approval_status = 'APPROVED'
      and v_property.listing_status = 'PUBLISHED'
      and v_property.publication_status = 'PUBLISHED'
      and exists (select 1 from public.property_locations l
        where l.property_id = v_property.id and l.verification_status = 'VERIFIED')
      and exists (
        select 1 from public.user_roles owner_role
        join public.profiles owner_profile on owner_profile.id = owner_role.user_id
        where owner_role.user_id = v_property.owner_id and owner_role.role = 'OWNER'
          and owner_profile.registration_status = 'COMPLETED'
          and owner_profile.account_status = 'ACTIVE'
      )
    )
  );
end;
$$;

create or replace function public.resolve_public_property_qr_v1(p_token text)
returns jsonb
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select case when p.id is null then jsonb_build_object('available', false)
    else jsonb_build_object(
      'available', true,
      'propertyName', p.property_name,
      'propertyCode', p.property_code,
      'city', l.city,
      'locality', l.locality,
      'message', 'Tenant onboarding is coming soon.'
    )
  end
  from (select 1) seed
  left join public.properties p on p.qr_token = p_token
    and p.qr_status = 'READY'
    and p.deleted_at is null
    and p.approval_status = 'APPROVED'
    and p.listing_status = 'PUBLISHED'
    and p.publication_status = 'PUBLISHED'
    and exists (
      select 1 from public.property_locations verified
      where verified.property_id = p.id and verified.verification_status = 'VERIFIED'
    )
    and exists (
      select 1 from public.user_roles owner_role
      join public.profiles owner_profile on owner_profile.id = owner_role.user_id
      where owner_role.user_id = p.owner_id and owner_role.role = 'OWNER'
        and owner_profile.registration_status = 'COMPLETED'
        and owner_profile.account_status = 'ACTIVE'
    )
  left join public.property_locations l on l.property_id = p.id
  where p_token ~ '^[0-9a-f]{32}$'
  union all
  select jsonb_build_object('available', false)
  where p_token is null or p_token !~ '^[0-9a-f]{32}$'
  limit 1
$$;

create or replace function public.admin_get_property_qr_deletion_entry_v1(
  p_property_id uuid,
  p_job_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_property public.properties;
begin
  if auth.uid() is null or coalesce(auth.jwt() ->> 'aal', '') <> 'aal2'
    or not exists (
      select 1 from public.user_roles r
      join public.profiles profile on profile.id = r.user_id
      where r.user_id = auth.uid() and r.role = 'SUPER_ADMIN'
        and profile.registration_status = 'COMPLETED'
        and profile.account_status = 'ACTIVE'
    ) then
    raise exception 'Active AAL2 Super Admin required' using errcode = '42501';
  end if;
  if not exists (
    select 1 from public.property_admin_deletion_jobs j
    where j.id = p_job_id and j.property_id = p_property_id
      and j.status = 'PENDING_MEDIA_CLEANUP'
  ) then
    raise exception 'Active property deletion job not found' using errcode = '55000';
  end if;
  select p.* into v_property
  from public.properties p
  where p.id = p_property_id and p.deleted_at is not null;
  if not found then
    raise exception 'Archived property not found' using errcode = 'P0002';
  end if;
  if v_property.qr_token is null then return null; end if;
  if v_property.qr_object_key is distinct from
    'properties/' || p_property_id::text || '/qr/' || v_property.qr_token || '.png' then
    raise exception 'Stored QR object key does not match the property token' using errcode = '55000';
  end if;
  return jsonb_build_object('token', v_property.qr_token, 'objectKey', v_property.qr_object_key);
end;
$$;

revoke all on function public._guard_property_qr_metadata() from public, anon, authenticated;
revoke all on function public._guard_property_qr_deletion_job_insert() from public, anon, authenticated;
revoke all on function public.service_reserve_property_qr_generation_v1(uuid, text) from public, anon, authenticated;
revoke all on function public.service_begin_property_qr_upload_v1(uuid, uuid) from public, anon, authenticated;
revoke all on function public.service_complete_property_qr_generation_v1(uuid, uuid, text) from public, anon, authenticated;
revoke all on function public.service_fail_property_qr_generation_v1(uuid, uuid, boolean) from public, anon, authenticated;
revoke all on function public.get_property_qr_status_v1(uuid[]) from public, anon;
revoke all on function public.get_property_qr_metadata_v1(uuid) from public, anon;
revoke all on function public.resolve_public_property_qr_v1(text) from public, authenticated;
revoke all on function public.admin_get_property_qr_deletion_entry_v1(uuid, uuid) from public, anon, authenticated;
grant execute on function public.get_property_qr_status_v1(uuid[]) to authenticated;
grant execute on function public.get_property_qr_metadata_v1(uuid) to authenticated;
grant execute on function public.resolve_public_property_qr_v1(text) to anon, authenticated;
grant execute on function public.admin_get_property_qr_deletion_entry_v1(uuid, uuid) to authenticated;
grant execute on function public.service_reserve_property_qr_generation_v1(uuid, text) to service_role;
grant execute on function public.service_begin_property_qr_upload_v1(uuid, uuid) to service_role;
grant execute on function public.service_complete_property_qr_generation_v1(uuid, uuid, text) to service_role;
grant execute on function public.service_fail_property_qr_generation_v1(uuid, uuid, boolean) to service_role;

commit;
