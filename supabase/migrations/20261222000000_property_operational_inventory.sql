begin;

-- M25. Operational records never enter a property approval snapshot.
-- Capacity is bounded at 1000 beds per room to bound transactional bulk work.
create table public.property_rent_settings (
  property_id uuid primary key references public.properties(id),
  monthly_rent numeric(12,2) check (monthly_rent between 0 and 9999999999.99),
  daily_rent numeric(12,2) check (daily_rent between 0 and 9999999999.99),
  security_deposit numeric(12,2) check (security_deposit between 0 and 9999999999.99),
  created_at timestamptz not null default now(), updated_at timestamptz not null default now()
);
create table public.property_floors (
  id uuid primary key default gen_random_uuid(),
  property_id uuid not null references public.properties(id),
  name text not null check (length(btrim(name)) between 1 and 100),
  floor_number integer not null check (floor_number between -100 and 1000),
  display_order integer not null default 0,
  description text check (length(description) <= 2000),
  active boolean not null default true, archived_at timestamptz,
  created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
  unique (id, property_id), unique (property_id, floor_number)
);
create unique index property_floors_name_idx on public.property_floors(property_id, lower(btrim(name)));
create index property_floors_page_idx on public.property_floors(property_id, display_order, id);
create table public.property_sharing_types (
  id uuid primary key default gen_random_uuid(),
  property_id uuid not null references public.properties(id),
  name text not null check (length(btrim(name)) between 1 and 100),
  capacity integer not null check (capacity between 1 and 1000),
  monthly_rent numeric(12,2) check (monthly_rent between 0 and 9999999999.99),
  daily_rent numeric(12,2) check (daily_rent between 0 and 9999999999.99),
  security_deposit numeric(12,2) check (security_deposit between 0 and 9999999999.99),
  active boolean not null default true, archived_at timestamptz,
  created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
  unique(id, property_id)
);
create unique index property_sharing_name_idx on public.property_sharing_types(property_id, lower(btrim(name)));

create function public._inventory_facilities_valid(p_value jsonb) returns boolean
language sql immutable set search_path = pg_catalog as $$
  select jsonb_typeof(p_value) = 'object' and not exists (
    select 1 from jsonb_each(case when jsonb_typeof(p_value) = 'object' then p_value else '{}'::jsonb end) e
    where e.key not in ('attached_bathroom','balcony','window','ventilation','wifi','wardrobe',
      'study_table','chair','charging_socket','hot_water') or jsonb_typeof(e.value) <> 'boolean'
  )
$$;
create table public.property_rooms (
  id uuid primary key default gen_random_uuid(),
  property_id uuid not null references public.properties(id),
  floor_id uuid not null, sharing_type_id uuid not null,
  room_number text not null check (length(btrim(room_number)) between 1 and 40),
  name text check (length(name) <= 100), description text check (length(description) <= 2000),
  capacity integer not null check (capacity between 1 and 1000),
  ac boolean not null default false,
  facilities jsonb not null default '{}' check (public._inventory_facilities_valid(facilities)),
  status text not null default 'ACTIVE' check (status in ('ACTIVE','INACTIVE','MAINTENANCE')),
  monthly_rent numeric(12,2) check (monthly_rent between 0 and 9999999999.99),
  daily_rent numeric(12,2) check (daily_rent between 0 and 9999999999.99),
  security_deposit numeric(12,2) check (security_deposit between 0 and 9999999999.99),
  archived_at timestamptz,
  created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
  unique(id, property_id),
  foreign key (floor_id,property_id) references public.property_floors(id,property_id),
  foreign key (sharing_type_id,property_id) references public.property_sharing_types(id,property_id)
);
create unique index property_rooms_number_idx on public.property_rooms(property_id,floor_id,lower(btrim(room_number)));
create index property_rooms_floor_idx on public.property_rooms(property_id,floor_id,id);
create index property_rooms_sharing_idx on public.property_rooms(sharing_type_id,property_id);
create table public.property_beds (
  id uuid primary key default gen_random_uuid(),
  property_id uuid not null references public.properties(id), room_id uuid not null,
  code text not null check (length(btrim(code)) between 1 and 80),
  label text not null check (length(btrim(label)) between 1 and 100),
  bed_type text not null default 'SINGLE' check (bed_type in ('SINGLE','BUNK_UPPER','BUNK_LOWER','CUSTOM')),
  status text not null default 'AVAILABLE' check (status in ('AVAILABLE','OCCUPIED','RESERVED','MAINTENANCE','INACTIVE')),
  monthly_rent numeric(12,2) check (monthly_rent between 0 and 9999999999.99),
  daily_rent numeric(12,2) check (daily_rent between 0 and 9999999999.99),
  security_deposit numeric(12,2) check (security_deposit between 0 and 9999999999.99),
  notes text check (length(notes) <= 2000), archived_at timestamptz,
  created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
  foreign key (room_id,property_id) references public.property_rooms(id,property_id)
);
create unique index property_beds_code_idx on public.property_beds(property_id,lower(btrim(code)));
create index property_beds_room_idx on public.property_beds(property_id,room_id,status,id);

create function public._inventory_can_read(p_property_id uuid) returns boolean
language sql stable security definer set search_path = pg_catalog, public, auth as $$
  select exists (select 1 from public.properties p join public.profiles u on u.id = auth.uid()
    join public.user_roles r on r.user_id = u.id
    where p.id = p_property_id and u.account_status = 'ACTIVE' and u.registration_status = 'COMPLETED'
      and ((r.role = 'OWNER' and p.owner_id = u.id)
        or (r.role = 'SUPER_ADMIN' and auth.jwt()->>'aal' = 'aal2')))
