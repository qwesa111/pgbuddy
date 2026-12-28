begin;

-- M19: corrective definitions only. M1-M18 stay unchanged; no new tables/columns.
-- Keys come exclusively from stored property/photo/revision relationships.
create or replace function public._property_delete_media_manifest(p_property_id uuid)
returns jsonb language plpgsql security definer
set search_path = pg_catalog, public
as $$
declare
  v_entry record;
  v_photo public.property_photos;
  v_count integer;
  v_result jsonb := '[]'::jsonb;
  v_key text;
begin
  if exists (
    select 1 from public.property_revision_publications pub
    cross join lateral jsonb_array_elements(pub.media_manifest || pub.published_media) item(value)
    where pub.property_id = p_property_id and (jsonb_typeof(item.value) <> 'object'
      or coalesce(item.value ->> 'objectKey', item.value ->> 'object_key',
        item.value ->> 'publicObjectKey', item.value ->> 'public_object_key') is null)
  ) or exists (
    select 1 from public.property_admin_deletion_jobs job
    cross join lateral jsonb_array_elements(job.media_manifest) item(value)
    where job.property_id = p_property_id and job.status = 'PENDING_MEDIA_CLEANUP'
      and (jsonb_typeof(item.value) <> 'object' or item.value ->> 'objectKey' is null)
  ) then
    raise exception 'Invalid media manifest: entry has no object key' using errcode = '55000';
  end if;
  for v_entry in
    with publication_items as (
      select pub.revision_id, item.value
      from public.property_revision_publications pub
      cross join lateral jsonb_array_elements(pub.media_manifest || pub.published_media) item(value)
      where pub.property_id = p_property_id
    ), raw as (
      select 'STAGING'::text storage, ph.bucket_name, ph.id::text photo_id, ph.object_key, 'photo'::text source
      from public.property_photos ph where ph.property_id = p_property_id
      union all
      select 'STAGING', ph.bucket_name, ph.id::text, ph.upload_object_key, 'upload'
      from public.property_photos ph where ph.property_id = p_property_id
      union all
      select 'APPROVED', null, ph.id::text, ph.public_object_key, 'photo public'
      from public.property_photos ph where ph.property_id = p_property_id
      union all
      select 'APPROVED', null, rp.photo_id::text, rp.public_object_key, 'revision'
      from public.property_revision_photos rp
      join public.property_revisions r on r.id = rp.revision_id
      where r.property_id = p_property_id
      union all
      select keys.storage, null, coalesce(item.value ->> 'photoId', item.value ->> 'photo_id', item.value ->> 'id'),
        keys.object_key, 'publication'
      from publication_items item
      cross join lateral (values
        ('STAGING', item.value ->> 'objectKey'), ('STAGING', item.value ->> 'object_key'),
        -- Publication copies final objects under the same key in both buckets.
        -- Temporary uploads exist only in staging, even in historical manifests.
        ('APPROVED', case when item.value ->> 'objectKey' like 'properties/' || p_property_id::text || '/uploads/%'
          then null else item.value ->> 'objectKey' end),
        ('APPROVED', case when item.value ->> 'object_key' like 'properties/' || p_property_id::text || '/uploads/%'
          then null else item.value ->> 'object_key' end),
        -- Explicit public keys remain subject to strict APPROVED validation;
        -- an upload key incorrectly recorded here is rejected, not ignored.
        ('APPROVED', item.value ->> 'publicObjectKey'), ('APPROVED', item.value ->> 'public_object_key')
      ) keys(storage, object_key)
      union all
      select item.value ->> 'storage', item.value ->> 'bucketName', item.value ->> 'photoId',
        item.value ->> 'objectKey', 'pending deletion job'
      from public.property_admin_deletion_jobs job
      cross join lateral jsonb_array_elements(job.media_manifest) item(value)
      where job.property_id = p_property_id and job.status = 'PENDING_MEDIA_CLEANUP'
    ) select * from raw where object_key is not null
  loop
    v_key := v_entry.object_key;
    -- Resolve missing historical JSON IDs by an exact stored key, never by parsing
    -- an arbitrary client key. Explicit conflicting IDs are not repaired silently.
    select count(*) into v_count from public.property_photos ph
    where ph.property_id = p_property_id and (
      (v_entry.photo_id is not null and ph.id::text = lower(v_entry.photo_id))
      or (v_entry.photo_id is null and (
        v_key in (ph.object_key, ph.upload_object_key, ph.public_object_key)
        or exists (select 1 from public.property_revision_photos rp
          join public.property_revisions r on r.id = rp.revision_id
          where rp.photo_id = ph.id and r.property_id = p_property_id and rp.public_object_key = v_key)
      ))
    );
    if v_count <> 1 then
      raise exception 'Invalid media manifest: % has no unique owned photo relationship', v_entry.source
        using errcode = '55000', detail = 'Inspect stored photo IDs and exact object-key relationships; no objects were deleted.';
    end if;
    select ph.* into v_photo from public.property_photos ph
    where ph.property_id = p_property_id and (
      (v_entry.photo_id is not null and ph.id::text = lower(v_entry.photo_id))
      or (v_entry.photo_id is null and (
        v_key in (ph.object_key, ph.upload_object_key, ph.public_object_key)
        or exists (select 1 from public.property_revision_photos rp
          join public.property_revisions r on r.id = rp.revision_id
          where rp.photo_id = ph.id and r.property_id = p_property_id and rp.public_object_key = v_key)
      ))
    );
    if v_entry.storage not in ('STAGING','APPROVED') or v_entry.storage is null
      or (v_entry.storage = 'APPROVED' and v_entry.bucket_name is not null)
      or (v_entry.storage = 'STAGING' and v_entry.bucket_name is not null and v_entry.bucket_name <> v_photo.bucket_name)
      or v_key !~ ('^properties/' || p_property_id::text || '/(final/)?' || v_photo.id::text || '\.(jpg|jpeg|png|webp)$')
        and not (v_entry.storage = 'STAGING' and v_key ~ (
          '^properties/' || p_property_id::text || '/uploads/' || v_photo.id::text
          || '/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.(jpg|jpeg|png|webp)$')) then
      raise exception 'Invalid media manifest: % contains an unowned or invalid object key', v_entry.source
        using errcode = '55000';
    end if;
    -- A legacy flat key or alternate extension is accepted only if an exact
    -- authoritative photo/revision record owns it, not merely a JSON assertion.
    if v_key !~ ('^properties/' || p_property_id::text || '/(final/|uploads/)')
       or v_key ~ '\.jpeg$' then
      if v_key not in (v_photo.object_key, coalesce(v_photo.upload_object_key,''), coalesce(v_photo.public_object_key,''))
        and not exists (select 1 from public.property_revision_photos rp
          join public.property_revisions r on r.id = rp.revision_id
          where rp.photo_id = v_photo.id and r.property_id = p_property_id and rp.public_object_key = v_key) then
        raise exception 'Invalid media manifest: historical key lacks an authoritative relationship' using errcode = '55000';
      end if;
    end if;
    v_result := v_result || jsonb_build_array(jsonb_build_object(
      'storage', v_entry.storage, 'bucketName', case when v_entry.storage = 'STAGING' then v_photo.bucket_name else null end,
      'objectKey', v_key, 'photoId', v_photo.id));
  end loop;
  return (select coalesce(jsonb_agg(entry order by entry ->> 'storage', entry ->> 'objectKey'), '[]'::jsonb)
    from (select distinct value as entry from jsonb_array_elements(v_result)) entries);
