begin;

-- M22's normalizer remains the authoritative activation compatibility function.
-- Rename it so this migration can add a narrow unavailable-food adapter without
-- changing the legacy validator or creating a second normalizer.
alter function public.owner_save_property_draft_v5(uuid, uuid, jsonb)
  rename to owner_save_property_draft_v5_compat_v1;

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
  v_food jsonb;
  v_key text;
begin
  v_food := p_data -> 'food';
  if jsonb_typeof(v_food) = 'object'
    and coalesce(v_food ->> 'food_available', '') = 'false' then
    foreach v_key in array array[
      'food_type', 'preparation_type', 'serving_method', 'additional_servings',
      'food_charge_mode', 'menu_configuration_mode', 'meal_timing_mode',
      'default_meal_timings'
    ] loop
      if not (v_food ? v_key)
        or jsonb_typeof(v_food -> v_key) = 'null' then
        v_food := jsonb_set(
          v_food,
          array[v_key],
          case v_key
            when 'food_type' then '"VEGETARIAN"'::jsonb
            when 'preparation_type' then '"IN_HOUSE"'::jsonb
            when 'serving_method' then '"BUFFET"'::jsonb
            when 'additional_servings' then '"UNAVAILABLE"'::jsonb
            when 'food_charge_mode' then '"NOT_APPLICABLE"'::jsonb
            when 'menu_configuration_mode' then '"NOT_CONFIGURED"'::jsonb
            when 'meal_timing_mode' then '"SAME_DAILY"'::jsonb
            else '{}'::jsonb
          end,
          true
        );
      end if;
    end loop;
    v_data := jsonb_set(v_data, '{food}', v_food, true);
  end if;

  return public.owner_save_property_draft_v5_compat_v1(
    p_property_id,
    p_draft_request_id,
    v_data
  );
end;
$$;

-- M24's generic save function is renamed below and remains private.
-- The public wrapper routes FOOD through the dedicated implementation.
drop function public.owner_save_property_module_v1(uuid,text,uuid,jsonb);

alter function public.owner_save_property_module_v1(
  uuid, text, uuid, jsonb, timestamptz
) rename to _owner_save_property_module_non_food_v1;

