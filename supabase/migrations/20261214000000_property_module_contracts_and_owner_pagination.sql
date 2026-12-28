begin;

create or replace function public.owner_begin_property_revision(
  p_property_id uuid,
  p_data jsonb
)
returns uuid
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_user_id uuid := auth.uid();
  v_property public.properties;
  v_revision_id uuid;
  v_revision_number integer;
begin
  if v_user_id is null or p_data is null or jsonb_typeof(p_data) <> 'object' then
    raise exception 'Revision request is invalid' using errcode = '22023';
  end if;
  if not exists (
    select 1 from public.user_roles r
    join public.profiles p on p.id = r.user_id
    where r.user_id = v_user_id and r.role = 'OWNER'
      and p.registration_status = 'COMPLETED' and p.account_status = 'ACTIVE'
  ) then
    raise exception 'Active Owner account required' using errcode = '42501';
  end if;
  select p.* into v_property
  from public.properties p
  where p.id = p_property_id and p.owner_id = v_user_id
    and p.deleted_at is null and p.approval_status = 'APPROVED'
  for update;
  if not found or v_property.pending_revision_id is not null then
    raise exception 'Approved property revision cannot be created while review is pending'
      using errcode = '42501';
  end if;
  if v_property.draft_revision_id is not null then
    select r.id into v_revision_id
    from public.property_revisions r
    where r.id = v_property.draft_revision_id
      and r.property_id = p_property_id and r.status = 'DRAFT';
    if found then return v_revision_id; end if;
  end if;
  select coalesce(max(r.revision_number), 0) + 1 into v_revision_number
  from public.property_revisions r
  where r.property_id = p_property_id;
  insert into public.property_revisions(
    property_id, revision_number, base_revision_id, request_type, status, snapshot
  ) values (
    p_property_id, v_revision_number, v_property.approved_revision_id,
    'PROPERTY_UPDATE', 'DRAFT', p_data
  )
  returning id into v_revision_id;
  insert into public.property_revision_photos(
    revision_id, photo_id, relation_role, sort_order, is_cover,
    public_object_key, media_url
  )
  select v_revision_id, ph.id, 'UNCHANGED', ph.sort_order, ph.is_cover,
         ph.public_object_key, ph.media_url
  from public.property_photos ph
  where ph.property_id = p_property_id
    and ph.upload_status = 'VERIFIED'
    and ph.public_object_key = ph.object_key
    and ph.media_url is not null;
  update public.properties
  set draft_revision_id = v_revision_id
  where id = p_property_id;
  return v_revision_id;
end;
$$;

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
begin
  if p_property_id is null then
    return public.owner_save_property_draft_v5(p_property_id, p_draft_request_id, p_data);
  end if;
  select * into v_property
  from public.properties p
  where p.id = p_property_id and p.owner_id = auth.uid() and p.deleted_at is null
  for update;
  if not found then
    raise exception 'Property not found' using errcode = '42501';
  end if;
  if v_property.approval_status in ('DRAFT', 'CORRECTIONS_REQUIRED')
    and v_property.pending_revision_id is null then
    return public.owner_save_property_draft_v5(p_property_id, p_draft_request_id, p_data);
  end if;
  if v_property.approval_status = 'APPROVED' and v_property.pending_revision_id is null then
    raise exception 'Approved properties require a module-specific revision save'
      using errcode = '42501';
  end if;
  raise exception 'Property is locked while under review' using errcode = '42501';
end;
$$;

