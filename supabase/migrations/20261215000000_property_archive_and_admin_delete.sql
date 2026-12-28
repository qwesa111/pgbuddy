begin;

create table if not exists public.property_admin_deletion_jobs (
  id uuid primary key default gen_random_uuid(),
  property_id uuid not null,
  property_code text not null,
  requested_by uuid not null references public.profiles(id),
  reason text not null,
  media_manifest jsonb not null default '[]'::jsonb,
  status text not null default 'PENDING_MEDIA_CLEANUP'
    check (status in ('PENDING_MEDIA_CLEANUP', 'COMPLETED')),
  created_at timestamptz not null default now(),
  completed_at timestamptz,
  constraint property_admin_deletion_manifest_array
    check (jsonb_typeof(media_manifest) = 'array'),
  constraint property_admin_deletion_reason_length
    check (char_length(btrim(reason)) between 10 and 2000)
);

create unique index if not exists property_admin_deletion_one_pending_idx
  on public.property_admin_deletion_jobs(property_id)
  where status = 'PENDING_MEDIA_CLEANUP';

alter table public.property_admin_deletion_jobs enable row level security;
revoke all on public.property_admin_deletion_jobs from public, anon, authenticated;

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

revoke all on function public._property_permanent_delete_blocker(uuid)
  from public, anon, authenticated;

create or replace function public._guard_archived_property_mutation()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
begin
  if exists (
    select 1
    from public.property_admin_deletion_jobs job
    where job.property_id = old.id
      and job.status = 'PENDING_MEDIA_CLEANUP'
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

revoke all on function public._guard_archived_property_mutation()
  from public, anon, authenticated;

drop trigger if exists property_archived_mutation_guard on public.properties;
create trigger property_archived_mutation_guard
before update on public.properties
for each row execute function public._guard_archived_property_mutation();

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
      and coalesce(v_row ->> 'action_type', '') in ('OWNER_ARCHIVED', 'DRAFT_DELETED')
    ) then
    raise exception 'Archived properties cannot receive new dependent records'
      using errcode = '55000';
  end if;

  return new;
end;
$$;

revoke all on function public._guard_property_dependency_insert()
  from public, anon, authenticated;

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
    where property.id = v_property_id;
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

revoke all on function public._guard_property_dependency_update()
  from public, anon, authenticated;

do $$
declare
  v_dependency record;
  v_trigger_name text;
begin
  for v_dependency in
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
    where dependency.table_name not in ('properties', 'property_admin_deletion_jobs')
  loop
    v_trigger_name := 'property_delete_insert_guard_' || substr(md5(v_dependency.column_name), 1, 10);
    execute format(
      'drop trigger if exists %I on %I.%I',
      v_trigger_name, v_dependency.schema_name, v_dependency.table_name
    );
    execute format(
      'create trigger %I before insert on %I.%I for each row '
      'execute function public._guard_property_dependency_insert(%L)',
      v_trigger_name, v_dependency.schema_name, v_dependency.table_name, v_dependency.column_name
    );
    execute format(
      'drop trigger if exists %I on %I.%I',
      v_trigger_name || '_update', v_dependency.schema_name, v_dependency.table_name
    );
    execute format(
      'create trigger %I before update on %I.%I for each row '
      'execute function public._guard_property_dependency_update(%L)',
      v_trigger_name || '_update', v_dependency.schema_name, v_dependency.table_name, v_dependency.column_name
    );
  end loop;

  if to_regclass('public.property_revision_photos') is not null then
    drop trigger if exists property_delete_insert_guard_revision
      on public.property_revision_photos;
    create trigger property_delete_insert_guard_revision
    before insert on public.property_revision_photos
    for each row execute function public._guard_property_dependency_insert('revision_id');
    drop trigger if exists property_delete_update_guard_revision
      on public.property_revision_photos;
    create trigger property_delete_update_guard_revision
    before update on public.property_revision_photos
    for each row execute function public._guard_property_dependency_update('revision_id');
  end if;
end;
$$;