$$;
create function public._inventory_authorize(p_property_id uuid, p_write boolean default false) returns void
language plpgsql security definer set search_path = pg_catalog, public, auth as $$
declare v_property public.properties;
begin
  if p_write then
    select * into v_property from public.properties where id=p_property_id for update;
    if not found or v_property.deleted_at is not null or v_property.approval_status <> 'APPROVED'
      or v_property.owner_id is distinct from auth.uid()
      or exists (select 1 from public.property_admin_deletion_jobs where property_id=p_property_id)
      or not exists (select 1 from public.profiles u join public.user_roles r on r.user_id=u.id
        where u.id=auth.uid() and r.role='OWNER' and u.account_status='ACTIVE' and u.registration_status='COMPLETED') then
      raise exception 'Active owner and eligible approved property required' using errcode='42501';
    end if;
  elsif not public._inventory_can_read(p_property_id) then
    raise exception 'Inventory not found or access denied' using errcode='42501';
  end if;
end;
$$;

create function public._guard_property_inventory() returns trigger
language plpgsql security definer set search_path = pg_catalog, public, auth as $$
declare v_property_id uuid; v_room public.property_rooms; v_count integer;
begin
  v_property_id := case when TG_OP='DELETE' then old.property_id else new.property_id end;
  -- Only the existing authenticated service finalizer can physically remove inventory.
  if TG_OP='DELETE' then
    if auth.role()='service_role' and exists (
      select 1 from public.property_admin_deletion_jobs j join public.properties p on p.id=j.property_id
      where j.id::text=current_setting('app.property_delete_job',true) and j.property_id=v_property_id
        and j.status='PENDING_MEDIA_CLEANUP' and p.deleted_at is not null
    ) then return old; end if;
    raise exception 'Archive inventory; physical deletion requires the property finalizer' using errcode='42501';
  end if;
  perform public._inventory_authorize(v_property_id,true);
  if TG_OP='UPDATE' then
    if new.property_id <> old.property_id or (to_jsonb(new)->>'id') is distinct from (to_jsonb(old)->>'id') then
      raise exception 'Inventory identity cannot change' using errcode='22023';
    end if;
    if to_jsonb(old)->>'archived_at' is not null then raise exception 'Archived inventory is read only'; end if;
  end if;
  new.updated_at := clock_timestamp();
  if TG_TABLE_NAME='property_beds' then
    select * into v_room from public.property_rooms where id=new.room_id and property_id=v_property_id for update;
    if not found or v_room.archived_at is not null then raise exception 'Room unavailable'; end if;
    if new.status='OCCUPIED' or (TG_OP='UPDATE' and old.status='OCCUPIED') then
      raise exception 'Occupied status requires a future validated tenant assignment contract';
    end if;
    if TG_OP='UPDATE' and (new.room_id<>old.room_id or new.code<>old.code) then
      raise exception 'Bed room and code are permanent; edit the label instead';
    end if;
    if TG_OP='INSERT' and (v_room.status<>'ACTIVE' or not exists (
      select 1 from public.property_floors where id=v_room.floor_id and active and archived_at is null
    )) then raise exception 'New beds require an active room and floor'; end if;
    select count(*) into v_count from public.property_beds where room_id=new.room_id and archived_at is null and id<>new.id;
    if new.archived_at is null and v_count >= v_room.capacity then raise exception 'Room capacity exceeded'; end if;
    if TG_OP='UPDATE' and new.archived_at is not null and old.status in ('OCCUPIED','RESERVED') then
      raise exception 'Occupied or reserved beds cannot be archived';
    end if;
  elsif TG_TABLE_NAME='property_rooms' then
    if not exists (select 1 from public.property_floors where id=new.floor_id and property_id=v_property_id and archived_at is null)
      or not exists (select 1 from public.property_sharing_types where id=new.sharing_type_id and property_id=v_property_id and archived_at is null and active) then
      raise exception 'Floor/sharing configuration does not belong to this active property inventory';
    end if;
    if TG_OP='UPDATE' then
      if new.floor_id<>old.floor_id then raise exception 'Room floor cannot change; transfers require a dedicated contract'; end if;
      select count(*) into v_count from public.property_beds where room_id=new.id and archived_at is null;
      if new.capacity<v_count then raise exception 'Capacity is below the existing bed count'; end if;
      if (new.archived_at is not null or new.status<>'ACTIVE') and exists (
        select 1 from public.property_beds where room_id=new.id and archived_at is null and status in ('OCCUPIED','RESERVED')
      ) then raise exception 'Room has occupied or reserved beds'; end if;
    end if;
  elsif TG_TABLE_NAME='property_floors' then
    if TG_OP='UPDATE' and (new.archived_at is not null or not new.active) and exists (
      select 1 from public.property_beds b join public.property_rooms r on r.id=b.room_id
      where r.floor_id=new.id and b.archived_at is null and b.status in ('OCCUPIED','RESERVED')
    ) then raise exception 'Floor has occupied or reserved beds'; end if;
  elsif TG_TABLE_NAME='property_sharing_types' then
    if TG_OP='UPDATE' and (new.archived_at is not null or not new.active) and exists (
      select 1 from public.property_rooms where sharing_type_id=new.id and archived_at is null
    ) then raise exception 'Sharing type is used by existing rooms'; end if;
  end if;
  return new;
end;
$$;

