begin;

create or replace function public.property_jsonb_object_length(p_value jsonb)
returns integer
language sql
immutable
strict
set search_path = pg_catalog
as $$
  select case
    when jsonb_typeof(p_value) = 'object' then (
      select count(*)::integer
      from jsonb_object_keys(p_value)
    )
    else null
  end;
$$;
revoke all on function public.property_jsonb_object_length(jsonb)
from public, anon, authenticated;
grant execute on function public.property_jsonb_object_length(jsonb)
to service_role;

alter table public.amenities_master
  drop constraint if exists amenities_master_category_check;

alter table public.amenities_master
  add constraint amenities_master_category_check check (
    category in (
      'GENERAL',
      'SAFETY',
      'COMMON',
      'ROOM',
      'BATHROOM',
      'LAUNDRY',
      'PARKING',
      'KITCHEN'
    )
  );

update public.amenities_master
set category = 'COMMON'
where amenity_code in (
  'WIFI', 'HIGH_SPEED_INTERNET', 'POWER_BACKUP', 'LIFT', 'DRINKING_WATER',
  'RO_WATER_PURIFIER', 'REFRIGERATOR', 'COMMON_TELEVISION', 'COMMON_LOUNGE',
  'STUDY_AREA', 'TERRACE_ACCESS', 'GYM', 'INDOOR_GAMES', 'OUTDOOR_SEATING',
  'MOBILE_NETWORK_COVERAGE'
);

update public.amenities_master
set category = 'ROOM'
where amenity_code in (
  'AIR_CONDITIONING', 'CEILING_FAN', 'INDIVIDUAL_BED', 'MATTRESS', 'PILLOW',
  'CUPBOARD', 'INDIVIDUAL_LOCKER', 'STUDY_TABLE', 'CHAIR', 'CHARGING_SOCKETS',
  'BALCONY', 'WINDOWS_VENTILATION', 'CURTAINS', 'MIRROR', 'FAN', 'BED_MATTRESS'
);

update public.amenities_master
set category = 'BATHROOM'
where amenity_code in (
  'HOT_WATER', 'GEYSER', 'WESTERN_TOILET', 'INDIAN_TOILET', 'SHOWER',
  'WASHBASIN', 'EXHAUST_FAN', 'ATTACHED_BATHROOM', 'COMMON_BATHROOM'
);

update public.amenities_master
set category = 'LAUNDRY'
where amenity_code in (
  'WASHING_MACHINE', 'HOUSEKEEPING', 'LAUNDRY_SERVICE', 'CLOTHES_DRYING_AREA',
  'IRONING_FACILITY', 'ROOM_CLEANING', 'BATHROOM_CLEANING',
  'COMMON_AREA_CLEANING', 'GARBAGE_COLLECTION', 'PEST_CONTROL',
  'LINEN_CHANGING_SERVICE'
);

update public.amenities_master
set category = 'SAFETY'
where amenity_code in (
  'CCTV_COMMON', 'SECURITY_GUARD', 'CONTROLLED_ENTRY', 'BIOMETRIC_ENTRY',
  'ACCESS_CARD', 'INDIVIDUAL_ROOM_LOCKS', 'FIRE_EXTINGUISHERS',
  'SMOKE_DETECTORS', 'FIRE_ALARM', 'EMERGENCY_EXITS', 'FIRST_AID',
  'EMERGENCY_CONTACT_ASSISTANCE', 'FIRE_SAFETY', 'EMERGENCY_EXIT'
);

update public.amenities_master
set category = 'PARKING'
where amenity_code in (
  'PARKING', 'TWO_WHEELER_PARKING', 'FOUR_WHEELER_PARKING',
  'COVERED_PARKING', 'BICYCLE_PARKING', 'EV_CHARGING'
);

update public.amenities_master
set category = 'KITCHEN'
where amenity_code in (
  'COMMON_DINING_HALL', 'SELF_COOKING_KITCHEN', 'MICROWAVE',
  'INDUCTION_STOVE', 'GAS_STOVE', 'KITCHEN_UTENSILS',
  'WATER_DISPENSER', 'FOOD_STORAGE_FACILITY'
);

