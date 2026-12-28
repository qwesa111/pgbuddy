begin;

do $$
declare
  v_existing_objects text;
begin
  select string_agg(format('%I', c.relname), ', ' order by c.relname)
    into v_existing_objects
  from pg_class c
  join pg_namespace n on n.oid = c.relnamespace
  where n.nspname = 'public'
    and c.relname in (
      'property_code_seq',
      'properties',
      'property_locations',
      'property_photos',
      'amenities_master',
      'property_amenities',
      'property_food_settings',
      'property_verification_requests',
      'property_status_history',
      'property_media_rate_limits'
    );
  if v_existing_objects is not null then
    raise exception 'Phase 2 property objects already exist: %. Inspect supabase/inspect_phase2_schema.sql and reconcile the existing schema before applying this migration.',
      v_existing_objects;
  end if;
end;
$$;

create sequence if not exists public.property_code_seq;

create table if not exists public.properties (
  id uuid primary key default gen_random_uuid(),
  property_code text not null unique default (
    'PG-' || to_char(now(), 'YYYY') || '-' || lpad(nextval('public.property_code_seq')::text, 6, '0')
  ),
  creation_request_id uuid not null unique,
  owner_id uuid not null references public.owner_profiles(user_id),
  property_name text not null,
  property_category text not null check (property_category in ('Men''s PG', 'Women''s PG', 'Co-living')),
  contact_person_name text not null,
  primary_mobile text not null check (primary_mobile ~ '^\+91[6-9][0-9]{9}$'),
  alternate_mobile text check (alternate_mobile is null or alternate_mobile ~ '^\+91[6-9][0-9]{9}$'),
  description text not null default '',
  approval_status text not null default 'DRAFT'
    check (approval_status in ('DRAFT', 'PENDING_APPROVAL', 'UNDER_REVIEW', 'CORRECTIONS_REQUIRED', 'RESUBMITTED', 'APPROVED', 'REJECTED', 'SUSPENDED')),
  listing_status text not null default 'NOT_LISTED'
    check (listing_status in ('NOT_LISTED', 'PUBLISHED', 'UNPUBLISHED', 'SUSPENDED')),
  publication_status text not null default 'NOT_PUBLISHED'
    check (publication_status in ('NOT_PUBLISHED', 'PUBLISHING', 'PUBLISHED', 'FAILED', 'UNPUBLISHING')),
  current_submission_version integer not null default 0 check (current_submission_version >= 0),
  submitted_at timestamptz,
  approved_at timestamptz,
  deleted_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint properties_name_length check (char_length(btrim(property_name)) between 2 and 100),
  constraint properties_contact_length check (char_length(btrim(contact_person_name)) between 2 and 100),
  constraint properties_description_length check (char_length(description) <= 2000)
);

