begin;

create or replace function public.service_complete_property_revision_publication(
  p_admin_user_id uuid,
  p_admin_aal text,
  p_property_id uuid,
  p_revision_id uuid,
  p_claim_token uuid,
  p_media_urls jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_property public.properties;
  v_revision public.property_revisions;
  v_publication public.property_revision_publications;
  v_base_snapshot jsonb := '{}'::jsonb;
  v_location jsonb;
  v_revision_location jsonb;
  v_base_location jsonb;
  v_food_source jsonb;
  v_food_value jsonb;
  v_food_menu jsonb;
  v_revision_food jsonb;
  v_base_food jsonb;
  v_food_payload jsonb;
  v_rules jsonb;
  v_revision_rules jsonb;
  v_base_rules jsonb;
  v_amenity_codes jsonb;
  v_amenities_source jsonb;
  v_amenity_settings jsonb;
  v_nearby_facilities jsonb;
  v_service_timings jsonb;
  v_activation_snapshot jsonb;
  v_owner_id uuid;
  v_media jsonb;
  v_changed_count integer;
  v_media_count integer;
  v_original_claim_sub text := current_setting('request.jwt.claim.sub', true);
  v_original_claim_role text := current_setting('request.jwt.claim.role', true);
  v_original_claims text := current_setting('request.jwt.claims', true);
begin
  if coalesce(auth.role(), '') <> 'service_role'
    or p_admin_user_id is null
    or p_admin_aal is distinct from 'aal2'
    or p_media_urls is null or jsonb_typeof(p_media_urls) <> 'array'
    or not exists (
      select 1 from public.user_roles r
      join public.profiles p on p.id = r.user_id
      where r.user_id = p_admin_user_id and r.role = 'SUPER_ADMIN'
        and p.registration_status = 'COMPLETED' and p.account_status = 'ACTIVE'
    ) then
    raise exception 'Active AAL2 Super Admin required' using errcode = '42501';
  end if;

  select p.* into v_property
  from public.properties p
  where p.id = p_property_id and p.deleted_at is null
  for update;
  select * into v_revision
  from public.property_revisions r
  where r.id = p_revision_id and r.property_id = p_property_id
  for update;
  select * into v_publication
  from public.property_revision_publications pub
  where pub.property_id = p_property_id and pub.revision_id = p_revision_id
  for update;
  if v_property.id is null or v_revision.id is null or v_publication.property_id is null then
    raise exception 'Property, revision, or publication claim was not found' using errcode = 'P0002';
  end if;
  if p_claim_token is null or v_publication.claim_token is null
    or v_publication.claim_expires_at is null
    or v_property.pending_revision_id is distinct from v_revision.id
    or v_publication.status is distinct from 'PUBLISHING'
    or v_publication.claim_token is distinct from p_claim_token
    or v_publication.claim_expires_at <= now() then
    raise exception 'Publication claim is stale' using errcode = '40001';
  end if;

  select count(*) into v_changed_count
  from public.property_revision_photos rp
  where rp.revision_id = p_revision_id and rp.relation_role in ('ADDED','REPLACEMENT');
  select count(*) into v_media_count
  from jsonb_array_elements(p_media_urls);
  if v_media_count <> v_changed_count then
    raise exception 'Published media manifest is incomplete' using errcode = '22023';
  end if;
  for v_media in select value from jsonb_array_elements(p_media_urls)
  loop
    if jsonb_typeof(v_media) <> 'object'
      or coalesce(v_media ->> 'photo_id', '') !~ '^[0-9a-f-]{36}$'
      or coalesce(v_media ->> 'public_object_key', '') = ''
      or coalesce(v_media ->> 'media_url', '') !~ '^https://' then
      raise exception 'Published media metadata is invalid' using errcode = '22023';
    end if;
    if not exists (
      select 1
      from public.property_revision_photos rp
      where rp.revision_id = p_revision_id
        and rp.photo_id = (v_media ->> 'photo_id')::uuid
        and rp.relation_role in ('ADDED','REPLACEMENT')
    ) then
      raise exception 'Published media is not in the submitted manifest' using errcode = '22023';
    end if;
  end loop;

  if v_revision.request_type = 'PROPERTY_UPDATE' then
    if v_revision.base_revision_id is null
      or v_revision.base_revision_id is distinct from v_property.approved_revision_id then
      raise exception 'Revision base no longer matches the approved property' using errcode = '40001';
    end if;
    select r.snapshot into v_base_snapshot
    from public.property_revisions r
    where r.id = v_revision.base_revision_id
      and r.property_id = p_property_id and r.status = 'APPROVED';
    if not found or jsonb_typeof(v_base_snapshot) is distinct from 'object' then
      raise exception 'Approved base revision snapshot is unavailable' using errcode = '40001';
    end if;
  elsif v_revision.request_type <> 'NEW_PROPERTY' then
    raise exception 'Unsupported property revision type' using errcode = '22023';
  end if;

  if v_revision.snapshot ? 'location' then
    if jsonb_typeof(v_revision.snapshot -> 'location') = 'object' then
      if public.property_jsonb_object_length(v_revision.snapshot -> 'location') = 0 then
        v_location := '{}'::jsonb;
      else
        v_revision_location := public.property_normalize_jsonb_fields(
          v_revision.snapshot -> 'location',
          jsonb_build_object(
            'state', 'state', 'city', 'city', 'locality', 'locality',
            'complete_address', 'completeAddress', 'building_door_number', 'buildingDoorNumber',
            'pin_code', 'pinCode', 'landmark', 'landmark', 'latitude', 'latitude',
            'longitude', 'longitude', 'gps_accuracy_meters', 'gpsAccuracyMeters',
            'location_source', 'locationSource', 'location_captured_at', 'locationCapturedAt',
            'road_access_type', 'roadAccessType'
          )
        );
        if jsonb_typeof(v_base_snapshot -> 'location') = 'object' then
          v_base_location := public.property_normalize_jsonb_fields(
            v_base_snapshot -> 'location',
            jsonb_build_object(
              'state', 'state', 'city', 'city', 'locality', 'locality',
              'complete_address', 'completeAddress', 'building_door_number', 'buildingDoorNumber',
              'pin_code', 'pinCode', 'landmark', 'landmark', 'latitude', 'latitude',
              'longitude', 'longitude', 'gps_accuracy_meters', 'gpsAccuracyMeters',
              'location_source', 'locationSource', 'location_captured_at', 'locationCapturedAt',
              'road_access_type', 'roadAccessType'
            )
          );
        end if;
        v_location := coalesce(v_base_location, '{}'::jsonb) || v_revision_location;
      end if;
    else
      v_location := v_revision.snapshot -> 'location';
    end if;
  elsif jsonb_typeof(v_base_snapshot -> 'location') = 'object' then
    v_location := public.property_normalize_jsonb_fields(
      v_base_snapshot -> 'location',
      jsonb_build_object(
        'state', 'state', 'city', 'city', 'locality', 'locality',
        'complete_address', 'completeAddress', 'building_door_number', 'buildingDoorNumber',
        'pin_code', 'pinCode', 'landmark', 'landmark', 'latitude', 'latitude',
        'longitude', 'longitude', 'gps_accuracy_meters', 'gpsAccuracyMeters',
        'location_source', 'locationSource', 'location_captured_at', 'locationCapturedAt',
        'road_access_type', 'roadAccessType'
      )
    );
  else
    v_location := null;
  end if;

  if jsonb_typeof(v_revision.snapshot -> 'food') = 'object' then
    v_revision_food := public.property_normalize_jsonb_fields(
      v_revision.snapshot -> 'food',
      jsonb_build_object(
        'food_available', 'foodAvailable', 'vegetarian_available', 'vegetarianAvailable',
        'non_vegetarian_available', 'nonVegetarianAvailable', 'eggs_available', 'eggsAvailable',
        'jain_available', 'jainAvailable', 'breakfast_available', 'breakfastAvailable',
        'lunch_available', 'lunchAvailable', 'evening_snacks_available', 'eveningSnacksAvailable',
        'dinner_available', 'dinnerAvailable', 'food_carriage_available', 'foodCarriageAvailable',
        'self_cooking_available', 'selfCookingAvailable', 'packed_breakfast', 'packedBreakfast',
        'packed_lunch', 'packedLunch', 'special_dietary_requests', 'specialDietaryRequests',
        'sunday_food_available', 'sundayFoodAvailable',
        'public_holiday_food_available', 'publicHolidayFoodAvailable',
        'food_charge_mode', 'foodChargeMode', 'food_type', 'foodType',
        'preparation_type', 'preparationType', 'serving_method', 'servingMethod',
        'additional_servings', 'additionalServings',
        'menu_configuration_mode', 'menuConfigurationMode',
        'meal_timing_mode', 'mealTimingMode', 'default_meal_timings', 'defaultMealTimings'
      )
    );
    if (v_revision.snapshot -> 'food') ? 'settings_configured' then
      v_revision_food := jsonb_set(v_revision_food, '{settings_configured}',
        v_revision.snapshot -> 'food' -> 'settings_configured', true);
    elsif (v_revision.snapshot -> 'food') ? 'settingsConfigured' then
      v_revision_food := jsonb_set(v_revision_food, '{settings_configured}',
        v_revision.snapshot -> 'food' -> 'settingsConfigured', true);
    end if;
  end if;
  if jsonb_typeof(v_base_snapshot -> 'food') = 'object' then
    v_base_food := public.property_normalize_jsonb_fields(
      v_base_snapshot -> 'food',
      jsonb_build_object(
        'food_available', 'foodAvailable', 'vegetarian_available', 'vegetarianAvailable',
        'non_vegetarian_available', 'nonVegetarianAvailable', 'eggs_available', 'eggsAvailable',
        'jain_available', 'jainAvailable', 'breakfast_available', 'breakfastAvailable',
        'lunch_available', 'lunchAvailable', 'evening_snacks_available', 'eveningSnacksAvailable',
        'dinner_available', 'dinnerAvailable', 'food_carriage_available', 'foodCarriageAvailable',
        'self_cooking_available', 'selfCookingAvailable', 'packed_breakfast', 'packedBreakfast',
        'packed_lunch', 'packedLunch', 'special_dietary_requests', 'specialDietaryRequests',
        'sunday_food_available', 'sundayFoodAvailable',
        'public_holiday_food_available', 'publicHolidayFoodAvailable',
        'food_charge_mode', 'foodChargeMode', 'food_type', 'foodType',
        'preparation_type', 'preparationType', 'serving_method', 'servingMethod',
        'additional_servings', 'additionalServings',
        'menu_configuration_mode', 'menuConfigurationMode',
        'meal_timing_mode', 'mealTimingMode', 'default_meal_timings', 'defaultMealTimings'
      )
    );
    if (v_base_snapshot -> 'food') ? 'settings_configured' then
      v_base_food := jsonb_set(v_base_food, '{settings_configured}',
        v_base_snapshot -> 'food' -> 'settings_configured', true);
    elsif (v_base_snapshot -> 'food') ? 'settingsConfigured' then
      v_base_food := jsonb_set(v_base_food, '{settings_configured}',
        v_base_snapshot -> 'food' -> 'settingsConfigured', true);
    end if;
  end if;
  if v_revision.snapshot ? 'food' then
    v_food_value := v_revision.snapshot -> 'food';
    if jsonb_typeof(v_food_value) = 'object'
      and public.property_jsonb_object_length(v_food_value) > 0
      and jsonb_typeof(v_base_food) = 'object' then
      v_food_value := v_base_food || v_revision_food;
    elsif jsonb_typeof(v_food_value) = 'object' then
      v_food_value := v_revision_food;
    end if;
  else
    v_food_value := coalesce(v_base_snapshot -> 'food', 'null'::jsonb);
    if jsonb_typeof(v_food_value) = 'object' then
      v_food_value := v_base_food;
    end if;
  end if;
  if v_revision.snapshot ? 'food_menu' then
    v_food_menu := v_revision.snapshot -> 'food_menu';
  elsif v_revision.snapshot ? 'foodMenu' then
    v_food_menu := v_revision.snapshot -> 'foodMenu';
  elsif v_base_snapshot ? 'food_menu' then
    v_food_menu := v_base_snapshot -> 'food_menu';
  elsif v_base_snapshot ? 'foodMenu' then
    v_food_menu := v_base_snapshot -> 'foodMenu';
  end if;
  v_food_source := jsonb_build_object(
    'food', v_food_value,
    'food_menu', coalesce(v_food_menu, '[]'::jsonb)
  );
  v_food_payload := public.property_food_snapshot_payload(v_food_source);

  if jsonb_typeof(v_revision.snapshot -> 'rules') = 'object' then
    v_revision_rules := public.property_normalize_jsonb_fields(
      v_revision.snapshot -> 'rules',
      jsonb_build_object(
        'full_day_access', 'fullDayAccess', 'in_room_cooking_allowed', 'inRoomCookingAllowed',
        'smoking_allowed', 'smokingAllowed', 'alcohol_allowed', 'alcoholAllowed',
        'pets_allowed', 'petsAllowed', 'night_shift_accommodation', 'nightShiftAccommodation',
        'family_visitors', 'familyVisitors', 'visitor_registration', 'visitorRegistration',
        'food_delivery_allowed', 'foodDeliveryAllowed',
        'personal_refrigerator_allowed', 'personalRefrigeratorAllowed',
        'loud_music_allowed', 'loudMusicAllowed', 'room_decorations_allowed', 'roomDecorationsAllowed',
        'personal_appliances_allowed', 'personalAppliancesAllowed',
        'room_sharing_changes_allowed', 'roomSharingChangesAllowed',
        'entry_time', 'entryTime', 'exit_time', 'exitTime', 'visitor_policy', 'visitorPolicy',
        'overnight_guest_policy', 'overnightGuestPolicy', 'outside_food_policy', 'outsideFoodPolicy',
        'quiet_hours_start', 'quietHoursStart', 'quiet_hours_end', 'quietHoursEnd',
        'notice_period_days', 'noticePeriodDays', 'late_night_entry_policy', 'lateNightEntryPolicy',
        'common_area_cleanliness_policy', 'commonAreaCleanlinessPolicy',
        'waste_disposal_policy', 'wasteDisposalPolicy', 'minimum_stay', 'minimumStay',
        'minimum_stay_unit', 'minimumStayUnit', 'rent_due_day', 'rentDueDay',
        'grace_period_days', 'gracePeriodDays', 'electricity_charges_mode', 'electricityChargesMode',
        'water_charges_mode', 'waterChargesMode', 'maintenance_charges_mode', 'maintenanceChargesMode',
        'deposit_refund_period_days', 'depositRefundPeriodDays',
        'early_checkout_policy', 'earlyCheckoutPolicy', 'rent_refund_policy', 'rentRefundPolicy',
        'room_transfer_policy', 'roomTransferPolicy', 'custom_rules', 'customRules'
      )
    );
  end if;
  if jsonb_typeof(v_base_snapshot -> 'rules') = 'object' then
    v_base_rules := public.property_normalize_jsonb_fields(
      v_base_snapshot -> 'rules',
      jsonb_build_object(
        'full_day_access', 'fullDayAccess', 'in_room_cooking_allowed', 'inRoomCookingAllowed',
        'smoking_allowed', 'smokingAllowed', 'alcohol_allowed', 'alcoholAllowed',
        'pets_allowed', 'petsAllowed', 'night_shift_accommodation', 'nightShiftAccommodation',
        'family_visitors', 'familyVisitors', 'visitor_registration', 'visitorRegistration',
        'food_delivery_allowed', 'foodDeliveryAllowed',
        'personal_refrigerator_allowed', 'personalRefrigeratorAllowed',
        'loud_music_allowed', 'loudMusicAllowed', 'room_decorations_allowed', 'roomDecorationsAllowed',
        'personal_appliances_allowed', 'personalAppliancesAllowed',
        'room_sharing_changes_allowed', 'roomSharingChangesAllowed',
        'entry_time', 'entryTime', 'exit_time', 'exitTime', 'visitor_policy', 'visitorPolicy',
        'overnight_guest_policy', 'overnightGuestPolicy', 'outside_food_policy', 'outsideFoodPolicy',
        'quiet_hours_start', 'quietHoursStart', 'quiet_hours_end', 'quietHoursEnd',
        'notice_period_days', 'noticePeriodDays', 'late_night_entry_policy', 'lateNightEntryPolicy',
        'common_area_cleanliness_policy', 'commonAreaCleanlinessPolicy',
        'waste_disposal_policy', 'wasteDisposalPolicy', 'minimum_stay', 'minimumStay',
        'minimum_stay_unit', 'minimumStayUnit', 'rent_due_day', 'rentDueDay',
        'grace_period_days', 'gracePeriodDays', 'electricity_charges_mode', 'electricityChargesMode',
        'water_charges_mode', 'waterChargesMode', 'maintenance_charges_mode', 'maintenanceChargesMode',
        'deposit_refund_period_days', 'depositRefundPeriodDays',
        'early_checkout_policy', 'earlyCheckoutPolicy', 'rent_refund_policy', 'rentRefundPolicy',
        'room_transfer_policy', 'roomTransferPolicy', 'custom_rules', 'customRules'
      )
    );
  end if;
  if v_revision.snapshot ? 'rules' then
    v_rules := v_revision.snapshot -> 'rules';
    if jsonb_typeof(v_rules) = 'object'
      and public.property_jsonb_object_length(v_rules) > 0
      and jsonb_typeof(v_base_rules) = 'object' then
      v_rules := v_base_rules || v_revision_rules;
    elsif jsonb_typeof(v_rules) = 'object' then
      v_rules := v_revision_rules;
    end if;
  else
    v_rules := coalesce(v_base_snapshot -> 'rules', 'null'::jsonb);
    if jsonb_typeof(v_rules) = 'object' then
      v_rules := v_base_rules;
    end if;
  end if;

  v_amenity_codes := coalesce(v_revision.snapshot -> 'amenity_codes', v_revision.snapshot -> 'amenityCodes');
  if v_amenity_codes is null then
    v_amenities_source := v_revision.snapshot -> 'amenities';
    if v_amenities_source is null then
      v_amenity_codes := coalesce(v_base_snapshot -> 'amenity_codes', v_base_snapshot -> 'amenityCodes');
      if v_amenity_codes is null then
        v_amenities_source := v_base_snapshot -> 'amenities';
      end if;
    end if;
    if v_amenity_codes is null then
      if v_amenities_source is null then
        v_amenity_codes := '[]'::jsonb;
      elsif jsonb_typeof(v_amenities_source) = 'array' then
        select coalesce(jsonb_agg(
          case
            when jsonb_typeof(item.value) = 'object' then
              coalesce(item.value -> 'code', item.value -> 'amenity_code', item.value -> 'amenityCode')
            else item.value
          end order by item.ordinality
        ), '[]'::jsonb)
        into v_amenity_codes
        from jsonb_array_elements(v_amenities_source) with ordinality as item(value, ordinality);
      else
        v_amenity_codes := v_amenities_source;
      end if;
    end if;
  end if;

  v_amenity_settings := coalesce(v_revision.snapshot -> 'amenity_settings', v_revision.snapshot -> 'amenitySettings');
  if v_amenity_settings is null then
    v_amenity_settings := coalesce(v_base_snapshot -> 'amenity_settings', v_base_snapshot -> 'amenitySettings');
    if v_amenity_settings is null then
      v_amenity_settings := '{}'::jsonb;
    end if;
  end if;
  v_nearby_facilities := coalesce(v_revision.snapshot -> 'nearby_facilities', v_revision.snapshot -> 'nearbyFacilities');
  if v_nearby_facilities is null then
    v_nearby_facilities := coalesce(v_base_snapshot -> 'nearby_facilities', v_base_snapshot -> 'nearbyFacilities');
    if v_nearby_facilities is null then
      v_nearby_facilities := '[]'::jsonb;
    end if;
  end if;
  v_service_timings := coalesce(v_revision.snapshot -> 'service_timings', v_revision.snapshot -> 'serviceTimings');
  if v_service_timings is null then
    v_service_timings := coalesce(v_base_snapshot -> 'service_timings', v_base_snapshot -> 'serviceTimings');
    if v_service_timings is null then
      v_service_timings := '[]'::jsonb;
    end if;
  end if;

  if v_revision.request_type = 'PROPERTY_UPDATE' then
    if not (v_revision.snapshot ? 'food') and not (v_base_snapshot ? 'food') then
      raise exception 'Food settings are absent from the submitted and approved snapshots'
        using errcode = '22023';
    end if;
    if not (v_revision.snapshot ? 'rules') and not (v_base_snapshot ? 'rules') then
      raise exception 'Property rules are absent from the submitted and approved snapshots'
        using errcode = '22023';
    end if;
    if jsonb_typeof(v_food_value) = 'object'
      and coalesce(v_food_value -> 'settings_configured', 'true'::jsonb) is distinct from 'false'::jsonb
      and coalesce(v_food_value -> 'food_available', v_food_value -> 'foodAvailable', 'false'::jsonb) = 'true'::jsonb
      and not (
        v_revision.snapshot ? 'food_menu' or v_revision.snapshot ? 'foodMenu'
        or v_base_snapshot ? 'food_menu' or v_base_snapshot ? 'foodMenu'
      ) then
      raise exception 'Configured food menu is absent from the submitted and approved snapshots'
        using errcode = '22023';
    end if;
    if not (
      v_revision.snapshot ? 'amenity_codes' or v_revision.snapshot ? 'amenityCodes'
      or v_revision.snapshot ? 'amenities'
      or v_base_snapshot ? 'amenity_codes' or v_base_snapshot ? 'amenityCodes'
      or v_base_snapshot ? 'amenities'
    ) then
      raise exception 'Amenity codes are absent from the submitted and approved snapshots'
        using errcode = '22023';
    end if;
    if not (
      v_revision.snapshot ? 'amenity_settings' or v_revision.snapshot ? 'amenitySettings'
      or v_base_snapshot ? 'amenity_settings' or v_base_snapshot ? 'amenitySettings'
    ) then
      raise exception 'Amenity settings are absent from the submitted and approved snapshots'
        using errcode = '22023';
    end if;
    if not (
      v_revision.snapshot ? 'nearby_facilities' or v_revision.snapshot ? 'nearbyFacilities'
      or v_base_snapshot ? 'nearby_facilities' or v_base_snapshot ? 'nearbyFacilities'
    ) then
      raise exception 'Nearby facilities are absent from the submitted and approved snapshots'
        using errcode = '22023';
    end if;
    if not (
      v_revision.snapshot ? 'service_timings' or v_revision.snapshot ? 'serviceTimings'
      or v_base_snapshot ? 'service_timings' or v_base_snapshot ? 'serviceTimings'
    ) then
      raise exception 'Service timings are absent from the submitted and approved snapshots'
        using errcode = '22023';
    end if;
  end if;

  v_activation_snapshot := jsonb_build_object(
    'property_name', coalesce(
      v_revision.snapshot -> 'property_name', v_revision.snapshot -> 'propertyName',
      v_revision.snapshot -> 'property' -> 'property_name',
      v_revision.snapshot -> 'property' -> 'propertyName',
      v_base_snapshot -> 'property_name', v_base_snapshot -> 'propertyName',
      v_base_snapshot -> 'property' -> 'property_name',
      v_base_snapshot -> 'property' -> 'propertyName'
    ),
    'property_category', coalesce(
      v_revision.snapshot -> 'property_category', v_revision.snapshot -> 'propertyCategory',
      v_revision.snapshot -> 'property' -> 'property_category',
      v_revision.snapshot -> 'property' -> 'propertyCategory',
      v_base_snapshot -> 'property_category', v_base_snapshot -> 'propertyCategory',
      v_base_snapshot -> 'property' -> 'property_category',
      v_base_snapshot -> 'property' -> 'propertyCategory'
    ),
    'contact_person_name', coalesce(
      v_revision.snapshot -> 'contact_person_name', v_revision.snapshot -> 'contactPersonName',
      v_revision.snapshot -> 'property' -> 'contact_person_name',
      v_revision.snapshot -> 'property' -> 'contactPersonName',
      v_base_snapshot -> 'contact_person_name', v_base_snapshot -> 'contactPersonName',
      v_base_snapshot -> 'property' -> 'contact_person_name',
      v_base_snapshot -> 'property' -> 'contactPersonName'
    ),
    'primary_mobile', coalesce(
      v_revision.snapshot -> 'primary_mobile', v_revision.snapshot -> 'primaryMobile',
      v_revision.snapshot -> 'property' -> 'primary_mobile',
      v_revision.snapshot -> 'property' -> 'primaryMobile',
      v_base_snapshot -> 'primary_mobile', v_base_snapshot -> 'primaryMobile',
      v_base_snapshot -> 'property' -> 'primary_mobile',
      v_base_snapshot -> 'property' -> 'primaryMobile'
    ),
    'alternate_mobile', coalesce(
      v_revision.snapshot -> 'alternate_mobile', v_revision.snapshot -> 'alternateMobile',
      v_revision.snapshot -> 'property' -> 'alternate_mobile',
      v_revision.snapshot -> 'property' -> 'alternateMobile',
      v_base_snapshot -> 'alternate_mobile', v_base_snapshot -> 'alternateMobile',
      v_base_snapshot -> 'property' -> 'alternate_mobile',
      v_base_snapshot -> 'property' -> 'alternateMobile'
    ),
    'whatsapp_contact', coalesce(
      v_revision.snapshot -> 'whatsapp_contact', v_revision.snapshot -> 'whatsappContact',
      v_revision.snapshot -> 'property' -> 'whatsapp_contact',
      v_revision.snapshot -> 'property' -> 'whatsappContact',
      v_base_snapshot -> 'whatsapp_contact', v_base_snapshot -> 'whatsappContact',
      v_base_snapshot -> 'property' -> 'whatsapp_contact',
      v_base_snapshot -> 'property' -> 'whatsappContact'
    ),
    'preferred_contact_hours', coalesce(
      v_revision.snapshot -> 'preferred_contact_hours', v_revision.snapshot -> 'preferredContactHours',
      v_revision.snapshot -> 'property' -> 'preferred_contact_hours',
      v_revision.snapshot -> 'property' -> 'preferredContactHours',
      v_base_snapshot -> 'preferred_contact_hours', v_base_snapshot -> 'preferredContactHours',
      v_base_snapshot -> 'property' -> 'preferred_contact_hours',
      v_base_snapshot -> 'property' -> 'preferredContactHours'
    ),
    'property_visiting_hours', coalesce(
      v_revision.snapshot -> 'property_visiting_hours', v_revision.snapshot -> 'propertyVisitingHours',
      v_revision.snapshot -> 'property' -> 'property_visiting_hours',
      v_revision.snapshot -> 'property' -> 'propertyVisitingHours',
      v_base_snapshot -> 'property_visiting_hours', v_base_snapshot -> 'propertyVisitingHours',
      v_base_snapshot -> 'property' -> 'property_visiting_hours',
      v_base_snapshot -> 'property' -> 'propertyVisitingHours'
    ),
    'accommodation_type', coalesce(
      v_revision.snapshot -> 'accommodation_type', v_revision.snapshot -> 'accommodationType',
      v_revision.snapshot -> 'property' -> 'accommodation_type',
      v_revision.snapshot -> 'property' -> 'accommodationType',
      v_base_snapshot -> 'accommodation_type', v_base_snapshot -> 'accommodationType',
      v_base_snapshot -> 'property' -> 'accommodation_type',
      v_base_snapshot -> 'property' -> 'accommodationType'
    ),
    'established_year', coalesce(
      v_revision.snapshot -> 'established_year', v_revision.snapshot -> 'establishedYear',
      v_revision.snapshot -> 'property' -> 'established_year',
      v_revision.snapshot -> 'property' -> 'establishedYear',
      v_base_snapshot -> 'established_year', v_base_snapshot -> 'establishedYear',
      v_base_snapshot -> 'property' -> 'established_year',
      v_base_snapshot -> 'property' -> 'establishedYear'
    ),
    'managed_by', coalesce(
      v_revision.snapshot -> 'managed_by', v_revision.snapshot -> 'managedBy',
      v_revision.snapshot -> 'property' -> 'managed_by',
      v_revision.snapshot -> 'property' -> 'managedBy',
      v_base_snapshot -> 'managed_by', v_base_snapshot -> 'managedBy',
      v_base_snapshot -> 'property' -> 'managed_by',
      v_base_snapshot -> 'property' -> 'managedBy'
    ),
    'description', coalesce(
      v_revision.snapshot -> 'description', v_revision.snapshot -> 'property' -> 'description',
      v_base_snapshot -> 'description', v_base_snapshot -> 'property' -> 'description'
    ),
    'location', v_location,
    'food', v_food_payload -> 'food',
    'food_menu', v_food_payload -> 'foodMenu',
    'rules', v_rules,
    'amenity_codes', v_amenity_codes,
    'amenity_settings', v_amenity_settings,
    'nearby_facilities', v_nearby_facilities,
    'service_timings', v_service_timings
  );

  for v_media in select value from jsonb_array_elements(p_media_urls)
  loop
    update public.property_photos
    set public_object_key = v_media ->> 'public_object_key',
        media_url = v_media ->> 'media_url'
    where id = (v_media ->> 'photo_id')::uuid
      and property_id = p_property_id;
    update public.property_revision_photos
    set public_object_key = v_media ->> 'public_object_key',
        media_url = v_media ->> 'media_url'
    where revision_id = p_revision_id
      and photo_id = (v_media ->> 'photo_id')::uuid;
  end loop;

  update public.property_revision_photos rp
  set public_object_key = ph.public_object_key,
      media_url = ph.media_url
  from public.property_photos ph
  where rp.revision_id = p_revision_id
    and rp.photo_id = ph.id
    and rp.relation_role = 'UNCHANGED';

  select p.owner_id into v_owner_id
  from public.properties p
  where p.id = p_property_id;
  update public.properties
  set approval_status = 'DRAFT',
      listing_status = 'NOT_LISTED',
      publication_status = 'NOT_PUBLISHED'
  where id = p_property_id;

  perform set_config(
    'request.jwt.claims',
    jsonb_build_object('sub', v_owner_id, 'role', 'authenticated')::text,
    true
  );
  perform set_config('request.jwt.claim.sub', v_owner_id::text, true);
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  perform public.owner_save_property_draft_v5(
    p_property_id,
    v_revision.id,
    v_activation_snapshot
  );
  perform set_config('request.jwt.claim.sub', coalesce(v_original_claim_sub, ''), true);
  perform set_config('request.jwt.claim.role', coalesce(v_original_claim_role, ''), true);
  perform set_config('request.jwt.claims', coalesce(v_original_claims, ''), true);

  update public.property_revisions
  set status = 'APPROVED',
      reviewed_at = now(),
      reviewed_by = p_admin_user_id,
      review_reason = null,
      updated_at = now()
  where id = p_revision_id;
  update public.properties
  set approved_revision_id = p_revision_id,
      pending_revision_id = null,
      approval_status = 'APPROVED',
      listing_status = 'PUBLISHED',
      publication_status = 'PUBLISHED',
      approved_at = now()
  where id = p_property_id;
  update public.property_locations
  set verification_status = 'VERIFIED',
      verified_at = now(),
      verified_by = p_admin_user_id
  where property_id = p_property_id;
  update public.property_verification_requests
  set review_status = 'APPROVED',
      reviewed_by = p_admin_user_id,
      reviewed_at = now()
  where property_id = p_property_id
    and submission_version = v_revision.revision_number;
  update public.property_revision_publications
  set status = 'PUBLISHED',
      claim_token = null,
      claim_expires_at = null,
      published_media = p_media_urls,
      updated_at = now()
  where property_id = p_property_id and revision_id = p_revision_id;
  insert into public.property_status_history(
    property_id, actor_user_id, action_type, previous_status, new_status
  ) values (
    p_property_id, p_admin_user_id, 'REVISION_APPROVED',
    v_revision.status, 'APPROVED'
  );
  return jsonb_build_object(
    'propertyId', p_property_id,
    'revisionId', p_revision_id,
    'status', 'APPROVED'
  );
end;
$$;

commit;
