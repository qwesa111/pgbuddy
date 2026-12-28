begin;

alter table public.property_food_settings
  add column if not exists food_type text,
  add column if not exists preparation_type text,
  add column if not exists serving_method text,
  add column if not exists additional_servings text,
  add column if not exists packed_breakfast boolean not null default false,
  add column if not exists packed_lunch boolean not null default false,
  add column if not exists special_dietary_requests boolean not null default false,
  add column if not exists sunday_food_available boolean not null default false,
  add column if not exists public_holiday_food_available boolean not null default false,
  add column if not exists meal_timing_mode text;

alter table public.property_food_settings
  drop constraint if exists property_food_type_valid,
  drop constraint if exists property_food_preparation_valid,
  drop constraint if exists property_food_serving_valid,
  drop constraint if exists property_food_additional_servings_valid,
  drop constraint if exists property_meal_timing_mode_valid,
  add constraint property_food_type_valid check (
    food_type is null or food_type in ('VEGETARIAN', 'NON_VEGETARIAN', 'BOTH')
  ),
  add constraint property_food_preparation_valid check (
    preparation_type is null or preparation_type in ('IN_HOUSE', 'EXTERNAL_CATERING')
  ),
  add constraint property_food_serving_valid check (
    serving_method is null or serving_method in ('BUFFET', 'FIXED_PORTIONS', 'BOTH')
  ),
  add constraint property_food_additional_servings_valid check (
    additional_servings is null or additional_servings in ('AVAILABLE', 'LIMITED', 'UNAVAILABLE')
  ),
  add constraint property_meal_timing_mode_valid check (
    meal_timing_mode is null or meal_timing_mode in ('SAME_DAILY', 'WEEKDAY_WEEKEND', 'CUSTOM')
  );

create or replace function public.normalize_property_food_settings()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
begin
  if not new.food_available then
    new.vegetarian_available := false;
    new.non_vegetarian_available := false;
    new.eggs_available := false;
    new.jain_available := false;
    new.breakfast_available := false;
    new.lunch_available := false;
    new.evening_snacks_available := false;
    new.dinner_available := false;
    new.food_carriage_available := false;
    new.food_charge_mode := 'NOT_APPLICABLE';
    new.menu_configuration_mode := 'NOT_CONFIGURED';
    new.default_meal_timings := '{}'::jsonb;
    new.food_type := null;
    new.preparation_type := null;
    new.serving_method := null;
    new.additional_servings := null;
    new.packed_breakfast := false;
    new.packed_lunch := false;
    new.special_dietary_requests := false;
    new.sunday_food_available := false;
    new.public_holiday_food_available := false;
    new.meal_timing_mode := null;
  end if;
  return new;
end;
$$;

alter table public.property_rules
  add column if not exists late_night_entry_policy text,
  add column if not exists night_shift_accommodation boolean not null default false,
  add column if not exists family_visitors boolean not null default false,
  add column if not exists visitor_registration boolean not null default false,
  add column if not exists food_delivery_allowed boolean not null default false,
  add column if not exists personal_refrigerator_allowed boolean not null default false,
  add column if not exists loud_music_allowed boolean not null default false,
  add column if not exists room_decorations_allowed boolean not null default false,
  add column if not exists personal_appliances_allowed boolean not null default false,
  add column if not exists room_sharing_changes_allowed boolean not null default false,
  add column if not exists common_area_cleanliness_policy text,
  add column if not exists waste_disposal_policy text,
  add column if not exists minimum_stay integer,
  add column if not exists minimum_stay_unit text,
  add column if not exists rent_due_day smallint,
  add column if not exists grace_period_days smallint,
  add column if not exists electricity_charges_mode text,
  add column if not exists water_charges_mode text,
  add column if not exists maintenance_charges_mode text,
  add column if not exists deposit_refund_period_days smallint,
  add column if not exists early_checkout_policy text,
  add column if not exists rent_refund_policy text,
  add column if not exists room_transfer_policy text;