end;
$$;

create or replace function public.admin_archive_property_v1(p_property_id uuid, p_reason text)
returns void language plpgsql security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_property public.properties;
  v_blocker text;
begin
  if auth.uid() is null or coalesce(auth.jwt() ->> 'aal','') <> 'aal2'
    or not exists (select 1 from public.user_roles r join public.profiles p on p.id = r.user_id
      where r.user_id = auth.uid() and r.role = 'SUPER_ADMIN'
        and p.registration_status = 'COMPLETED' and p.account_status = 'ACTIVE') then
    raise exception 'Active AAL2 Super Admin required' using errcode = '42501';
  end if;
  if char_length(btrim(coalesce(p_reason,''))) not between 10 and 2000 then
    raise exception 'A reason of 10 to 2000 characters is required' using errcode = '22023';
  end if;
  select * into v_property from public.properties where id = p_property_id for update;
  if not found then
    -- Lost-response retries must reach the completed deletion job in prepare.
    if exists (select 1 from public.property_admin_deletion_jobs where property_id = p_property_id
      and requested_by = auth.uid() and status = 'COMPLETED') then return; end if;
    raise exception 'Property not found' using errcode = 'P0002';
  end if;
  v_blocker := public._property_permanent_delete_blocker(p_property_id);
  if v_blocker is not null then raise exception '%', v_blocker using errcode = '55000'; end if;
  if v_property.deleted_at is not null then return; end if;
  if v_property.publication_status in ('PUBLISHING','UNPUBLISHING')
    or exists (select 1 from public.property_revision_publications where property_id = p_property_id
      and status = 'PUBLISHING' and (claim_expires_at is null or claim_expires_at > clock_timestamp()))
    or exists (select 1 from public.property_photos where property_id = p_property_id and (
      (upload_status = 'PENDING' and (upload_expires_at is null or upload_expires_at > clock_timestamp()))
      or (finalization_claim_token is not null and (finalization_claimed_at is null or finalization_claimed_at > clock_timestamp() - interval '30 minutes'))
      or (cleanup_claim_token is not null and (cleanup_claimed_at is null or cleanup_claimed_at > clock_timestamp() - interval '30 minutes'))
    )) then
    raise exception 'Active upload, cleanup or publication operation; retry after it finishes' using errcode = '55000';
  end if;
  update public.properties set deleted_at = clock_timestamp(), listing_status = 'NOT_LISTED',
    publication_status = 'NOT_PUBLISHED' where id = p_property_id;
  insert into public.property_status_history(property_id,actor_user_id,action_type,previous_status,new_status,reason)
    values(p_property_id,auth.uid(),'ADMIN_ARCHIVED',v_property.approval_status,'ARCHIVED',btrim(p_reason));