-- This private view provides exact NUMERIC inheritance; it is never directly granted to clients.
create view public._property_bed_pricing as
select b.*, r.floor_id, r.sharing_type_id, r.room_number, r.ac, r.facilities,
  f.name as floor_name, s.name as sharing_name,
  coalesce(b.monthly_rent,r.monthly_rent,s.monthly_rent,d.monthly_rent) as effective_monthly_rent,
  coalesce(b.daily_rent,r.daily_rent,s.daily_rent,d.daily_rent) as effective_daily_rent,
  coalesce(b.security_deposit,r.security_deposit,s.security_deposit,d.security_deposit) as effective_security_deposit,
  case when b.monthly_rent is not null then 'BED' when r.monthly_rent is not null then 'ROOM' when s.monthly_rent is not null then 'SHARING' when d.monthly_rent is not null then 'PROPERTY' else 'UNCONFIGURED' end as monthly_source,
  case when b.daily_rent is not null then 'BED' when r.daily_rent is not null then 'ROOM' when s.daily_rent is not null then 'SHARING' when d.daily_rent is not null then 'PROPERTY' else 'UNCONFIGURED' end as daily_source,
  case when b.security_deposit is not null then 'BED' when r.security_deposit is not null then 'ROOM' when s.security_deposit is not null then 'SHARING' when d.security_deposit is not null then 'PROPERTY' else 'UNCONFIGURED' end as deposit_source,
  case when b.status='OCCUPIED' then 'OCCUPIED'
    when r.archived_at is not null or f.archived_at is not null or not f.active or r.status='INACTIVE' then 'INACTIVE'
    when r.status='MAINTENANCE' then 'MAINTENANCE' else b.status end as effective_status
from public.property_beds b join public.property_rooms r on r.id=b.room_id and r.property_id=b.property_id
join public.property_floors f on f.id=r.floor_id join public.property_sharing_types s on s.id=r.sharing_type_id
left join public.property_rent_settings d on d.property_id=b.property_id;
revoke all on public._property_bed_pricing from public,anon,authenticated;

create function public._inventory_counts(p_property_id uuid, p_floor_id uuid default null, p_room_id uuid default null)
returns jsonb language sql stable security definer set search_path=pg_catalog,public as $$
  select jsonb_build_object('totalBeds',count(*),
    'availableBeds',count(*) filter(where effective_status='AVAILABLE'),
    'occupiedBeds',count(*) filter(where effective_status='OCCUPIED'),
    'reservedBeds',count(*) filter(where effective_status='RESERVED'),
    'maintenanceBeds',count(*) filter(where effective_status='MAINTENANCE'),
    'inactiveBeds',count(*) filter(where effective_status='INACTIVE'),
    'occupancyPercent',coalesce(round(100.0*count(*) filter(where effective_status='OCCUPIED')/nullif(count(*),0),2),0))
  from public._property_bed_pricing where property_id=p_property_id and archived_at is null
    and (p_floor_id is null or floor_id=p_floor_id) and (p_room_id is null or room_id=p_room_id)
$$;

create function public.get_property_inventory_summary_v1(p_property_id uuid) returns jsonb
language plpgsql stable security definer set search_path=pg_catalog,public,auth as $$
begin
  perform public._inventory_authorize(p_property_id);
  return public._inventory_counts(p_property_id) || jsonb_build_object(
    'totalFloors',(select count(*) from public.property_floors where property_id=p_property_id and archived_at is null),
    'totalRooms',(select count(*) from public.property_rooms where property_id=p_property_id and archived_at is null),
    'rentSettings',(select to_jsonb(d) from public.property_rent_settings d where property_id=p_property_id),
    'minRent',(select min(effective_monthly_rent)::text from public._property_bed_pricing where property_id=p_property_id and archived_at is null),
    'maxRent',(select max(effective_monthly_rent)::text from public._property_bed_pricing where property_id=p_property_id and archived_at is null)
  );
end;
$$;

