begin;

alter table public.properties
  drop constraint if exists properties_approved_revision_fk,
  drop constraint if exists properties_draft_revision_fk,
  drop constraint if exists properties_pending_revision_fk,
  add constraint properties_approved_revision_fk
    foreign key (approved_revision_id) references public.property_revisions(id)
    on delete set null,
  add constraint properties_draft_revision_fk
    foreign key (draft_revision_id) references public.property_revisions(id)
    on delete set null,
  add constraint properties_pending_revision_fk
    foreign key (pending_revision_id) references public.property_revisions(id)
    on delete set null;

create or replace function public.validate_property_revision_pointers()
returns trigger
language plpgsql
set search_path = pg_catalog, public
as $$
begin
  if new.approved_revision_id is not null
    and not exists (
      select 1 from public.property_revisions r
      where r.id = new.approved_revision_id
        and r.property_id = new.id
        and r.status = 'APPROVED'
    ) then
    raise exception 'Approved revision pointer is invalid' using errcode = '23503';
  end if;
  if new.draft_revision_id is not null
    and not exists (
      select 1 from public.property_revisions r
      where r.id = new.draft_revision_id
        and r.property_id = new.id
        and r.status = 'DRAFT'
    ) then
    raise exception 'Draft revision pointer is invalid' using errcode = '23503';
  end if;
  if new.pending_revision_id is not null
    and not exists (
      select 1 from public.property_revisions r
      where r.id = new.pending_revision_id
        and r.property_id = new.id
        and r.status in ('PENDING_APPROVAL','UNDER_REVIEW','CORRECTIONS_REQUIRED')
    ) then
    raise exception 'Pending revision pointer is invalid' using errcode = '23503';
  end if;
  return new;
end;
$$;

drop trigger if exists property_revision_pointers_validate on public.properties;
create trigger property_revision_pointers_validate
before insert or update of approved_revision_id,draft_revision_id,pending_revision_id
on public.properties
for each row execute function public.validate_property_revision_pointers();

revoke all on function public.validate_property_revision_pointers()
  from public, anon, authenticated;

alter function public.owner_save_property_draft_v5(uuid,uuid,jsonb)
  rename to owner_save_property_draft_v5_legacy;

alter function public.service_reserve_property_photo_v3(
  uuid,uuid,uuid,text,text,text,text,bigint,uuid,uuid
) rename to service_reserve_property_photo_v3_legacy;

alter function public.service_confirm_property_photo_v3(
  uuid,uuid,uuid,text,uuid,text,integer,integer
) rename to service_confirm_property_photo_v3_legacy;

alter function public.service_delete_property_photo_v3(uuid,uuid,uuid)
  rename to service_delete_property_photo_v3_legacy;

alter function public.admin_list_property_revisions_v2(
  integer,integer,text,text,text,text,text
) rename to admin_list_property_revisions_v2_legacy;

revoke all on function public.owner_save_property_draft_v5_legacy(uuid,uuid,jsonb)
  from public, anon, authenticated;
revoke all on function public.service_reserve_property_photo_v3_legacy(
  uuid,uuid,uuid,text,text,text,text,bigint,uuid,uuid
) from public, anon, authenticated;
revoke all on function public.service_confirm_property_photo_v3_legacy(
  uuid,uuid,uuid,text,uuid,text,integer,integer
) from public, anon, authenticated;
revoke all on function public.service_delete_property_photo_v3_legacy(uuid,uuid,uuid)
  from public, anon, authenticated;
