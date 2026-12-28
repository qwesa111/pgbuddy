begin;

alter table public.property_photos
  add column if not exists upload_expires_at timestamptz,
  add column if not exists replaces_photo_id uuid references public.property_photos(id) on delete set null,
  add column if not exists upload_object_key text,
  add column if not exists cleanup_upload_only boolean not null default false,
  add column if not exists finalization_claim_token uuid,
  add column if not exists finalization_claimed_at timestamptz,
  add column if not exists cleanup_as text check (cleanup_as in ('FAILED', 'DELETED')),
  add column if not exists cleanup_claimed_at timestamptz,
  add column if not exists cleanup_claim_token uuid,
  add column if not exists cleanup_first_pass_at timestamptz,
  add column if not exists cleanup_attempts integer not null default 0 check (cleanup_attempts >= 0);

create unique index if not exists property_photos_upload_object_key_idx
  on public.property_photos(upload_object_key)
  where upload_object_key is not null;

update public.property_photos
set upload_expires_at = coalesce(created_at, now()) + interval '5 minutes'
where upload_status = 'PENDING' and upload_expires_at is null;

update public.property_photos
set upload_expires_at = now() + interval '5 minutes'
where upload_status in ('VERIFIED', 'FAILED', 'DELETED', 'DELETE_PENDING')
  and upload_expires_at is null;

update public.property_photos
set cleanup_as = 'FAILED',
    upload_expires_at = greatest(upload_expires_at, now() + interval '5 minutes')
where upload_status = 'DELETE_PENDING' and cleanup_as is null;

update public.property_photos
set upload_status = 'DELETE_PENDING',
    cleanup_as = 'FAILED',
    cleanup_upload_only = false,
    finalization_claim_token = null,
    finalization_claimed_at = null,
    cleanup_claimed_at = null,
    cleanup_claim_token = null,
    cleanup_first_pass_at = null,
    upload_expires_at = greatest(coalesce(upload_expires_at, now()), now() + interval '5 minutes')
where upload_status = 'PENDING';

create index if not exists property_photos_reservation_idx
  on public.property_photos(property_id, upload_status, upload_expires_at);

create unique index if not exists property_photos_one_pending_replacement_idx
  on public.property_photos(replaces_photo_id)
  where replaces_photo_id is not null and upload_status = 'PENDING';

drop function if exists public.service_reserve_property_photo(uuid,uuid,uuid,text,text,text,bigint,uuid);

create function public.service_reserve_property_photo_v2(
  p_user_id uuid,
  p_property_id uuid,
  p_photo_id uuid,
  p_bucket_name text,
  p_object_key text,
  p_upload_object_key text,
  p_content_type text,
  p_file_size_bytes bigint,
  p_replaces_photo_id uuid default null
)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_property public.properties;
  v_photo public.property_photos;
  v_existing public.property_photos;
  v_verified_count integer;
  v_pending_count integer;
  v_pending_replacement_count integer;
  v_active_count integer;
  v_resulting_count integer;
  v_constraint_name text;
  v_existing_found boolean := false;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Service role required' using errcode = '42501';
  end if;
  if p_user_id is null or p_property_id is null or p_photo_id is null
    or p_bucket_name is null or char_length(p_bucket_name) not between 1 and 255
    or p_content_type is null or p_content_type not in ('image/jpeg', 'image/png', 'image/webp')
    or p_file_size_bytes is null or p_file_size_bytes not between 1 and 10485760
    or p_object_key is null
    or p_object_key !~ ('^properties/' || p_property_id::text || '/final/' || p_photo_id::text || '\.(jpg|png|webp)$')
    or p_upload_object_key is null
    or p_upload_object_key !~ ('^properties/' || p_property_id::text || '/uploads/' || p_photo_id::text || '/[0-9a-f-]{36}\.(jpg|png|webp)$')
    or (p_content_type = 'image/jpeg' and p_object_key !~ '\.jpg$')
    or (p_content_type = 'image/jpeg' and p_upload_object_key !~ '\.jpg$')
    or (p_content_type = 'image/png' and p_object_key !~ '\.png$')
    or (p_content_type = 'image/png' and p_upload_object_key !~ '\.png$')
    or (p_content_type = 'image/webp' and p_object_key !~ '\.webp$') then
    raise exception 'Invalid photo reservation' using errcode = '22023';
  end if;
  if p_content_type = 'image/webp' and p_upload_object_key !~ '\.webp$' then
    raise exception 'Invalid photo reservation' using errcode = '22023';
  end if;
  if not exists (
    select 1 from public.user_roles r
    join public.profiles pr on pr.id = r.user_id
    where r.user_id = p_user_id and r.role = 'OWNER'
      and pr.registration_status = 'COMPLETED' and pr.account_status = 'ACTIVE'
  ) then
    raise exception 'Active Owner account required' using errcode = '42501';
  end if;

  select * into v_property
  from public.properties p
  where p.id = p_property_id and p.owner_id = p_user_id and p.deleted_at is null
  for update;
  if not found or v_property.approval_status not in ('DRAFT', 'CORRECTIONS_REQUIRED') then
    raise exception 'PROPERTY_NOT_EDITABLE' using errcode = 'P0001';
  end if;

  select * into v_existing
  from public.property_photos ph
  where ph.id = p_photo_id
  for update;
  v_existing_found := found;

  if v_existing_found then
    if v_existing.property_id <> p_property_id
      or v_existing.created_by <> p_user_id
      or v_existing.bucket_name <> p_bucket_name
      or v_existing.object_key <> p_object_key
      or v_existing.upload_object_key <> p_upload_object_key
      or v_existing.content_type <> p_content_type
      or v_existing.replaces_photo_id is distinct from p_replaces_photo_id then
      raise exception 'UPLOAD_NOT_RETRYABLE' using errcode = 'P0001';
    end if;
    if v_existing.finalization_claim_token is not null
      and (v_existing.finalization_claimed_at is null
        or v_existing.finalization_claimed_at > now() - interval '30 minutes') then
      raise exception 'UPLOAD_FINALIZATION_IN_PROGRESS' using errcode = 'P0001';
    end if;
    if v_existing.upload_status = 'PENDING'
      and (v_existing.upload_expires_at is null or v_existing.upload_expires_at <= now()) then
      update public.property_photos
      set upload_status = 'DELETE_PENDING',
          cleanup_as = 'FAILED',
          cleanup_upload_only = false,
          finalization_claim_token = null,
          finalization_claimed_at = null,
          cleanup_claimed_at = null,
          cleanup_claim_token = null,
          cleanup_first_pass_at = null
      where id = p_photo_id;
      return jsonb_build_object('photoId', p_photo_id, 'status', 'EXPIRED');
    end if;
    if v_existing.upload_status <> 'PENDING'
      or v_existing.upload_expires_at is null
      or v_existing.cleanup_claim_token is not null
      or v_existing.cleanup_as is not null then
      raise exception 'UPLOAD_NOT_RETRYABLE' using errcode = 'P0001';
    end if;
    if v_existing.finalization_claim_token is not null then
      raise exception 'UPLOAD_FINALIZATION_IN_PROGRESS' using errcode = 'P0001';
    end if;
    if p_replaces_photo_id is not null and exists (
      select 1 from public.property_photos pending
      where pending.replaces_photo_id = p_replaces_photo_id
        and pending.upload_status = 'PENDING'
        and pending.id <> p_photo_id
    ) then
      raise exception 'REPLACEMENT_ALREADY_RESERVED' using errcode = 'P0001';
    end if;
    if p_replaces_photo_id is not null and not exists (
      select 1 from public.property_photos target
      where target.id = p_replaces_photo_id
        and target.property_id = p_property_id
        and target.created_by = p_user_id
        and target.upload_status = 'VERIFIED'
    ) then
      raise exception 'PHOTO_TO_REPLACE_NOT_FOUND' using errcode = 'P0001';
    end if;
    select count(*) filter (where ph.upload_status = 'VERIFIED'),
      count(*) filter (
        where ph.upload_status = 'PENDING' and ph.upload_expires_at > now()
      ),
      count(*) filter (
        where ph.upload_status = 'PENDING' and ph.upload_expires_at > now()
          and ph.replaces_photo_id is not null
          and exists (
            select 1 from public.property_photos target
            where target.id = ph.replaces_photo_id
              and target.property_id = p_property_id
              and target.upload_status = 'VERIFIED'
          )
      )
    into v_verified_count, v_pending_count, v_pending_replacement_count
    from public.property_photos ph
    where ph.property_id = p_property_id;
    v_active_count := v_verified_count + v_pending_count - v_pending_replacement_count;
    if v_verified_count > 7 or v_active_count > 7 then
      raise exception 'PHOTO_LIMIT_REACHED' using errcode = 'P0001';
    end if;
    update public.property_photos
    set file_size_bytes = p_file_size_bytes,
        upload_expires_at = now() + interval '5 minutes'
    where id = p_photo_id
    returning * into v_photo;
  else
    update public.property_photos
    set upload_status = 'DELETE_PENDING',
        cleanup_as = 'FAILED',
        cleanup_upload_only = false,
        finalization_claim_token = null,
        finalization_claimed_at = null,
        cleanup_claimed_at = null,
        cleanup_claim_token = null,
        cleanup_first_pass_at = null
    where property_id = p_property_id and upload_status = 'PENDING'
      and (upload_expires_at is null or upload_expires_at <= now())
      and (finalization_claim_token is null
        or finalization_claimed_at is null
        or finalization_claimed_at <= now() - interval '30 minutes');

    if p_replaces_photo_id is not null then
      perform 1 from public.property_photos ph
      where ph.id = p_replaces_photo_id
        and ph.property_id = p_property_id
        and ph.created_by = p_user_id
        and ph.upload_status = 'VERIFIED'
      for update;
      if not found then
        raise exception 'PHOTO_TO_REPLACE_NOT_FOUND' using errcode = 'P0001';
      end if;
      if exists (
        select 1 from public.property_photos pending
        where pending.replaces_photo_id = p_replaces_photo_id
          and pending.upload_status = 'PENDING'
          and pending.upload_expires_at > now()
      ) then
        raise exception 'REPLACEMENT_ALREADY_RESERVED' using errcode = 'P0001';
      end if;
    end if;

    select count(*) filter (where ph.upload_status = 'VERIFIED'),
      count(*) filter (
        where ph.upload_status = 'PENDING' and ph.upload_expires_at > now()
      ),
      count(*) filter (
        where ph.upload_status = 'PENDING' and ph.upload_expires_at > now()
          and ph.replaces_photo_id is not null
          and exists (
            select 1 from public.property_photos target
            where target.id = ph.replaces_photo_id
              and target.property_id = p_property_id
              and target.upload_status = 'VERIFIED'
          )
      )
    into v_verified_count, v_pending_count, v_pending_replacement_count
    from public.property_photos ph
    where ph.property_id = p_property_id;
    v_active_count := v_verified_count + v_pending_count - v_pending_replacement_count;
    v_resulting_count := v_active_count + case when p_replaces_photo_id is null then 1 else 0 end;
    if v_verified_count > 7 or v_active_count > 7 or v_resulting_count > 7 then
      raise exception 'PHOTO_LIMIT_REACHED' using errcode = 'P0001';
    end if;

    insert into public.property_photos (
      id, property_id, bucket_name, object_key, content_type, file_size_bytes,
      created_by, upload_status, upload_expires_at, replaces_photo_id, upload_object_key
    ) values (
      p_photo_id, p_property_id, p_bucket_name, p_object_key, p_content_type,
      p_file_size_bytes, p_user_id, 'PENDING', now() + interval '5 minutes',
      p_replaces_photo_id, p_upload_object_key
    )
    returning * into v_photo;
  end if;

  return jsonb_build_object(
    'photoId', v_photo.id,
    'objectKey', v_photo.object_key,
    'uploadObjectKey', v_photo.upload_object_key,
    'status', v_photo.upload_status,
    'expiresAt', v_photo.upload_expires_at
  );
