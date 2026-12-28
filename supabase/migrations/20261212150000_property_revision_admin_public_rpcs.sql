begin;

alter table public.property_revisions
  add column if not exists request_type text;

update public.property_revisions
set request_type = case when base_revision_id is null then 'NEW_PROPERTY' else 'PROPERTY_UPDATE' end
where request_type is null;

alter table public.property_revisions
  alter column request_type set default 'NEW_PROPERTY';

alter table public.property_revisions
  drop constraint if exists property_revision_request_type_check,
  add constraint property_revision_request_type_check check (
    request_type in ('NEW_PROPERTY', 'PROPERTY_UPDATE')
  );

create unique index if not exists properties_one_draft_revision_idx
  on public.properties(id)
  where draft_revision_id is not null;

create unique index if not exists properties_one_pending_revision_idx
  on public.properties(id)
  where pending_revision_id is not null;

create or replace function public.owner_save_property_draft_v6(
  p_property_id uuid,
  p_draft_request_id uuid,
  p_data jsonb
)
returns uuid
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_property public.properties;
  v_revision_id uuid;
begin
  if p_property_id is null then
    return public.owner_save_property_draft_v5(p_property_id, p_draft_request_id, p_data);
  end if;
  select p.* into v_property
  from public.properties p
  where p.id = p_property_id and p.owner_id = auth.uid() and p.deleted_at is null
  for update;
  if not found then
    raise exception 'Property not found' using errcode = '42501';
  end if;
  if v_property.approval_status in ('DRAFT', 'CORRECTIONS_REQUIRED') then
    return public.owner_save_property_draft_v5(p_property_id, p_draft_request_id, p_data);
  end if;
  if v_property.approval_status <> 'APPROVED' then
    raise exception 'Property is locked while under review' using errcode = '42501';
  end if;
  if v_property.pending_revision_id is not null then
    raise exception 'A property update is already pending approval' using errcode = '40001';
  end if;
  v_revision_id := public.owner_begin_property_revision(p_property_id, p_data);
  perform public.owner_save_property_revision(v_revision_id, p_data);
  return p_property_id;
end;
$$;

create or replace function public.submit_property_revision_v6(p_property_id uuid)
returns integer
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_user_id uuid := auth.uid();
  v_property public.properties;
  v_revision public.property_revisions;
  v_version integer;
  v_snapshot jsonb;
begin
  select p.* into v_property
  from public.properties p
  where p.id = p_property_id and p.owner_id = v_user_id and p.deleted_at is null
  for update;
  if not found then
    raise exception 'Property not found' using errcode = '42501';
  end if;
  if v_property.approval_status in ('DRAFT', 'CORRECTIONS_REQUIRED') then
    v_version := public.submit_property_for_approval_v2(p_property_id, true);
    select vr.submission_snapshot into v_snapshot
    from public.property_verification_requests vr
    where vr.property_id = p_property_id
      and vr.submission_version = v_version
      and vr.submitted_by = v_user_id;
    if v_snapshot is null then
      raise exception 'Property submission snapshot is missing' using errcode = '40001';
    end if;
    insert into public.property_revisions(
      property_id, revision_number, base_revision_id, request_type,
      status, snapshot, submitted_at
    ) values (
      p_property_id, v_version, null, 'NEW_PROPERTY',
      'PENDING_APPROVAL', v_snapshot, now()
    )
    returning * into v_revision;
    update public.properties
    set pending_revision_id = v_revision.id,
        current_submission_version = v_version,
        submitted_at = now()
    where id = p_property_id;
    return v_version;
  end if;
  if v_property.approval_status <> 'APPROVED'
    or v_property.draft_revision_id is null then
    raise exception 'Property revision is not ready' using errcode = '42501';
  end if;
  select * into v_revision
  from public.property_revisions r
  where r.id = v_property.draft_revision_id
    and r.property_id = p_property_id and r.status = 'DRAFT'
  for update;
  if not found then
    raise exception 'Property revision is not editable' using errcode = '42501';
  end if;
  v_version := v_property.current_submission_version + 1;
  update public.property_revisions
  set status = 'PENDING_APPROVAL',
      request_type = 'PROPERTY_UPDATE',
      submitted_at = now(),
      updated_at = now()
  where id = v_revision.id;
  update public.properties
  set pending_revision_id = v_revision.id,
      draft_revision_id = null,
      current_submission_version = v_version,
      submitted_at = now()
  where id = p_property_id;
  insert into public.property_verification_requests(
    property_id, submitted_by, submission_version, review_status, submission_snapshot
  ) values (
    p_property_id, v_user_id, v_version, 'PENDING_APPROVAL', v_revision.snapshot
  );
  insert into public.property_status_history(
    property_id, actor_user_id, action_type, previous_status, new_status
  ) values (
    p_property_id, v_user_id, 'REVISION_SUBMITTED', 'APPROVED', 'APPROVED'
  );
  return v_version;