create function public.list_property_inventory_v1(p_property_id uuid,p_kind text,p_limit integer default 24,p_offset integer default 0,p_filters jsonb default '{}')
returns jsonb language plpgsql stable security definer set search_path=pg_catalog,public,auth as $$
declare v_result jsonb;
begin
  perform public._inventory_authorize(p_property_id);
  if p_kind not in ('floors','sharing','rooms','beds') or p_kind is null
    or p_limit is null or p_limit not between 1 and 100 or p_offset is null or p_offset<0
    or jsonb_typeof(p_filters) is distinct from 'object'
    or p_filters-array['floorId','roomId','sharingId','status','ac','minRent','maxRent','search'] <> '{}'::jsonb
    or length(coalesce(p_filters->>'search',''))>100 then raise exception 'Invalid inventory page parameters'; end if;
  with rows as (
    select f.id, f.display_order::numeric as sort_order, f.name as sort_key, to_jsonb(f) || public._inventory_counts(p_property_id,f.id) || jsonb_build_object('totalRooms',(select count(*) from public.property_rooms r where r.floor_id=f.id and r.archived_at is null)) as data
    from public.property_floors f where p_kind='floors' and f.property_id=p_property_id and f.archived_at is null
    union all
    select s.id,0::numeric,s.name,to_jsonb(s) from public.property_sharing_types s where p_kind='sharing' and s.property_id=p_property_id and s.archived_at is null
    union all
    select r.id,0::numeric,r.room_number,to_jsonb(r) || public._inventory_counts(p_property_id,null,r.id) || jsonb_build_object('sharing_name',s.name,'floor_name',f.name,
      'effective_monthly_rent',coalesce(r.monthly_rent,s.monthly_rent,d.monthly_rent)::text)
    from public.property_rooms r join public.property_sharing_types s on s.id=r.sharing_type_id join public.property_floors f on f.id=r.floor_id
    left join public.property_rent_settings d on d.property_id=r.property_id
    where p_kind='rooms' and r.property_id=p_property_id and r.archived_at is null and f.archived_at is null
      and (nullif(p_filters->>'floorId','') is null or r.floor_id=(p_filters->>'floorId')::uuid)
      and (nullif(p_filters->>'sharingId','') is null or r.sharing_type_id=(p_filters->>'sharingId')::uuid)
      and (nullif(p_filters->>'status','') is null or r.status=p_filters->>'status')
      and (nullif(p_filters->>'ac','') is null or r.ac=(p_filters->>'ac')::boolean)
      and (nullif(p_filters->>'minRent','') is null or coalesce(r.monthly_rent,s.monthly_rent,d.monthly_rent)>=(p_filters->>'minRent')::numeric)
      and (nullif(p_filters->>'maxRent','') is null or coalesce(r.monthly_rent,s.monthly_rent,d.monthly_rent)<=(p_filters->>'maxRent')::numeric)
    union all
    select b.id,0::numeric,b.code,to_jsonb(b) || jsonb_build_object('effective_monthly_rent',b.effective_monthly_rent::text,'effective_daily_rent',b.effective_daily_rent::text,'effective_security_deposit',b.effective_security_deposit::text)
    from public._property_bed_pricing b where p_kind='beds' and b.property_id=p_property_id and b.archived_at is null
      and (nullif(p_filters->>'floorId','') is null or b.floor_id=(p_filters->>'floorId')::uuid)
      and (nullif(p_filters->>'roomId','') is null or b.room_id=(p_filters->>'roomId')::uuid)
      and (nullif(p_filters->>'sharingId','') is null or b.sharing_type_id=(p_filters->>'sharingId')::uuid)
      and (nullif(p_filters->>'status','') is null or b.effective_status=p_filters->>'status')
      and (nullif(p_filters->>'ac','') is null or b.ac=(p_filters->>'ac')::boolean)
      and (nullif(p_filters->>'minRent','') is null or b.effective_monthly_rent>=(p_filters->>'minRent')::numeric)
      and (nullif(p_filters->>'maxRent','') is null or b.effective_monthly_rent<=(p_filters->>'maxRent')::numeric)
  ), filtered as (select * from rows where nullif(p_filters->>'search','') is null or
    concat_ws(' ',data->>'name',data->>'room_number',data->>'label',data->>'code') ilike '%'||(p_filters->>'search')||'%'),
  page as (select * from filtered order by sort_order,sort_key,id limit p_limit offset p_offset)
  select jsonb_build_object('totalCount',(select count(*) from filtered),'items',coalesce((select jsonb_agg(data order by sort_order,sort_key,id) from page),'[]')) into v_result;
  return v_result;
end;
$$;

create function public.owner_save_inventory_floor_v1(p_property_id uuid,p_id uuid,p_patch jsonb) returns uuid
language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare v_row public.property_floors; v_id uuid;
begin
  perform public._inventory_authorize(p_property_id,true);
  if jsonb_typeof(p_patch) is distinct from 'object' or p_patch-array['name','floor_number','display_order','description','active'] <> '{}'::jsonb then
    raise exception 'Invalid floor fields';
  end if;
  if p_id is null then
    v_row := jsonb_populate_record(null::public.property_floors, '{"display_order":0,"active":true}'::jsonb || p_patch);
    insert into public.property_floors(property_id,name,floor_number,display_order,description,active) values(p_property_id,v_row.name,v_row.floor_number,v_row.display_order,v_row.description,v_row.active) returning id into v_id;
    return v_id;
  end if;
  select * into v_row from public.property_floors where id=p_id and property_id=p_property_id for update;
  if not found then raise exception 'Inventory record not found' using errcode='42501'; end if;
  v_row := jsonb_populate_record(v_row,p_patch);
  update public.property_floors set name=v_row.name,floor_number=v_row.floor_number,display_order=v_row.display_order,description=v_row.description,active=v_row.active where id=p_id;
  return p_id;
end;
$$;

create function public.owner_save_inventory_sharing_v1(p_property_id uuid,p_id uuid,p_patch jsonb) returns uuid
language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare v_row public.property_sharing_types; v_id uuid;
begin
  perform public._inventory_authorize(p_property_id,true);
  if jsonb_typeof(p_patch) is distinct from 'object' or p_patch-array['name','capacity','monthly_rent','daily_rent','security_deposit','active'] <> '{}'::jsonb then
    raise exception 'Invalid sharing fields';
  end if;
  if p_id is null then
    v_row := jsonb_populate_record(null::public.property_sharing_types, '{"active":true}'::jsonb || p_patch);
    insert into public.property_sharing_types(property_id,name,capacity,monthly_rent,daily_rent,security_deposit,active) values(p_property_id,v_row.name,v_row.capacity,v_row.monthly_rent,v_row.daily_rent,v_row.security_deposit,v_row.active) returning id into v_id;
    return v_id;
  end if;
  select * into v_row from public.property_sharing_types where id=p_id and property_id=p_property_id for update;
  if not found then raise exception 'Inventory record not found' using errcode='42501'; end if;
  v_row := jsonb_populate_record(v_row,p_patch);
  update public.property_sharing_types set name=v_row.name,capacity=v_row.capacity,monthly_rent=v_row.monthly_rent,daily_rent=v_row.daily_rent,security_deposit=v_row.security_deposit,active=v_row.active where id=p_id;
  return p_id;
end;
$$;

