begin;

-- Corrective migration. Historical migrations remain unchanged.

create or replace function public.consume_property_media_rate_limit_v2(
  p_user_id uuid,
  p_action text,
  p_limit integer,
  p_cost integer
)
returns boolean
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_count integer;
  v_started timestamptz;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Service role required' using errcode = '42501';
  end if;
  if p_user_id is null or p_action is distinct from 'read_url'
    or p_limit is null or p_limit not between 1 and 120
    or p_cost is null or p_cost not between 1 and 7
    or p_cost > p_limit then
    raise exception 'Invalid rate limit request' using errcode = '22023';
  end if;

  perform pg_advisory_xact_lock(
    hashtextextended(p_user_id::text || ':' || p_action, 0)
  );
  select request_count, window_started_at into v_count, v_started
  from public.property_media_rate_limits
  where user_id = p_user_id and action = p_action
  for update;

  if not found or v_started < now() - interval '1 minute' then
    insert into public.property_media_rate_limits(
      user_id, action, window_started_at, request_count
    )
    values (p_user_id, p_action, now(), p_cost)
    on conflict (user_id, action) do update
      set window_started_at = excluded.window_started_at,
          request_count = excluded.request_count;
    return true;
  end if;

  if v_count + p_cost > p_limit then
    return false;
  end if;

  update public.property_media_rate_limits
  set request_count = request_count + p_cost
  where user_id = p_user_id and action = p_action;
  return true;
end;
$$;

