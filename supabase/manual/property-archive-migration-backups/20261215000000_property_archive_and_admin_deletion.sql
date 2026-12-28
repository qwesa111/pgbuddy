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
    raise exception 'Property not found' using errcode = 'P0002';
  end if;
  if v_property.deleted_at is null then
    raise exception 'Archive the property before permanent deletion' using errcode = '55000';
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
      'propertyCode', v_job.property_code,
      'mediaManifest', v_job.media_manifest
    );
  end if;

  select coalesce(jsonb_agg(
    jsonb_build_object('storage', media.storage, 'bucketName', media.bucket_name, 'objectKey', media.object_key)
    order by media.storage, media.object_key
  ), '[]'::jsonb)
  into v_manifest
  from (
    select 'STAGING'::text as storage, photo.bucket_name, photo.object_key
    from public.property_photos photo
    where photo.property_id = p_property_id and photo.object_key is not null
    union
    select 'STAGING', photo.bucket_name, photo.upload_object_key
    from public.property_photos photo
    where photo.property_id = p_property_id and photo.upload_object_key is not null
    union
    select 'APPROVED', null::text, photo.public_object_key
    from public.property_photos photo
    where photo.property_id = p_property_id and photo.public_object_key is not null
  ) media;

  insert into public.property_admin_deletion_jobs(
    property_id, property_code, requested_by, reason, media_manifest
  ) values (
    p_property_id, v_property.property_code, v_user_id, btrim(p_reason), v_manifest
  )
  returning * into v_job;

  return jsonb_build_object(
    'jobId', v_job.id,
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
  where job.id = p_job_id
  for update;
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
  if not found or v_property.deleted_at is null then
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
  if p_limit is null or p_offset is null or p_limit not between 1 and 100 or p_offset < 0 then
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
      r.submitted_at as sort_at,
      r.id as sort_revision_id,
      p.id as sort_property_id,
      case when p.deleted_at is not null then 'ARCHIVED' else r.status end as filter_status,
      r.request_type,
      coalesce(r.submitted_at, p.created_at) as filter_submitted_at,
      r.snapshot ->> 'property_name' as filter_property_name,
      r.snapshot ->> 'property_category' as filter_category,
      r.snapshot -> 'location' ->> 'city' as filter_city,
      r.snapshot -> 'location' ->> 'locality' as filter_locality,
      owner_profile.full_name as filter_owner_name,
      jsonb_build_object(
        'id', p.id,
        'revisionId', r.id,
        'propertyCode', p.property_code,
        'propertyName', r.snapshot ->> 'property_name',
        'propertyCategory', r.snapshot ->> 'property_category',
        'requestType', r.request_type,
        'revisionNumber', r.revision_number,
        'submissionVersion', r.revision_number,
        'approvalStatus', case when p.deleted_at is not null then 'ARCHIVED' else r.status end,
        'archivedAt', p.deleted_at,
        'submittedAt', r.submitted_at,
        'ownerName', owner_profile.full_name,
        'ownerMobile', owner_profile.mobile_number,
        'ownerEmail', owner_auth.email,
        'location', jsonb_build_object(
          'city', r.snapshot -> 'location' ->> 'city',
          'locality', r.snapshot -> 'location' ->> 'locality',
          'verificationStatus', location.verification_status
        ),
        'photoCount', (
          select count(*) from public.property_revision_photos rp
          where rp.revision_id = r.id
        ),
        'photos', coalesce((
          select jsonb_agg(jsonb_build_object(
            'id', photo.id,
            'mediaUrl', photo.media_url,
            'sortOrder', rp.sort_order,
            'isCover', rp.is_cover,
            'uploadStatus', photo.upload_status
          ) order by rp.sort_order, rp.photo_id)
          from public.property_revision_photos rp
          join public.property_photos photo on photo.id = rp.photo_id
          where rp.revision_id = r.id and rp.is_cover
            and photo.upload_status = 'VERIFIED'
        ), '[]'::jsonb),
        'amenities', '[]'::jsonb,
        'reviewHistory', '[]'::jsonb
      ) as item
    from public.property_revisions r
    join public.properties p on p.id = r.property_id
    left join public.property_locations location on location.property_id = p.id
    join public.profiles owner_profile on owner_profile.id = p.owner_id
    join auth.users owner_auth on owner_auth.id = p.owner_id
    where r.status <> 'DRAFT'

    union all

    select
      coalesce(p.submitted_at, p.created_at) as sort_at,
      null::uuid as sort_revision_id,
      p.id as sort_property_id,
      case when p.deleted_at is not null then 'ARCHIVED' else p.approval_status end as filter_status,
      null::text as request_type,
      coalesce(p.submitted_at, p.created_at) as filter_submitted_at,
      p.property_name as filter_property_name,
      p.property_category as filter_category,
      location.city as filter_city,
      location.locality as filter_locality,
      owner_profile.full_name as filter_owner_name,
      jsonb_build_object(
        'id', p.id,
        'revisionId', null,
        'propertyCode', p.property_code,
        'propertyName', p.property_name,
        'propertyCategory', p.property_category,
        'requestType', null,
        'revisionNumber', p.current_submission_version,
        'submissionVersion', p.current_submission_version,
        'approvalStatus', case when p.deleted_at is not null then 'ARCHIVED' else p.approval_status end,
        'archivedAt', p.deleted_at,
        'submittedAt', p.submitted_at,
        'ownerName', owner_profile.full_name,
        'ownerMobile', owner_profile.mobile_number,
        'ownerEmail', owner_auth.email,
        'location', jsonb_build_object(
          'city', location.city,
          'locality', location.locality,
          'verificationStatus', coalesce(location.verification_status, 'NOT_SUBMITTED')
        ),
        'photoCount', (
          select count(*) from public.property_photos photo
          where photo.property_id = p.id
        ),
        'photos', coalesce((
          select jsonb_agg(jsonb_build_object(
            'id', photo.id,
            'mediaUrl', photo.media_url,
            'sortOrder', photo.sort_order,
            'isCover', photo.is_cover,
            'uploadStatus', photo.upload_status
          ) order by photo.sort_order, photo.id)
          from public.property_photos photo
          where photo.property_id = p.id and photo.is_cover
            and photo.upload_status = 'VERIFIED'
        ), '[]'::jsonb),
        'amenities', '[]'::jsonb,
        'reviewHistory', '[]'::jsonb
      ) as item
    from public.properties p
    left join public.property_locations location on location.property_id = p.id
    join public.profiles owner_profile on owner_profile.id = p.owner_id
    join auth.users owner_auth on owner_auth.id = p.owner_id
    where not exists (
      select 1 from public.property_revisions revision
      where revision.property_id = p.id and revision.status <> 'DRAFT'
    )
  )
  select jsonb_build_object(
    'items', coalesce((
      select jsonb_agg(page.item order by page.sort_at desc, page.sort_property_id, page.sort_revision_id)
      from (
        select rows.item, rows.sort_at, rows.sort_revision_id, rows.sort_property_id
        from property_rows rows
        where (p_status is null or rows.filter_status = p_status)
          and (p_request_type is null or rows.request_type = p_request_type)
          and (p_location_status is null or rows.item #>> '{location,verificationStatus}' = p_location_status)
          and (p_submitted_after is null or rows.filter_submitted_at >= p_submitted_after)
          and (p_submitted_before is null or rows.filter_submitted_at < p_submitted_before)
          and (p_city is null or rows.filter_city = p_city)
          and (p_category is null or rows.filter_category = p_category)
          and (p_search is null or concat_ws(
            ' ', rows.filter_property_name, rows.filter_category, rows.filter_city,
            rows.filter_locality, rows.filter_owner_name,
            rows.item ->> 'propertyCode'
          ) ilike '%' || left(p_search, 100) || '%')
        order by rows.sort_at desc, rows.sort_property_id, rows.sort_revision_id
        limit p_limit offset p_offset
      ) page
    ), '[]'::jsonb),
    'totalCount', (
      select count(*)
      from property_rows rows
      where (p_status is null or rows.filter_status = p_status)
        and (p_request_type is null or rows.request_type = p_request_type)
        and (p_location_status is null or rows.item #>> '{location,verificationStatus}' = p_location_status)
        and (p_submitted_after is null or rows.filter_submitted_at >= p_submitted_after)
        and (p_submitted_before is null or rows.filter_submitted_at < p_submitted_before)
        and (p_city is null or rows.filter_city = p_city)
        and (p_category is null or rows.filter_category = p_category)
        and (p_search is null or concat_ws(
          ' ', rows.filter_property_name, rows.filter_category, rows.filter_city,
          rows.filter_locality, rows.filter_owner_name,
          rows.item ->> 'propertyCode'
        ) ilike '%' || left(p_search, 100) || '%')
    )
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