create table if not exists public.property_locations (
  property_id uuid primary key references public.properties(id),
  country text not null default 'India' check (country = 'India'),
  state text,
  city text,
  locality text,
  complete_address text,
  pin_code text,
  landmark text,
  latitude double precision,
  longitude double precision,
  gps_accuracy_meters double precision,
  location_source text check (location_source is null or location_source in ('GPS', 'MANUAL')),
  location_captured_at timestamptz,
  verification_status text not null default 'NOT_SUBMITTED'
    check (verification_status in ('NOT_SUBMITTED', 'PENDING_VERIFICATION', 'VERIFIED', 'CORRECTIONS_REQUIRED', 'REJECTED', 'REVERIFICATION_REQUIRED')),
  verified_at timestamptz,
  verified_by uuid references public.profiles(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint property_location_pin_code check (pin_code is null or pin_code ~ '^[0-9]{6}$'),
  constraint property_location_latitude check (latitude is null or latitude between -90 and 90),
  constraint property_location_longitude check (longitude is null or longitude between -180 and 180),
  constraint property_location_coordinate_pair check ((latitude is null) = (longitude is null)),
  constraint property_location_accuracy check (gps_accuracy_meters is null or gps_accuracy_meters >= 0),
  constraint property_location_state_length check (state is null or char_length(state) <= 80),
  constraint property_location_city_length check (city is null or char_length(city) <= 80),
  constraint property_location_locality_length check (locality is null or char_length(locality) <= 120),
  constraint property_location_address_length check (complete_address is null or char_length(complete_address) <= 500),
  constraint property_location_landmark_length check (landmark is null or char_length(landmark) <= 160)
);

create table if not exists public.property_photos (
  id uuid primary key default gen_random_uuid(),
  property_id uuid not null references public.properties(id),
  storage_provider text not null default 'CLOUDFLARE_R2' check (storage_provider = 'CLOUDFLARE_R2'),
  bucket_name text not null,
  object_key text not null unique,
  public_object_key text unique,
  media_url text,
  content_type text not null check (content_type in ('image/jpeg', 'image/png', 'image/webp')),
  file_size_bytes bigint not null check (file_size_bytes between 1 and 10485760),
  image_width integer check (image_width is null or image_width between 1 and 12000),
  image_height integer check (image_height is null or image_height between 1 and 12000),
  checksum text,
  sort_order integer not null default 0 check (sort_order >= 0),
  is_cover boolean not null default false,
  upload_status text not null default 'PENDING'
    check (upload_status in ('PENDING', 'VERIFIED', 'FAILED', 'DELETE_PENDING', 'DELETED')),
  created_by uuid not null references public.profiles(id),
  created_at timestamptz not null default now(),
  verified_at timestamptz
);

create table if not exists public.amenities_master (
  id bigint generated always as identity primary key,
  amenity_code text not null unique,
  amenity_name text not null unique,
  category text not null check (category in ('GENERAL', 'SAFETY')),
  icon_name text not null,
  display_order integer not null default 0,
  is_active boolean not null default true
);

create table if not exists public.property_amenities (
  property_id uuid not null references public.properties(id),
  amenity_id bigint not null references public.amenities_master(id),
  created_at timestamptz not null default now(),
  primary key (property_id, amenity_id)
);

create table if not exists public.property_food_settings (
  property_id uuid primary key references public.properties(id),
  food_available boolean not null default false,
  vegetarian_available boolean not null default false,
  non_vegetarian_available boolean not null default false,
  food_carriage_available boolean not null default false,
  self_cooking_available boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint food_choices_require_food check (
    food_available or not (
      vegetarian_available or non_vegetarian_available or food_carriage_available
    )
  )
);

create table if not exists public.property_verification_requests (
  id uuid primary key default gen_random_uuid(),
  property_id uuid not null references public.properties(id),
  submitted_by uuid not null references public.profiles(id),
  submission_version integer not null check (submission_version > 0),
  submitted_at timestamptz not null default now(),
  review_status text not null check (review_status in ('PENDING_APPROVAL', 'UNDER_REVIEW', 'CORRECTIONS_REQUIRED', 'RESUBMITTED', 'APPROVED', 'REJECTED', 'SUSPENDED')),
  reviewed_by uuid references public.profiles(id),
  reviewed_at timestamptz,
  review_reason text,
  correction_notes text,
  submission_snapshot jsonb not null,
  unique (property_id, submission_version),
  constraint property_review_reason_length check (review_reason is null or char_length(review_reason) <= 1000),
  constraint property_correction_notes_length check (correction_notes is null or char_length(correction_notes) <= 2000)
);

create table if not exists public.property_status_history (
  id bigint generated always as identity primary key,
  property_id uuid not null references public.properties(id),
  actor_user_id uuid not null references public.profiles(id),
  action_type text not null,
  previous_status text not null,
  new_status text not null,
  reason text,
  created_at timestamptz not null default now(),
  constraint property_history_reason_length check (reason is null or char_length(reason) <= 2000)
);

create table if not exists public.property_media_rate_limits (
  user_id uuid not null references public.profiles(id),
  action text not null,
  window_started_at timestamptz not null,
  request_count integer not null check (request_count >= 0),
  primary key (user_id, action)
);

insert into public.amenities_master (amenity_code, amenity_name, category, icon_name, display_order)
values
  ('WIFI', 'Wi-Fi', 'GENERAL', 'wifi', 10),
  ('HOT_WATER', 'Hot water', 'GENERAL', 'droplets', 20),
  ('POWER_BACKUP', 'Power backup', 'GENERAL', 'zap', 30),
  ('LIFT', 'Lift', 'GENERAL', 'arrow-up-down', 40),
  ('PARKING', 'Parking', 'GENERAL', 'bike', 50),
  ('WASHING_MACHINE', 'Washing machine', 'GENERAL', 'washing-machine', 60),
  ('DRINKING_WATER', 'Drinking water', 'GENERAL', 'glass-water', 70),
  ('HOUSEKEEPING', 'Housekeeping', 'GENERAL', 'sparkles', 80),
  ('CCTV_COMMON', 'CCTV in common areas', 'SAFETY', 'cctv', 110),
  ('SECURITY_GUARD', 'Security guard', 'SAFETY', 'shield-check', 120),
  ('FIRE_SAFETY', 'Fire safety facilities', 'SAFETY', 'fire-extinguisher', 130),
  ('CONTROLLED_ENTRY', 'Controlled entry', 'SAFETY', 'lock-keyhole', 140)
on conflict (amenity_code) do nothing;

create index if not exists properties_owner_created_idx on public.properties(owner_id, created_at desc) where deleted_at is null;
create index if not exists properties_status_submitted_idx on public.properties(approval_status, submitted_at desc) where deleted_at is null;
create index if not exists properties_city_category_idx on public.properties(property_category, id) where deleted_at is null;
create index if not exists property_locations_city_locality_idx on public.property_locations(city, locality);
create index if not exists property_locations_verification_idx on public.property_locations(verification_status, city);
create index if not exists property_photos_property_sort_idx on public.property_photos(property_id, sort_order);
create index if not exists property_photos_status_idx on public.property_photos(property_id, upload_status);
create unique index if not exists property_photos_one_cover_idx on public.property_photos(property_id) where is_cover and upload_status = 'VERIFIED';
create unique index if not exists property_photos_unique_verified_checksum_idx on public.property_photos(property_id, checksum)
  where checksum is not null and upload_status = 'VERIFIED';
create index if not exists property_verification_requests_submitted_idx on public.property_verification_requests(submitted_at desc);
create index if not exists property_status_history_property_idx on public.property_status_history(property_id, created_at desc);

create or replace function public.touch_property_updated_at()
returns trigger
language plpgsql
set search_path = pg_catalog, public
as $$
begin
  new.updated_at := now();
  return new;
end;
$$;

drop trigger if exists properties_touch_updated_at on public.properties;
create trigger properties_touch_updated_at before update on public.properties
for each row execute function public.touch_property_updated_at();

drop trigger if exists property_locations_touch_updated_at on public.property_locations;
create trigger property_locations_touch_updated_at before update on public.property_locations
for each row execute function public.touch_property_updated_at();

drop trigger if exists property_food_settings_touch_updated_at on public.property_food_settings;
create trigger property_food_settings_touch_updated_at before update on public.property_food_settings
for each row execute function public.touch_property_updated_at();

create or replace function public.prevent_property_history_mutation()
returns trigger
language plpgsql
set search_path = pg_catalog, public
as $$
begin
  raise exception 'Property status history is append-only';
end;
$$;

drop trigger if exists property_status_history_immutable on public.property_status_history;
create trigger property_status_history_immutable before update or delete on public.property_status_history
for each row execute function public.prevent_property_history_mutation();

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
  if char_length(btrim(coalesce(p_data ->> 'property_name', ''))) not between 2 and 100
    or char_length(btrim(coalesce(p_data ->> 'contact_person_name', ''))) not between 2 and 100
    or coalesce(p_data ->> 'property_category', '') not in ('Men''s PG', 'Women''s PG', 'Co-living')
    or coalesce(p_data ->> 'primary_mobile', '') !~ '^\+91[6-9][0-9]{9}$'
    or char_length(coalesce(p_data ->> 'alternate_mobile', '')) > 0
      and (p_data ->> 'alternate_mobile') !~ '^\+91[6-9][0-9]{9}$'
    or char_length(coalesce(p_data ->> 'description', '')) > 2000 then
    raise exception 'Property basic details are invalid' using errcode = '22023';
  end if;
  if jsonb_typeof(v_amenities) <> 'array' or jsonb_array_length(v_amenities) > 40 then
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
      p_draft_request_id, v_user_id, btrim(p_data ->> 'property_name'),
      p_data ->> 'property_category', btrim(p_data ->> 'contact_person_name'),
      p_data ->> 'primary_mobile', nullif(p_data ->> 'alternate_mobile', ''),
      coalesce(p_data ->> 'description', '')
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
    property_name = btrim(p_data ->> 'property_name'),
    property_category = p_data ->> 'property_category',
    contact_person_name = btrim(p_data ->> 'contact_person_name'),
    primary_mobile = p_data ->> 'primary_mobile',
    alternate_mobile = nullif(p_data ->> 'alternate_mobile', ''),
    description = coalesce(p_data ->> 'description', '')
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

create or replace function public.owner_list_properties(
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
        and (p_property_id is null or p.id = p_property_id)
    )
  ) into v_result
  from (
    select
      p.created_at,
      jsonb_build_object(
        'id', p.id, 'propertyCode', p.property_code, 'propertyName', p.property_name,
        'propertyCategory', p.property_category, 'contactPersonName', p.contact_person_name,
        'primaryMobile', p.primary_mobile, 'alternateMobile', p.alternate_mobile,
        'description', p.description, 'approvalStatus', p.approval_status,
        'listingStatus', p.listing_status, 'publicationStatus', p.publication_status,
        'submittedAt', p.submitted_at, 'approvedAt', p.approved_at,
        'submissionVersion', p.current_submission_version, 'createdAt', p.created_at,
        'location', (
          select jsonb_build_object(
            'country', l.country, 'state', l.state, 'city', l.city,
            'locality', l.locality, 'completeAddress', l.complete_address,
            'pinCode', l.pin_code, 'landmark', l.landmark, 'latitude', l.latitude,
            'longitude', l.longitude, 'gpsAccuracyMeters', l.gps_accuracy_meters,
            'locationSource', l.location_source, 'locationCapturedAt', l.location_captured_at,
            'verificationStatus', l.verification_status
          ) from public.property_locations l where l.property_id = p.id
        ),
        'amenities', (
          select coalesce(jsonb_agg(jsonb_build_object('code', am.amenity_code, 'name', am.amenity_name) order by am.display_order), '[]'::jsonb)
          from public.property_amenities pa join public.amenities_master am on am.id = pa.amenity_id
          where pa.property_id = p.id
        ),
        'food', (
          select jsonb_build_object(
            'foodAvailable', f.food_available, 'vegetarianAvailable', f.vegetarian_available,
            'nonVegetarianAvailable', f.non_vegetarian_available,
            'foodCarriageAvailable', f.food_carriage_available,
            'selfCookingAvailable', f.self_cooking_available
          ) from public.property_food_settings f where f.property_id = p.id
        ),
        'photos', (
          select coalesce(jsonb_agg(jsonb_build_object(
            'id', ph.id, 'objectKey', ph.object_key, 'mediaUrl', ph.media_url,
            'contentType', ph.content_type, 'fileSizeBytes', ph.file_size_bytes,
            'imageWidth', ph.image_width, 'imageHeight', ph.image_height,
            'sortOrder', ph.sort_order, 'isCover', ph.is_cover, 'uploadStatus', ph.upload_status
          ) order by ph.sort_order, ph.created_at), '[]'::jsonb)
          from public.property_photos ph
          where ph.property_id = p.id and ph.upload_status <> 'DELETED'
        ),
        'reviewHistory', (
          select coalesce(jsonb_agg(jsonb_build_object(
            'submissionVersion', vr.submission_version, 'reviewStatus', vr.review_status,
            'submittedAt', vr.submitted_at, 'reviewedAt', vr.reviewed_at,
            'reviewReason', vr.review_reason, 'correctionNotes', vr.correction_notes
          ) order by vr.submission_version desc), '[]'::jsonb)
          from public.property_verification_requests vr where vr.property_id = p.id
        )
      ) as item
    from public.properties p
    where p.owner_id = v_user_id and p.deleted_at is null
      and (p_property_id is null or p.id = p_property_id)
    order by p.created_at desc
    limit p_limit offset p_offset
  ) q;
  return coalesce(v_result, jsonb_build_object('items', '[]'::jsonb, 'totalCount', 0));