insert into public.amenities_master (amenity_code, amenity_name, category, icon_name, display_order)
values
  ('WIFI', 'Wi-Fi', 'COMMON', 'wifi', 10),
  ('HIGH_SPEED_INTERNET', 'High-speed internet', 'COMMON', 'wifi', 20),
  ('POWER_BACKUP', 'Power backup', 'COMMON', 'zap', 30),
  ('LIFT', 'Lift', 'COMMON', 'arrow-up-down', 40),
  ('DRINKING_WATER', 'Drinking water', 'COMMON', 'glass-water', 50),
  ('RO_WATER_PURIFIER', 'RO water purifier', 'COMMON', 'droplets', 60),
  ('REFRIGERATOR', 'Refrigerator', 'COMMON', 'refrigerator', 70),
  ('COMMON_TELEVISION', 'Common television', 'COMMON', 'tv', 80),
  ('COMMON_LOUNGE', 'Common lounge', 'COMMON', 'sofa', 90),
  ('STUDY_AREA', 'Study area', 'COMMON', 'book-open', 100),
  ('TERRACE_ACCESS', 'Terrace access', 'COMMON', 'building', 110),
  ('GYM', 'Gym', 'COMMON', 'dumbbell', 120),
  ('INDOOR_GAMES', 'Indoor games', 'COMMON', 'gamepad', 130),
  ('OUTDOOR_SEATING', 'Outdoor seating', 'COMMON', 'armchair', 140),
  ('MOBILE_NETWORK_COVERAGE', 'Mobile network coverage', 'COMMON', 'signal', 150),
  ('AIR_CONDITIONING', 'Air conditioning', 'ROOM', 'snowflake', 210),
  ('CEILING_FAN', 'Ceiling fan', 'ROOM', 'fan', 220),
  ('INDIVIDUAL_BED', 'Individual bed', 'ROOM', 'bed', 230),
  ('MATTRESS', 'Mattress', 'ROOM', 'bed', 240),
  ('PILLOW', 'Pillow', 'ROOM', 'bed', 250),
  ('CUPBOARD', 'Cupboard', 'ROOM', 'archive', 260),
  ('INDIVIDUAL_LOCKER', 'Individual locker', 'ROOM', 'lock-keyhole', 270),
  ('STUDY_TABLE', 'Study table', 'ROOM', 'table', 280),
  ('CHAIR', 'Chair', 'ROOM', 'armchair', 290),
  ('CHARGING_SOCKETS', 'Charging sockets', 'ROOM', 'plug', 300),
  ('ATTACHED_BATHROOM', 'Attached bathroom', 'BATHROOM', 'bath', 310),
  ('COMMON_BATHROOM', 'Common bathroom', 'BATHROOM', 'bath', 320),
  ('BALCONY', 'Balcony', 'ROOM', 'building', 330),
  ('WINDOWS_VENTILATION', 'Windows and ventilation', 'ROOM', 'wind', 340),
  ('CURTAINS', 'Curtains', 'ROOM', 'panel-top', 350),
  ('MIRROR', 'Mirror', 'ROOM', 'scan-face', 360),
  ('HOT_WATER', 'Hot water', 'BATHROOM', 'droplets', 410),
  ('GEYSER', 'Geyser', 'BATHROOM', 'flame', 420),
  ('WESTERN_TOILET', 'Western toilet', 'BATHROOM', 'bath', 430),
  ('INDIAN_TOILET', 'Indian toilet', 'BATHROOM', 'bath', 440),
  ('SHOWER', 'Shower', 'BATHROOM', 'shower-head', 450),
  ('WASHBASIN', 'Washbasin', 'BATHROOM', 'bath', 460),
  ('EXHAUST_FAN', 'Exhaust fan', 'BATHROOM', 'fan', 470),
  ('WASHING_MACHINE', 'Washing machine', 'LAUNDRY', 'washing-machine', 510),
  ('LAUNDRY_SERVICE', 'Laundry service', 'LAUNDRY', 'shirt', 520),
  ('CLOTHES_DRYING_AREA', 'Clothes drying area', 'LAUNDRY', 'sun', 530),
  ('IRONING_FACILITY', 'Ironing facility', 'LAUNDRY', 'shirt', 540),
  ('ROOM_CLEANING', 'Room cleaning', 'LAUNDRY', 'sparkles', 550),
  ('BATHROOM_CLEANING', 'Bathroom cleaning', 'LAUNDRY', 'sparkles', 560),
  ('COMMON_AREA_CLEANING', 'Common-area cleaning', 'LAUNDRY', 'sparkles', 570),
  ('GARBAGE_COLLECTION', 'Garbage collection', 'LAUNDRY', 'trash', 580),
  ('PEST_CONTROL', 'Pest control', 'LAUNDRY', 'bug', 590),
  ('LINEN_CHANGING_SERVICE', 'Linen changing service', 'LAUNDRY', 'bed', 600),
  ('CCTV_COMMON', 'Common-area CCTV', 'SAFETY', 'cctv', 710),
  ('SECURITY_GUARD', 'Security guard', 'SAFETY', 'shield-check', 720),
  ('CONTROLLED_ENTRY', 'Controlled entry', 'SAFETY', 'lock-keyhole', 730),
  ('BIOMETRIC_ENTRY', 'Biometric entry facility', 'SAFETY', 'fingerprint', 740),
  ('ACCESS_CARD', 'Access card facility', 'SAFETY', 'contactless', 750),
  ('INDIVIDUAL_ROOM_LOCKS', 'Individual room locks', 'SAFETY', 'lock', 760),
  ('FIRE_EXTINGUISHERS', 'Fire extinguishers', 'SAFETY', 'fire-extinguisher', 770),
  ('SMOKE_DETECTORS', 'Smoke detectors', 'SAFETY', 'alarm-smoke', 780),
  ('FIRE_ALARM', 'Fire alarm', 'SAFETY', 'bell-ring', 790),
  ('EMERGENCY_EXITS', 'Emergency exits', 'SAFETY', 'door-open', 800),
  ('FIRST_AID', 'First-aid kit', 'SAFETY', 'briefcase-medical', 810),
  ('EMERGENCY_CONTACT_ASSISTANCE', 'Emergency contact assistance', 'SAFETY', 'phone-call', 820),
  ('PARKING', 'Parking', 'PARKING', 'bike', 910),
  ('TWO_WHEELER_PARKING', 'Two-wheeler parking', 'PARKING', 'bike', 920),
  ('FOUR_WHEELER_PARKING', 'Four-wheeler parking', 'PARKING', 'car', 930),
  ('COVERED_PARKING', 'Covered parking', 'PARKING', 'car', 940),
  ('BICYCLE_PARKING', 'Bicycle parking', 'PARKING', 'bike', 950),
  ('EV_CHARGING', 'EV charging', 'PARKING', 'battery-charging', 960),
  ('COMMON_DINING_HALL', 'Common dining hall', 'KITCHEN', 'utensils', 1010),
  ('SELF_COOKING_KITCHEN', 'Self-cooking kitchen', 'KITCHEN', 'cooking-pot', 1020),
  ('MICROWAVE', 'Microwave', 'KITCHEN', 'microwave', 1030),
  ('INDUCTION_STOVE', 'Induction stove', 'KITCHEN', 'flame', 1040),
  ('GAS_STOVE', 'Gas stove', 'KITCHEN', 'flame', 1050),
  ('KITCHEN_UTENSILS', 'Kitchen utensils', 'KITCHEN', 'utensils', 1060),
  ('WATER_DISPENSER', 'Water dispenser', 'KITCHEN', 'glass-water', 1070),
  ('FOOD_STORAGE_FACILITY', 'Food storage facility', 'KITCHEN', 'package', 1080)