create function public.owner_save_inventory_room_v1(p_property_id uuid,p_id uuid,p_patch jsonb) returns uuid
language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare v_row public.property_rooms; v_id uuid;
begin
  perform public._inventory_authorize(p_property_id,true);
  if jsonb_typeof(p_patch) is distinct from 'object' or p_patch-array['floor_id','sharing_type_id','room_number','name','description','capacity','ac','facilities','status','monthly_rent','daily_rent','security_deposit'] <> '{}'::jsonb then
    raise exception 'Invalid room fields';
  end if;
  if p_id is null then
    v_row := jsonb_populate_record(null::public.property_rooms, '{"status":"ACTIVE","ac":false,"facilities":{}}'::jsonb || p_patch);
    insert into public.property_rooms(property_id,floor_id,sharing_type_id,room_number,name,description,capacity,ac,facilities,status,monthly_rent,daily_rent,security_deposit) values(p_property_id,v_row.floor_id,v_row.sharing_type_id,v_row.room_number,v_row.name,v_row.description,v_row.capacity,v_row.ac,v_row.facilities,v_row.status,v_row.monthly_rent,v_row.daily_rent,v_row.security_deposit) returning id into v_id;
    return v_id;
  end if;
  select * into v_row from public.property_rooms where id=p_id and property_id=p_property_id for update;
  if not found then raise exception 'Inventory record not found' using errcode='42501'; end if;
  v_row := jsonb_populate_record(v_row,p_patch);
  update public.property_rooms set floor_id=v_row.floor_id,sharing_type_id=v_row.sharing_type_id,room_number=v_row.room_number,name=v_row.name,description=v_row.description,capacity=v_row.capacity,ac=v_row.ac,facilities=v_row.facilities,status=v_row.status,monthly_rent=v_row.monthly_rent,daily_rent=v_row.daily_rent,security_deposit=v_row.security_deposit where id=p_id;
  return p_id;
end;
$$;

create function public.owner_save_inventory_bed_v1(p_property_id uuid,p_id uuid,p_patch jsonb) returns uuid
language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare v_row public.property_beds; v_id uuid;
begin
  perform public._inventory_authorize(p_property_id,true);
  if jsonb_typeof(p_patch) is distinct from 'object' or p_patch-array['label','bed_type','status','monthly_rent','daily_rent','security_deposit','notes'] <> '{}'::jsonb then
    raise exception 'Invalid bed fields';
  end if;
  
  select * into v_row from public.property_beds where id=p_id and property_id=p_property_id for update;
  if not found then raise exception 'Inventory record not found' using errcode='42501'; end if;
  v_row := jsonb_populate_record(v_row,p_patch);
  update public.property_beds set label=v_row.label,bed_type=v_row.bed_type,status=v_row.status,monthly_rent=v_row.monthly_rent,daily_rent=v_row.daily_rent,security_deposit=v_row.security_deposit,notes=v_row.notes where id=p_id;
  return p_id;
end;
$$;

create function public.owner_create_inventory_beds_v1(p_property_id uuid,p_room_id uuid,p_count integer,p_label_prefix text default null)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare v_room public.property_rooms; v_count integer; v_id uuid; v_ids jsonb := '[]'; i integer; v_label text;
begin
  perform public._inventory_authorize(p_property_id,true);
  if p_count is null or p_count not between 1 and 1000 or length(coalesce(p_label_prefix,''))>60 then raise exception 'Invalid bed batch'; end if;
  select * into v_room from public.property_rooms where id=p_room_id and property_id=p_property_id for update;
  if not found then raise exception 'Room not found'; end if;
  select count(*) into v_count from public.property_beds where room_id=p_room_id and archived_at is null;
  if v_count+p_count>v_room.capacity then raise exception 'Room capacity exceeded'; end if;
  for i in 1..p_count loop
    v_id := gen_random_uuid();
    v_label := coalesce(nullif(btrim(p_label_prefix),''),v_room.room_number)||'-'||
      case when v_count+i<=26 then chr(64+v_count+i) else (v_count+i)::text end;
    insert into public.property_beds(id,property_id,room_id,code,label)
      values(v_id,p_property_id,p_room_id,v_room.room_number||'-'||v_id::text,v_label);
    v_ids := v_ids || jsonb_build_array(v_id);
  end loop;
  return jsonb_build_object('ids',v_ids,'created',p_count);
end;
$$;

create function public.owner_create_inventory_room_v1(p_property_id uuid,p_patch jsonb,p_create_beds boolean default true)
returns uuid language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare v_id uuid; v_capacity integer;
begin
  v_id := public.owner_save_inventory_room_v1(p_property_id,null,p_patch);
  select capacity into v_capacity from public.property_rooms where id=v_id;
  if p_create_beds then perform public.owner_create_inventory_beds_v1(p_property_id,v_id,v_capacity); end if;
  return v_id;
end;
$$;

create function public.owner_save_inventory_rent_v1(p_property_id uuid,p_patch jsonb) returns void
language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare v_row public.property_rent_settings;
begin
  perform public._inventory_authorize(p_property_id,true);
  if jsonb_typeof(p_patch) is distinct from 'object' or p_patch-array['monthly_rent','daily_rent','security_deposit'] <> '{}'::jsonb then raise exception 'Invalid rent defaults'; end if;
  select * into v_row from public.property_rent_settings where property_id=p_property_id;
  v_row := jsonb_populate_record(v_row,p_patch);
  insert into public.property_rent_settings(property_id,monthly_rent,daily_rent,security_deposit)
    values(p_property_id,v_row.monthly_rent,v_row.daily_rent,v_row.security_deposit)
    on conflict(property_id) do update set monthly_rent=excluded.monthly_rent,daily_rent=excluded.daily_rent,security_deposit=excluded.security_deposit;
end;
$$;

create function public.owner_archive_inventory_v1(p_property_id uuid,p_kind text,p_id uuid) returns void
language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare v_table text; v_updated integer; v_dependency record;
begin
  perform public._inventory_authorize(p_property_id,true);
  v_table := case p_kind when 'floors' then 'property_floors' when 'rooms' then 'property_rooms'
    when 'beds' then 'property_beds' when 'sharing' then 'property_sharing_types' end;
  if v_table is null then raise exception 'Invalid inventory kind'; end if;
  -- Future tenant/financial dependencies must be explicitly reconciled before enabling archive.
  select conname into v_dependency from pg_constraint where contype='f'
    and confrelid=to_regclass('public.'||v_table)
    and conrelid not in ('public.property_rooms'::regclass,'public.property_beds'::regclass) limit 1;
  if found then raise exception 'Inventory has a protected dependency; archive requires dependency review'; end if;
  execute format('update public.%I set archived_at=clock_timestamp() where id=$1 and property_id=$2 and archived_at is null',v_table) using p_id,p_property_id;
  get diagnostics v_updated=row_count;
  if v_updated<>1 then raise exception 'Inventory not found or already archived'; end if;