end;
$$;

create or replace function public.owner_delete_property_draft(p_property_id uuid)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_user_id uuid := auth.uid();
begin
  if v_user_id is null or not exists (
    select 1 from public.user_roles r
    join public.profiles p on p.id = r.user_id
    where r.user_id = v_user_id and r.role = 'OWNER'
      and p.registration_status = 'COMPLETED' and p.account_status = 'ACTIVE'
  ) then
    raise exception 'Active Owner account required' using errcode = '42501';
  end if;
  update public.properties p
  set deleted_at = now()
  where p.id = p_property_id and p.owner_id = v_user_id
    and p.approval_status = 'DRAFT' and p.deleted_at is null;
  if not found then
    raise exception 'Only an owned draft can be deleted' using errcode = '42501';
  end if;
  insert into public.property_status_history(
    property_id, actor_user_id, action_type, previous_status, new_status, reason
  ) values (p_property_id, v_user_id, 'DRAFT_DELETED', 'DRAFT', 'DRAFT', 'Owner deleted draft');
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
  select * into v_location from public.property_locations l where l.property_id = p_property_id;
  if not found
    or nullif(btrim(v_location.state), '') is null
    or nullif(btrim(v_location.city), '') is null
    or nullif(btrim(v_location.locality), '') is null
    or nullif(btrim(v_location.complete_address), '') is null
    or v_location.pin_code !~ '^[0-9]{6}$'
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
  insert into public.property_verification_requests(
    property_id, submitted_by, submission_version, review_status, submission_snapshot
  ) values (
    p_property_id, v_user_id, v_property.current_submission_version, v_new_status, v_snapshot
  );
  insert into public.property_status_history(
    property_id, actor_user_id, action_type, previous_status, new_status
  ) values (p_property_id, v_user_id, 'SUBMITTED', 'DRAFT', v_new_status);
  return v_property.current_submission_version;