end;
$$;

-- Append-only history can be removed ONLY inside the service finalizer's
-- transaction for the durable, authorized deletion job. Owners cannot set this
-- service-role condition, including via a legacy SECURITY DEFINER RPC.
create or replace function public.prevent_property_history_mutation()
returns trigger language plpgsql security definer set search_path = pg_catalog, public, auth
as $$
begin
  if tg_op = 'DELETE' and auth.role() = 'service_role' and exists (
    select 1 from public.property_admin_deletion_jobs job
    where job.id::text = current_setting('app.property_delete_job', true)
      and job.property_id = old.property_id and job.status = 'PENDING_MEDIA_CLEANUP'
  ) then return old; end if;
  raise exception 'Property status history is append-only';
end;
$$;

create or replace function public._guard_property_permanent_delete()
returns trigger language plpgsql security definer set search_path = pg_catalog, public, auth
as $$
begin
  if auth.role() = 'service_role' and old.deleted_at is not null and exists (
    select 1 from public.property_admin_deletion_jobs job
    where job.id::text = current_setting('app.property_delete_job', true)
      and job.property_id = old.id and job.status = 'PENDING_MEDIA_CLEANUP'
  ) then return old; end if;
  raise exception 'Permanent property deletion requires the authorized media cleanup workflow' using errcode = '42501';
end;
$$;
create trigger property_permanent_delete_guard before delete on public.properties
for each row execute function public._guard_property_permanent_delete();


create or replace function public._guard_property_dependency_insert()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_property_id uuid;
  v_deleted_at timestamptz;
  v_row jsonb := to_jsonb(new);
begin
  if tg_table_name = 'property_revision_photos' then
    select revision.property_id into v_property_id
    from public.property_revisions revision
    where revision.id = nullif(v_row ->> tg_argv[0], '')::uuid;
  else
    v_property_id := nullif(v_row ->> tg_argv[0], '')::uuid;
  end if;

  if v_property_id is null then
    return new;
  end if;

  select property.deleted_at into v_deleted_at
  from public.properties property
  where property.id = v_property_id
  for update;

  if not found then
    return new;
  end if;

  if exists (
    select 1
    from public.property_admin_deletion_jobs job
    where job.property_id = v_property_id
      and job.status = 'PENDING_MEDIA_CLEANUP'
  ) then
    raise exception 'Property deletion is in progress' using errcode = '55000';
  end if;

  if v_deleted_at is not null
    and not (
      tg_table_name = 'property_status_history'
      and coalesce(v_row ->> 'action_type', '') in ('OWNER_ARCHIVED', 'DRAFT_DELETED', 'ADMIN_ARCHIVED')
    ) then
    raise exception 'Archived properties cannot receive new dependent records'
      using errcode = '55000';
  end if;

  return new;
end;
$$;

create or replace function public.admin_prepare_property_permanent_delete_v1(
  p_property_id uuid,
  p_reason text
)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_user_id uuid := auth.uid();
  v_property public.properties;
  v_job public.property_admin_deletion_jobs;
  v_blocker text;
  v_manifest jsonb;
  v_media jsonb;
  v_photo_id text;
  v_object_key text;
  v_storage text;
