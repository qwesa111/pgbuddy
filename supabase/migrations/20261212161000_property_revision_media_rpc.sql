begin;

create or replace function public.service_reserve_property_photo_v3(
  p_user_id uuid,
  p_property_id uuid,
  p_photo_id uuid,
  p_bucket_name text,
  p_object_key text,
  p_upload_object_key text,
  p_content_type text,
  p_file_size_bytes bigint,
  p_replaces_photo_id uuid default null,
  p_revision_id uuid default null
)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_property public.properties;
  v_revision public.property_revisions;
  v_existing public.property_photos;
  v_photo public.property_photos;
  v_verified_count integer;
  v_pending_count integer;
  v_result jsonb;
  v_constraint_name text;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Service role required' using errcode = '42501';
  end if;
  if p_revision_id is null then
    select public.service_reserve_property_photo_v2(
      p_user_id, p_property_id, p_photo_id, p_bucket_name, p_object_key,
      p_upload_object_key, p_content_type, p_file_size_bytes, p_replaces_photo_id
    ) into v_result;
    return v_result;
  end if;
  if p_user_id is null or p_property_id is null or p_photo_id is null
    or p_bucket_name is null or p_object_key is null or p_upload_object_key is null
    or p_content_type not in ('image/jpeg','image/png','image/webp')
    or p_file_size_bytes not between 1 and 10485760
    or p_object_key !~ ('^properties/' || p_property_id::text || '/final/' || p_photo_id::text || '\.(jpg|png|webp)$')
    or p_upload_object_key !~ ('^properties/' || p_property_id::text || '/uploads/' || p_photo_id::text || '/[0-9a-f-]{36}\.(jpg|png|webp)$') then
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
  select p.* into v_property
  from public.properties p
  where p.id = p_property_id and p.owner_id = p_user_id
    and p.deleted_at is null and p.approval_status = 'APPROVED'
    and p.draft_revision_id = p_revision_id
  for update;
  if not found then
    raise exception 'PROPERTY_NOT_EDITABLE' using errcode = 'P0001';
  end if;
  select * into v_revision
  from public.property_revisions r
  where r.id = p_revision_id and r.property_id = p_property_id and r.status = 'DRAFT';
  if not found then
    raise exception 'PROPERTY_NOT_EDITABLE' using errcode = 'P0001';
  end if;

  select * into v_existing
  from public.property_photos ph
  where ph.id = p_photo_id
  for update;
  if found then
    if v_existing.property_id <> p_property_id
      or v_existing.created_by <> p_user_id
      or v_existing.bucket_name <> p_bucket_name
      or v_existing.object_key <> p_object_key
      or v_existing.upload_object_key <> p_upload_object_key
      or v_existing.content_type <> p_content_type
      or v_existing.revision_id is distinct from p_revision_id
      or v_existing.replaces_photo_id is distinct from p_replaces_photo_id then
      raise exception 'UPLOAD_NOT_RETRYABLE' using errcode = 'P0001';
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
    update public.property_photos
    set file_size_bytes = p_file_size_bytes,
        upload_expires_at = now() + interval '5 minutes'
    where id = p_photo_id
    returning * into v_photo;
  else
    if p_replaces_photo_id is not null then
      perform 1
      from public.property_photos target
      where target.id = p_replaces_photo_id
        and target.property_id = p_property_id
        and target.created_by = p_user_id
        and target.upload_status = 'VERIFIED'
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
      count(*) filter (where ph.upload_status = 'PENDING' and ph.upload_expires_at > now())
    into v_verified_count, v_pending_count
    from public.property_photos ph
    where ph.property_id = p_property_id;
    if v_verified_count > 7
      or (v_verified_count + v_pending_count + (case when p_replaces_photo_id is null then 1 else 0 end)) > 7 then
      raise exception 'PHOTO_LIMIT_REACHED' using errcode = 'P0001';
    end if;
    insert into public.property_photos(
      id, property_id, revision_id, bucket_name, object_key, upload_object_key,
      content_type, file_size_bytes, created_by, upload_status,
      upload_expires_at, replaces_photo_id
    ) values (
      p_photo_id, p_property_id, p_revision_id, p_bucket_name, p_object_key,
      p_upload_object_key, p_content_type, p_file_size_bytes, p_user_id,
      'PENDING', now() + interval '5 minutes', p_replaces_photo_id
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
    else
      raise exception 'PHOTO_RESERVATION_CONFLICT' using errcode = 'P0001';
    end if;
end;
$$;

create or replace function public.service_begin_property_photo_finalization_v3(
  p_user_id uuid,
  p_photo_id uuid,
  p_revision_id uuid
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
  select ph.* into v_photo
  from public.property_photos ph
  where ph.id = p_photo_id and ph.created_by = p_user_id;
  if not found then
    raise exception 'PHOTO_NOT_FOUND' using errcode = 'P0001';
  end if;
  select p.* into v_property
  from public.properties p
  where p.id = v_photo.property_id and p.owner_id = p_user_id
    and p.deleted_at is null and p.approval_status = 'APPROVED'
    and p.draft_revision_id = p_revision_id
  for update;
  if not found then
    raise exception 'PROPERTY_NOT_EDITABLE' using errcode = 'P0001';
  end if;
  if v_photo.upload_status <> 'PENDING'
    or v_photo.upload_expires_at is null
    or v_photo.upload_expires_at <= now() then
    raise exception 'UPLOAD_NOT_PENDING' using errcode = 'P0001';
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
    'photoId', p_photo_id,
    'status', 'FINALIZING',
    'finalizationToken', v_claim_token
  );
end;
$$;

create or replace function public.service_confirm_property_photo_v3(
  p_user_id uuid,
  p_photo_id uuid,
  p_revision_id uuid,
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
  v_constraint_name text;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Service role required' using errcode = '42501';
  end if;
  select ph.* into v_photo
  from public.property_photos ph
  where ph.id = p_photo_id and ph.created_by = p_user_id
    and ph.revision_id = p_revision_id;
  if not found then
    raise exception 'PHOTO_NOT_FOUND' using errcode = 'P0001';
  end if;
  select p.* into v_property
  from public.properties p
  where p.id = v_photo.property_id and p.owner_id = p_user_id
    and p.deleted_at is null and p.approval_status = 'APPROVED'
    and p.draft_revision_id = p_revision_id
  for update;
  if not found then
    raise exception 'PROPERTY_NOT_EDITABLE' using errcode = 'P0001';
  end if;
  select ph.* into v_photo
  from public.property_photos ph
  where ph.id = p_photo_id and ph.property_id = v_property.id
  for update;
  if v_photo.upload_status = 'VERIFIED' then
    return jsonb_build_object(
      'photoId', v_photo.id,
      'status', 'VERIFIED',
      'idempotent', true,
      'replacedPhotoId', v_photo.replaces_photo_id
    );
  end if;
  if v_photo.upload_status <> 'PENDING'
    or v_photo.upload_expires_at is null
    or v_photo.upload_expires_at <= now()
    or v_photo.finalization_claim_token is distinct from p_finalization_token
    or v_photo.upload_object_key is distinct from p_upload_object_key then
    raise exception 'UPLOAD_NOT_PENDING' using errcode = 'P0001';
  end if;
  select count(*) into v_verified_count
  from public.property_photos ph
  where ph.property_id = v_property.id and ph.upload_status = 'VERIFIED';
  if v_photo.replaces_photo_id is null and v_verified_count >= 7 then
    raise exception 'PHOTO_LIMIT_REACHED' using errcode = 'P0001';
  end if;
  if exists (
    select 1 from public.property_photos ph
    where ph.property_id = v_property.id
      and ph.upload_status = 'VERIFIED'
      and ph.checksum = p_checksum
  ) then
    raise exception 'DUPLICATE_IMAGE' using errcode = 'P0001';
  end if;
  if v_photo.replaces_photo_id is not null then
    select ph.id into v_replaced_photo_id
    from public.property_photos ph
    where ph.id = v_photo.replaces_photo_id
      and ph.property_id = v_property.id
      and ph.upload_status = 'VERIFIED'
    for update;
    if not found then
      raise exception 'PHOTO_TO_REPLACE_NOT_FOUND' using errcode = 'P0001';
    end if;
    update public.property_photos
    set upload_status = 'DELETE_PENDING',
        cleanup_as = 'DELETED',
        cleanup_upload_only = false,
        is_cover = false
    where id = v_replaced_photo_id;
  end if;
  select ph.id into v_cover_id
  from public.property_photos ph
  where ph.property_id = v_property.id
    and ph.upload_status = 'VERIFIED'
    and ph.is_cover
  order by ph.sort_order, ph.created_at, ph.id
  limit 1;
  select coalesce(max(ph.sort_order), -1) + 1 into v_next_order
  from public.property_photos ph
  where ph.property_id = v_property.id and ph.upload_status = 'VERIFIED';
  update public.property_photos
  set upload_status = 'VERIFIED',
      verified_at = now(),
      checksum = p_checksum,
      image_width = p_image_width,
      image_height = p_image_height,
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
  where id = p_photo_id;
  return jsonb_build_object(
    'photoId', p_photo_id,
    'status', 'VERIFIED',
    'idempotent', false,
    'replacedPhotoId', v_replaced_photo_id
  );
exception
  when unique_violation then
    get stacked diagnostics v_constraint_name = constraint_name;
    if v_constraint_name = 'property_photos_unique_verified_checksum_idx' then
      raise exception 'DUPLICATE_IMAGE' using errcode = 'P0001';
    elsif v_constraint_name = 'property_photos_one_cover_idx' then
      raise exception 'PHOTO_COVER_CONFLICT' using errcode = 'P0001';
    else
      raise exception 'PHOTO_DATABASE_CONFLICT' using errcode = 'P0001';
    end if;
end;
$$;

create or replace function public.service_delete_property_photo_v3(
  p_user_id uuid,
  p_photo_id uuid,
  p_revision_id uuid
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
  select ph.* into v_photo
  from public.property_photos ph
  where ph.id = p_photo_id and ph.created_by = p_user_id;
  if not found then
    raise exception 'PHOTO_NOT_FOUND' using errcode = 'P0001';
  end if;
  select p.* into v_property
  from public.properties p
  where p.id = v_photo.property_id and p.owner_id = p_user_id
    and p.deleted_at is null and p.approval_status = 'APPROVED'
    and p.draft_revision_id = p_revision_id
  for update;
  if not found then
    raise exception 'PROPERTY_NOT_EDITABLE' using errcode = 'P0001';
  end if;
  if v_photo.revision_id is null then
    delete from public.property_revision_photos
    where revision_id = p_revision_id and photo_id = p_photo_id;
    return jsonb_build_object('photoId', p_photo_id, 'status', 'DELETED', 'idempotent', true);
  end if;
  if v_photo.revision_id is distinct from p_revision_id then
    raise exception 'PHOTO_NOT_FOUND' using errcode = 'P0001';
  end if;
  if v_photo.upload_status = 'DELETED' then
    return jsonb_build_object('photoId', p_photo_id, 'status', 'DELETED', 'idempotent', true);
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
      cleanup_first_pass_at = null
  where id = p_photo_id;
  return jsonb_build_object('photoId', p_photo_id, 'status', 'DELETE_PENDING', 'idempotent', false);
end;
$$;

create or replace function public.service_reject_property_photo_v3(
  p_user_id uuid,
  p_photo_id uuid,
  p_revision_id uuid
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
  select ph.* into v_photo
  from public.property_photos ph
  where ph.id = p_photo_id and ph.created_by = p_user_id
    and ph.revision_id = p_revision_id;
  if not found then
    raise exception 'PHOTO_NOT_FOUND' using errcode = 'P0001';
  end if;
  select p.* into v_property
  from public.properties p
  where p.id = v_photo.property_id and p.owner_id = p_user_id
    and p.deleted_at is null and p.approval_status = 'APPROVED'
    and p.draft_revision_id = p_revision_id
  for update;
  if not found then
    raise exception 'PROPERTY_NOT_EDITABLE' using errcode = 'P0001';
  end if;
  update public.property_photos
  set upload_status = 'DELETE_PENDING',
      cleanup_as = 'FAILED',
      cleanup_upload_only = false,
      finalization_claim_token = null,
      finalization_claimed_at = null,
      cleanup_claimed_at = null,
      cleanup_claim_token = null
  where id = p_photo_id;
  return jsonb_build_object('photoId', p_photo_id, 'status', 'DELETE_PENDING');
end;
$$;

revoke all on function public.service_reserve_property_photo_v3(uuid,uuid,uuid,text,text,text,text,bigint,uuid,uuid) from public, anon, authenticated;
revoke all on function public.service_begin_property_photo_finalization_v3(uuid,uuid,uuid) from public, anon, authenticated;
revoke all on function public.service_confirm_property_photo_v3(uuid,uuid,uuid,text,uuid,text,integer,integer) from public, anon, authenticated;
revoke all on function public.service_delete_property_photo_v3(uuid,uuid,uuid) from public, anon, authenticated;
revoke all on function public.service_reject_property_photo_v3(uuid,uuid,uuid) from public, anon, authenticated;

grant execute on function public.service_reserve_property_photo_v3(uuid,uuid,uuid,text,text,text,text,bigint,uuid,uuid) to service_role;
grant execute on function public.service_begin_property_photo_finalization_v3(uuid,uuid,uuid) to service_role;
grant execute on function public.service_confirm_property_photo_v3(uuid,uuid,uuid,text,uuid,text,integer,integer) to service_role;
grant execute on function public.service_delete_property_photo_v3(uuid,uuid,uuid) to service_role;
grant execute on function public.service_reject_property_photo_v3(uuid,uuid,uuid) to service_role;

notify pgrst, 'reload schema';
commit;