end;
$$;

create or replace function public.admin_list_properties(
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
    select p.submitted_at,
      jsonb_build_object(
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
            'completeAddress', l.complete_address, 'pinCode', l.pin_code, 'landmark', l.landmark,
            'latitude', l.latitude, 'longitude', l.longitude, 'gpsAccuracyMeters', l.gps_accuracy_meters,
            'locationSource', l.location_source, 'locationCapturedAt', l.location_captured_at,
            'verificationStatus', l.verification_status
          ) from public.property_locations l where l.property_id = p.id
        ),
        'photoCount', (select count(*) from public.property_photos ph where ph.property_id = p.id and ph.upload_status = 'VERIFIED'),
        'photos', (
          select coalesce(jsonb_agg(jsonb_build_object(
            'id', ph.id, 'objectKey', ph.object_key, 'publicObjectKey', ph.public_object_key,
            'mediaUrl', ph.media_url, 'contentType', ph.content_type,
            'fileSizeBytes', ph.file_size_bytes, 'imageWidth', ph.image_width,
            'imageHeight', ph.image_height, 'sortOrder', ph.sort_order, 'isCover', ph.is_cover,
            'uploadStatus', ph.upload_status
          ) order by ph.sort_order, ph.created_at), '[]'::jsonb)
          from public.property_photos ph where ph.property_id = p.id and ph.upload_status <> 'DELETED'
        ),
        'amenities', (
          select coalesce(jsonb_agg(jsonb_build_object('code', am.amenity_code, 'name', am.amenity_name) order by am.display_order), '[]'::jsonb)
          from public.property_amenities pa join public.amenities_master am on am.id = pa.amenity_id
          where pa.property_id = p.id
        ),
        'food', (
          select to_jsonb(f) from public.property_food_settings f where f.property_id = p.id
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
            'newStatus', h.new_status, 'reason', h.reason, 'actorUserId', h.actor_user_id,
            'createdAt', h.created_at
          ) order by h.created_at desc), '[]'::jsonb)
          from public.property_status_history h where h.property_id = p.id
        )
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

