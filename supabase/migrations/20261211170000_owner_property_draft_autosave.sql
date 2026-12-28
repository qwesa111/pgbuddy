begin;

alter table public.properties
  alter column property_name drop not null,
  alter column property_category drop not null,
  alter column contact_person_name drop not null,
  alter column primary_mobile drop not null;

alter table public.properties
  drop constraint if exists properties_name_length,
  drop constraint if exists properties_contact_length,
  drop constraint if exists properties_category_required_when_submitted,
  drop constraint if exists properties_primary_mobile_check,
  drop constraint if exists properties_alternate_mobile_check;

alter table public.properties
  add constraint properties_name_length check (
    (approval_status in ('DRAFT', 'CORRECTIONS_REQUIRED')
      and (property_name is null or char_length(btrim(property_name)) between 1 and 100))
    or (approval_status not in ('DRAFT', 'CORRECTIONS_REQUIRED')
      and property_name is not null and char_length(btrim(property_name)) between 2 and 100)
  ),
  add constraint properties_contact_length check (
    (approval_status in ('DRAFT', 'CORRECTIONS_REQUIRED')
      and (contact_person_name is null or char_length(btrim(contact_person_name)) between 1 and 100))
    or (approval_status not in ('DRAFT', 'CORRECTIONS_REQUIRED')
      and contact_person_name is not null and char_length(btrim(contact_person_name)) between 2 and 100)
  ),
  add constraint properties_category_required_when_submitted check (
    approval_status in ('DRAFT', 'CORRECTIONS_REQUIRED') or property_category is not null
  ),
  add constraint properties_primary_mobile_check check (
    (approval_status in ('DRAFT', 'CORRECTIONS_REQUIRED')
      and (primary_mobile is null or char_length(primary_mobile) between 1 and 20))
    or (approval_status not in ('DRAFT', 'CORRECTIONS_REQUIRED')
      and primary_mobile is not null and primary_mobile ~ '^\+91[6-9][0-9]{9}$')
  ),
  add constraint properties_alternate_mobile_check check (
    alternate_mobile is null
    or (approval_status in ('DRAFT', 'CORRECTIONS_REQUIRED') and char_length(alternate_mobile) between 1 and 20)
    or (approval_status not in ('DRAFT', 'CORRECTIONS_REQUIRED') and alternate_mobile ~ '^\+91[6-9][0-9]{9}$')
  );