end;
$$;

create or replace function public.admin_list_property_revisions(
  p_limit integer default 20,
  p_offset integer default 0,
  p_search text default null,
  p_status text default null,
  p_request_type text default null,
  p_city text default null,
  p_category text default null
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
      select 1 from public.user_roles r
      join public.profiles p on p.id = r.user_id
      where r.user_id = v_user_id and r.role = 'SUPER_ADMIN'
        and p.registration_status = 'COMPLETED' and p.account_status = 'ACTIVE'
    ) then
    raise exception 'Active AAL2 Super Admin required' using errcode = '42501';
  end if;
  if p_limit is null or p_offset is null or p_limit not between 1 and 100 or p_offset < 0 then
    raise exception 'Invalid pagination' using errcode = '22023';
  end if;
  select jsonb_build_object(
    'items', coalesce(jsonb_agg(q.item order by q.submitted_at desc, q.revision_id), '[]'::jsonb),
    'totalCount', (
      select count(*)
      from public.property_revisions r
      join public.properties p on p.id = r.property_id
      join public.profiles owner_profile on owner_profile.id = p.owner_id
      where r.status <> 'DRAFT'
        and (p_status is null or r.status = p_status)
        and (p_request_type is null or r.request_type = p_request_type)
        and (p_city is null or r.snapshot -> 'location' ->> 'city' = p_city)
        and (p_category is null or r.snapshot ->> 'property_category' = p_category)
        and (p_search is null or concat_ws(' ', p.property_code, r.snapshot ->> 'property_name',
          r.snapshot -> 'location' ->> 'city', r.snapshot -> 'location' ->> 'locality',
          owner_profile.full_name) ilike '%' || left(p_search, 100) || '%')
    )
  ) into v_result
  from (
    select r.submitted_at, r.id as revision_id,
      jsonb_build_object(
        'id', p.id,
        'revisionId', r.id,
        'propertyCode', p.property_code,
        'propertyName', r.snapshot ->> 'property_name',
        'propertyCategory', r.snapshot ->> 'property_category',
        'requestType', r.request_type,
        'revisionNumber', r.revision_number,
        'submissionVersion', r.revision_number,
        'approvalStatus', r.status,
        'submittedAt', r.submitted_at,
        'ownerName', owner_profile.full_name,
        'ownerMobile', owner_profile.mobile_number,
        'ownerEmail', owner_auth.email,
        'location', jsonb_build_object(
          'city', r.snapshot -> 'location' ->> 'city',
          'locality', r.snapshot -> 'location' ->> 'locality',
          'verificationStatus', 'PENDING_VERIFICATION'
        ),
        'photoCount', (
          select count(*) from public.property_photos ph
          where ph.property_id = p.id and ph.upload_status = 'VERIFIED'
        ),
        'photos', '[]'::jsonb,
        'amenities', '[]'::jsonb,
        'reviewHistory', '[]'::jsonb
      ) as item
    from public.property_revisions r
    join public.properties p on p.id = r.property_id
    join public.profiles owner_profile on owner_profile.id = p.owner_id
    join auth.users owner_auth on owner_auth.id = p.owner_id
    where r.status <> 'DRAFT'
      and (p_status is null or r.status = p_status)
      and (p_request_type is null or r.request_type = p_request_type)
      and (p_city is null or r.snapshot -> 'location' ->> 'city' = p_city)
      and (p_category is null or r.snapshot ->> 'property_category' = p_category)
      and (p_search is null or concat_ws(' ', p.property_code, r.snapshot ->> 'property_name',
        r.snapshot -> 'location' ->> 'city', r.snapshot -> 'location' ->> 'locality',
        owner_profile.full_name) ilike '%' || left(p_search, 100) || '%')
    order by r.submitted_at desc, r.id
    limit p_limit offset p_offset
  ) q;
  return coalesce(v_result, jsonb_build_object('items', '[]'::jsonb, 'totalCount', 0));