begin
  if v_user_id is null
    or coalesce(auth.jwt() ->> 'aal', '') <> 'aal2'
    or not exists (
      select 1
      from public.user_roles r
      join public.profiles profile on profile.id = r.user_id
      where r.user_id = v_user_id
        and r.role = 'SUPER_ADMIN'
        and profile.registration_status = 'COMPLETED'
        and profile.account_status = 'ACTIVE'
    ) then
    raise exception 'Active AAL2 Super Admin required' using errcode = '42501';
  end if;
  if p_property_id is null
    or char_length(btrim(coalesce(p_reason, ''))) not between 10 and 2000 then
    raise exception 'Property id and a deletion reason of 10 to 2000 characters are required'
      using errcode = '22023';
  end if;

  select p.* into v_property
  from public.properties p
  where p.id = p_property_id
  for update;
  if not found then
    select job.* into v_job
    from public.property_admin_deletion_jobs job
    where job.property_id = p_property_id
      and job.requested_by = v_user_id
      and job.status = 'COMPLETED'
    order by job.completed_at desc
    limit 1
    for update;
    if found then
      return jsonb_build_object(
        'jobId', v_job.id,
        'propertyId', p_property_id,
        'propertyCode', v_job.property_code,
        'mediaManifest', v_job.media_manifest, 'status', v_job.status
      );
    end if;
    raise exception 'Property not found' using errcode = 'P0002';
  end if;
  if v_property.deleted_at is null then
    raise exception 'Archive the property before permanent deletion' using errcode = '55000';
  end if;
  if exists (select 1 from public.property_photos where property_id = p_property_id and (
    (upload_expires_at > clock_timestamp())
    or (finalization_claim_token is not null and (finalization_claimed_at is null or finalization_claimed_at > clock_timestamp() - interval '30 minutes'))
    or (cleanup_claim_token is not null and (cleanup_claimed_at is null or cleanup_claimed_at > clock_timestamp() - interval '30 minutes'))
  )) then
    raise exception 'Active upload or cleanup operation; retry after it finishes' using errcode = '55000';
  end if;
  update public.property_revision_publications publication
  set status = 'FAILED',
      claim_token = null,
      claim_expires_at = null,
      last_error_code = 'property_archived',
      last_error_message = 'Expired publication claim cancelled for archived property',
      updated_at = clock_timestamp()
  where publication.property_id = p_property_id
    and publication.status = 'PUBLISHING'
    and (
      publication.claim_expires_at is null
      or publication.claim_expires_at <= clock_timestamp()
    );
  if exists (
    select 1
    from public.property_photos photo
    where photo.property_id = p_property_id
      and photo.upload_status = 'PENDING'
      and (
        photo.upload_expires_at is null
        or photo.upload_expires_at > clock_timestamp()
        or (
          photo.finalization_claim_token is not null
          and (
            photo.finalization_claimed_at is null
            or photo.finalization_claimed_at > clock_timestamp() - interval '30 minutes'
          )
        )
      )
  ) then
    raise exception 'Active property photo uploads must finish before permanent deletion'
      using errcode = '55000';
  end if;
  if exists (
    select 1
    from public.property_revision_publications publication
    where publication.property_id = p_property_id
      and publication.status = 'PUBLISHING'
  ) then
    raise exception 'Property publication must finish before permanent deletion'
      using errcode = '55000';
  end if;

  v_blocker := public._property_permanent_delete_blocker(p_property_id);
  if v_blocker is not null then
    raise exception '%', v_blocker using errcode = '55000';
  end if;

  select job.* into v_job
  from public.property_admin_deletion_jobs job
  where job.property_id = p_property_id
    and job.status = 'PENDING_MEDIA_CLEANUP'
  for update;
  if found then
    v_manifest := public._property_delete_media_manifest(p_property_id);
    update public.property_admin_deletion_jobs set media_manifest = v_manifest
      where id = v_job.id returning * into v_job;
    return jsonb_build_object(
      'jobId', v_job.id,
      'propertyId', p_property_id,
      'propertyCode', v_job.property_code,
      'mediaManifest', v_job.media_manifest
    );
  end if;

  v_manifest := public._property_delete_media_manifest(p_property_id);

  insert into public.property_admin_deletion_jobs(
    property_id, property_code, requested_by, reason, media_manifest
  ) values (
    p_property_id, v_property.property_code, v_user_id, btrim(p_reason), v_manifest
  )
  returning * into v_job;

  return jsonb_build_object(
    'jobId', v_job.id,
    'propertyId', p_property_id,
    'propertyCode', v_job.property_code,
    'mediaManifest', v_job.media_manifest
  );
