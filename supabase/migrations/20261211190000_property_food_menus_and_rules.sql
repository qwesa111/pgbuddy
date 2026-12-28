begin;

alter table public.property_food_settings
  add column if not exists eggs_available boolean not null default false,
  add column if not exists jain_available boolean not null default false,
  add column if not exists breakfast_available boolean not null default false,
  add column if not exists lunch_available boolean not null default false,
  add column if not exists evening_snacks_available boolean not null default false,
  add column if not exists dinner_available boolean not null default false,
  add column if not exists food_charge_mode text not null default 'NOT_APPLICABLE',
  add column if not exists menu_configuration_mode text not null default 'NOT_CONFIGURED',
  add column if not exists default_meal_timings jsonb not null default '{}'::jsonb;

alter table public.property_food_settings
  drop constraint if exists food_preferences_require_food,
  drop constraint if exists food_charge_mode_valid,
  drop constraint if exists food_menu_mode_valid,
  add constraint food_preferences_require_food check (
    food_available or not (
      vegetarian_available or non_vegetarian_available or eggs_available or jain_available
      or food_carriage_available or breakfast_available or lunch_available
      or evening_snacks_available or dinner_available
    )
  ),
  add constraint food_charge_mode_valid check (
    food_charge_mode in ('INCLUDED', 'SEPARATE', 'NOT_APPLICABLE')
  ),
  add constraint food_menu_mode_valid check (
    menu_configuration_mode in ('NOT_CONFIGURED', 'SAME_DAILY', 'WEEKDAY_WEEKEND', 'CUSTOM_SEVEN_DAY')
  ),
  add constraint food_default_timings_object check (
    jsonb_typeof(default_meal_timings) = 'object'
  );

create table if not exists public.property_food_menus (
  id bigint generated always as identity primary key,
  property_id uuid not null references public.properties(id) on delete cascade,
  day_of_week smallint not null check (day_of_week between 1 and 7),
  meal_type text not null check (meal_type in ('BREAKFAST', 'LUNCH', 'SNACKS', 'DINNER')),
  is_available boolean not null default false,
  dishes text[] not null default array[]::text[],
  description text,
  dietary_type text not null default 'NOT_SPECIFIED'
    check (dietary_type in ('VEGETARIAN', 'NON_VEGETARIAN', 'EGG', 'JAIN', 'MIXED', 'NOT_SPECIFIED')),
  start_time time,
  end_time time,
  is_special boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint property_food_menu_unique_meal unique (property_id, day_of_week, meal_type),
  constraint property_food_menu_dish_count check (cardinality(dishes) <= 12),
  constraint property_food_menu_description_length check (description is null or char_length(description) <= 500),
  constraint property_food_menu_time_pair check (
    (start_time is null and end_time is null)
    or (start_time is not null and end_time is not null and start_time < end_time)
  ),
  constraint property_food_menu_unavailable_empty check (is_available or cardinality(dishes) = 0)
);

create table if not exists public.property_rules (
  property_id uuid primary key references public.properties(id) on delete cascade,
  full_day_access boolean not null default false,
  entry_time time,
  exit_time time,
  visitor_policy text not null default 'NOT_ALLOWED'
    check (visitor_policy in ('NOT_ALLOWED', 'COMMON_AREAS_ONLY', 'ALLOWED_WITH_HOURS', 'ALLOWED')),
  overnight_guest_policy text not null default 'NOT_ALLOWED'
    check (overnight_guest_policy in ('NOT_ALLOWED', 'PRIOR_APPROVAL', 'ALLOWED')),
  outside_food_policy text not null default 'ALLOWED'
    check (outside_food_policy in ('ALLOWED', 'NOT_ALLOWED', 'COMMON_AREAS_ONLY')),
  in_room_cooking_allowed boolean not null default false,
  smoking_allowed boolean not null default false,
  alcohol_allowed boolean not null default false,
  pets_allowed boolean not null default false,
  quiet_hours_start time,
  quiet_hours_end time,
  notice_period_days smallint not null default 30 check (notice_period_days between 0 and 180),
  custom_rules jsonb not null default '[]'::jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint property_rules_entry_exit_pair check (
    (full_day_access and entry_time is null and exit_time is null)
    or (not full_day_access and entry_time is not null and exit_time is not null)
  ),
  constraint property_rules_quiet_hours_pair check (
    (quiet_hours_start is null and quiet_hours_end is null)
    or (quiet_hours_start is not null and quiet_hours_end is not null and quiet_hours_start <> quiet_hours_end)
  ),
  constraint property_rules_custom_array check (jsonb_typeof(custom_rules) = 'array')
);

alter table public.property_food_menus enable row level security;
alter table public.property_rules enable row level security;
revoke all on table public.property_food_menus, public.property_rules
  from public, anon, authenticated;
grant all on table public.property_food_menus, public.property_rules to service_role;
grant usage, select on sequence public.property_food_menus_id_seq to service_role;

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
  end if;
  return new;
end;
$$;

create or replace function public.clear_unavailable_property_food_menu()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
begin
  if not new.food_available then
    delete from public.property_food_menus where property_id = new.property_id;
  end if;
  return new;
end;
$$;

drop trigger if exists property_food_settings_normalize on public.property_food_settings;
create trigger property_food_settings_normalize
before insert or update on public.property_food_settings
for each row execute function public.normalize_property_food_settings();

drop trigger if exists property_food_settings_clear_menu on public.property_food_settings;
create trigger property_food_settings_clear_menu
after insert or update on public.property_food_settings
for each row execute function public.clear_unavailable_property_food_menu();

revoke all on function public.normalize_property_food_settings() from public, anon, authenticated;
revoke all on function public.clear_unavailable_property_food_menu() from public, anon, authenticated;