end;
$$;

create or replace function public.owner_get_property_revision_status(p_property_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = pg_catalog, public, auth
as $$
  select jsonb_build_object(
    'propertyId', p.id,
    'approvedRevisionId', p.approved_revision_id,
    'draftRevisionId', p.draft_revision_id,
    'pendingRevisionId', p.pending_revision_id,
    'approvedRevisionNumber', approved.revision_number,
    'draftRevisionNumber', draft.revision_number,
    'pendingRevisionNumber', pending.revision_number,
    'pendingStatus', pending.status,
    'pendingSubmittedAt', pending.submitted_at,
    'pendingReviewReason', pending.review_reason
  )
  from public.properties p
  left join public.property_revisions approved on approved.id = p.approved_revision_id
  left join public.property_revisions draft on draft.id = p.draft_revision_id
  left join public.property_revisions pending on pending.id = p.pending_revision_id
  where p.id = p_property_id
    and p.owner_id = auth.uid()
    and p.deleted_at is null;
$$;

create or replace function public.admin_get_property_revision_details(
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
  v_user_id uuid := auth.uid();
  v_revision public.property_revisions;
  v_base public.property_revisions;
  v_snapshot jsonb;
  v_base_snapshot jsonb;
begin
  if v_user_id is null or coalesce(auth.jwt() ->> 'aal', '') <> 'aal2'
    or not exists (
      select 1 from public.user_roles r
      join public.profiles p on p.id = r.user_id
      where r.user_id = v_user_id and r.role = 'SUPER_ADMIN'
        and p.registration_status = 'COMPLETED' and p.account_status = 'ACTIVE'
    ) then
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
    'propertyId', p_property_id,
    'propertyCode', (
      select p.property_code
      from public.properties p
      where p.id = p_property_id
    ),
    'ownerName', (
      select owner_profile.full_name
      from public.properties p
      join public.profiles owner_profile on owner_profile.id = p.owner_id
      where p.id = p_property_id
    ),
    'ownerMobile', (
      select owner_profile.mobile_number
      from public.properties p
      join public.profiles owner_profile on owner_profile.id = p.owner_id
      where p.id = p_property_id
    ),
    'ownerEmail', (
      select owner_auth.email
      from public.properties p
      join auth.users owner_auth on owner_auth.id = p.owner_id
      where p.id = p_property_id
    ),
    'revisionId', v_revision.id,
    'revisionNumber', v_revision.revision_number,
    'requestType', v_revision.request_type,
    'status', v_revision.status,
    'submittedAt', v_revision.submitted_at,
    'submittedRevision', v_snapshot,
    'baseRevision', v_base_snapshot,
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
        and ph.upload_status in ('PENDING','VERIFIED','FAILED')
    ),
    'changedPaths', coalesce((
      select jsonb_agg(key)
      from jsonb_each(v_snapshot) as e(key, value)
      where v_base_snapshot is null or value is distinct from v_base_snapshot -> key
    ), '[]'::jsonb)
  );