create or replace function public.admin_begin_property_approval(
  p_property_id uuid,
  p_submission_version integer
)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_user_id uuid := auth.uid();
  v_property public.properties;
  v_location public.property_locations;
  v_photos integer;
  v_covers integer;
begin
  if v_user_id is null or coalesce(auth.jwt() ->> 'aal', '') <> 'aal2'
    or not exists (
      select 1 from public.user_roles r join public.profiles p on p.id = r.user_id
      where r.user_id = v_user_id and r.role = 'SUPER_ADMIN'
        and p.registration_status = 'COMPLETED' and p.account_status = 'ACTIVE'
    ) then
    raise exception 'Active AAL2 Super Admin required' using errcode = '42501';
  end if;
  select * into v_property from public.properties p
  where p.id = p_property_id and p.deleted_at is null for update;
  if not found or v_property.current_submission_version <> p_submission_version
    or v_property.approval_status not in ('PENDING_APPROVAL', 'RESUBMITTED', 'UNDER_REVIEW')
    or v_property.publication_status not in ('NOT_PUBLISHED', 'FAILED', 'PUBLISHING') then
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
  if v_photos < 7 or v_photos > 15 or v_covers <> 1 then
    raise exception 'Property needs seven verified photographs and one cover' using errcode = '22023';
  end if;
  update public.properties set publication_status = 'PUBLISHING' where id = p_property_id;
  insert into public.property_status_history(
    property_id, actor_user_id, action_type, previous_status, new_status
  ) values (p_property_id, v_user_id, 'APPROVAL_PUBLICATION_STARTED', v_property.approval_status, v_property.approval_status);
end;
$$;

create or replace function public.admin_complete_property_approval(
  p_property_id uuid,
  p_submission_version integer,
  p_media_urls jsonb
)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_user_id uuid := auth.uid();
  v_property public.properties;
  v_photo_count integer;
