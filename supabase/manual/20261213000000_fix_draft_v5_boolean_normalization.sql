-- Corrective migration: fix boolean field normalization in owner_save_property_draft_v5
--
-- Root cause: the v5 normalization wrapper used the ->> operator (text extraction) inside
-- jsonb_build_object for all boolean food and rules fields. This converted JSON boolean
-- values (true / false) into JSON string values ("true" / "false"). The downstream
-- owner_save_property_draft_v2 function then checked jsonb_typeof(v_food -> 'food_available')
-- and found 'string' instead of 'boolean', raising "Food settings must use boolean values".
--
-- Fix: replace ->> with -> for every boolean field in v_food_normalized and v_rules_normalized
-- so that JSON booleans pass through as booleans, not strings.
--
-- This migration is safe to run on the live database. It replaces only the normalization
-- wrapper; the underlying v2 validation and storage logic is unchanged.

begin;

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
begin
  if p_data is null or jsonb_typeof(p_data) <> 'object'
    or jsonb_typeof(v_food) <> 'object'
    or jsonb_typeof(v_rules) <> 'object'
    or jsonb_typeof(v_location) <> 'object'
    or jsonb_typeof(v_nearby) <> 'array'
    or jsonb_typeof(v_service) <> 'array'
    or jsonb_typeof(v_menu) <> 'array' then
    raise exception 'Property draft snapshot is invalid' using errcode = '22023';
  end if;

  -- FIX: use -> (jsonb) not ->> (text) for boolean fields so that JSON true/false
  -- values are preserved as booleans, not converted to the strings "true"/"false".
  -- Text fields continue to use ->>.
  v_food_normalized := jsonb_build_object(
    'food_available',              coalesce(v_food -> 'food_available',              v_food -> 'foodAvailable'),
    'vegetarian_available',        coalesce(v_food -> 'vegetarian_available',        v_food -> 'vegetarianAvailable'),
    'non_vegetarian_available',    coalesce(v_food -> 'non_vegetarian_available',    v_food -> 'nonVegetarianAvailable'),
    'eggs_available',              coalesce(v_food -> 'eggs_available',              v_food -> 'eggsAvailable'),
    'jain_available',              coalesce(v_food -> 'jain_available',              v_food -> 'jainAvailable'),
    'breakfast_available',         coalesce(v_food -> 'breakfast_available',         v_food -> 'breakfastAvailable'),
    'lunch_available',             coalesce(v_food -> 'lunch_available',             v_food -> 'lunchAvailable'),
    'evening_snacks_available',    coalesce(v_food -> 'evening_snacks_available',    v_food -> 'eveningSnacksAvailable'),
    'dinner_available',            coalesce(v_food -> 'dinner_available',            v_food -> 'dinnerAvailable'),
    'food_carriage_available',     coalesce(v_food -> 'food_carriage_available',     v_food -> 'foodCarriageAvailable'),
    'self_cooking_available',      coalesce(v_food -> 'self_cooking_available',      v_food -> 'selfCookingAvailable'),
    'packed_breakfast',            coalesce(v_food -> 'packed_breakfast',            v_food -> 'packedBreakfast'),
    'packed_lunch',                coalesce(v_food -> 'packed_lunch',                v_food -> 'packedLunch'),
    'special_dietary_requests',    coalesce(v_food -> 'special_dietary_requests',    v_food -> 'specialDietaryRequests'),
    'sunday_food_available',       coalesce(v_food -> 'sunday_food_available',       v_food -> 'sundayFoodAvailable'),
    'public_holiday_food_available', coalesce(v_food -> 'public_holiday_food_available', v_food -> 'publicHolidayFoodAvailable'),
    -- Text / enum fields correctly use ->>
    'food_charge_mode',            coalesce(v_food ->> 'food_charge_mode',           v_food ->> 'foodChargeMode'),
    'food_type',                   coalesce(v_food ->> 'food_type',                  v_food ->> 'foodType'),
    'preparation_type',            coalesce(v_food ->> 'preparation_type',           v_food ->> 'preparationType'),
    'serving_method',              coalesce(v_food ->> 'serving_method',             v_food ->> 'servingMethod'),
    'additional_servings',         coalesce(v_food ->> 'additional_servings',        v_food ->> 'additionalServings'),
    'menu_configuration_mode',     coalesce(v_food ->> 'menu_configuration_mode',    v_food ->> 'menuConfigurationMode'),
    'meal_timing_mode',            coalesce(v_food ->> 'meal_timing_mode',           v_food ->> 'mealTimingMode'),
    'default_meal_timings',        coalesce(v_food -> 'default_meal_timings',        v_food -> 'defaultMealTimings', '{}'::jsonb)
  );
  v_data := jsonb_set(v_data, '{food}', v_food_normalized, true);

  -- FIX: use -> for boolean fields in rules normalization as well.
  v_rules_normalized := jsonb_build_object(
    'full_day_access',             coalesce(v_rules -> 'full_day_access',            v_rules -> 'fullDayAccess'),
    'in_room_cooking_allowed',     coalesce(v_rules -> 'in_room_cooking_allowed',    v_rules -> 'inRoomCookingAllowed'),
    'smoking_allowed',             coalesce(v_rules -> 'smoking_allowed',            v_rules -> 'smokingAllowed'),
    'alcohol_allowed',             coalesce(v_rules -> 'alcohol_allowed',            v_rules -> 'alcoholAllowed'),
    'pets_allowed',                coalesce(v_rules -> 'pets_allowed',               v_rules -> 'petsAllowed'),
    'night_shift_accommodation',   coalesce(v_rules -> 'night_shift_accommodation',  v_rules -> 'nightShiftAccommodation'),
    'family_visitors',             coalesce(v_rules -> 'family_visitors',            v_rules -> 'familyVisitors'),
    'visitor_registration',        coalesce(v_rules -> 'visitor_registration',       v_rules -> 'visitorRegistration'),
    'food_delivery_allowed',       coalesce(v_rules -> 'food_delivery_allowed',      v_rules -> 'foodDeliveryAllowed'),
    'personal_refrigerator_allowed', coalesce(v_rules -> 'personal_refrigerator_allowed', v_rules -> 'personalRefrigeratorAllowed'),
    'loud_music_allowed',          coalesce(v_rules -> 'loud_music_allowed',         v_rules -> 'loudMusicAllowed'),
    'room_decorations_allowed',    coalesce(v_rules -> 'room_decorations_allowed',   v_rules -> 'roomDecorationsAllowed'),
    'personal_appliances_allowed', coalesce(v_rules -> 'personal_appliances_allowed', v_rules -> 'personalAppliancesAllowed'),
    'room_sharing_changes_allowed', coalesce(v_rules -> 'room_sharing_changes_allowed', v_rules -> 'roomSharingChangesAllowed'),
    -- Text / enum / numeric fields correctly use ->>
    'entry_time',                  coalesce(v_rules ->> 'entry_time',                v_rules ->> 'entryTime'),
    'exit_time',                   coalesce(v_rules ->> 'exit_time',                 v_rules ->> 'exitTime'),
    'visitor_policy',              coalesce(v_rules ->> 'visitor_policy',            v_rules ->> 'visitorPolicy'),
    'overnight_guest_policy',      coalesce(v_rules ->> 'overnight_guest_policy',    v_rules ->> 'overnightGuestPolicy'),
    'outside_food_policy',         coalesce(v_rules ->> 'outside_food_policy',       v_rules ->> 'outsideFoodPolicy'),
    'quiet_hours_start',           coalesce(v_rules ->> 'quiet_hours_start',         v_rules ->> 'quietHoursStart'),
    'quiet_hours_end',             coalesce(v_rules ->> 'quiet_hours_end',           v_rules ->> 'quietHoursEnd'),
    'notice_period_days',          coalesce(v_rules ->> 'notice_period_days',        v_rules ->> 'noticePeriodDays'),
    'late_night_entry_policy',     coalesce(v_rules ->> 'late_night_entry_policy',   v_rules ->> 'lateNightEntryPolicy'),
    'common_area_cleanliness_policy', coalesce(v_rules ->> 'common_area_cleanliness_policy', v_rules ->> 'commonAreaCleanlinessPolicy'),
    'waste_disposal_policy',       coalesce(v_rules ->> 'waste_disposal_policy',     v_rules ->> 'wasteDisposalPolicy'),
    'minimum_stay',                coalesce(v_rules ->> 'minimum_stay',              v_rules ->> 'minimumStay'),
    'minimum_stay_unit',           coalesce(v_rules ->> 'minimum_stay_unit',         v_rules ->> 'minimumStayUnit'),
    'rent_due_day',                coalesce(v_rules ->> 'rent_due_day',              v_rules ->> 'rentDueDay'),
    'grace_period_days',           coalesce(v_rules ->> 'grace_period_days',         v_rules ->> 'gracePeriodDays'),
    'electricity_charges_mode',    coalesce(v_rules ->> 'electricity_charges_mode',  v_rules ->> 'electricityChargesMode'),
    'water_charges_mode',          coalesce(v_rules ->> 'water_charges_mode',        v_rules ->> 'waterChargesMode'),
    'maintenance_charges_mode',    coalesce(v_rules ->> 'maintenance_charges_mode',  v_rules ->> 'maintenanceChargesMode'),
    'deposit_refund_period_days',  coalesce(v_rules ->> 'deposit_refund_period_days', v_rules ->> 'depositRefundPeriodDays'),
    'early_checkout_policy',       coalesce(v_rules ->> 'early_checkout_policy',     v_rules ->> 'earlyCheckoutPolicy'),
    'rent_refund_policy',          coalesce(v_rules ->> 'rent_refund_policy',        v_rules ->> 'rentRefundPolicy'),
    'room_transfer_policy',        coalesce(v_rules ->> 'room_transfer_policy',      v_rules ->> 'roomTransferPolicy'),
    'custom_rules',                coalesce(v_rules -> 'custom_rules',               v_rules -> 'customRules', '[]'::jsonb)
  );
  v_data := jsonb_set(v_data, '{rules}', v_rules_normalized, true);

  v_location_normalized := jsonb_build_object(
    'state',                coalesce(v_location ->> 'state',                v_location ->> 'state'),
    'city',                 coalesce(v_location ->> 'city',                 v_location ->> 'city'),
    'locality',             coalesce(v_location ->> 'locality',             v_location ->> 'locality'),
    'complete_address',     coalesce(v_location ->> 'complete_address',     v_location ->> 'completeAddress'),
    'building_door_number', coalesce(v_location ->> 'building_door_number', v_location ->> 'buildingDoorNumber'),
    'pin_code',             coalesce(v_location ->> 'pin_code',             v_location ->> 'pinCode'),
    'landmark',             coalesce(v_location ->> 'landmark',             v_location ->> 'landmark'),
    'latitude',             coalesce(v_location ->> 'latitude',             v_location ->> 'latitude'),
    'longitude',            coalesce(v_location ->> 'longitude',            v_location ->> 'longitude'),
    'gps_accuracy_meters',  coalesce(v_location ->> 'gps_accuracy_meters',  v_location ->> 'gpsAccuracyMeters'),
    'location_source',      coalesce(v_location ->> 'location_source',      v_location ->> 'locationSource'),
    'location_captured_at', coalesce(v_location ->> 'location_captured_at', v_location ->> 'locationCapturedAt'),
    'road_access_type',     coalesce(v_location ->> 'road_access_type',     v_location ->> 'roadAccessType')
  );
  v_data := jsonb_set(v_data, '{location}', v_location_normalized, true);

  v_nearby_normalized := '[]'::jsonb;
  for v_entry in select value from jsonb_array_elements(v_nearby)
  loop
    v_nearby_normalized := v_nearby_normalized || jsonb_build_array(jsonb_build_object(
      'facility_code', coalesce(v_entry ->> 'facility_code', v_entry ->> 'facilityCode'),
      'distance_code', coalesce(v_entry ->> 'distance_code', v_entry ->> 'distanceCode')
    ));
  end loop;
  v_data := jsonb_set(v_data, '{nearby_facilities}', v_nearby_normalized, true);

  v_service_normalized := '[]'::jsonb;
  for v_entry in select value from jsonb_array_elements(v_service)
  loop
    v_service_normalized := v_service_normalized || jsonb_build_array(jsonb_build_object(
      'service_code', coalesce(v_entry ->> 'service_code', v_entry ->> 'serviceCode'),
      'timing_mode',  coalesce(v_entry ->> 'timing_mode',  v_entry ->> 'timingMode'),
      'start_time',   coalesce(v_entry ->> 'start_time',   v_entry ->> 'startTime'),
      'end_time',     coalesce(v_entry ->> 'end_time',     v_entry ->> 'endTime'),
      'schedule',     coalesce(v_entry -> 'schedule', '{}'::jsonb)
    ));
  end loop;
  v_data := jsonb_set(v_data, '{service_timings}', v_service_normalized, true);

  -- FIX: use -> for is_available and is_special (boolean) in menu entries.
  v_menu_normalized := '[]'::jsonb;
  for v_entry in select value from jsonb_array_elements(v_menu)
  loop
    v_menu_normalized := v_menu_normalized || jsonb_build_array(jsonb_build_object(
      'day_of_week',   coalesce(v_entry ->> 'day_of_week',  v_entry ->> 'dayOfWeek'),
      'meal_type',     coalesce(v_entry ->> 'meal_type',    v_entry ->> 'mealType'),
      'is_available',  coalesce(v_entry -> 'is_available',  v_entry -> 'isAvailable'),
      'dishes',        coalesce(v_entry -> 'dishes', '[]'::jsonb),
      'description',   coalesce(v_entry -> 'description', 'null'::jsonb),
      'dietary_type',  coalesce(v_entry ->> 'dietary_type', v_entry ->> 'dietaryType'),
      'start_time',    coalesce(v_entry ->> 'start_time',   v_entry ->> 'startTime'),
      'end_time',      coalesce(v_entry ->> 'end_time',     v_entry ->> 'endTime'),
      'is_special',    coalesce(v_entry -> 'is_special',    v_entry -> 'isSpecial')
    ));
  end loop;
  v_data := jsonb_set(v_data, '{food_menu}', v_menu_normalized, true);

  v_data := jsonb_set(
    v_data, '{accommodation_type}',
    to_jsonb(coalesce(p_data ->> 'accommodation_type', p_data ->> 'accommodationType', '')),
    true
  );
  v_data := jsonb_set(
    v_data, '{managed_by}',
    to_jsonb(coalesce(p_data ->> 'managed_by', p_data ->> 'managedBy', '')),
    true
  );
  v_data := jsonb_set(
    v_data, '{whatsapp_contact}',
    to_jsonb(coalesce(p_data ->> 'whatsapp_contact', p_data ->> 'whatsappContact', '')),
    true
  );
  v_data := jsonb_set(
    v_data, '{preferred_contact_hours}',
    to_jsonb(coalesce(p_data ->> 'preferred_contact_hours', p_data ->> 'preferredContactHours', '')),
    true
  );
  v_data := jsonb_set(
    v_data, '{property_visiting_hours}',
    to_jsonb(coalesce(p_data ->> 'property_visiting_hours', p_data ->> 'propertyVisitingHours', '')),
    true
  );

  return public.owner_save_property_draft_v5_legacy(
    p_property_id,
    p_draft_request_id,
    v_data
  );
end;
$$;

-- Permissions are unchanged from the existing grant in 20261212162000.
-- Re-apply to be safe in case this migration runs on a fresh schema.
revoke all on function public.owner_save_property_draft_v5(uuid,uuid,jsonb)
  from public, anon;
grant execute on function public.owner_save_property_draft_v5(uuid,uuid,jsonb)
  to authenticated;

notify pgrst, 'reload schema';

commit;