end;
$$;

create or replace function public.admin_review_property_revision_v1(
  p_property_id uuid,
  p_revision_id uuid,
  p_decision text,
  p_reason text default null
)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_user_id uuid := auth.uid();
  v_property public.properties;
  v_revision public.property_revisions;
begin
  if v_user_id is null or coalesce(auth.jwt() ->> 'aal', '') <> 'aal2'
    or not exists (
      select 1 from public.user_roles r
      join public.profiles p on p.id = r.user_id
      where r.user_id = v_user_id and r.role = 'SUPER_ADMIN'
        and p.registration_status = 'COMPLETED' and p.account_status = 'ACTIVE'
    ) then
    raise exception 'Active AAL2 Super Admin required' using errcode = '42501';
  end if;
  if p_decision not in ('APPROVE','UNDER_REVIEW','CORRECTIONS_REQUIRED','REJECTED')
    or p_decision in ('CORRECTIONS_REQUIRED','REJECTED')
      and char_length(btrim(coalesce(p_reason,''))) not between 1 and 2000 then
    raise exception 'Review decision is invalid' using errcode = '22023';
  end if;
  select * into v_property
  from public.properties p
  where p.id = p_property_id and p.deleted_at is null
  for update;
  select * into v_revision
  from public.property_revisions r
  where r.id = p_revision_id and r.property_id = p_property_id
    and r.status in ('PENDING_APPROVAL','UNDER_REVIEW','CORRECTIONS_REQUIRED')
  for update;
  if not found or v_property.pending_revision_id is distinct from v_revision.id then
    raise exception 'Revision is no longer pending' using errcode = '40001';
  end if;
  if p_decision = 'APPROVE' then
    update public.property_revisions
    set status = 'APPROVED', reviewed_at = now(), reviewed_by = v_user_id,
        review_reason = null, updated_at = now()
    where id = v_revision.id;
    update public.properties
    set approved_revision_id = v_revision.id,
        pending_revision_id = null,
        approval_status = 'APPROVED',
        listing_status = 'PUBLISHED',
        publication_status = 'PUBLISHED',
        approved_at = now()
    where id = p_property_id;
  else
    update public.property_revisions
    set status = case p_decision
          when 'UNDER_REVIEW' then 'UNDER_REVIEW'
          when 'CORRECTIONS_REQUIRED' then 'CORRECTIONS_REQUIRED'
          else 'REJECTED'
        end,
        reviewed_at = now(), reviewed_by = v_user_id,
        review_reason = nullif(btrim(p_reason), ''),
        updated_at = now()
    where id = v_revision.id;
    if p_decision <> 'UNDER_REVIEW' then
      update public.properties
      set pending_revision_id = null,
          approval_status = case
            when v_revision.request_type = 'NEW_PROPERTY' and p_decision = 'CORRECTIONS_REQUIRED'
              then 'CORRECTIONS_REQUIRED'
            when v_revision.request_type = 'NEW_PROPERTY' and p_decision = 'REJECTED'
              then 'REJECTED'
            else approval_status
          end,
          listing_status = case
            when v_revision.request_type = 'NEW_PROPERTY' then 'NOT_LISTED'
            else listing_status
          end
      where id = p_property_id;
    end if;
  end if;
  insert into public.property_status_history(
    property_id, actor_user_id, action_type, previous_status, new_status, reason
  ) values (
    p_property_id, v_user_id, p_decision,
    v_revision.status, case p_decision
      when 'APPROVE' then 'APPROVED'
      when 'UNDER_REVIEW' then 'UNDER_REVIEW'
      when 'CORRECTIONS_REQUIRED' then 'CORRECTIONS_REQUIRED'
      else 'REJECTED'
    end,
    nullif(btrim(p_reason), '')
  );