revoke all on function public.admin_list_property_revisions_v2_legacy(
  integer,integer,text,text,text,text,text
) from public, anon, authenticated;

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

  v_food_normalized := jsonb_build_object(
    'food_available', coalesce(v_food ->> 'food_available', v_food ->> 'foodAvailable'),
    'vegetarian_available', coalesce(v_food ->> 'vegetarian_available', v_food ->> 'vegetarianAvailable'),
    'non_vegetarian_available', coalesce(v_food ->> 'non_vegetarian_available', v_food ->> 'nonVegetarianAvailable'),
    'eggs_available', coalesce(v_food ->> 'eggs_available', v_food ->> 'eggsAvailable'),
    'jain_available', coalesce(v_food ->> 'jain_available', v_food ->> 'jainAvailable'),
    'breakfast_available', coalesce(v_food ->> 'breakfast_available', v_food ->> 'breakfastAvailable'),
    'lunch_available', coalesce(v_food ->> 'lunch_available', v_food ->> 'lunchAvailable'),
    'evening_snacks_available', coalesce(v_food ->> 'evening_snacks_available', v_food ->> 'eveningSnacksAvailable'),
    'dinner_available', coalesce(v_food ->> 'dinner_available', v_food ->> 'dinnerAvailable'),
    'food_carriage_available', coalesce(v_food ->> 'food_carriage_available', v_food ->> 'foodCarriageAvailable'),
    'self_cooking_available', coalesce(v_food ->> 'self_cooking_available', v_food ->> 'selfCookingAvailable'),
    'food_charge_mode', coalesce(v_food ->> 'food_charge_mode', v_food ->> 'foodChargeMode'),
    'food_type', coalesce(v_food ->> 'food_type', v_food ->> 'foodType'),
    'preparation_type', coalesce(v_food ->> 'preparation_type', v_food ->> 'preparationType'),
    'serving_method', coalesce(v_food ->> 'serving_method', v_food ->> 'servingMethod'),
    'additional_servings', coalesce(v_food ->> 'additional_servings', v_food ->> 'additionalServings'),
    'packed_breakfast', coalesce(v_food ->> 'packed_breakfast', v_food ->> 'packedBreakfast'),
    'packed_lunch', coalesce(v_food ->> 'packed_lunch', v_food ->> 'packedLunch'),
    'special_dietary_requests', coalesce(v_food ->> 'special_dietary_requests', v_food ->> 'specialDietaryRequests'),
    'sunday_food_available', coalesce(v_food ->> 'sunday_food_available', v_food ->> 'sundayFoodAvailable'),
    'public_holiday_food_available', coalesce(v_food ->> 'public_holiday_food_available', v_food ->> 'publicHolidayFoodAvailable'),
    'menu_configuration_mode', coalesce(v_food ->> 'menu_configuration_mode', v_food ->> 'menuConfigurationMode'),
    'meal_timing_mode', coalesce(v_food ->> 'meal_timing_mode', v_food ->> 'mealTimingMode'),
    'default_meal_timings', coalesce(
      v_food -> 'default_meal_timings',
      v_food -> 'defaultMealTimings',
      '{}'::jsonb
    )
  );
  v_data := jsonb_set(v_data, '{food}', v_food_normalized, true);

  v_rules_normalized := jsonb_build_object(
    'full_day_access', coalesce(v_rules ->> 'full_day_access', v_rules ->> 'fullDayAccess'),
    'entry_time', coalesce(v_rules ->> 'entry_time', v_rules ->> 'entryTime'),
    'exit_time', coalesce(v_rules ->> 'exit_time', v_rules ->> 'exitTime'),
    'visitor_policy', coalesce(v_rules ->> 'visitor_policy', v_rules ->> 'visitorPolicy'),
    'overnight_guest_policy', coalesce(v_rules ->> 'overnight_guest_policy', v_rules ->> 'overnightGuestPolicy'),
    'outside_food_policy', coalesce(v_rules ->> 'outside_food_policy', v_rules ->> 'outsideFoodPolicy'),
    'in_room_cooking_allowed', coalesce(v_rules ->> 'in_room_cooking_allowed', v_rules ->> 'inRoomCookingAllowed'),
    'smoking_allowed', coalesce(v_rules ->> 'smoking_allowed', v_rules ->> 'smokingAllowed'),
    'alcohol_allowed', coalesce(v_rules ->> 'alcohol_allowed', v_rules ->> 'alcoholAllowed'),
    'pets_allowed', coalesce(v_rules ->> 'pets_allowed', v_rules ->> 'petsAllowed'),
    'quiet_hours_start', coalesce(v_rules ->> 'quiet_hours_start', v_rules ->> 'quietHoursStart'),
    'quiet_hours_end', coalesce(v_rules ->> 'quiet_hours_end', v_rules ->> 'quietHoursEnd'),
    'notice_period_days', coalesce(v_rules ->> 'notice_period_days', v_rules ->> 'noticePeriodDays'),
    'late_night_entry_policy', coalesce(v_rules ->> 'late_night_entry_policy', v_rules ->> 'lateNightEntryPolicy'),
    'night_shift_accommodation', coalesce(v_rules ->> 'night_shift_accommodation', v_rules ->> 'nightShiftAccommodation'),
    'family_visitors', coalesce(v_rules ->> 'family_visitors', v_rules ->> 'familyVisitors'),
    'visitor_registration', coalesce(v_rules ->> 'visitor_registration', v_rules ->> 'visitorRegistration'),
    'food_delivery_allowed', coalesce(v_rules ->> 'food_delivery_allowed', v_rules ->> 'foodDeliveryAllowed'),
    'personal_refrigerator_allowed', coalesce(v_rules ->> 'personal_refrigerator_allowed', v_rules ->> 'personalRefrigeratorAllowed'),
    'loud_music_allowed', coalesce(v_rules ->> 'loud_music_allowed', v_rules ->> 'loudMusicAllowed'),
    'room_decorations_allowed', coalesce(v_rules ->> 'room_decorations_allowed', v_rules ->> 'roomDecorationsAllowed'),
    'personal_appliances_allowed', coalesce(v_rules ->> 'personal_appliances_allowed', v_rules ->> 'personalAppliancesAllowed'),
    'room_sharing_changes_allowed', coalesce(v_rules ->> 'room_sharing_changes_allowed', v_rules ->> 'roomSharingChangesAllowed'),
    'common_area_cleanliness_policy', coalesce(v_rules ->> 'common_area_cleanliness_policy', v_rules ->> 'commonAreaCleanlinessPolicy'),
    'waste_disposal_policy', coalesce(v_rules ->> 'waste_disposal_policy', v_rules ->> 'wasteDisposalPolicy'),
    'minimum_stay', coalesce(v_rules ->> 'minimum_stay', v_rules ->> 'minimumStay'),
    'minimum_stay_unit', coalesce(v_rules ->> 'minimum_stay_unit', v_rules ->> 'minimumStayUnit'),
    'rent_due_day', coalesce(v_rules ->> 'rent_due_day', v_rules ->> 'rentDueDay'),
    'grace_period_days', coalesce(v_rules ->> 'grace_period_days', v_rules ->> 'gracePeriodDays'),
    'electricity_charges_mode', coalesce(v_rules ->> 'electricity_charges_mode', v_rules ->> 'electricityChargesMode'),
    'water_charges_mode', coalesce(v_rules ->> 'water_charges_mode', v_rules ->> 'waterChargesMode'),
    'maintenance_charges_mode', coalesce(v_rules ->> 'maintenance_charges_mode', v_rules ->> 'maintenanceChargesMode'),
    'deposit_refund_period_days', coalesce(v_rules ->> 'deposit_refund_period_days', v_rules ->> 'depositRefundPeriodDays'),
    'early_checkout_policy', coalesce(v_rules ->> 'early_checkout_policy', v_rules ->> 'earlyCheckoutPolicy'),
    'rent_refund_policy', coalesce(v_rules ->> 'rent_refund_policy', v_rules ->> 'rentRefundPolicy'),
    'room_transfer_policy', coalesce(v_rules ->> 'room_transfer_policy', v_rules ->> 'roomTransferPolicy'),
    'custom_rules', coalesce(v_rules -> 'custom_rules', v_rules -> 'customRules', '[]'::jsonb)
  );
  v_data := jsonb_set(v_data, '{rules}', v_rules_normalized, true);

  v_location_normalized := jsonb_build_object(
    'state', coalesce(v_location ->> 'state', v_location ->> 'state'),
    'city', coalesce(v_location ->> 'city', v_location ->> 'city'),
    'locality', coalesce(v_location ->> 'locality', v_location ->> 'locality'),
    'complete_address', coalesce(v_location ->> 'complete_address', v_location ->> 'completeAddress'),
    'building_door_number', coalesce(v_location ->> 'building_door_number', v_location ->> 'buildingDoorNumber'),
    'pin_code', coalesce(v_location ->> 'pin_code', v_location ->> 'pinCode'),
    'landmark', coalesce(v_location ->> 'landmark', v_location ->> 'landmark'),
    'latitude', coalesce(v_location ->> 'latitude', v_location ->> 'latitude'),
    'longitude', coalesce(v_location ->> 'longitude', v_location ->> 'longitude'),
    'gps_accuracy_meters', coalesce(v_location ->> 'gps_accuracy_meters', v_location ->> 'gpsAccuracyMeters'),
    'location_source', coalesce(v_location ->> 'location_source', v_location ->> 'locationSource'),
    'location_captured_at', coalesce(v_location ->> 'location_captured_at', v_location ->> 'locationCapturedAt'),
    'road_access_type', coalesce(v_location ->> 'road_access_type', v_location ->> 'roadAccessType')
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
      'timing_mode', coalesce(v_entry ->> 'timing_mode', v_entry ->> 'timingMode'),
      'start_time', coalesce(v_entry ->> 'start_time', v_entry ->> 'startTime'),
      'end_time', coalesce(v_entry ->> 'end_time', v_entry ->> 'endTime'),
      'schedule', coalesce(v_entry -> 'schedule', '{}'::jsonb)
    ));
  end loop;
  v_data := jsonb_set(v_data, '{service_timings}', v_service_normalized, true);

  v_menu_normalized := '[]'::jsonb;
  for v_entry in select value from jsonb_array_elements(v_menu)
  loop
    v_menu_normalized := v_menu_normalized || jsonb_build_array(jsonb_build_object(
      'day_of_week', coalesce(v_entry ->> 'day_of_week', v_entry ->> 'dayOfWeek'),
      'meal_type', coalesce(v_entry ->> 'meal_type', v_entry ->> 'mealType'),
      'is_available', coalesce(v_entry ->> 'is_available', v_entry ->> 'isAvailable'),
      'dishes', coalesce(v_entry -> 'dishes', '[]'::jsonb),
      'description', coalesce(v_entry -> 'description', 'null'::jsonb),
      'dietary_type', coalesce(v_entry ->> 'dietary_type', v_entry ->> 'dietaryType'),
      'start_time', coalesce(v_entry ->> 'start_time', v_entry ->> 'startTime'),
      'end_time', coalesce(v_entry ->> 'end_time', v_entry ->> 'endTime'),
      'is_special', coalesce(v_entry ->> 'is_special', v_entry ->> 'isSpecial')
    ));
  end loop;
  v_data := jsonb_set(v_data, '{food_menu}', v_menu_normalized, true);

  v_data := jsonb_set(
    v_data,
    '{accommodation_type}',
    to_jsonb(coalesce(p_data ->> 'accommodation_type', p_data ->> 'accommodationType', '')),
    true
  );
  v_data := jsonb_set(
    v_data,
    '{managed_by}',
    to_jsonb(coalesce(p_data ->> 'managed_by', p_data ->> 'managedBy', '')),
    true
  );
  v_data := jsonb_set(
    v_data,
    '{whatsapp_contact}',
    to_jsonb(coalesce(p_data ->> 'whatsapp_contact', p_data ->> 'whatsappContact', '')),
    true
  );
  v_data := jsonb_set(
    v_data,
    '{preferred_contact_hours}',
    to_jsonb(coalesce(p_data ->> 'preferred_contact_hours', p_data ->> 'preferredContactHours', '')),
    true
  );
  v_data := jsonb_set(
    v_data,
    '{property_visiting_hours}',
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

create or replace function public.service_reserve_property_photo_v3(
  p_user_id uuid,
  p_property_id uuid,
  p_photo_id uuid,
  p_bucket_name text,
  p_object_key text,
  p_upload_object_key text,
  p_content_type text,
  p_file_size_bytes bigint,
  p_replaces_photo_id uuid default null,
  p_revision_id uuid default null
)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_claimed_at timestamptz;
begin
  if p_revision_id is not null then
    select ph.finalization_claimed_at into v_claimed_at
    from public.property_photos ph
    where ph.id = p_photo_id
      and ph.revision_id = p_revision_id
      and ph.finalization_claim_token is not null;
    if found
      and (v_claimed_at is null or v_claimed_at > now() - interval '30 minutes') then
      raise exception 'UPLOAD_FINALIZATION_IN_PROGRESS' using errcode = 'P0001';
    end if;
  end if;
  return public.service_reserve_property_photo_v3_legacy(
    p_user_id,
    p_property_id,
    p_photo_id,
    p_bucket_name,
    p_object_key,
    p_upload_object_key,
    p_content_type,
    p_file_size_bytes,
    p_replaces_photo_id,
    p_revision_id
  );
end;
$$;

create or replace function public.service_confirm_property_photo_v3(
  p_user_id uuid,
  p_photo_id uuid,
  p_revision_id uuid,
  p_upload_object_key text,
  p_finalization_token uuid,
  p_checksum text,
  p_image_width integer,
  p_image_height integer
)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_result jsonb;
  v_replaced_photo_id uuid;
  v_cover boolean;
  v_existing_checksum text;
  v_existing_width integer;
  v_existing_height integer;
begin
  if p_user_id is null or p_photo_id is null or p_revision_id is null
    or p_checksum is null or p_checksum !~ '^[0-9a-f]{64}$'
    or p_image_width is null or p_image_width not between 1 and 12000
    or p_image_height is null or p_image_height not between 1 and 12000
    or p_image_width::bigint * p_image_height::bigint > 50000000 then
    raise exception 'Invalid verified photo metadata' using errcode = '22023';
  end if;
  select ph.checksum, ph.image_width, ph.image_height
  into v_existing_checksum, v_existing_width, v_existing_height
  from public.property_photos ph
  where ph.id = p_photo_id
    and ph.revision_id = p_revision_id
    and ph.upload_status = 'VERIFIED';
  if found
    and (v_existing_checksum is distinct from p_checksum
      or v_existing_width is distinct from p_image_width
      or v_existing_height is distinct from p_image_height) then
    raise exception 'PHOTO_CONFIRMATION_CONFLICT' using errcode = 'P0001';
  end if;
  v_result := public.service_confirm_property_photo_v3_legacy(
    p_user_id,
    p_photo_id,
    p_revision_id,
    p_upload_object_key,
    p_finalization_token,
    p_checksum,
    p_image_width,
    p_image_height
  );
  v_replaced_photo_id := nullif(v_result ->> 'replacedPhotoId', '')::uuid;
  if v_replaced_photo_id is not null then
    select rp.is_cover into v_cover
    from public.property_revision_photos rp
    where rp.revision_id = p_revision_id
      and rp.photo_id = v_replaced_photo_id;
    delete from public.property_revision_photos
    where revision_id = p_revision_id and photo_id = v_replaced_photo_id;
    update public.property_photos
    set upload_status = 'VERIFIED',
        cleanup_as = null,
        cleanup_upload_only = false,
        cleanup_claimed_at = null,
        cleanup_claim_token = null,
        cleanup_first_pass_at = null,
        finalization_claim_token = null,
        finalization_claimed_at = null,
        is_cover = coalesce(v_cover, false)
    where id = v_replaced_photo_id;
  end if;
  return v_result;
end;
$$;

create or replace function public.service_delete_property_photo_v3(
  p_user_id uuid,
  p_photo_id uuid,
  p_revision_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_photo public.property_photos;
  v_property public.properties;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Service role required' using errcode = '42501';
  end if;
  select ph.* into v_photo
  from public.property_photos ph
  where ph.id = p_photo_id and ph.created_by = p_user_id;
  if not found then
    raise exception 'PHOTO_NOT_FOUND' using errcode = 'P0001';
  end if;
  select p.* into v_property
  from public.properties p
  where p.id = v_photo.property_id and p.owner_id = p_user_id
    and p.deleted_at is null and p.approval_status = 'APPROVED'
    and p.draft_revision_id = p_revision_id
  for update;
  if not found then
    raise exception 'PROPERTY_NOT_EDITABLE' using errcode = 'P0001';
  end if;
  if v_photo.revision_id is null then
    delete from public.property_revision_photos
    where revision_id = p_revision_id and photo_id = p_photo_id;
    return jsonb_build_object(
      'photoId', p_photo_id,
      'status', 'DELETED',
      'idempotent', true
    );
  end if;
  if v_photo.revision_id is distinct from p_revision_id then
    raise exception 'PHOTO_NOT_FOUND' using errcode = 'P0001';
  end if;
  return public.service_delete_property_photo_v3_legacy(
    p_user_id,
    p_photo_id,
    p_revision_id
  );
end;
$$;

create or replace function public.owner_list_properties_v3(
  p_limit integer default 20,
  p_offset integer default 0,
  p_property_id uuid default null
)
returns jsonb
language plpgsql
security definer
stable
set search_path = pg_catalog, public, auth
as $$
declare
  v_result jsonb;
begin
  v_result := public.owner_list_properties_v2(p_limit, p_offset, p_property_id);
  return jsonb_build_object(
    'items', coalesce((
      select jsonb_agg(
        e.item || jsonb_build_object(
          'photos', coalesce((
            select jsonb_agg(jsonb_build_object(
              'id', ph.id,
              'objectKey', ph.object_key,
              'mediaUrl', ph.media_url,
              'contentType', ph.content_type,
              'fileSizeBytes', ph.file_size_bytes,
              'imageWidth', ph.image_width,
              'imageHeight', ph.image_height,
              'sortOrder', coalesce(rp.sort_order, ph.sort_order),
              'isCover', coalesce(rp.is_cover, ph.is_cover),
              'uploadStatus', ph.upload_status,
              'uploadExpiresAt', ph.upload_expires_at
            ) order by coalesce(rp.sort_order, ph.sort_order), ph.id)
            from public.properties p
            join public.property_photos ph on ph.property_id = p.id
            left join public.property_revision_photos rp
              on rp.revision_id = p.draft_revision_id
              and rp.photo_id = ph.id
            where p.id = (e.item ->> 'id')::uuid
              and p.draft_revision_id is not null
              and ph.upload_status = 'VERIFIED'
              and (rp.photo_id is not null or ph.revision_id = p.draft_revision_id)
          ), e.item -> 'photos')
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

create or replace function public.owner_update_property_photos_v3(
  p_property_id uuid,
  p_revision_id uuid,
  p_photo_order_ids uuid[],
  p_cover_photo_id uuid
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
  v_ids uuid[];
  v_count integer;
  v_index integer;
  v_photo_id uuid;
  v_role text;
begin
  if v_user_id is null then
    raise exception 'AUTH_REQUIRED' using errcode = '42501';
  end if;
  select p.* into v_property
  from public.properties p
  where p.id = p_property_id and p.owner_id = v_user_id
    and p.deleted_at is null and p.approval_status = 'APPROVED'
    and p.draft_revision_id = p_revision_id
  for update;
  if not found then
    raise exception 'Property revision is not editable' using errcode = '42501';
  end if;
  select * into v_revision
  from public.property_revisions r
  where r.id = p_revision_id and r.property_id = p_property_id
    and r.status = 'DRAFT'
  for update;
  if not found then
    raise exception 'Property revision is not editable' using errcode = '42501';
  end if;

  select array_agg(photo_id order by ordinality)
  into v_ids
  from unnest(p_photo_order_ids) with ordinality as ordered(photo_id, ordinality)
  where not exists (
    select 1
    from public.property_photos replacement
    where replacement.property_id = p_property_id
      and replacement.revision_id = p_revision_id
      and replacement.upload_status = 'VERIFIED'
      and replacement.replaces_photo_id = ordered.photo_id
  );
  v_ids := coalesce(v_ids, array[]::uuid[]);
  v_count := cardinality(v_ids);
  if v_count not between 1 and 7
    or v_count <> (
      select count(distinct item.photo_id)
      from unnest(v_ids) as item(photo_id)
    )
    or p_cover_photo_id is null
    or not (p_cover_photo_id = any(v_ids))
    or exists (
      select 1
      from unnest(v_ids) as item(photo_id)
      where not exists (
        select 1
        from public.property_photos ph
        where ph.id = item.photo_id
          and ph.property_id = p_property_id
          and ph.upload_status = 'VERIFIED'
      )
    ) then
    raise exception 'Photo order must contain one to seven verified photographs and one cover' using errcode = '22023';
  end if;

  for v_index in 1..v_count loop
    v_photo_id := v_ids[v_index];
    select rp.relation_role into v_role
    from public.property_revision_photos rp
    where rp.revision_id = p_revision_id and rp.photo_id = v_photo_id;
    if v_role is null then
      select case
        when ph.replaces_photo_id is null then 'ADDED'
        else 'REPLACEMENT'
      end into v_role
      from public.property_photos ph
      where ph.id = v_photo_id;
    end if;
    insert into public.property_revision_photos(
      revision_id, photo_id, relation_role, sort_order, is_cover
    ) values (
      p_revision_id, v_photo_id, v_role, v_index - 1,
      v_photo_id = p_cover_photo_id
    )
    on conflict (revision_id, photo_id) do update set
      relation_role = excluded.relation_role,
      sort_order = excluded.sort_order,
      is_cover = excluded.is_cover;
  end loop;

  delete from public.property_revision_photos rp
  where rp.revision_id = p_revision_id
    and not (rp.photo_id = any(v_ids));
end;
$$;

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
  where p.id = p_property_id
    and r.status = 'APPROVED';
  return v_result || jsonb_build_object(
    'nearbyFacilities', coalesce(
      v_snapshot -> 'nearbyFacilities',
      v_snapshot -> 'nearby_facilities',
      '[]'::jsonb
    ),
    'foodMenu', coalesce(
      v_snapshot -> 'foodMenu',
      v_snapshot -> 'food_menu',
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
  if p_status is not null
    and p_status not in ('PENDING_APPROVAL','UNDER_REVIEW','CORRECTIONS_REQUIRED','APPROVED','REJECTED') then
    raise exception 'Invalid revision status' using errcode = '22023';
  end if;
  if p_request_type is not null
    and p_request_type not in ('NEW_PROPERTY','PROPERTY_UPDATE') then
    raise exception 'Invalid request type' using errcode = '22023';
  end if;
  if p_location_status is not null
    and p_location_status not in (
      'NOT_SUBMITTED','PENDING_VERIFICATION','VERIFIED',
      'CORRECTIONS_REQUIRED','REJECTED','REVERIFICATION_REQUIRED'
    ) then
    raise exception 'Invalid location status' using errcode = '22023';
  end if;
  if p_category is not null
    and p_category not in ('Men''s PG','Women''s PG','Co-living') then
    raise exception 'Invalid property category' using errcode = '22023';
  end if;
  if p_submitted_after is not null
    and p_submitted_before is not null
    and p_submitted_after >= p_submitted_before then
    raise exception 'Invalid submitted date range' using errcode = '22023';
  end if;
  select jsonb_build_object(
    'items', coalesce(jsonb_agg(q.item order by q.submitted_at desc, q.revision_id), '[]'::jsonb),
    'totalCount', (
      select count(*)
      from public.property_revisions r
      join public.properties p on p.id = r.property_id
      join public.property_locations l on l.property_id = p.id
      join public.profiles owner_profile on owner_profile.id = p.owner_id
      where r.status <> 'DRAFT'
        and (p_status is null or r.status = p_status)
        and (p_request_type is null or r.request_type = p_request_type)
        and (p_location_status is null or l.verification_status = p_location_status)
        and (p_submitted_after is null or r.submitted_at >= p_submitted_after)
        and (p_submitted_before is null or r.submitted_at < p_submitted_before)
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
          'verificationStatus', l.verification_status
        ),
        'photoCount', (
          select count(*)
          from public.property_revision_photos rp
          where rp.revision_id = r.id
        ),
        'photos', coalesce((
          select jsonb_agg(jsonb_build_object(
            'id', ph.id,
            'mediaUrl', ph.media_url,
            'sortOrder', rp.sort_order,
            'isCover', rp.is_cover
          ) order by rp.sort_order, rp.photo_id)
          from public.property_revision_photos rp
          join public.property_photos ph on ph.id = rp.photo_id
          where rp.revision_id = r.id
            and rp.is_cover
            and ph.upload_status = 'VERIFIED'
        ), '[]'::jsonb),
        'amenities', '[]'::jsonb,
        'reviewHistory', '[]'::jsonb
      ) as item
    from public.property_revisions r
    join public.properties p on p.id = r.property_id
    join public.property_locations l on l.property_id = p.id
    join public.profiles owner_profile on owner_profile.id = p.owner_id
    join auth.users owner_auth on owner_auth.id = p.owner_id
    where r.status <> 'DRAFT'
      and (p_status is null or r.status = p_status)
      and (p_request_type is null or r.request_type = p_request_type)
      and (p_location_status is null or l.verification_status = p_location_status)
      and (p_submitted_after is null or r.submitted_at >= p_submitted_after)
      and (p_submitted_before is null or r.submitted_at < p_submitted_before)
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

revoke all on function public.owner_save_property_draft_v5(uuid,uuid,jsonb)
  from public, anon;
revoke all on function public.service_reserve_property_photo_v3(
  uuid,uuid,uuid,text,text,text,text,bigint,uuid,uuid
) from public, anon, authenticated;
revoke all on function public.service_confirm_property_photo_v3(
  uuid,uuid,uuid,text,uuid,text,integer,integer
) from public, anon, authenticated;
revoke all on function public.service_delete_property_photo_v3(uuid,uuid,uuid)
  from public, anon, authenticated;
revoke all on function public.owner_list_properties_v3(integer,integer,uuid)
  from public, anon;
revoke all on function public.owner_update_property_photos_v3(uuid,uuid,uuid[],uuid)
  from public, anon;
revoke all on function public.get_public_property_detail_v4(uuid) from public;
revoke all on function public.admin_list_property_revisions_v2(
  integer,integer,text,text,text,text,text,text,timestamptz,timestamptz
) from public, anon;

grant execute on function public.owner_save_property_draft_v5(uuid,uuid,jsonb)
  to authenticated;
grant execute on function public.service_reserve_property_photo_v3(
  uuid,uuid,uuid,text,text,text,text,bigint,uuid,uuid
) to service_role;
grant execute on function public.service_confirm_property_photo_v3(
  uuid,uuid,uuid,text,uuid,text,integer,integer
) to service_role;
grant execute on function public.service_delete_property_photo_v3(uuid,uuid,uuid)
  to service_role;
grant execute on function public.owner_list_properties_v3(integer,integer,uuid)
  to authenticated;
grant execute on function public.owner_update_property_photos_v3(uuid,uuid,uuid[],uuid)
  to authenticated;
grant execute on function public.get_public_property_detail_v4(uuid)
  to anon, authenticated;
grant execute on function public.admin_list_property_revisions_v2(
  integer,integer,text,text,text,text,text,text,timestamptz,timestamptz
) to authenticated;

notify pgrst, 'reload schema';
commit;