end;
$$;

create function public.get_public_property_inventory_v1(p_property_id uuid) returns jsonb
language plpgsql stable security definer set search_path=pg_catalog,public as $$
begin
  if not exists (select 1 from public.properties p
    join public.property_locations l on l.property_id=p.id
    where p.id=p_property_id and p.deleted_at is null and p.approval_status='APPROVED'
      and p.listing_status='PUBLISHED' and p.publication_status='PUBLISHED' and l.verification_status='VERIFIED'
      and exists(select 1 from public.profiles u join public.user_roles ur on ur.user_id=u.id
        where u.id=p.owner_id and ur.role='OWNER' and u.account_status='ACTIVE' and u.registration_status='COMPLETED')) then return null; end if;
  return jsonb_build_object('availableBeds',(select count(*) from public._property_bed_pricing b
      where b.property_id=p_property_id and b.archived_at is null and b.effective_status='AVAILABLE'),
    'sharingTypes',coalesce((select jsonb_agg(x.data order by x.name) from (
      select s.name,jsonb_build_object('name',s.name,'capacity',s.capacity,
        'availableBeds',count(b.id) filter(where b.effective_status='AVAILABLE'),
        'minRent',min(b.effective_monthly_rent)::text,'maxRent',max(b.effective_monthly_rent)::text,
        'acAvailable',coalesce(bool_or(b.ac),false),
        'facilities',coalesce((select jsonb_agg(distinct facility.key) from public.property_rooms r
          join public.property_floors f on f.id=r.floor_id
          cross join lateral jsonb_each(r.facilities) facility
          where r.sharing_type_id=s.id and r.archived_at is null and r.status='ACTIVE'
            and f.archived_at is null and f.active and facility.value='true'::jsonb),'[]'::jsonb)) as data
      from public.property_sharing_types s left join public._property_bed_pricing b
        on b.sharing_type_id=s.id and b.archived_at is null and b.effective_status not in ('INACTIVE','MAINTENANCE')
      where s.property_id=p_property_id and s.active and s.archived_at is null
      group by s.id,s.name,s.capacity order by s.name limit 100
    ) x),'[]'::jsonb));
end;
$$;

alter table public.property_rent_settings enable row level security;
revoke all on public.property_rent_settings from public,anon,authenticated;
grant select on public.property_rent_settings to authenticated;
create policy inventory_read on public.property_rent_settings for select to authenticated using(public._inventory_can_read(property_id));
create trigger inventory_guard before insert or update or delete on public.property_rent_settings for each row execute function public._guard_property_inventory();

alter table public.property_floors enable row level security;
revoke all on public.property_floors from public,anon,authenticated;
grant select on public.property_floors to authenticated;
create policy inventory_read on public.property_floors for select to authenticated using(public._inventory_can_read(property_id));
create trigger inventory_guard before insert or update or delete on public.property_floors for each row execute function public._guard_property_inventory();

alter table public.property_sharing_types enable row level security;
revoke all on public.property_sharing_types from public,anon,authenticated;
grant select on public.property_sharing_types to authenticated;
create policy inventory_read on public.property_sharing_types for select to authenticated using(public._inventory_can_read(property_id));
create trigger inventory_guard before insert or update or delete on public.property_sharing_types for each row execute function public._guard_property_inventory();

alter table public.property_rooms enable row level security;
revoke all on public.property_rooms from public,anon,authenticated;
grant select on public.property_rooms to authenticated;
create policy inventory_read on public.property_rooms for select to authenticated using(public._inventory_can_read(property_id));
create trigger inventory_guard before insert or update or delete on public.property_rooms for each row execute function public._guard_property_inventory();

alter table public.property_beds enable row level security;
revoke all on public.property_beds from public,anon,authenticated;
grant select on public.property_beds to authenticated;
create policy inventory_read on public.property_beds for select to authenticated using(public._inventory_can_read(property_id));
create trigger inventory_guard before insert or update or delete on public.property_beds for each row execute function public._guard_property_inventory();

create or replace function public._property_permanent_delete_blocker(p_property_id uuid)
returns text
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_reference record;
  v_has_records boolean;
  v_managed_tables text[] := array[
    'property_rent_settings','property_floors','property_sharing_types','property_rooms','property_beds',
    'property_admin_deletion_jobs',
    'property_locations',
    'property_photos',
    'property_amenities',
    'property_food_settings',
    'property_verification_requests',
    'property_status_history',
    'property_food_menus',
    'property_rules',
    'property_nearby_facilities',
    'property_amenity_settings',
    'property_service_timings',
    'property_custom_rules',
    'property_revisions',
    'property_revision_photos',
    'property_revision_publications'
  ];