end;
$$;

drop function if exists public.get_public_property_listings_v3(integer,integer,text,text,text,text,text,boolean);

create or replace function public.get_public_property_listings_v3(
  p_limit integer default 24,
  p_offset integer default 0,
  p_search text default null,
  p_city text default null,
  p_locality text default null,
  p_category text default null,
  p_amenity_code text default null,
  p_food_available boolean default null,
  p_food_type text default null,
  p_nearby_facility_code text default null,
  p_nearby_distance_code text default null
)
returns jsonb
language plpgsql
security definer
stable
set search_path = pg_catalog, public
as $$
declare
  v_result jsonb;
begin
  if p_limit is null or p_offset is null or p_limit not between 1 and 50 or p_offset < 0 then
    raise exception 'Invalid pagination' using errcode = '22023';
  end if;
  select jsonb_build_object(
    'items', coalesce(jsonb_agg(q.item order by q.property_name, q.id), '[]'::jsonb),
    'totalCount', (
      select count(*)
      from public.properties p
      join public.property_revisions r on r.id = p.approved_revision_id
      join public.property_locations l on l.property_id = p.id
      join public.profiles owner_profile on owner_profile.id = p.owner_id
      where p.deleted_at is null
        and p.approval_status = 'APPROVED'
        and p.listing_status = 'PUBLISHED'
        and l.verification_status = 'VERIFIED'
        and r.status = 'APPROVED'
        and owner_profile.registration_status = 'COMPLETED'
        and owner_profile.account_status = 'ACTIVE'
        and (p_city is null or r.snapshot -> 'location' ->> 'city' ilike p_city)
        and (p_locality is null or r.snapshot -> 'location' ->> 'locality' ilike p_locality)
        and (p_category is null or r.snapshot ->> 'property_category' = p_category)
        and (p_search is null or concat_ws(' ', r.snapshot ->> 'property_name',
          r.snapshot -> 'location' ->> 'city', r.snapshot -> 'location' ->> 'locality')
          ilike '%' || left(p_search, 100) || '%')
        and (p_amenity_code is null or r.snapshot -> 'amenity_codes' @> jsonb_build_array(p_amenity_code))
        and (p_food_available is null or coalesce((r.snapshot -> 'food' ->> 'food_available')::boolean, false) = p_food_available)
        and (p_food_type is null or r.snapshot -> 'food' ->> 'food_type' = p_food_type)
        and (p_nearby_facility_code is null or exists (
          select 1
          from jsonb_array_elements(r.snapshot -> 'nearby_facilities') n
          where n ->> 'facility_code' = p_nearby_facility_code
            and (p_nearby_distance_code is null or n ->> 'distance_code' = p_nearby_distance_code)
        ))
    )
  ) into v_result
  from (
    select p.id, r.snapshot ->> 'property_name' as property_name,
      jsonb_build_object(
        'id', p.id,
        'propertyCode', p.property_code,
        'propertyName', r.snapshot ->> 'property_name',
        'propertyCategory', r.snapshot ->> 'property_category',
        'description', r.snapshot ->> 'description',
        'location', jsonb_build_object(
          'state', r.snapshot -> 'location' ->> 'state',
          'city', r.snapshot -> 'location' ->> 'city',
          'locality', r.snapshot -> 'location' ->> 'locality',
          'completeAddress', r.snapshot -> 'location' ->> 'complete_address',
          'pinCode', r.snapshot -> 'location' ->> 'pin_code',
          'landmark', r.snapshot -> 'location' ->> 'landmark',
          'latitude', (r.snapshot -> 'location' ->> 'latitude')::double precision,
          'longitude', (r.snapshot -> 'location' ->> 'longitude')::double precision
        ),
        'amenities', (
          select coalesce(jsonb_agg(jsonb_build_object('code', am.amenity_code, 'name', am.amenity_name)
            order by am.display_order), '[]'::jsonb)
          from public.amenities_master am
          where am.amenity_code in (
            select value from jsonb_array_elements_text(r.snapshot -> 'amenity_codes')
          ) and am.is_active
        ),
        'food', jsonb_build_object(
          'foodAvailable', coalesce((r.snapshot -> 'food' ->> 'food_available')::boolean, false),
          'vegetarianAvailable', coalesce((r.snapshot -> 'food' ->> 'vegetarian_available')::boolean, false),
          'nonVegetarianAvailable', coalesce((r.snapshot -> 'food' ->> 'non_vegetarian_available')::boolean, false),
          'foodCarriageAvailable', coalesce((r.snapshot -> 'food' ->> 'food_carriage_available')::boolean, false),
          'selfCookingAvailable', coalesce((r.snapshot -> 'food' ->> 'self_cooking_available')::boolean, false)
        ),
        'photos', (
          select coalesce(jsonb_agg(jsonb_build_object(
            'id', ph.id, 'mediaUrl', ph.media_url,
            'sortOrder', ph.sort_order, 'isCover', ph.is_cover
          ) order by ph.sort_order), '[]'::jsonb)
          from public.property_photos ph
          where ph.property_id = p.id and ph.upload_status = 'VERIFIED'
            and ph.media_url is not null and ph.public_object_key = ph.object_key
        )
      ) as item
    from public.properties p
    join public.property_revisions r on r.id = p.approved_revision_id
    join public.property_locations l on l.property_id = p.id
    join public.profiles owner_profile on owner_profile.id = p.owner_id
    where p.deleted_at is null
      and p.approval_status = 'APPROVED'
      and p.listing_status = 'PUBLISHED'
      and l.verification_status = 'VERIFIED'
      and r.status = 'APPROVED'
      and owner_profile.registration_status = 'COMPLETED'
      and owner_profile.account_status = 'ACTIVE'
      and (p_city is null or r.snapshot -> 'location' ->> 'city' ilike p_city)
      and (p_locality is null or r.snapshot -> 'location' ->> 'locality' ilike p_locality)
      and (p_category is null or r.snapshot ->> 'property_category' = p_category)
      and (p_search is null or concat_ws(' ', r.snapshot ->> 'property_name',
        r.snapshot -> 'location' ->> 'city', r.snapshot -> 'location' ->> 'locality')
        ilike '%' || left(p_search, 100) || '%')
      and (p_amenity_code is null or r.snapshot -> 'amenity_codes' @> jsonb_build_array(p_amenity_code))
      and (p_food_available is null or coalesce((r.snapshot -> 'food' ->> 'food_available')::boolean, false) = p_food_available)
      and (p_food_type is null or r.snapshot -> 'food' ->> 'food_type' = p_food_type)
      and (p_nearby_facility_code is null or exists (
        select 1
        from jsonb_array_elements(r.snapshot -> 'nearby_facilities') n
        where n ->> 'facility_code' = p_nearby_facility_code
          and (p_nearby_distance_code is null or n ->> 'distance_code' = p_nearby_distance_code)
      ))
    order by r.snapshot ->> 'property_name', p.id
    limit p_limit offset p_offset
  ) q;
  return coalesce(v_result, jsonb_build_object('items', '[]'::jsonb, 'totalCount', 0));