end;
$$;

create or replace function public.service_complete_property_permanent_delete_v1(
  p_job_id uuid,
  p_admin_user_id uuid,
  p_admin_aal text
)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_job public.property_admin_deletion_jobs;
  v_property public.properties;
  v_blocker text;
begin
  if coalesce(auth.role(), '') <> 'service_role'
    or p_admin_user_id is null
    or p_admin_aal is distinct from 'aal2'
    or not exists (
      select 1
      from public.user_roles r
      join public.profiles profile on profile.id = r.user_id
      where r.user_id = p_admin_user_id
        and r.role = 'SUPER_ADMIN'
        and profile.registration_status = 'COMPLETED'
        and profile.account_status = 'ACTIVE'
    ) then
    raise exception 'Active AAL2 Super Admin required' using errcode = '42501';
  end if;

  select job.* into v_job
  from public.property_admin_deletion_jobs job
  where job.id = p_job_id;
  if not found then
    raise exception 'Deletion request not found' using errcode = 'P0002';
  end if;
  if v_job.status = 'COMPLETED' then
    return;
  end if;

  select p.* into v_property
  from public.properties p
  where p.id = v_job.property_id
  for update;
  if not found then
    select job.* into v_job
    from public.property_admin_deletion_jobs job
    where job.id = p_job_id
    for update;
    if found and v_job.status = 'COMPLETED' then
      return;
    end if;
    raise exception 'Archived property is no longer available' using errcode = '40001';
  end if;

  select job.* into v_job
  from public.property_admin_deletion_jobs job
  where job.id = p_job_id
  for update;
  if not found then
    raise exception 'Deletion request not found' using errcode = 'P0002';
  end if;
  if v_job.status = 'COMPLETED' then
    return;
  end if;
  if v_job.status <> 'PENDING_MEDIA_CLEANUP' or v_property.deleted_at is null then
    raise exception 'Archived property is no longer available' using errcode = '40001';
  end if;

  v_blocker := public._property_permanent_delete_blocker(v_property.id);
  if v_blocker is not null then
    raise exception '%', v_blocker using errcode = '55000';
  end if;

  perform set_config('app.property_delete_job', v_job.id::text, true);

  -- M15 defines these pointers with ON DELETE SET NULL. Clear them together
  -- before deleting revisions so pointer validation never sees dangling peers.
  update public.properties
  set approved_revision_id = null, pending_revision_id = null, draft_revision_id = null
  where id = v_property.id
    and (approved_revision_id is not null or pending_revision_id is not null or draft_revision_id is not null);
  -- The revision self-reference uses NO ACTION. Clear only this property's
  -- revision ancestry after the cross-property dependency check above.
  update public.property_revisions
  set base_revision_id = null
  where property_id = v_property.id and base_revision_id is not null;

  delete from public.property_revision_photos revision_photo
  using public.property_revisions revision
  where revision_photo.revision_id = revision.id
    and revision.property_id = v_property.id;
  delete from public.property_revision_publications
  where property_id = v_property.id;
  delete from public.property_photos
  where property_id = v_property.id;
  delete from public.property_revisions
  where property_id = v_property.id;
  delete from public.property_verification_requests
  where property_id = v_property.id;
  delete from public.property_status_history
  where property_id = v_property.id;
  delete from public.property_amenity_settings
  where property_id = v_property.id;
  delete from public.property_service_timings
  where property_id = v_property.id;
  delete from public.property_custom_rules
  where property_id = v_property.id;
  delete from public.property_nearby_facilities
  where property_id = v_property.id;
  delete from public.property_food_menus
  where property_id = v_property.id;
  delete from public.property_rules
  where property_id = v_property.id;
  delete from public.property_amenities
  where property_id = v_property.id;
  delete from public.property_food_settings
  where property_id = v_property.id;
  delete from public.property_locations
  where property_id = v_property.id;
  delete from public.properties
  where id = v_property.id;

  update public.property_admin_deletion_jobs
  set status = 'COMPLETED',
      completed_at = clock_timestamp()
  where id = v_job.id;
end;
$$;


