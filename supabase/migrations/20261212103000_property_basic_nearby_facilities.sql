begin;

alter table public.properties
  add column if not exists accommodation_type text,
  add column if not exists established_year smallint,
  add column if not exists managed_by text,
  add column if not exists whatsapp_contact text,
  add column if not exists preferred_contact_hours text,
  add column if not exists property_visiting_hours text;

alter table public.properties
  drop constraint if exists properties_accommodation_type_check,
  drop constraint if exists properties_established_year_check,
  drop constraint if exists properties_managed_by_check,
  drop constraint if exists properties_whatsapp_contact_check,
  drop constraint if exists properties_preferred_contact_hours_length,
  drop constraint if exists properties_visiting_hours_length,
  add constraint properties_accommodation_type_check check (
    accommodation_type is null or accommodation_type in ('PG', 'HOSTEL', 'CO_LIVING')
  ),
  add constraint properties_established_year_check check (
    established_year is null or established_year between 1900 and 2100
  ),
  add constraint properties_managed_by_check check (
    managed_by is null or managed_by in ('OWNER', 'MANAGER')
  ),
  add constraint properties_whatsapp_contact_check check (
    whatsapp_contact is null or whatsapp_contact ~ '^\+91[6-9][0-9]{9}$'
  ),
  add constraint properties_preferred_contact_hours_length check (
    preferred_contact_hours is null or char_length(preferred_contact_hours) between 1 and 100
  ),
  add constraint properties_visiting_hours_length check (
    property_visiting_hours is null or char_length(property_visiting_hours) between 1 and 100
  );

alter table public.property_locations
  add column if not exists building_door_number text,
  add column if not exists road_access_type text;

alter table public.property_locations
  drop constraint if exists property_location_building_door_number_length,
  drop constraint if exists property_location_road_access_type_check,
  add constraint property_location_building_door_number_length check (
    building_door_number is null or char_length(building_door_number) between 1 and 120
  ),
  add constraint property_location_road_access_type_check check (
    road_access_type is null or road_access_type in ('MAIN_ROAD', 'INTERIOR_ROAD')
  );