begin
  if v_user_id is null or coalesce(auth.jwt() ->> 'aal', '') <> 'aal2'
    or not exists (
      select 1 from public.user_roles r join public.profiles p on p.id = r.user_id
      where r.user_id = v_user_id and r.role = 'SUPER_ADMIN'
        and p.registration_status = 'COMPLETED' and p.account_status = 'ACTIVE'
    ) then
    raise exception 'Active AAL2 Super Admin required' using errcode = '42501';
  end if;
  if jsonb_typeof(p_media_urls) <> 'array' then
    raise exception 'Invalid media publication results' using errcode = '22023';
  end if;
  select * into v_property from public.properties p
  where p.id = p_property_id and p.deleted_at is null for update;
  if not found or v_property.current_submission_version <> p_submission_version
    or v_property.publication_status <> 'PUBLISHING'
    or v_property.approval_status not in ('PENDING_APPROVAL', 'RESUBMITTED', 'UNDER_REVIEW') then
    raise exception 'Property publication is no longer current' using errcode = '40001';
  end if;
  update public.property_photos ph
  set public_object_key = media.public_object_key, media_url = media.media_url
  from jsonb_to_recordset(p_media_urls) as media(photo_id uuid, public_object_key text, media_url text)
  where ph.id = media.photo_id and ph.property_id = p_property_id and ph.upload_status = 'VERIFIED'
    and media.public_object_key = ph.object_key and media.media_url like 'https://%';
  select count(*) into v_photo_count
  from public.property_photos ph
  where ph.property_id = p_property_id and ph.upload_status = 'VERIFIED'
    and ph.public_object_key = ph.object_key and ph.media_url like 'https://%';
  if v_photo_count < 7 then
    raise exception 'Approved media publication is incomplete' using errcode = '40001';
  end if;
  update public.properties set
    approval_status = 'APPROVED',
    listing_status = 'PUBLISHED',
    publication_status = 'PUBLISHED',
    approved_at = now()
  where id = p_property_id;
  update public.property_locations set
    verification_status = 'VERIFIED', verified_at = now(), verified_by = v_user_id
  where property_id = p_property_id;
  update public.property_verification_requests set
    review_status = 'APPROVED', reviewed_by = v_user_id, reviewed_at = now()
  where property_id = p_property_id and submission_version = p_submission_version;
  insert into public.property_status_history(
    property_id, actor_user_id, action_type, previous_status, new_status, reason
  ) values (p_property_id, v_user_id, 'APPROVED_AND_LOCATION_VERIFIED',
    v_property.approval_status, 'APPROVED', 'Media publication confirmed');
end;
$$;

create or replace function public.admin_fail_property_publication(
  p_property_id uuid,
  p_submission_version integer,
  p_reason text
)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_user_id uuid := auth.uid();
  v_property public.properties;
begin
  if v_user_id is null or coalesce(auth.jwt() ->> 'aal', '') <> 'aal2'
    or not exists (
      select 1 from public.user_roles r join public.profiles p on p.id = r.user_id
      where r.user_id = v_user_id and r.role = 'SUPER_ADMIN'
        and p.registration_status = 'COMPLETED' and p.account_status = 'ACTIVE'
    ) then
    raise exception 'Active AAL2 Super Admin required' using errcode = '42501';
  end if;
  select * into v_property from public.properties p
  where p.id = p_property_id and p.current_submission_version = p_submission_version
  for update;
  if not found or v_property.publication_status <> 'PUBLISHING' then
    raise exception 'Property publication is not in progress' using errcode = '40001';
  end if;
  update public.properties set publication_status = 'FAILED' where id = p_property_id;
  insert into public.property_status_history(
    property_id, actor_user_id, action_type, previous_status, new_status, reason
  ) values (p_property_id, v_user_id, 'APPROVAL_PUBLICATION_FAILED',
    v_property.approval_status, v_property.approval_status, left(coalesce(p_reason, 'Publication failed'), 2000));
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

create or replace function public.admin_finish_property_unpublish(p_property_id uuid)
returns void
language plpgsql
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
  update public.properties set publication_status = 'NOT_PUBLISHED'
  where id = p_property_id and approval_status = 'SUSPENDED' and publication_status = 'UNPUBLISHING';
end;
$$;

create or replace function public.get_public_property_listings(
  p_limit integer default 24,
  p_offset integer default 0,
  p_search text default null,
  p_city text default null,
  p_locality text default null,
  p_category text default null,
  p_amenity_code text default null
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
            'foodCarriageAvailable', f.food_carriage_available,
            'selfCookingAvailable', f.self_cooking_available
          ) from public.property_food_settings f where f.property_id = p.id
        ),
        'photos', (
          select coalesce(jsonb_agg(jsonb_build_object(
            'mediaUrl', ph.media_url, 'sortOrder', ph.sort_order, 'isCover', ph.is_cover
          ) order by ph.sort_order), '[]'::jsonb)
          from public.property_photos ph
          where ph.property_id = p.id and ph.upload_status = 'VERIFIED' and ph.media_url is not null
        )
      ) as item
    from public.properties p
    join public.property_locations l on l.property_id = p.id
    join public.profiles owner_profile on owner_profile.id = p.owner_id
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
    order by p.property_name
    limit p_limit offset p_offset
  ) q;
  return coalesce(v_result, jsonb_build_object('items', '[]'::jsonb, 'totalCount', 0));
end;
$$;