revoke all on function public._property_delete_media_manifest(uuid) from public, anon, authenticated;
revoke all on function public.admin_archive_property_v1(uuid,text) from public, anon;
grant execute on function public.admin_archive_property_v1(uuid,text) to authenticated;
revoke all on function public._guard_property_permanent_delete() from public, anon, authenticated;
revoke all on function public.prevent_property_history_mutation() from public, anon, authenticated;
revoke all on function public.admin_prepare_property_permanent_delete_v1(uuid,text) from public, anon;
grant execute on function public.admin_prepare_property_permanent_delete_v1(uuid,text) to authenticated;
revoke all on function public.service_complete_property_permanent_delete_v1(uuid,uuid,text) from public, anon, authenticated;
grant execute on function public.service_complete_property_permanent_delete_v1(uuid,uuid,text) to service_role;

create or replace function public._guard_archived_property_mutation()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
begin
  -- Only the authorized finalizer's transaction may clear revision pointers.
  -- All other fields (apart from the normal touch timestamp) must be unchanged.
  if auth.role() = 'service_role' and old.deleted_at is not null
    and new.approved_revision_id is null
    and new.pending_revision_id is null
    and new.draft_revision_id is null
    and (to_jsonb(new) - array['approved_revision_id','pending_revision_id','draft_revision_id','updated_at'])
      is not distinct from
        (to_jsonb(old) - array['approved_revision_id','pending_revision_id','draft_revision_id','updated_at'])
    and exists (
      select 1 from public.property_admin_deletion_jobs job
      where job.id::text = current_setting('app.property_delete_job', true)
        and job.property_id = old.id and job.status = 'PENDING_MEDIA_CLEANUP'
    ) then
    return new;
  end if;

  if exists (
    select 1 from public.property_admin_deletion_jobs job
    where job.property_id = old.id and job.status = 'PENDING_MEDIA_CLEANUP'
  ) then
    raise exception 'Property deletion is in progress' using errcode = '55000';
  end if;
  if old.deleted_at is not null and (
    new.deleted_at is null
    or (to_jsonb(new) - 'updated_at') is distinct from (to_jsonb(old) - 'updated_at')
  ) then
    raise exception 'Archived properties cannot be modified or republished' using errcode = '55000';
  end if;
  return new;
end;
$$;

revoke all on function public._guard_archived_property_mutation() from public, anon, authenticated;

create or replace function public._guard_property_dependency_update()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_old_id uuid;
  v_new_id uuid;
  v_property_id uuid;
  v_deleted_at timestamptz;
  v_old_row jsonb := to_jsonb(old);
  v_new_row jsonb := to_jsonb(new);