create or replace function public.get_public_property_listings_v4(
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
  v_result := public.get_public_property_listings_v3(
    p_limit, p_offset, p_search, p_city, p_locality, p_category,
    p_amenity_code, p_food_available, p_food_type,
    p_nearby_facility_code, p_nearby_distance_code
  );
  return jsonb_build_object(
    'items', coalesce((
      select jsonb_agg(
        e.item
          || coalesce((
            select public.property_food_snapshot_payload(r.snapshot)
            from public.properties p
            join public.property_revisions r on r.id = p.approved_revision_id
            where p.id = (e.item ->> 'id')::uuid and r.status = 'APPROVED'
          ), '{}'::jsonb)
          || jsonb_build_object(
            'photos', coalesce((
              select jsonb_agg(jsonb_build_object(
                'id', ph.id,
                'mediaUrl', ph.media_url,
                'sortOrder', rp.sort_order,
                'isCover', rp.is_cover
              ) order by rp.sort_order, rp.photo_id)
              from public.properties p
              join public.property_revision_photos rp on rp.revision_id = p.approved_revision_id
              join public.property_photos ph on ph.id = rp.photo_id
              where p.id = (e.item ->> 'id')::uuid
                and ph.upload_status = 'VERIFIED'
                and ph.media_url is not null
                and ph.public_object_key = ph.object_key
            ), '[]'::jsonb)
          )
        order by e.ordinality
      )
      from jsonb_array_elements(coalesce(v_result -> 'items', '[]'::jsonb))
        with ordinality as e(item, ordinality)
    ), '[]'::jsonb),
    'totalCount', coalesce(v_result -> 'totalCount', '0'::jsonb)
  );
end;
$$;

create or replace function public.property_food_snapshot_payload(p_snapshot jsonb)
returns jsonb
language sql
immutable
set search_path = pg_catalog
as $$
  select jsonb_build_object(
    'food', case
      when jsonb_typeof(p_snapshot -> 'food') is distinct from 'object'
        or coalesce(
          p_snapshot -> 'food' -> 'settings_configured',
          p_snapshot -> 'food' -> 'settingsConfigured',
          'true'::jsonb
        ) = 'false'::jsonb then 'null'::jsonb
      else jsonb_strip_nulls(jsonb_build_object(
        'foodAvailable', coalesce(p_snapshot -> 'food' -> 'food_available', p_snapshot -> 'food' -> 'foodAvailable'),
        'vegetarianAvailable', coalesce(p_snapshot -> 'food' -> 'vegetarian_available', p_snapshot -> 'food' -> 'vegetarianAvailable'),
        'nonVegetarianAvailable', coalesce(p_snapshot -> 'food' -> 'non_vegetarian_available', p_snapshot -> 'food' -> 'nonVegetarianAvailable'),
        'eggsAvailable', coalesce(p_snapshot -> 'food' -> 'eggs_available', p_snapshot -> 'food' -> 'eggsAvailable'),
        'jainAvailable', coalesce(p_snapshot -> 'food' -> 'jain_available', p_snapshot -> 'food' -> 'jainAvailable'),
        'breakfastAvailable', coalesce(p_snapshot -> 'food' -> 'breakfast_available', p_snapshot -> 'food' -> 'breakfastAvailable'),
        'lunchAvailable', coalesce(p_snapshot -> 'food' -> 'lunch_available', p_snapshot -> 'food' -> 'lunchAvailable'),
        'eveningSnacksAvailable', coalesce(p_snapshot -> 'food' -> 'evening_snacks_available', p_snapshot -> 'food' -> 'eveningSnacksAvailable'),
        'dinnerAvailable', coalesce(p_snapshot -> 'food' -> 'dinner_available', p_snapshot -> 'food' -> 'dinnerAvailable'),
        'foodCarriageAvailable', coalesce(p_snapshot -> 'food' -> 'food_carriage_available', p_snapshot -> 'food' -> 'foodCarriageAvailable'),
        'selfCookingAvailable', coalesce(p_snapshot -> 'food' -> 'self_cooking_available', p_snapshot -> 'food' -> 'selfCookingAvailable'),
        'foodChargeMode', coalesce(p_snapshot -> 'food' -> 'food_charge_mode', p_snapshot -> 'food' -> 'foodChargeMode'),
        'foodType', coalesce(p_snapshot -> 'food' -> 'food_type', p_snapshot -> 'food' -> 'foodType'),
        'preparationType', coalesce(p_snapshot -> 'food' -> 'preparation_type', p_snapshot -> 'food' -> 'preparationType'),
        'servingMethod', coalesce(p_snapshot -> 'food' -> 'serving_method', p_snapshot -> 'food' -> 'servingMethod'),
        'additionalServings', coalesce(p_snapshot -> 'food' -> 'additional_servings', p_snapshot -> 'food' -> 'additionalServings'),
        'packedBreakfast', coalesce(p_snapshot -> 'food' -> 'packed_breakfast', p_snapshot -> 'food' -> 'packedBreakfast'),
        'packedLunch', coalesce(p_snapshot -> 'food' -> 'packed_lunch', p_snapshot -> 'food' -> 'packedLunch'),
        'specialDietaryRequests', coalesce(p_snapshot -> 'food' -> 'special_dietary_requests', p_snapshot -> 'food' -> 'specialDietaryRequests'),
        'sundayFoodAvailable', coalesce(p_snapshot -> 'food' -> 'sunday_food_available', p_snapshot -> 'food' -> 'sundayFoodAvailable'),
        'publicHolidayFoodAvailable', coalesce(p_snapshot -> 'food' -> 'public_holiday_food_available', p_snapshot -> 'food' -> 'publicHolidayFoodAvailable'),
        'menuConfigurationMode', coalesce(p_snapshot -> 'food' -> 'menu_configuration_mode', p_snapshot -> 'food' -> 'menuConfigurationMode'),
        'mealTimingMode', coalesce(p_snapshot -> 'food' -> 'meal_timing_mode', p_snapshot -> 'food' -> 'mealTimingMode'),
        'defaultMealTimings', coalesce(p_snapshot -> 'food' -> 'default_meal_timings', p_snapshot -> 'food' -> 'defaultMealTimings')
      ))
    end,
    'foodMenu', case
      when jsonb_typeof(p_snapshot -> 'food') = 'object'
        and coalesce(
          p_snapshot -> 'food' -> 'settings_configured',
          p_snapshot -> 'food' -> 'settingsConfigured',
          'true'::jsonb
        ) <> 'false'::jsonb
        and coalesce((p_snapshot -> 'food' ->> 'food_available')::boolean,
          (p_snapshot -> 'food' ->> 'foodAvailable')::boolean, false)
        and jsonb_typeof(coalesce(p_snapshot -> 'food_menu', p_snapshot -> 'foodMenu')) = 'array'
      then (
        select coalesce(jsonb_agg(jsonb_build_object(
          'dayOfWeek', coalesce(entry.value -> 'day_of_week', entry.value -> 'dayOfWeek'),
          'mealType', coalesce(entry.value -> 'meal_type', entry.value -> 'mealType'),
          'isAvailable', coalesce(entry.value -> 'is_available', entry.value -> 'isAvailable'),
          'dishes', entry.value -> 'dishes',
          'description', entry.value -> 'description',
          'dietaryType', coalesce(entry.value -> 'dietary_type', entry.value -> 'dietaryType'),
          'startTime', coalesce(entry.value -> 'start_time', entry.value -> 'startTime'),
          'endTime', coalesce(entry.value -> 'end_time', entry.value -> 'endTime'),
          'isSpecial', coalesce(entry.value -> 'is_special', entry.value -> 'isSpecial')
        ) order by entry.ordinality), '[]'::jsonb)
        from jsonb_array_elements(coalesce(p_snapshot -> 'food_menu', p_snapshot -> 'foodMenu'))
          with ordinality as entry(value, ordinality)
      )
      else '[]'::jsonb
    end
  )
$$;

revoke all on function public.property_food_snapshot_payload(jsonb)
  from public, anon, authenticated;

create or replace function public.get_public_property_detail_v4(p_property_id uuid)
returns jsonb
language plpgsql
security definer
stable
set search_path = pg_catalog, public
as $$
declare
  v_result jsonb;
  v_snapshot jsonb;
begin
  v_result := public.get_public_property_detail_v3(p_property_id);
  if v_result is null then return null; end if;
  select r.snapshot into v_snapshot
  from public.properties p
  join public.property_revisions r on r.id = p.approved_revision_id
  where p.id = p_property_id and r.status = 'APPROVED';
  return v_result
    || public.property_food_snapshot_payload(v_snapshot)
    || jsonb_build_object(
      'nearbyFacilities', coalesce(
        v_snapshot -> 'nearbyFacilities',
        v_snapshot -> 'nearby_facilities',
        '[]'::jsonb
      ),
      'photos', coalesce((
        select jsonb_agg(jsonb_build_object(
          'id', ph.id,
          'mediaUrl', ph.media_url,
          'sortOrder', rp.sort_order,
          'isCover', rp.is_cover
        ) order by rp.sort_order, rp.photo_id)
        from public.properties p
        join public.property_revision_photos rp on rp.revision_id = p.approved_revision_id
        join public.property_photos ph on ph.id = rp.photo_id
        where p.id = p_property_id
          and ph.upload_status = 'VERIFIED'
          and ph.media_url is not null
          and ph.public_object_key = ph.object_key
      ), '[]'::jsonb)
    );
end;
$$;

create or replace function public.owner_list_property_summaries_v2(
  p_limit integer default 20,
  p_offset integer default 0,
  p_search text default null,
  p_status text default null,
  p_property_id uuid default null
)
returns jsonb
language plpgsql
security definer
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
  if p_limit is null or p_offset is null or p_limit not between 1 and 50
    or p_offset < 0 or p_status not in (
      'ALL', 'APPROVED', 'PENDING', 'DRAFT', 'CORRECTIONS_REQUIRED', 'REJECTED'
    ) and p_status is not null
    or char_length(coalesce(p_search, '')) > 100 then
    raise exception 'Invalid property pagination filters' using errcode = '22023';
  end if;

  select jsonb_build_object(
    'items', coalesce(jsonb_agg(q.item order by q.created_at desc, q.id), '[]'::jsonb),
    'totalCount', (
      select count(*)
      from public.properties p
      left join public.property_locations l on l.property_id = p.id
      where p.owner_id = v_user_id and p.deleted_at is null
        and (p_property_id is null or p.id = p_property_id)
        and (p_search is null or concat_ws(' ', p.property_name, l.city, l.locality)
          ilike '%' || p_search || '%')
        and (p_status is null or p_status = 'ALL'
          or p_status = 'PENDING' and p.approval_status in ('PENDING_APPROVAL', 'UNDER_REVIEW')
          or p.approval_status = p_status)
    ),
    'statusCounts', (
      select jsonb_build_object(
        'ALL', count(*),
        'APPROVED', count(*) filter (where p.approval_status = 'APPROVED'),
        'PENDING', count(*) filter (where p.approval_status in ('PENDING_APPROVAL', 'UNDER_REVIEW')),
        'DRAFT', count(*) filter (where p.approval_status = 'DRAFT'),
        'CORRECTIONS_REQUIRED', count(*) filter (where p.approval_status = 'CORRECTIONS_REQUIRED'),
        'REJECTED', count(*) filter (where p.approval_status = 'REJECTED')
      )
      from public.properties p
      where p.owner_id = v_user_id and p.deleted_at is null
        and (p_property_id is null or p.id = p_property_id)
    )
  ) into v_result
  from (
    select p.id, p.created_at, jsonb_build_object(
      'id', p.id, 'propertyCode', p.property_code, 'propertyName', p.property_name,
      'propertyCategory', p.property_category, 'approvalStatus', p.approval_status,
      'listingStatus', p.listing_status, 'publicationStatus', p.publication_status,
      'submittedAt', p.submitted_at, 'submissionVersion', p.current_submission_version,
      'createdAt', p.created_at,
      'location', (
        select jsonb_build_object(
          'state', l.state, 'city', l.city, 'locality', l.locality,
          'completeAddress', l.complete_address, 'pinCode', l.pin_code,
          'verificationStatus', l.verification_status
        ) from public.property_locations l where l.property_id = p.id
      ),
      'photoCount', (
        select count(*) from public.property_photos ph
        where ph.property_id = p.id and ph.upload_status = 'VERIFIED'
      ),
      'photos', coalesce((
        select jsonb_agg(jsonb_build_object(
          'id', ph.id, 'objectKey', ph.object_key, 'mediaUrl', ph.media_url,
          'contentType', ph.content_type, 'fileSizeBytes', ph.file_size_bytes,
          'sortOrder', ph.sort_order, 'isCover', ph.is_cover,
          'uploadStatus', ph.upload_status
        ))
        from (
          select photo.* from public.property_photos photo
          where photo.property_id = p.id and photo.upload_status = 'VERIFIED'
          order by photo.is_cover desc, photo.sort_order, photo.created_at
          limit 1
        ) ph
      ), '[]'::jsonb),
      'amenities', '[]'::jsonb, 'food', null, 'foodMenu', '[]'::jsonb,
      'rules', null, 'reviewHistory', '[]'::jsonb
    ) as item
    from public.properties p
    left join public.property_locations l on l.property_id = p.id
    where p.owner_id = v_user_id and p.deleted_at is null
      and (p_property_id is null or p.id = p_property_id)
      and (p_search is null or concat_ws(' ', p.property_name, l.city, l.locality)
        ilike '%' || p_search || '%')
      and (p_status is null or p_status = 'ALL'
        or p_status = 'PENDING' and p.approval_status in ('PENDING_APPROVAL', 'UNDER_REVIEW')
        or p.approval_status = p_status)
    order by p.created_at desc, p.id
    limit p_limit offset p_offset
  ) q;
  return coalesce(v_result, jsonb_build_object(
    'items', '[]'::jsonb, 'totalCount', 0,
    'statusCounts', jsonb_build_object(
      'ALL', 0, 'APPROVED', 0, 'PENDING', 0, 'DRAFT', 0,
      'CORRECTIONS_REQUIRED', 0, 'REJECTED', 0
    )
  ));
end;
$$;

create or replace function public.owner_get_property_module_v1(
  p_property_id uuid,
  p_module text
)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_user_id uuid := auth.uid();
  v_property public.properties;
  v_revision public.property_revisions;
  v_snapshot jsonb;
  v_module_data jsonb;
  v_photos jsonb;
begin
  if v_user_id is null or not exists (
    select 1 from public.user_roles r
    join public.profiles p on p.id = r.user_id
    where r.user_id = v_user_id and r.role = 'OWNER'
      and p.registration_status = 'COMPLETED' and p.account_status = 'ACTIVE'
  ) then
    raise exception 'Active Owner account required' using errcode = '42501';
  end if;
  if p_module is null or p_module not in ('PROPERTY_SETTINGS', 'FOOD', 'RULES', 'FACILITIES') then
    raise exception 'Invalid property module' using errcode = '22023';
  end if;
  select * into v_property
  from public.properties p
  where p.id = p_property_id and p.owner_id = v_user_id and p.deleted_at is null
  for share;
  if not found or v_property.approval_status <> 'APPROVED' then
    raise exception 'Management modules are available only for approved properties'
      using errcode = '42501';
  end if;
  select * into v_revision
  from public.property_revisions r
  where r.id = case
      when v_property.pending_revision_id is not null then v_property.approved_revision_id
      else coalesce(v_property.draft_revision_id, v_property.approved_revision_id)
    end
    and r.property_id = p_property_id
    and r.status in ('DRAFT', 'APPROVED');
  if not found then
    raise exception 'Approved property revision is unavailable' using errcode = '22023';
  end if;
  v_snapshot := v_revision.snapshot;

  if p_module = 'PROPERTY_SETTINGS' then
    select coalesce(jsonb_agg(jsonb_build_object(
      'id', ph.id, 'objectKey', ph.object_key, 'mediaUrl', ph.media_url,
      'contentType', ph.content_type, 'fileSizeBytes', ph.file_size_bytes,
      'imageWidth', ph.image_width, 'imageHeight', ph.image_height,
      'sortOrder', coalesce(rp.sort_order, ph.sort_order),
      'isCover', coalesce(rp.is_cover, ph.is_cover),
      'uploadStatus', ph.upload_status, 'uploadExpiresAt', ph.upload_expires_at
    ) order by coalesce(rp.sort_order, ph.sort_order), ph.id), '[]'::jsonb)
    into v_photos
    from public.property_photos ph
    left join public.property_revision_photos rp
      on rp.revision_id = v_revision.id and rp.photo_id = ph.id
    where ph.property_id = p_property_id and ph.upload_status = 'VERIFIED'
      and (rp.photo_id is not null or ph.revision_id = v_revision.id);

    v_module_data := jsonb_build_object(
      'property_name', v_snapshot -> 'property_name',
      'property_category', v_snapshot -> 'property_category',
      'contact_person_name', v_snapshot -> 'contact_person_name',
      'primary_mobile', v_snapshot -> 'primary_mobile',
      'alternate_mobile', v_snapshot -> 'alternate_mobile',
      'whatsapp_contact', v_snapshot -> 'whatsapp_contact',
      'preferred_contact_hours', v_snapshot -> 'preferred_contact_hours',
      'property_visiting_hours', v_snapshot -> 'property_visiting_hours',
      'description', v_snapshot -> 'description',
      'location', v_snapshot -> 'location',
      'nearby_facilities', v_snapshot -> 'nearby_facilities',
      'photos', v_photos
    );
  elsif p_module = 'FOOD' then
    v_module_data := jsonb_build_object(
      'food', v_snapshot -> 'food',
      'food_menu', v_snapshot -> 'food_menu'
    );
  elsif p_module = 'RULES' then
    v_module_data := jsonb_build_object('rules', v_snapshot -> 'rules');
  else
    v_module_data := jsonb_build_object(
      'amenity_codes', v_snapshot -> 'amenity_codes',
      'amenity_settings', v_snapshot -> 'amenity_settings',
      'service_timings', v_snapshot -> 'service_timings'
    );
  end if;

  return jsonb_build_object(
    'property', jsonb_build_object(
      'id', v_property.id, 'propertyCode', v_property.property_code,
      'propertyName', v_snapshot ->> 'property_name',
      'propertyCategory', v_snapshot ->> 'property_category',
      'approvalStatus', v_property.approval_status,
      'listingStatus', v_property.listing_status,
      'publicationStatus', v_property.publication_status,
      'submissionVersion', v_property.current_submission_version,
      'revisionId', v_revision.id, 'createdAt', v_property.created_at
    ),
    'module', p_module,
    'data', v_module_data
  );
end;
$$;

create or replace function public.owner_save_property_module_v1(
  p_property_id uuid,
  p_module text,
  p_expected_revision_id uuid,
  p_patch jsonb
)
returns uuid
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_user_id uuid := auth.uid();
  v_property public.properties;
  v_revision public.property_revisions;
  v_revision_id uuid;
  v_snapshot jsonb;
  v_next_snapshot jsonb;
  v_module_data jsonb;
  v_food jsonb;
  v_rules jsonb;
  v_entry jsonb;
  v_key text;
  v_count integer;
  v_day integer;
  v_seen_menu jsonb := '{}'::jsonb;
begin
  if v_user_id is null or not exists (
    select 1 from public.user_roles r
    join public.profiles p on p.id = r.user_id
    where r.user_id = v_user_id and r.role = 'OWNER'
      and p.registration_status = 'COMPLETED' and p.account_status = 'ACTIVE'
  ) then
    raise exception 'Active Owner account required' using errcode = '42501';
  end if;
  if p_patch is null or jsonb_typeof(p_patch) <> 'object'
    or p_module is null or p_module not in ('PROPERTY_SETTINGS', 'FOOD', 'RULES', 'FACILITIES') then
    raise exception 'Invalid property module update' using errcode = '22023';
  end if;

  select * into v_property
  from public.properties p
  where p.id = p_property_id and p.owner_id = v_user_id and p.deleted_at is null
  for update;
  if not found or v_property.approval_status <> 'APPROVED'
    or v_property.pending_revision_id is not null then
    raise exception 'Property updates are unavailable while this property is under review'
      using errcode = '42501';
  end if;
  if v_property.draft_revision_id is distinct from p_expected_revision_id then
    raise exception 'Property revision conflict; reload the module before saving'
      using errcode = '40001';
  end if;

  select * into v_revision
  from public.property_revisions r
  where r.id = coalesce(v_property.draft_revision_id, v_property.approved_revision_id)
    and r.property_id = p_property_id and r.status in ('DRAFT', 'APPROVED')
  for update;
  if not found then
    raise exception 'Property revision is unavailable' using errcode = '22023';
  end if;
  v_snapshot := v_revision.snapshot;
  v_next_snapshot := v_snapshot;

  if p_module = 'PROPERTY_SETTINGS' then
    if p_patch - array[
      'property_name','property_category','contact_person_name','primary_mobile',
      'alternate_mobile','whatsapp_contact','preferred_contact_hours',
      'property_visiting_hours','description','location','nearby_facilities'
    ] <> '{}'::jsonb then
      raise exception 'Property settings patch contains unrelated fields' using errcode = '22023';
    end if;
    if p_patch ? 'location' then
      if jsonb_typeof(p_patch -> 'location') <> 'object' then
        raise exception 'Location updates must be objects' using errcode = '22023';
      end if;
      v_next_snapshot := jsonb_set(
        v_next_snapshot, '{location}',
        coalesce(v_snapshot -> 'location', '{}'::jsonb) || (p_patch -> 'location'), true
      );
    end if;
    v_next_snapshot := v_next_snapshot || (p_patch - 'location');
    if char_length(btrim(coalesce(v_next_snapshot ->> 'property_name', ''))) not between 2 and 100
      or coalesce(v_next_snapshot ->> 'property_category', '') not in ('Men''s PG', 'Women''s PG', 'Co-living')
      or char_length(btrim(coalesce(v_next_snapshot ->> 'contact_person_name', ''))) not between 2 and 100
      or coalesce(v_next_snapshot ->> 'primary_mobile', '') !~ '^\+91[6-9][0-9]{9}$'
      or coalesce(v_next_snapshot ->> 'alternate_mobile', '') <> ''
        and v_next_snapshot ->> 'alternate_mobile' !~ '^\+91[6-9][0-9]{9}$'
      or coalesce(v_next_snapshot ->> 'whatsapp_contact', '') <> ''
        and v_next_snapshot ->> 'whatsapp_contact' !~ '^\+91[6-9][0-9]{9}$'
      or char_length(coalesce(v_next_snapshot ->> 'description', '')) > 2000 then
      raise exception 'Property details are invalid' using errcode = '22023';
    end if;
    if jsonb_typeof(v_next_snapshot -> 'location') is distinct from 'object'
      or char_length(btrim(coalesce(v_next_snapshot #>> '{location,state}', ''))) = 0
      or char_length(btrim(coalesce(v_next_snapshot #>> '{location,city}', ''))) = 0
      or char_length(btrim(coalesce(v_next_snapshot #>> '{location,locality}', ''))) = 0
      or char_length(btrim(coalesce(v_next_snapshot #>> '{location,complete_address}', ''))) = 0
      or coalesce(v_next_snapshot #>> '{location,pin_code}', '') !~ '^[0-9]{6}$'
      or jsonb_typeof(v_next_snapshot #> '{location,latitude}') is distinct from 'number'
      or jsonb_typeof(v_next_snapshot #> '{location,longitude}') is distinct from 'number'
      or char_length(v_next_snapshot #>> '{location,latitude}') > 16
      or char_length(v_next_snapshot #>> '{location,longitude}') > 16 then
      raise exception 'Property location is invalid' using errcode = '22023';
    end if;
    if (v_next_snapshot #>> '{location,latitude}')::numeric not between -90 and 90
      or (v_next_snapshot #>> '{location,longitude}')::numeric not between -180 and 180 then
      raise exception 'Property map coordinates are out of range' using errcode = '22023';
    end if;
    if p_patch ? 'nearby_facilities'
      and (jsonb_typeof(p_patch -> 'nearby_facilities') is distinct from 'array'
        or jsonb_array_length(p_patch -> 'nearby_facilities') > 30) then
      raise exception 'Nearby facilities must be an array' using errcode = '22023';
    end if;
    if p_patch ? 'nearby_facilities' then
      select count(*) into v_count
      from jsonb_array_elements(p_patch -> 'nearby_facilities') item(value)
      join public.nearby_facilities_master fm
        on fm.facility_code = item.value ->> 'facility_code' and fm.is_active
      where jsonb_typeof(item.value) = 'object'
        and item.value ->> 'distance_code' in (
          'WITHIN_500M', 'FROM_500M_TO_1KM', 'FROM_1KM_TO_3KM',
          'FROM_3KM_TO_5KM', 'ABOVE_5KM', 'NOT_SPECIFIED'
        );
      if v_count <> jsonb_array_length(p_patch -> 'nearby_facilities') then
        raise exception 'Nearby facility data is invalid' using errcode = '22023';
      end if;
    end if;
  elsif p_module = 'FOOD' then
    if p_patch - array['food','food_menu'] <> '{}'::jsonb
      or not (p_patch ? 'food') or not (p_patch ? 'food_menu')
      or jsonb_typeof(p_patch -> 'food_menu') is distinct from 'array' then
      raise exception 'Food module patch is invalid' using errcode = '22023';
    end if;
    if jsonb_typeof(p_patch -> 'food') = 'null' then
      if jsonb_array_length(p_patch -> 'food_menu') <> 0 then
        raise exception 'Unconfigured food cannot include a menu' using errcode = '22023';
      end if;
      v_next_snapshot := jsonb_set(v_next_snapshot, '{food}', 'null'::jsonb, true);
    elsif jsonb_typeof(p_patch -> 'food') = 'object' then
      v_food := case
        when jsonb_typeof(v_snapshot -> 'food') = 'object' then v_snapshot -> 'food'
        else '{}'::jsonb
      end || (p_patch -> 'food');
      foreach v_key in array array[
        'food_available','vegetarian_available','non_vegetarian_available','eggs_available',
        'jain_available','breakfast_available','lunch_available','evening_snacks_available',
        'dinner_available','food_carriage_available','self_cooking_available','packed_breakfast',
        'packed_lunch','special_dietary_requests','sunday_food_available',
        'public_holiday_food_available'
      ] loop
        if not (v_food ? v_key)
          or jsonb_typeof(v_food -> v_key) is distinct from 'boolean' then
          raise exception 'Food settings must contain boolean fields' using errcode = '22023';
        end if;
      end loop;
      if (v_food ->> 'food_available')::boolean then
        if coalesce(v_food ->> 'food_type', '') not in ('VEGETARIAN','NON_VEGETARIAN','BOTH')
          or coalesce(v_food ->> 'preparation_type', '') not in ('IN_HOUSE','EXTERNAL_CATERING')
          or coalesce(v_food ->> 'serving_method', '') not in ('BUFFET','FIXED_PORTIONS','BOTH')
          or coalesce(v_food ->> 'additional_servings', '') not in ('AVAILABLE','LIMITED','UNAVAILABLE')
          or coalesce(v_food ->> 'food_charge_mode', '') not in ('INCLUDED','SEPARATE','NOT_APPLICABLE')
          or coalesce(v_food ->> 'menu_configuration_mode', '') not in ('SAME_DAILY','WEEKDAY_WEEKEND','CUSTOM_SEVEN_DAY')
          or coalesce(v_food ->> 'meal_timing_mode', '') not in ('SAME_DAILY','WEEKDAY_WEEKEND','CUSTOM')
          or jsonb_typeof(v_food -> 'default_meal_timings') is distinct from 'object'
          or jsonb_array_length(p_patch -> 'food_menu') <> 28 then
          raise exception 'Available food requires a configured weekly menu' using errcode = '22023';
        end if;
        if exists (
          select 1
          from jsonb_each(v_food -> 'default_meal_timings') timing(key, value)
          where timing.key not in ('BREAKFAST', 'LUNCH', 'SNACKS', 'DINNER')
            or jsonb_typeof(timing.value) is distinct from 'object'
            or not (timing.value ? 'start') or not (timing.value ? 'end')
            or jsonb_typeof(timing.value -> 'start') is distinct from 'string'
              and jsonb_typeof(timing.value -> 'start') is distinct from 'null'
            or jsonb_typeof(timing.value -> 'end') is distinct from 'string'
              and jsonb_typeof(timing.value -> 'end') is distinct from 'null'
            or coalesce(timing.value ->> 'start', '') <> ''
              and coalesce(timing.value ->> 'start', '') !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'
            or coalesce(timing.value ->> 'end', '') <> ''
              and coalesce(timing.value ->> 'end', '') !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'
            or coalesce(timing.value ->> 'start', '') = ''
              and coalesce(timing.value ->> 'end', '') <> ''
            or coalesce(timing.value ->> 'start', '') <> ''
              and coalesce(timing.value ->> 'end', '') = ''
            or coalesce(timing.value ->> 'start', '') >= coalesce(timing.value ->> 'end', '')
              and coalesce(timing.value ->> 'end', '') <> ''
        ) then
          raise exception 'Default meal timings are invalid' using errcode = '22023';
        end if;
        select count(*) into v_count
        from jsonb_array_elements(p_patch -> 'food_menu') menu(value)
        where jsonb_typeof(menu.value -> 'is_available') = 'boolean'
          and (menu.value ->> 'is_available')::boolean;
        if v_count = 0 then
          raise exception 'Available food requires at least one available meal' using errcode = '22023';
        end if;
        for v_entry in select value from jsonb_array_elements(p_patch -> 'food_menu')
        loop
          if jsonb_typeof(v_entry) is distinct from 'object'
            or jsonb_typeof(v_entry -> 'day_of_week') is distinct from 'number'
            or coalesce(v_entry ->> 'day_of_week', '') !~ '^[1-7]$'
            or coalesce(v_entry ->> 'meal_type', '') not in ('BREAKFAST','LUNCH','SNACKS','DINNER')
            or jsonb_typeof(v_entry -> 'is_available') is distinct from 'boolean'
            or jsonb_typeof(v_entry -> 'is_special') is distinct from 'boolean'
            or jsonb_typeof(v_entry -> 'dishes') is distinct from 'array'
            or coalesce(v_entry ->> 'dietary_type', '') not in (
              'VEGETARIAN','NON_VEGETARIAN','EGG','JAIN','MIXED','NOT_SPECIFIED'
            )
            or not (v_entry ? 'description')
            or jsonb_typeof(v_entry -> 'description') is distinct from 'string'
              and jsonb_typeof(v_entry -> 'description') is distinct from 'null'
            or not (v_entry ? 'start_time') or not (v_entry ? 'end_time')
            or jsonb_typeof(v_entry -> 'start_time') is distinct from 'string'
              and jsonb_typeof(v_entry -> 'start_time') is distinct from 'null'
            or jsonb_typeof(v_entry -> 'end_time') is distinct from 'string'
              and jsonb_typeof(v_entry -> 'end_time') is distinct from 'null'
            or char_length(coalesce(v_entry ->> 'description', '')) > 500
            or coalesce(v_entry ->> 'start_time', '') <> ''
              and coalesce(v_entry ->> 'start_time', '') !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'
            or coalesce(v_entry ->> 'end_time', '') <> ''
              and coalesce(v_entry ->> 'end_time', '') !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'
            or coalesce(v_entry ->> 'start_time', '') = ''
              and coalesce(v_entry ->> 'end_time', '') <> ''
            or coalesce(v_entry ->> 'start_time', '') <> ''
              and coalesce(v_entry ->> 'end_time', '') = ''
            or coalesce(v_entry ->> 'start_time', '') >= coalesce(v_entry ->> 'end_time', '')
              and coalesce(v_entry ->> 'end_time', '') <> '' then
            raise exception 'Weekly menu entry is invalid' using errcode = '22023';
          else
            if coalesce(v_food ->> 'menu_configuration_mode', '') <> 'NOT_CONFIGURED'
              or jsonb_array_length(p_patch -> 'food_menu') <> 0
              or exists (
                select 1 from unnest(array[
                  'vegetarian_available','non_vegetarian_available','eggs_available','jain_available',
                  'breakfast_available','lunch_available','evening_snacks_available','dinner_available',
                  'food_carriage_available','self_cooking_available','packed_breakfast','packed_lunch',
                  'special_dietary_requests','sunday_food_available','public_holiday_food_available'
                ]) k(key)
                where (v_food ->> k.key)::boolean
              ) then
              raise exception 'Disabled food cannot include food services or a menu' using errcode = '22023';
            end if;
            v_food := v_food || jsonb_build_object(
              'food_type', null, 'preparation_type', null, 'serving_method', null,
              'additional_servings', null, 'food_charge_mode', 'NOT_APPLICABLE',
              'meal_timing_mode', null, 'default_meal_timings', '{}'::jsonb
            );
          end if;
          v_day := (v_entry ->> 'day_of_week')::integer;
          v_key := v_day::text || ':' || (v_entry ->> 'meal_type');
          if v_seen_menu ? v_key then
            raise exception 'Weekly menu contains duplicate day and meal entries' using errcode = '22023';
          end if;
          v_seen_menu := v_seen_menu || jsonb_build_object(v_key, true);
          select count(*) into v_count
          from jsonb_array_elements(v_entry -> 'dishes') dish(value)
          where jsonb_typeof(dish.value) is distinct from 'string'
            or char_length(btrim(dish.value #>> '{}')) = 0
            or char_length(dish.value #>> '{}') > 100;
          if v_count > 0 or jsonb_array_length(v_entry -> 'dishes') > 12 then
            raise exception 'Weekly menu dishes are invalid' using errcode = '22023';
          end if;
          if (v_entry ->> 'is_available')::boolean
            and (jsonb_array_length(v_entry -> 'dishes') = 0
              or coalesce(v_entry ->> 'start_time', '') !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'
              or coalesce(v_entry ->> 'end_time', '') !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'
              or v_entry ->> 'start_time' >= v_entry ->> 'end_time') then
            raise exception 'Available menu entries require dishes and valid timings' using errcode = '22023';
          end if;
          if not (v_entry ->> 'is_available')::boolean
            and jsonb_array_length(v_entry -> 'dishes') > 0 then
            raise exception 'Unavailable menu entries cannot list dishes' using errcode = '22023';
          end if;
        end loop;
      end if;
      v_next_snapshot := jsonb_set(v_next_snapshot, '{food}', v_food, true);
    else
      raise exception 'Food must be configured or explicitly cleared' using errcode = '22023';
    end if;
    v_next_snapshot := jsonb_set(v_next_snapshot, '{food_menu}', p_patch -> 'food_menu', true);
  elsif p_module = 'RULES' then
    if p_patch - array['rules'] <> '{}'::jsonb
      or not (p_patch ? 'rules') then
      raise exception 'Rules module patch is invalid' using errcode = '22023';
    end if;
    if jsonb_typeof(p_patch -> 'rules') = 'null' then
      v_next_snapshot := jsonb_set(v_next_snapshot, '{rules}', 'null'::jsonb, true);
    elsif jsonb_typeof(p_patch -> 'rules') = 'object' then
      v_rules := case
        when jsonb_typeof(v_snapshot -> 'rules') = 'object' then v_snapshot -> 'rules'
        else '{}'::jsonb
      end || (p_patch -> 'rules');
      foreach v_key in array array[
        'full_day_access','in_room_cooking_allowed','smoking_allowed','alcohol_allowed',
        'pets_allowed','night_shift_accommodation','family_visitors','visitor_registration',
        'food_delivery_allowed','personal_refrigerator_allowed','loud_music_allowed',
        'room_decorations_allowed','personal_appliances_allowed','room_sharing_changes_allowed'
      ] loop
        if not (v_rules ? v_key)
          or jsonb_typeof(v_rules -> v_key) is distinct from 'boolean' then
          raise exception 'Rule settings must use boolean values' using errcode = '22023';
        end if;
      end loop;
      if jsonb_typeof(coalesce(v_rules -> 'custom_rules', '[]'::jsonb)) is distinct from 'array'
        or jsonb_array_length(coalesce(v_rules -> 'custom_rules', '[]'::jsonb)) > 20 then
        raise exception 'Custom rules are invalid' using errcode = '22023';
      end if;
      for v_entry in select value from jsonb_array_elements(coalesce(v_rules -> 'custom_rules', '[]'::jsonb))
      loop
        if jsonb_typeof(v_entry) is distinct from 'object'
          or char_length(btrim(coalesce(v_entry ->> 'title', ''))) not between 1 and 100
          or char_length(btrim(coalesce(v_entry ->> 'description', ''))) not between 1 and 500 then
          raise exception 'Custom rule entry is invalid' using errcode = '22023';
        end if;
      end loop;
      if coalesce(v_rules ->> 'visitor_policy', '') not in ('NOT_ALLOWED','COMMON_AREAS_ONLY','ALLOWED_WITH_HOURS','ALLOWED')
        or coalesce(v_rules ->> 'overnight_guest_policy', '') not in ('NOT_ALLOWED','PRIOR_APPROVAL','ALLOWED')
        or coalesce(v_rules ->> 'outside_food_policy', '') not in ('ALLOWED','NOT_ALLOWED','COMMON_AREAS_ONLY')
        or coalesce(v_rules ->> 'notice_period_days', '') !~ '^[0-9]{1,3}$' then
        raise exception 'Property rule selections are invalid' using errcode = '22023';
      end if;
      if (v_rules ->> 'notice_period_days')::integer not between 0 and 180 then
        raise exception 'Property notice period is invalid' using errcode = '22023';
      end if;
      if not coalesce((v_rules ->> 'full_day_access')::boolean, false)
        and (coalesce(v_rules ->> 'entry_time', '') !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'
          or coalesce(v_rules ->> 'exit_time', '') !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$') then
        raise exception 'Entry and exit times are invalid' using errcode = '22023';
      end if;
      v_next_snapshot := jsonb_set(v_next_snapshot, '{rules}', v_rules, true);
    else
      raise exception 'Rules must be an object or explicitly cleared' using errcode = '22023';
    end if;
  else
    if p_patch - array['amenity_codes','amenity_settings','service_timings'] <> '{}'::jsonb
      or jsonb_typeof(p_patch -> 'amenity_codes') is distinct from 'array'
      or jsonb_typeof(p_patch -> 'amenity_settings') is distinct from 'object'
      or jsonb_typeof(p_patch -> 'service_timings') is distinct from 'array' then
      raise exception 'Facility module patch is invalid' using errcode = '22023';
    end if;
    if jsonb_array_length(p_patch -> 'amenity_codes') > 40
      or jsonb_array_length(p_patch -> 'service_timings') > 16 then
      raise exception 'Facility module exceeds supported limits' using errcode = '22023';
    end if;
    select count(*) into v_count
    from jsonb_array_elements_text(p_patch -> 'amenity_codes') a(code)
    join public.amenities_master am on am.amenity_code = a.code and am.is_active;
    if v_count <> jsonb_array_length(p_patch -> 'amenity_codes') then
      raise exception 'An unsupported facility was selected' using errcode = '22023';
    end if;
    v_next_snapshot := jsonb_set(v_next_snapshot, '{amenity_codes}', p_patch -> 'amenity_codes', true);
    v_next_snapshot := jsonb_set(v_next_snapshot, '{amenity_settings}', p_patch -> 'amenity_settings', true);
    v_next_snapshot := jsonb_set(v_next_snapshot, '{service_timings}', p_patch -> 'service_timings', true);
    for v_entry in select value from jsonb_array_elements(p_patch -> 'service_timings')
    loop
      if jsonb_typeof(v_entry) <> 'object'
        or coalesce(v_entry ->> 'service_code', '') not in (
          'PROPERTY_ENTRY','MAIN_GATE','LATE_NIGHT_ENTRY','VISITOR','HOT_WATER',
          'WASHING_MACHINE','LAUNDRY_COLLECTION','LAUNDRY_DELIVERY',
          'SELF_COOKING_KITCHEN','HOUSEKEEPING','GYM','COMMON_TELEVISION',
          'TERRACE_ACCESS','QUIET_HOURS','MANAGER_AVAILABILITY','EMERGENCY_ASSISTANCE'
        )
        or coalesce(v_entry ->> 'timing_mode', '') not in ('AVAILABLE_24_HOURS','FIXED_HOURS','NOT_APPLICABLE','CUSTOM')
        or jsonb_typeof(coalesce(v_entry -> 'schedule', '{}'::jsonb)) <> 'object' then
        raise exception 'Service timing data is invalid' using errcode = '22023';
      end if;
      if v_entry ->> 'timing_mode' = 'FIXED_HOURS'
        and (coalesce(v_entry ->> 'start_time', '') !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'
          or coalesce(v_entry ->> 'end_time', '') !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$') then
        raise exception 'Fixed service timings require valid times' using errcode = '22023';
      end if;
    end loop;
  end if;

  v_revision_id := public.owner_begin_property_revision(p_property_id, v_next_snapshot);
  perform public.owner_save_property_revision(v_revision_id, v_next_snapshot);
  return v_revision_id;
end;
$$;

revoke all on function public.owner_list_property_summaries_v2(integer,integer,text,text,uuid)
  from public, anon;
revoke all on function public.owner_begin_property_revision(uuid,jsonb)
  from public, anon, authenticated;
revoke all on function public.owner_save_property_revision(uuid,jsonb)
  from public, anon, authenticated;
revoke all on function public.owner_save_property_draft(uuid,uuid,jsonb),
  public.owner_save_property_draft_v2(uuid,uuid,jsonb),
  public.owner_save_property_draft_v3(uuid,uuid,jsonb),
  public.owner_save_property_draft_v4(uuid,uuid,jsonb),
  public.owner_save_property_draft_v5(uuid,uuid,jsonb),
  public.owner_save_property_draft_v5_legacy(uuid,uuid,jsonb)
  from public, anon, authenticated;
revoke all on function public.admin_begin_property_approval(uuid,integer),
  public.admin_complete_property_approval(uuid,integer,jsonb),
  public.admin_fail_property_publication(uuid,integer,text),
  public.admin_review_property(uuid,integer,text,text),
  public.admin_finish_property_unpublish(uuid)
  from public, anon, authenticated;
revoke all on function public.get_public_property_listings_v3(
  integer,integer,text,text,text,text,text,boolean,text,text,text
), public.get_public_property_detail_v3(uuid)
  from public, anon, authenticated;
revoke all on function public.get_public_property_listings(
  integer,integer,text,text,text,text,text
), public.get_public_property_detail(uuid)
  from public, anon, authenticated;
revoke all on function public.get_public_property_listings_v2(
  integer,integer,text,text,text,text,text,boolean
), public.get_public_property_detail_v2(uuid)
  from public, anon, authenticated;
revoke all on function public.owner_save_property_draft_v6(uuid,uuid,jsonb)
  from public, anon;
revoke all on function public.owner_get_property_module_v1(uuid,text)
  from public, anon;
revoke all on function public.owner_save_property_module_v1(uuid,text,uuid,jsonb)
  from public, anon;
grant execute on function public.owner_list_property_summaries_v2(integer,integer,text,text,uuid)
  to authenticated;
grant execute on function public.owner_save_property_draft_v6(uuid,uuid,jsonb)
  to authenticated;
grant execute on function public.owner_get_property_module_v1(uuid,text)
  to authenticated;
grant execute on function public.owner_save_property_module_v1(uuid,text,uuid,jsonb)
  to authenticated;

notify pgrst, 'reload schema';
commit;