insert into public.amenities_master (amenity_code, amenity_name, category, icon_name, display_order)
values
  ('COMMON_LOUNGE', 'Common lounge', 'GENERAL', 'sofa', 90),
  ('REFRIGERATOR', 'Refrigerator', 'GENERAL', 'refrigerator', 100),
  ('GYM', 'Gym', 'GENERAL', 'dumbbell', 110),
  ('STUDY_AREA', 'Study area', 'GENERAL', 'book-open', 120),
  ('AIR_CONDITIONING', 'Air conditioning', 'GENERAL', 'snowflake', 130),
  ('FAN', 'Fan', 'GENERAL', 'fan', 140),
  ('BED_MATTRESS', 'Bed and mattress', 'GENERAL', 'bed-double', 150),
  ('CUPBOARD', 'Cupboard', 'GENERAL', 'archive', 160),
  ('ATTACHED_BATHROOM', 'Attached bathroom', 'GENERAL', 'bath', 170),
  ('STUDY_TABLE', 'Study table', 'GENERAL', 'table', 180),
  ('BALCONY', 'Balcony', 'GENERAL', 'building', 190),
  ('FIRST_AID', 'First aid', 'SAFETY', 'briefcase-medical', 210),
  ('EMERGENCY_EXIT', 'Emergency exit', 'SAFETY', 'door-open', 220)
on conflict do nothing;

update public.amenities_master
set is_active = true
where amenity_code in (
  'WIFI', 'POWER_BACKUP', 'LIFT', 'WASHING_MACHINE', 'DRINKING_WATER',
  'PARKING', 'HOUSEKEEPING', 'COMMON_LOUNGE', 'REFRIGERATOR', 'GYM',
  'STUDY_AREA', 'AIR_CONDITIONING', 'FAN', 'BED_MATTRESS', 'CUPBOARD',
  'ATTACHED_BATHROOM', 'HOT_WATER', 'STUDY_TABLE', 'BALCONY', 'CCTV_COMMON',
  'SECURITY_GUARD', 'FIRE_SAFETY', 'CONTROLLED_ENTRY', 'FIRST_AID', 'EMERGENCY_EXIT'
);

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
      'menuConfigurationMode', coalesce(f.menu_configuration_mode, 'NOT_CONFIGURED'),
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
      'customRules', r.custom_rules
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