begin
  -- Permit only ancestry clearing for this archived property's active service
  -- deletion job. This is not a general exception for revision updates.
  if tg_table_name = 'property_revisions' and auth.role() = 'service_role'
    and v_new_row ->> 'base_revision_id' is null
    and (v_old_row - array['base_revision_id','updated_at'])
      is not distinct from (v_new_row - array['base_revision_id','updated_at'])
    and exists (
      select 1 from public.property_admin_deletion_jobs job
      join public.properties p on p.id = job.property_id
      where job.id::text = current_setting('app.property_delete_job', true)
        and job.property_id::text = (v_old_row ->> 'property_id')
        and job.status = 'PENDING_MEDIA_CLEANUP' and p.deleted_at is not null
    ) then
    return new;
  end if;
  -- ON DELETE SET NULL on a photo replacement may update a sibling during
  -- finalization. Allow only that FK cleanup, only within the service job.
  if tg_table_name = 'property_photos' and auth.role() = 'service_role'
    and v_new_row ->> 'replaces_photo_id' is null
    and (v_old_row - 'replaces_photo_id') is not distinct from (v_new_row - 'replaces_photo_id')
    and exists (select 1 from public.property_admin_deletion_jobs job
      where job.id::text = current_setting('app.property_delete_job', true)
        and job.property_id::text = v_old_row ->> 'property_id' and job.status = 'PENDING_MEDIA_CLEANUP') then
    return new;
  end if;
  if tg_table_name = 'property_revision_photos' then
    select revision.property_id into v_old_id
    from public.property_revisions revision
    where revision.id = nullif(v_old_row ->> tg_argv[0], '')::uuid;
    select revision.property_id into v_new_id
    from public.property_revisions revision
    where revision.id = nullif(v_new_row ->> tg_argv[0], '')::uuid;
  else
    v_old_id := nullif(v_old_row ->> tg_argv[0], '')::uuid;
    v_new_id := nullif(v_new_row ->> tg_argv[0], '')::uuid;
  end if;

  for v_property_id in
    select distinct ids.property_id
    from unnest(array[v_old_id, v_new_id]) as ids(property_id)
    where ids.property_id is not null
    order by ids.property_id
  loop
    select property.deleted_at into v_deleted_at
    from public.properties property
    where property.id = v_property_id
    for update;
    if not found then
      continue;
    end if;

    if exists (
      select 1
      from public.property_admin_deletion_jobs job
      where job.property_id = v_property_id
        and job.status = 'PENDING_MEDIA_CLEANUP'
    ) then
      raise exception 'Property deletion is in progress'
        using errcode = '55000';
    end if;

    if v_deleted_at is not null and not (
      (
        tg_table_name = 'property_revision_publications'
        and v_old_row ->> 'status' = 'PUBLISHING'
        and v_new_row ->> 'status' = 'FAILED'
        and (v_old_row - array[
          'status', 'claim_token', 'claim_expires_at',
          'last_error_code', 'last_error_message', 'updated_at'
        ]) is not distinct from (v_new_row - array[
          'status', 'claim_token', 'claim_expires_at',
          'last_error_code', 'last_error_message', 'updated_at'
        ])
      )
      or (
        tg_table_name = 'property_photos'
        and (
          (
            v_old_row ->> 'upload_status' = 'VERIFIED'
            and v_new_row ->> 'upload_status' = 'VERIFIED'
            and v_old_row ->> 'cleanup_upload_only' = 'true'
            and (v_old_row - array[
              'cleanup_upload_only', 'cleanup_first_pass_at', 'cleanup_claimed_at',
              'cleanup_claim_token', 'cleanup_attempts', 'upload_expires_at',
              'upload_object_key'
            ]) is not distinct from (v_new_row - array[
              'cleanup_upload_only', 'cleanup_first_pass_at', 'cleanup_claimed_at',
              'cleanup_claim_token', 'cleanup_attempts', 'upload_expires_at',
              'upload_object_key'
            ])
          )
          or (
            v_old_row ->> 'upload_status' in ('PENDING', 'FAILED', 'DELETED', 'DELETE_PENDING')
            and v_new_row ->> 'upload_status' in ('DELETE_PENDING', 'FAILED', 'DELETED')
            and (v_old_row - array[
              'upload_status', 'cleanup_as', 'cleanup_upload_only',
              'cleanup_first_pass_at', 'cleanup_claimed_at', 'cleanup_claim_token',
              'cleanup_attempts', 'finalization_claim_token', 'finalization_claimed_at',
              'upload_expires_at', 'upload_object_key', 'media_url', 'is_cover'
            ]) is not distinct from (v_new_row - array[
              'upload_status', 'cleanup_as', 'cleanup_upload_only',
              'cleanup_first_pass_at', 'cleanup_claimed_at', 'cleanup_claim_token',
              'cleanup_attempts', 'finalization_claim_token', 'finalization_claimed_at',
              'upload_expires_at', 'upload_object_key', 'media_url', 'is_cover'
            ])
          )
          or (
            v_old_row ->> 'upload_status' = 'VERIFIED'
            and v_new_row ->> 'upload_status' = 'VERIFIED'
            and (v_old_row - array['sort_order', 'is_cover'])
              is not distinct from (v_new_row - array['sort_order', 'is_cover'])
            and exists (
              select 1
              from public.property_photos cleanup_photo
              where cleanup_photo.property_id = v_property_id
                and (
                  cleanup_photo.cleanup_first_pass_at is not null
                  or (
                    cleanup_photo.upload_status in ('FAILED', 'DELETED')
                    and cleanup_photo.upload_expires_at is null
                  )
                )
            )
          )
        )
      )
    ) then
      raise exception 'Archived properties cannot be edited' using errcode = '55000';
    end if;
  end loop;

  return new;
end;
$$;

create or replace function public._property_permanent_delete_blocker(p_property_id uuid)
returns text
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_reference record;
  v_has_records boolean;
  v_managed_tables text[] := array[
    'property_admin_deletion_jobs',
    'property_locations',
    'property_photos',
    'property_amenities',
    'property_food_settings',
    'property_verification_requests',
    'property_status_history',
    'property_food_menus',
    'property_rules',
    'property_nearby_facilities',
    'property_amenity_settings',
    'property_service_timings',
    'property_custom_rules',
    'property_revisions',
    'property_revision_photos',
    'property_revision_publications'
  ];