-- Food-only save contract avoids the faulty per-menu disabled-food branch in M24.
create function public.owner_save_property_food_module_v1(
  p_property_id uuid,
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
  v_food jsonb;
  v_entry jsonb;
  v_key text;
  v_day integer;
  v_count integer;
  v_seen_menu jsonb := '{}'::jsonb;
  v_schedule_entry record;
  v_boolean_key text;
begin
  if v_user_id is null or not exists (
    select 1
    from public.user_roles r
    join public.profiles p on p.id = r.user_id
    where r.user_id = v_user_id
      and r.role = 'OWNER'
      and p.registration_status = 'COMPLETED'
      and p.account_status = 'ACTIVE'
  ) then
    raise exception 'Active Owner account required' using errcode = '42501';
  end if;
  if p_patch is null
    or jsonb_typeof(p_patch) is distinct from 'object'
    or p_patch - array['food', 'food_menu'] <> '{}'::jsonb
    or not (p_patch ? 'food')
    or not (p_patch ? 'food_menu')
    or jsonb_typeof(p_patch -> 'food_menu') is distinct from 'array' then
    raise exception 'Food module patch is invalid' using errcode = '22023';
  end if;

  select * into v_property
  from public.properties p
  where p.id = p_property_id
    and p.owner_id = v_user_id
    and p.deleted_at is null
  for update;
  if not found
    or v_property.approval_status <> 'APPROVED'
    or v_property.pending_revision_id is not null then
    raise exception 'Property updates are unavailable while this property is under review'
      using errcode = '42501';
  end if;
  select * into v_revision
  from public.property_revisions r
  where r.id = coalesce(v_property.draft_revision_id, v_property.approved_revision_id)
    and r.property_id = p_property_id
    and r.status in ('DRAFT', 'APPROVED')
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

  if jsonb_typeof(p_patch -> 'food') = 'null' then
    if jsonb_array_length(p_patch -> 'food_menu') <> 0 then
      raise exception 'Unconfigured food cannot include a menu' using errcode = '22023';
    end if;
    v_food := 'null'::jsonb;
  elsif jsonb_typeof(p_patch -> 'food') = 'object' then
    if (p_patch -> 'food') - array[
      'food_available', 'vegetarian_available', 'non_vegetarian_available',
      'eggs_available', 'jain_available', 'breakfast_available', 'lunch_available',
      'evening_snacks_available', 'dinner_available', 'food_carriage_available',
      'self_cooking_available', 'food_charge_mode', 'food_type', 'preparation_type',
      'serving_method', 'additional_servings', 'packed_breakfast', 'packed_lunch',
      'special_dietary_requests', 'sunday_food_available',
      'public_holiday_food_available', 'menu_configuration_mode',
      'meal_timing_mode', 'default_meal_timings'
    ] <> '{}'::jsonb then
      raise exception 'Food settings contain unsupported fields' using errcode = '22023';
    end if;
    v_food := case
      when jsonb_typeof(v_snapshot -> 'food') = 'object' then v_snapshot -> 'food'
      else '{}'::jsonb
    end || (p_patch -> 'food');

    foreach v_boolean_key in array array[
      'food_available', 'vegetarian_available', 'non_vegetarian_available',
      'eggs_available', 'jain_available', 'breakfast_available', 'lunch_available',
      'evening_snacks_available', 'dinner_available', 'food_carriage_available',
      'self_cooking_available', 'packed_breakfast', 'packed_lunch',
      'special_dietary_requests', 'sunday_food_available',
      'public_holiday_food_available'
    ] loop
      if not (v_food ? v_boolean_key)
        or jsonb_typeof(v_food -> v_boolean_key) is distinct from 'boolean' then
        raise exception 'Food settings must contain boolean fields' using errcode = '22023';
      end if;
    end loop;

    if (v_food ->> 'food_available')::boolean then
      if coalesce(v_food ->> 'food_type', '') not in ('VEGETARIAN', 'NON_VEGETARIAN', 'BOTH')
        or coalesce(v_food ->> 'preparation_type', '') not in ('IN_HOUSE', 'EXTERNAL_CATERING')
        or coalesce(v_food ->> 'serving_method', '') not in ('BUFFET', 'FIXED_PORTIONS', 'BOTH')
        or coalesce(v_food ->> 'additional_servings', '') not in ('AVAILABLE', 'LIMITED', 'UNAVAILABLE')
        or coalesce(v_food ->> 'food_charge_mode', '') not in ('INCLUDED', 'SEPARATE', 'NOT_APPLICABLE')
        or coalesce(v_food ->> 'menu_configuration_mode', '') not in ('SAME_DAILY', 'WEEKDAY_WEEKEND', 'CUSTOM_SEVEN_DAY')
        or coalesce(v_food ->> 'meal_timing_mode', '') not in ('SAME_DAILY', 'WEEKDAY_WEEKEND', 'CUSTOM')
        or jsonb_typeof(v_food -> 'default_meal_timings') is distinct from 'object'
        or jsonb_array_length(p_patch -> 'food_menu') <> 28 then
        raise exception 'Available food requires a configured weekly menu' using errcode = '22023';
      end if;

      for v_schedule_entry in
        select key, value from jsonb_each(v_food -> 'default_meal_timings')
      loop
        if v_schedule_entry.key not in ('BREAKFAST', 'LUNCH', 'SNACKS', 'DINNER')
          or jsonb_typeof(v_schedule_entry.value) is distinct from 'object'
          or (v_schedule_entry.value - array['start', 'end']) <> '{}'::jsonb
          or not (v_schedule_entry.value ? 'start')
          or not (v_schedule_entry.value ? 'end')
          or (jsonb_typeof(v_schedule_entry.value -> 'start') is distinct from 'string'
            and jsonb_typeof(v_schedule_entry.value -> 'start') is distinct from 'null')
          or (jsonb_typeof(v_schedule_entry.value -> 'end') is distinct from 'string'
            and jsonb_typeof(v_schedule_entry.value -> 'end') is distinct from 'null')
          or coalesce(v_schedule_entry.value ->> 'start', '') <> ''
            and coalesce(v_schedule_entry.value ->> 'start', '') !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'
          or coalesce(v_schedule_entry.value ->> 'end', '') <> ''
            and coalesce(v_schedule_entry.value ->> 'end', '') !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'
          or coalesce(v_schedule_entry.value ->> 'start', '') = ''
            and coalesce(v_schedule_entry.value ->> 'end', '') <> ''
          or coalesce(v_schedule_entry.value ->> 'start', '') <> ''
            and coalesce(v_schedule_entry.value ->> 'end', '') = ''
          or coalesce(v_schedule_entry.value ->> 'start', '') >= coalesce(v_schedule_entry.value ->> 'end', '')
            and coalesce(v_schedule_entry.value ->> 'end', '') <> '' then
          raise exception 'Default meal timings are invalid' using errcode = '22023';
        end if;
      end loop;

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
          or (v_entry - array[
            'day_of_week', 'meal_type', 'is_available', 'is_special',
            'dishes', 'dietary_type', 'description', 'start_time', 'end_time'
          ]) <> '{}'::jsonb
          or jsonb_typeof(v_entry -> 'day_of_week') is distinct from 'number'
          or coalesce(v_entry ->> 'day_of_week', '') !~ '^[1-7]$'
          or coalesce(v_entry ->> 'meal_type', '') not in ('BREAKFAST', 'LUNCH', 'SNACKS', 'DINNER')
          or jsonb_typeof(v_entry -> 'is_available') is distinct from 'boolean'
          or jsonb_typeof(v_entry -> 'is_special') is distinct from 'boolean'
          or jsonb_typeof(v_entry -> 'dishes') is distinct from 'array'
          or coalesce(v_entry ->> 'dietary_type', '') not in (
            'VEGETARIAN', 'NON_VEGETARIAN', 'EGG', 'JAIN', 'MIXED', 'NOT_SPECIFIED'
          )
          or not (v_entry ? 'description')
          or (jsonb_typeof(v_entry -> 'description') is distinct from 'string'
            and jsonb_typeof(v_entry -> 'description') is distinct from 'null')
          or not (v_entry ? 'start_time')
          or not (v_entry ? 'end_time')
          or (jsonb_typeof(v_entry -> 'start_time') is distinct from 'string'
            and jsonb_typeof(v_entry -> 'start_time') is distinct from 'null')
          or (jsonb_typeof(v_entry -> 'end_time') is distinct from 'string'
            and jsonb_typeof(v_entry -> 'end_time') is distinct from 'null')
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
    else
      if (
        v_food ? 'menu_configuration_mode'
        and jsonb_typeof(v_food -> 'menu_configuration_mode') is distinct from 'null'
        and coalesce(v_food ->> 'menu_configuration_mode', '') <> 'NOT_CONFIGURED'
      ) or (
        v_food ? 'food_charge_mode'
        and jsonb_typeof(v_food -> 'food_charge_mode') is distinct from 'null'
        and coalesce(v_food ->> 'food_charge_mode', '') <> 'NOT_APPLICABLE'
      ) or (
        v_food ? 'food_type'
        and jsonb_typeof(v_food -> 'food_type') is distinct from 'null'
        and coalesce(v_food ->> 'food_type', '') not in ('VEGETARIAN', 'NON_VEGETARIAN', 'BOTH')
      ) or (
        v_food ? 'preparation_type'
        and jsonb_typeof(v_food -> 'preparation_type') is distinct from 'null'
        and coalesce(v_food ->> 'preparation_type', '') not in ('IN_HOUSE', 'EXTERNAL_CATERING')
      ) or (
        v_food ? 'serving_method'
        and jsonb_typeof(v_food -> 'serving_method') is distinct from 'null'
        and coalesce(v_food ->> 'serving_method', '') not in ('BUFFET', 'FIXED_PORTIONS', 'BOTH')
      ) or (
        v_food ? 'additional_servings'
        and jsonb_typeof(v_food -> 'additional_servings') is distinct from 'null'
        and coalesce(v_food ->> 'additional_servings', '') not in ('AVAILABLE', 'LIMITED', 'UNAVAILABLE')
      ) or (
        v_food ? 'meal_timing_mode'
        and jsonb_typeof(v_food -> 'meal_timing_mode') is distinct from 'null'
        and coalesce(v_food ->> 'meal_timing_mode', '') not in ('SAME_DAILY', 'WEEKDAY_WEEKEND', 'CUSTOM')
      ) or (
        v_food ? 'default_meal_timings'
        and jsonb_typeof(v_food -> 'default_meal_timings') not in ('object', 'null')
      ) or jsonb_array_length(p_patch -> 'food_menu') <> 0 then
        raise exception 'Disabled food cannot include services or a menu' using errcode = '22023';
      end if;
      foreach v_boolean_key in array array[
        'vegetarian_available', 'non_vegetarian_available', 'eggs_available',
        'jain_available', 'breakfast_available', 'lunch_available',
        'evening_snacks_available', 'dinner_available', 'food_carriage_available',
        'self_cooking_available', 'packed_breakfast', 'packed_lunch',
        'special_dietary_requests', 'sunday_food_available',
        'public_holiday_food_available'
      ] loop
        if (v_food ->> v_boolean_key)::boolean then
          raise exception 'Disabled food cannot include food services' using errcode = '22023';
        end if;
      end loop;
      v_food := v_food || jsonb_build_object(
        'food_type', null,
        'preparation_type', null,
        'serving_method', null,
        'additional_servings', null,
        'food_charge_mode', 'NOT_APPLICABLE',
        'meal_timing_mode', null,
        'default_meal_timings', '{}'::jsonb
      );
    end if;
  else
    raise exception 'Food must be configured or explicitly cleared' using errcode = '22023';
  end if;

  v_next_snapshot := jsonb_set(v_snapshot, '{food}', v_food, true);
  v_next_snapshot := jsonb_set(v_next_snapshot, '{food_menu}', p_patch -> 'food_menu', true);
  v_revision_id := public.owner_begin_property_revision(p_property_id, v_next_snapshot);
  perform public.owner_save_property_revision(v_revision_id, v_next_snapshot);
  return v_revision_id;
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
begin
  if p_module = 'FOOD' then
    return public.owner_save_property_food_module_v1(
      p_property_id,
      p_expected_revision_id,
      p_patch,
      p_expected_revision_updated_at
    );
  end if;

  return public._owner_save_property_module_non_food_v1(
    p_property_id,
    p_module,
    p_expected_revision_id,
    p_patch,
    p_expected_revision_updated_at
  );
end;
$$;

-- No reservation module exists, so RESERVED cannot be assigned by this phase.
alter table public.property_beds
  add constraint property_beds_reservation_contract
  check (status <> 'RESERVED') not valid;

create function public.get_public_property_inventory_v2(p_property_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
begin
  if not exists (
    select 1
    from public.properties p
    join public.property_locations l on l.property_id = p.id
    where p.id = p_property_id
      and p.deleted_at is null
      and p.approval_status = 'APPROVED'
      and p.listing_status = 'PUBLISHED'
      and p.publication_status = 'PUBLISHED'
      and l.verification_status = 'VERIFIED'
      and exists (
        select 1
        from public.profiles u
        join public.user_roles ur on ur.user_id = u.id
        where u.id = p.owner_id
          and ur.role = 'OWNER'
          and u.account_status = 'ACTIVE'
          and u.registration_status = 'COMPLETED'
      )
  ) then
    return null;
  end if;

  return jsonb_build_object(
    'availableBeds', (
      select count(*)
      from public._property_bed_pricing b
      where b.property_id = p_property_id
        and b.archived_at is null
        and b.effective_status = 'AVAILABLE'
    ),
    'sharingTypes', coalesce((
      select jsonb_agg(x.data order by x.name)
      from (
        select s.name,
          jsonb_build_object(
            'name', s.name,
            'capacity', s.capacity,
            'availableBeds', count(b.id) filter (where b.effective_status = 'AVAILABLE'),
            'minRent', min(b.effective_monthly_rent)::text,
            'maxRent', max(b.effective_monthly_rent)::text,
            'dailyMinRent', min(b.effective_daily_rent)::text,
            'dailyMaxRent', max(b.effective_daily_rent)::text,
            'acAvailable', coalesce(bool_or(b.ac), false),
            'facilities', coalesce((
              select jsonb_agg(distinct facility.key)
              from public.property_rooms r
              join public.property_floors f on f.id = r.floor_id
              cross join lateral jsonb_each(r.facilities) facility
              where r.sharing_type_id = s.id
                and r.archived_at is null
                and r.status = 'ACTIVE'
                and f.archived_at is null
                and f.active
                and facility.value = 'true'::jsonb
            ), '[]'::jsonb)
          ) as data
        from public.property_sharing_types s
        left join public._property_bed_pricing b
          on b.sharing_type_id = s.id
          and b.archived_at is null
          and b.effective_status = 'AVAILABLE'
        where s.property_id = p_property_id
          and s.active
          and s.archived_at is null
        group by s.id, s.name, s.capacity
        order by s.name
        limit 100
      ) x
    ), '[]'::jsonb)
  );
end;
$$;

create or replace function public._guard_property_inventory()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_property_id uuid;
  v_room public.property_rooms;
  v_count integer;
  v_capacity integer;
begin
  v_property_id := case when TG_OP = 'DELETE' then old.property_id else new.property_id end;
  if TG_OP = 'DELETE' then
    if auth.role() = 'service_role'
      and exists (
        select 1
        from public.property_admin_deletion_jobs j
        join public.properties p on p.id = j.property_id
        where j.id::text = current_setting('app.property_delete_job', true)
          and j.property_id = v_property_id
          and j.status = 'PENDING_MEDIA_CLEANUP'
          and p.deleted_at is not null
      ) then
      return old;
    end if;
    raise exception 'Archive inventory; physical deletion requires the property finalizer'
      using errcode = '42501';
  end if;

  perform public._inventory_authorize(v_property_id, true);
  if TG_OP = 'UPDATE' then
    if new.property_id <> old.property_id
      or (to_jsonb(new)->>'id') is distinct from (to_jsonb(old)->>'id') then
      raise exception 'Inventory identity cannot change' using errcode = '22023';
    end if;
    if to_jsonb(old)->>'archived_at' is not null then
      raise exception 'Archived inventory is read only';
    end if;
  end if;
  new.updated_at := clock_timestamp();

  if TG_TABLE_NAME = 'property_beds' then
    select * into v_room
    from public.property_rooms
    where id = new.room_id and property_id = v_property_id
    for update;
    if not found or v_room.archived_at is not null then
      raise exception 'Room unavailable';
    end if;
    if new.status = 'OCCUPIED'
      or (TG_OP = 'UPDATE' and old.status = 'OCCUPIED') then
      raise exception 'Occupied status requires a future validated tenant assignment contract';
    end if;
    if TG_OP = 'UPDATE' and (new.room_id <> old.room_id or new.code <> old.code) then
      raise exception 'Bed room and code are permanent; edit the label instead';
    end if;
    if TG_OP = 'INSERT'
      and (v_room.status <> 'ACTIVE'
        or not exists (
          select 1
          from public.property_floors
          where id = v_room.floor_id and active and archived_at is null
        )) then
      raise exception 'New beds require an active room and floor';
    end if;
    -- Block reactivating a bed (clearing archived_at or setting AVAILABLE/MAINTENANCE)
    -- when its room is inactive or archived.
    if TG_OP = 'UPDATE'
      and new.archived_at is null
      and (v_room.status <> 'ACTIVE' or v_room.archived_at is not null
        or not exists (
          select 1 from public.property_floors
          where id = v_room.floor_id and active and archived_at is null
        ))
      and (old.archived_at is not null or old.status = 'INACTIVE') then
      raise exception 'Cannot reactivate a bed while its room or floor is inactive or archived';
    end if;
    select count(*) into v_count
    from public.property_beds
    where room_id = new.room_id
      and archived_at is null
      and id <> new.id;
    if new.archived_at is null and v_count >= v_room.capacity then
      raise exception 'Room capacity exceeded';
    end if;
    if TG_OP = 'UPDATE'
      and new.archived_at is not null
      and old.status in ('OCCUPIED', 'RESERVED') then
      raise exception 'Occupied or reserved beds cannot be archived';
    end if;

  elsif TG_TABLE_NAME = 'property_rooms' then
    select capacity into v_capacity
    from public.property_sharing_types
    where id = new.sharing_type_id
      and property_id = v_property_id
      and archived_at is null
      and active;
    if not found
      or not exists (
        select 1
        from public.property_floors
        where id = new.floor_id
          and property_id = v_property_id
          and archived_at is null
          and active
      ) then
      raise exception 'Floor/sharing configuration does not belong to this active property inventory';
    end if;
    if new.capacity > v_capacity then
      raise exception 'Room capacity cannot exceed sharing capacity';
    end if;
    if TG_OP = 'UPDATE' then
      if new.floor_id <> old.floor_id then
        raise exception 'Room floor cannot change; transfers require a dedicated contract';
      end if;
      select count(*) into v_count
      from public.property_beds
      where room_id = new.id and archived_at is null;
      if new.capacity < v_count then
        raise exception 'Capacity is below the existing bed count';
      end if;
      if new.status = 'INACTIVE'
        and exists (
          select 1
          from public.property_beds
          where room_id = new.id
            and archived_at is null
            and status not in ('INACTIVE', 'MAINTENANCE')
        ) then
        raise exception 'Inactive rooms cannot retain available or occupied beds';
      end if;
      if new.archived_at is not null
        and exists (
          select 1
          from public.property_beds
          where room_id = new.id
            and archived_at is null
        ) then
        raise exception 'Archive all beds in this room before archiving the room';
      end if;
    end if;

  elsif TG_TABLE_NAME = 'property_floors' then
    if TG_OP = 'UPDATE'
      and (new.archived_at is not null or not new.active)
      and exists (
        select 1
        from public.property_rooms r
        where r.floor_id = new.id
          and r.archived_at is null
          and r.status = 'ACTIVE'
      ) then
      raise exception 'Inactive or archived floors cannot retain active rooms';
    end if;
    if TG_OP = 'UPDATE'
      and new.archived_at is not null
      and exists (
        select 1
        from public.property_rooms r
        where r.floor_id = new.id
          and r.archived_at is null
      ) then
      raise exception 'Archive all rooms on this floor before archiving the floor';
    end if;
    if TG_OP = 'UPDATE'
      and (new.archived_at is not null or not new.active)
      and exists (
        select 1
        from public.property_beds b
        join public.property_rooms r on r.id = b.room_id
        where r.floor_id = new.id
          and b.archived_at is null
          and b.status <> 'INACTIVE'
      ) then
      raise exception 'Inactive or archived floors cannot retain active beds';
    end if;

  elsif TG_TABLE_NAME = 'property_sharing_types' then
    if TG_OP = 'UPDATE'
      and new.capacity < (
        select coalesce(max(r.capacity), 0)
        from public.property_rooms r
        where r.sharing_type_id = new.id
          and r.archived_at is null
      ) then
      raise exception 'Sharing capacity cannot be below existing room capacity';
    end if;
    if TG_OP = 'UPDATE'
      and (new.archived_at is not null or not new.active)
      and exists (
        select 1
        from public.property_rooms
        where sharing_type_id = new.id and archived_at is null
      ) then
      raise exception 'Sharing type is used by existing rooms';
    end if;
  end if;

  return new;
end;
$$;

create or replace function public.get_public_property_inventory_v1(p_property_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select public.get_public_property_inventory_v2(p_property_id);
$$;

-- Fix: bed label uniqueness within room (non-archived beds only).
-- Auto-generated labels skip any label already in use; manual edits enforce
-- case-insensitive trimmed uniqueness. Bed UUIDs and codes remain immutable.
create or replace function public.owner_create_inventory_beds_v1(
  p_property_id uuid,
  p_room_id uuid,
  p_count integer,
  p_label_prefix text default null
)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_room public.property_rooms;
  v_existing_count integer;
  v_id uuid;
  v_ids jsonb := '[]';
  i integer;
  v_label text;
  v_prefix text;
  v_seq integer;
begin
  perform public._inventory_authorize(p_property_id, true);
  if p_count is null or p_count not between 1 and 1000
    or length(coalesce(p_label_prefix, '')) > 60 then
    raise exception 'Invalid bed batch';
  end if;
  select * into v_room
  from public.property_rooms
  where id = p_room_id and property_id = p_property_id
  for update;
  if not found then raise exception 'Room not found'; end if;
  select count(*) into v_existing_count
  from public.property_beds
  where room_id = p_room_id and archived_at is null;
  if v_existing_count + p_count > v_room.capacity then
    raise exception 'Room capacity exceeded';
  end if;
  v_prefix := coalesce(nullif(btrim(p_label_prefix), ''), v_room.room_number);
  for i in 1..p_count loop
    v_id := gen_random_uuid();
    -- Find the next sequence suffix that does not collide with any existing
    -- non-archived label in this room (case-insensitive, trimmed).
    v_seq := v_existing_count + i;
    loop
      v_label := v_prefix || '-' ||
        case when v_seq <= 26 then chr(64 + v_seq) else v_seq::text end;
      exit when not exists (
        select 1 from public.property_beds
        where room_id = p_room_id
          and archived_at is null
          and lower(btrim(label)) = lower(btrim(v_label))
      );
      v_seq := v_seq + 1;
    end loop;
    insert into public.property_beds(id, property_id, room_id, code, label)
      values (v_id, p_property_id, p_room_id,
              v_room.room_number || '-' || v_id::text, v_label);
    v_ids := v_ids || jsonb_build_array(v_id);
  end loop;
  return jsonb_build_object('ids', v_ids, 'created', p_count);
end;
$$;

-- Fix: enforce case-insensitive trimmed label uniqueness among non-archived
-- beds in the same room on manual edits.
create or replace function public.owner_save_inventory_bed_v1(
  p_property_id uuid,
  p_id uuid,
  p_patch jsonb
)
returns uuid
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_row public.property_beds;
begin
  perform public._inventory_authorize(p_property_id, true);
  if jsonb_typeof(p_patch) is distinct from 'object'
    or p_patch - array['label','bed_type','status','monthly_rent','daily_rent','security_deposit','notes']
      <> '{}'::jsonb then
    raise exception 'Invalid bed fields';
  end if;
  select * into v_row
  from public.property_beds
  where id = p_id and property_id = p_property_id
  for update;
  if not found then
    raise exception 'Inventory record not found' using errcode = '42501';
  end if;
  v_row := jsonb_populate_record(v_row, p_patch);
  -- Enforce label uniqueness within the room among non-archived beds.
  if p_patch ? 'label' and exists (
    select 1 from public.property_beds
    where room_id = v_row.room_id
      and archived_at is null
      and id <> p_id
      and lower(btrim(label)) = lower(btrim(v_row.label))
  ) then
    raise exception 'A bed with this label already exists in the room' using errcode = '23505';
  end if;
  update public.property_beds
  set label = v_row.label, bed_type = v_row.bed_type, status = v_row.status,
      monthly_rent = v_row.monthly_rent, daily_rent = v_row.daily_rent,
      security_deposit = v_row.security_deposit, notes = v_row.notes
  where id = p_id;
  return p_id;
end;
$$;

-- Fix: archival RPC pre-checks with clear messages before the trigger fires.
-- Floors require all rooms archived first; rooms require all beds archived first.
-- Sharing types require no non-archived rooms.
create or replace function public.owner_archive_inventory_v1(
  p_property_id uuid,
  p_kind text,
  p_id uuid
)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_table text;
  v_updated integer;
  v_dependency record;
begin
  perform public._inventory_authorize(p_property_id, true);
  v_table := case p_kind
    when 'floors' then 'property_floors'
    when 'rooms' then 'property_rooms'
    when 'beds' then 'property_beds'
    when 'sharing' then 'property_sharing_types'
  end;
  if v_table is null then raise exception 'Invalid inventory kind'; end if;
  -- Future tenant/financial dependencies must be explicitly reconciled.
  select conname into v_dependency from pg_constraint where contype = 'f'
    and confrelid = to_regclass('public.' || v_table)
    and conrelid not in ('public.property_rooms'::regclass, 'public.property_beds'::regclass)
    limit 1;
  if found then
    raise exception 'Inventory has a protected dependency; archive requires dependency review';
  end if;
  -- Pre-check child cleanup order with clear messages.
  if p_kind = 'floors' then
    if exists (
      select 1 from public.property_beds b
      join public.property_rooms r on r.id = b.room_id
      where r.floor_id = p_id and b.archived_at is null
        and b.status in ('OCCUPIED', 'RESERVED')
    ) then
      raise exception 'Archive all occupied and reserved beds before archiving this floor'
        using errcode = '55000';
    end if;
    if exists (
      select 1 from public.property_rooms
      where floor_id = p_id and archived_at is null
    ) then
      raise exception 'Archive all rooms on this floor before archiving the floor'
        using errcode = '55000';
    end if;
  elsif p_kind = 'rooms' then
    if exists (
      select 1 from public.property_beds
      where room_id = p_id and archived_at is null
        and status in ('OCCUPIED', 'RESERVED')
    ) then
      raise exception 'Archive all occupied and reserved beds before archiving this room'
        using errcode = '55000';
    end if;
    if exists (
      select 1 from public.property_beds
      where room_id = p_id and archived_at is null
    ) then
      raise exception 'Archive all beds in this room before archiving the room'
        using errcode = '55000';
    end if;
  elsif p_kind = 'sharing' then
    if exists (
      select 1 from public.property_rooms
      where sharing_type_id = p_id and archived_at is null
    ) then
      raise exception 'Archive all rooms using this sharing type before archiving it'
        using errcode = '55000';
    end if;
  end if;
  execute format(
    'update public.%I set archived_at = clock_timestamp()
     where id = $1 and property_id = $2 and archived_at is null',
    v_table
  ) using p_id, p_property_id;
  get diagnostics v_updated = row_count;
  if v_updated <> 1 then
    raise exception 'Inventory not found or already archived';
  end if;
end;
$$;

-- Fix: nearbyFacilities alias precedence in public detail.
-- Canonical snake_case nearby_facilities must take precedence over stale
-- camelCase nearbyFacilities alias from legacy snapshots.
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
      'serviceTimings', coalesce(
        v_snapshot -> 'service_timings',
        v_snapshot -> 'serviceTimings',
        '[]'::jsonb
      ),
      -- snake_case key takes precedence; camelCase alias is legacy fallback only.
      'nearbyFacilities', coalesce(
        v_snapshot -> 'nearby_facilities',
        v_snapshot -> 'nearbyFacilities',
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

revoke all on function public.owner_save_property_draft_v5_compat_v1(uuid,uuid,jsonb)
  from public, anon, authenticated;
revoke all on function public.owner_save_property_draft_v5(uuid,uuid,jsonb)
  from public, anon, authenticated;
revoke all on function public._owner_save_property_module_non_food_v1(uuid,text,uuid,jsonb,timestamptz)
  from public, anon, authenticated;
revoke all on function public.owner_save_property_module_v1(uuid,text,uuid,jsonb,timestamptz)
  from public, anon;
grant execute on function public.owner_save_property_module_v1(uuid,text,uuid,jsonb,timestamptz)
  to authenticated;
revoke all on function public.owner_save_property_food_module_v1(uuid,uuid,jsonb,timestamptz)
  from public, anon;
grant execute on function public.owner_save_property_food_module_v1(uuid,uuid,jsonb,timestamptz)
  to authenticated;
revoke all on function public.get_public_property_inventory_v2(uuid) from public;
grant execute on function public.get_public_property_inventory_v2(uuid) to anon, authenticated;
revoke all on function public.get_public_property_inventory_v1(uuid) from public;
grant execute on function public.get_public_property_inventory_v1(uuid) to anon, authenticated;
revoke all on function public.owner_create_inventory_beds_v1(uuid,uuid,integer,text)
  from public, anon, authenticated;
grant execute on function public.owner_create_inventory_beds_v1(uuid,uuid,integer,text)
  to authenticated;
revoke all on function public.owner_save_inventory_bed_v1(uuid,uuid,jsonb)
  from public, anon, authenticated;
grant execute on function public.owner_save_inventory_bed_v1(uuid,uuid,jsonb)
  to authenticated;
revoke all on function public.owner_archive_inventory_v1(uuid,text,uuid)
  from public, anon, authenticated;
grant execute on function public.owner_archive_inventory_v1(uuid,text,uuid)
  to authenticated;
revoke all on function public.get_public_property_detail_v4(uuid) from public;
grant execute on function public.get_public_property_detail_v4(uuid) to anon, authenticated;

notify pgrst, 'reload schema';
commit;