create or replace function public.owner_save_property_draft_v2(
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
  v_menu jsonb := coalesce(p_data -> 'food_menu', '[]'::jsonb);
  v_rules jsonb := coalesce(p_data -> 'rules', '{}'::jsonb);
  v_food_available boolean := false;
  v_menu_mode text := coalesce(v_food ->> 'menu_configuration_mode', 'NOT_CONFIGURED');
  v_food_charge_mode text := coalesce(v_food ->> 'food_charge_mode', 'NOT_APPLICABLE');
  v_timings jsonb := coalesce(v_food -> 'default_meal_timings', '{}'::jsonb);
  v_entry jsonb;
  v_dish jsonb;
  v_dishes jsonb;
  v_dishes_array text[];
  v_seen text[] := array[]::text[];
  v_key text;
  v_day smallint;
  v_meal text;
  v_diet text;
  v_description text;
  v_start time;
  v_end time;
  v_dish_count integer;
  v_rules_custom jsonb := coalesce(v_rules -> 'custom_rules', '[]'::jsonb);
  v_rule jsonb;
  v_entry_time time;
  v_exit_time time;
  v_quiet_start time;
  v_quiet_end time;
  v_full_day boolean := false;
  v_notice integer := 30;
  v_rule_boolean text;
  v_timing jsonb;
  v_timing_key text;
  v_baseline jsonb;
  v_other jsonb;
  v_weekday smallint;
begin
  if p_data is null or jsonb_typeof(p_data) <> 'object'
    or jsonb_typeof(v_food) <> 'object'
    or jsonb_typeof(v_menu) <> 'array'
    or jsonb_typeof(v_rules) <> 'object'
    or jsonb_typeof(v_timings) <> 'object'
    or jsonb_typeof(v_rules_custom) <> 'array' then
    raise exception 'Property food, menu, or rules data is invalid' using errcode = '22023';
  end if;

  foreach v_rule_boolean in array array[
    'food_available', 'vegetarian_available', 'non_vegetarian_available',
    'eggs_available', 'jain_available', 'breakfast_available',
    'lunch_available', 'evening_snacks_available', 'dinner_available',
    'food_carriage_available', 'self_cooking_available'
  ] loop
    if v_food ? v_rule_boolean and coalesce(jsonb_typeof(v_food -> v_rule_boolean), '') <> 'boolean' then
      raise exception 'Food settings must use boolean values' using errcode = '22023';
    end if;
  end loop;
  v_food_available := coalesce((v_food ->> 'food_available')::boolean, false);

  if v_menu_mode not in ('NOT_CONFIGURED', 'SAME_DAILY', 'WEEKDAY_WEEKEND', 'CUSTOM_SEVEN_DAY')
    or v_food_charge_mode not in ('INCLUDED', 'SEPARATE', 'NOT_APPLICABLE') then
    raise exception 'Food menu mode or charge mode is invalid' using errcode = '22023';
  end if;
  if not v_food_available and (
    coalesce((v_food ->> 'vegetarian_available')::boolean, false)
    or coalesce((v_food ->> 'non_vegetarian_available')::boolean, false)
    or coalesce((v_food ->> 'eggs_available')::boolean, false)
    or coalesce((v_food ->> 'jain_available')::boolean, false)
    or coalesce((v_food ->> 'breakfast_available')::boolean, false)
    or coalesce((v_food ->> 'lunch_available')::boolean, false)
    or coalesce((v_food ->> 'evening_snacks_available')::boolean, false)
    or coalesce((v_food ->> 'dinner_available')::boolean, false)
    or coalesce((v_food ->> 'food_carriage_available')::boolean, false)
    or v_food_charge_mode <> 'NOT_APPLICABLE'
    or v_menu_mode <> 'NOT_CONFIGURED'
    or jsonb_array_length(v_menu) > 0
  ) then
    raise exception 'Food options require food availability to be enabled' using errcode = '22023';
  end if;
  if v_menu_mode = 'NOT_CONFIGURED' and jsonb_array_length(v_menu) <> 0 then
    raise exception 'An unconfigured menu cannot contain meal entries' using errcode = '22023';
  end if;
  if v_menu_mode <> 'NOT_CONFIGURED' and jsonb_array_length(v_menu) <> 28 then
    raise exception 'A configured weekly menu must include four meal slots for each day' using errcode = '22023';
  end if;
  if v_food_available and v_menu_mode = 'NOT_CONFIGURED' and jsonb_array_length(v_menu) <> 0 then
    raise exception 'Menu entries must be saved with a configured weekly mode' using errcode = '22023';
  end if;

  for v_timing_key, v_timing in
    select key, value from jsonb_each(v_timings)
  loop
    if v_timing_key not in ('BREAKFAST', 'LUNCH', 'SNACKS', 'DINNER')
      or jsonb_typeof(v_timing) <> 'object'
      or coalesce(v_timing ->> 'start', '') !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'
      or coalesce(v_timing ->> 'end', '') !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'
      or (v_timing ->> 'start')::time >= (v_timing ->> 'end')::time then
      raise exception 'Default meal timing is invalid' using errcode = '22023';
    end if;
  end loop;

  foreach v_rule_boolean in array array[
    'full_day_access', 'in_room_cooking_allowed', 'smoking_allowed',
    'alcohol_allowed', 'pets_allowed'
  ] loop
    if v_rules ? v_rule_boolean and coalesce(jsonb_typeof(v_rules -> v_rule_boolean), '') <> 'boolean' then
      raise exception 'Property rules must use boolean values' using errcode = '22023';
    end if;
  end loop;
  v_full_day := coalesce((v_rules ->> 'full_day_access')::boolean, false);
  if coalesce(v_rules ->> 'notice_period_days', '30') ~ '^[0-9]{1,3}$' then
    v_notice := (v_rules ->> 'notice_period_days')::integer;
  end if;
  if v_rules ->> 'visitor_policy' not in ('NOT_ALLOWED', 'COMMON_AREAS_ONLY', 'ALLOWED_WITH_HOURS', 'ALLOWED')
    or v_rules ->> 'overnight_guest_policy' not in ('NOT_ALLOWED', 'PRIOR_APPROVAL', 'ALLOWED')
    or v_rules ->> 'outside_food_policy' not in ('ALLOWED', 'NOT_ALLOWED', 'COMMON_AREAS_ONLY')
    or coalesce(v_rules ->> 'notice_period_days', '30') !~ '^[0-9]{1,3}$'
    or v_notice not between 0 and 180 then
    raise exception 'Property rules contain an unsupported value' using errcode = '22023';
  end if;
  if not v_full_day then
    if coalesce(v_rules ->> 'entry_time', '') !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'
      or coalesce(v_rules ->> 'exit_time', '') !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$' then
      raise exception 'Entry and exit times are required unless 24-hour access is enabled' using errcode = '22023';
    end if;
    v_entry_time := (v_rules ->> 'entry_time')::time;
    v_exit_time := (v_rules ->> 'exit_time')::time;
  else
    v_entry_time := null;
    v_exit_time := null;
  end if;
  if nullif(v_rules ->> 'quiet_hours_start', '') is null
    and nullif(v_rules ->> 'quiet_hours_end', '') is null then
    v_quiet_start := null;
    v_quiet_end := null;
  else
    if coalesce(v_rules ->> 'quiet_hours_start', '') !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'
      or coalesce(v_rules ->> 'quiet_hours_end', '') !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'
      or (v_rules ->> 'quiet_hours_start')::time = (v_rules ->> 'quiet_hours_end')::time then
      raise exception 'Quiet hours must have a valid start and end time' using errcode = '22023';
    end if;
    v_quiet_start := (v_rules ->> 'quiet_hours_start')::time;
    v_quiet_end := (v_rules ->> 'quiet_hours_end')::time;
  end if;
  if jsonb_array_length(v_rules_custom) > 20 then
    raise exception 'No more than twenty custom rules may be saved' using errcode = '22023';
  end if;
  for v_rule in select value from jsonb_array_elements(v_rules_custom)
  loop
    if jsonb_typeof(v_rule) <> 'string'
      or char_length(btrim(v_rule #>> '{}')) not between 1 and 300 then
      raise exception 'Each custom rule must contain 1 to 300 characters' using errcode = '22023';
    end if;
  end loop;

  for v_entry in select value from jsonb_array_elements(v_menu)
  loop
    if jsonb_typeof(v_entry) <> 'object'
      or coalesce(v_entry ->> 'day_of_week', '') !~ '^[1-7]$'
      or v_entry ->> 'meal_type' not in ('BREAKFAST', 'LUNCH', 'SNACKS', 'DINNER')
      or coalesce(jsonb_typeof(v_entry -> 'is_available'), '') <> 'boolean'
      or (v_entry ? 'is_special' and coalesce(jsonb_typeof(v_entry -> 'is_special'), '') <> 'boolean')
      or jsonb_typeof(coalesce(v_entry -> 'dishes', '[]'::jsonb)) <> 'array'
      or coalesce(v_entry ->> 'dietary_type', 'NOT_SPECIFIED') not in (
        'VEGETARIAN', 'NON_VEGETARIAN', 'EGG', 'JAIN', 'MIXED', 'NOT_SPECIFIED'
      ) then
      raise exception 'Weekly menu entry is invalid' using errcode = '22023';
    end if;
    v_day := (v_entry ->> 'day_of_week')::smallint;
    v_meal := v_entry ->> 'meal_type';
    v_key := v_day::text || ':' || v_meal;
    if v_key = any(v_seen) then
      raise exception 'Weekly menu contains a duplicate day and meal' using errcode = '22023';
    end if;
    v_seen := array_append(v_seen, v_key);
    v_dishes := coalesce(v_entry -> 'dishes', '[]'::jsonb);
    select count(*) into v_dish_count from jsonb_array_elements(v_dishes);
    if v_dish_count > 12
      or jsonb_typeof(v_entry -> 'description') not in ('null', 'string')
      or char_length(coalesce(v_entry ->> 'description', '')) > 500 then
      raise exception 'Weekly meal content exceeds its limit' using errcode = '22023';
    end if;
    for v_dish in select value from jsonb_array_elements(v_dishes)
    loop
      if jsonb_typeof(v_dish) <> 'string'
        or char_length(btrim(v_dish #>> '{}')) not between 1 and 80 then
        raise exception 'Each dish name must contain 1 to 80 characters' using errcode = '22023';
      end if;
    end loop;
    if not (v_entry ->> 'is_available')::boolean and v_dish_count > 0 then
      raise exception 'Unavailable meals cannot contain dishes' using errcode = '22023';
    end if;
    if nullif(v_entry ->> 'start_time', '') is null
      and nullif(v_entry ->> 'end_time', '') is null then
      v_start := null;
      v_end := null;
    else
      if coalesce(v_entry ->> 'start_time', '') !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'
        or coalesce(v_entry ->> 'end_time', '') !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'
        or (v_entry ->> 'start_time')::time >= (v_entry ->> 'end_time')::time then
        raise exception 'Meal timing must have a valid start and end time' using errcode = '22023';
      end if;
      v_start := (v_entry ->> 'start_time')::time;
      v_end := (v_entry ->> 'end_time')::time;
    end if;
  end loop;
  if v_menu_mode <> 'NOT_CONFIGURED' and cardinality(v_seen) <> 28 then
    raise exception 'Weekly menu must contain each of the four meal slots once per day' using errcode = '22023';
  end if;
  if v_menu_mode = 'SAME_DAILY' then
    foreach v_meal in array array['BREAKFAST', 'LUNCH', 'SNACKS', 'DINNER']
    loop
      select value - 'day_of_week' into v_baseline
      from jsonb_array_elements(v_menu)
      where value ->> 'day_of_week' = '1' and value ->> 'meal_type' = v_meal;
      for v_day in 2..7 loop
        select value - 'day_of_week' into v_other
        from jsonb_array_elements(v_menu)
        where value ->> 'day_of_week' = v_day::text and value ->> 'meal_type' = v_meal;
        if v_other is distinct from v_baseline then
          raise exception 'Same daily menu mode requires identical meals every day' using errcode = '22023';
        end if;
      end loop;
    end loop;
  elsif v_menu_mode = 'WEEKDAY_WEEKEND' then
    foreach v_meal in array array['BREAKFAST', 'LUNCH', 'SNACKS', 'DINNER']
    loop
      select value - 'day_of_week' into v_baseline
      from jsonb_array_elements(v_menu)
      where value ->> 'day_of_week' = '1' and value ->> 'meal_type' = v_meal;
      for v_weekday in 2..5 loop
        select value - 'day_of_week' into v_other
        from jsonb_array_elements(v_menu)
        where value ->> 'day_of_week' = v_weekday::text and value ->> 'meal_type' = v_meal;
        if v_other is distinct from v_baseline then
          raise exception 'Weekday menu mode requires matching weekday meals' using errcode = '22023';
        end if;
      end loop;
      select value - 'day_of_week' into v_baseline
      from jsonb_array_elements(v_menu)
      where value ->> 'day_of_week' = '6' and value ->> 'meal_type' = v_meal;
      select value - 'day_of_week' into v_other
      from jsonb_array_elements(v_menu)
      where value ->> 'day_of_week' = '7' and value ->> 'meal_type' = v_meal;
      if v_other is distinct from v_baseline then
        raise exception 'Weekend menu mode requires matching weekend meals' using errcode = '22023';
      end if;
    end loop;
  end if;

  v_property_id := public.owner_save_property_draft(p_property_id, p_draft_request_id, p_data);

  insert into public.property_food_settings (
    property_id, eggs_available, jain_available, breakfast_available,
    lunch_available, evening_snacks_available, dinner_available,
    food_charge_mode, menu_configuration_mode, default_meal_timings
  ) values (
    v_property_id,
    coalesce((v_food ->> 'eggs_available')::boolean, false),
    coalesce((v_food ->> 'jain_available')::boolean, false),
    coalesce((v_food ->> 'breakfast_available')::boolean, false),
    coalesce((v_food ->> 'lunch_available')::boolean, false),
    coalesce((v_food ->> 'evening_snacks_available')::boolean, false),
    coalesce((v_food ->> 'dinner_available')::boolean, false),
    v_food_charge_mode, v_menu_mode, v_timings
  )
  on conflict (property_id) do update set
    eggs_available = excluded.eggs_available,
    jain_available = excluded.jain_available,
    breakfast_available = excluded.breakfast_available,
    lunch_available = excluded.lunch_available,
    evening_snacks_available = excluded.evening_snacks_available,
    dinner_available = excluded.dinner_available,
    food_charge_mode = excluded.food_charge_mode,
    menu_configuration_mode = excluded.menu_configuration_mode,
    default_meal_timings = excluded.default_meal_timings,
    updated_at = now();

  delete from public.property_food_menus where property_id = v_property_id;
  if v_food_available and v_menu_mode <> 'NOT_CONFIGURED' then
    for v_entry in select value from jsonb_array_elements(v_menu)
    loop
      v_dishes := coalesce(v_entry -> 'dishes', '[]'::jsonb);
      select coalesce(array_agg(btrim(value)), array[]::text[])
        into v_dishes_array
      from jsonb_array_elements_text(v_dishes) as dishes(value);
      v_description := nullif(btrim(v_entry ->> 'description'), '');
      v_diet := coalesce(v_entry ->> 'dietary_type', 'NOT_SPECIFIED');
      v_start := nullif(v_entry ->> 'start_time', '')::time;
      v_end := nullif(v_entry ->> 'end_time', '')::time;
      insert into public.property_food_menus (
        property_id, day_of_week, meal_type, is_available, dishes, description,
        dietary_type, start_time, end_time, is_special
      ) values (
        v_property_id, (v_entry ->> 'day_of_week')::smallint,
        v_entry ->> 'meal_type', (v_entry ->> 'is_available')::boolean,
        v_dishes_array, v_description, v_diet, v_start, v_end,
        coalesce((v_entry ->> 'is_special')::boolean, false)
      );
    end loop;
  end if;

  insert into public.property_rules (
    property_id, full_day_access, entry_time, exit_time, visitor_policy,
    overnight_guest_policy, outside_food_policy, in_room_cooking_allowed,
    smoking_allowed, alcohol_allowed, pets_allowed, quiet_hours_start,
    quiet_hours_end, notice_period_days, custom_rules
  ) values (
    v_property_id, v_full_day, v_entry_time, v_exit_time,
    coalesce(v_rules ->> 'visitor_policy', 'NOT_ALLOWED'),
    coalesce(v_rules ->> 'overnight_guest_policy', 'NOT_ALLOWED'),
    coalesce(v_rules ->> 'outside_food_policy', 'ALLOWED'),
    coalesce((v_rules ->> 'in_room_cooking_allowed')::boolean, false),
    coalesce((v_rules ->> 'smoking_allowed')::boolean, false),
    coalesce((v_rules ->> 'alcohol_allowed')::boolean, false),
    coalesce((v_rules ->> 'pets_allowed')::boolean, false),
    v_quiet_start, v_quiet_end, v_notice, v_rules_custom
  )
  on conflict (property_id) do update set
    full_day_access = excluded.full_day_access,
    entry_time = excluded.entry_time,
    exit_time = excluded.exit_time,
    visitor_policy = excluded.visitor_policy,
    overnight_guest_policy = excluded.overnight_guest_policy,
    outside_food_policy = excluded.outside_food_policy,
    in_room_cooking_allowed = excluded.in_room_cooking_allowed,
    smoking_allowed = excluded.smoking_allowed,
    alcohol_allowed = excluded.alcohol_allowed,
    pets_allowed = excluded.pets_allowed,
    quiet_hours_start = excluded.quiet_hours_start,
    quiet_hours_end = excluded.quiet_hours_end,
    notice_period_days = excluded.notice_period_days,
    custom_rules = excluded.custom_rules,
    updated_at = now();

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
        e.item || public.property_food_payload((e.item ->> 'id')::uuid)
          || jsonb_build_object('rules', public.property_rules_payload((e.item ->> 'id')::uuid))
        order by e.ordinality
      )
      from jsonb_array_elements(coalesce(v_result -> 'items', '[]'::jsonb))
        with ordinality as e(item, ordinality)
    ), '[]'::jsonb),
    'totalCount', coalesce(v_result -> 'totalCount', '0'::jsonb)
  );
end;
$$;

create or replace function public.owner_list_property_summaries(
  p_limit integer default 20,
  p_offset integer default 0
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
  if v_user_id is null or not exists (
    select 1 from public.user_roles r
    join public.profiles p on p.id = r.user_id
    where r.user_id = v_user_id and r.role = 'OWNER'
      and p.registration_status = 'COMPLETED' and p.account_status = 'ACTIVE'
  ) then
    raise exception 'Active Owner account required' using errcode = '42501';
  end if;
  if p_limit not between 1 and 50 or p_offset < 0 then
    raise exception 'Invalid pagination' using errcode = '22023';
  end if;
  select jsonb_build_object(
    'items', coalesce(jsonb_agg(q.item order by q.created_at desc), '[]'::jsonb),
    'totalCount', (
      select count(*) from public.properties p
      where p.owner_id = v_user_id and p.deleted_at is null
    )
  ) into v_result
  from (
    select p.created_at, jsonb_build_object(
      'id', p.id, 'propertyCode', p.property_code, 'propertyName', p.property_name,
      'propertyCategory', p.property_category, 'approvalStatus', p.approval_status,
      'listingStatus', p.listing_status, 'publicationStatus', p.publication_status,
      'submittedAt', p.submitted_at, 'submissionVersion', p.current_submission_version,
      'createdAt', p.created_at,
      'location', (
        select jsonb_build_object(
          'state', l.state, 'city', l.city, 'locality', l.locality,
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
      'amenities', '[]'::jsonb,
      'food', null,
      'foodMenu', '[]'::jsonb,
      'rules', null,
      'reviewHistory', '[]'::jsonb
    ) as item
    from public.properties p
    where p.owner_id = v_user_id and p.deleted_at is null
    order by p.created_at desc
    limit p_limit offset p_offset
  ) q;
  return coalesce(v_result, jsonb_build_object('items', '[]'::jsonb, 'totalCount', 0));
end;
$$;

create or replace function public.admin_list_properties_v2(
  p_limit integer default 20,
  p_offset integer default 0,
  p_search text default null,
  p_status text default null,
  p_city text default null,
  p_category text default null,
  p_submitted_after timestamptz default null,
  p_submitted_before timestamptz default null,
  p_location_status text default null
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
  v_result := public.admin_list_properties(
    p_limit, p_offset, p_search, p_status, p_city, p_category,
    p_submitted_after, p_submitted_before, p_location_status
  );
  return jsonb_build_object(
    'items', coalesce((
      select jsonb_agg(
        e.item || public.property_food_payload((e.item ->> 'id')::uuid)
          || jsonb_build_object('rules', public.property_rules_payload((e.item ->> 'id')::uuid))
        order by e.ordinality
      )
      from jsonb_array_elements(coalesce(v_result -> 'items', '[]'::jsonb))
        with ordinality as e(item, ordinality)
    ), '[]'::jsonb),
    'totalCount', coalesce(v_result -> 'totalCount', '0'::jsonb)
  );
end;
$$;

create or replace function public.admin_list_property_summaries(
  p_limit integer default 20,
  p_offset integer default 0,
  p_search text default null,
  p_status text default null,
  p_city text default null,
  p_category text default null,
  p_submitted_after timestamptz default null,
  p_submitted_before timestamptz default null,
  p_location_status text default null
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
      select 1 from public.user_roles r join public.profiles p on p.id = r.user_id
      where r.user_id = v_user_id and r.role = 'SUPER_ADMIN'
        and p.registration_status = 'COMPLETED' and p.account_status = 'ACTIVE'
    ) then
    raise exception 'Active AAL2 Super Admin required' using errcode = '42501';
  end if;
  if p_limit not between 1 and 100 or p_offset < 0 then
    raise exception 'Invalid pagination' using errcode = '22023';
  end if;
  select jsonb_build_object(
    'items', coalesce(jsonb_agg(q.item order by q.submitted_at desc nulls last), '[]'::jsonb),
    'totalCount', (
      select count(*)
      from public.properties p
      left join public.property_locations l on l.property_id = p.id
      join public.profiles owner_profile on owner_profile.id = p.owner_id
      where p.deleted_at is null
        and (p_status is null or p.approval_status = p_status)
        and (p_city is null or l.city = p_city)
        and (p_category is null or p.property_category = p_category)
        and (p_location_status is null or l.verification_status = p_location_status)
        and (p_submitted_after is null or p.submitted_at >= p_submitted_after)
        and (p_submitted_before is null or p.submitted_at < p_submitted_before)
        and (p_search is null or concat_ws(' ', p.property_code, p.property_name, l.city, l.locality, owner_profile.full_name)
          ilike '%' || left(p_search, 100) || '%')
    )
  ) into v_result
  from (
    select p.submitted_at, jsonb_build_object(
      'id', p.id, 'propertyCode', p.property_code, 'propertyName', p.property_name,
      'propertyCategory', p.property_category, 'contactPersonName', p.contact_person_name,
      'primaryMobile', p.primary_mobile, 'approvalStatus', p.approval_status,
      'listingStatus', p.listing_status, 'publicationStatus', p.publication_status,
      'submittedAt', p.submitted_at, 'submissionVersion', p.current_submission_version,
      'ownerName', owner_profile.full_name, 'ownerMobile', owner_profile.mobile_number,
      'ownerEmail', owner_auth.email,
      'location', (
        select jsonb_build_object(
          'city', l.city, 'locality', l.locality,
          'verificationStatus', l.verification_status
        ) from public.property_locations l where l.property_id = p.id
      ),
      'photoCount', (
        select count(*) from public.property_photos ph
        where ph.property_id = p.id and ph.upload_status = 'VERIFIED'
      ),
      'photos', '[]'::jsonb,
      'amenities', '[]'::jsonb,
      'food', null,
      'foodMenu', '[]'::jsonb,
      'rules', null,
      'reviewHistory', '[]'::jsonb,
      'statusHistory', '[]'::jsonb
    ) as item
    from public.properties p
    join public.profiles owner_profile on owner_profile.id = p.owner_id
    join auth.users owner_auth on owner_auth.id = p.owner_id
    left join public.property_locations l on l.property_id = p.id
    where p.deleted_at is null
      and (p_status is null or p.approval_status = p_status)
      and (p_city is null or l.city = p_city)
      and (p_category is null or p.property_category = p_category)
      and (p_location_status is null or l.verification_status = p_location_status)
      and (p_submitted_after is null or p.submitted_at >= p_submitted_after)
      and (p_submitted_before is null or p.submitted_at < p_submitted_before)
      and (p_search is null or concat_ws(' ', p.property_code, p.property_name, l.city, l.locality, owner_profile.full_name)
        ilike '%' || left(p_search, 100) || '%')
    order by p.submitted_at desc nulls last
    limit p_limit offset p_offset
  ) q;
  return coalesce(v_result, jsonb_build_object('items', '[]'::jsonb, 'totalCount', 0));
end;
$$;

create or replace function public.admin_get_property_details(p_property_id uuid)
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
      select 1 from public.user_roles r join public.profiles p on p.id = r.user_id
      where r.user_id = v_user_id and r.role = 'SUPER_ADMIN'
        and p.registration_status = 'COMPLETED' and p.account_status = 'ACTIVE'
    ) then
    raise exception 'Active AAL2 Super Admin required' using errcode = '42501';
  end if;
  select jsonb_build_object(
    'id', p.id, 'propertyCode', p.property_code, 'propertyName', p.property_name,
    'propertyCategory', p.property_category, 'contactPersonName', p.contact_person_name,
    'primaryMobile', p.primary_mobile, 'alternateMobile', p.alternate_mobile,
    'description', p.description, 'approvalStatus', p.approval_status,
    'listingStatus', p.listing_status, 'publicationStatus', p.publication_status,
    'submittedAt', p.submitted_at, 'approvedAt', p.approved_at,
    'submissionVersion', p.current_submission_version,
    'ownerName', owner_profile.full_name, 'ownerMobile', owner_profile.mobile_number,
    'ownerEmail', owner_auth.email,
    'location', (
      select jsonb_build_object(
        'country', l.country, 'state', l.state, 'city', l.city, 'locality', l.locality,
        'completeAddress', l.complete_address, 'pinCode', l.pin_code,
        'landmark', l.landmark, 'latitude', l.latitude, 'longitude', l.longitude,
        'gpsAccuracyMeters', l.gps_accuracy_meters, 'locationSource', l.location_source,
        'locationCapturedAt', l.location_captured_at,
        'verificationStatus', l.verification_status
      ) from public.property_locations l where l.property_id = p.id
    ),
    'photoCount', (
      select count(*) from public.property_photos ph
      where ph.property_id = p.id and ph.upload_status = 'VERIFIED'
    ),
    'photos', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', ph.id, 'objectKey', ph.object_key, 'publicObjectKey', ph.public_object_key,
        'mediaUrl', ph.media_url, 'contentType', ph.content_type,
        'fileSizeBytes', ph.file_size_bytes, 'imageWidth', ph.image_width,
        'imageHeight', ph.image_height, 'sortOrder', ph.sort_order,
        'isCover', ph.is_cover, 'uploadStatus', ph.upload_status
      ) order by ph.sort_order, ph.created_at)
      from public.property_photos ph
      where ph.property_id = p.id and ph.upload_status <> 'DELETED'
    ), '[]'::jsonb),
    'amenities', (
      select coalesce(jsonb_agg(jsonb_build_object(
        'code', am.amenity_code, 'name', am.amenity_name
      ) order by am.display_order), '[]'::jsonb)
      from public.property_amenities pa
      join public.amenities_master am on am.id = pa.amenity_id
      where pa.property_id = p.id
    ),
    'reviewHistory', (
      select coalesce(jsonb_agg(jsonb_build_object(
        'id', vr.id, 'submissionVersion', vr.submission_version,
        'reviewStatus', vr.review_status, 'submittedAt', vr.submitted_at,
        'reviewedAt', vr.reviewed_at, 'reviewedBy', vr.reviewed_by,
        'reviewReason', vr.review_reason, 'correctionNotes', vr.correction_notes,
        'snapshot', vr.submission_snapshot
      ) order by vr.submission_version desc), '[]'::jsonb)
      from public.property_verification_requests vr where vr.property_id = p.id
    ),
    'statusHistory', (
      select coalesce(jsonb_agg(jsonb_build_object(
        'actionType', h.action_type, 'previousStatus', h.previous_status,
        'newStatus', h.new_status, 'reason', h.reason,
        'actorUserId', h.actor_user_id, 'createdAt', h.created_at
      ) order by h.created_at desc), '[]'::jsonb)
      from public.property_status_history h where h.property_id = p.id
    )
  ) into v_result
  from public.properties p
  join public.profiles owner_profile on owner_profile.id = p.owner_id
  join auth.users owner_auth on owner_auth.id = p.owner_id
  where p.id = p_property_id and p.deleted_at is null;
  if v_result is null then return null; end if;
  return v_result || public.property_food_payload(p_property_id)
    || jsonb_build_object('rules', public.property_rules_payload(p_property_id));