create or replace function public.get_public_property_detail(p_property_id uuid)
returns jsonb
language sql
security definer
stable
set search_path = pg_catalog, public
as $$
  select q.item
  from (
    select jsonb_build_object(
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
          'foodAvailable', f.food_available, 'vegetarianAvailable', f.vegetarian_available,
          'nonVegetarianAvailable', f.non_vegetarian_available,
          'foodCarriageAvailable', f.food_carriage_available,
          'selfCookingAvailable', f.self_cooking_available
        ) from public.property_food_settings f where f.property_id = p.id
      ),
      'photos', (
        select coalesce(jsonb_agg(jsonb_build_object(
          'mediaUrl', ph.media_url, 'sortOrder', ph.sort_order, 'isCover', ph.is_cover
        ) order by ph.sort_order), '[]'::jsonb)
        from public.property_photos ph
        where ph.property_id = p.id and ph.upload_status = 'VERIFIED' and ph.media_url is not null
      )
    ) as item
    from public.properties p
    join public.property_locations l on l.property_id = p.id
    join public.profiles owner_profile on owner_profile.id = p.owner_id
    where p.id = p_property_id and p.deleted_at is null
      and p.approval_status = 'APPROVED' and p.listing_status = 'PUBLISHED'
      and l.verification_status = 'VERIFIED'
      and owner_profile.registration_status = 'COMPLETED' and owner_profile.account_status = 'ACTIVE'
  ) q;
$$;

create or replace function public.consume_property_media_rate_limit(
  p_user_id uuid,
  p_action text,
  p_limit integer
)
returns boolean
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_count integer;
  v_started timestamptz;
begin
  if p_user_id is null or p_action not in ('upload_url', 'confirm', 'read_url', 'delete')
    or p_limit not between 1 and 100 then
    raise exception 'Invalid rate limit request' using errcode = '22023';
  end if;
  perform pg_advisory_xact_lock(hashtextextended(p_user_id::text || ':' || p_action, 0));
  select request_count, window_started_at into v_count, v_started
  from public.property_media_rate_limits
  where user_id = p_user_id and action = p_action
  for update;
  if not found or v_started < now() - interval '1 minute' then
    insert into public.property_media_rate_limits(user_id, action, window_started_at, request_count)
    values (p_user_id, p_action, now(), 1)
    on conflict (user_id, action) do update
      set window_started_at = excluded.window_started_at, request_count = 1;
    return true;
  end if;
  if v_count >= p_limit then
    return false;
  end if;
  update public.property_media_rate_limits
  set request_count = request_count + 1
  where user_id = p_user_id and action = p_action;
  return true;
end;
$$;

