begin;
-- Reconcile hosted function definitions before manual staging execution.
-- No conversion, billing, payment, manual-onboarding or account-claim function is replaced.
-- Existing active-assignment unique indexes are retained; no historical rows are rewritten.

create table public.bed_reservations (
 id uuid primary key default gen_random_uuid(),
 property_id uuid not null references public.properties(id),
 bed_id uuid not null, onboarding_id uuid not null,
 joining_date date not null, checkout_date date,
 stay_type text not null check(stay_type in ('DAILY','MONTHLY')),
 status text not null default 'RESERVED' check(status in ('RESERVED','ACTIVATED','CANCELLED')),
 terms jsonb not null, terms_input jsonb not null,
 proposal_version integer not null, idempotency_key uuid not null,
 created_by uuid not null references public.profiles(id), created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(), cancelled_at timestamptz, activated_at timestamptz,
 foreign key(bed_id,property_id) references public.property_beds(id,property_id),
 foreign key(onboarding_id,property_id) references public.tenant_onboardings(id,property_id),
 unique(created_by,idempotency_key),
 check((stay_type='DAILY' and checkout_date is not null and checkout_date>joining_date) or (stay_type='MONTHLY' and checkout_date is null)),
 check((status='CANCELLED')=(cancelled_at is not null)),
 check((status='ACTIVATED')=(activated_at is not null))
);
create unique index bed_reservation_one_open_request on public.bed_reservations(onboarding_id) where status='RESERVED';
create index bed_reservation_active_bed_period on public.bed_reservations(bed_id,joining_date) where status='RESERVED';
create index bed_reservation_property_page on public.bed_reservations(property_id,created_at desc,id);
alter table public.bed_reservations enable row level security;
revoke all on public.bed_reservations from public,anon,authenticated;
-- RPC-only access, including owner reads; anonymous users receive aggregates only.

create function public._bed_reservation_overlaps_v1(p_bed_id uuid,p_start date,p_end date,p_ignore_id uuid default null)
returns boolean language sql stable security definer set search_path='' as $$
 select exists(select 1 from public.bed_reservations r
   where r.bed_id=p_bed_id and r.status='RESERVED'
     and (p_ignore_id is null or r.id<>p_ignore_id)
     and daterange(r.joining_date,r.checkout_date,'[)') && daterange(p_start,p_end,'[)'))
$$;
revoke all on function public._bed_reservation_overlaps_v1(uuid,date,date,uuid) from public,anon,authenticated;

-- Trigger checks use a fresh snapshot after waiting on the bed-row lock.
create function public._bed_reservation_conflict_v1(p_bed_id uuid,p_start date,p_end date,p_ignore_id uuid default null)
returns boolean language sql volatile security definer set search_path='' as $$
 select exists(select 1 from public.bed_reservations r
   where r.bed_id=p_bed_id and r.status='RESERVED'
     and (p_ignore_id is null or r.id<>p_ignore_id)
     and daterange(r.joining_date,r.checkout_date,'[)') && daterange(p_start,p_end,'[)'))
$$;
revoke all on function public._bed_reservation_conflict_v1(uuid,date,date,uuid) from public,anon,authenticated;

create function public._bed_transfer_overlaps_v1(p_bed_id uuid,p_start date,p_end date,p_ignore_stay_id uuid default null)
returns boolean language sql volatile security definer set search_path='' as $$
 select exists(select 1 from public.tenant_transfer_requests t
   join public.tenant_stays s on s.id=t.stay_id and s.property_id=t.property_id
   where t.destination_bed_id=p_bed_id and t.status in ('PENDING_TENANT','ACCEPTED','BLOCKED')
     and (p_ignore_stay_id is null or t.stay_id<>p_ignore_stay_id)
     and daterange(t.effective_date,
       case when s.stay_type='DAILY' then s.planned_checkout end,'[)')
       && daterange(p_start,p_end,'[)'))
$$;
revoke all on function public._bed_transfer_overlaps_v1(uuid,date,date,uuid) from public,anon,authenticated;

create function public._bed_next_available_date_v1(p_bed_id uuid,p_start date)
returns date language plpgsql stable security definer set search_path='' as $$
declare v_candidate date:=p_start; v_checkout date; v_count integer; v_open_ended boolean;
begin
 loop
  select max(r.checkout_date),count(*),coalesce(bool_or(r.checkout_date is null),false)
    into v_checkout,v_count,v_open_ended
    from public.bed_reservations r
    where r.bed_id=p_bed_id and r.status='RESERVED'
      and daterange(r.joining_date,r.checkout_date,'[)') @> v_candidate;
  if v_count=0 then return v_candidate; end if;
  if v_open_ended or v_checkout is null or v_checkout<=v_candidate then return null; end if;
  v_candidate:=v_checkout;
 end loop;
end $$;
revoke all on function public._bed_next_available_date_v1(uuid,date) from public,anon,authenticated;