end;
$$;

create or replace function public.admin_get_property_filter_facets()
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_user_id uuid := auth.uid();
begin
  if v_user_id is null or coalesce(auth.jwt() ->> 'aal', '') <> 'aal2'
    or not exists (
      select 1 from public.user_roles r join public.profiles p on p.id = r.user_id
      where r.user_id = v_user_id and r.role = 'SUPER_ADMIN'
        and p.registration_status = 'COMPLETED' and p.account_status = 'ACTIVE'
    ) then
    raise exception 'Active AAL2 Super Admin required' using errcode = '42501';
  end if;
  return jsonb_build_object(
    'cities', coalesce((
      select jsonb_agg(f.city order by f.city)
      from (
        select distinct l.city as city
        from public.properties p
        join public.property_locations l on l.property_id = p.id
        where p.deleted_at is null and l.city is not null
      ) f
    ), '[]'::jsonb)
  );
end;
$$;

create or replace function public.submit_property_for_approval_v2(
  p_property_id uuid,
  p_owner_declaration boolean
)
returns integer
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_version integer;
begin
  v_version := public.submit_property_for_approval(p_property_id, p_owner_declaration);
  update public.property_verification_requests vr
  set submission_snapshot = vr.submission_snapshot
    || public.property_food_payload(p_property_id)
    || jsonb_build_object('rules', public.property_rules_payload(p_property_id))
  where vr.property_id = p_property_id
    and vr.submission_version = v_version
    and vr.submitted_by = auth.uid();
  if not found then
    raise exception 'Property submission snapshot could not be completed' using errcode = '40001';
  end if;
  return v_version;