on conflict (amenity_code) do update set
  amenity_name = excluded.amenity_name,
  category = excluded.category,
  icon_name = excluded.icon_name,
  display_order = excluded.display_order,
  is_active = true;

create table if not exists public.property_amenity_settings (
  property_id uuid not null references public.properties(id) on delete cascade,
  amenity_code text not null references public.amenities_master(amenity_code),
  settings jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (property_id, amenity_code),
  constraint property_amenity_settings_object check (jsonb_typeof(settings) = 'object'),
  constraint property_amenity_settings_limit check (public.property_jsonb_object_length(settings) <= 20)
);

alter table public.property_amenity_settings enable row level security;
revoke all on table public.property_amenity_settings from public, anon, authenticated;
grant all on table public.property_amenity_settings to service_role;

create or replace function public.property_amenity_settings_payload(p_property_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select coalesce(jsonb_object_agg(s.amenity_code, s.settings), '{}'::jsonb)
  from public.property_amenity_settings s
  where s.property_id = p_property_id;
$$;

create or replace function public.owner_save_property_draft_v4(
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
  v_property_id uuid;
  v_settings jsonb := coalesce(p_data -> 'amenity_settings', '{}'::jsonb);
  v_facility_code text;
  v_setting jsonb;
  v_setting_key text;
  v_setting_value jsonb;
  v_setting_text text;
  v_allowed boolean;
  v_vehicle text;
begin
  if p_data is null or jsonb_typeof(p_data) <> 'object'
    or jsonb_typeof(v_settings) <> 'object'
    or public.property_jsonb_object_length(v_settings) > 40 then
    raise exception 'Amenity settings data is invalid' using errcode = '22023';
  end if;

  v_property_id := public.owner_save_property_draft_v3(
    p_property_id,
    p_draft_request_id,
    p_data
  );

  if exists (
    select 1
    from jsonb_object_keys(v_settings) k
    where not exists (
      select 1
      from public.property_amenities pa
      where pa.property_id = v_property_id and pa.amenity_id = (
        select am.id from public.amenities_master am where am.amenity_code = k
      )
    )
  ) then
    raise exception 'Amenity settings require a selected amenity' using errcode = '22023';
  end if;

  for v_facility_code, v_setting in
    select key, value from jsonb_each(v_settings)
  loop
    if jsonb_typeof(v_setting) <> 'object'
      or public.property_jsonb_object_length(v_setting) > 10 then
      raise exception 'Amenity settings data is invalid' using errcode = '22023';
    end if;
    for v_setting_key, v_setting_value in
      select key, value from jsonb_each(v_setting)
    loop
      v_allowed := case
        when v_facility_code = 'WIFI'
          and v_setting_key in ('internet_speed', 'charge_mode') then true
        when v_facility_code = 'POWER_BACKUP'
          and v_setting_key = 'scope' then true
        when v_facility_code = 'HOT_WATER'
          and v_setting_key = 'mode' then true
        when v_facility_code = 'WASHING_MACHINE'
          and v_setting_key in ('charge_mode', 'usage_timings') then true
        when v_facility_code = 'LAUNDRY_SERVICE'
          and v_setting_key in ('charge_mode', 'collection_timings', 'delivery_timings') then true
        when v_facility_code in ('ROOM_CLEANING', 'BATHROOM_CLEANING')
          and v_setting_key = 'frequency' then true
        when v_facility_code = 'PARKING'
          and v_setting_key in ('charge_mode', 'supported_vehicle_types') then true
        when v_facility_code = 'AIR_CONDITIONING'
          and v_setting_key = 'charge_mode' then true
        when v_facility_code = 'GYM'
          and v_setting_key = 'timings' then true
        when v_facility_code = 'SELF_COOKING_KITCHEN'
          and v_setting_key = 'timings' then true
        else false
      end;
      if not v_allowed then
        raise exception 'Amenity setting is not supported' using errcode = '22023';
      end if;
      if v_setting_key = 'supported_vehicle_types' then
        if jsonb_typeof(v_setting_value) <> 'array'
          or jsonb_array_length(v_setting_value) > 10 then
          raise exception 'Amenity setting is invalid' using errcode = '22023';
        end if;
        for v_vehicle in select value from jsonb_array_elements_text(v_setting_value)
        loop
          if v_vehicle not in ('TWO_WHEELER', 'FOUR_WHEELER', 'BICYCLE', 'EV') then
            raise exception 'Amenity setting is invalid' using errcode = '22023';
          end if;
        end loop;
      elsif jsonb_typeof(v_setting_value) <> 'string'
        or char_length(v_setting_value #>> '{}') > 100 then
        raise exception 'Amenity setting is invalid' using errcode = '22023';
      end if;
      if jsonb_typeof(v_setting_value) = 'string' then
        v_setting_text := v_setting_value #>> '{}';
        if v_setting_key = 'scope'
          and v_setting_text not in ('FULL_PROPERTY', 'COMMON_AREAS_ONLY') then
          raise exception 'Amenity setting is invalid' using errcode = '22023';
        elsif v_setting_key = 'mode'
          and v_setting_text not in ('AVAILABLE_24_HOURS', 'FIXED_TIMINGS') then
          raise exception 'Amenity setting is invalid' using errcode = '22023';
        elsif v_setting_key = 'frequency'
          and v_setting_text not in ('DAILY', 'ALTERNATE_DAYS', 'WEEKLY', 'CUSTOM') then
          raise exception 'Amenity setting is invalid' using errcode = '22023';
        elsif v_setting_key = 'charge_mode'
          and not (
            (v_facility_code = 'WIFI' and v_setting_text in ('INCLUDED', 'CHARGEABLE'))
            or (v_facility_code = 'WASHING_MACHINE' and v_setting_text in ('FREE', 'CHARGEABLE'))
            or (v_facility_code = 'LAUNDRY_SERVICE' and v_setting_text in ('INCLUDED', 'SEPARATE'))
            or (v_facility_code = 'PARKING' and v_setting_text in ('FREE', 'CHARGEABLE'))
            or (v_facility_code = 'AIR_CONDITIONING' and v_setting_text in ('INCLUDED', 'SEPARATE_ELECTRICITY'))
          ) then
          raise exception 'Amenity setting is invalid' using errcode = '22023';
        end if;
      end if;
    end loop;
  end loop;

  delete from public.property_amenity_settings
  where property_id = v_property_id;
  for v_facility_code, v_setting in
    select key, value from jsonb_each(v_settings)
  loop
    insert into public.property_amenity_settings(property_id, amenity_code, settings)
    values (v_property_id, v_facility_code, v_setting);
  end loop;

  return v_property_id;
end;
$$;

create or replace function public.owner_list_properties_v2(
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
  v_result := public.owner_list_properties(p_limit, p_offset, p_property_id);
  return jsonb_build_object(
    'items', coalesce((
      select jsonb_agg(
        e.item
          || public.property_registration_payload((e.item ->> 'id')::uuid)
          || public.property_food_payload((e.item ->> 'id')::uuid)
          || jsonb_build_object(
            'rules', public.property_rules_payload((e.item ->> 'id')::uuid),
            'amenitySettings', public.property_amenity_settings_payload((e.item ->> 'id')::uuid)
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

revoke all on function public.property_amenity_settings_payload(uuid) from public, anon, authenticated;
revoke all on function public.owner_save_property_draft_v4(uuid,uuid,jsonb) from public, anon;
revoke all on function public.owner_list_properties_v2(integer,integer,uuid) from public, anon, authenticated;

grant execute on function public.owner_save_property_draft_v4(uuid,uuid,jsonb) to authenticated;
grant execute on function public.owner_list_properties_v2(integer,integer,uuid) to authenticated;

notify pgrst, 'reload schema';
commit;