create view public._bed_availability_v1 as
with state as (
 select b.*, timezone('Asia/Kolkata',now())::date as availability_as_of,
   a.id as current_assignment_id,s.id as current_stay_id,o.full_name as occupant_name,
   s.stay_type as occupant_stay_type,s.joining_date as occupant_joining_date,
   s.planned_checkout,s.days as occupant_days,s.stay_type_effective_date,
   a.id is not null as has_assignment,
   a.id is not null and s.id is null as assignment_conflict,
   rs.next_date as next_reservation_date,coalesce(rs.reservations,0) as reservation_count,
   coalesce(rs.reserved_today,false) as reservation_active_today,
   b.archived_at is null and r.archived_at is null and f.archived_at is null and f.active
     and sh.archived_at is null and sh.active and r.status='ACTIVE'
     and b.status not in ('INACTIVE','MAINTENANCE') as operational,
   case when a.id is not null or b.status='OCCUPIED' then 'OCCUPIED'
     when b.archived_at is not null or r.archived_at is not null or f.archived_at is not null or not f.active
       or sh.archived_at is not null or not sh.active or r.status='INACTIVE' or b.status='INACTIVE' then 'INACTIVE'
     when r.status='MAINTENANCE' or b.status='MAINTENANCE' then 'MAINTENANCE'
     when coalesce(rs.reserved_today,false) or b.status='RESERVED' then 'RESERVED'
     else 'AVAILABLE' end as occupancy_status
 from public._property_bed_pricing b
 join public.property_rooms r on r.id=b.room_id and r.property_id=b.property_id
 join public.property_floors f on f.id=b.floor_id and f.property_id=b.property_id
 join public.property_sharing_types sh on sh.id=b.sharing_type_id and sh.property_id=b.property_id
 left join lateral (select ba.* from public.tenant_bed_assignments ba
   where ba.bed_id=b.id and ba.property_id=b.property_id and ba.ended_at is null
   order by ba.started_at desc,ba.id limit 1) a on true
 left join public.tenant_stays s on s.id=a.stay_id and s.property_id=b.property_id and s.status='ACTIVE'
 left join public.tenant_onboardings o on o.id=s.onboarding_id and o.property_id=s.property_id
 left join lateral (select min(br.joining_date) filter(where br.joining_date>=timezone('Asia/Kolkata',now())::date) next_date,
   count(*) reservations,bool_or(daterange(br.joining_date,br.checkout_date,'[)') @> timezone('Asia/Kolkata',now())::date) reserved_today
   from public.bed_reservations br where br.bed_id=b.id and br.property_id=b.property_id and br.status='RESERVED') rs on true
), derived as (
 select state.*,
   operational and not has_assignment and status='AVAILABLE' and not reservation_active_today as available_now,
   operational and not has_assignment and status='AVAILABLE' and effective_daily_rent is not null
     and not public._bed_reservation_overlaps_v1(id,availability_as_of,availability_as_of+1,null) as daily_available_now,
   operational and not has_assignment and status='AVAILABLE' and effective_monthly_rent is not null
     and not public._bed_reservation_overlaps_v1(id,availability_as_of,null,null) as monthly_available_now,
   case
     when operational and has_assignment and occupant_stay_type='DAILY' and planned_checkout>=availability_as_of
       then public._bed_next_available_date_v1(id,planned_checkout)
     when operational and not has_assignment and status='AVAILABLE' and reservation_active_today
       then public._bed_next_available_date_v1(id,availability_as_of)
   end as expected_availability_date,
   case when occupant_stay_type='DAILY' then greatest(0,availability_as_of-planned_checkout) else 0 end as checkout_overdue_days,
   occupant_stay_type='DAILY' and planned_checkout=availability_as_of as checkout_due_today,
   case when occupant_stay_type='DAILY' then greatest(0,least(planned_checkout-coalesce(stay_type_effective_date,occupant_joining_date),availability_as_of-coalesce(stay_type_effective_date,occupant_joining_date))) end as completed_days,
   case when occupant_stay_type='DAILY' then greatest(0,planned_checkout-availability_as_of) end as remaining_days,
   assignment_conflict
     or (has_assignment and public._bed_reservation_overlaps_v1(id,coalesce(stay_type_effective_date,occupant_joining_date),
       case when occupant_stay_type='DAILY' then planned_checkout end,null))
     or (has_assignment and occupant_stay_type='DAILY' and planned_checkout<availability_as_of
       and public._bed_reservation_overlaps_v1(id,availability_as_of,null,null))
     or (reservation_count>0 and not operational) as reservation_conflict
 from state
)
select derived.* from derived;
revoke all on public._bed_availability_v1 from public,anon,authenticated;

create or replace function public._inventory_counts(p_property_id uuid,p_floor_id uuid default null,p_room_id uuid default null)
returns jsonb language sql stable security definer set search_path='' as $$
 select jsonb_build_object('totalBeds',count(*),'totalOperationalBeds',count(*) filter(where operational),
 'availableBeds',count(*) filter(where available_now),'occupiedBeds',count(*) filter(where occupancy_status='OCCUPIED'),
 'reservedBeds',count(*) filter(where occupancy_status='RESERVED'),'futureReservedBeds',count(*) filter(where reservation_count>0),
 'maintenanceBeds',count(*) filter(where occupancy_status='MAINTENANCE'),'inactiveBeds',count(*) filter(where occupancy_status='INACTIVE'),
 'upcomingVacancies',count(*) filter(where expected_availability_date is not null),
 'checkoutOverdue',count(*) filter(where checkout_overdue_days>0),
 'checkoutDueToday',count(*) filter(where checkout_due_today),
 'reservationConflicts',count(*) filter(where reservation_conflict),
 'occupancyPercent',coalesce(round(100.0*count(*) filter(where occupancy_status='OCCUPIED')/nullif(count(*),0),2),0),
 'availabilityAsOf',timezone('Asia/Kolkata',now())::date)
 from public._bed_availability_v1 where property_id=p_property_id and archived_at is null
 and (p_floor_id is null or floor_id=p_floor_id) and (p_room_id is null or room_id=p_room_id)
$$;
revoke all on function public._inventory_counts(uuid,uuid,uuid) from public,anon,authenticated;