end;
$$;

create or replace function public.get_public_property_detail_v2(p_property_id uuid)
returns jsonb
language plpgsql
security definer
stable
set search_path = pg_catalog, public
as $$
declare
  v_result jsonb;
begin
  v_result := public.get_public_property_detail(p_property_id);
  if v_result is null then return null; end if;
  return v_result || public.property_food_payload(p_property_id)
    || jsonb_build_object(
      'rules', public.property_rules_payload(p_property_id),
      'photos', coalesce((
        select jsonb_agg(jsonb_build_object(
          'id', ph.id, 'mediaUrl', ph.media_url,
          'sortOrder', ph.sort_order, 'isCover', ph.is_cover
        ) order by ph.sort_order, ph.id)
        from public.property_photos ph
        where ph.property_id = p_property_id
          and ph.upload_status = 'VERIFIED'
          and ph.media_url is not null
          and ph.public_object_key = ph.object_key
      ), '[]'::jsonb)
    );
end;
$$;

create or replace function public.get_public_property_listings_v2(
    p_limit integer default 24,
    p_offset integer default 0,
    p_search text default null,
    p_city text default null,
    p_locality text default null,
    p_category text default null,
    p_amenity_code text default null,
    p_food_available boolean default null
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
    if p_limit not between 1 and 50 or p_offset < 0 then
      raise exception 'Invalid pagination' using errcode = '22023';
    end if;
    select jsonb_build_object(
      'items', coalesce(jsonb_agg(q.item order by q.property_name), '[]'::jsonb),
      'totalCount', (
        select count(*)
        from public.properties p
        join public.property_locations l on l.property_id = p.id
        join public.profiles owner_profile on owner_profile.id = p.owner_id
        left join public.property_food_settings f on f.property_id = p.id
        where p.deleted_at is null and p.approval_status = 'APPROVED'
          and p.listing_status = 'PUBLISHED' and l.verification_status = 'VERIFIED'
          and owner_profile.registration_status = 'COMPLETED' and owner_profile.account_status = 'ACTIVE'
          and (p_city is null or l.city ilike p_city)
          and (p_locality is null or l.locality ilike p_locality)
          and (p_category is null or p.property_category = p_category)
          and (p_search is null or concat_ws(' ', p.property_name, l.city, l.locality, l.state)
            ilike '%' || left(p_search, 100) || '%')
          and (p_amenity_code is null or exists (
            select 1 from public.property_amenities pa
            join public.amenities_master am on am.id = pa.amenity_id
            where pa.property_id = p.id and am.amenity_code = p_amenity_code and am.is_active
          ))
          and (p_food_available is null or coalesce(f.food_available, false) = p_food_available)
      )
    ) into v_result
    from (
      select p.property_name,
        jsonb_build_object(
          'id', p.id, 'propertyCode', p.property_code, 'propertyName', p.property_name,
          'propertyCategory', p.property_category, 'description', p.description,
          'location', jsonb_build_object(
            'state', l.state, 'city', l.city, 'locality', l.locality,
            'completeAddress', l.complete_address, 'pinCode', l.pin_code,
            'landmark', l.landmark, 'latitude', l.latitude, 'longitude', l.longitude
          ),
          'amenities', (
            select coalesce(jsonb_agg(jsonb_build_object('code', am.amenity_code, 'name', am.amenity_name) order by am.display_order), '[]'::jsonb)
            from public.property_amenities pa join public.amenities_master am on am.id = pa.amenity_id
            where pa.property_id = p.id and am.is_active
          ),
          'food', (
            select jsonb_build_object(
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
              'menuConfigurationMode', f.menu_configuration_mode
            ) from public.property_food_settings f where f.property_id = p.id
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
      join public.property_locations l on l.property_id = p.id
      join public.profiles owner_profile on owner_profile.id = p.owner_id
      left join public.property_food_settings f on f.property_id = p.id
      where p.deleted_at is null and p.approval_status = 'APPROVED'
        and p.listing_status = 'PUBLISHED' and l.verification_status = 'VERIFIED'
        and owner_profile.registration_status = 'COMPLETED' and owner_profile.account_status = 'ACTIVE'
        and (p_city is null or l.city ilike p_city)
        and (p_locality is null or l.locality ilike p_locality)
        and (p_category is null or p.property_category = p_category)
        and (p_search is null or concat_ws(' ', p.property_name, l.city, l.locality, l.state)
          ilike '%' || left(p_search, 100) || '%')
        and (p_amenity_code is null or exists (
          select 1 from public.property_amenities pa
          join public.amenities_master am on am.id = pa.amenity_id
          where pa.property_id = p.id and am.amenity_code = p_amenity_code and am.is_active
        ))
        and (p_food_available is null or coalesce(f.food_available, false) = p_food_available)
      order by p.property_name
      limit p_limit offset p_offset
    ) q;
    return coalesce(v_result, jsonb_build_object('items', '[]'::jsonb, 'totalCount', 0));
end;
$$;

create or replace function public.get_public_property_filter_facets()
returns jsonb
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
    select jsonb_build_object(
      'locations', coalesce((
        select jsonb_agg(jsonb_build_object('city', location.city, 'locality', location.locality)
          order by location.city, location.locality)
        from (
          select distinct l.city, l.locality
          from public.properties p
          join public.property_locations l on l.property_id = p.id
          join public.profiles owner_profile on owner_profile.id = p.owner_id
          where p.deleted_at is null and p.approval_status = 'APPROVED'
            and p.listing_status = 'PUBLISHED' and l.verification_status = 'VERIFIED'
            and owner_profile.registration_status = 'COMPLETED'
            and owner_profile.account_status = 'ACTIVE'
        ) location
      ), '[]'::jsonb)
    )
$$;

revoke all on function public.property_food_payload(uuid) from public, anon, authenticated;
revoke all on function public.property_rules_payload(uuid) from public, anon, authenticated;
revoke all on function public.owner_list_properties_v2(integer,integer,uuid) from public, anon;
revoke all on function public.owner_list_property_summaries(integer,integer) from public, anon;
revoke all on function public.admin_list_properties_v2(integer,integer,text,text,text,text,timestamptz,timestamptz,text) from public, anon;
revoke all on function public.admin_list_property_summaries(integer,integer,text,text,text,text,timestamptz,timestamptz,text) from public, anon;
revoke all on function public.admin_get_property_details(uuid) from public, anon;
revoke all on function public.admin_get_property_filter_facets() from public, anon;
revoke all on function public.owner_save_property_draft_v2(uuid,uuid,jsonb) from public, anon;
revoke all on function public.submit_property_for_approval_v2(uuid,boolean) from public, anon;
revoke all on function public.get_public_property_detail_v2(uuid) from public;
revoke all on function public.get_public_property_listings_v2(integer,integer,text,text,text,text,text,boolean) from public;
revoke all on function public.get_public_property_filter_facets() from public;

grant execute on function public.owner_list_properties_v2(integer,integer,uuid) to authenticated;
grant execute on function public.owner_list_property_summaries(integer,integer) to authenticated;
grant execute on function public.owner_save_property_draft_v2(uuid,uuid,jsonb) to authenticated;
grant execute on function public.submit_property_for_approval_v2(uuid,boolean) to authenticated;
grant execute on function public.admin_list_properties_v2(integer,integer,text,text,text,text,timestamptz,timestamptz,text) to authenticated;
grant execute on function public.admin_list_property_summaries(integer,integer,text,text,text,text,timestamptz,timestamptz,text) to authenticated;
grant execute on function public.admin_get_property_details(uuid) to authenticated;
grant execute on function public.admin_get_property_filter_facets() to authenticated;
grant execute on function public.get_public_property_detail_v2(uuid) to anon, authenticated;
grant execute on function public.get_public_property_listings_v2(integer,integer,text,text,text,text,text,boolean) to anon, authenticated;
grant execute on function public.get_public_property_filter_facets() to anon, authenticated;

notify pgrst, 'reload schema';
commit;