begin
  if exists(select 1 from public.property_beds where property_id=p_property_id and status in ('OCCUPIED','RESERVED') and archived_at is null) then
    return 'Occupied or reserved inventory blocks permanent deletion.';
  end if;
  if exists (select 1 from public.properties child join public.property_revisions parent
      on parent.id in (child.approved_revision_id, child.pending_revision_id, child.draft_revision_id)
      where parent.property_id = p_property_id and child.id <> p_property_id)
    or exists (select 1 from public.property_photos child join public.property_photos parent on parent.id = child.replaces_photo_id
      where parent.property_id = p_property_id and child.property_id <> p_property_id)
    or exists (select 1 from public.property_photos child join public.property_revisions parent on parent.id = child.revision_id
      where parent.property_id = p_property_id and child.property_id <> p_property_id)
    or exists (select 1 from public.property_revisions child join public.property_revisions parent on parent.id = child.base_revision_id
      where parent.property_id = p_property_id and child.property_id <> p_property_id)
    or exists (select 1 from public.property_revision_photos rp join public.property_photos ph on ph.id = rp.photo_id
      join public.property_revisions r on r.id = rp.revision_id
      where ph.property_id = p_property_id and r.property_id <> p_property_id) then
    return 'Cross-property media or revision dependencies require review before permanent deletion.';
  end if;
  select child_ns.nspname as schema_name, child.relname as table_name into v_reference
  from pg_constraint fk
  join pg_class parent on parent.oid = fk.confrelid
  join pg_namespace parent_ns on parent_ns.oid = parent.relnamespace
  join pg_class child on child.oid = fk.conrelid
  join pg_namespace child_ns on child_ns.oid = child.relnamespace
  where fk.contype = 'f' and parent_ns.nspname = 'public'
    and parent.relname = any(v_managed_tables)
    and not (child_ns.nspname = 'public' and child.relname = any(v_managed_tables))
    -- Known M15 pointer FKs are cleared by the finalizer, with cross-property
    -- references blocked above. Do not exempt any other properties-table FK.
    and not (
      fk.conrelid = 'public.properties'::regclass
      and fk.confrelid = 'public.property_revisions'::regclass
      and cardinality(fk.conkey) = 1 and cardinality(fk.confkey) = 1
      and exists (select 1 from pg_attribute a
        where a.attrelid = fk.conrelid and a.attnum = fk.conkey[1]
          and a.attname in ('approved_revision_id','pending_revision_id','draft_revision_id'))
      and exists (select 1 from pg_attribute a
        where a.attrelid = fk.confrelid and a.attnum = fk.confkey[1] and a.attname = 'id')
    )
  limit 1;
  if found then
    return format('Protected dependency %I.%I references property history/media; deletion requires dependency review.', v_reference.schema_name, v_reference.table_name);
  end if;
  for v_reference in
    select distinct dependency.schema_name, dependency.table_name, dependency.column_name
    from (
      select child_ns.nspname as schema_name,
        child.relname as table_name,
        child_column.attname as column_name
      from pg_constraint fk
      join pg_class child on child.oid = fk.conrelid
      join pg_namespace child_ns on child_ns.oid = child.relnamespace
      join pg_attribute child_column
        on child_column.attrelid = child.oid
        and child_column.attnum = fk.conkey[1]
      where fk.contype = 'f'
        and fk.confrelid = 'public.properties'::regclass
        and cardinality(fk.conkey) = 1
        and child_ns.nspname = 'public'
      union
      select table_ns.nspname, table_class.relname, table_column.attname
      from pg_class table_class
      join pg_namespace table_ns on table_ns.oid = table_class.relnamespace
      join pg_attribute table_column on table_column.attrelid = table_class.oid
      where table_ns.nspname = 'public'
        and table_class.relkind in ('r', 'p')
        and table_column.attnum > 0
        and not table_column.attisdropped
        and table_column.attname = 'property_id'
        and table_column.atttypid = 'uuid'::regtype
    ) dependency
    where not (dependency.table_name = any(v_managed_tables))
  loop
    execute format(
      'select exists (select 1 from %I.%I where %I = $1)',
      v_reference.schema_name,
      v_reference.table_name,
      v_reference.column_name
    ) into v_has_records using p_property_id;
    if v_has_records then
      return format(
        'Dependent records exist in %I.%I; permanent deletion is blocked.',
        v_reference.schema_name,
        v_reference.table_name
      );
    end if;
  end loop;
  return null;
end;
$$;

create or replace function public.service_complete_property_permanent_delete_v1(
  p_job_id uuid,
  p_admin_user_id uuid,
  p_admin_aal text
)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_job public.property_admin_deletion_jobs;
  v_property public.properties;
  v_blocker text;