begin
  if exists (select 1 from public.properties child join public.property_revisions parent
      on parent.id in (child.approved_revision_id, child.pending_revision_id, child.draft_revision_id)
      where parent.property_id = p_property_id and child.id <> p_property_id)
    or exists (select 1 from public.property_photos child join public.property_photos parent on parent.id = child.replaces_photo_id
      where parent.property_id = p_property_id and child.property_id <> p_property_id)
    or exists (select 1 from public.property_photos child join public.property_revisions parent on parent.id = child.revision_id
      where parent.property_id = p_property_id and child.property_id <> p_property_id)
    or exists (select 1 from public.property_revisions child join public.property_revisions parent on parent.id = child.base_revision_id
      where parent.property_id = p_property_id and child.property_id <> p_property_id)
    or exists (select 1 from public.property_revision_photos rp join public.property_photos ph on ph.id = rp.photo_id
      join public.property_revisions r on r.id = rp.revision_id
      where ph.property_id = p_property_id and r.property_id <> p_property_id) then
    return 'Cross-property media or revision dependencies require review before permanent deletion.';
  end if;
  select child_ns.nspname as schema_name, child.relname as table_name into v_reference
  from pg_constraint fk
  join pg_class parent on parent.oid = fk.confrelid
  join pg_namespace parent_ns on parent_ns.oid = parent.relnamespace
  join pg_class child on child.oid = fk.conrelid
  join pg_namespace child_ns on child_ns.oid = child.relnamespace
  where fk.contype = 'f' and parent_ns.nspname = 'public'
    and parent.relname = any(v_managed_tables)
    and not (child_ns.nspname = 'public' and child.relname = any(v_managed_tables))
    -- Known M15 pointer FKs are cleared by the finalizer, with cross-property
    -- references blocked above. Do not exempt any other properties-table FK.
    and not (
      fk.conrelid = 'public.properties'::regclass
      and fk.confrelid = 'public.property_revisions'::regclass
      and cardinality(fk.conkey) = 1 and cardinality(fk.confkey) = 1
      and exists (select 1 from pg_attribute a
        where a.attrelid = fk.conrelid and a.attnum = fk.conkey[1]
          and a.attname in ('approved_revision_id','pending_revision_id','draft_revision_id'))
      and exists (select 1 from pg_attribute a
        where a.attrelid = fk.confrelid and a.attnum = fk.confkey[1] and a.attname = 'id')
    )
  limit 1;
  if found then
    return format('Protected dependency %I.%I references property history/media; deletion requires dependency review.', v_reference.schema_name, v_reference.table_name);
  end if;
  for v_reference in
    select distinct dependency.schema_name, dependency.table_name, dependency.column_name
    from (
      select child_ns.nspname as schema_name,
        child.relname as table_name,
        child_column.attname as column_name
      from pg_constraint fk
      join pg_class child on child.oid = fk.conrelid
      join pg_namespace child_ns on child_ns.oid = child.relnamespace
      join pg_attribute child_column
        on child_column.attrelid = child.oid
        and child_column.attnum = fk.conkey[1]
      where fk.contype = 'f'
        and fk.confrelid = 'public.properties'::regclass
        and cardinality(fk.conkey) = 1
        and child_ns.nspname = 'public'
      union
      select table_ns.nspname, table_class.relname, table_column.attname
      from pg_class table_class
      join pg_namespace table_ns on table_ns.oid = table_class.relnamespace
      join pg_attribute table_column on table_column.attrelid = table_class.oid
      where table_ns.nspname = 'public'
        and table_class.relkind in ('r', 'p')
        and table_column.attnum > 0
        and not table_column.attisdropped
        and table_column.attname = 'property_id'
        and table_column.atttypid = 'uuid'::regtype
    ) dependency
    where not (dependency.table_name = any(v_managed_tables))
  loop
    execute format(
      'select exists (select 1 from %I.%I where %I = $1)',
      v_reference.schema_name,
      v_reference.table_name,
      v_reference.column_name
    ) into v_has_records using p_property_id;
    if v_has_records then
      return format(
        'Dependent records exist in %I.%I; permanent deletion is blocked.',
        v_reference.schema_name,
        v_reference.table_name
      );
    end if;
  end loop;
  return null;
end;
$$;

notify pgrst, 'reload schema';
commit;