-- Include food_available so BEFORE INSERT normalization does not erase EXCLUDED menu fields.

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
    property_id, food_available, eggs_available, jain_available, breakfast_available,
    lunch_available, evening_snacks_available, dinner_available,
    food_charge_mode, menu_configuration_mode, default_meal_timings
  ) values (
    v_property_id, v_food_available,
    coalesce((v_food ->> 'eggs_available')::boolean, false),
    coalesce((v_food ->> 'jain_available')::boolean, false),
    coalesce((v_food ->> 'breakfast_available')::boolean, false),
    coalesce((v_food ->> 'lunch_available')::boolean, false),
    coalesce((v_food ->> 'evening_snacks_available')::boolean, false),
    coalesce((v_food ->> 'dinner_available')::boolean, false),
    v_food_charge_mode, v_menu_mode, v_timings
  )
  on conflict (property_id) do update set
    food_available = excluded.food_available,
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
  if p_limit is null or p_offset is null or p_limit not between 1 and 50 or p_offset < 0 then
    raise exception 'Invalid pagination' using errcode = '22023';
  end if;
  select jsonb_build_object(
    'items', coalesce(jsonb_agg(q.item order by q.created_at desc, q.id), '[]'::jsonb),
    'totalCount', (
      select count(*) from public.properties p
      where p.owner_id = v_user_id and p.deleted_at is null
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
    order by p.created_at desc, p.id
    limit p_limit offset p_offset
  ) q;
  return coalesce(v_result, jsonb_build_object('items', '[]'::jsonb, 'totalCount', 0));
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
  if p_limit is null or p_offset is null or p_limit not between 1 and 100 or p_offset < 0 then
    raise exception 'Invalid pagination' using errcode = '22023';
  end if;
  select jsonb_build_object(
    'items', coalesce(jsonb_agg(q.item order by q.submitted_at desc nulls last, q.id), '[]'::jsonb),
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
    select p.id, p.submitted_at, jsonb_build_object(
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
    order by p.submitted_at desc nulls last, p.id
    limit p_limit offset p_offset
  ) q;
  return coalesce(v_result, jsonb_build_object('items', '[]'::jsonb, 'totalCount', 0));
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
    if p_limit is null or p_offset is null or p_limit not between 1 and 50 or p_offset < 0 then
      raise exception 'Invalid pagination' using errcode = '22023';
    end if;
    select jsonb_build_object(
      'items', coalesce(jsonb_agg(q.item order by q.property_name, q.id), '[]'::jsonb),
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
      select p.id, p.property_name,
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
            from (
              select photo.id, photo.media_url, photo.sort_order, photo.is_cover
              from public.property_photos photo
              where photo.property_id = p.id and photo.upload_status = 'VERIFIED'
                and photo.media_url is not null and photo.public_object_key = photo.object_key
              order by photo.is_cover desc, photo.sort_order, photo.id
              limit 1
            ) ph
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
      order by p.property_name, p.id
      limit p_limit offset p_offset
    ) q;
    return coalesce(v_result, jsonb_build_object('items', '[]'::jsonb, 'totalCount', 0));
end;
$$;

-- Do not allow simultaneous workers to publish/delete the same object keys. Interrupted PUBLISHING requires reconciliation.

create or replace function public.service_admin_begin_property_approval(
  p_admin_user_id uuid,
  p_admin_aal text,
  p_property_id uuid,
  p_submission_version integer
)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_property public.properties;
  v_location public.property_locations;
  v_photos integer;
  v_covers integer;
begin
  if coalesce(auth.role(), '') <> 'service_role'
    or p_admin_user_id is null or p_admin_aal is distinct from 'aal2'
    or not exists (
      select 1 from public.user_roles r join public.profiles p on p.id = r.user_id
      where r.user_id = p_admin_user_id and r.role = 'SUPER_ADMIN'
        and p.registration_status = 'COMPLETED' and p.account_status = 'ACTIVE'
    ) then
    raise exception 'Active AAL2 Super Admin required' using errcode = '42501';
  end if;
  select * into v_property from public.properties p
  where p.id = p_property_id and p.deleted_at is null for update;
  if not found or v_property.current_submission_version <> p_submission_version
    or v_property.approval_status not in ('PENDING_APPROVAL', 'RESUBMITTED', 'UNDER_REVIEW')
    or v_property.publication_status not in ('NOT_PUBLISHED', 'FAILED') then
    raise exception 'Submission is no longer available for approval' using errcode = '40001';
  end if;
  select * into v_location from public.property_locations l where l.property_id = p_property_id;
  if not found or v_location.latitude is null or v_location.longitude is null
    or v_location.pin_code !~ '^[0-9]{6}$'
    or nullif(btrim(v_location.complete_address), '') is null then
    raise exception 'Property location is incomplete' using errcode = '22023';
  end if;
  select count(*), count(*) filter (where ph.is_cover) into v_photos, v_covers
  from public.property_photos ph
  where ph.property_id = p_property_id and ph.upload_status = 'VERIFIED';
  if v_photos not between 1 and 7 or v_covers <> 1 then
    raise exception 'Property needs one to seven verified photographs and one cover' using errcode = '22023';
  end if;
  update public.properties set publication_status = 'PUBLISHING' where id = p_property_id;
  insert into public.property_status_history(
    property_id, actor_user_id, action_type, previous_status, new_status
  ) values (p_property_id, p_admin_user_id, 'APPROVAL_PUBLICATION_STARTED', v_property.approval_status, v_property.approval_status);
end;
$$;

create or replace function public.admin_review_property(
  p_property_id uuid,
  p_submission_version integer,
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
  v_next_status text;
begin
  if v_user_id is null or coalesce(auth.jwt() ->> 'aal', '') <> 'aal2'
    or not exists (
      select 1 from public.user_roles r join public.profiles p on p.id = r.user_id
      where r.user_id = v_user_id and r.role = 'SUPER_ADMIN'
        and p.registration_status = 'COMPLETED' and p.account_status = 'ACTIVE'
    ) then
    raise exception 'Active AAL2 Super Admin required' using errcode = '42501';
  end if;
  if p_decision not in ('UNDER_REVIEW', 'CORRECTIONS_REQUIRED', 'REJECTED', 'SUSPENDED')
    or p_decision in ('CORRECTIONS_REQUIRED', 'REJECTED', 'SUSPENDED')
      and char_length(btrim(coalesce(p_reason, ''))) not between 1 and 2000 then
    raise exception 'Review decision or reason is invalid' using errcode = '22023';
  end if;
  select * into v_property from public.properties p
  where p.id = p_property_id and p.deleted_at is null for update;
  if not found or v_property.current_submission_version <> p_submission_version then
    raise exception 'Submission version is no longer current' using errcode = '40001';
  end if;
  if v_property.publication_status = 'PUBLISHING' then
    raise exception 'Publication is in progress; reconcile it before review' using errcode = '40001';
  end if;
  if p_decision = 'SUSPENDED' then
    if v_property.approval_status <> 'APPROVED' then
      raise exception 'Only an approved property can be suspended' using errcode = '22023';
    end if;
    v_next_status := 'SUSPENDED';
    update public.properties set approval_status = 'SUSPENDED', listing_status = 'SUSPENDED',
      publication_status = 'UNPUBLISHING' where id = p_property_id;
  else
    if v_property.approval_status not in ('PENDING_APPROVAL', 'RESUBMITTED', 'UNDER_REVIEW') then
      raise exception 'Property is not awaiting review' using errcode = '40001';
    end if;
    v_next_status := p_decision;
    update public.properties set approval_status = v_next_status, listing_status = 'NOT_LISTED'
    where id = p_property_id;
    if p_decision = 'CORRECTIONS_REQUIRED' then
      update public.property_locations set verification_status = 'CORRECTIONS_REQUIRED'
      where property_id = p_property_id;
    elsif p_decision = 'REJECTED' then
      update public.property_locations set verification_status = 'REJECTED'
      where property_id = p_property_id;
    end if;
  end if;
  update public.property_verification_requests set
    review_status = p_decision, reviewed_by = v_user_id, reviewed_at = now(),
    review_reason = case when p_decision in ('REJECTED', 'SUSPENDED') then btrim(p_reason) else review_reason end,
    correction_notes = case when p_decision = 'CORRECTIONS_REQUIRED' then btrim(p_reason) else correction_notes end
  where property_id = p_property_id and submission_version = p_submission_version;
  insert into public.property_status_history(
    property_id, actor_user_id, action_type, previous_status, new_status, reason
  ) values (p_property_id, v_user_id, p_decision, v_property.approval_status, v_next_status, nullif(btrim(p_reason), ''));
end;
$$;

create or replace function public.submit_property_for_approval(p_property_id uuid, p_owner_declaration boolean)
returns integer
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_user_id uuid := auth.uid();
  v_property public.properties;
  v_location public.property_locations;
  v_photo_count integer;
  v_cover_count integer;
  v_new_status text;
  v_snapshot jsonb;
begin
  if v_user_id is null or p_owner_declaration is distinct from true then
    raise exception 'Owner declaration is required' using errcode = '22023';
  end if;
  if not exists (
    select 1 from public.user_roles r
    join public.profiles p on p.id = r.user_id
    where r.user_id = v_user_id and r.role = 'OWNER'
      and p.registration_status = 'COMPLETED' and p.account_status = 'ACTIVE'
  ) then
    raise exception 'Active Owner account required' using errcode = '42501';
  end if;

  select * into v_property
  from public.properties p
  where p.id = p_property_id and p.owner_id = v_user_id and p.deleted_at is null
  for update;
  if not found or v_property.approval_status not in ('DRAFT', 'CORRECTIONS_REQUIRED') then
    raise exception 'Property is not ready for submission' using errcode = '42501';
  end if;
  if char_length(btrim(coalesce(v_property.property_name, ''))) not between 2 and 100
    or v_property.property_category is null
    or v_property.property_category not in ('Men''s PG', 'Women''s PG', 'Co-living')
    or char_length(btrim(coalesce(v_property.contact_person_name, ''))) not between 2 and 100
    or coalesce(v_property.primary_mobile, '') !~ '^\+91[6-9][0-9]{9}$'
    or (v_property.alternate_mobile is not null and v_property.alternate_mobile !~ '^\+91[6-9][0-9]{9}$')
    or char_length(v_property.description) > 2000 then
    raise exception 'Complete valid property details are required' using errcode = '22023';
  end if;
  select * into v_location from public.property_locations l where l.property_id = p_property_id;
  if not found
    or nullif(btrim(v_location.state), '') is null
    or nullif(btrim(v_location.city), '') is null
    or nullif(btrim(v_location.locality), '') is null
    or nullif(btrim(v_location.complete_address), '') is null
    or coalesce(v_location.pin_code, '') !~ '^[0-9]{6}$'
    or v_location.latitude is null or v_location.longitude is null
    or coalesce(v_location.location_source, '') not in ('GPS', 'MANUAL') then
    raise exception 'Complete address and valid property coordinates are required' using errcode = '22023';
  end if;
  if exists (select 1 from public.property_food_settings f where f.property_id = p_property_id and f.food_available) then
    if not exists (select 1 from public.property_food_settings f where f.property_id = p_property_id and f.menu_configuration_mode <> 'NOT_CONFIGURED')
      or (select count(*) from public.property_food_menus m where m.property_id = p_property_id) <> 28
      or not exists (select 1 from public.property_food_menus m where m.property_id = p_property_id and m.is_available)
      or exists (select 1 from public.property_food_menus m where m.property_id = p_property_id and m.is_available
        and (cardinality(m.dishes) = 0 or m.start_time is null or m.end_time is null or m.start_time >= m.end_time)) then
      raise exception 'Complete weekly meals and timings are required before submission' using errcode = '22023';
    end if;
  end if;
  select count(*), count(*) filter (where ph.is_cover)
    into v_photo_count, v_cover_count
  from public.property_photos ph
  where ph.property_id = p_property_id and ph.upload_status = 'VERIFIED';
  if v_photo_count not between 1 and 7 or v_cover_count <> 1 then
    raise exception 'Submit one to seven verified photos and select exactly one cover photo' using errcode = '22023';
  end if;

  v_new_status := case when v_property.approval_status = 'CORRECTIONS_REQUIRED' then 'RESUBMITTED' else 'PENDING_APPROVAL' end;
  update public.properties set
    approval_status = v_new_status,
    listing_status = 'NOT_LISTED',
    publication_status = 'NOT_PUBLISHED',
    current_submission_version = current_submission_version + 1,
    submitted_at = now()
  where id = p_property_id
  returning * into v_property;
  update public.property_locations set
    verification_status = 'PENDING_VERIFICATION',
    verified_at = null,
    verified_by = null
  where property_id = p_property_id;
  v_location.verification_status := 'PENDING_VERIFICATION';

  select jsonb_build_object(
    'property', to_jsonb(v_property),
    'location', to_jsonb(v_location),
    'amenities', coalesce((
      select jsonb_agg(jsonb_build_object('code', am.amenity_code, 'name', am.amenity_name) order by am.display_order)
      from public.property_amenities pa join public.amenities_master am on am.id = pa.amenity_id
      where pa.property_id = p_property_id
    ), '[]'::jsonb),
    'food', (select to_jsonb(f) from public.property_food_settings f where f.property_id = p_property_id),
    'photos', (
      select coalesce(jsonb_agg(to_jsonb(ph) order by ph.sort_order), '[]'::jsonb)
      from public.property_photos ph where ph.property_id = p_property_id and ph.upload_status = 'VERIFIED'
    )
  ) into v_snapshot;
  insert into public.property_verification_requests (
    property_id, submitted_by, submission_version, review_status, submission_snapshot
  ) values (
    p_property_id, v_user_id, v_property.current_submission_version, v_new_status, v_snapshot
  );
  insert into public.property_status_history (
    property_id, actor_user_id, action_type, previous_status, new_status
  ) values (p_property_id, v_user_id, 'SUBMITTED', case when v_new_status = 'RESUBMITTED' then 'CORRECTIONS_REQUIRED' else 'DRAFT' end, v_new_status);
  return v_property.current_submission_version;
end;
$$;

revoke all on function public.consume_property_media_rate_limit_v2(uuid,text,integer,integer) from public, anon, authenticated;
grant execute on function public.consume_property_media_rate_limit_v2(uuid,text,integer,integer) to service_role;

-- Match the existing API's 2,000-character reason contract.
alter table public.property_verification_requests drop constraint if exists property_review_reason_length;
alter table public.property_verification_requests add constraint property_review_reason_length check (review_reason is null or char_length(review_reason) <= 2000);

notify pgrst, 'reload schema';

commit;