end;
$$;

create or replace function public.get_public_property_detail_v3(p_property_id uuid)
returns jsonb
language plpgsql
security definer
stable
set search_path = pg_catalog, public
as $$
declare
  v_property public.properties;
  v_revision public.property_revisions;
begin
  select p.* into v_property
  from public.properties p
  join public.property_locations l on l.property_id = p.id
  where p.id = p_property_id and p.deleted_at is null
    and p.approval_status = 'APPROVED' and p.listing_status = 'PUBLISHED'
    and l.verification_status = 'VERIFIED';
  if not found then return null; end if;
  select * into v_revision
  from public.property_revisions r
  where r.id = v_property.approved_revision_id and r.status = 'APPROVED';
  if not found then return null; end if;
  return jsonb_build_object(
    'id', v_property.id,
    'propertyCode', v_property.property_code,
    'propertyName', v_revision.snapshot ->> 'property_name',
    'propertyCategory', v_revision.snapshot ->> 'property_category',
    'description', v_revision.snapshot ->> 'description',
    'location', jsonb_build_object(
      'state', v_revision.snapshot -> 'location' ->> 'state',
      'city', v_revision.snapshot -> 'location' ->> 'city',
      'locality', v_revision.snapshot -> 'location' ->> 'locality',
      'completeAddress', v_revision.snapshot -> 'location' ->> 'complete_address',
      'pinCode', v_revision.snapshot -> 'location' ->> 'pin_code',
      'landmark', v_revision.snapshot -> 'location' ->> 'landmark',
      'latitude', (v_revision.snapshot -> 'location' ->> 'latitude')::double precision,
      'longitude', (v_revision.snapshot -> 'location' ->> 'longitude')::double precision
    ),
    'amenities', (
      select coalesce(jsonb_agg(jsonb_build_object('code', am.amenity_code, 'name', am.amenity_name)
        order by am.display_order), '[]'::jsonb)
      from public.amenities_master am
      where am.amenity_code in (
        select value from jsonb_array_elements_text(v_revision.snapshot -> 'amenity_codes')
      ) and am.is_active
    ),
    'amenitySettings', coalesce(v_revision.snapshot -> 'amenity_settings', '{}'::jsonb),
    'nearbyFacilities', coalesce(v_revision.snapshot -> 'nearby_facilities', '[]'::jsonb),
    'food', coalesce(v_revision.snapshot -> 'food', '{}'::jsonb),
    'foodMenu', coalesce(v_revision.snapshot -> 'food_menu', '[]'::jsonb),
    'rules', coalesce(v_revision.snapshot -> 'rules', '{}'::jsonb),
    'serviceTimings', coalesce(v_revision.snapshot -> 'service_timings', '[]'::jsonb),
    'photos', (
      select coalesce(jsonb_agg(jsonb_build_object(
        'id', ph.id, 'mediaUrl', ph.media_url,
        'sortOrder', ph.sort_order, 'isCover', ph.is_cover
      ) order by ph.sort_order), '[]'::jsonb)
      from public.property_photos ph
      where ph.property_id = v_property.id and ph.upload_status = 'VERIFIED'
        and ph.media_url is not null and ph.public_object_key = ph.object_key
    )
  );
end;
$$;

revoke all on function public.admin_list_property_revisions(integer,integer,text,text,text,text,text) from public, anon;
revoke all on function public.owner_get_property_revision_status(uuid) from public, anon;
revoke all on function public.admin_get_property_revision_details(uuid,uuid) from public, anon;
revoke all on function public.admin_review_property_revision_v1(uuid,uuid,text,text) from public, anon;
revoke all on function public.get_public_property_listings_v3(integer,integer,text,text,text,text,text,boolean,text,text,text) from public;
revoke all on function public.get_public_property_detail_v3(uuid) from public;

grant execute on function public.admin_list_property_revisions(integer,integer,text,text,text,text,text) to authenticated;
grant execute on function public.owner_get_property_revision_status(uuid) to authenticated;
grant execute on function public.admin_get_property_revision_details(uuid,uuid) to authenticated;
grant execute on function public.admin_review_property_revision_v1(uuid,uuid,text,text) to authenticated;
grant execute on function public.get_public_property_listings_v3(integer,integer,text,text,text,text,text,boolean,text,text,text) to anon, authenticated;
grant execute on function public.get_public_property_detail_v3(uuid) to anon, authenticated;

notify pgrst, 'reload schema';
commit;
