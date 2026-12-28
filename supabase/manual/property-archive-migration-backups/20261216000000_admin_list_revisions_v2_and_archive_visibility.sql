begin;

-- M18: admin_list_property_revisions_v2
--
-- Fixes the HTTP 400 caused by the frontend calling admin_list_property_revisions_v2
-- which did not exist (only v1 existed). Changes vs v1:
--   1. Accepts p_location_status parameter (was missing, causing 400 on unknown param).
--   2. Removes the implicit `p.deleted_at IS NULL` filter so archived properties
--      remain visible to Super Admin in All Properties.
--   3. Adds 'ARCHIVED' as a recognised status value so the status filter works for
--      soft-deleted properties.
--   4. Exposes `archivedAt` in the item payload so the UI can distinguish archived rows.
--
-- admin_get_property_revision_details_v2
--   Thin alias over v1 that also works for archived properties (removes deleted_at
--   filter from the property lookup).

-- ---------------------------------------------------------------------------
-- admin_list_property_revisions_v2
-- ---------------------------------------------------------------------------

create or replace function public.admin_list_property_revisions_v2(
  p_limit           integer  default 20,
  p_offset          integer  default 0,
  p_search          text     default null,
  p_status          text     default null,
  p_request_type    text     default null,
  p_city            text     default null,
  p_category        text     default null,
  p_location_status text     default null,
  p_submitted_after  timestamptz default null,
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
  v_result  jsonb;
begin
  -- Require AAL2 Super Admin.
  if v_user_id is null or coalesce(auth.jwt() ->> 'aal', '') <> 'aal2'
    or not exists (
      select 1 from public.user_roles r
      join public.profiles pr on pr.id = r.user_id
      where r.user_id = v_user_id and r.role = 'SUPER_ADMIN'
        and pr.registration_status = 'COMPLETED'
        and pr.account_status = 'ACTIVE'
    )
  then
    raise exception 'Active AAL2 Super Admin required' using errcode = '42501';
  end if;

  if p_limit is null or p_offset is null
    or p_limit not between 1 and 100 or p_offset < 0 then
    raise exception 'Invalid pagination' using errcode = '22023';
  end if;

  -- p_status = 'ARCHIVED' is a special virtual status that maps to deleted_at IS NOT NULL.
  -- All other status values map to property_revisions.status.
  select jsonb_build_object(
    'items', coalesce(jsonb_agg(q.item order by q.submitted_at desc, q.revision_id), '[]'::jsonb),
    'totalCount', (
      select count(*)
      from public.property_revisions r
      join public.properties p on p.id = r.property_id
      join public.profiles owner_profile on owner_profile.id = p.owner_id
      left join public.property_locations loc on loc.property_id = p.id
      join auth.users owner_auth on owner_auth.id = p.owner_id
      where r.status <> 'DRAFT'
        -- status filter: 'ARCHIVED' = soft-deleted properties; others = revision status
        and (
          p_status is null
          or (p_status = 'ARCHIVED' and p.deleted_at is not null)
          or (p_status <> 'ARCHIVED' and r.status = p_status and p.deleted_at is null)
        )
        and (p_request_type is null or r.request_type = p_request_type)
        and (p_city is null or r.snapshot -> 'location' ->> 'city' = p_city)
        and (p_category is null or r.snapshot ->> 'property_category' = p_category)
        and (p_location_status is null or loc.verification_status = p_location_status)
        and (p_submitted_after is null or r.submitted_at >= p_submitted_after)
        and (p_submitted_before is null or r.submitted_at < p_submitted_before)
        and (p_search is null or concat_ws(' ',
          p.property_code,
          r.snapshot ->> 'property_name',
          r.snapshot -> 'location' ->> 'city',
          r.snapshot -> 'location' ->> 'locality',
          owner_profile.full_name
        ) ilike '%' || left(p_search, 100) || '%')
    )
  ) into v_result
  from (
    select r.submitted_at, r.id as revision_id,
      jsonb_build_object(
        'id',               p.id,
        'revisionId',       r.id,
        'propertyCode',     p.property_code,
        'propertyName',     r.snapshot ->> 'property_name',
        'propertyCategory', r.snapshot ->> 'property_category',
        'requestType',      r.request_type,
        'revisionNumber',   r.revision_number,
        'submissionVersion', r.revision_number,
        -- For archived properties expose the property-level deleted_at as approvalStatus
        'approvalStatus',   case
                              when p.deleted_at is not null then 'ARCHIVED'
                              else r.status
                            end,
        'submittedAt',      r.submitted_at,
        'archivedAt',       p.deleted_at,
        'ownerName',        owner_profile.full_name,
        'ownerMobile',      owner_profile.mobile_number,
        'ownerEmail',       owner_auth.email,
        'location',         jsonb_build_object(
          'city',               r.snapshot -> 'location' ->> 'city',
          'locality',           r.snapshot -> 'location' ->> 'locality',
          'verificationStatus', coalesce(loc.verification_status, 'NOT_SUBMITTED')
        ),
        'photoCount', (
          select count(*) from public.property_photos ph
          where ph.property_id = p.id and ph.upload_status = 'VERIFIED'
        ),
        'photos',       '[]'::jsonb,
        'amenities',    '[]'::jsonb,
        'reviewHistory','[]'::jsonb
      ) as item
    from public.property_revisions r
    join public.properties p on p.id = r.property_id
    join public.profiles owner_profile on owner_profile.id = p.owner_id
    join auth.users owner_auth on owner_auth.id = p.owner_id
    left join public.property_locations loc on loc.property_id = p.id
    where r.status <> 'DRAFT'
      and (
        p_status is null
        or (p_status = 'ARCHIVED' and p.deleted_at is not null)
        or (p_status <> 'ARCHIVED' and r.status = p_status and p.deleted_at is null)
      )
      and (p_request_type is null or r.request_type = p_request_type)
      and (p_city is null or r.snapshot -> 'location' ->> 'city' = p_city)
      and (p_category is null or r.snapshot ->> 'property_category' = p_category)
      and (p_location_status is null or loc.verification_status = p_location_status)
      and (p_submitted_after is null or r.submitted_at >= p_submitted_after)
      and (p_submitted_before is null or r.submitted_at < p_submitted_before)
      and (p_search is null or concat_ws(' ',
        p.property_code,
        r.snapshot ->> 'property_name',
        r.snapshot -> 'location' ->> 'city',
        r.snapshot -> 'location' ->> 'locality',
        owner_profile.full_name
      ) ilike '%' || left(p_search, 100) || '%')
    order by r.submitted_at desc, r.id
    limit p_limit offset p_offset
  ) q;

  return coalesce(v_result, jsonb_build_object('items', '[]'::jsonb, 'totalCount', 0));
end;
$$;

-- ---------------------------------------------------------------------------
-- admin_get_property_revision_details_v2
-- Thin alias: identical to v1 but works for archived properties (no deleted_at
-- filter on the property lookup).
-- ---------------------------------------------------------------------------

create or replace function public.admin_get_property_revision_details_v2(
  p_property_id uuid,
  p_revision_id uuid
)
returns jsonb
language plpgsql
security definer
stable
set search_path = pg_catalog, public, auth
as $$
declare
  v_user_id      uuid := auth.uid();
  v_revision     public.property_revisions;
  v_base         public.property_revisions;
  v_snapshot     jsonb;
  v_base_snapshot jsonb;
begin
  if v_user_id is null or coalesce(auth.jwt() ->> 'aal', '') <> 'aal2'
    or not exists (
      select 1 from public.user_roles r
      join public.profiles pr on pr.id = r.user_id
      where r.user_id = v_user_id and r.role = 'SUPER_ADMIN'
        and pr.registration_status = 'COMPLETED'
        and pr.account_status = 'ACTIVE'
    )
  then
    raise exception 'Active AAL2 Super Admin required' using errcode = '42501';
  end if;

  select * into v_revision
  from public.property_revisions r
  where r.id = p_revision_id and r.property_id = p_property_id;

  if not found then
    raise exception 'Property revision not found' using errcode = 'P0002';
  end if;

  v_snapshot := v_revision.snapshot;

  if v_revision.base_revision_id is not null then
    select * into v_base
    from public.property_revisions r
    where r.id = v_revision.base_revision_id;
    v_base_snapshot := v_base.snapshot;
  end if;

  return jsonb_build_object(
    'propertyId',   p_property_id,
    'propertyCode', (select p.property_code from public.properties p where p.id = p_property_id),
    'ownerName',    (
      select pr.full_name from public.properties p
      join public.profiles pr on pr.id = p.owner_id
      where p.id = p_property_id
    ),
    'ownerMobile',  (
      select pr.mobile_number from public.properties p
      join public.profiles pr on pr.id = p.owner_id
      where p.id = p_property_id
    ),
    'ownerEmail',   (
      select ua.email from public.properties p
      join auth.users ua on ua.id = p.owner_id
      where p.id = p_property_id
    ),
    'revisionId',     v_revision.id,
    'revisionNumber', v_revision.revision_number,
    'requestType',    v_revision.request_type,
    'status',         v_revision.status,
    'submittedAt',    v_revision.submitted_at,
    'submittedRevision', v_snapshot,
    'baseRevision',      v_base_snapshot,
    'amenities', (
      select coalesce(jsonb_agg(jsonb_build_object(
        'code', am.amenity_code, 'name', am.amenity_name
      ) order by am.display_order), '[]'::jsonb)
      from public.amenities_master am
      where am.amenity_code in (
        select value from jsonb_array_elements_text(v_snapshot -> 'amenity_codes')
      ) and am.is_active
    ),
    'photos', (
      select coalesce(jsonb_agg(jsonb_build_object(
        'id', ph.id, 'objectKey', ph.object_key,
        'mediaUrl', ph.media_url, 'contentType', ph.content_type,
        'fileSizeBytes', ph.file_size_bytes, 'sortOrder', ph.sort_order,
        'isCover', ph.is_cover, 'uploadStatus', ph.upload_status
      ) order by ph.sort_order), '[]'::jsonb)
      from public.property_photos ph
      where ph.property_id = p_property_id
        and ph.upload_status in ('PENDING', 'VERIFIED', 'FAILED')
    ),
    'changedPaths', coalesce((
      select jsonb_agg(key)
      from jsonb_each(v_snapshot) as e(key, value)
      where v_base_snapshot is null or value is distinct from v_base_snapshot -> key
    ), '[]'::jsonb)
  );
end;
$$;

-- ---------------------------------------------------------------------------
-- Permissions
-- ---------------------------------------------------------------------------

revoke all on function public.admin_list_property_revisions_v2(
  integer, integer, text, text, text, text, text, text, timestamptz, timestamptz
) from public, anon;

grant execute on function public.admin_list_property_revisions_v2(
  integer, integer, text, text, text, text, text, text, timestamptz, timestamptz
) to authenticated;

revoke all on function public.admin_get_property_revision_details_v2(uuid, uuid)
  from public, anon;

grant execute on function public.admin_get_property_revision_details_v2(uuid, uuid)
  to authenticated;

notify pgrst, 'reload schema';

commit;