alter table public.property_rules
  drop constraint if exists property_rules_late_night_entry_policy_check,
  drop constraint if exists property_rules_minimum_stay_check,
  drop constraint if exists property_rules_minimum_stay_unit_check,
  drop constraint if exists property_rules_rent_due_day_check,
  drop constraint if exists property_rules_grace_period_check,
  drop constraint if exists property_rules_charge_mode_check,
  drop constraint if exists property_rules_deposit_refund_check,
  add constraint property_rules_late_night_entry_policy_check check (
    late_night_entry_policy is null or late_night_entry_policy in ('NOT_ALLOWED', 'PRIOR_APPROVAL', 'ALLOWED')
  ),
  add constraint property_rules_minimum_stay_check check (
    minimum_stay is null or minimum_stay between 1 and 365
  ),
  add constraint property_rules_minimum_stay_unit_check check (
    minimum_stay_unit is null or minimum_stay_unit in ('DAYS', 'MONTHS')
  ),
  add constraint property_rules_rent_due_day_check check (
    rent_due_day is null or rent_due_day between 1 and 31
  ),
  add constraint property_rules_grace_period_check check (
    grace_period_days is null or grace_period_days between 0 and 31
  ),
  add constraint property_rules_charge_mode_check check (
    (electricity_charges_mode is null or electricity_charges_mode in ('INCLUDED', 'SEPARATE'))
    and (water_charges_mode is null or water_charges_mode in ('INCLUDED', 'SEPARATE'))
    and (maintenance_charges_mode is null or maintenance_charges_mode in ('INCLUDED', 'SEPARATE'))
  ),
  add constraint property_rules_deposit_refund_check check (
    deposit_refund_period_days is null or deposit_refund_period_days between 0 and 365
  );

create table if not exists public.property_service_timings (
  property_id uuid not null references public.properties(id) on delete cascade,
  service_code text not null check (
    service_code in (
      'PROPERTY_ENTRY', 'MAIN_GATE', 'LATE_NIGHT_ENTRY', 'VISITOR',
      'HOT_WATER', 'WASHING_MACHINE', 'LAUNDRY_COLLECTION',
      'LAUNDRY_DELIVERY', 'SELF_COOKING_KITCHEN', 'HOUSEKEEPING',
      'GYM', 'COMMON_TELEVISION', 'TERRACE_ACCESS', 'QUIET_HOURS',
      'MANAGER_AVAILABILITY', 'EMERGENCY_ASSISTANCE'
    )
  ),
  timing_mode text not null check (
    timing_mode in ('AVAILABLE_24_HOURS', 'FIXED_HOURS', 'NOT_APPLICABLE', 'CUSTOM')
  ),
  start_time time,
  end_time time,
  schedule jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (property_id, service_code),
  constraint property_service_timings_pair check (
    (timing_mode = 'FIXED_HOURS' and start_time is not null and end_time is not null)
    or (timing_mode <> 'FIXED_HOURS' and start_time is null and end_time is null)
  ),
  constraint property_service_timings_schedule_object check (jsonb_typeof(schedule) = 'object')
);