begin
  if coalesce(auth.role(), '') <> 'service_role'
    or p_admin_user_id is null
    or p_admin_aal is distinct from 'aal2'
    or not exists (
      select 1
      from public.user_roles r
      join public.profiles profile on profile.id = r.user_id
      where r.user_id = p_admin_user_id
        and r.role = 'SUPER_ADMIN'
        and profile.registration_status = 'COMPLETED'
        and profile.account_status = 'ACTIVE'
    ) then
    raise exception 'Active AAL2 Super Admin required' using errcode = '42501';
  end if;

  select job.* into v_job
  from public.property_admin_deletion_jobs job
  where job.id = p_job_id;
  if not found then
    raise exception 'Deletion request not found' using errcode = 'P0002';
  end if;
  if v_job.status = 'COMPLETED' then
    return;
  end if;

  select p.* into v_property
  from public.properties p
  where p.id = v_job.property_id
  for update;
  if not found then
    select job.* into v_job
    from public.property_admin_deletion_jobs job
    where job.id = p_job_id
    for update;
    if found and v_job.status = 'COMPLETED' then
      return;
    end if;
    raise exception 'Archived property is no longer available' using errcode = '40001';
  end if;

  select job.* into v_job
  from public.property_admin_deletion_jobs job
  where job.id = p_job_id
  for update;
  if not found then
    raise exception 'Deletion request not found' using errcode = 'P0002';
  end if;
  if v_job.status = 'COMPLETED' then
    return;
  end if;
  if v_job.status <> 'PENDING_MEDIA_CLEANUP' or v_property.deleted_at is null then
    raise exception 'Archived property is no longer available' using errcode = '40001';
  end if;

  v_blocker := public._property_permanent_delete_blocker(v_property.id);
  if v_blocker is not null then
    raise exception '%', v_blocker using errcode = '55000';
  end if;

  perform set_config('app.property_delete_job', v_job.id::text, true);
  delete from public.property_beds where property_id=v_property.id;
  delete from public.property_rooms where property_id=v_property.id;
  delete from public.property_sharing_types where property_id=v_property.id;
  delete from public.property_floors where property_id=v_property.id;
  delete from public.property_rent_settings where property_id=v_property.id;

  -- M15 defines these pointers with ON DELETE SET NULL. Clear them together
  -- before deleting revisions so pointer validation never sees dangling peers.
  update public.properties
  set approved_revision_id = null, pending_revision_id = null, draft_revision_id = null
  where id = v_property.id
    and (approved_revision_id is not null or pending_revision_id is not null or draft_revision_id is not null);
  -- The revision self-reference uses NO ACTION. Clear only this property's
  -- revision ancestry after the cross-property dependency check above.
  update public.property_revisions
  set base_revision_id = null
  where property_id = v_property.id and base_revision_id is not null;

  delete from public.property_revision_photos revision_photo
  using public.property_revisions revision
  where revision_photo.revision_id = revision.id
    and revision.property_id = v_property.id;
  delete from public.property_revision_publications
  where property_id = v_property.id;
  delete from public.property_photos
  where property_id = v_property.id;
  delete from public.property_revisions
  where property_id = v_property.id;
  delete from public.property_verification_requests
  where property_id = v_property.id;
  delete from public.property_status_history
  where property_id = v_property.id;
  delete from public.property_amenity_settings
  where property_id = v_property.id;
  delete from public.property_service_timings
  where property_id = v_property.id;
  delete from public.property_custom_rules
  where property_id = v_property.id;
  delete from public.property_nearby_facilities
  where property_id = v_property.id;
  delete from public.property_food_menus
  where property_id = v_property.id;
  delete from public.property_rules
  where property_id = v_property.id;
  delete from public.property_amenities
  where property_id = v_property.id;
  delete from public.property_food_settings
  where property_id = v_property.id;
  delete from public.property_locations
  where property_id = v_property.id;
  delete from public.properties
  where id = v_property.id;

  update public.property_admin_deletion_jobs
  set status = 'COMPLETED',
      completed_at = clock_timestamp()
  where id = v_job.id;
end;
$$;

revoke all on function public._inventory_facilities_valid(jsonb) from public,anon,authenticated;
revoke all on function public._inventory_can_read(uuid) from public,anon,authenticated;
grant execute on function public._inventory_can_read(uuid) to authenticated;
revoke all on function public._inventory_authorize(uuid,boolean) from public,anon,authenticated;
revoke all on function public._guard_property_inventory() from public,anon,authenticated;
revoke all on function public._inventory_counts(uuid,uuid,uuid) from public,anon,authenticated;
revoke all on function public.get_property_inventory_summary_v1(uuid) from public,anon,authenticated;
grant execute on function public.get_property_inventory_summary_v1(uuid) to authenticated;
revoke all on function public.list_property_inventory_v1(uuid,text,integer,integer,jsonb) from public,anon,authenticated;
grant execute on function public.list_property_inventory_v1(uuid,text,integer,integer,jsonb) to authenticated;
revoke all on function public.owner_save_inventory_floor_v1(uuid,uuid,jsonb) from public,anon,authenticated;
grant execute on function public.owner_save_inventory_floor_v1(uuid,uuid,jsonb) to authenticated;
revoke all on function public.owner_save_inventory_sharing_v1(uuid,uuid,jsonb) from public,anon,authenticated;
grant execute on function public.owner_save_inventory_sharing_v1(uuid,uuid,jsonb) to authenticated;
revoke all on function public.owner_save_inventory_room_v1(uuid,uuid,jsonb) from public,anon,authenticated;
grant execute on function public.owner_save_inventory_room_v1(uuid,uuid,jsonb) to authenticated;
revoke all on function public.owner_save_inventory_bed_v1(uuid,uuid,jsonb) from public,anon,authenticated;
grant execute on function public.owner_save_inventory_bed_v1(uuid,uuid,jsonb) to authenticated;
revoke all on function public.owner_create_inventory_beds_v1(uuid,uuid,integer,text) from public,anon,authenticated;
grant execute on function public.owner_create_inventory_beds_v1(uuid,uuid,integer,text) to authenticated;
revoke all on function public.owner_create_inventory_room_v1(uuid,jsonb,boolean) from public,anon,authenticated;
grant execute on function public.owner_create_inventory_room_v1(uuid,jsonb,boolean) to authenticated;
revoke all on function public.owner_save_inventory_rent_v1(uuid,jsonb) from public,anon,authenticated;
grant execute on function public.owner_save_inventory_rent_v1(uuid,jsonb) to authenticated;
revoke all on function public.owner_archive_inventory_v1(uuid,text,uuid) from public,anon,authenticated;
grant execute on function public.owner_archive_inventory_v1(uuid,text,uuid) to authenticated;
revoke all on function public.get_public_property_inventory_v1(uuid) from public,anon,authenticated;
grant execute on function public.get_public_property_inventory_v1(uuid) to anon,authenticated;
revoke all on function public._property_permanent_delete_blocker(uuid) from public,anon,authenticated;
revoke all on function public.service_complete_property_permanent_delete_v1(uuid,uuid,text) from public,anon,authenticated;
grant execute on function public.service_complete_property_permanent_delete_v1(uuid,uuid,text) to service_role;
notify pgrst, 'reload schema';
commit;