-- Serialize reservation commitments with allocations using the same bed-row lock.
-- Reservation dates are stored as typed columns and guarded in the database.
create function public._guard_bed_reservation_v1() returns trigger
language plpgsql security definer set search_path='' as $$
begin
 if tg_op='DELETE' then raise exception 'Reservation history cannot be deleted'; end if;
 if tg_op='UPDATE' and (to_jsonb(new)-array['status','updated_at','cancelled_at','activated_at'])
   is distinct from (to_jsonb(old)-array['status','updated_at','cancelled_at','activated_at']) then
   raise exception 'Reservation terms are immutable; cancel and create a new reservation';
 end if;
 if tg_op='UPDATE' and old.status<>'RESERVED' and new is distinct from old then raise exception 'Reservation is already finalized'; end if;
 perform 1 from public.property_beds where id=new.bed_id and property_id=new.property_id for update;
 if new.status='RESERVED' then
   if public._bed_reservation_conflict_v1(new.bed_id,new.joining_date,new.checkout_date,new.id) then
     raise exception 'Reservation dates overlap another reservation. Resolve the conflict by cancelling one reservation.';
   end if;
   if exists(select 1 from public.tenant_bed_assignments a
     join public.tenant_stays s on s.id=a.stay_id and s.property_id=a.property_id and s.status='ACTIVE'
     where a.bed_id=new.bed_id and a.property_id=new.property_id and a.ended_at is null
       and (s.stay_type<>'DAILY' or s.planned_checkout is null or new.joining_date<s.planned_checkout)) then
     raise exception 'The occupied bed can only be reserved from the active daily stay planned checkout date or later.';
   end if;
   if not exists(select 1 from public._bed_availability_v1 b where b.id=new.bed_id and b.property_id=new.property_id and b.operational
     and ((not b.has_assignment and b.status='AVAILABLE') or
       (b.has_assignment and not b.assignment_conflict and exists(
         select 1 from public.tenant_bed_assignments a join public.tenant_stays s on s.id=a.stay_id and s.property_id=a.property_id and s.status='ACTIVE'
         where a.bed_id=b.id and a.property_id=b.property_id and a.ended_at is null
           and s.stay_type='DAILY' and s.planned_checkout is not null and new.joining_date>=s.planned_checkout)))) then
     raise exception 'Bed is unavailable for these reservation dates';
   end if;
   if public._bed_transfer_overlaps_v1(new.bed_id,new.joining_date,new.checkout_date) then
     raise exception 'Reservation dates overlap an unresolved transfer commitment.';
   end if;
 end if;
 return new;
end $$;
create trigger guard_bed_reservation before insert or update or delete on public.bed_reservations
 for each row execute function public._guard_bed_reservation_v1();
revoke all on function public._guard_bed_reservation_v1() from public,anon,authenticated;

-- Existing partial unique indexes already reject duplicate live assignments.
-- This additional guard protects reserved destinations in onboarding AND transfer execution.
create function public._guard_assignment_reservations_v1() returns trigger
language plpgsql security definer set search_path='' as $$
begin
 if new.ended_at is not null then return new; end if;
 if tg_op='UPDATE' and new.bed_id=old.bed_id and old.ended_at is null then return new; end if;
 perform 1 from public.property_beds where id=new.bed_id and property_id=new.property_id for update;
 if exists(select 1 from public.tenant_stays s where s.id=new.stay_id and s.property_id=new.property_id
   and public._bed_reservation_conflict_v1(new.bed_id,coalesce(s.stay_type_effective_date,s.joining_date),
     case when s.stay_type='DAILY' then s.planned_checkout end,null)) then
   raise exception 'Assignment dates overlap a reservation. Resolve the conflict before assigning this bed.';
 end if;
 if exists(select 1 from public.tenant_stays s where s.id=new.stay_id and s.property_id=new.property_id
   and public._bed_transfer_overlaps_v1(new.bed_id,coalesce(s.stay_type_effective_date,s.joining_date),
     case when s.stay_type='DAILY' then s.planned_checkout end,new.stay_id)) then
   raise exception 'Assignment dates overlap an unresolved transfer commitment.';
 end if;
 if not exists(select 1 from public._bed_availability_v1 where id=new.bed_id and property_id=new.property_id and operational
   and status='AVAILABLE' and not has_assignment) then
   raise exception 'Destination bed is not operational or available';
 end if;
 return new;
end $$;
create trigger assignment_reservation_guard before insert or update of bed_id,ended_at on public.tenant_bed_assignments
 for each row execute function public._guard_assignment_reservations_v1();
revoke all on function public._guard_assignment_reservations_v1() from public,anon,authenticated;

create function public._assert_bed_joining_period_v1(p_property uuid,p_bed uuid,p_onboarding uuid,p_terms jsonb,p_activation boolean default false,p_reservation_id uuid default null)
returns void language plpgsql security definer set search_path='' as $$
declare v_date date:=(p_terms->>'joiningDate')::date; v_end date; v_type text:=p_terms->>'stayType'; v_days integer;
begin
 if v_date is null or v_type is null or v_type not in ('DAILY','MONTHLY') then raise exception 'Joining date and stay type required'; end if;
 if v_type='DAILY' then
  v_days:=(p_terms->>'days')::integer;
  if v_days is null or v_days not between 1 and 3650 then raise exception 'Daily stay needs 1 to 3650 days'; end if;
  v_end:=v_date+v_days;
 end if;
 if p_terms ? 'stayTypeEffectiveDate' then raise exception 'New joining terms cannot include a conversion segment'; end if;
 perform 1 from public.property_beds where id=p_bed and property_id=p_property for update;
 if p_activation then
  if not exists(select 1 from public._bed_availability_v1 where id=p_bed and property_id=p_property and operational
    and status='AVAILABLE' and not has_assignment) then
   raise exception 'Actual checkout is required before activating the incoming tenant.';
  end if;
 elsif not exists(select 1 from public._bed_availability_v1 b where b.id=p_bed and b.property_id=p_property and b.operational
   and ((not b.has_assignment and b.status='AVAILABLE') or exists(
     select 1 from public.tenant_bed_assignments a join public.tenant_stays s on s.id=a.stay_id and s.property_id=a.property_id and s.status='ACTIVE'
     where a.bed_id=p_bed and a.property_id=p_property and a.ended_at is null
       and s.stay_type='DAILY' and s.planned_checkout is not null and v_date>=s.planned_checkout))) then
   raise exception 'Bed is unavailable for the selected joining date.';
 end if;
 if public._bed_reservation_conflict_v1(p_bed,v_date,v_end,p_reservation_id) then
   raise exception 'Selected stay dates overlap another reservation. Resolve the conflict before continuing.';
 end if;
 if public._bed_transfer_overlaps_v1(p_bed,v_date,v_end) then
   raise exception 'Selected stay dates overlap an unresolved transfer commitment.';
 end if;