create table if not exists public.property_custom_rules (
  id uuid primary key default gen_random_uuid(),
  property_id uuid not null references public.properties(id) on delete cascade,
  title text not null check (char_length(btrim(title)) between 1 and 100),
  description text not null check (char_length(btrim(description)) between 1 and 300),
  sort_order integer not null default 0 check (sort_order >= 0),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists property_custom_rules_property_order_idx
  on public.property_custom_rules(property_id, sort_order, id);

insert into public.property_custom_rules(property_id, title, description, sort_order)
select p.id,
       'Rule ' || row_number() over (partition by p.id order by ordinality),
       btrim(rule),
       ordinality - 1
from public.properties p
join public.property_rules r on r.property_id = p.id
cross join lateral jsonb_array_elements_text(r.custom_rules) with ordinality as custom(rule, ordinality)
where btrim(rule) <> ''
on conflict do nothing;

alter table public.property_service_timings enable row level security;
alter table public.property_custom_rules enable row level security;
revoke all on table public.property_service_timings, public.property_custom_rules
  from public, anon, authenticated;
grant all on table public.property_service_timings, public.property_custom_rules to service_role;

create or replace function public.property_service_timings_payload(p_property_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select coalesce(jsonb_agg(jsonb_build_object(
    'serviceCode', t.service_code,
    'timingMode', t.timing_mode,
    'startTime', case when t.start_time is null then null else to_char(t.start_time, 'HH24:MI') end,
    'endTime', case when t.end_time is null then null else to_char(t.end_time, 'HH24:MI') end,
    'schedule', t.schedule
  ) order by t.service_code), '[]'::jsonb)
  from public.property_service_timings t
  where t.property_id = p_property_id;
$$;

create or replace function public.property_custom_rules_payload(p_property_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select coalesce(jsonb_agg(jsonb_build_object(
    'title', r.title,
    'description', r.description
  ) order by r.sort_order, r.id), '[]'::jsonb)
  from public.property_custom_rules r
  where r.property_id = p_property_id;
$$;

create or replace function public.property_food_payload(p_property_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select jsonb_build_object(
    'food', jsonb_build_object(
      'foodAvailable', coalesce(f.food_available, false),
      'vegetarianAvailable', coalesce(f.vegetarian_available, false),
      'nonVegetarianAvailable', coalesce(f.non_vegetarian_available, false),
      'eggsAvailable', coalesce(f.eggs_available, false),
      'jainAvailable', coalesce(f.jain_available, false),
      'breakfastAvailable', coalesce(f.breakfast_available, false),
      'lunchAvailable', coalesce(f.lunch_available, false),
      'eveningSnacksAvailable', coalesce(f.evening_snacks_available, false),
      'dinnerAvailable', coalesce(f.dinner_available, false),
      'foodCarriageAvailable', coalesce(f.food_carriage_available, false),
      'selfCookingAvailable', coalesce(f.self_cooking_available, false),
      'foodChargeMode', coalesce(f.food_charge_mode, 'NOT_APPLICABLE'),
      'foodType', coalesce(f.food_type, 'VEGETARIAN'),
      'preparationType', coalesce(f.preparation_type, 'IN_HOUSE'),
      'servingMethod', coalesce(f.serving_method, 'BUFFET'),
      'additionalServings', coalesce(f.additional_servings, 'UNAVAILABLE'),
      'packedBreakfast', coalesce(f.packed_breakfast, false),
      'packedLunch', coalesce(f.packed_lunch, false),
      'specialDietaryRequests', coalesce(f.special_dietary_requests, false),
      'sundayFoodAvailable', coalesce(f.sunday_food_available, false),
      'publicHolidayFoodAvailable', coalesce(f.public_holiday_food_available, false),
      'menuConfigurationMode', coalesce(f.menu_configuration_mode, 'NOT_CONFIGURED'),
      'mealTimingMode', coalesce(f.meal_timing_mode, 'SAME_DAILY'),
      'defaultMealTimings', coalesce(f.default_meal_timings, '{}'::jsonb)
    ),
    'foodMenu', coalesce((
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
      where m.property_id = p_property_id and coalesce(f.food_available, false)
    ), '[]'::jsonb)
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
  select coalesce((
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
  ), jsonb_build_object(
    'fullDayAccess', false,
    'entryTime', '07:00',
    'exitTime', '22:00',
    'visitorPolicy', 'NOT_ALLOWED',
    'overnightGuestPolicy', 'NOT_ALLOWED',
    'outsideFoodPolicy', 'ALLOWED',
    'inRoomCookingAllowed', false,
    'smokingAllowed', false,
    'alcoholAllowed', false,
    'petsAllowed', false,
    'quietHoursStart', null,
    'quietHoursEnd', null,
    'noticePeriodDays', 30,
    'customRules', '[]'::jsonb
  ))
$$;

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
  v_property_id uuid;
  v_food jsonb := coalesce(p_data -> 'food', '{}'::jsonb);
  v_rules jsonb := coalesce(p_data -> 'rules', '{}'::jsonb);
  v_custom jsonb := coalesce(v_rules -> 'custom_rules', '[]'::jsonb);
  v_service_timings jsonb := coalesce(p_data -> 'service_timings', '[]'::jsonb);
  v_base_data jsonb;
  v_base_custom jsonb;
  v_entry jsonb;
  v_rule jsonb;
  v_rule_title text;
  v_rule_description text;
  v_service_code text;
  v_timing_mode text;
  v_start time;
  v_end time;
  v_schedule jsonb;
begin
  if p_data is null or jsonb_typeof(p_data) <> 'object'
    or jsonb_typeof(v_food) <> 'object'
    or jsonb_typeof(v_rules) <> 'object'
    or jsonb_typeof(v_custom) <> 'array'
    or jsonb_typeof(v_service_timings) <> 'array'
    or jsonb_array_length(v_custom) > 20
    or jsonb_array_length(v_service_timings) > 16 then
    raise exception 'Property food, rules, or timing data is invalid' using errcode = '22023';
  end if;
  if v_food ->> 'food_type' is null
    or v_food ->> 'food_type' not in ('VEGETARIAN', 'NON_VEGETARIAN', 'BOTH')
    or v_food ->> 'preparation_type' is null
    or v_food ->> 'preparation_type' not in ('IN_HOUSE', 'EXTERNAL_CATERING')
    or v_food ->> 'serving_method' is null
    or v_food ->> 'serving_method' not in ('BUFFET', 'FIXED_PORTIONS', 'BOTH')
    or v_food ->> 'additional_servings' is null
    or v_food ->> 'additional_servings' not in ('AVAILABLE', 'LIMITED', 'UNAVAILABLE')
    or v_food ->> 'meal_timing_mode' is null
    or v_food ->> 'meal_timing_mode' not in ('SAME_DAILY', 'WEEKDAY_WEEKEND', 'CUSTOM') then
    raise exception 'Food configuration is invalid' using errcode = '22023';
  end if;

  v_base_custom := '[]'::jsonb;
  for v_rule in select value from jsonb_array_elements(v_custom)
  loop
    if jsonb_typeof(v_rule) <> 'object' then
      raise exception 'Custom rule data is invalid' using errcode = '22023';
    end if;
    v_rule_title := nullif(btrim(v_rule ->> 'title'), '');
    v_rule_description := nullif(btrim(v_rule ->> 'description'), '');
    if v_rule_title is null or char_length(v_rule_title) > 100
      or v_rule_description is null or char_length(v_rule_description) > 300 then
      raise exception 'Custom rule data is invalid' using errcode = '22023';
    end if;
    v_base_custom := v_base_custom || jsonb_build_array(v_rule_description);
  end loop;
  v_base_data := jsonb_set(p_data, '{rules,custom_rules}', v_base_custom, true);

  v_property_id := public.owner_save_property_draft_v4(
    p_property_id,
    p_draft_request_id,
    v_base_data
  );

  update public.property_food_settings
  set food_type = v_food ->> 'food_type',
      preparation_type = v_food ->> 'preparation_type',
      serving_method = v_food ->> 'serving_method',
      additional_servings = v_food ->> 'additional_servings',
      packed_breakfast = coalesce((v_food ->> 'packed_breakfast')::boolean, false),
      packed_lunch = coalesce((v_food ->> 'packed_lunch')::boolean, false),
      special_dietary_requests = coalesce((v_food ->> 'special_dietary_requests')::boolean, false),
      sunday_food_available = coalesce((v_food ->> 'sunday_food_available')::boolean, false),
      public_holiday_food_available = coalesce((v_food ->> 'public_holiday_food_available')::boolean, false),
      meal_timing_mode = v_food ->> 'meal_timing_mode',
      default_meal_timings = coalesce(v_food -> 'default_meal_timings', '{}'::jsonb)
  where property_id = v_property_id;

  delete from public.property_service_timings where property_id = v_property_id;
  for v_entry in select value from jsonb_array_elements(v_service_timings)
  loop
    if jsonb_typeof(v_entry) <> 'object' then
      raise exception 'Service timing data is invalid' using errcode = '22023';
    end if;
    v_service_code := v_entry ->> 'service_code';
    v_timing_mode := v_entry ->> 'timing_mode';
    v_schedule := coalesce(v_entry -> 'schedule', '{}'::jsonb);
    if v_service_code is null
      or v_timing_mode is null
      or v_service_code not in (
      'PROPERTY_ENTRY', 'MAIN_GATE', 'LATE_NIGHT_ENTRY', 'VISITOR',
      'HOT_WATER', 'WASHING_MACHINE', 'LAUNDRY_COLLECTION',
      'LAUNDRY_DELIVERY', 'SELF_COOKING_KITCHEN', 'HOUSEKEEPING',
      'GYM', 'COMMON_TELEVISION', 'TERRACE_ACCESS', 'QUIET_HOURS',
      'MANAGER_AVAILABILITY', 'EMERGENCY_ASSISTANCE'
    ) or v_timing_mode not in ('AVAILABLE_24_HOURS', 'FIXED_HOURS', 'NOT_APPLICABLE', 'CUSTOM')
      or jsonb_typeof(v_schedule) <> 'object' then
      raise exception 'Service timing data is invalid' using errcode = '22023';
    end if;
    if v_timing_mode = 'FIXED_HOURS' then
      if coalesce(v_entry ->> 'start_time', '') !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'
        or coalesce(v_entry ->> 'end_time', '') !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$' then
        raise exception 'Service timing data is invalid' using errcode = '22023';
      end if;
      v_start := (v_entry ->> 'start_time')::time;
      v_end := (v_entry ->> 'end_time')::time;
    else
      v_start := null;
      v_end := null;
    end if;
    insert into public.property_service_timings(
      property_id, service_code, timing_mode, start_time, end_time, schedule
    ) values (v_property_id, v_service_code, v_timing_mode, v_start, v_end, v_schedule);
  end loop;

  update public.property_rules
  set late_night_entry_policy = nullif(v_rules ->> 'late_night_entry_policy', ''),
      night_shift_accommodation = coalesce((v_rules ->> 'night_shift_accommodation')::boolean, false),
      family_visitors = coalesce((v_rules ->> 'family_visitors')::boolean, false),
      visitor_registration = coalesce((v_rules ->> 'visitor_registration')::boolean, false),
      food_delivery_allowed = coalesce((v_rules ->> 'food_delivery_allowed')::boolean, false),
      personal_refrigerator_allowed = coalesce((v_rules ->> 'personal_refrigerator_allowed')::boolean, false),
      loud_music_allowed = coalesce((v_rules ->> 'loud_music_allowed')::boolean, false),
      room_decorations_allowed = coalesce((v_rules ->> 'room_decorations_allowed')::boolean, false),
      personal_appliances_allowed = coalesce((v_rules ->> 'personal_appliances_allowed')::boolean, false),
      room_sharing_changes_allowed = coalesce((v_rules ->> 'room_sharing_changes_allowed')::boolean, false),
      common_area_cleanliness_policy = nullif(v_rules ->> 'common_area_cleanliness_policy', ''),
      waste_disposal_policy = nullif(v_rules ->> 'waste_disposal_policy', ''),
      minimum_stay = nullif(v_rules ->> 'minimum_stay', '')::integer,
      minimum_stay_unit = nullif(v_rules ->> 'minimum_stay_unit', ''),
      rent_due_day = nullif(v_rules ->> 'rent_due_day', '')::smallint,
      grace_period_days = nullif(v_rules ->> 'grace_period_days', '')::smallint,
      electricity_charges_mode = nullif(v_rules ->> 'electricity_charges_mode', ''),
      water_charges_mode = nullif(v_rules ->> 'water_charges_mode', ''),
      maintenance_charges_mode = nullif(v_rules ->> 'maintenance_charges_mode', ''),
      deposit_refund_period_days = nullif(v_rules ->> 'deposit_refund_period_days', '')::smallint,
      early_checkout_policy = nullif(v_rules ->> 'early_checkout_policy', ''),
      rent_refund_policy = nullif(v_rules ->> 'rent_refund_policy', ''),
      room_transfer_policy = nullif(v_rules ->> 'room_transfer_policy', '')
  where property_id = v_property_id;

  delete from public.property_custom_rules where property_id = v_property_id;
  for v_entry in select value from jsonb_array_elements(v_custom)
  loop
    v_rule_title := btrim(v_entry ->> 'title');
    v_rule_description := btrim(v_entry ->> 'description');
    insert into public.property_custom_rules(
      property_id, title, description, sort_order
    ) values (
      v_property_id,
      v_rule_title,
      v_rule_description,
      (select count(*) from public.property_custom_rules where property_id = v_property_id)
    );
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
            'amenitySettings', public.property_amenity_settings_payload((e.item ->> 'id')::uuid),
            'serviceTimings', public.property_service_timings_payload((e.item ->> 'id')::uuid)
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

revoke all on function public.property_service_timings_payload(uuid) from public, anon, authenticated;
revoke all on function public.property_custom_rules_payload(uuid) from public, anon, authenticated;
revoke all on function public.owner_save_property_draft_v5(uuid,uuid,jsonb) from public, anon;
revoke all on function public.owner_list_properties_v2(integer,integer,uuid) from public, anon, authenticated;

grant execute on function public.owner_save_property_draft_v5(uuid,uuid,jsonb) to authenticated;
grant execute on function public.owner_list_properties_v2(integer,integer,uuid) to authenticated;

notify pgrst, 'reload schema';
commit;