create or replace function public.owner_update_property_photos(
  p_property_id uuid,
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
  v_count integer;
  v_index integer;
  v_photo_id uuid;
begin
  if v_user_id is null or not exists (
    select 1 from public.user_roles r
    join public.profiles p on p.id = r.user_id
    where r.user_id = v_user_id and r.role = 'OWNER'
      and p.registration_status = 'COMPLETED' and p.account_status = 'ACTIVE'
  ) then
    raise exception 'Active Owner account required' using errcode = '42501';
  end if;
  perform 1 from public.properties p
  where p.id = p_property_id and p.owner_id = v_user_id and p.deleted_at is null
    and p.approval_status in ('DRAFT', 'CORRECTIONS_REQUIRED')
  for update;
  if not found then
    raise exception 'Property is not editable' using errcode = '42501';
  end if;

  select count(*) into v_count from public.property_photos ph
  where ph.property_id = p_property_id and ph.upload_status = 'VERIFIED';
  if coalesce(cardinality(p_photo_order_ids), 0) <> v_count
    or (select count(distinct item) from unnest(p_photo_order_ids) item) <> v_count
    or p_cover_photo_id is null or not (p_cover_photo_id = any(p_photo_order_ids))
    or exists (
      select 1 from public.property_photos ph
      where ph.property_id = p_property_id and ph.upload_status = 'VERIFIED'
        and not (ph.id = any(p_photo_order_ids))
    ) then
    raise exception 'Photo order must include each verified photograph exactly once and select one cover' using errcode = '22023';
  end if;
  update public.property_photos set is_cover = false
  where property_id = p_property_id and upload_status = 'VERIFIED';
  for v_index in 1..v_count loop
    v_photo_id := p_photo_order_ids[v_index];
    update public.property_photos set sort_order = v_index - 1, is_cover = (id = p_cover_photo_id)
    where id = v_photo_id and property_id = p_property_id and upload_status = 'VERIFIED';
  end loop;
end;
$$;

create or replace function public.get_active_amenities()
returns table (amenity_code text, amenity_name text, category text, icon_name text, display_order integer)
language sql
security definer
stable
set search_path = pg_catalog, public
as $$
  select am.amenity_code, am.amenity_name, am.category, am.icon_name, am.display_order
  from public.amenities_master am
  where am.is_active
  order by am.display_order, am.amenity_name;
$$;

alter table public.properties enable row level security;
alter table public.property_locations enable row level security;
alter table public.property_photos enable row level security;
alter table public.amenities_master enable row level security;
alter table public.property_amenities enable row level security;
alter table public.property_food_settings enable row level security;
alter table public.property_verification_requests enable row level security;
alter table public.property_status_history enable row level security;
alter table public.property_media_rate_limits enable row level security;

revoke all on table public.properties, public.property_locations, public.property_photos,
  public.amenities_master, public.property_amenities, public.property_food_settings,
  public.property_verification_requests, public.property_status_history,
  public.property_media_rate_limits from public, anon, authenticated;
grant all on table public.properties, public.property_locations, public.property_photos,
  public.amenities_master, public.property_amenities, public.property_food_settings,
  public.property_verification_requests, public.property_status_history,
  public.property_media_rate_limits to service_role;

revoke all on function public.touch_property_updated_at() from public, anon, authenticated;
revoke all on function public.prevent_property_history_mutation() from public, anon, authenticated;
revoke all on function public.owner_save_property_draft(uuid,uuid,jsonb) from public, anon;
revoke all on function public.owner_list_properties(integer,integer,uuid) from public, anon;
revoke all on function public.owner_delete_property_draft(uuid) from public, anon;
revoke all on function public.submit_property_for_approval(uuid,boolean) from public, anon;
revoke all on function public.admin_list_properties(integer,integer,text,text,text,text,timestamptz,timestamptz,text) from public, anon;
revoke all on function public.admin_begin_property_approval(uuid,integer) from public, anon;
revoke all on function public.admin_complete_property_approval(uuid,integer,jsonb) from public, anon;
revoke all on function public.admin_fail_property_publication(uuid,integer,text) from public, anon;
revoke all on function public.admin_review_property(uuid,integer,text,text) from public, anon;
revoke all on function public.admin_finish_property_unpublish(uuid) from public, anon;
revoke all on function public.owner_update_property_photos(uuid,uuid[],uuid) from public, anon;
revoke all on function public.get_public_property_listings(integer,integer,text,text,text,text,text) from public;
revoke all on function public.get_public_property_detail(uuid) from public;
revoke all on function public.consume_property_media_rate_limit(uuid,text,integer) from public, anon, authenticated;
revoke all on function public.get_active_amenities() from public;

grant execute on function public.owner_save_property_draft(uuid,uuid,jsonb) to authenticated;
grant execute on function public.owner_list_properties(integer,integer,uuid) to authenticated;
grant execute on function public.owner_delete_property_draft(uuid) to authenticated;
grant execute on function public.submit_property_for_approval(uuid,boolean) to authenticated;
grant execute on function public.admin_list_properties(integer,integer,text,text,text,text,timestamptz,timestamptz,text) to authenticated;
grant execute on function public.admin_begin_property_approval(uuid,integer) to authenticated;
grant execute on function public.admin_complete_property_approval(uuid,integer,jsonb) to authenticated;
grant execute on function public.admin_fail_property_publication(uuid,integer,text) to authenticated;
grant execute on function public.admin_review_property(uuid,integer,text,text) to authenticated;
grant execute on function public.admin_finish_property_unpublish(uuid) to authenticated;
grant execute on function public.owner_update_property_photos(uuid,uuid[],uuid) to authenticated;
grant execute on function public.get_public_property_listings(integer,integer,text,text,text,text,text) to anon, authenticated;
grant execute on function public.get_public_property_detail(uuid) to anon, authenticated;
grant execute on function public.consume_property_media_rate_limit(uuid,text,integer) to service_role;
grant execute on function public.get_active_amenities() to anon, authenticated;

commit;












$project = "qqohknxtrqgaycwlaqia"

$accessKey = Read-Host "3e02c7cd0a55242c0a77b191b8d9e9bd"
$secretKey = Read-Host "d49b138d2513dcaaf6c8514911745745cbee7045b132fc6d3cacc42af0e643eb" -MaskInput

npx supabase secrets set `
  "R2_TENANT_BUCKET_NAME=pgbuddy-tenant-private" `
  "R2_TENANT_ACCESS_KEY_ID=$accessKey" `
  "R2_TENANT_SECRET_ACCESS_KEY=$secretKey" `
  "TENANT_DRAFT_RETENTION_DAYS=7" `
  "TENANT_REJECTED_RETENTION_DAYS=30" `
  --project-ref $project

Remove-Variable accessKey, secretKey