end $$;
revoke all on function public._assert_bed_joining_period_v1(uuid,uuid,uuid,jsonb,boolean,uuid) from public,anon,authenticated;

create function public._guard_stay_reservation_conflicts_v1() returns trigger
language plpgsql security definer set search_path='' as $$
declare v_bed uuid; v_start date; v_end date;
begin
 if old.status<>'ACTIVE' or new.status<>'ACTIVE'
   or (new.planned_checkout,new.stay_type,new.stay_type_effective_date,new.joining_date)
      is not distinct from
      (old.planned_checkout,old.stay_type,old.stay_type_effective_date,old.joining_date) then
   return new;
 end if;
 select a.bed_id into v_bed from public.tenant_bed_assignments a
   where a.stay_id=new.id and a.property_id=new.property_id and a.ended_at is null
   order by a.started_at desc,a.id limit 1;
 if not found then return new; end if;
 perform 1 from public.property_beds where id=v_bed and property_id=new.property_id for update;
 v_start:=coalesce(new.stay_type_effective_date,new.joining_date);
 v_end:=case when new.stay_type='DAILY' then new.planned_checkout end;
 if public._bed_reservation_conflict_v1(v_bed,v_start,v_end,null) then
   raise exception 'Stay change conflicts with a bed reservation. Use Transfer Tenant or explicitly cancel the conflicting reservation.';
 end if;
 if public._bed_transfer_overlaps_v1(v_bed,v_start,v_end,new.id) then
   raise exception 'Stay change conflicts with an unresolved transfer. Resolve the transfer before changing stay terms.';
 end if;
 return new;
end $$;
create trigger stay_reservation_conflict_guard before update of planned_checkout,stay_type,stay_type_effective_date,joining_date
 on public.tenant_stays for each row execute function public._guard_stay_reservation_conflicts_v1();
revoke all on function public._guard_stay_reservation_conflicts_v1() from public,anon,authenticated;

create function public.owner_reserve_onboarding_bed_v1(p_id uuid,p_bed uuid,p_terms jsonb,p_expected_terms jsonb,p_idempotency_key uuid)
returns jsonb language plpgsql security definer set search_path='' as $$
declare o public.tenant_onboardings; r public.bed_reservations; v_terms jsonb; v_changed boolean; v_id uuid;
begin
 select * into o from public.tenant_onboardings where id=p_id;
 perform public._inventory_authorize(o.property_id,true);
 select * into o from public.tenant_onboardings where id=p_id for update;
 if o.source<>'QR' or o.status not in ('PENDING','AWAITING_CONFIRMATION') then raise exception 'Only pending QR joining requests can be reserved'; end if;
 select * into r from public.bed_reservations where created_by=auth.uid() and idempotency_key=p_idempotency_key;
 if found then
  if r.onboarding_id<>p_id or r.bed_id<>p_bed or r.terms_input is distinct from p_terms or r.terms is distinct from p_expected_terms then raise exception 'Idempotency key already used for different terms'; end if;
  return jsonb_build_object('status',r.status,'reservationId',r.id);
 end if;
 if p_idempotency_key is null or (p_terms->>'joiningDate')::date<=timezone('Asia/Kolkata',now())::date then raise exception 'Choose a future joining date for a reservation'; end if;
 perform public._assert_bed_joining_period_v1(o.property_id,p_bed,p_id,p_terms);
 v_terms:=public._tenant_terms(o.property_id,p_bed,p_terms,true);
 if v_terms is distinct from p_expected_terms then raise exception 'Pricing changed. Refresh and confirm terms.'; end if;
 if o.consent_at is null or o.requested_terms is null then raise exception 'Onboarding consent and requested terms required'; end if;
 perform public._tenant_required_media(p_id);
 v_changed := (v_terms-array['discount','discountPercent','agreedRent','totalRent']) is distinct from (o.requested_terms-array['discount','discountPercent','agreedRent','totalRent'])
   or (v_terms->>'agreedRent')::numeric>(o.requested_terms->>'agreedRent')::numeric;
 if v_changed and not (o.proposed_terms is not distinct from v_terms and coalesce(o.accepted_version=o.proposal_version,false)) then
  update public.tenant_onboardings set status='AWAITING_CONFIRMATION',proposed_terms=v_terms,proposal_version=proposal_version+1,accepted_version=null,acknowledged_at=null,updated_at=now() where id=p_id;
  insert into public.tenant_onboarding_events(onboarding_id,actor_id,event,detail) values(p_id,auth.uid(),'TERMS_PROPOSED',v_terms);
  return jsonb_build_object('status','AWAITING_CONFIRMATION');
 end if;
 insert into public.bed_reservations(property_id,bed_id,onboarding_id,joining_date,checkout_date,stay_type,terms,terms_input,proposal_version,idempotency_key,created_by)
 values(o.property_id,p_bed,p_id,(v_terms->>'joiningDate')::date,(v_terms->>'plannedCheckout')::date,v_terms->>'stayType',v_terms,p_terms,o.proposal_version,p_idempotency_key,auth.uid()) returning id into v_id;
 insert into public.tenant_onboarding_events(onboarding_id,actor_id,event,detail) values(p_id,auth.uid(),'BED_RESERVED',jsonb_build_object('reservationId',v_id,'bedId',p_bed));
 return jsonb_build_object('status','RESERVED','reservationId',v_id);
end $$;
revoke all on function public.owner_reserve_onboarding_bed_v1(uuid,uuid,jsonb,jsonb,uuid) from public,anon;
grant execute on function public.owner_reserve_onboarding_bed_v1(uuid,uuid,jsonb,jsonb,uuid) to authenticated;