exception
  when unique_violation then
    get stacked diagnostics v_constraint_name = constraint_name;
    if v_constraint_name = 'property_photos_one_pending_replacement_idx' then
      raise exception 'REPLACEMENT_ALREADY_RESERVED' using errcode = 'P0001';
    elsif v_constraint_name = 'property_photos_upload_object_key_idx' then
      raise exception 'PHOTO_UPLOAD_KEY_CONFLICT' using errcode = 'P0001';
    elsif v_constraint_name = 'property_photos_object_key_key' then
      raise exception 'PHOTO_OBJECT_KEY_CONFLICT' using errcode = 'P0001';
    elsif v_constraint_name = 'property_photos_pkey' then
      raise exception 'PHOTO_ID_CONFLICT' using errcode = 'P0001';
    else
      raise exception 'PHOTO_RESERVATION_CONFLICT' using errcode = 'P0001';
    end if;
end;
$$;

create or replace function public.service_begin_property_photo_finalization(
  p_user_id uuid,
  p_photo_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_photo public.property_photos;
  v_property public.properties;
  v_claim_token uuid;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Service role required' using errcode = '42501';
  end if;
  if p_user_id is null or not exists (
    select 1 from public.user_roles r
    join public.profiles pr on pr.id = r.user_id
    where r.user_id = p_user_id and r.role = 'OWNER'
      and pr.registration_status = 'COMPLETED' and pr.account_status = 'ACTIVE'
  ) then
    raise exception 'Active Owner account required' using errcode = '42501';
  end if;
  select ph.* into v_photo
  from public.property_photos ph
  where ph.id = p_photo_id and ph.created_by = p_user_id;
  if not found then
    raise exception 'PHOTO_NOT_FOUND' using errcode = 'P0001';
  end if;
  select p.* into v_property
  from public.properties p
  where p.id = v_photo.property_id and p.owner_id = p_user_id and p.deleted_at is null
  for update;
  if not found or v_property.approval_status not in ('DRAFT', 'CORRECTIONS_REQUIRED') then
    raise exception 'PROPERTY_NOT_EDITABLE' using errcode = 'P0001';
  end if;
  select ph.* into v_photo
  from public.property_photos ph
  where ph.id = p_photo_id and ph.property_id = v_property.id and ph.created_by = p_user_id
  for update;
  if not found then
    raise exception 'PHOTO_NOT_FOUND' using errcode = 'P0001';
  end if;
  if v_photo.upload_status = 'VERIFIED' then
    return jsonb_build_object(
      'photoId', v_photo.id, 'status', 'VERIFIED',
      'objectKey', v_photo.object_key, 'uploadObjectKey', v_photo.upload_object_key
    );
  end if;
  if v_photo.upload_status <> 'PENDING' then
    raise exception 'UPLOAD_NOT_PENDING' using errcode = 'P0001';
  end if;
  if v_photo.upload_expires_at is null or v_photo.upload_expires_at <= now() then
    raise exception 'UPLOAD_EXPIRED' using errcode = 'P0001';
  end if;
  if v_photo.cleanup_claim_token is not null or v_photo.cleanup_as is not null
    or v_photo.cleanup_first_pass_at is not null or v_photo.cleanup_upload_only then
    raise exception 'UPLOAD_CLEANUP_CLAIMED' using errcode = 'P0001';
  end if;
  if v_photo.finalization_claim_token is not null
    and (v_photo.finalization_claimed_at is null
      or v_photo.finalization_claimed_at > now() - interval '30 minutes') then
    raise exception 'UPLOAD_FINALIZATION_IN_PROGRESS' using errcode = 'P0001';
  end if;

  v_claim_token := gen_random_uuid();
  update public.property_photos
  set finalization_claim_token = v_claim_token,
      finalization_claimed_at = now()
  where id = p_photo_id;

  return jsonb_build_object(
    'photoId', v_photo.id, 'status', 'FINALIZING',
    'objectKey', v_photo.object_key,
    'uploadObjectKey', v_photo.upload_object_key,
    'finalizationToken', v_claim_token
  );
end;
$$;

create or replace function public.service_cancel_property_photo_finalization(
  p_user_id uuid,
  p_photo_id uuid,
  p_finalization_token uuid
)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_property_id uuid;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Service role required' using errcode = '42501';
  end if;
  select ph.property_id into v_property_id
  from public.property_photos ph
  where ph.id = p_photo_id and ph.created_by = p_user_id;
  if not found then
    raise exception 'PHOTO_NOT_FOUND' using errcode = 'P0001';
  end if;
  perform 1 from public.properties p
  where p.id = v_property_id and p.owner_id = p_user_id and p.deleted_at is null
  for update;
  if not found then
    raise exception 'PHOTO_NOT_FOUND' using errcode = 'P0001';
  end if;
  update public.property_photos
  set finalization_claim_token = null,
      finalization_claimed_at = null
  where id = p_photo_id and property_id = v_property_id
    and upload_status = 'PENDING'
    and finalization_claim_token = p_finalization_token;
  if not found then
    raise exception 'PHOTO_FINALIZATION_CLAIM_STALE' using errcode = '40001';
  end if;
end;
$$;

drop function if exists public.service_confirm_property_photo(uuid,uuid,text,integer,integer);

create function public.service_confirm_property_photo_v2(
  p_user_id uuid,
  p_photo_id uuid,
  p_upload_object_key text,
  p_finalization_token uuid,
  p_checksum text,
  p_image_width integer,
  p_image_height integer
)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_photo public.property_photos;
  v_property public.properties;
  v_cover_id uuid;
  v_next_order integer;
  v_verified_count integer;
  v_replaced_photo_id uuid;
  v_replaced_object_key text;
  v_constraint_name text;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Service role required' using errcode = '42501';
  end if;
  if p_user_id is null or p_photo_id is null
    or p_checksum is null or p_checksum !~ '^[0-9a-f]{64}$'
    or p_image_width is null or p_image_width not between 1 and 12000
    or p_image_height is null or p_image_height not between 1 and 12000
    or p_image_width::bigint * p_image_height::bigint > 50000000 then
    raise exception 'Invalid verified photo metadata' using errcode = '22023';
  end if;
  if not exists (
    select 1 from public.user_roles r
    join public.profiles pr on pr.id = r.user_id
    where r.user_id = p_user_id and r.role = 'OWNER'
      and pr.registration_status = 'COMPLETED' and pr.account_status = 'ACTIVE'
  ) then
    raise exception 'Active Owner account required' using errcode = '42501';
  end if;

  select * into v_photo from public.property_photos ph where ph.id = p_photo_id;
  if not found or v_photo.created_by <> p_user_id then
    raise exception 'PHOTO_NOT_FOUND' using errcode = 'P0001';
  end if;
  select * into v_property
  from public.properties p
  where p.id = v_photo.property_id and p.owner_id = p_user_id and p.deleted_at is null
  for update;
  if not found then
    raise exception 'PHOTO_NOT_FOUND' using errcode = 'P0001';
  end if;
  select * into v_photo
  from public.property_photos ph
  where ph.id = p_photo_id and ph.property_id = v_property.id
  for update;

  if v_photo.upload_status = 'VERIFIED' then
    if v_photo.checksum is distinct from p_checksum
      or v_photo.image_width is distinct from p_image_width
      or v_photo.image_height is distinct from p_image_height then
      raise exception 'PHOTO_CONFIRMATION_CONFLICT' using errcode = 'P0001';
    end if;
    if v_photo.replaces_photo_id is not null then
      select ph.id, ph.object_key into v_replaced_photo_id, v_replaced_object_key
      from public.property_photos ph
      where ph.id = v_photo.replaces_photo_id
        and ph.upload_status in ('DELETE_PENDING', 'DELETED');
    end if;
    return jsonb_build_object(
      'photoId', v_photo.id, 'status', 'VERIFIED', 'idempotent', true,
      'replacedPhotoId', v_replaced_photo_id, 'replacedObjectKey', v_replaced_object_key
    );
  end if;
  if v_photo.upload_status <> 'PENDING' then
    raise exception 'UPLOAD_NOT_PENDING' using errcode = 'P0001';
  end if;
  if v_photo.upload_expires_at is null or v_photo.upload_expires_at <= now() then
    raise exception 'UPLOAD_EXPIRED' using errcode = 'P0001';
  end if;
  if v_photo.cleanup_claim_token is not null
    or v_photo.cleanup_as is not null
    or v_photo.cleanup_first_pass_at is not null
    or v_photo.cleanup_upload_only
    or p_upload_object_key is null
    or v_photo.upload_object_key is distinct from p_upload_object_key then
    raise exception 'UPLOAD_CLEANUP_CLAIMED' using errcode = 'P0001';
  end if;
  if p_finalization_token is null
    or v_photo.finalization_claim_token is distinct from p_finalization_token then
    raise exception 'PHOTO_FINALIZATION_CLAIM_STALE' using errcode = '40001';
  end if;
  if v_property.approval_status not in ('DRAFT', 'CORRECTIONS_REQUIRED') then
    raise exception 'PROPERTY_NOT_EDITABLE' using errcode = 'P0001';
  end if;

  update public.property_photos
  set upload_status = 'DELETE_PENDING',
      cleanup_as = 'FAILED',
      cleanup_upload_only = false,
      finalization_claim_token = null,
      finalization_claimed_at = null,
      cleanup_claimed_at = null,
      cleanup_claim_token = null,
      cleanup_first_pass_at = null
  where property_id = v_property.id
    and upload_status = 'PENDING'
    and id <> p_photo_id
    and upload_expires_at <= now()
    and (finalization_claim_token is null
      or finalization_claimed_at is null
      or finalization_claimed_at <= now() - interval '30 minutes');

  select count(*) into v_verified_count
  from public.property_photos ph
  where ph.property_id = v_property.id and ph.upload_status = 'VERIFIED';
  if (v_photo.replaces_photo_id is null and v_verified_count >= 7)
    or v_verified_count > 7 then
    raise exception 'PHOTO_LIMIT_REACHED' using errcode = 'P0001';
  end if;
  if exists (
    select 1 from public.property_photos ph
    where ph.property_id = v_property.id and ph.upload_status = 'VERIFIED'
      and ph.checksum = p_checksum
  ) then
    raise exception 'DUPLICATE_IMAGE' using errcode = 'P0001';
  end if;

  if v_photo.replaces_photo_id is not null then
    if exists (
      select 1 from public.property_photos pending
      where pending.replaces_photo_id = v_photo.replaces_photo_id
        and pending.upload_status = 'PENDING'
        and pending.upload_expires_at > now()
        and pending.id <> p_photo_id
    ) then
      raise exception 'REPLACEMENT_ALREADY_RESERVED' using errcode = 'P0001';
    end if;
    select ph.id, ph.object_key into v_replaced_photo_id, v_replaced_object_key
    from public.property_photos ph
    where ph.id = v_photo.replaces_photo_id
      and ph.property_id = v_property.id and ph.upload_status = 'VERIFIED'
    for update;
    if not found then
      raise exception 'PHOTO_TO_REPLACE_NOT_FOUND' using errcode = 'P0001';
    end if;
    update public.property_photos
    set upload_status = 'DELETE_PENDING',
        is_cover = false,
        cleanup_as = 'DELETED',
        cleanup_upload_only = false,
        cleanup_claimed_at = null,
        cleanup_claim_token = null,
        cleanup_first_pass_at = null,
        upload_expires_at = greatest(coalesce(upload_expires_at, now()), now() + interval '5 minutes')
    where id = v_replaced_photo_id;
  end if;

  select ph.id into v_cover_id
  from public.property_photos ph
  where ph.property_id = v_property.id and ph.upload_status = 'VERIFIED' and ph.is_cover
  order by ph.sort_order, ph.created_at, ph.id
  limit 1;
  select coalesce(max(ph.sort_order), -1) + 1 into v_next_order
  from public.property_photos ph
  where ph.property_id = v_property.id and ph.upload_status = 'VERIFIED';

  update public.property_photos
  set upload_status = 'VERIFIED',
      verified_at = now(),
      image_width = p_image_width,
      image_height = p_image_height,
      checksum = p_checksum,
      sort_order = v_next_order,
      cleanup_upload_only = upload_object_key is not null,
      cleanup_as = null,
      cleanup_claimed_at = null,
      cleanup_claim_token = null,
      cleanup_first_pass_at = null,
      finalization_claim_token = null,
      finalization_claimed_at = null,
      is_cover = coalesce(
        v_cover_id is null
          or (v_replaced_photo_id is not null and v_replaced_photo_id = v_cover_id),
        false
      )
  where id = p_photo_id
  returning * into v_photo;

  return jsonb_build_object(
    'photoId', v_photo.id,
    'status', 'VERIFIED',
    'idempotent', false,
    'replacedPhotoId', v_replaced_photo_id,
    'replacedObjectKey', v_replaced_object_key
  );
exception
  when unique_violation then
    get stacked diagnostics v_constraint_name = constraint_name;
    if v_constraint_name = 'property_photos_unique_verified_checksum_idx' then
      raise exception 'DUPLICATE_IMAGE' using errcode = 'P0001';
    elsif v_constraint_name = 'property_photos_one_cover_idx' then
      raise exception 'PHOTO_COVER_CONFLICT' using errcode = 'P0001';
    elsif v_constraint_name = 'property_photos_object_key_key' then
      raise exception 'PHOTO_OBJECT_KEY_CONFLICT' using errcode = 'P0001';
    elsif v_constraint_name = 'property_photos_pkey' then
      raise exception 'PHOTO_ID_CONFLICT' using errcode = 'P0001';
    else
      raise exception 'PHOTO_DATABASE_CONFLICT' using errcode = 'P0001';
    end if;
end;
$$;

create or replace function public.service_delete_property_photo(
  p_user_id uuid,
  p_photo_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_photo public.property_photos;
  v_property public.properties;
  v_cover_id uuid;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Service role required' using errcode = '42501';
  end if;
  if p_user_id is null or not exists (
    select 1 from public.user_roles r
    join public.profiles pr on pr.id = r.user_id
    where r.user_id = p_user_id and r.role = 'OWNER'
      and pr.registration_status = 'COMPLETED' and pr.account_status = 'ACTIVE'
  ) then
    raise exception 'Active Owner account required' using errcode = '42501';
  end if;
  select * into v_photo from public.property_photos ph where ph.id = p_photo_id;
  if not found or v_photo.created_by <> p_user_id then
    raise exception 'PHOTO_NOT_FOUND' using errcode = 'P0001';
  end if;
  select * into v_property
  from public.properties p
  where p.id = v_photo.property_id and p.owner_id = p_user_id and p.deleted_at is null
  for update;
  if not found or v_property.approval_status not in ('DRAFT', 'CORRECTIONS_REQUIRED') then
    raise exception 'PROPERTY_NOT_EDITABLE' using errcode = 'P0001';
  end if;
  select * into v_photo
  from public.property_photos ph
  where ph.id = p_photo_id and ph.property_id = v_property.id
  for update;
  if v_photo.upload_status = 'DELETED' then
    return jsonb_build_object('photoId', p_photo_id, 'status', 'DELETED', 'idempotent', true);
  end if;
  if v_photo.upload_status = 'DELETE_PENDING' then
    update public.property_photos
    set cleanup_as = 'DELETED'
    where id = p_photo_id;
    return jsonb_build_object('photoId', p_photo_id, 'status', 'DELETE_PENDING', 'idempotent', true);
  end if;

  update public.property_photos
  set upload_status = 'DELETE_PENDING',
      cleanup_as = 'DELETED',
      cleanup_upload_only = false,
      finalization_claim_token = null,
      finalization_claimed_at = null,
      is_cover = false,
      cleanup_claimed_at = null,
      cleanup_claim_token = null,
      cleanup_first_pass_at = null,
      upload_expires_at = greatest(coalesce(upload_expires_at, now()), now() + interval '5 minutes')
  where id = p_photo_id;

  select ph.id into v_cover_id
  from public.property_photos ph
  where ph.property_id = v_property.id and ph.upload_status = 'VERIFIED'
  order by ph.is_cover desc, ph.sort_order, ph.created_at, ph.id
  limit 1;
  with ordered as (
    select ph.id,
      row_number() over (order by ph.sort_order, ph.created_at, ph.id) - 1 as next_order
    from public.property_photos ph
    where ph.property_id = v_property.id and ph.upload_status = 'VERIFIED'
  )
  update public.property_photos ph
  set sort_order = ordered.next_order,
      is_cover = (ph.id = v_cover_id)
  from ordered
  where ph.id = ordered.id;

  return jsonb_build_object('photoId', p_photo_id, 'status', 'DELETE_PENDING', 'idempotent', false);
end;
$$;

create or replace function public.service_reject_property_photo(
  p_user_id uuid,
  p_photo_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_photo public.property_photos;
  v_property public.properties;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Service role required' using errcode = '42501';
  end if;
  if p_user_id is null or not exists (
    select 1 from public.user_roles r
    join public.profiles pr on pr.id = r.user_id
    where r.user_id = p_user_id and r.role = 'OWNER'
      and pr.registration_status = 'COMPLETED' and pr.account_status = 'ACTIVE'
  ) then
    raise exception 'Active Owner account required' using errcode = '42501';
  end if;

  select p.* into v_property
  from public.properties p
  where p.id = (
    select ph.property_id from public.property_photos ph where ph.id = p_photo_id
  ) and p.owner_id = p_user_id and p.deleted_at is null
  for update;
  if not found or v_property.approval_status not in ('DRAFT', 'CORRECTIONS_REQUIRED') then
    raise exception 'PROPERTY_NOT_EDITABLE' using errcode = 'P0001';
  end if;

  select ph.* into v_photo
  from public.property_photos ph
  where ph.id = p_photo_id and ph.property_id = v_property.id
    and ph.created_by = p_user_id
  for update;
  if not found then
    raise exception 'PHOTO_NOT_FOUND' using errcode = 'P0001';
  end if;
  if v_photo.upload_status = 'DELETE_PENDING' then
    return jsonb_build_object('photoId', p_photo_id, 'status', 'DELETE_PENDING', 'idempotent', true);
  end if;
  if v_photo.upload_status <> 'PENDING' then
    raise exception 'UPLOAD_NOT_PENDING' using errcode = 'P0001';
  end if;

  update public.property_photos
  set upload_status = 'DELETE_PENDING',
      cleanup_as = 'FAILED',
      cleanup_upload_only = false,
      finalization_claim_token = null,
      finalization_claimed_at = null,
      cleanup_claimed_at = null,
      cleanup_claim_token = null,
      upload_expires_at = greatest(coalesce(upload_expires_at, now()), now() + interval '5 minutes')
  where id = p_photo_id;
  return jsonb_build_object('photoId', p_photo_id, 'status', 'DELETE_PENDING', 'idempotent', false);
end;
$$;

create or replace function public.service_claim_property_photo_cleanup(p_limit integer default 25)
returns table(
  photo_id uuid,
  property_id uuid,
  bucket_name text,
  object_key text,
  upload_object_key text,
  upload_only boolean,
  claim_token uuid
)
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_property_id uuid;
  v_claimed integer := 0;
  v_rows integer;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Service role required' using errcode = '42501';
  end if;
  if p_limit is null or p_limit not between 1 and 100 then
    raise exception 'Invalid cleanup batch size' using errcode = '22023';
  end if;

  for v_property_id in
    select p.id
    from public.properties p
    where exists (
      select 1 from public.property_photos ph
      where ph.property_id = p.id
        and (
          (ph.upload_status in ('PENDING', 'FAILED', 'DELETED', 'DELETE_PENDING')
            and not ph.cleanup_upload_only)
          or (ph.upload_status = 'VERIFIED'
            and ph.cleanup_upload_only
            and ph.upload_object_key is not null)
        )
        and ph.upload_expires_at <= now() - interval '10 minutes'
        and (ph.upload_status <> 'PENDING'
          or ph.finalization_claim_token is null
          or ph.finalization_claimed_at is null
          or ph.finalization_claimed_at <= now() - interval '30 minutes')
        and (
          (ph.cleanup_first_pass_at is null
            and (ph.cleanup_claimed_at is null or ph.cleanup_claimed_at <= now() - interval '30 minutes'))
          or (ph.cleanup_first_pass_at <= now() - interval '10 minutes'
            and (ph.cleanup_claimed_at is null or ph.cleanup_claimed_at <= now() - interval '10 minutes'))
        )
    )
    order by p.id
    limit p_limit
    for update of p skip locked
  loop
    return query
      with candidates as (
        select ph.id
        from public.property_photos ph
        where ph.property_id = v_property_id
          and (
            (ph.upload_status in ('PENDING', 'FAILED', 'DELETED', 'DELETE_PENDING')
              and not ph.cleanup_upload_only)
            or (ph.upload_status = 'VERIFIED'
              and ph.cleanup_upload_only
              and ph.upload_object_key is not null)
          )
          and ph.upload_expires_at <= now() - interval '10 minutes'
          and (ph.upload_status <> 'PENDING'
            or ph.finalization_claim_token is null
            or ph.finalization_claimed_at is null
            or ph.finalization_claimed_at <= now() - interval '30 minutes')
          and (
            (ph.cleanup_first_pass_at is null
              and (ph.cleanup_claimed_at is null or ph.cleanup_claimed_at <= now() - interval '30 minutes'))
            or (ph.cleanup_first_pass_at <= now() - interval '10 minutes'
              and (ph.cleanup_claimed_at is null or ph.cleanup_claimed_at <= now() - interval '10 minutes'))
          )
        order by ph.upload_expires_at, ph.id
        limit p_limit - v_claimed
        for update of ph skip locked
      ),
      claimed as (
        update public.property_photos ph
        set upload_status = case
              when ph.upload_status = 'PENDING' then 'DELETE_PENDING'
              else ph.upload_status
            end,
            cleanup_as = case
              when ph.upload_status = 'VERIFIED' and ph.cleanup_upload_only then null
              else coalesce(
                ph.cleanup_as,
                case when ph.upload_status = 'DELETED' then 'DELETED' else 'FAILED' end
              )
            end,
            finalization_claim_token = case
              when ph.upload_status = 'PENDING' then null
              else ph.finalization_claim_token
            end,
            finalization_claimed_at = case
              when ph.upload_status = 'PENDING' then null
              else ph.finalization_claimed_at
            end,
            cleanup_claimed_at = now(),
            cleanup_claim_token = gen_random_uuid(),
            cleanup_attempts = ph.cleanup_attempts + 1
        from candidates c
        where ph.id = c.id
        returning ph.id, ph.property_id, ph.bucket_name, ph.object_key,
          ph.upload_object_key, ph.cleanup_upload_only, ph.cleanup_claim_token
      )
      select claimed.id, claimed.property_id, claimed.bucket_name,
        claimed.object_key, claimed.upload_object_key, claimed.cleanup_upload_only,
        claimed.cleanup_claim_token
      from claimed;

    get diagnostics v_rows = row_count;
    v_claimed := v_claimed + v_rows;
    exit when v_claimed >= p_limit;
  end loop;
end;
$$;

create or replace function public.service_complete_property_photo_cleanup(
  p_photo_id uuid,
  p_claim_token uuid
)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_property_id uuid;
  v_photo public.property_photos;
  v_cover_id uuid;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Service role required' using errcode = '42501';
  end if;
  select ph.property_id into v_property_id
  from public.property_photos ph where ph.id = p_photo_id;
  if not found then
    raise exception 'PHOTO_NOT_FOUND' using errcode = 'P0001';
  end if;
  perform 1 from public.properties p where p.id = v_property_id for update;
  select ph.* into v_photo from public.property_photos ph
  where ph.id = p_photo_id and ph.property_id = v_property_id for update;
  if v_photo.cleanup_claim_token is distinct from p_claim_token
    or v_photo.upload_expires_at is null
    or v_photo.upload_expires_at > now() - interval '10 minutes'
    or (v_photo.cleanup_upload_only and (
      v_photo.upload_status <> 'VERIFIED'
      or v_photo.cleanup_as is not null
      or v_photo.upload_object_key is null
    ))
    or (not v_photo.cleanup_upload_only and (
      v_photo.upload_status not in ('DELETE_PENDING', 'FAILED', 'DELETED')
      or (v_photo.cleanup_as is distinct from 'FAILED' and v_photo.cleanup_as is distinct from 'DELETED')
    )) then
    raise exception 'PHOTO_CLEANUP_CLAIM_STALE' using errcode = '40001';
  end if;

  if v_photo.cleanup_upload_only then
    if v_photo.cleanup_first_pass_at is null then
      update public.property_photos
      set cleanup_first_pass_at = now(),
          cleanup_claimed_at = now(),
          cleanup_claim_token = null
      where id = p_photo_id;
    else
      update public.property_photos
      set upload_object_key = null,
          cleanup_upload_only = false,
          cleanup_first_pass_at = null,
          cleanup_claimed_at = null,
          cleanup_claim_token = null,
          upload_expires_at = null
      where id = p_photo_id;
    end if;
  else
    if v_photo.cleanup_first_pass_at is null then
      update public.property_photos
      set upload_status = cleanup_as,
          cleanup_first_pass_at = now(),
          cleanup_claimed_at = now(),
          cleanup_claim_token = null,
          media_url = null,
          is_cover = false
      where id = p_photo_id;
    else
      update public.property_photos
      set upload_status = cleanup_as,
          cleanup_as = null,
          cleanup_first_pass_at = null,
          cleanup_claimed_at = null,
          cleanup_claim_token = null,
          upload_expires_at = null,
          upload_object_key = null,
          cleanup_upload_only = false,
          media_url = null,
          is_cover = false
      where id = p_photo_id;
    end if;

    select ph.id into v_cover_id
    from public.property_photos ph
    where ph.property_id = v_property_id and ph.upload_status = 'VERIFIED'
    order by ph.is_cover desc, ph.sort_order, ph.created_at, ph.id
    limit 1;
    with ordered as (
      select ph.id,
        row_number() over (order by ph.sort_order, ph.created_at, ph.id) - 1 as next_order
      from public.property_photos ph
      where ph.property_id = v_property_id and ph.upload_status = 'VERIFIED'
    )
    update public.property_photos ph
    set sort_order = ordered.next_order,
        is_cover = (ph.id = v_cover_id)
    from ordered
    where ph.id = ordered.id;
  end if;
end;
$$;

create or replace function public.service_release_property_photo_cleanup(
  p_photo_id uuid,
  p_claim_token uuid
)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_property_id uuid;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Service role required' using errcode = '42501';
  end if;
  select ph.property_id into v_property_id
  from public.property_photos ph where ph.id = p_photo_id;
  if not found then
    return;
  end if;
  perform 1 from public.properties p where p.id = v_property_id for update;
  update public.property_photos
  set cleanup_claimed_at = null, cleanup_claim_token = null
  where id = p_photo_id and property_id = v_property_id
    and cleanup_claim_token = p_claim_token;
end;
$$;

create or replace function public.owner_list_properties(
  p_limit integer default 20,
  p_offset integer default 0,
  p_property_id uuid default null
)
returns jsonb
language plpgsql
security definer
stable
set search_path = pg_catalog, public, auth
as $$
declare
  v_user_id uuid := auth.uid();
  v_result jsonb;
begin
  if v_user_id is null or not exists (
    select 1 from public.user_roles r
    join public.profiles p on p.id = r.user_id
    where r.user_id = v_user_id and r.role = 'OWNER'
      and p.registration_status = 'COMPLETED' and p.account_status = 'ACTIVE'
  ) then
    raise exception 'Active Owner account required' using errcode = '42501';
  end if;
  if p_limit not between 1 and 50 or p_offset < 0 then
    raise exception 'Invalid pagination' using errcode = '22023';
  end if;

  select jsonb_build_object(
    'items', coalesce(jsonb_agg(q.item order by q.created_at desc), '[]'::jsonb),
    'totalCount', (
      select count(*) from public.properties p
      where p.owner_id = v_user_id and p.deleted_at is null
        and (p_property_id is null or p.id = p_property_id)
    )
  ) into v_result
  from (
    select
      p.created_at,
      jsonb_build_object(
        'id', p.id, 'propertyCode', p.property_code, 'propertyName', p.property_name,
        'propertyCategory', p.property_category, 'contactPersonName', p.contact_person_name,
        'primaryMobile', p.primary_mobile, 'alternateMobile', p.alternate_mobile,
        'description', p.description, 'approvalStatus', p.approval_status,
        'listingStatus', p.listing_status, 'publicationStatus', p.publication_status,
        'submittedAt', p.submitted_at, 'approvedAt', p.approved_at,
        'submissionVersion', p.current_submission_version, 'createdAt', p.created_at,
        'location', (
          select jsonb_build_object(
            'country', l.country, 'state', l.state, 'city', l.city,
            'locality', l.locality, 'completeAddress', l.complete_address,
            'pinCode', l.pin_code, 'landmark', l.landmark, 'latitude', l.latitude,
            'longitude', l.longitude, 'gpsAccuracyMeters', l.gps_accuracy_meters,
            'locationSource', l.location_source, 'locationCapturedAt', l.location_captured_at,
            'verificationStatus', l.verification_status
          ) from public.property_locations l where l.property_id = p.id
        ),
        'amenities', (
          select coalesce(jsonb_agg(jsonb_build_object('code', am.amenity_code, 'name', am.amenity_name) order by am.display_order), '[]'::jsonb)
          from public.property_amenities pa join public.amenities_master am on am.id = pa.amenity_id
          where pa.property_id = p.id
        ),
        'food', (
          select jsonb_build_object(
            'foodAvailable', f.food_available, 'vegetarianAvailable', f.vegetarian_available,
            'nonVegetarianAvailable', f.non_vegetarian_available,
            'foodCarriageAvailable', f.food_carriage_available,
            'selfCookingAvailable', f.self_cooking_available
          ) from public.property_food_settings f where f.property_id = p.id
        ),
        'photos', (
          select coalesce(jsonb_agg(jsonb_build_object(
            'id', ph.id, 'objectKey', ph.object_key, 'mediaUrl', ph.media_url,
            'contentType', ph.content_type, 'fileSizeBytes', ph.file_size_bytes,
            'imageWidth', ph.image_width, 'imageHeight', ph.image_height,
            'sortOrder', ph.sort_order, 'isCover', ph.is_cover,
            'uploadStatus', ph.upload_status, 'uploadExpiresAt', ph.upload_expires_at
          ) order by ph.sort_order, ph.created_at), '[]'::jsonb)
          from public.property_photos ph
          where ph.property_id = p.id and ph.upload_status in ('PENDING', 'VERIFIED', 'FAILED')
        ),
        'reviewHistory', (
          select coalesce(jsonb_agg(jsonb_build_object(
            'submissionVersion', vr.submission_version, 'reviewStatus', vr.review_status,
            'submittedAt', vr.submitted_at, 'reviewedAt', vr.reviewed_at,
            'reviewReason', vr.review_reason, 'correctionNotes', vr.correction_notes
          ) order by vr.submission_version desc), '[]'::jsonb)
          from public.property_verification_requests vr where vr.property_id = p.id
        )
      ) as item
    from public.properties p
    where p.owner_id = v_user_id and p.deleted_at is null
      and (p_property_id is null or p.id = p_property_id)
    order by p.created_at desc
    limit p_limit offset p_offset
  ) q;
  return coalesce(v_result, jsonb_build_object('items', '[]'::jsonb, 'totalCount', 0));
end;
$$;

create or replace function public.owner_update_property_photos(
  p_property_id uuid,
  p_photo_order_ids uuid[],
  p_cover_photo_id uuid
)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_user_id uuid := auth.uid();
  v_count integer;
  v_index integer;
  v_photo_id uuid;
begin
  if v_user_id is null or not exists (
    select 1 from public.user_roles r
    join public.profiles p on p.id = r.user_id
    where r.user_id = v_user_id and r.role = 'OWNER'
      and p.registration_status = 'COMPLETED' and p.account_status = 'ACTIVE'
  ) then
    raise exception 'Active Owner account required' using errcode = '42501';
  end if;
  perform 1 from public.properties p
  where p.id = p_property_id and p.owner_id = v_user_id and p.deleted_at is null
    and p.approval_status in ('DRAFT', 'CORRECTIONS_REQUIRED')
  for update;
  if not found then
    raise exception 'Property is not editable' using errcode = '42501';
  end if;

  select count(*) into v_count from public.property_photos ph
  where ph.property_id = p_property_id and ph.upload_status = 'VERIFIED';
  if v_count > 7 then
    raise exception 'A property can have no more than seven verified photographs' using errcode = '22023';
  end if;
  if coalesce(cardinality(p_photo_order_ids), 0) <> v_count
    or (select count(distinct item) from unnest(p_photo_order_ids) item) <> v_count
    or p_cover_photo_id is null or not (p_cover_photo_id = any(p_photo_order_ids))
    or exists (
      select 1 from public.property_photos ph
      where ph.property_id = p_property_id and ph.upload_status = 'VERIFIED'
        and not (ph.id = any(p_photo_order_ids))
    ) then
    raise exception 'Photo order must include each verified photograph exactly once and select one cover' using errcode = '22023';
  end if;
  update public.property_photos set is_cover = false
  where property_id = p_property_id and upload_status = 'VERIFIED';
  for v_index in 1..v_count loop
    v_photo_id := p_photo_order_ids[v_index];
    update public.property_photos set sort_order = v_index - 1, is_cover = (id = p_cover_photo_id)
    where id = v_photo_id and property_id = p_property_id and upload_status = 'VERIFIED';
  end loop;
end;
$$;

create or replace function public.submit_property_for_approval(p_property_id uuid, p_owner_declaration boolean)
returns integer
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_user_id uuid := auth.uid();
  v_property public.properties;
  v_location public.property_locations;
  v_photo_count integer;
  v_cover_count integer;
  v_new_status text;
  v_snapshot jsonb;
begin
  if v_user_id is null or p_owner_declaration is distinct from true then
    raise exception 'Owner declaration is required' using errcode = '22023';
  end if;
  if not exists (
    select 1 from public.user_roles r
    join public.profiles p on p.id = r.user_id
    where r.user_id = v_user_id and r.role = 'OWNER'
      and p.registration_status = 'COMPLETED' and p.account_status = 'ACTIVE'
  ) then
    raise exception 'Active Owner account required' using errcode = '42501';
  end if;

  select * into v_property
  from public.properties p
  where p.id = p_property_id and p.owner_id = v_user_id and p.deleted_at is null
  for update;
  if not found or v_property.approval_status not in ('DRAFT', 'CORRECTIONS_REQUIRED') then
    raise exception 'Property is not ready for submission' using errcode = '42501';
  end if;
  if char_length(btrim(coalesce(v_property.property_name, ''))) not between 2 and 100
    or v_property.property_category is null
    or v_property.property_category not in ('Men''s PG', 'Women''s PG', 'Co-living')
    or char_length(btrim(coalesce(v_property.contact_person_name, ''))) not between 2 and 100
    or coalesce(v_property.primary_mobile, '') !~ '^\+91[6-9][0-9]{9}$'
    or (v_property.alternate_mobile is not null and v_property.alternate_mobile !~ '^\+91[6-9][0-9]{9}$')
    or char_length(v_property.description) > 2000 then
    raise exception 'Complete valid property details are required' using errcode = '22023';
  end if;
  select * into v_location from public.property_locations l where l.property_id = p_property_id;
  if not found
    or nullif(btrim(v_location.state), '') is null
    or nullif(btrim(v_location.city), '') is null
    or nullif(btrim(v_location.locality), '') is null
    or nullif(btrim(v_location.complete_address), '') is null
    or coalesce(v_location.pin_code, '') !~ '^[0-9]{6}$'
    or v_location.latitude is null or v_location.longitude is null
    or coalesce(v_location.location_source, '') not in ('GPS', 'MANUAL') then
    raise exception 'Complete address and valid property coordinates are required' using errcode = '22023';
  end if;
  select count(*), count(*) filter (where ph.is_cover)
    into v_photo_count, v_cover_count
  from public.property_photos ph
  where ph.property_id = p_property_id and ph.upload_status = 'VERIFIED';
  if v_photo_count not between 1 and 7 or v_cover_count <> 1 then
    raise exception 'Submit one to seven verified photos and select exactly one cover photo' using errcode = '22023';
  end if;

  v_new_status := case when v_property.approval_status = 'CORRECTIONS_REQUIRED' then 'RESUBMITTED' else 'PENDING_APPROVAL' end;
  update public.properties set
    approval_status = v_new_status,
    listing_status = 'NOT_LISTED',
    publication_status = 'NOT_PUBLISHED',
    current_submission_version = current_submission_version + 1,
    submitted_at = now()
  where id = p_property_id
  returning * into v_property;
  update public.property_locations set
    verification_status = 'PENDING_VERIFICATION',
    verified_at = null,
    verified_by = null
  where property_id = p_property_id;
  v_location.verification_status := 'PENDING_VERIFICATION';

  select jsonb_build_object(
    'property', to_jsonb(v_property),
    'location', to_jsonb(v_location),
    'amenities', coalesce((
      select jsonb_agg(jsonb_build_object('code', am.amenity_code, 'name', am.amenity_name) order by am.display_order)
      from public.property_amenities pa join public.amenities_master am on am.id = pa.amenity_id
      where pa.property_id = p_property_id
    ), '[]'::jsonb),
    'food', (select to_jsonb(f) from public.property_food_settings f where f.property_id = p_property_id),
    'photos', (
      select coalesce(jsonb_agg(to_jsonb(ph) order by ph.sort_order), '[]'::jsonb)
      from public.property_photos ph where ph.property_id = p_property_id and ph.upload_status = 'VERIFIED'
    )
  ) into v_snapshot;
  insert into public.property_verification_requests (
    property_id, submitted_by, submission_version, review_status, submission_snapshot
  ) values (
    p_property_id, v_user_id, v_property.current_submission_version, v_new_status, v_snapshot
  );
  insert into public.property_status_history (
    property_id, actor_user_id, action_type, previous_status, new_status
  ) values (p_property_id, v_user_id, 'SUBMITTED', 'DRAFT', v_new_status);
  return v_property.current_submission_version;
end;
$$;

create or replace function public.admin_begin_property_approval(
  p_property_id uuid,
  p_submission_version integer
)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_user_id uuid := auth.uid();
  v_property public.properties;
  v_location public.property_locations;
  v_photos integer;
  v_covers integer;
begin
  if v_user_id is null or coalesce(auth.jwt() ->> 'aal', '') <> 'aal2'
    or not exists (
      select 1 from public.user_roles r join public.profiles p on p.id = r.user_id
      where r.user_id = v_user_id and r.role = 'SUPER_ADMIN'
        and p.registration_status = 'COMPLETED' and p.account_status = 'ACTIVE'
    ) then
    raise exception 'Active AAL2 Super Admin required' using errcode = '42501';
  end if;
  select * into v_property from public.properties p
  where p.id = p_property_id and p.deleted_at is null for update;
  if not found or v_property.current_submission_version <> p_submission_version
    or v_property.approval_status not in ('PENDING_APPROVAL', 'RESUBMITTED', 'UNDER_REVIEW')
    or v_property.publication_status not in ('NOT_PUBLISHED', 'FAILED', 'PUBLISHING') then
    raise exception 'Submission is no longer available for approval' using errcode = '40001';
  end if;
  select * into v_location from public.property_locations l where l.property_id = p_property_id;
  if not found or v_location.latitude is null or v_location.longitude is null
    or v_location.pin_code !~ '^[0-9]{6}$'
    or nullif(btrim(v_location.complete_address), '') is null then
    raise exception 'Property location is incomplete' using errcode = '22023';
  end if;
  select count(*), count(*) filter (where ph.is_cover) into v_photos, v_covers
  from public.property_photos ph
  where ph.property_id = p_property_id and ph.upload_status = 'VERIFIED';
  if v_photos not between 1 and 7 or v_covers <> 1 then
    raise exception 'Property needs one to seven verified photographs and one cover' using errcode = '22023';
  end if;
  update public.properties set publication_status = 'PUBLISHING' where id = p_property_id;
  insert into public.property_status_history(
    property_id, actor_user_id, action_type, previous_status, new_status
  ) values (p_property_id, v_user_id, 'APPROVAL_PUBLICATION_STARTED', v_property.approval_status, v_property.approval_status);
end;
$$;

create or replace function public.admin_complete_property_approval(
  p_property_id uuid,
  p_submission_version integer,
  p_media_urls jsonb
)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_user_id uuid := auth.uid();
  v_property public.properties;
  v_photo_count integer;
  v_verified_count integer;
begin
  if v_user_id is null or coalesce(auth.jwt() ->> 'aal', '') <> 'aal2'
    or not exists (
      select 1 from public.user_roles r join public.profiles p on p.id = r.user_id
      where r.user_id = v_user_id and r.role = 'SUPER_ADMIN'
        and p.registration_status = 'COMPLETED' and p.account_status = 'ACTIVE'
    ) then
    raise exception 'Active AAL2 Super Admin required' using errcode = '42501';
  end if;
  if coalesce(jsonb_typeof(p_media_urls), '') <> 'array' then
    raise exception 'Invalid media publication results' using errcode = '22023';
  end if;
  if jsonb_array_length(p_media_urls) not between 1 and 7 then
    raise exception 'Invalid media publication results' using errcode = '22023';
  end if;
  select * into v_property from public.properties p
  where p.id = p_property_id and p.deleted_at is null for update;
  if not found or v_property.current_submission_version <> p_submission_version
    or v_property.publication_status <> 'PUBLISHING'
    or v_property.approval_status not in ('PENDING_APPROVAL', 'RESUBMITTED', 'UNDER_REVIEW') then
    raise exception 'Property publication is no longer current' using errcode = '40001';
  end if;
  update public.property_photos ph
  set public_object_key = media.public_object_key, media_url = media.media_url
  from jsonb_to_recordset(p_media_urls) as media(photo_id uuid, public_object_key text, media_url text)
  where ph.id = media.photo_id and ph.property_id = p_property_id and ph.upload_status = 'VERIFIED'
    and media.public_object_key = ph.object_key and media.media_url like 'https://%';
  select count(*), count(*) filter (
    where ph.public_object_key = ph.object_key and ph.media_url like 'https://%'
  )
  into v_verified_count, v_photo_count
  from public.property_photos ph
  where ph.property_id = p_property_id and ph.upload_status = 'VERIFIED';
  if v_verified_count not between 1 and 7
    or v_photo_count <> v_verified_count
    or v_photo_count <> jsonb_array_length(p_media_urls)
    or (select count(distinct media.photo_id)
        from jsonb_to_recordset(p_media_urls) as media(photo_id uuid)) <> jsonb_array_length(p_media_urls) then
    raise exception 'Approved media publication is incomplete' using errcode = '40001';
  end if;
  update public.properties set
    approval_status = 'APPROVED',
    listing_status = 'PUBLISHED',
    publication_status = 'PUBLISHED',
    approved_at = now()
  where id = p_property_id;
  update public.property_locations set
    verification_status = 'VERIFIED', verified_at = now(), verified_by = v_user_id
  where property_id = p_property_id;
  update public.property_verification_requests set
    review_status = 'APPROVED', reviewed_by = v_user_id, reviewed_at = now()
  where property_id = p_property_id and submission_version = p_submission_version;
  insert into public.property_status_history(
    property_id, actor_user_id, action_type, previous_status, new_status, reason
  ) values (p_property_id, v_user_id, 'APPROVED_AND_LOCATION_VERIFIED',
    v_property.approval_status, 'APPROVED', 'Media publication confirmed');
end;
$$;

create or replace function public.service_admin_begin_property_approval(
  p_admin_user_id uuid,
  p_admin_aal text,
  p_property_id uuid,
  p_submission_version integer
)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_property public.properties;
  v_location public.property_locations;
  v_photos integer;
  v_covers integer;
begin
  if coalesce(auth.role(), '') <> 'service_role'
    or p_admin_user_id is null or p_admin_aal is distinct from 'aal2'
    or not exists (
      select 1 from public.user_roles r join public.profiles p on p.id = r.user_id
      where r.user_id = p_admin_user_id and r.role = 'SUPER_ADMIN'
        and p.registration_status = 'COMPLETED' and p.account_status = 'ACTIVE'
    ) then
    raise exception 'Active AAL2 Super Admin required' using errcode = '42501';
  end if;
  select * into v_property from public.properties p
  where p.id = p_property_id and p.deleted_at is null for update;
  if not found or v_property.current_submission_version <> p_submission_version
    or v_property.approval_status not in ('PENDING_APPROVAL', 'RESUBMITTED', 'UNDER_REVIEW')
    or v_property.publication_status not in ('NOT_PUBLISHED', 'FAILED', 'PUBLISHING') then
    raise exception 'Submission is no longer available for approval' using errcode = '40001';
  end if;
  select * into v_location from public.property_locations l where l.property_id = p_property_id;
  if not found or v_location.latitude is null or v_location.longitude is null
    or v_location.pin_code !~ '^[0-9]{6}$'
    or nullif(btrim(v_location.complete_address), '') is null then
    raise exception 'Property location is incomplete' using errcode = '22023';
  end if;
  select count(*), count(*) filter (where ph.is_cover) into v_photos, v_covers
  from public.property_photos ph
  where ph.property_id = p_property_id and ph.upload_status = 'VERIFIED';
  if v_photos not between 1 and 7 or v_covers <> 1 then
    raise exception 'Property needs one to seven verified photographs and one cover' using errcode = '22023';
  end if;
  update public.properties set publication_status = 'PUBLISHING' where id = p_property_id;
  insert into public.property_status_history(
    property_id, actor_user_id, action_type, previous_status, new_status
  ) values (p_property_id, p_admin_user_id, 'APPROVAL_PUBLICATION_STARTED', v_property.approval_status, v_property.approval_status);
end;
$$;

create or replace function public.service_admin_complete_property_approval(
  p_admin_user_id uuid,
  p_admin_aal text,
  p_property_id uuid,
  p_submission_version integer,
  p_media_urls jsonb
)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_property public.properties;
  v_photo_count integer;
  v_verified_count integer;
begin
  if coalesce(auth.role(), '') <> 'service_role'
    or p_admin_user_id is null or p_admin_aal is distinct from 'aal2'
    or not exists (
      select 1 from public.user_roles r join public.profiles p on p.id = r.user_id
      where r.user_id = p_admin_user_id and r.role = 'SUPER_ADMIN'
        and p.registration_status = 'COMPLETED' and p.account_status = 'ACTIVE'
    ) then
    raise exception 'Active AAL2 Super Admin required' using errcode = '42501';
  end if;
  if coalesce(jsonb_typeof(p_media_urls), '') <> 'array' then
    raise exception 'Invalid media publication results' using errcode = '22023';
  end if;
  if jsonb_array_length(p_media_urls) not between 1 and 7 then
    raise exception 'Invalid media publication results' using errcode = '22023';
  end if;
  select * into v_property from public.properties p
  where p.id = p_property_id and p.deleted_at is null for update;
  if not found or v_property.current_submission_version <> p_submission_version
    or v_property.publication_status <> 'PUBLISHING'
    or v_property.approval_status not in ('PENDING_APPROVAL', 'RESUBMITTED', 'UNDER_REVIEW') then
    raise exception 'Property publication is no longer current' using errcode = '40001';
  end if;
  update public.property_photos ph
  set public_object_key = media.public_object_key, media_url = media.media_url
  from jsonb_to_recordset(p_media_urls) as media(photo_id uuid, public_object_key text, media_url text)
  where ph.id = media.photo_id and ph.property_id = p_property_id and ph.upload_status = 'VERIFIED'
    and media.public_object_key = ph.object_key and media.media_url like 'https://%';
  select count(*), count(*) filter (
    where ph.public_object_key = ph.object_key and ph.media_url like 'https://%'
  )
  into v_verified_count, v_photo_count
  from public.property_photos ph
  where ph.property_id = p_property_id and ph.upload_status = 'VERIFIED';
  if v_verified_count not between 1 and 7
    or v_photo_count <> v_verified_count
    or v_photo_count <> jsonb_array_length(p_media_urls)
    or (select count(distinct media.photo_id)
        from jsonb_to_recordset(p_media_urls) as media(photo_id uuid)) <> jsonb_array_length(p_media_urls) then
    raise exception 'Approved media publication is incomplete' using errcode = '40001';
  end if;
  update public.properties set
    approval_status = 'APPROVED',
    listing_status = 'PUBLISHED',
    publication_status = 'PUBLISHED',
    approved_at = now()
  where id = p_property_id;
  update public.property_locations set
    verification_status = 'VERIFIED', verified_at = now(), verified_by = p_admin_user_id
  where property_id = p_property_id;
  update public.property_verification_requests set
    review_status = 'APPROVED', reviewed_by = p_admin_user_id, reviewed_at = now()
  where property_id = p_property_id and submission_version = p_submission_version;
  insert into public.property_status_history(
    property_id, actor_user_id, action_type, previous_status, new_status, reason
  ) values (p_property_id, p_admin_user_id, 'APPROVED_AND_LOCATION_VERIFIED',
    v_property.approval_status, 'APPROVED', 'Media publication confirmed');
end;
$$;

revoke all on function public.service_reserve_property_photo_v2(uuid,uuid,uuid,text,text,text,text,bigint,uuid) from public, anon, authenticated;
revoke all on function public.service_begin_property_photo_finalization(uuid,uuid) from public, anon, authenticated;
revoke all on function public.service_cancel_property_photo_finalization(uuid,uuid,uuid) from public, anon, authenticated;
revoke all on function public.service_confirm_property_photo_v2(uuid,uuid,text,uuid,text,integer,integer) from public, anon, authenticated;
revoke all on function public.service_delete_property_photo(uuid,uuid) from public, anon, authenticated;
revoke all on function public.service_reject_property_photo(uuid,uuid) from public, anon, authenticated;
revoke all on function public.service_claim_property_photo_cleanup(integer) from public, anon, authenticated;
revoke all on function public.service_complete_property_photo_cleanup(uuid,uuid) from public, anon, authenticated;
revoke all on function public.service_release_property_photo_cleanup(uuid,uuid) from public, anon, authenticated;
grant execute on function public.service_reserve_property_photo_v2(uuid,uuid,uuid,text,text,text,text,bigint,uuid) to service_role;
grant execute on function public.service_begin_property_photo_finalization(uuid,uuid) to service_role;
grant execute on function public.service_cancel_property_photo_finalization(uuid,uuid,uuid) to service_role;
grant execute on function public.service_confirm_property_photo_v2(uuid,uuid,text,uuid,text,integer,integer) to service_role;
grant execute on function public.service_delete_property_photo(uuid,uuid) to service_role;
grant execute on function public.service_reject_property_photo(uuid,uuid) to service_role;
grant execute on function public.service_claim_property_photo_cleanup(integer) to service_role;
grant execute on function public.service_complete_property_photo_cleanup(uuid,uuid) to service_role;
grant execute on function public.service_release_property_photo_cleanup(uuid,uuid) to service_role;

revoke all on function public.owner_update_property_photos(uuid,uuid[],uuid) from public, anon;
revoke all on function public.owner_list_properties(integer,integer,uuid) from public, anon;
revoke all on function public.submit_property_for_approval(uuid,boolean) from public, anon;
revoke all on function public.admin_begin_property_approval(uuid,integer) from public, anon, authenticated, service_role;
revoke all on function public.admin_complete_property_approval(uuid,integer,jsonb) from public, anon, authenticated, service_role;
revoke all on function public.service_admin_begin_property_approval(uuid,text,uuid,integer) from public, anon, authenticated;
revoke all on function public.service_admin_complete_property_approval(uuid,text,uuid,integer,jsonb) from public, anon, authenticated;
grant execute on function public.owner_update_property_photos(uuid,uuid[],uuid) to authenticated;
grant execute on function public.owner_list_properties(integer,integer,uuid) to authenticated;
grant execute on function public.submit_property_for_approval(uuid,boolean) to authenticated;
grant execute on function public.service_admin_begin_property_approval(uuid,text,uuid,integer) to service_role;
grant execute on function public.service_admin_complete_property_approval(uuid,text,uuid,integer,jsonb) to service_role;

commit;