create or replace function public.owner_archive_property(p_property_id uuid)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_user_id uuid := auth.uid();
  v_property public.properties;
begin
  if v_user_id is null or not exists (
    select 1
    from public.user_roles r
    join public.profiles profile on profile.id = r.user_id
    where r.user_id = v_user_id
      and r.role = 'OWNER'
      and profile.registration_status = 'COMPLETED'
      and profile.account_status = 'ACTIVE'
  ) then
    raise exception 'Active Owner account required' using errcode = '42501';
  end if;

  select p.* into v_property
  from public.properties p
  where p.id = p_property_id
    and p.owner_id = v_user_id
  for update;
  if not found then
    raise exception 'Property not found or not owned by this account' using errcode = '42501';
  end if;
  if v_property.deleted_at is not null then
    return;
  end if;

  update public.properties
  set deleted_at = clock_timestamp(),
      listing_status = 'NOT_LISTED',
      publication_status = 'NOT_PUBLISHED',
      updated_at = clock_timestamp()
  where id = p_property_id;

  insert into public.property_status_history(
    property_id, actor_user_id, action_type, previous_status, new_status, reason
  ) values (
    p_property_id, v_user_id, 'OWNER_ARCHIVED',
    v_property.approval_status, 'ARCHIVED', 'Owner archived property'
  );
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
        'mediaManifest', v_job.media_manifest
      );
    end if;
    raise exception 'Property not found' using errcode = 'P0002';
  end if;
  if v_property.deleted_at is null then
    raise exception 'Archive the property before permanent deletion' using errcode = '55000';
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
    return jsonb_build_object(
      'jobId', v_job.id,
      'propertyId', p_property_id,
      'propertyCode', v_job.property_code,
      'mediaManifest', v_job.media_manifest
    );
  end if;

  select coalesce(jsonb_agg(
    jsonb_build_object(
      'storage', media.storage,
      'bucketName', media.bucket_name,
      'objectKey', media.object_key,
      'photoId', media.photo_id
    )
    order by media.storage, media.object_key
  ), '[]'::jsonb)
  into v_manifest
  from (
    select 'STAGING'::text as storage, photo.bucket_name, photo.object_key, photo.id::text as photo_id
    from public.property_photos photo
    where photo.property_id = p_property_id and photo.object_key is not null
    union
    select 'STAGING', photo.bucket_name, photo.upload_object_key, photo.id::text
    from public.property_photos photo
    where photo.property_id = p_property_id and photo.upload_object_key is not null
    union
    select 'APPROVED', null::text, photo.public_object_key, photo.id::text
    from public.property_photos photo
    where photo.property_id = p_property_id and photo.public_object_key is not null
    union
    select 'APPROVED', null::text, revision_photo.public_object_key, revision_photo.photo_id::text
    from public.property_revision_photos revision_photo
    join public.property_revisions revision on revision.id = revision_photo.revision_id
    where revision.property_id = p_property_id and revision_photo.public_object_key is not null
    union
    select 'STAGING', photo.bucket_name, item.value ->> 'objectKey',
      coalesce(item.value ->> 'photoId', item.value ->> 'photo_id')
    from public.property_revision_publications publication
    cross join lateral jsonb_array_elements(publication.media_manifest) item(value)
    left join public.property_photos photo
      on photo.id::text = coalesce(item.value ->> 'photoId', item.value ->> 'photo_id')
    where publication.property_id = p_property_id
      and item.value ->> 'objectKey' is not null
    union
    select 'APPROVED', null::text, item.value ->> 'objectKey',
      coalesce(item.value ->> 'photoId', item.value ->> 'photo_id')
    from public.property_revision_publications publication
    cross join lateral jsonb_array_elements(publication.media_manifest) item(value)
    where publication.property_id = p_property_id
      and item.value ->> 'objectKey' is not null
    union
    select 'APPROVED', null::text,
      coalesce(item.value ->> 'publicObjectKey', item.value ->> 'public_object_key'),
      coalesce(item.value ->> 'photoId', item.value ->> 'photo_id')
    from public.property_revision_publications publication
    cross join lateral jsonb_array_elements(publication.media_manifest) item(value)
    where publication.property_id = p_property_id
      and coalesce(item.value ->> 'publicObjectKey', item.value ->> 'public_object_key') is not null
    union
    select 'APPROVED', null::text, item.value ->> 'public_object_key',
      coalesce(item.value ->> 'photoId', item.value ->> 'photo_id')
    from public.property_revision_publications publication
    cross join lateral jsonb_array_elements(publication.published_media) item(value)
    where publication.property_id = p_property_id
      and item.value ->> 'public_object_key' is not null
  ) media;

  for v_media in
    select item.value from jsonb_array_elements(v_manifest) item(value)
  loop
    v_storage := v_media ->> 'storage';
    v_photo_id := v_media ->> 'photoId';
    v_object_key := v_media ->> 'objectKey';
    if coalesce(v_photo_id, '') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
      or (
        v_storage = 'STAGING'
        and coalesce(v_object_key, '') !~ (
          '^properties/' || p_property_id::text
          || '/(final/' || v_photo_id || '\.(jpg|png|webp)|uploads/'
          || v_photo_id || '/[0-9a-f-]{36}\.(jpg|png|webp))$'
        )
      )
      or (
        v_storage = 'APPROVED'
        and coalesce(v_object_key, '') !~ (
          '^properties/' || p_property_id::text
          || '/final/' || v_photo_id || '\.(jpg|png|webp)$'
        )
      )
      or coalesce(v_storage, '') not in ('STAGING', 'APPROVED') then
      raise exception 'Property media manifest contains an unowned or invalid object key'
        using errcode = '55000';
    end if;
  end loop;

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

  delete from public.property_revision_photos revision_photo
  using public.property_revisions revision
  where revision_photo.revision_id = revision.id
    and revision.property_id = v_property.id;
  delete from public.property_revision_publications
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
  delete from public.property_photos
  where property_id = v_property.id;
  delete from public.properties
  where id = v_property.id;

  update public.property_admin_deletion_jobs
  set status = 'COMPLETED',
      completed_at = clock_timestamp()
  where id = v_job.id;