create function public.owner_bed_reservations_v1(p_property_id uuid,p_onboarding_id uuid default null,p_offset integer default 0,p_limit integer default 20)
returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
 perform public._inventory_authorize(p_property_id,true);
 if p_offset<0 or p_offset is null or p_limit not between 1 and 50 or p_limit is null then raise exception 'Invalid reservation page'; end if;
 return (with rows as (select r.id,r.onboarding_id,r.bed_id,b.code bed_code,r.joining_date,r.checkout_date,r.stay_type,r.status,r.created_at,
   r.status='RESERVED' and (b.has_assignment or not b.operational or b.status<>'AVAILABLE'
     or public._bed_reservation_conflict_v1(r.bed_id,r.joining_date,r.checkout_date,r.id)
     or public._bed_transfer_overlaps_v1(r.bed_id,r.joining_date,r.checkout_date)) as activation_blocked
   from public.bed_reservations r join public._bed_availability_v1 b on b.id=r.bed_id
   where r.property_id=p_property_id and (p_onboarding_id is null or r.onboarding_id=p_onboarding_id))
 select jsonb_build_object('total',(select count(*) from rows),'items',coalesce((select jsonb_agg(to_jsonb(page) order by created_at desc,id) from (select * from rows order by created_at desc,id limit p_limit offset p_offset) page),'[]'::jsonb)));
end $$;
-- This read uses owner write authorization (including property eligibility); it takes a lock, so is volatile.
alter function public.owner_bed_reservations_v1(uuid,uuid,integer,integer) volatile;
revoke all on function public.owner_bed_reservations_v1(uuid,uuid,integer,integer) from public,anon;
grant execute on function public.owner_bed_reservations_v1(uuid,uuid,integer,integer) to authenticated;