create table if not exists public.nearby_facilities_master (
  facility_code text primary key,
  facility_name text not null unique,
  display_order integer not null default 0,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

insert into public.nearby_facilities_master (facility_code, facility_name, display_order)
values
  ('BUS_STOP', 'Bus stop', 10),
  ('RAILWAY_STATION', 'Railway station', 20),
  ('METRO_STATION', 'Metro station', 30),
  ('SUPERMARKET', 'Supermarket', 40),
  ('HOSPITAL', 'Hospital', 50),
  ('MEDICAL_STORE', 'Medical store', 60),
  ('COLLEGE_OR_UNIVERSITY', 'College or university', 70),
  ('IT_PARK_OR_OFFICE_AREA', 'IT park or office area', 80),
  ('ATM_OR_BANK', 'ATM or bank', 90),
  ('RESTAURANTS', 'Restaurants', 100)
on conflict (facility_code) do update set
  facility_name = excluded.facility_name,
  display_order = excluded.display_order,
  is_active = true,
  updated_at = now();

create table if not exists public.property_nearby_facilities (
  property_id uuid not null references public.properties(id) on delete cascade,
  facility_code text not null references public.nearby_facilities_master(facility_code),
  distance_code text not null check (
    distance_code in (
      'WITHIN_500M',
      'FROM_500M_TO_1KM',
      'FROM_1KM_TO_3KM',
      'FROM_3KM_TO_5KM',
      'ABOVE_5KM',
      'NOT_SPECIFIED'
    )
  ),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (property_id, facility_code)
);

create index if not exists property_nearby_facilities_distance_idx
  on public.property_nearby_facilities(distance_code, facility_code);

alter table public.property_nearby_facilities enable row level security;
revoke all on table public.nearby_facilities_master, public.property_nearby_facilities
  from public, anon, authenticated;
grant select on table public.nearby_facilities_master to anon, authenticated;
grant all on table public.property_nearby_facilities to service_role;

create or replace function public.get_active_nearby_facilities()
returns table (
  facility_code text,
  facility_name text,
  display_order integer
)
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select m.facility_code, m.facility_name, m.display_order
  from public.nearby_facilities_master m
  where m.is_active
  order by m.display_order, m.facility_name;
$$;

create or replace function public.property_nearby_facilities_payload(p_property_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select coalesce(jsonb_agg(jsonb_build_object(
    'facilityCode', f.facility_code,
    'facilityName', m.facility_name,
    'distanceCode', f.distance_code
  ) order by m.display_order, m.facility_code), '[]'::jsonb)
  from public.property_nearby_facilities f
  join public.nearby_facilities_master m on m.facility_code = f.facility_code
  where f.property_id = p_property_id;
$$;

create or replace function public.property_registration_payload(p_property_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select jsonb_build_object(
    'accommodationType', p.accommodation_type,
    'establishedYear', p.established_year,
    'managedBy', p.managed_by,
    'whatsappContact', p.whatsapp_contact,
    'preferredContactHours', p.preferred_contact_hours,
    'propertyVisitingHours', p.property_visiting_hours,
    'location', (
      select jsonb_build_object(
        'country', l.country,
        'state', l.state,
        'city', l.city,
        'locality', l.locality,
        'completeAddress', l.complete_address,
        'buildingDoorNumber', l.building_door_number,
        'pinCode', l.pin_code,
        'landmark', l.landmark,
        'latitude', l.latitude,
        'longitude', l.longitude,
        'gpsAccuracyMeters', l.gps_accuracy_meters,
        'locationSource', l.location_source,
        'locationCapturedAt', l.location_captured_at,
        'roadAccessType', l.road_access_type,
        'verificationStatus', l.verification_status
      )
      from public.property_locations l
      where l.property_id = p.id
    ),
    'nearbyFacilities', public.property_nearby_facilities_payload(p.id)
  )
  from public.properties p
  where p.id = p_property_id;
$$;

create or replace function public.owner_save_property_draft_v3(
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
  v_nearby jsonb := coalesce(p_data -> 'nearby_facilities', '[]'::jsonb);
  v_accommodation_type text := nullif(btrim(p_data ->> 'accommodation_type'), '');
  v_established_year smallint;
  v_managed_by text := nullif(btrim(p_data ->> 'managed_by'), '');
  v_whatsapp text := nullif(btrim(p_data ->> 'whatsapp_contact'), '');
  v_preferred_hours text := nullif(btrim(p_data ->> 'preferred_contact_hours'), '');
  v_visiting_hours text := nullif(btrim(p_data ->> 'property_visiting_hours'), '');
  v_building_door text := nullif(btrim(p_data #>> '{location,building_door_number}'), '');
  v_road_access text := nullif(btrim(p_data #>> '{location,road_access_type}'), '');
  v_entry jsonb;
  v_facility_code text;
  v_distance_code text;
  v_seen text[] := array[]::text[];
begin
  if p_data is null or jsonb_typeof(p_data) <> 'object'
    or jsonb_typeof(v_nearby) <> 'array' then
    raise exception 'Property registration data is invalid' using errcode = '22023';
  end if;
  if v_accommodation_type is not null
    and v_accommodation_type not in ('PG', 'HOSTEL', 'CO_LIVING') then
    raise exception 'Accommodation type is invalid' using errcode = '22023';
  end if;
  if v_managed_by is not null and v_managed_by not in ('OWNER', 'MANAGER') then
    raise exception 'Managed-by value is invalid' using errcode = '22023';
  end if;
  if p_data ->> 'established_year' is not null
    and p_data ->> 'established_year' !~ '^[0-9]{4}$' then
    raise exception 'Established year is invalid' using errcode = '22023';
  end if;
  v_established_year := nullif(p_data ->> 'established_year', '')::smallint;
  if v_established_year is not null and v_established_year not between 1900 and 2100 then
    raise exception 'Established year is invalid' using errcode = '22023';
  end if;
  if v_whatsapp is not null and v_whatsapp !~ '^\+91[6-9][0-9]{9}$' then
    raise exception 'WhatsApp contact is invalid' using errcode = '22023';
  end if;
  if (v_preferred_hours is not null and char_length(v_preferred_hours) > 100)
    or (v_visiting_hours is not null and char_length(v_visiting_hours) > 100)
    or (v_building_door is not null and char_length(v_building_door) > 120)
    or (v_road_access is not null and v_road_access not in ('MAIN_ROAD', 'INTERIOR_ROAD')) then
    raise exception 'Property registration fields exceed their limits' using errcode = '22023';
  end if;
  if jsonb_array_length(v_nearby) > 10 then
    raise exception 'No more than ten nearby facilities may be saved' using errcode = '22023';
  end if;

  for v_entry in select value from jsonb_array_elements(v_nearby)
  loop
    if jsonb_typeof(v_entry) <> 'object' then
      raise exception 'Nearby facility data is invalid' using errcode = '22023';
    end if;
    v_facility_code := nullif(v_entry ->> 'facility_code', '');
    v_distance_code := nullif(v_entry ->> 'distance_code', '');
    if v_facility_code is null
      or v_distance_code is null
      or v_distance_code not in (
        'WITHIN_500M',
        'FROM_500M_TO_1KM',
        'FROM_1KM_TO_3KM',
        'FROM_3KM_TO_5KM',
        'ABOVE_5KM',
        'NOT_SPECIFIED'
      )
      or v_facility_code = any(v_seen)
      or not exists (
        select 1
        from public.nearby_facilities_master m
        where m.facility_code = v_facility_code and m.is_active
      ) then
      raise exception 'Nearby facility data is invalid' using errcode = '22023';
    end if;
    v_seen := array_append(v_seen, v_facility_code);
  end loop;

  v_property_id := public.owner_save_property_draft_v2(
    p_property_id,
    p_draft_request_id,
    p_data
  );

  update public.properties
  set accommodation_type = v_accommodation_type,
      established_year = v_established_year,
      managed_by = v_managed_by,
      whatsapp_contact = v_whatsapp,
      preferred_contact_hours = v_preferred_hours,
      property_visiting_hours = v_visiting_hours
  where id = v_property_id;

  update public.property_locations
  set building_door_number = v_building_door,
      road_access_type = v_road_access
  where property_id = v_property_id;

  delete from public.property_nearby_facilities
  where property_id = v_property_id;
  for v_entry in select value from jsonb_array_elements(v_nearby)
  loop
    insert into public.property_nearby_facilities(property_id, facility_code, distance_code)
    values (
      v_property_id,
      v_entry ->> 'facility_code',
      v_entry ->> 'distance_code'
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

revoke all on function public.get_active_nearby_facilities() from public;
revoke all on function public.property_nearby_facilities_payload(uuid) from public, anon, authenticated;
revoke all on function public.property_registration_payload(uuid) from public, anon, authenticated;
revoke all on function public.owner_save_property_draft_v3(uuid,uuid,jsonb) from public, anon;
revoke all on function public.owner_list_properties_v2(integer,integer,uuid) from public, anon, authenticated;

grant execute on function public.get_active_nearby_facilities() to anon, authenticated;
grant execute on function public.owner_save_property_draft_v3(uuid,uuid,jsonb) to authenticated;
grant execute on function public.owner_list_properties_v2(integer,integer,uuid) to authenticated;

notify pgrst, 'reload schema';
commit;