end;
$$;

create or replace function public.admin_list_property_revisions_v2(
  p_limit integer default 20,
  p_offset integer default 0,
  p_search text default null,
  p_status text default null,
  p_request_type text default null,
  p_city text default null,
  p_category text default null,
  p_location_status text default null,
  p_submitted_after timestamptz default null,
  p_submitted_before timestamptz default null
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
  if v_user_id is null or coalesce(auth.jwt() ->> 'aal', '') <> 'aal2'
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
  if p_limit is null or p_offset is null or p_limit not between 1 and 50 or p_offset < 0 then
    raise exception 'Invalid pagination' using errcode = '22023';
  end if;
  if p_status is not null and p_status not in (
    'DRAFT', 'PENDING_APPROVAL', 'UNDER_REVIEW', 'CORRECTIONS_REQUIRED',
    'RESUBMITTED', 'APPROVED', 'REJECTED', 'SUSPENDED', 'ARCHIVED'
  ) then
    raise exception 'Invalid property status' using errcode = '22023';
  end if;
  if p_request_type is not null
    and p_request_type not in ('NEW_PROPERTY', 'PROPERTY_UPDATE') then
    raise exception 'Invalid request type' using errcode = '22023';
  end if;
  if p_location_status is not null and p_location_status not in (
    'NOT_SUBMITTED', 'PENDING_VERIFICATION', 'VERIFIED',
    'CORRECTIONS_REQUIRED', 'REJECTED', 'REVERIFICATION_REQUIRED'
  ) then
    raise exception 'Invalid location status' using errcode = '22023';
  end if;
  if p_category is not null and p_category not in (
    'Men''s PG', 'Women''s PG', 'Co-living'
  ) then
    raise exception 'Invalid property category' using errcode = '22023';
  end if;
  if p_submitted_after is not null and p_submitted_before is not null
    and p_submitted_after >= p_submitted_before then
    raise exception 'Invalid submitted date range' using errcode = '22023';
  end if;

  with property_rows as (
    select
      p.id as property_id,
      coalesce(verification_request.submitted_at, revision.submitted_at, p.submitted_at, p.created_at) as sort_at,
      case
        when p.deleted_at is not null then 'ARCHIVED'
        when p.approval_status = 'SUSPENDED' then 'SUSPENDED'
        when revision.request_type = 'PROPERTY_UPDATE'
          and revision.status in (
            'PENDING_APPROVAL', 'UNDER_REVIEW', 'CORRECTIONS_REQUIRED', 'RESUBMITTED'
          ) then revision.status
        else coalesce(revision.status, p.approval_status)
      end as filter_status,
      revision.request_type,
      coalesce(verification_request.submitted_at, revision.submitted_at, p.submitted_at, p.created_at)
        as filter_submitted_at,
      coalesce(revision.snapshot ->> 'property_name', p.property_name) as filter_property_name,
      coalesce(revision.snapshot ->> 'property_category', p.property_category) as filter_category,
      coalesce(location.city, revision.snapshot -> 'location' ->> 'city') as filter_city,
      coalesce(location.locality, revision.snapshot -> 'location' ->> 'locality') as filter_locality,
      owner_profile.full_name as filter_owner_name,
      p.property_code,
      revision.id as revision_id,
      revision.revision_number,
      revision.submitted_at as revision_submitted_at,
      p.current_submission_version,
      p.deleted_at,
      p.submitted_at as property_submitted_at,
      coalesce(location.verification_status, 'NOT_SUBMITTED') as location_verification_status,
      owner_profile.mobile_number as owner_mobile,
      owner_auth.email as owner_email,
      verification_request.id as pending_request_id,
      verification_request.submission_version as pending_request_version,
      verification_request.review_status as pending_request_status,
      verification_request.submitted_at as pending_request_submitted_at,
      verification_request.review_reason as pending_request_review_reason,
      verification_request.correction_notes as pending_request_correction_notes
    from public.properties p
    left join lateral (
      select candidate.*
      from public.property_revisions candidate
      where candidate.property_id = p.id
      order by
        case
          when candidate.id = p.pending_revision_id then 0
          when candidate.request_type = 'PROPERTY_UPDATE'
            and candidate.status in (
              'PENDING_APPROVAL', 'UNDER_REVIEW', 'CORRECTIONS_REQUIRED', 'RESUBMITTED'
            ) then 1
          when candidate.id = p.approved_revision_id then 2
          when candidate.status <> 'DRAFT' then 3
          when candidate.id = p.draft_revision_id then 4
          else 5
        end,
        candidate.revision_number desc,
        candidate.created_at desc,
        candidate.id desc
      limit 1
    ) revision on true
    left join public.property_locations location on location.property_id = p.id
    left join lateral (
      select request.*
      from public.property_verification_requests request
      where request.property_id = p.id
        and request.review_status in (
          'PENDING_APPROVAL', 'UNDER_REVIEW', 'CORRECTIONS_REQUIRED', 'RESUBMITTED'
        )
      order by request.submitted_at desc, request.submission_version desc, request.id desc
      limit 1
    ) verification_request on true
    join public.profiles owner_profile on owner_profile.id = p.owner_id
    join auth.users owner_auth on owner_auth.id = p.owner_id
  ),
  filtered_rows as (
    select rows.*
    from property_rows rows
    where (p_status is null or rows.filter_status = p_status)
      and (p_request_type is null or rows.request_type = p_request_type)
      and (p_location_status is null or rows.location_verification_status = p_location_status)
      and (p_submitted_after is null or rows.filter_submitted_at >= p_submitted_after)
      and (p_submitted_before is null or rows.filter_submitted_at < p_submitted_before)
      and (p_city is null or rows.filter_city = p_city)
      and (p_category is null or rows.filter_category = p_category)
      and (p_search is null or concat_ws(
        ' ', rows.filter_property_name, rows.filter_category, rows.filter_city,
        rows.filter_locality, rows.filter_owner_name,
        rows.property_code
      ) ilike '%' || left(p_search, 100) || '%')
  ),
  page_rows as (
    select rows.*
    from filtered_rows rows
    order by rows.sort_at desc, rows.property_id
    limit p_limit offset p_offset
  )
  select jsonb_build_object(
    'items', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', rows.property_id,
        'revisionId', rows.revision_id,
        'propertyCode', rows.property_code,
        'propertyName', rows.filter_property_name,
        'propertyCategory', rows.filter_category,
        'requestType', rows.request_type,
        'revisionNumber', coalesce(rows.revision_number, rows.current_submission_version),
        'submissionVersion', coalesce(rows.revision_number, rows.current_submission_version),
        'approvalStatus', rows.filter_status,
        'archivedAt', rows.deleted_at,
        'submittedAt', coalesce(
          rows.pending_request_submitted_at,
          rows.revision_submitted_at,
          rows.property_submitted_at
        ),
        'ownerName', rows.filter_owner_name,
        'ownerMobile', rows.owner_mobile,
        'ownerEmail', rows.owner_email,
        'location', jsonb_build_object(
          'city', rows.filter_city,
          'locality', rows.filter_locality,
          'verificationStatus', rows.location_verification_status
        ),
        'photoCount', (
          select count(*) from public.property_photos photo
          where photo.property_id = rows.property_id and photo.upload_status = 'VERIFIED'
        ),
        'photos', coalesce((
          select jsonb_agg(jsonb_build_object(
            'id', photo.id,
            'mediaUrl', photo.media_url,
            'sortOrder', revision_photo.sort_order,
            'isCover', revision_photo.is_cover,
            'uploadStatus', photo.upload_status
          ) order by revision_photo.sort_order, revision_photo.photo_id)
          from public.property_revision_photos revision_photo
          join public.property_photos photo on photo.id = revision_photo.photo_id
          where revision_photo.revision_id = rows.revision_id
            and revision_photo.is_cover
            and photo.upload_status = 'VERIFIED'
        ), '[]'::jsonb),
        'amenities', '[]'::jsonb,
        'reviewHistory', '[]'::jsonb,
        'revisionHistoryCount', (
          select count(*) from public.property_revisions history
          where history.property_id = rows.property_id
        ),
        'verificationRequestCount', (
          select count(*) from public.property_verification_requests request
          where request.property_id = rows.property_id
        ),
        'pendingVerificationRequest', case when rows.pending_request_id is null then null
          else jsonb_build_object(
            'id', rows.pending_request_id,
            'submissionVersion', rows.pending_request_version,
            'reviewStatus', rows.pending_request_status,
            'submittedAt', rows.pending_request_submitted_at,
            'reviewReason', rows.pending_request_review_reason,
            'correctionNotes', rows.pending_request_correction_notes
          ) end
      ) order by rows.sort_at desc, rows.property_id)
      from page_rows rows
    ), '[]'::jsonb),
    'totalCount', (select count(*) from filtered_rows)
  ) into v_result;

  return coalesce(v_result, jsonb_build_object('items', '[]'::jsonb, 'totalCount', 0));
end;
$$;

revoke all on function public.owner_archive_property(uuid) from public, anon;
revoke all on function public.admin_prepare_property_permanent_delete_v1(uuid, text)
  from public, anon;
revoke all on function public.service_complete_property_permanent_delete_v1(uuid, uuid, text)
  from public, anon, authenticated;
revoke all on function public.admin_list_property_revisions_v2(
  integer, integer, text, text, text, text, text, text, timestamptz, timestamptz
) from public, anon;

grant execute on function public.owner_archive_property(uuid) to authenticated;
grant execute on function public.admin_prepare_property_permanent_delete_v1(uuid, text)
  to authenticated;
grant execute on function public.service_complete_property_permanent_delete_v1(uuid, uuid, text)
  to service_role;
grant execute on function public.admin_list_property_revisions_v2(
  integer, integer, text, text, text, text, text, text, timestamptz, timestamptz
) to authenticated;

notify pgrst, 'reload schema';
commit;