create function public.owner_cancel_bed_reservation_v1(p_id uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare r public.bed_reservations;
begin
 select * into r from public.bed_reservations where id=p_id;
 perform public._inventory_authorize(r.property_id,true);
 select * into r from public.bed_reservations where id=p_id for update;
 if r.status='ACTIVATED' then raise exception 'An activated reservation cannot be cancelled'; end if;
 if r.status='RESERVED' then
  update public.bed_reservations set status='CANCELLED',cancelled_at=now(),updated_at=now() where id=p_id;
  insert into public.tenant_onboarding_events(onboarding_id,actor_id,event,detail) values(r.onboarding_id,auth.uid(),'RESERVATION_CANCELLED',jsonb_build_object('reservationId',r.id));
 end if;
 return jsonb_build_object('status','CANCELLED');
end $$;
revoke all on function public.owner_cancel_bed_reservation_v1(uuid) from public,anon;
grant execute on function public.owner_cancel_bed_reservation_v1(uuid) to authenticated;

create function public.owner_activate_bed_reservation_v1(p_id uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare r public.bed_reservations; v_result jsonb; v_today date:=timezone('Asia/Kolkata',now())::date;
begin
 select * into r from public.bed_reservations where id=p_id;
 perform public._inventory_authorize(r.property_id,true);
 perform 1 from public.tenant_onboardings where id=r.onboarding_id for update;
 select * into r from public.bed_reservations where id=p_id for update;
 if r.status='ACTIVATED' then return jsonb_build_object('status','APPROVED'); end if;
 if r.status<>'RESERVED' or r.joining_date>v_today then raise exception 'Reservation is not ready for joining'; end if;
 if r.checkout_date is not null and r.checkout_date<=v_today then raise exception 'Reserved stay period has elapsed. Cancel and agree new terms.'; end if;
 perform public._assert_bed_joining_period_v1(r.property_id,r.bed_id,r.onboarding_id,r.terms_input,true,r.id);
 if not exists(select 1 from public.tenant_onboardings o where o.id=r.onboarding_id and o.proposal_version=r.proposal_version and o.status in ('PENDING','AWAITING_CONFIRMATION')) then raise exception 'Onboarding terms changed. Cancel and create a new reservation.'; end if;
 -- Remove only this commitment within the transaction; any failure rolls this update back.
 update public.bed_reservations set status='ACTIVATED',activated_at=now(),updated_at=now() where id=p_id;
 v_result:=public.tenant_onboarding_allocate_v1(r.onboarding_id,r.bed_id,r.terms_input,r.terms);
 if v_result->>'status'<>'APPROVED' then raise exception 'Tenant acceptance is required before activation'; end if;
 insert into public.tenant_onboarding_events(onboarding_id,actor_id,event,detail) values(r.onboarding_id,auth.uid(),'RESERVATION_ACTIVATED',jsonb_build_object('reservationId',r.id));
 return v_result;
end $$;
revoke all on function public.owner_activate_bed_reservation_v1(uuid) from public,anon;
grant execute on function public.owner_activate_bed_reservation_v1(uuid) to authenticated;

create or replace function public.list_property_inventory_v1(p_property_id uuid,p_kind text,p_limit integer default 24,p_offset integer default 0,p_filters jsonb default '{}')
returns jsonb language plpgsql stable security definer set search_path=pg_catalog,public,auth as $$
declare v_result jsonb;
begin
  perform public._inventory_authorize(p_property_id);
  if p_kind not in ('floors','sharing','rooms','beds') or p_kind is null
    or p_limit is null or p_limit not between 1 and 100 or p_offset is null or p_offset<0
    or jsonb_typeof(p_filters) is distinct from 'object'
    or p_filters-array['floorId','roomId','sharingId','status','ac','minRent','maxRent','search','expectedDate'] <> '{}'::jsonb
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
    select b.id,0::numeric,b.code,to_jsonb(b) || jsonb_build_object('effective_status',b.occupancy_status,'effective_monthly_rent',b.effective_monthly_rent::text,'effective_daily_rent',b.effective_daily_rent::text,'effective_security_deposit',b.effective_security_deposit::text)
    from public._bed_availability_v1 b where p_kind='beds' and b.property_id=p_property_id and b.archived_at is null
      and (nullif(p_filters->>'floorId','') is null or b.floor_id=(p_filters->>'floorId')::uuid)
      and (nullif(p_filters->>'roomId','') is null or b.room_id=(p_filters->>'roomId')::uuid)
      and (nullif(p_filters->>'sharingId','') is null or b.sharing_type_id=(p_filters->>'sharingId')::uuid)
      and (nullif(p_filters->>'status','') is null or b.occupancy_status=p_filters->>'status')
      and (nullif(p_filters->>'ac','') is null or b.ac=(p_filters->>'ac')::boolean)
      and (nullif(p_filters->>'minRent','') is null or b.effective_monthly_rent>=(p_filters->>'minRent')::numeric)
      and (nullif(p_filters->>'maxRent','') is null or b.effective_monthly_rent<=(p_filters->>'maxRent')::numeric)
      and (nullif(p_filters->>'expectedDate','') is null or b.expected_availability_date=(p_filters->>'expectedDate')::date)
  ), filtered as (select * from rows where nullif(p_filters->>'search','') is null or
    concat_ws(' ',data->>'name',data->>'room_number',data->>'label',data->>'code') ilike '%'||(p_filters->>'search')||'%'),
  page as (select * from filtered order by sort_order,sort_key,id limit p_limit offset p_offset)
  select jsonb_build_object('totalCount',(select count(*) from filtered),'items',coalesce((select jsonb_agg(data order by sort_order,sort_key,id) from page),'[]')) into v_result;
  return v_result;
end;
$$;

create or replace function public.get_property_inventory_summary_v1(p_property_id uuid) returns jsonb
language plpgsql stable security definer set search_path=pg_catalog,public,auth as $$
begin
  perform public._inventory_authorize(p_property_id);
  return public._inventory_counts(p_property_id) || jsonb_build_object(
    'upcomingAvailability',coalesce((select jsonb_agg(to_jsonb(x) order by x.date,x."sharingTypeName") from (
      select expected_availability_date as date,sharing_name as "sharingTypeName",sharing_type_id as "sharingTypeId",count(*) as count
      from public._bed_availability_v1 where property_id=p_property_id and expected_availability_date is not null
      group by expected_availability_date,sharing_name,sharing_type_id order by expected_availability_date,sharing_name limit 12
    ) x),'[]'::jsonb),
    'totalFloors',(select count(*) from public.property_floors where property_id=p_property_id and archived_at is null),
    'totalRooms',(select count(*) from public.property_rooms where property_id=p_property_id and archived_at is null),
    'rentSettings',(select to_jsonb(d) from public.property_rent_settings d where property_id=p_property_id),
    'minRent',(select min(effective_monthly_rent)::text from public._property_bed_pricing where property_id=p_property_id and archived_at is null),
    'maxRent',(select max(effective_monthly_rent)::text from public._property_bed_pricing where property_id=p_property_id and archived_at is null)
  );
end;
$$;

create or replace function public.get_public_property_inventory_v2(p_property_id uuid)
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

  return (with beds as materialized (
    select * from public._bed_availability_v1 where property_id=p_property_id and operational
  ) select jsonb_build_object(
    'availableBeds',(select count(*) from beds where available_now),
    'dailyAvailableNow',(select count(*) from beds where daily_available_now),
    'monthlyAvailableNow',(select count(*) from beds where monthly_available_now),
    'availabilityAsOf',timezone('Asia/Kolkata',now())::date,
    'nextExpectedAvailabilityDate',(select min(expected_availability_date) from beds),
    'sharingTypes',coalesce((select jsonb_agg(x.data order by x.name) from (
      select sh.name,jsonb_build_object(
        'sharingTypeId',sh.id,'name',sh.name,'capacity',sh.capacity,
        'totalOperationalBeds',count(b.id),
        'availableBeds',count(b.id) filter(where b.available_now),
        'dailyAvailableNow',count(b.id) filter(where b.daily_available_now),
        'monthlyAvailableNow',count(b.id) filter(where b.monthly_available_now),
        'nextExpectedAvailabilityDate',min(b.expected_availability_date),
        'upcomingAvailability',coalesce((select jsonb_agg(to_jsonb(u) order by u.date) from (
          select expected_availability_date as date,count(*) as count from beds
          where sharing_type_id=sh.id and expected_availability_date is not null
          group by expected_availability_date order by expected_availability_date limit 3) u),'[]'::jsonb),
        -- Public configured inventory prices, never tenant agreed prices. No vacancy filter.
        'minRent',min(b.effective_monthly_rent)::text,'maxRent',max(b.effective_monthly_rent)::text,
        'dailyMinRent',min(b.effective_daily_rent)::text,'dailyMaxRent',max(b.effective_daily_rent)::text,
        'acAvailable',coalesce(bool_or(b.ac),false),
        'facilities',coalesce((select jsonb_agg(distinct facility.key) from public.property_rooms r
          join public.property_floors f on f.id=r.floor_id and f.property_id=r.property_id
          cross join lateral jsonb_each(r.facilities) facility
          where r.property_id=p_property_id and r.sharing_type_id=sh.id and r.status='ACTIVE'
          and r.archived_at is null and f.archived_at is null and f.active and facility.value='true'::jsonb),'[]'::jsonb)
      ) data from public.property_sharing_types sh left join beds b on b.sharing_type_id=sh.id
      where sh.property_id=p_property_id and sh.active and sh.archived_at is null
      group by sh.id,sh.name,sh.capacity order by sh.name limit 100
    ) x),'[]'::jsonb)
  ));
end $$;

create function public.get_public_property_availability_batch_v1(p_property_ids uuid[]) returns jsonb
language plpgsql stable security definer set search_path='' as $$
begin
 if p_property_ids is null or cardinality(p_property_ids)>50 then raise exception 'At most 50 property IDs are allowed'; end if;
 return coalesce((select jsonb_object_agg(id::text,public.get_public_property_inventory_v2(id))
   from (select distinct unnest(p_property_ids) id) p where id is not null),'{}'::jsonb);
end $$;
revoke all on function public.get_public_property_inventory_v2(uuid) from public;
grant execute on function public.get_public_property_inventory_v2(uuid) to anon,authenticated;
revoke all on function public.get_public_property_availability_batch_v1(uuid[]) from public;
grant execute on function public.get_public_property_availability_batch_v1(uuid[]) to anon,authenticated;

create function public.owner_joining_inventory_v1(p_id uuid,p_kind text,p_terms jsonb,p_filters jsonb default '{}',p_offset integer default 0,p_limit integer default 30)
returns jsonb language plpgsql security definer set search_path='' as $$
declare o public.tenant_onboardings; v_date date:=(p_terms->>'joiningDate')::date; v_days integer; v_end date;
begin
 select * into o from public.tenant_onboardings where id=p_id;
 perform public._inventory_authorize(o.property_id,true);
 if o.source<>'QR' or o.status not in ('PENDING','AWAITING_CONFIRMATION') then raise exception 'Pending QR request required'; end if;
 if p_kind not in ('sharing','floors','rooms','beds') or p_kind is null or p_offset<0 or p_offset is null or p_limit not between 1 and 50 or p_limit is null then raise exception 'Invalid inventory page'; end if;
 if v_date is null or coalesce(p_terms->>'stayType','') not in ('DAILY','MONTHLY') then raise exception 'Joining date and stay type required'; end if;
 if p_terms->>'stayType'='DAILY' then
  v_days:=(p_terms->>'days')::integer;
  if v_days is null or v_days not between 1 and 3650 then raise exception 'Daily stay needs 1 to 3650 days'; end if;
  v_end:=v_date+v_days;
 end if;
 return (with beds as (
   select b.*, b.operational
     and ((not b.has_assignment and b.status='AVAILABLE') or exists(
       select 1 from public.tenant_bed_assignments a join public.tenant_stays s on s.id=a.stay_id and s.property_id=a.property_id and s.status='ACTIVE'
       where a.bed_id=b.id and a.property_id=b.property_id and a.ended_at is null
         and s.stay_type='DAILY' and s.planned_checkout is not null and v_date>=s.planned_checkout))
     and (case when p_terms->>'stayType'='DAILY' then b.effective_daily_rent else b.effective_monthly_rent end) is not null
     and not public._bed_reservation_conflict_v1(b.id,v_date,v_end,null)
     and not public._bed_transfer_overlaps_v1(b.id,v_date,v_end) as eligible
   from public._bed_availability_v1 b where b.property_id=o.property_id and b.archived_at is null
   and (nullif(p_filters->>'sharingId','') is null or b.sharing_type_id=(p_filters->>'sharingId')::uuid)
   and (nullif(p_filters->>'floorId','') is null or b.floor_id=(p_filters->>'floorId')::uuid)
   and (nullif(p_filters->>'roomId','') is null or b.room_id=(p_filters->>'roomId')::uuid)
 ), rows as (
   select b.sharing_type_id id,b.sharing_name label,jsonb_build_object('id',b.sharing_type_id,'label',b.sharing_name,
     'available',count(*) filter(where b.eligible),'ac',bool_or(b.ac)) data
     from beds b where p_kind='sharing' group by b.sharing_type_id,b.sharing_name
   union all select floor_id,floor_name,jsonb_build_object('id',floor_id,'label',floor_name,'available',count(*) filter(where eligible),
     'ac',bool_or(ac)) from beds where p_kind='floors' group by floor_id,floor_name
   union all select room_id,room_number,jsonb_build_object('id',room_id,'label',room_number,'available',count(*) filter(where eligible),'ac',bool_or(ac)) from beds where p_kind='rooms' group by room_id,room_number
   union all select id,code,jsonb_build_object('id',id,'label',code,'eligible',eligible,'monthly',effective_monthly_rent::text,'daily',effective_daily_rent::text,
     'availabilityLabel',case when checkout_overdue_days>0 then 'Checkout overdue'
       when has_assignment and occupant_stay_type='DAILY' and planned_checkout is not null then 'Occupied until planned checkout '||planned_checkout::text||'; actual checkout required'
       when has_assignment then 'Occupied - checkout not scheduled'
       when occupancy_status in ('INACTIVE','MAINTENANCE') then occupancy_status
       when eligible then 'Available for selected dates'
       when public._bed_reservation_conflict_v1(id,v_date,v_end,null) then 'Reserved during selected dates; choose different dates or cancel the conflicting reservation'
       when public._bed_transfer_overlaps_v1(id,v_date,v_end) then 'Transfer is scheduled during selected dates'
       else 'Unavailable for these dates' end) from beds where p_kind='beds'
 ) select jsonb_build_object('total',(select count(*) from rows),'items',coalesce((select jsonb_agg(data order by label,id) from (select * from rows order by label,id limit p_limit offset p_offset) page),'[]'::jsonb)));
end $$;
revoke all on function public.owner_joining_inventory_v1(uuid,text,jsonb,jsonb,integer,integer) from public,anon;
grant execute on function public.owner_joining_inventory_v1(uuid,text,jsonb,jsonb,integer,integer) to authenticated;

create function public._guard_transfer_reservation_v1() returns trigger
language plpgsql security definer set search_path='' as $$
begin
 if new.status not in ('PENDING_TENANT','ACCEPTED','BLOCKED') then return new; end if;
 perform 1 from public.property_beds where id=new.destination_bed_id for update;
 if exists(select 1 from public.tenant_stays s where s.id=new.stay_id and s.property_id=new.property_id
   and public._bed_reservation_conflict_v1(new.destination_bed_id,new.effective_date,
     case when s.stay_type='DAILY' then s.planned_checkout end,null)) then
   raise exception 'Transfer dates overlap a bed reservation. Resolve the conflict before transferring.';
 end if;
 if exists(select 1 from public.tenant_stays s where s.id=new.stay_id and s.property_id=new.property_id
   and public._bed_transfer_overlaps_v1(new.destination_bed_id,new.effective_date,
     case when s.stay_type='DAILY' then s.planned_checkout end,new.stay_id)) then
   raise exception 'Transfer dates overlap another transfer commitment.';
 end if;
 return new;
end $$;
create trigger transfer_reservation_guard before insert or update of destination_bed_id,status on public.tenant_transfer_requests
 for each row execute function public._guard_transfer_reservation_v1();
revoke all on function public._guard_transfer_reservation_v1() from public,anon,authenticated;

create function public._require_explicit_reservation_cancellation_v1() returns trigger
language plpgsql security definer set search_path='' as $$
begin
 if new.status in ('REJECTED','CANCELLED') and new.status is distinct from old.status then
  if exists(select 1 from public.bed_reservations where onboarding_id=new.id and status='RESERVED') then
   raise exception 'Explicitly cancel the bed reservation before closing this joining request.';
  end if;
 end if;
 return new;
end $$;
create trigger require_explicit_reservation_cancellation before update of status on public.tenant_onboardings
 for each row execute function public._require_explicit_reservation_cancellation_v1();
revoke all on function public._require_explicit_reservation_cancellation_v1() from public,anon,authenticated;

-- Narrow guarded patches preserve the live definitions and refuse unexpected function bodies.
-- No Change Stay Type, conversion execution, billing, payment or manual branch is patched.
do $patch$
declare item record; definition text;
begin
 for item in select * from (values
 ('public._tenant_terms(uuid,uuid,jsonb,boolean)'::regprocedure,
  $old$  select * into b
  from public._property_bed_pricing
  where id = p_bed and property_id = p_property
    and archived_at is null and effective_status = 'AVAILABLE';
  if not found
    or exists (
      select 1 from public.tenant_bed_assignments
      where bed_id = p_bed and ended_at is null
    )$old$,
  $new$  select * into b
  from public._property_bed_pricing
  where id = p_bed and property_id = p_property
    and archived_at is null;
  if not found
    or not exists (
      select 1 from public._bed_availability_v1 av
      where av.id = p_bed and av.property_id = p_property and av.operational
        and ((not av.has_assignment and av.status = 'AVAILABLE')
          or (av.has_assignment and av.occupant_stay_type = 'DAILY'
            and av.planned_checkout <= coalesce(nullif(p_terms ->> 'stayTypeEffectiveDate','')::date,
              (p_terms ->> 'joiningDate')::date)))
    )$new$),
 ('public._tenant_terms(uuid,uuid,jsonb,boolean)'::regprocedure,
  $old$  else
    v_checkout_origin := v_date;
  end if;
  v_base := case when v_type = 'DAILY'$old$,
  $new$  else
    v_checkout_origin := v_date;
  end if;
  if public._bed_reservation_conflict_v1(p_bed,v_checkout_origin,
    case when v_type='DAILY' then v_checkout_origin+v_days end,null) then
    raise exception 'Selected stay dates overlap a bed reservation.';
  end if;
  v_base := case when v_type = 'DAILY'$new$),
 ('public.tenant_onboarding_allocate_v1(uuid,uuid,jsonb,jsonb)'::regprocedure,
  $old$  v_terms := public._tenant_terms(o.property_id, p_bed, p_terms, true);$old$,
  $new$  if o.source='QR' then
    if (p_terms->>'joiningDate')::date>timezone('Asia/Kolkata',now())::date then
      raise exception 'Future joining requires an owner reservation, not an active stay';
    end if;
    perform public._assert_bed_joining_period_v1(o.property_id,p_bed,p_id,p_terms,true);
  end if;
  if (p_terms->>'joiningDate')::date=timezone('Asia/Kolkata',now())::date
   and exists(select 1 from public.tenant_bed_assignments a
     where a.bed_id=p_bed and a.property_id=o.property_id and a.ended_at is null) then
   raise exception 'Actual checkout is required before same-day allocation of an occupied bed.';
  end if;
  v_terms := public._tenant_terms(o.property_id, p_bed, p_terms, true);$new$),
 ('public.tenant_onboarding_review_v1(uuid,text,integer,text)'::regprocedure,
  $old$    update public.tenant_onboardings
    set accepted_version = proposal_version,$old$,
  $new$    if o.source='QR' then
      perform public._assert_bed_joining_period_v1(o.property_id,(o.proposed_terms->>'bedId')::uuid,o.id,o.proposed_terms);
    end if;
    update public.tenant_onboardings
    set accepted_version = proposal_version,$new$),
 ('public.tenant_onboarding_list_v1(text,jsonb,integer,integer)'::regprocedure,
  $old$     and (p_mode='REQUESTS' or s.id is not null)$old$,
  $new$     and (p_mode='REQUESTS' or s.id is not null)
     and (p_mode<>'STAYS' or not public._tenant_actor('OWNER') or s.status='ACTIVE')
     and (p_mode<>'REQUESTS' or not public._tenant_actor('OWNER') or o.status in ('PENDING','AWAITING_CONFIRMATION'))$new$)
 ) as patches(signature,old_fragment,new_fragment)
 loop
   definition:=pg_get_functiondef(item.signature);
   if (length(definition)-length(replace(definition,item.old_fragment,'')))/length(item.old_fragment)<>1 then
     raise exception 'Unexpected function body for %. Reconcile hosted definitions before applying.',item.signature;
   end if;
   execute replace(definition,item.old_fragment,item.new_fragment);
 end loop;
end $patch$;

notify pgrst,'reload schema';
commit;
