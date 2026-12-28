begin;

-- M24: preserve M17 module authorization, revision locking, and food null semantics.
create function public.property_module_snapshot_compat_v1(
  p_property_id uuid,
  p_snapshot jsonb
)
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
declare
  v_result jsonb := p_snapshot;
  v_property_data jsonb;
  v_registered jsonb;
  v_food_data jsonb;
  v_property_food_data jsonb;
  v_rules_data jsonb;
  v_property_rules_data jsonb;
  v_location jsonb;
  v_property_location jsonb;
  v_registered_location jsonb;
  v_field record;
  v_value jsonb;
  v_value_found boolean;
  v_property public.properties;
begin
  if jsonb_typeof(p_snapshot) is distinct from 'object' then
    raise exception 'Property revision snapshot must be an object' using errcode = '22023';
  end if;

  select * into v_property
  from public.properties p
  where p.id = p_property_id and p.deleted_at is null;
  if not found then
    raise exception 'Property not found' using errcode = 'P0002';
  end if;
  v_property_data := case
    when jsonb_typeof(p_snapshot -> 'property') = 'object' then p_snapshot -> 'property'
    else '{}'::jsonb
  end;
  v_registered := public.property_registration_payload(p_property_id);

  for v_field in
    select * from (values
      ('property_name', 'propertyName'),
      ('property_category', 'propertyCategory'),
      ('accommodation_type', 'accommodationType'),
      ('established_year', 'establishedYear'),
      ('managed_by', 'managedBy'),
      ('contact_person_name', 'contactPersonName'),
      ('primary_mobile', 'primaryMobile'),
      ('alternate_mobile', 'alternateMobile'),
      ('whatsapp_contact', 'whatsappContact'),
      ('preferred_contact_hours', 'preferredContactHours'),
      ('property_visiting_hours', 'propertyVisitingHours'),
      ('description', 'description')
    ) as fields(snake_key, camel_key)
  loop
    v_value_found := false;
    if v_result ? v_field.snake_key then
      v_value := v_result -> v_field.snake_key;
      v_value_found := true;
    elsif v_result ? v_field.camel_key then
      v_value := v_result -> v_field.camel_key;
      v_value_found := true;
    elsif v_property_data ? v_field.snake_key then
      v_value := v_property_data -> v_field.snake_key;
      v_value_found := true;
    elsif v_property_data ? v_field.camel_key then
      v_value := v_property_data -> v_field.camel_key;
      v_value_found := true;
    end if;
    if not v_value_found then
      v_value := case v_field.snake_key
        when 'property_name' then to_jsonb(v_property.property_name)
        when 'property_category' then to_jsonb(v_property.property_category)
        when 'contact_person_name' then to_jsonb(v_property.contact_person_name)
        when 'primary_mobile' then to_jsonb(v_property.primary_mobile)
        when 'alternate_mobile' then to_jsonb(v_property.alternate_mobile)
        when 'whatsapp_contact' then to_jsonb(v_property.whatsapp_contact)
        when 'description' then to_jsonb(v_property.description)
        else coalesce(nullif(v_registered -> v_field.camel_key, 'null'::jsonb), 'null'::jsonb)
      end;
    end if;
    v_result := jsonb_set(v_result, array[v_field.snake_key], coalesce(v_value, 'null'::jsonb), true);
  end loop;

  if v_result ? 'location' then
    v_location := v_result -> 'location';
  elsif v_property_data ? 'location' then
    v_location := v_property_data -> 'location';
  elsif v_registered ? 'location' then
    v_location := v_registered -> 'location';
  end if;
  if jsonb_typeof(v_location) = 'object' then
    v_property_location := case
      when jsonb_typeof(v_property_data -> 'location') = 'object'
        then v_property_data -> 'location'
      else '{}'::jsonb
    end;
    v_registered_location := case
      when jsonb_typeof(v_registered -> 'location') = 'object'
        then v_registered -> 'location'
      else '{}'::jsonb
    end;
    for v_field in
      select * from (values
        ('country', 'country'),
        ('state', 'state'),
        ('city', 'city'),
        ('locality', 'locality'),
        ('complete_address', 'completeAddress'),
        ('building_door_number', 'buildingDoorNumber'),
        ('pin_code', 'pinCode'),
        ('landmark', 'landmark'),
        ('latitude', 'latitude'),
        ('longitude', 'longitude'),
        ('gps_accuracy_meters', 'gpsAccuracyMeters'),
        ('location_source', 'locationSource'),
        ('location_captured_at', 'locationCapturedAt'),
        ('road_access_type', 'roadAccessType')
      ) as fields(snake_key, camel_key)
    loop
      if v_location ? v_field.snake_key then
        v_value := v_location -> v_field.snake_key;
      elsif v_location ? v_field.camel_key then
        v_value := v_location -> v_field.camel_key;
      elsif v_property_location ? v_field.snake_key then
        v_value := v_property_location -> v_field.snake_key;
      elsif v_property_location ? v_field.camel_key then
        v_value := v_property_location -> v_field.camel_key;
      elsif v_registered_location ? v_field.snake_key then
        v_value := v_registered_location -> v_field.snake_key;
      elsif v_registered_location ? v_field.camel_key then
        v_value := v_registered_location -> v_field.camel_key;
      else
        v_value := null;
      end if;
      if v_location ? v_field.snake_key
        or v_location ? v_field.camel_key
        or v_property_location ? v_field.snake_key
        or v_property_location ? v_field.camel_key
        or v_registered_location ? v_field.snake_key
        or v_registered_location ? v_field.camel_key then
        v_location := jsonb_set(v_location, array[v_field.snake_key], v_value, true);
      end if;
    end loop;
    v_result := jsonb_set(v_result, '{location}', v_location, true);
  elsif not (v_result ? 'location') then
    v_result := jsonb_set(v_result, '{location}', 'null'::jsonb, true);
  end if;

  for v_field in
    select * from (values
      ('nearby_facilities', 'nearbyFacilities'),
      ('amenity_codes', 'amenityCodes'),
      ('amenity_settings', 'amenitySettings'),
      ('service_timings', 'serviceTimings'),
      ('food_menu', 'foodMenu')
    ) as fields(snake_key, camel_key)
  loop
    if not (v_result ? v_field.snake_key) then
      v_value_found := false;
      if v_result ? v_field.camel_key then
        v_value := v_result -> v_field.camel_key;
        v_value_found := true;
      elsif v_property_data ? v_field.snake_key then
        v_value := v_property_data -> v_field.snake_key;
        v_value_found := true;
      elsif v_property_data ? v_field.camel_key then
        v_value := v_property_data -> v_field.camel_key;
        v_value_found := true;
      end if;
      if v_value_found then
        v_result := jsonb_set(v_result, array[v_field.snake_key], v_value, true);
      end if;
    end if;
  end loop;

  if not (v_result ? 'amenity_codes') then
    v_value_found := false;
    if v_result ? 'amenities' then
      v_value := v_result -> 'amenities';
      v_value_found := true;
    elsif v_property_data ? 'amenities' then
      v_value := v_property_data -> 'amenities';
      v_value_found := true;
    end if;
    if v_value_found and jsonb_typeof(v_value) = 'array' then
      select coalesce(jsonb_agg(
        case
          when jsonb_typeof(item.value) = 'object' then
            coalesce(
              nullif(item.value -> 'code', 'null'::jsonb),
              nullif(item.value -> 'amenity_code', 'null'::jsonb),
              nullif(item.value -> 'amenityCode', 'null'::jsonb)
            )
          else item.value
        end order by item.ordinality
      ), '[]'::jsonb)
      into v_value
      from jsonb_array_elements(v_value) with ordinality as item(value, ordinality);
    elsif not v_value_found then
      select coalesce(jsonb_agg(am.amenity_code order by am.display_order), '[]'::jsonb)
      into v_value
      from public.property_amenities pa
      join public.amenities_master am on am.id = pa.amenity_id
      where pa.property_id = p_property_id;
    end if;
    v_result := jsonb_set(v_result, '{amenity_codes}', v_value, true);
  end if;

  if not (v_result ? 'food') then
    if v_property_data ? 'food' then
      v_result := jsonb_set(v_result, '{food}', v_property_data -> 'food', true);
    else
      v_food_data := public.property_food_payload(p_property_id);
      v_result := jsonb_set(v_result, '{food}', coalesce(v_food_data -> 'food', 'null'::jsonb), true);
    end if;
  end if;
  if jsonb_typeof(v_result -> 'food') = 'object' then
    v_food_data := v_result -> 'food';
    v_property_food_data := case
      when jsonb_typeof(v_property_data -> 'food') = 'object'
        then v_property_data -> 'food'
      else '{}'::jsonb
    end;
    for v_field in
      select * from (values
        ('food_available', 'foodAvailable'),
        ('vegetarian_available', 'vegetarianAvailable'),
        ('non_vegetarian_available', 'nonVegetarianAvailable'),
        ('eggs_available', 'eggsAvailable'),
        ('jain_available', 'jainAvailable'),
        ('breakfast_available', 'breakfastAvailable'),
        ('lunch_available', 'lunchAvailable'),
        ('evening_snacks_available', 'eveningSnacksAvailable'),
        ('dinner_available', 'dinnerAvailable'),
        ('food_carriage_available', 'foodCarriageAvailable'),
        ('self_cooking_available', 'selfCookingAvailable'),
        ('food_charge_mode', 'foodChargeMode'),
        ('food_type', 'foodType'),
        ('preparation_type', 'preparationType'),
        ('serving_method', 'servingMethod'),
        ('additional_servings', 'additionalServings'),
        ('packed_breakfast', 'packedBreakfast'),
        ('packed_lunch', 'packedLunch'),
        ('special_dietary_requests', 'specialDietaryRequests'),
        ('sunday_food_available', 'sundayFoodAvailable'),
        ('public_holiday_food_available', 'publicHolidayFoodAvailable'),
        ('menu_configuration_mode', 'menuConfigurationMode'),
        ('meal_timing_mode', 'mealTimingMode'),
        ('default_meal_timings', 'defaultMealTimings'),
        ('settings_configured', 'settingsConfigured')
      ) as fields(snake_key, camel_key)
    loop
      if not (v_food_data ? v_field.snake_key)
        and v_food_data ? v_field.camel_key then
        v_value := v_food_data -> v_field.camel_key;
        v_food_data := jsonb_set(v_food_data, array[v_field.snake_key], v_value, true);
      elsif not (v_food_data ? v_field.snake_key)
        and not (v_food_data ? v_field.camel_key)
        and v_property_food_data ? v_field.snake_key then
        v_food_data := jsonb_set(
          v_food_data,
          array[v_field.snake_key],
          v_property_food_data -> v_field.snake_key,
          true
        );
      elsif not (v_food_data ? v_field.snake_key)
        and not (v_food_data ? v_field.camel_key)
        and v_property_food_data ? v_field.camel_key then
        v_food_data := jsonb_set(
          v_food_data,
          array[v_field.snake_key],
          v_property_food_data -> v_field.camel_key,
          true
        );
      end if;
    end loop;
    v_result := jsonb_set(v_result, '{food}', v_food_data, true);
  end if;

  if not (v_result ? 'food_menu') then
    if (
        jsonb_typeof(v_result -> 'food') is distinct from 'object'
        and jsonb_typeof(v_result -> 'food') is distinct from 'null'
      )
      or jsonb_typeof(v_result -> 'food') = 'null'
      or (
        jsonb_typeof(v_result -> 'food') = 'object'
        and not ((v_result -> 'food') ? 'food_available')
      )
      or (
        jsonb_typeof(v_result -> 'food') = 'object'
        and (v_result -> 'food') ? 'food_available'
        and (
          jsonb_typeof(v_result #> '{food,food_available}') is distinct from 'boolean'
          or (v_result #>> '{food,food_available}') = 'false'
        )
      ) then
      v_result := jsonb_set(v_result, '{food_menu}', '[]'::jsonb, true);
    else
      v_food_data := public.property_food_payload(p_property_id);
      v_result := jsonb_set(
        v_result,
        '{food_menu}',
        coalesce(v_food_data -> 'foodMenu', '[]'::jsonb),
        true
      );
    end if;
  end if;

  if not (v_result ? 'rules') then
    if v_property_data ? 'rules' then
      v_rules_data := v_property_data -> 'rules';
    else
      v_rules_data := public.property_rules_payload(p_property_id);
    end if;
    v_result := jsonb_set(v_result, '{rules}', v_rules_data, true);
  end if;
  if jsonb_typeof(v_result -> 'rules') = 'object' then
    v_rules_data := v_result -> 'rules';
    v_property_rules_data := case
      when jsonb_typeof(v_property_data -> 'rules') = 'object'
        then v_property_data -> 'rules'
      else '{}'::jsonb
    end;
    for v_field in
      select * from (values
        ('full_day_access', 'fullDayAccess'),
        ('entry_time', 'entryTime'),
        ('exit_time', 'exitTime'),
        ('visitor_policy', 'visitorPolicy'),
        ('overnight_guest_policy', 'overnightGuestPolicy'),
        ('outside_food_policy', 'outsideFoodPolicy'),
        ('in_room_cooking_allowed', 'inRoomCookingAllowed'),
        ('smoking_allowed', 'smokingAllowed'),
        ('alcohol_allowed', 'alcoholAllowed'),
        ('pets_allowed', 'petsAllowed'),
        ('quiet_hours_start', 'quietHoursStart'),
        ('quiet_hours_end', 'quietHoursEnd'),
        ('notice_period_days', 'noticePeriodDays'),
        ('custom_rules', 'customRules'),
        ('late_night_entry_policy', 'lateNightEntryPolicy'),
        ('night_shift_accommodation', 'nightShiftAccommodation'),
        ('family_visitors', 'familyVisitors'),
        ('visitor_registration', 'visitorRegistration'),
        ('food_delivery_allowed', 'foodDeliveryAllowed'),
        ('personal_refrigerator_allowed', 'personalRefrigeratorAllowed'),
        ('loud_music_allowed', 'loudMusicAllowed'),
        ('room_decorations_allowed', 'roomDecorationsAllowed'),
        ('personal_appliances_allowed', 'personalAppliancesAllowed'),
        ('room_sharing_changes_allowed', 'roomSharingChangesAllowed'),
        ('common_area_cleanliness_policy', 'commonAreaCleanlinessPolicy'),
        ('waste_disposal_policy', 'wasteDisposalPolicy'),
        ('minimum_stay', 'minimumStay'),
        ('minimum_stay_unit', 'minimumStayUnit'),
        ('rent_due_day', 'rentDueDay'),
        ('grace_period_days', 'gracePeriodDays'),
        ('electricity_charges_mode', 'electricityChargesMode'),
        ('water_charges_mode', 'waterChargesMode'),
        ('maintenance_charges_mode', 'maintenanceChargesMode'),
        ('deposit_refund_period_days', 'depositRefundPeriodDays'),
        ('early_checkout_policy', 'earlyCheckoutPolicy'),
        ('rent_refund_policy', 'rentRefundPolicy'),
        ('room_transfer_policy', 'roomTransferPolicy')
      ) as fields(snake_key, camel_key)
    loop
      if not (v_rules_data ? v_field.snake_key)
        and v_rules_data ? v_field.camel_key then
        v_rules_data := jsonb_set(
          v_rules_data,
          array[v_field.snake_key],
          v_rules_data -> v_field.camel_key,
          true
        );
      elsif not (v_rules_data ? v_field.snake_key)
        and not (v_rules_data ? v_field.camel_key)
        and v_property_rules_data ? v_field.snake_key then
        v_rules_data := jsonb_set(
          v_rules_data,
          array[v_field.snake_key],
          v_property_rules_data -> v_field.snake_key,
          true
        );
      elsif not (v_rules_data ? v_field.snake_key)
        and not (v_rules_data ? v_field.camel_key)
        and v_property_rules_data ? v_field.camel_key then
        v_rules_data := jsonb_set(
          v_rules_data,
          array[v_field.snake_key],
          v_property_rules_data -> v_field.camel_key,
          true
        );
      end if;
    end loop;
    v_result := jsonb_set(v_result, '{rules}', v_rules_data, true);
  end if;
  if not (v_result ? 'amenity_settings') then
    v_result := jsonb_set(
      v_result,
      '{amenity_settings}',
      coalesce(public.property_amenity_settings_payload(p_property_id), '{}'::jsonb),
      true
    );
  end if;
  if not (v_result ? 'nearby_facilities') then
    v_result := jsonb_set(
      v_result,
      '{nearby_facilities}',
      coalesce(public.property_nearby_facilities_payload(p_property_id), '[]'::jsonb),
      true
    );
  end if;
  if not (v_result ? 'service_timings') then
    v_result := jsonb_set(
      v_result,
      '{service_timings}',
      coalesce(public.property_service_timings_payload(p_property_id), '[]'::jsonb),
      true
    );
  end if;
  return v_result;
end;
$$;
revoke all on function public.property_module_snapshot_compat_v1(uuid,jsonb)
  from public, anon, authenticated;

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
  v_food_payload jsonb;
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
  v_snapshot := public.property_module_snapshot_compat_v1(p_property_id, v_revision.snapshot);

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
      'accommodation_type', v_snapshot -> 'accommodation_type',
      'established_year', v_snapshot -> 'established_year',
      'managed_by', v_snapshot -> 'managed_by',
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
    v_food_payload := public.property_food_snapshot_payload(v_snapshot);
    v_module_data := jsonb_build_object(
      'food', v_food_payload -> 'food',
      'food_menu', v_food_payload -> 'foodMenu'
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
      'revisionId', v_revision.id, 'revisionUpdatedAt', v_revision.updated_at,
      'createdAt', v_property.created_at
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
  p_patch jsonb,
  p_expected_revision_updated_at timestamptz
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
  v_schedule_entry record;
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
  select * into v_revision
  from public.property_revisions r
  where r.id = coalesce(v_property.draft_revision_id, v_property.approved_revision_id)
    and r.property_id = p_property_id and r.status in ('DRAFT', 'APPROVED')
  for update;
  if not found then
    raise exception 'Property revision is unavailable' using errcode = '22023';
  end if;
  if p_expected_revision_updated_at is null
    or coalesce(v_property.draft_revision_id, v_property.approved_revision_id)
      is distinct from p_expected_revision_id
    or v_revision.updated_at is distinct from p_expected_revision_updated_at then
    raise exception 'Property revision conflict; reload the module before saving'
      using errcode = '40001';
  end if;
  v_snapshot := public.property_module_snapshot_compat_v1(p_property_id, v_revision.snapshot);
  v_next_snapshot := v_snapshot;

  if p_module = 'PROPERTY_SETTINGS' then
    if p_patch - array[
      'property_name','property_category','contact_person_name','primary_mobile',
      'alternate_mobile','whatsapp_contact','preferred_contact_hours',
      'property_visiting_hours','description','location','nearby_facilities',
      'accommodation_type','established_year','managed_by'
    ] <> '{}'::jsonb then
      raise exception 'Property settings patch contains unrelated fields' using errcode = '22023';
    end if;
    if (p_patch ? 'accommodation_type'
        and jsonb_typeof(p_patch -> 'accommodation_type') is distinct from 'null'
        and coalesce(p_patch ->> 'accommodation_type', '') not in ('PG','HOSTEL','CO_LIVING'))
      or (p_patch ? 'managed_by'
        and jsonb_typeof(p_patch -> 'managed_by') is distinct from 'null'
        and coalesce(p_patch ->> 'managed_by', '') not in ('OWNER','MANAGER'))
      or (p_patch ? 'established_year' and jsonb_typeof(p_patch -> 'established_year') <> 'null'
        and (coalesce(p_patch ->> 'established_year', '') !~ '^[0-9]{4}$'
          or (p_patch ->> 'established_year')::integer not between 1900 and extract(year from current_date)::integer)) then
      raise exception 'Invalid accommodation, management or established year' using errcode = '22023';
    end if;
    if p_patch ? 'location' then
      if jsonb_typeof(p_patch -> 'location') <> 'object' then
        raise exception 'Location updates must be objects' using errcode = '22023';
      end if;
      v_next_snapshot := jsonb_set(
        v_next_snapshot, '{location}',
        case
          when jsonb_typeof(v_snapshot -> 'location') = 'object'
            then v_snapshot -> 'location'
          else '{}'::jsonb
        end || (p_patch -> 'location'), true
      );
    end if;
    v_next_snapshot := v_next_snapshot || (p_patch - 'location');
    if jsonb_typeof(v_next_snapshot -> 'property_name') is distinct from 'string'
      or jsonb_typeof(v_next_snapshot -> 'property_category') is distinct from 'string'
      or jsonb_typeof(v_next_snapshot -> 'contact_person_name') is distinct from 'string'
      or jsonb_typeof(v_next_snapshot -> 'primary_mobile') is distinct from 'string'
      or (
        jsonb_typeof(v_next_snapshot -> 'alternate_mobile') is distinct from 'string'
        and jsonb_typeof(v_next_snapshot -> 'alternate_mobile') is distinct from 'null'
      )
      or (
        jsonb_typeof(v_next_snapshot -> 'whatsapp_contact') is distinct from 'string'
        and jsonb_typeof(v_next_snapshot -> 'whatsapp_contact') is distinct from 'null'
      )
      or (
        jsonb_typeof(v_next_snapshot -> 'description') is distinct from 'string'
        and jsonb_typeof(v_next_snapshot -> 'description') is distinct from 'null'
      )
      or (
        jsonb_typeof(v_next_snapshot -> 'preferred_contact_hours') is distinct from 'string'
        and jsonb_typeof(v_next_snapshot -> 'preferred_contact_hours') is distinct from 'null'
      )
      or (
        jsonb_typeof(v_next_snapshot -> 'property_visiting_hours') is distinct from 'string'
        and jsonb_typeof(v_next_snapshot -> 'property_visiting_hours') is distinct from 'null'
      )
      or (
        jsonb_typeof(v_next_snapshot -> 'accommodation_type') is distinct from 'string'
        and jsonb_typeof(v_next_snapshot -> 'accommodation_type') is distinct from 'null'
      )
      or (
        jsonb_typeof(v_next_snapshot -> 'managed_by') is distinct from 'string'
        and jsonb_typeof(v_next_snapshot -> 'managed_by') is distinct from 'null'
      )
      or (
        jsonb_typeof(v_next_snapshot -> 'established_year') is distinct from 'string'
        and jsonb_typeof(v_next_snapshot -> 'established_year') is distinct from 'number'
        and jsonb_typeof(v_next_snapshot -> 'established_year') is distinct from 'null'
      )
      or (
        jsonb_typeof(v_next_snapshot -> 'accommodation_type') = 'string'
        and v_next_snapshot ->> 'accommodation_type' not in ('PG','HOSTEL','CO_LIVING')
      )
      or (
        jsonb_typeof(v_next_snapshot -> 'managed_by') = 'string'
        and v_next_snapshot ->> 'managed_by' not in ('OWNER','MANAGER')
      )
      or (
        jsonb_typeof(v_next_snapshot -> 'established_year') is distinct from 'null'
        and (
          coalesce(v_next_snapshot ->> 'established_year', '') !~ '^[0-9]{4}$'
          or (v_next_snapshot ->> 'established_year')::integer not between 1900 and extract(year from current_date)::integer
        )
      )
      or char_length(btrim(coalesce(v_next_snapshot ->> 'property_name', ''))) not between 2 and 100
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
      or jsonb_typeof(v_next_snapshot #> '{location,state}') is distinct from 'string'
      or jsonb_typeof(v_next_snapshot #> '{location,city}') is distinct from 'string'
      or jsonb_typeof(v_next_snapshot #> '{location,locality}') is distinct from 'string'
      or jsonb_typeof(v_next_snapshot #> '{location,complete_address}') is distinct from 'string'
      or jsonb_typeof(v_next_snapshot #> '{location,pin_code}') is distinct from 'string'
      or (
        jsonb_typeof(v_next_snapshot #> '{location,country}') is not null
        and jsonb_typeof(v_next_snapshot #> '{location,country}') is distinct from 'string'
        and jsonb_typeof(v_next_snapshot #> '{location,country}') is distinct from 'null'
      )
      or (
        jsonb_typeof(v_next_snapshot #> '{location,building_door_number}') is not null
        and jsonb_typeof(v_next_snapshot #> '{location,building_door_number}') is distinct from 'string'
        and jsonb_typeof(v_next_snapshot #> '{location,building_door_number}') is distinct from 'null'
      )
      or (
        jsonb_typeof(v_next_snapshot #> '{location,landmark}') is not null
        and jsonb_typeof(v_next_snapshot #> '{location,landmark}') is distinct from 'string'
        and jsonb_typeof(v_next_snapshot #> '{location,landmark}') is distinct from 'null'
      )
      or (
        jsonb_typeof(v_next_snapshot #> '{location,gps_accuracy_meters}') is not null
        and jsonb_typeof(v_next_snapshot #> '{location,gps_accuracy_meters}') is distinct from 'number'
        and jsonb_typeof(v_next_snapshot #> '{location,gps_accuracy_meters}') is distinct from 'null'
      )
      or (
        jsonb_typeof(v_next_snapshot #> '{location,location_source}') is not null
        and jsonb_typeof(v_next_snapshot #> '{location,location_source}') is distinct from 'string'
        and jsonb_typeof(v_next_snapshot #> '{location,location_source}') is distinct from 'null'
      )
      or (
        jsonb_typeof(v_next_snapshot #> '{location,location_captured_at}') is not null
        and jsonb_typeof(v_next_snapshot #> '{location,location_captured_at}') is distinct from 'string'
        and jsonb_typeof(v_next_snapshot #> '{location,location_captured_at}') is distinct from 'null'
      )
      or (
        jsonb_typeof(v_next_snapshot #> '{location,road_access_type}') is not null
        and jsonb_typeof(v_next_snapshot #> '{location,road_access_type}') is distinct from 'string'
        and jsonb_typeof(v_next_snapshot #> '{location,road_access_type}') is distinct from 'null'
      )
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
    if (
      jsonb_typeof(v_next_snapshot #> '{location,location_source}') = 'string'
      and v_next_snapshot #>> '{location,location_source}' not in ('GPS','MANUAL')
    ) or (
      jsonb_typeof(v_next_snapshot #> '{location,road_access_type}') = 'string'
      and v_next_snapshot #>> '{location,road_access_type}' not in ('MAIN_ROAD','INTERIOR_ROAD')
    ) then
      raise exception 'Property location selections are invalid' using errcode = '22023';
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
      if v_entry ->> 'timing_mode' = 'CUSTOM' then
        for v_schedule_entry in select key,value from jsonb_each(coalesce(v_entry -> 'schedule','{}'::jsonb)) loop
          if v_schedule_entry.key not in ('mon','tue','wed','thu','fri','sat','sun')
            or jsonb_typeof(v_schedule_entry.value) is distinct from 'object'
            or v_schedule_entry.value - array['available','start','end'] <> '{}'::jsonb
            or jsonb_typeof(v_schedule_entry.value -> 'available') is distinct from 'boolean' then
            raise exception 'Custom service schedule requires validated day entries' using errcode='22023';
          end if;
          if (v_schedule_entry.value ->> 'available')::boolean and (
            coalesce(v_schedule_entry.value ->> 'start','') !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'
            or coalesce(v_schedule_entry.value ->> 'end','') !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'
            or v_schedule_entry.value ->> 'start' = v_schedule_entry.value ->> 'end') then
            raise exception 'Available service days require distinct valid start/end times' using errcode='22023';
          end if;
        end loop;
      end if;
      if v_entry ->> 'timing_mode' = 'FIXED_HOURS'
        and (coalesce(v_entry ->> 'start_time', '') !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'
          or coalesce(v_entry ->> 'end_time', '') !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'
          or v_entry ->> 'start_time' = v_entry ->> 'end_time') then
        raise exception 'Fixed service timings require valid times' using errcode = '22023';
      end if;
    end loop;
  end if;

  v_revision_id := public.owner_begin_property_revision(p_property_id, v_next_snapshot);
  perform public.owner_save_property_revision(v_revision_id, v_next_snapshot);
  return v_revision_id;
end;
$$;

revoke all on function public.owner_get_property_module_v1(uuid,text) from public, anon;
revoke all on function public.owner_save_property_module_v1(uuid,text,uuid,jsonb,timestamptz) from public, anon;
grant execute on function public.owner_get_property_module_v1(uuid,text), public.owner_save_property_module_v1(uuid,text,uuid,jsonb,timestamptz) to authenticated;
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
      'rules', v_snapshot -> 'rules',
      'serviceTimings', coalesce(v_snapshot -> 'service_timings', v_snapshot -> 'serviceTimings', '[]'::jsonb),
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
revoke all on function public.get_public_property_detail_v4(uuid) from public;
grant execute on function public.get_public_property_detail_v4(uuid) to anon,authenticated;
notify pgrst, 'reload schema';
commit;
