begin;

create or replace function public._guard_property_inventory()
returns trigger
language plpgsql
security definer
set search_path=pg_catalog,public,auth
as $$
declare
  v_property_id uuid;
  v_room public.property_rooms;
  v_count integer;
  v_capacity integer;
  v_checkout_release boolean:=false;
begin
  if TG_OP='DELETE' then
    v_property_id:=old.property_id;
  else
    v_property_id:=new.property_id;
  end if;

  if TG_OP='DELETE' then
    if auth.role()='service_role'
      and exists(
        select 1
        from public.property_admin_deletion_jobs j
        join public.properties p on p.id=j.property_id
        where j.id::text=current_setting('app.property_delete_job',true)
          and j.property_id=v_property_id
          and j.status='PENDING_MEDIA_CLEANUP'
          and p.deleted_at is not null
      ) then
      return old;
    end if;
    raise exception 'Archive inventory; physical deletion requires the property finalizer'
      using errcode='42501';
  end if;

  if TG_TABLE_NAME='property_beds' then
    if TG_OP='UPDATE' then
      if old.status='OCCUPIED' and new.status='AVAILABLE'
        and (to_jsonb(new)-array['status','updated_at']) is not distinct from
            (to_jsonb(old)-array['status','updated_at']) then
        select exists(
          select 1
          from public.tenant_checkout_requests c
          join public.tenant_stays s on s.id=c.stay_id and s.property_id=c.property_id
          join public.tenant_bed_assignments a on a.stay_id=s.id and a.property_id=s.property_id
          join public.properties p on p.id=c.property_id
          where c.id::text=current_setting('app.tenant_checkout_request',true)
            and s.id::text=current_setting('app.tenant_checkout',true)
            and a.id::text=current_setting('app.tenant_checkout_assignment',true)
            and a.bed_id=new.id and a.property_id=v_property_id and a.ended_at is not null
            and s.status='ENDED' and s.actual_checkout_date is not null
            and s.actual_checkout_date=c.actual_checkout_date
            and c.status='APPROVED' and c.tenant_user_id=s.user_id
            and p.deleted_at is null
            and not exists(
              select 1 from public.property_admin_deletion_jobs j
              where j.property_id=p.id
            )
            and not exists(
              select 1 from public.tenant_bed_assignments active
              where active.bed_id=new.id and active.property_id=v_property_id
                and active.ended_at is null
            )
            and not exists(
              select 1 from public.tenant_bed_assignments active
              where active.stay_id=s.id and active.property_id=s.property_id
                and active.ended_at is null
            )
            and (
              (
                p.owner_id=auth.uid()
                and c.reviewed_by=auth.uid()
                and c.admin_resolved_at is null
                and public._tenant_actor('OWNER') is true
              )
              or (
                c.admin_resolved_by=auth.uid()
                and c.admin_resolution='APPROVE'
                and exists(
                  select 1
                  from public.user_roles ur
                  join public.profiles pr on pr.id=ur.user_id
                  where ur.user_id=auth.uid()
                    and ur.role='SUPER_ADMIN'
                    and pr.account_status='ACTIVE'
                    and pr.registration_status='COMPLETED'
                    and auth.jwt()->>'aal'='aal2'
                )
              )
            )
        ) into v_checkout_release;
      end if;
    end if;
  end if;

  if not v_checkout_release then
    perform public._inventory_authorize(v_property_id,true);
  end if;

  if TG_OP='UPDATE' then
    if new.property_id<>old.property_id
      or (to_jsonb(new)->>'id') is distinct from (to_jsonb(old)->>'id') then
      raise exception 'Inventory identity cannot change' using errcode='22023';
    end if;
    if to_jsonb(old)->>'archived_at' is not null then
      raise exception 'Archived inventory is read only';
    end if;
  end if;

  new.updated_at:=clock_timestamp();

  if TG_TABLE_NAME='property_beds' then
    select * into v_room
    from public.property_rooms
    where id=new.room_id and property_id=v_property_id
    for update;
    if not found or v_room.archived_at is not null then
      raise exception 'Room unavailable';
    end if;

    if TG_OP='UPDATE' then
      if old.status='OCCUPIED' and new.status='AVAILABLE' then
        if not v_checkout_release
          or (to_jsonb(new)-array['status','updated_at']) is distinct from
             (to_jsonb(old)-array['status','updated_at'])
          or exists(
            select 1 from public.tenant_bed_assignments active
            where active.bed_id=new.id and active.property_id=new.property_id
              and active.ended_at is null
          ) then
          raise exception 'Checkout bed release requires an approved checkout transition';
        end if;
      elsif new.status='OCCUPIED' or old.status='OCCUPIED' then
        if old.status<>'AVAILABLE' or new.status<>'OCCUPIED'
          or (to_jsonb(new)-array['status','updated_at']) is distinct from
             (to_jsonb(old)-array['status','updated_at'])
          or not exists(
            select 1
            from public.tenant_bed_assignments a
            join public.tenant_stays s on s.id=a.stay_id
            where a.bed_id=new.id and a.property_id=new.property_id
              and a.ended_at is null
              and s.status='ACTIVE' and s.created_by=auth.uid()
              and s.id::text=current_setting('app.tenant_allocation',true)
          ) then
          raise exception 'Occupied status requires validated tenant allocation; checkout and transfer are not available';
        end if;
      end if;
    elsif TG_OP='INSERT' and new.status='OCCUPIED' then
      raise exception 'Occupied beds require validated allocation';
    end if;

    if TG_OP='UPDATE' then
      if new.room_id<>old.room_id or new.code<>old.code then
        raise exception 'Bed room and code are permanent; edit the label instead';
      end if;
    end if;

    if TG_OP='INSERT' then
      if v_room.status<>'ACTIVE'
        or not exists(
          select 1
          from public.property_floors
          where id=v_room.floor_id and active and archived_at is null
        ) then
        raise exception 'New beds require an active room and floor';
      end if;
    end if;

    if TG_OP='UPDATE' then
      if new.archived_at is null
        and (
          v_room.status<>'ACTIVE'
          or v_room.archived_at is not null
          or not exists(
            select 1 from public.property_floors
            where id=v_room.floor_id and active and archived_at is null
          )
        )
        and (old.archived_at is not null or old.status='INACTIVE') then
        raise exception 'Cannot reactivate a bed while its room or floor is inactive or archived';
      end if;
    end if;

    select count(*) into v_count
    from public.property_beds
    where room_id=new.room_id and archived_at is null and id<>new.id;
    if new.archived_at is null and v_count>=v_room.capacity then
      raise exception 'Room capacity exceeded';
    end if;

    if TG_OP='UPDATE' then
      if new.archived_at is not null and old.status in ('OCCUPIED','RESERVED') then
        raise exception 'Occupied or reserved beds cannot be archived';
      end if;
    end if;

  elsif TG_TABLE_NAME='property_rooms' then
    if TG_OP='UPDATE' then
      if (new.sharing_type_id<>old.sharing_type_id
          or new.status<>'ACTIVE'
          or new.archived_at is not null)
        and exists(
          select 1
          from public.tenant_bed_assignments a
          join public.property_beds b on b.id=a.bed_id
          where b.room_id=new.id and a.ended_at is null
        ) then
        raise exception 'Active tenant assignments protect this room';
      end if;
    end if;

    select capacity into v_capacity
    from public.property_sharing_types
    where id=new.sharing_type_id
      and property_id=v_property_id
      and archived_at is null
      and active;
    if not found
      or not exists(
        select 1
        from public.property_floors
        where id=new.floor_id
          and property_id=v_property_id
          and archived_at is null
          and active
      ) then
      raise exception 'Floor/sharing configuration does not belong to this active property inventory';
    end if;
    if new.capacity>v_capacity then
      raise exception 'Room capacity cannot exceed sharing capacity';
    end if;

    if TG_OP='UPDATE' then
      if new.floor_id<>old.floor_id then
        raise exception 'Room floor cannot change; transfers require a dedicated contract';
      end if;
      select count(*) into v_count
      from public.property_beds
      where room_id=new.id and archived_at is null;
      if new.capacity<v_count then
        raise exception 'Capacity is below the existing bed count';
      end if;
      if new.status='INACTIVE'
        and exists(
          select 1 from public.property_beds
          where room_id=new.id and archived_at is null
            and status not in ('INACTIVE','MAINTENANCE')
        ) then
        raise exception 'Inactive rooms cannot retain available or occupied beds';
      end if;
      if new.archived_at is not null
        and exists(
          select 1 from public.property_beds
          where room_id=new.id and archived_at is null
        ) then
        raise exception 'Archive all beds in this room before archiving the room';
      end if;
    end if;

  elsif TG_TABLE_NAME='property_floors' then
    if TG_OP='UPDATE' then
      if (new.archived_at is not null or not new.active)
        and exists(
          select 1 from public.property_rooms r
          where r.floor_id=new.id and r.archived_at is null and r.status='ACTIVE'
        ) then
        raise exception 'Inactive or archived floors cannot retain active rooms';
      end if;
      if new.archived_at is not null
        and exists(
          select 1 from public.property_rooms r
          where r.floor_id=new.id and r.archived_at is null
        ) then
        raise exception 'Archive all rooms on this floor before archiving the floor';
      end if;
      if (new.archived_at is not null or not new.active)
        and exists(
          select 1
          from public.property_beds b
          join public.property_rooms r on r.id=b.room_id
          where r.floor_id=new.id and b.archived_at is null
            and b.status<>'INACTIVE'
        ) then
        raise exception 'Inactive or archived floors cannot retain active beds';
      end if;
    end if;

  elsif TG_TABLE_NAME='property_sharing_types' then
    if TG_OP='UPDATE' then
      if new.capacity<(
        select coalesce(max(r.capacity),0)
        from public.property_rooms r
        where r.sharing_type_id=new.id and r.archived_at is null
      ) then
        raise exception 'Sharing capacity cannot be below existing room capacity';
      end if;
      if (new.archived_at is not null or not new.active)
        and exists(
          select 1 from public.property_rooms
          where sharing_type_id=new.id and archived_at is null
        ) then
        raise exception 'Sharing type is used by existing rooms';
      end if;
    end if;
  end if;

  return new;
end;
$$;

revoke all on function public._guard_property_inventory() from public,anon,authenticated;

commit;
