-- Corrective migration: preserve JSON boolean types in the v5 draft normalizer.
-- The v5 wrapper must use -> for booleans; ->> converts JSON booleans to text.
begin;

alter table public.property_food_settings
  add column if not exists settings_configured boolean not null default true;

create or replace function public.property_normalize_jsonb_fields(
  p_source jsonb,
  p_aliases jsonb,
  p_boolean_keys text[] default '{}'
)
returns jsonb
language plpgsql
immutable
set search_path = pg_catalog
as $$
declare
  v_result jsonb := '{}'::jsonb;
  v_key text;
  v_alias text;
  v_value jsonb;
begin
  if jsonb_typeof(p_source) <> 'object' or jsonb_typeof(p_aliases) <> 'object' then
    raise exception 'Property fields must be JSON objects' using errcode = '22023';
  end if;
  for v_key, v_alias in
    select key, value #>> '{}'
    from jsonb_each(p_aliases)
  loop
    if p_source ? v_key then
      v_value := p_source -> v_key;
    elsif p_source ? v_alias then
      v_value := p_source -> v_alias;
    else
      continue;
    end if;
    if v_key = any(p_boolean_keys) and jsonb_typeof(v_value) = 'null' then
      v_value := 'false'::jsonb;
    end if;
    v_result := v_result || jsonb_build_object(v_key, v_value);
  end loop;
  return v_result;
end;
$$;

revoke all on function public.property_normalize_jsonb_fields(jsonb,jsonb,text[])
  from public, anon, authenticated;