create or replace function public.owner_save_property_draft(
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
  v_property_id uuid := p_property_id;
  v_property public.properties;
  v_food jsonb := coalesce(p_data -> 'food', '{}'::jsonb);
  v_amenities jsonb := coalesce(p_data -> 'amenity_codes', '[]'::jsonb);
  v_property_name text := nullif(btrim(p_data ->> 'property_name'), '');
  v_contact_name text := nullif(btrim(p_data ->> 'contact_person_name'), '');
  v_primary_mobile text := nullif(btrim(p_data ->> 'primary_mobile'), '');
  v_alternate_mobile text := nullif(btrim(p_data ->> 'alternate_mobile'), '');
  v_category text := nullif(p_data ->> 'property_category', '');
  v_description text := coalesce(p_data ->> 'description', '');
begin
  if v_user_id is null or p_data is null or jsonb_typeof(p_data) <> 'object' then
    raise exception 'Invalid property draft request' using errcode = '22023';
  end if;
  if not exists (
    select 1 from public.user_roles r
    join public.profiles p on p.id = r.user_id
    where r.user_id = v_user_id and r.role = 'OWNER'
      and p.registration_status = 'COMPLETED' and p.account_status = 'ACTIVE'
  ) then
    raise exception 'Active Owner account required' using errcode = '42501';
  end if;
  if p_draft_request_id is null then
    raise exception 'Draft request id is required' using errcode = '22023';
  end if;
  if (v_property_name is not null and char_length(v_property_name) > 100)
    or (v_contact_name is not null and char_length(v_contact_name) > 100)
    or (v_category is not null and v_category not in ('Men''s PG', 'Women''s PG', 'Co-living'))
    or (v_primary_mobile is not null and char_length(v_primary_mobile) > 20)
    or (v_alternate_mobile is not null and char_length(v_alternate_mobile) > 20)
    or char_length(v_description) > 2000 then
    raise exception 'Property draft fields exceed their allowed lengths' using errcode = '22023';
  end if;
  if jsonb_typeof(v_amenities) <> 'array' then
    raise exception 'Property facilities are invalid' using errcode = '22023';
  end if;
  if jsonb_array_length(v_amenities) > 40 then
    raise exception 'Property facilities are invalid' using errcode = '22023';
  end if;
  if jsonb_typeof(v_food) <> 'object' then
    raise exception 'Food settings are invalid' using errcode = '22023';
  end if;

  if v_property_id is null then
    insert into public.properties (
      creation_request_id, owner_id, property_name, property_category,
      contact_person_name, primary_mobile, alternate_mobile, description
    )
    values (
      p_draft_request_id, v_user_id, v_property_name, v_category,
      v_contact_name, v_primary_mobile, v_alternate_mobile, v_description
    )
    on conflict (creation_request_id) do nothing
    returning id into v_property_id;
    if v_property_id is null then
      select p.id into v_property_id
      from public.properties p
      where p.creation_request_id = p_draft_request_id and p.owner_id = v_user_id;
      if v_property_id is null then
        raise exception 'Draft request id is already in use' using errcode = '23505';
      end if;
    else
      insert into public.property_status_history (
        property_id, actor_user_id, action_type, previous_status, new_status
      ) values (v_property_id, v_user_id, 'DRAFT_CREATED', 'DRAFT', 'DRAFT');
    end if;
  end if;

  select * into v_property
  from public.properties p
  where p.id = v_property_id and p.owner_id = v_user_id
    and p.deleted_at is null
    and p.approval_status in ('DRAFT', 'CORRECTIONS_REQUIRED')
  for update;
  if not found then
    raise exception 'Property is not editable' using errcode = '42501';
  end if;

  update public.properties set
    property_name = v_property_name,
    property_category = v_category,
    contact_person_name = v_contact_name,
    primary_mobile = v_primary_mobile,
    alternate_mobile = v_alternate_mobile,
    description = v_description
  where id = v_property_id;

  insert into public.property_locations (
    property_id, country, state, city, locality, complete_address, pin_code,
    landmark, latitude, longitude, gps_accuracy_meters, location_source, location_captured_at
  ) values (
    v_property_id, 'India', nullif(btrim(p_data #>> '{location,state}'), ''),
    nullif(btrim(p_data #>> '{location,city}'), ''),
    nullif(btrim(p_data #>> '{location,locality}'), ''),
    nullif(btrim(p_data #>> '{location,complete_address}'), ''),
    nullif(p_data #>> '{location,pin_code}', ''),
    nullif(btrim(p_data #>> '{location,landmark}'), ''),
    nullif(p_data #>> '{location,latitude}', '')::double precision,
    nullif(p_data #>> '{location,longitude}', '')::double precision,
    nullif(p_data #>> '{location,gps_accuracy_meters}', '')::double precision,
    nullif(p_data #>> '{location,location_source}', ''),
    nullif(p_data #>> '{location,location_captured_at}', '')::timestamptz
  )
  on conflict (property_id) do update set
    country = excluded.country,
    state = excluded.state,
    city = excluded.city,
    locality = excluded.locality,
    complete_address = excluded.complete_address,
    pin_code = excluded.pin_code,
    landmark = excluded.landmark,
    latitude = excluded.latitude,
    longitude = excluded.longitude,
    gps_accuracy_meters = excluded.gps_accuracy_meters,
    location_source = excluded.location_source,
    location_captured_at = excluded.location_captured_at;

  delete from public.property_amenities pa where pa.property_id = v_property_id;
  insert into public.property_amenities(property_id, amenity_id)
  select v_property_id, am.id
  from public.amenities_master am
  join jsonb_array_elements_text(v_amenities) a(code) on a.code = am.amenity_code
  where am.is_active;
  if (select count(*) from jsonb_array_elements_text(v_amenities)) <>
    (select count(*) from public.property_amenities pa where pa.property_id = v_property_id) then
    raise exception 'An unsupported facility was selected' using errcode = '22023';
  end if;

  insert into public.property_food_settings (
    property_id, food_available, vegetarian_available, non_vegetarian_available,
    food_carriage_available, self_cooking_available
  ) values (
    v_property_id,
    coalesce((v_food ->> 'food_available')::boolean, false),
    coalesce((v_food ->> 'vegetarian_available')::boolean, false),
    coalesce((v_food ->> 'non_vegetarian_available')::boolean, false),
    coalesce((v_food ->> 'food_carriage_available')::boolean, false),
    coalesce((v_food ->> 'self_cooking_available')::boolean, false)
  )
  on conflict (property_id) do update set
    food_available = excluded.food_available,
    vegetarian_available = excluded.vegetarian_available,
    non_vegetarian_available = excluded.non_vegetarian_available,
    food_carriage_available = excluded.food_carriage_available,
    self_cooking_available = excluded.self_cooking_available;

  return v_property_id;
end;
$$;

create or replace function public.owner_find_property_draft(p_draft_request_id uuid)
returns uuid
language sql
stable
security definer
set search_path = pg_catalog, public, auth
as $$
  select p.id
  from public.properties p
  join public.user_roles r on r.user_id = p.owner_id and r.role = 'OWNER'
  join public.profiles pr on pr.id = p.owner_id
  where auth.uid() = p.owner_id
    and p.creation_request_id = p_draft_request_id
    and p.deleted_at is null
    and p.approval_status in ('DRAFT', 'CORRECTIONS_REQUIRED')
    and pr.registration_status = 'COMPLETED'
    and pr.account_status = 'ACTIVE'
  limit 1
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
  select count(*), count(*) filter (where ph.is_cover)
    into v_photo_count, v_cover_count
  from public.property_photos ph
  where ph.property_id = p_property_id and ph.upload_status = 'VERIFIED';
  if v_photo_count < 7 or v_photo_count > 15 or v_cover_count <> 1 then
    raise exception 'Submit at least seven verified photos and select exactly one cover photo' using errcode = '22023';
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
  ) values (p_property_id, v_user_id, 'SUBMITTED', 'DRAFT', v_new_status);
  return v_property.current_submission_version;
end;
$$;

revoke all on function public.owner_find_property_draft(uuid) from public, anon;
grant execute on function public.owner_find_property_draft(uuid) to authenticated;

commit;