create or replace function public.owner_save_property_draft_v5(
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
  v_user_id uuid := auth.uid();
  v_data jsonb := p_data;
  v_food jsonb := coalesce(p_data -> 'food', '{}'::jsonb);
  v_rules jsonb := coalesce(p_data -> 'rules', '{}'::jsonb);
  v_location jsonb := coalesce(p_data -> 'location', '{}'::jsonb);
  v_nearby jsonb := coalesce(
    p_data -> 'nearby_facilities',
    p_data -> 'nearbyFacilities',
    '[]'::jsonb
  );
  v_service jsonb := coalesce(
    p_data -> 'service_timings',
    p_data -> 'serviceTimings',
    '[]'::jsonb
  );
  v_menu jsonb := coalesce(
    p_data -> 'food_menu',
    p_data -> 'foodMenu',
    '[]'::jsonb
  );
  v_food_normalized jsonb;
  v_rules_normalized jsonb;
  v_location_normalized jsonb;
  v_nearby_normalized jsonb;
  v_service_normalized jsonb;
  v_menu_normalized jsonb;
  v_entry jsonb;
  v_saved_property_id uuid;
  v_initial_registration boolean := false;
  v_food_unconfigured boolean := false;
  v_rules_unconfigured boolean := false;
  v_initial_data jsonb;
  v_amenities jsonb;
  v_key text;
  v_existing_property public.properties;
begin
  if v_user_id is null or not exists (
    select 1 from public.user_roles r
    join public.profiles p on p.id = r.user_id
    where r.user_id = v_user_id and r.role = 'OWNER'
      and p.registration_status = 'COMPLETED' and p.account_status = 'ACTIVE'
  ) then
    raise exception 'Active Owner account required' using errcode = '42501';
  end if;
  if p_data is null or jsonb_typeof(p_data) <> 'object'
    or (p_data ? 'initial_registration'
      and jsonb_typeof(p_data -> 'initial_registration') not in ('boolean', 'null')) then
    raise exception 'Property draft snapshot is invalid' using errcode = '22023';
  end if;
  if jsonb_typeof(p_data -> 'initial_registration') = 'boolean' then
    v_initial_registration := (p_data ->> 'initial_registration')::boolean;
  end if;

  if v_initial_registration then
    if p_draft_request_id is null
      or jsonb_typeof(p_data -> 'location') <> 'object'
      or jsonb_typeof(p_data -> 'property_name') <> 'string'
      or jsonb_typeof(p_data -> 'property_category') <> 'string'
      or jsonb_typeof(p_data -> 'contact_person_name') <> 'string'
      or jsonb_typeof(p_data -> 'primary_mobile') <> 'string' then
      raise exception 'Initial property details are incomplete' using errcode = '22023';
    end if;
    if char_length(btrim(p_data ->> 'property_name')) not between 2 and 100
      or p_data ->> 'property_category' not in ('Men''s PG', 'Women''s PG', 'Co-living')
      or char_length(btrim(p_data ->> 'contact_person_name')) not between 2 and 100
      or coalesce(p_data ->> 'primary_mobile', '') !~ '^\+91[6-9][0-9]{9}$'
      or coalesce(p_data #>> '{location,state}', '') = ''
      or coalesce(p_data #>> '{location,city}', '') = ''
      or coalesce(p_data #>> '{location,locality}', '') = ''
      or coalesce(p_data #>> '{location,complete_address}', '') = ''
      or coalesce(p_data #>> '{location,pin_code}', '') !~ '^[0-9]{6}$'
      or coalesce(p_data #>> '{location,latitude}', '') !~ '^-?([0-9]+([.][0-9]+)?|[.][0-9]+)$'
      or coalesce(p_data #>> '{location,longitude}', '') !~ '^-?([0-9]+([.][0-9]+)?|[.][0-9]+)$'
      or char_length(p_data #>> '{location,latitude}') > 16
      or char_length(p_data #>> '{location,longitude}') > 16 then
      raise exception 'Initial property details are invalid' using errcode = '22023';
    end if;
    if (p_data #>> '{location,latitude}')::numeric not between -90 and 90
      or (p_data #>> '{location,longitude}')::numeric not between -180 and 180 then
      raise exception 'Initial property map coordinates are out of range' using errcode = '22023';
    end if;
    if p_property_id is not null then
      select * into v_existing_property
      from public.properties p
      where p.id = p_property_id and p.owner_id = auth.uid() and p.deleted_at is null
      for update;
    else
      select * into v_existing_property
      from public.properties p
      where p.creation_request_id = p_draft_request_id
        and p.owner_id = auth.uid() and p.deleted_at is null
      for update;
    end if;
    if found then
      if v_existing_property.approval_status not in ('DRAFT', 'CORRECTIONS_REQUIRED') then
        raise exception 'Property is not editable' using errcode = '42501';
      end if;
      update public.properties set
        property_name = btrim(p_data ->> 'property_name'),
        property_category = p_data ->> 'property_category',
        contact_person_name = btrim(p_data ->> 'contact_person_name'),
        primary_mobile = p_data ->> 'primary_mobile'
      where id = v_existing_property.id;
      insert into public.property_locations(
        property_id, country, state, city, locality, complete_address, pin_code,
        latitude, longitude, gps_accuracy_meters, location_source, location_captured_at
      ) values (
        v_existing_property.id, 'India',
        nullif(btrim(p_data #>> '{location,state}'), ''),
        nullif(btrim(p_data #>> '{location,city}'), ''),
        nullif(btrim(p_data #>> '{location,locality}'), ''),
        nullif(btrim(p_data #>> '{location,complete_address}'), ''),
        p_data #>> '{location,pin_code}',
        (p_data #>> '{location,latitude}')::double precision,
        (p_data #>> '{location,longitude}')::double precision,
        nullif(p_data #>> '{location,gps_accuracy_meters}', '')::double precision,
        nullif(p_data #>> '{location,location_source}', ''),
        nullif(p_data #>> '{location,location_captured_at}', '')::timestamptz
      )
      on conflict (property_id) do update set
        state = excluded.state,
        city = excluded.city,
        locality = excluded.locality,
        complete_address = excluded.complete_address,
        pin_code = excluded.pin_code,
        latitude = excluded.latitude,
        longitude = excluded.longitude,
        gps_accuracy_meters = excluded.gps_accuracy_meters,
        location_source = excluded.location_source,
        location_captured_at = excluded.location_captured_at;
      return v_existing_property.id;
    end if;
    v_initial_data := jsonb_build_object(
      'property_name', p_data -> 'property_name',
      'property_category', p_data -> 'property_category',
      'contact_person_name', p_data -> 'contact_person_name',
      'primary_mobile', p_data -> 'primary_mobile',
      'alternate_mobile', coalesce(p_data -> 'alternate_mobile', '""'::jsonb),
      'description', coalesce(p_data -> 'description', '""'::jsonb),
      'location', p_data -> 'location',
      'amenity_codes', '[]'::jsonb,
      'food', '{}'::jsonb
    );
    v_saved_property_id := public.owner_save_property_draft(
      p_property_id,
      p_draft_request_id,
      v_initial_data
    );
    update public.property_food_settings
    set settings_configured = false
    where property_id = v_saved_property_id;
    delete from public.property_custom_rules where property_id = v_saved_property_id;
    delete from public.property_rules where property_id = v_saved_property_id;
    return v_saved_property_id;
  end if;

  if p_property_id is not null then
    select * into v_existing_property
    from public.properties p
    where p.id = p_property_id and p.owner_id = auth.uid() and p.deleted_at is null
    for update;
    if found and v_existing_property.approval_status not in ('DRAFT', 'CORRECTIONS_REQUIRED') then
      raise exception 'Approved or under-review properties require the revision-aware module save contract'
        using errcode = '42501';
    end if;
  end if;

  if (not (p_data ? 'food') or not (p_data ? 'rules')
      or not (p_data ? 'location') or not (p_data ? 'nearby_facilities')
      and not (p_data ? 'nearbyFacilities')
      or not (p_data ? 'service_timings') and not (p_data ? 'serviceTimings')
      or not (p_data ? 'food_menu') and not (p_data ? 'foodMenu')
      or not (p_data ? 'amenity_codes') or not (p_data ? 'amenity_settings')) then
    raise exception 'Full property snapshots are required; use a module save for partial updates'
      using errcode = '22023';
  end if;
  if jsonb_typeof(v_food) = 'null' then
    v_food_unconfigured := true;
    v_food := jsonb_build_object(
      'food_available', false,
      'vegetarian_available', false, 'non_vegetarian_available', false,
      'eggs_available', false, 'jain_available', false,
      'breakfast_available', false, 'lunch_available', false,
      'evening_snacks_available', false, 'dinner_available', false,
      'food_carriage_available', false, 'self_cooking_available', false,
      'packed_breakfast', false, 'packed_lunch', false,
      'special_dietary_requests', false, 'sunday_food_available', false,
      'public_holiday_food_available', false,
      'food_type', null,
      'preparation_type', null,
      'serving_method', null,
      'additional_servings', null,
      'food_charge_mode', 'NOT_APPLICABLE',
      'menu_configuration_mode', 'NOT_CONFIGURED',
      'meal_timing_mode', null,
      'default_meal_timings', '{}'::jsonb
    );
  elsif jsonb_typeof(v_food) <> 'object' then
    raise exception 'Food settings must be an object or null' using errcode = '22023';
  end if;
  if jsonb_typeof(v_rules) = 'null' then
    v_rules_unconfigured := true;
    v_rules := jsonb_build_object(
      'full_day_access', false, 'entry_time', '07:00', 'exit_time', '22:00',
      'visitor_policy', 'NOT_ALLOWED', 'overnight_guest_policy', 'NOT_ALLOWED',
      'outside_food_policy', 'ALLOWED', 'in_room_cooking_allowed', false,
      'smoking_allowed', false, 'alcohol_allowed', false, 'pets_allowed', false,
      'night_shift_accommodation', false, 'family_visitors', false,
      'visitor_registration', false, 'food_delivery_allowed', false,
      'personal_refrigerator_allowed', false, 'loud_music_allowed', false,
      'room_decorations_allowed', false, 'personal_appliances_allowed', false,
      'room_sharing_changes_allowed', false,
      'notice_period_days', 30, 'custom_rules', '[]'::jsonb
    );
  elsif jsonb_typeof(v_rules) <> 'object' then
    raise exception 'Property rules must be an object or null' using errcode = '22023';
  end if;
  if jsonb_typeof(v_location) <> 'object' then
    raise exception 'Property location must be an object' using errcode = '22023';
  end if;
  v_amenities := p_data -> 'amenity_codes';
  if jsonb_typeof(v_nearby) is distinct from 'array'
    or jsonb_typeof(v_service) is distinct from 'array'
    or jsonb_typeof(v_menu) is distinct from 'array'
    or jsonb_typeof(v_amenities) is distinct from 'array'
    or jsonb_typeof(p_data -> 'amenity_settings') is distinct from 'object' then
    raise exception 'Property list settings must be arrays' using errcode = '22023';
  end if;
  v_data := jsonb_set(v_data, '{amenity_codes}', v_amenities, true);

  v_food_normalized := public.property_normalize_jsonb_fields(
    v_food,
    jsonb_build_object(
      'food_available','foodAvailable','vegetarian_available','vegetarianAvailable',
      'non_vegetarian_available','nonVegetarianAvailable','eggs_available','eggsAvailable',
      'jain_available','jainAvailable','breakfast_available','breakfastAvailable',
      'lunch_available','lunchAvailable','evening_snacks_available','eveningSnacksAvailable',
      'dinner_available','dinnerAvailable','food_carriage_available','foodCarriageAvailable',
      'self_cooking_available','selfCookingAvailable','packed_breakfast','packedBreakfast',
      'packed_lunch','packedLunch','special_dietary_requests','specialDietaryRequests',
      'sunday_food_available','sundayFoodAvailable',
      'public_holiday_food_available','publicHolidayFoodAvailable',
      'food_charge_mode','foodChargeMode','food_type','foodType',
      'preparation_type','preparationType','serving_method','servingMethod',
      'additional_servings','additionalServings','menu_configuration_mode','menuConfigurationMode',
      'meal_timing_mode','mealTimingMode','default_meal_timings','defaultMealTimings'
    ),
    array[
      'food_available','vegetarian_available','non_vegetarian_available','eggs_available',
      'jain_available','breakfast_available','lunch_available','evening_snacks_available',
      'dinner_available','food_carriage_available','self_cooking_available','packed_breakfast',
      'packed_lunch','special_dietary_requests','sunday_food_available',
      'public_holiday_food_available'
    ]
  );
  if not (v_food_normalized ? 'default_meal_timings') then
    raise exception 'Food timing configuration must be explicit'
      using errcode = '22023';
  elsif jsonb_typeof(v_food_normalized -> 'default_meal_timings') is distinct from 'object' then
    raise exception 'Food timing configuration must be an object'
      using errcode = '22023';
  end if;
  foreach v_key in array array[
    'food_available','vegetarian_available','non_vegetarian_available','eggs_available',
    'jain_available','breakfast_available','lunch_available','evening_snacks_available',
    'dinner_available','food_carriage_available','self_cooking_available','packed_breakfast',
    'packed_lunch','special_dietary_requests','sunday_food_available',
    'public_holiday_food_available'
  ] loop
    if not (v_food_normalized ? v_key) then
      raise exception 'Food boolean fields must be explicit'
        using errcode = '22023';
    end if;
  end loop;
  v_data := jsonb_set(v_data, '{food}', v_food_normalized, true);

  v_rules_normalized := public.property_normalize_jsonb_fields(
    v_rules,
    jsonb_build_object(
      'full_day_access','fullDayAccess','in_room_cooking_allowed','inRoomCookingAllowed',
      'smoking_allowed','smokingAllowed','alcohol_allowed','alcoholAllowed',
      'pets_allowed','petsAllowed','night_shift_accommodation','nightShiftAccommodation',
      'family_visitors','familyVisitors','visitor_registration','visitorRegistration',
      'food_delivery_allowed','foodDeliveryAllowed',
      'personal_refrigerator_allowed','personalRefrigeratorAllowed',
      'loud_music_allowed','loudMusicAllowed','room_decorations_allowed','roomDecorationsAllowed',
      'personal_appliances_allowed','personalAppliancesAllowed',
      'room_sharing_changes_allowed','roomSharingChangesAllowed',
      'entry_time','entryTime','exit_time','exitTime','visitor_policy','visitorPolicy',
      'overnight_guest_policy','overnightGuestPolicy','outside_food_policy','outsideFoodPolicy',
      'quiet_hours_start','quietHoursStart','quiet_hours_end','quietHoursEnd',
      'notice_period_days','noticePeriodDays','late_night_entry_policy','lateNightEntryPolicy',
      'common_area_cleanliness_policy','commonAreaCleanlinessPolicy',
      'waste_disposal_policy','wasteDisposalPolicy','minimum_stay','minimumStay',
      'minimum_stay_unit','minimumStayUnit','rent_due_day','rentDueDay',
      'grace_period_days','gracePeriodDays','electricity_charges_mode','electricityChargesMode',
      'water_charges_mode','waterChargesMode','maintenance_charges_mode','maintenanceChargesMode',
      'deposit_refund_period_days','depositRefundPeriodDays',
      'early_checkout_policy','earlyCheckoutPolicy','rent_refund_policy','rentRefundPolicy',
      'room_transfer_policy','roomTransferPolicy','custom_rules','customRules'
    ),
    array[
      'full_day_access','in_room_cooking_allowed','smoking_allowed','alcohol_allowed',
      'pets_allowed','night_shift_accommodation','family_visitors','visitor_registration',
      'food_delivery_allowed','personal_refrigerator_allowed','loud_music_allowed',
      'room_decorations_allowed','personal_appliances_allowed','room_sharing_changes_allowed'
    ]
  );
  if not (v_rules_normalized ? 'custom_rules') then
    raise exception 'Custom rules must be explicit' using errcode = '22023';
  elsif jsonb_typeof(v_rules_normalized -> 'custom_rules') = 'null' then
    v_rules_normalized := jsonb_set(v_rules_normalized, '{custom_rules}', '[]'::jsonb, true);
  elsif jsonb_typeof(v_rules_normalized -> 'custom_rules') is distinct from 'array' then
    raise exception 'Custom rules must be an array' using errcode = '22023';
  end if;
  foreach v_key in array array[
    'full_day_access','in_room_cooking_allowed','smoking_allowed','alcohol_allowed',
    'pets_allowed','night_shift_accommodation','family_visitors','visitor_registration',
    'food_delivery_allowed','personal_refrigerator_allowed','loud_music_allowed',
    'room_decorations_allowed','personal_appliances_allowed','room_sharing_changes_allowed'
  ] loop
    if not (v_rules_normalized ? v_key) then
      raise exception 'Property rule boolean fields must be explicit'
        using errcode = '22023';
    end if;
  end loop;
  v_data := jsonb_set(v_data, '{rules}', v_rules_normalized, true);

  v_location_normalized := public.property_normalize_jsonb_fields(
    v_location,
    jsonb_build_object(
      'state','state','city','city','locality','locality','complete_address','completeAddress',
      'building_door_number','buildingDoorNumber','pin_code','pinCode','landmark','landmark',
      'latitude','latitude','longitude','longitude','gps_accuracy_meters','gpsAccuracyMeters',
      'location_source','locationSource','location_captured_at','locationCapturedAt',
      'road_access_type','roadAccessType'
    )
  );
  v_data := jsonb_set(v_data, '{location}', v_location_normalized, true);

  v_nearby_normalized := '[]'::jsonb;
  for v_entry in select value from jsonb_array_elements(v_nearby)
  loop
    v_nearby_normalized := v_nearby_normalized || jsonb_build_array(
      public.property_normalize_jsonb_fields(
        v_entry,
        '{"facility_code":"facilityCode","distance_code":"distanceCode"}'::jsonb
      )
    );
  end loop;
  v_data := jsonb_set(v_data, '{nearby_facilities}', v_nearby_normalized, true);

  v_service_normalized := '[]'::jsonb;
  for v_entry in select value from jsonb_array_elements(v_service)
  loop
    v_service_normalized := v_service_normalized || jsonb_build_array(
      public.property_normalize_jsonb_fields(
        v_entry,
        '{"service_code":"serviceCode","timing_mode":"timingMode","start_time":"startTime","end_time":"endTime","schedule":"schedule"}'::jsonb
      )
    );
    if jsonb_typeof(v_service_normalized -> (jsonb_array_length(v_service_normalized) - 1) -> 'schedule') = 'null' then
      v_service_normalized := jsonb_set(
        v_service_normalized,
        array[(jsonb_array_length(v_service_normalized) - 1)::text, 'schedule'],
        '{}'::jsonb,
        true
      );
    elsif not ((v_service_normalized -> (jsonb_array_length(v_service_normalized) - 1)) ? 'schedule') then
      raise exception 'Service timing schedules must be explicit' using errcode = '22023';
    end if;
  end loop;
  v_data := jsonb_set(v_data, '{service_timings}', v_service_normalized, true);

  v_menu_normalized := '[]'::jsonb;
  for v_entry in select value from jsonb_array_elements(v_menu)
  loop
    v_entry := public.property_normalize_jsonb_fields(
      v_entry,
      '{"day_of_week":"dayOfWeek","meal_type":"mealType","is_available":"isAvailable","dishes":"dishes","description":"description","dietary_type":"dietaryType","start_time":"startTime","end_time":"endTime","is_special":"isSpecial"}'::jsonb,
      array['is_available','is_special']
    );
    if not (v_entry ? 'is_available') or not (v_entry ? 'is_special')
      or not (v_entry ? 'dishes') then
      raise exception 'Food menu values must be explicit' using errcode = '22023';
    elsif jsonb_typeof(v_entry -> 'dishes') = 'null' then
      v_entry := jsonb_set(v_entry, '{dishes}', '[]'::jsonb, true);
    end if;
    v_menu_normalized := v_menu_normalized || jsonb_build_array(v_entry);
  end loop;
  v_data := jsonb_set(v_data, '{food_menu}', v_menu_normalized, true);

  if p_data ? 'accommodation_type' or p_data ? 'accommodationType' then
    v_data := jsonb_set(v_data, '{accommodation_type}',
      coalesce(p_data -> 'accommodation_type', p_data -> 'accommodationType'), true);
  end if;
  if p_data ? 'managed_by' or p_data ? 'managedBy' then
    v_data := jsonb_set(v_data, '{managed_by}',
      coalesce(p_data -> 'managed_by', p_data -> 'managedBy'), true);
  end if;
  if p_data ? 'whatsapp_contact' or p_data ? 'whatsappContact' then
    v_data := jsonb_set(v_data, '{whatsapp_contact}',
      coalesce(p_data -> 'whatsapp_contact', p_data -> 'whatsappContact'), true);
  end if;
  if p_data ? 'preferred_contact_hours' or p_data ? 'preferredContactHours' then
    v_data := jsonb_set(v_data, '{preferred_contact_hours}',
      coalesce(p_data -> 'preferred_contact_hours', p_data -> 'preferredContactHours'), true);
  end if;
  if p_data ? 'property_visiting_hours' or p_data ? 'propertyVisitingHours' then
    v_data := jsonb_set(v_data, '{property_visiting_hours}',
      coalesce(p_data -> 'property_visiting_hours', p_data -> 'propertyVisitingHours'), true);
  end if;
  v_saved_property_id := public.owner_save_property_draft_v5_legacy(
    p_property_id,
    p_draft_request_id,
    v_data
  );
  update public.property_food_settings
  set settings_configured = not v_food_unconfigured
  where property_id = v_saved_property_id;
  if v_rules_unconfigured then
    delete from public.property_custom_rules where property_id = v_saved_property_id;
    delete from public.property_rules where property_id = v_saved_property_id;
  end if;

  return v_saved_property_id;
end;
$$;

create or replace function public.property_food_payload(p_property_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select jsonb_build_object(
    'food', case
      when f.property_id is null or not f.settings_configured then null
      else jsonb_build_object(
        'foodAvailable', f.food_available,
        'vegetarianAvailable', f.vegetarian_available,
        'nonVegetarianAvailable', f.non_vegetarian_available,
        'eggsAvailable', f.eggs_available,
        'jainAvailable', f.jain_available,
        'breakfastAvailable', f.breakfast_available,
        'lunchAvailable', f.lunch_available,
        'eveningSnacksAvailable', f.evening_snacks_available,
        'dinnerAvailable', f.dinner_available,
        'foodCarriageAvailable', f.food_carriage_available,
        'selfCookingAvailable', f.self_cooking_available,
        'foodChargeMode', f.food_charge_mode,
        'foodType', f.food_type,
        'preparationType', f.preparation_type,
        'servingMethod', f.serving_method,
        'additionalServings', f.additional_servings,
        'packedBreakfast', f.packed_breakfast,
        'packedLunch', f.packed_lunch,
        'specialDietaryRequests', f.special_dietary_requests,
        'sundayFoodAvailable', f.sunday_food_available,
        'publicHolidayFoodAvailable', f.public_holiday_food_available,
        'menuConfigurationMode', f.menu_configuration_mode,
        'mealTimingMode', f.meal_timing_mode,
        'defaultMealTimings', f.default_meal_timings
      )
    end,
    'foodMenu', case when coalesce(f.settings_configured, false) and f.food_available then coalesce((
      select jsonb_agg(jsonb_build_object(
        'dayOfWeek', m.day_of_week,
        'mealType', m.meal_type,
        'isAvailable', m.is_available,
        'dishes', to_jsonb(m.dishes),
        'description', m.description,
        'dietaryType', m.dietary_type,
        'startTime', case when m.start_time is null then null else to_char(m.start_time, 'HH24:MI') end,
        'endTime', case when m.end_time is null then null else to_char(m.end_time, 'HH24:MI') end,
        'isSpecial', m.is_special
      ) order by m.day_of_week, m.meal_type)
      from public.property_food_menus m
      where m.property_id = p_property_id
    ), '[]'::jsonb) else '[]'::jsonb end
  )
  from (select p_property_id as property_id) target
  left join public.property_food_settings f on f.property_id = target.property_id
$$;

create or replace function public.property_rules_payload(p_property_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select (
    select jsonb_build_object(
      'fullDayAccess', r.full_day_access,
      'entryTime', case when r.entry_time is null then null else to_char(r.entry_time, 'HH24:MI') end,
      'exitTime', case when r.exit_time is null then null else to_char(r.exit_time, 'HH24:MI') end,
      'visitorPolicy', r.visitor_policy,
      'overnightGuestPolicy', r.overnight_guest_policy,
      'outsideFoodPolicy', r.outside_food_policy,
      'inRoomCookingAllowed', r.in_room_cooking_allowed,
      'smokingAllowed', r.smoking_allowed,
      'alcoholAllowed', r.alcohol_allowed,
      'petsAllowed', r.pets_allowed,
      'quietHoursStart', case when r.quiet_hours_start is null then null else to_char(r.quiet_hours_start, 'HH24:MI') end,
      'quietHoursEnd', case when r.quiet_hours_end is null then null else to_char(r.quiet_hours_end, 'HH24:MI') end,
      'noticePeriodDays', r.notice_period_days,
      'lateNightEntryPolicy', r.late_night_entry_policy,
      'nightShiftAccommodation', r.night_shift_accommodation,
      'familyVisitors', r.family_visitors,
      'visitorRegistration', r.visitor_registration,
      'foodDeliveryAllowed', r.food_delivery_allowed,
      'personalRefrigeratorAllowed', r.personal_refrigerator_allowed,
      'loudMusicAllowed', r.loud_music_allowed,
      'roomDecorationsAllowed', r.room_decorations_allowed,
      'personalAppliancesAllowed', r.personal_appliances_allowed,
      'roomSharingChangesAllowed', r.room_sharing_changes_allowed,
      'commonAreaCleanlinessPolicy', r.common_area_cleanliness_policy,
      'wasteDisposalPolicy', r.waste_disposal_policy,
      'minimumStay', r.minimum_stay,
      'minimumStayUnit', r.minimum_stay_unit,
      'rentDueDay', r.rent_due_day,
      'gracePeriodDays', r.grace_period_days,
      'electricityChargesMode', r.electricity_charges_mode,
      'waterChargesMode', r.water_charges_mode,
      'maintenanceChargesMode', r.maintenance_charges_mode,
      'depositRefundPeriodDays', r.deposit_refund_period_days,
      'earlyCheckoutPolicy', r.early_checkout_policy,
      'rentRefundPolicy', r.rent_refund_policy,
      'roomTransferPolicy', r.room_transfer_policy,
      'customRules', public.property_custom_rules_payload(p_property_id)
    )
    from public.property_rules r
    where r.property_id = p_property_id
  )
$$;

revoke all on function public.owner_save_property_draft_v5(uuid,uuid,jsonb)
  from public, anon;
grant execute on function public.owner_save_property_draft_v5(uuid,uuid,jsonb)
  to authenticated;
revoke all on function public.property_food_payload(uuid),
  public.property_rules_payload(uuid)
  from public, anon, authenticated;
grant execute on function public.property_food_payload(uuid),
  public.property_rules_payload(uuid)
  to service_role;

notify pgrst, 'reload schema';
commit;
