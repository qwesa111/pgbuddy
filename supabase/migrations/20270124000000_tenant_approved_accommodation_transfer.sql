begin;
-- M57: Tenant-approved same-property accommodation transfers. LOCAL PREPARATION ONLY.
-- Requires reconciled M51 and notification foundation. M56 is optional.
drop index if exists public.tenant_transfer_one_reserved_bed;
drop trigger if exists transfer_reserved_bed on public.property_beds;
drop trigger if exists transfer_reserved_assignment on public.tenant_bed_assignments;
drop function if exists public._guard_transfer_reservation_v1();
do $$
begin
 if to_regprocedure('public._owner_tenant_transfer_m51_v1(uuid,uuid,numeric,date,text,text,text)') is null
    and to_regprocedure('public.owner_tenant_transfer_v1(uuid,uuid,numeric,date,text,text,text)') is not null then
  alter function public.owner_tenant_transfer_v1(uuid,uuid,numeric,date,text,text,text)
   rename to _owner_tenant_transfer_m51_v1;
 end if;
end $$;
create table if not exists public.tenant_transfer_requests (
 id uuid primary key default gen_random_uuid(),
 stay_id uuid not null, property_id uuid not null,
 tenant_user_id uuid not null references public.profiles(id),
 owner_id uuid not null references public.profiles(id),
 source_assignment_id uuid not null references public.tenant_bed_assignments(id),
 source_bed_id uuid not null, destination_bed_id uuid not null,
 source_terms jsonb not null, proposed_terms jsonb not null,
 source_agreement jsonb not null, source_stay_updated_at timestamptz not null,
 proposed_base_rent numeric(12,2) not null check(proposed_base_rent>=0),
 proposed_agreed_rent numeric(12,2) not null check(proposed_agreed_rent>=0 and proposed_agreed_rent<=proposed_base_rent),
 effective_date date not null, rent_applicable_date date,
 reason text not null check(reason in ('Tenant Request','Room Upgrade','Room Downgrade','Maintenance','Sharing Change','Other')),
 notes text check(length(notes)<=2000),
 request_version integer not null check(request_version>0),
 status text not null default 'PENDING_TENANT' check(status in ('PENDING_TENANT','ACCEPTED','REJECTED','CANCELLED','EXPIRED','COMPLETED','BLOCKED')),
 idempotency_key text not null check(length(idempotency_key) between 8 and 100),
 accepted_by uuid references public.profiles(id), accepted_at timestamptz,
 accepted_version integer, accepted_terms jsonb,
 rejection_reason text check(length(rejection_reason)<=1000),
 expires_at timestamptz not null, completed_at timestamptz,
 execution_result jsonb not null default '{}',
 created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
 foreign key(stay_id) references public.tenant_stays(id),
 foreign key(property_id) references public.properties(id),
 foreign key(source_bed_id,property_id) references public.property_beds(id,property_id),
 foreign key(destination_bed_id,property_id) references public.property_beds(id,property_id),
 check(source_bed_id<>destination_bed_id), unique(stay_id,request_version), unique(owner_id,idempotency_key),
 check(status not in ('ACCEPTED','COMPLETED') or
  (accepted_by is not null and accepted_by=tenant_user_id and accepted_at is not null
   and accepted_version is not null and accepted_version=request_version and accepted_terms is not null and accepted_terms=jsonb_build_object('accommodation',proposed_terms,'effectiveDate',effective_date,'rentApplicableDate',rent_applicable_date,'reason',reason,'notes',notes,'version',request_version)))
);

do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conrelid='public.tenant_transfer_requests'::regclass
      and conname='tenant_transfer_requests_stay_id_fkey'
  ) then
    alter table public.tenant_transfer_requests
      add constraint tenant_transfer_requests_stay_id_fkey
      foreign key(stay_id) references public.tenant_stays(id);
  end if;
  if not exists (
    select 1 from pg_constraint
    where conrelid='public.tenant_transfer_requests'::regclass
      and conname='tenant_transfer_requests_property_id_fkey'
  ) then
    alter table public.tenant_transfer_requests
      add constraint tenant_transfer_requests_property_id_fkey
      foreign key(property_id) references public.properties(id);
  end if;
end $$;
create unique index tenant_transfer_one_open_stay on public.tenant_transfer_requests(stay_id)
 where status in ('PENDING_TENANT','ACCEPTED','BLOCKED');
create index tenant_transfer_tenant_page on public.tenant_transfer_requests(tenant_user_id,created_at desc,id);
create index tenant_transfer_owner_page on public.tenant_transfer_requests(owner_id,created_at desc,id);
alter table public.tenant_transfer_requests enable row level security;
revoke all on public.tenant_transfer_requests from public,anon,authenticated;

create or replace function public._guard_transfer_terms_v1() returns trigger
language plpgsql security definer set search_path=pg_catalog,public as $$
begin
 if (to_jsonb(new)-array['status','accepted_by','accepted_at','accepted_version','accepted_terms','rejection_reason','completed_at','execution_result','updated_at'])
 is distinct from (to_jsonb(old)-array['status','accepted_by','accepted_at','accepted_version','accepted_terms','rejection_reason','completed_at','execution_result','updated_at'])
 then raise exception 'Transfer proposal terms are immutable. Cancel and issue a new version'; end if;
 if old.accepted_at is not null and (new.accepted_by,new.accepted_at,new.accepted_version,new.accepted_terms)
 is distinct from (old.accepted_by,old.accepted_at,old.accepted_version,old.accepted_terms)
 then raise exception 'Recorded tenant acceptance is immutable'; end if;
 return new;
end $$;
drop trigger if exists guard_transfer_terms on public.tenant_transfer_requests;
create trigger guard_transfer_terms before update on public.tenant_transfer_requests for each row execute function public._guard_transfer_terms_v1();
revoke all on function public._guard_transfer_terms_v1() from public,anon,authenticated;

create or replace function public._transfer_owner_valid_v1(p_property uuid,p_owner uuid) returns boolean
language sql stable security definer set search_path=pg_catalog,public as $$
 select exists(select 1 from public.properties p join public.profiles u on u.id=p.owner_id
 join public.user_roles r on r.user_id=u.id join public.owner_profiles op on op.user_id=u.id where p.id=p_property and p.owner_id=p_owner
 and p.deleted_at is null and p.approval_status='APPROVED' and u.account_status='ACTIVE'
 and u.registration_status='COMPLETED' and r.role='OWNER'
 and not exists(select 1 from public.property_admin_deletion_jobs j where j.property_id=p.id))
$$;

create or replace function public._owner_tenant_transfer_m51_v1(
  p_stay_id uuid,p_bed_id uuid,p_agreed_rent numeric,p_effective_date date,
  p_reason text,p_notes text,p_idempotency_key text
) returns jsonb
language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare
  v_property uuid;
  v_stay public.tenant_stays;
  v_agreement public.tenant_billing_agreements;
  v_existing public.tenant_mutation_requests;
  v_old_assignment public.tenant_bed_assignments;
  v_old_bed public.property_beds;
  v_new_bed public.property_beds;
  v_room public.property_rooms;
  v_floor public.property_floors;
  v_sharing public.property_sharing_types;
  v_terms jsonb;
  v_security_deposit numeric(12,2);
  v_payload jsonb;
  v_result jsonb;
begin
  if p_stay_id is null or p_bed_id is null or p_idempotency_key is null
    or char_length(btrim(p_idempotency_key)) not between 8 and 100
    or p_reason is null or char_length(btrim(p_reason)) not between 3 and 100
    or (p_notes is not null and char_length(p_notes)>2000) then
    raise exception 'Invalid tenant transfer request';
  end if;

  select property_id into v_property
  from public.tenant_stays where id=p_stay_id for update;
  if not found or not (
    coalesce(public._rent_owner_authorized(v_property),false)
    or exists(
      select 1 from public.tenant_transfer_requests tr
      join public.tenant_stays s on s.id=tr.stay_id and s.property_id=tr.property_id
      where tr.id::text=current_setting('app.tenant_transfer_authorization',true)
        and tr.stay_id=p_stay_id and tr.property_id=v_property
        and s.status='ACTIVE' and s.user_id=auth.uid()
        and tr.destination_bed_id=p_bed_id
        and tr.proposed_agreed_rent=p_agreed_rent
        and tr.reason=btrim(p_reason)
        and tr.notes is not distinct from nullif(btrim(p_notes),'')
        and 'approved:'||tr.id::text=p_idempotency_key
        and tr.status='ACCEPTED' and tr.tenant_user_id=auth.uid()
        and tr.accepted_by=auth.uid() and tr.accepted_at is not null
        and timezone('Asia/Kolkata',tr.accepted_at)::date=p_effective_date
        and tr.accepted_version=tr.request_version
        and tr.accepted_terms=jsonb_build_object('accommodation',tr.proposed_terms,
          'effectiveDate',tr.effective_date,'rentApplicableDate',tr.rent_applicable_date,
          'reason',tr.reason,'notes',tr.notes,'version',tr.request_version)
        and public._tenant_actor('TENANT') is true
        and public._transfer_owner_valid_v1(v_property,tr.owner_id)
    )
  ) then
    raise exception 'Active tenant stay not found or owner access required' using errcode='42501';
  end if;

  select * into v_stay
  from public.tenant_stays
  where id=p_stay_id and property_id=v_property and status='ACTIVE'
  for update;
  if not found then raise exception 'Active tenant stay not found'; end if;

  v_payload:=jsonb_build_object('bedId',p_bed_id,'agreedRent',p_agreed_rent,
    'effectiveDate',p_effective_date,'reason',btrim(p_reason),
    'notes',nullif(btrim(p_notes),''));
  select * into v_existing from public.tenant_mutation_requests
  where kind='TENANT_TRANSFER' and stay_id=p_stay_id
    and idempotency_key=btrim(p_idempotency_key) for update;
  if found then
    if v_existing.property_id is distinct from v_property
      or v_existing.payload is distinct from v_payload then
      raise exception 'Idempotency key reused with different tenant transfer data';
    end if;
    return v_existing.result||jsonb_build_object('status','RECOVERED');
  end if;
  if p_effective_date is distinct from timezone('Asia/Kolkata',now())::date then
    raise exception 'Tenant transfers must use the current Asia/Kolkata business date';
  end if;
  if p_effective_date<v_stay.joining_date
    or (v_stay.planned_checkout is not null and p_effective_date>=v_stay.planned_checkout) then
    raise exception 'Effective date must be within the active stay';
  end if;

  select * into v_old_assignment from public.tenant_bed_assignments
  where stay_id=v_stay.id and property_id=v_property and ended_at is null
  order by started_at desc,id desc for update;
  if not found then raise exception 'Exactly one active bed assignment is required'; end if;
  if exists(select 1 from public.tenant_bed_assignments
    where stay_id=v_stay.id and property_id=v_property and ended_at is null
      and id<>v_old_assignment.id) then
    raise exception 'Exactly one active bed assignment is required';
  end if;

  select * into v_old_bed from public.property_beds
  where id=v_old_assignment.bed_id and property_id=v_property for update;
  select * into v_new_bed from public.property_beds
  where id=p_bed_id and property_id=v_property for update;
  if not found or v_old_assignment.bed_id=v_new_bed.id then
    raise exception 'Select a different available bed';
  end if;
  if v_new_bed.status<>'AVAILABLE' or v_new_bed.archived_at is not null
    or exists(select 1 from public.tenant_bed_assignments
      where bed_id=p_bed_id and property_id=v_property and ended_at is null) then
    raise exception 'Selected bed is no longer available';
  end if;

  select * into v_room from public.property_rooms
  where id=v_new_bed.room_id and property_id=v_property for update;
  if not found or v_room.status<>'ACTIVE' or v_room.archived_at is not null then
    raise exception 'Destination room is not active';
  end if;
  select * into v_floor from public.property_floors
  where id=v_room.floor_id and property_id=v_property for update;
  if not found or not v_floor.active or v_floor.archived_at is not null then
    raise exception 'Destination floor is not active';
  end if;
  select * into v_sharing from public.property_sharing_types
  where id=v_room.sharing_type_id and property_id=v_property for update;
  if not found or not v_sharing.active or v_sharing.archived_at is not null then
    raise exception 'Destination sharing configuration is not active';
  end if;

  v_terms:=public._tenant_terms(v_property,p_bed_id,jsonb_build_object(
    'joiningDate',v_stay.joining_date,'stayType',v_stay.stay_type,
    'days',v_stay.days,'agreedRent',p_agreed_rent::text),true);
  v_security_deposit:=v_stay.security_deposit;
  v_terms:=(v_stay.terms||v_terms)||jsonb_build_object(
    'deposit',case when v_security_deposit is null then null else v_security_deposit::text end);

  select * into v_agreement from public.tenant_billing_agreements
  where stay_id=p_stay_id and property_id=v_property and status='ACTIVE' for update;
  insert into public.tenant_mutation_requests(
    kind,stay_id,property_id,idempotency_key,payload,result,actor_id
  ) values('TENANT_TRANSFER',p_stay_id,v_property,btrim(p_idempotency_key),
    v_payload,'{}'::jsonb,auth.uid());

  update public.tenant_bed_assignments set ended_at=now()
  where id=v_old_assignment.id and ended_at is null;
  if not found then raise exception 'Active bed allocation changed; refresh and retry'; end if;
  insert into public.tenant_bed_assignments(stay_id,property_id,bed_id,created_by)
  values(p_stay_id,v_property,p_bed_id,auth.uid());

  perform set_config('app.tenant_transfer',p_stay_id::text,true);
  update public.property_beds set status='AVAILABLE'
  where id=v_old_bed.id and property_id=v_property and status='OCCUPIED';
  if not found then raise exception 'Old bed release conflicted with allocation state'; end if;
  update public.property_beds set status='OCCUPIED'
  where id=p_bed_id and property_id=v_property and status='AVAILABLE';
  if not found then raise exception 'New bed allocation conflicted with inventory state'; end if;

  update public.tenant_stays set base_rent=(v_terms->>'baseRent')::numeric,
    agreed_rent=(v_terms->>'agreedRent')::numeric,security_deposit=v_security_deposit,
    terms=v_terms,updated_at=now()
  where id=p_stay_id and status='ACTIVE';
  if not found then raise exception 'Active tenant stay changed; refresh and retry'; end if;
  if v_agreement.id is not null then
    update public.tenant_billing_agreements set agreed_rent=(v_terms->>'agreedRent')::numeric,
      terms_snapshot=terms_snapshot||jsonb_build_object(
        'baseRent',(v_terms->>'baseRent')::numeric,
        'previousAgreedRent',coalesce(v_agreement.agreed_rent,v_stay.agreed_rent),
        'agreedRent',(v_terms->>'agreedRent')::numeric,
        'previousDiscount',greatest(0,v_stay.base_rent-coalesce(v_agreement.agreed_rent,v_stay.agreed_rent)),
        'discount',(v_terms->>'discount')::numeric,'transferReason',btrim(p_reason),
        'transferEffectiveDate',p_effective_date),
      updated_by=auth.uid(),updated_at=now()
    where id=v_agreement.id and status='ACTIVE';
    insert into public.tenant_billing_events(
      property_id,stay_id,agreement_id,actor_id,event,detail
    ) values(v_property,p_stay_id,v_agreement.id,auth.uid(),'TENANT_TRANSFERRED',
      jsonb_build_object('fromBedId',v_old_bed.id,'toBedId',p_bed_id,
        'effectiveDate',p_effective_date,'reason',btrim(p_reason),
        'notes',nullif(btrim(p_notes),''),'previousAgreedRent',
        coalesce(v_agreement.agreed_rent,v_stay.agreed_rent),
        'revisedAgreedRent',(v_terms->>'agreedRent')::numeric));
  end if;
  insert into public.tenant_onboarding_events(onboarding_id,actor_id,event,detail)
  values(v_stay.onboarding_id,auth.uid(),'TENANT_TRANSFERRED',
    jsonb_build_object('stayId',p_stay_id,'fromBedId',v_old_bed.id,
      'toBedId',p_bed_id,'terms',v_terms,'effectiveDate',p_effective_date,
      'reason',btrim(p_reason),'notes',nullif(btrim(p_notes),'')));

  v_result:=jsonb_build_object('stayId',p_stay_id,'bedId',p_bed_id,
    'terms',v_terms,'effectiveDate',p_effective_date,
    'subsequentBillingOnly',v_agreement.id is not null and exists(
      select 1 from public.tenant_rent_invoices i
      where i.agreement_id=v_agreement.id and i.stay_id=p_stay_id
        and i.property_id=v_property and i.lifecycle_status='ISSUED'
        and i.period_start<=p_effective_date and i.period_end>p_effective_date),
    'billingNotCommenced',v_agreement.id is null,'status','RECORDED');
  update public.tenant_mutation_requests set result=v_result,updated_at=now()
  where kind='TENANT_TRANSFER' and stay_id=p_stay_id
    and idempotency_key=btrim(p_idempotency_key);
  return v_result;
end
$$;
revoke all on function public._owner_tenant_transfer_m51_v1(uuid,uuid,numeric,date,text,text,text)
 from public,anon,authenticated,service_role;

create or replace function public._transfer_notify_v1(p_id uuid,p_event text) returns void
language plpgsql security definer set search_path=pg_catalog,public as $$
declare r public.tenant_transfer_requests; u uuid; role_name text;
begin
 select * into strict r from public.tenant_transfer_requests where id=p_id;
 foreach role_name in array array['OWNER','TENANT'] loop
  u:=case when role_name='OWNER' then r.owner_id else r.tenant_user_id end;
  insert into public.app_notifications(user_id,target_role,title,body,route,category,reference_type,reference_id)
  values(u,role_name,'Accommodation Transfer Request',
   case when p_event='PENDING_TENANT' then 'Review the proposed accommodation and rent in My Requests.'
        else 'Accommodation transfer: '||replace(lower(p_event),'_',' ')||'. Review the request for details.' end,
   case when role_name='TENANT' then '/tenant/requests/transfers/' else '/owner/tenant-transfers/' end||r.id::text,
   'RENT','tenant_transfer_'||lower(p_event),r.id)
  on conflict(user_id,target_role,title,reference_type,reference_id)
   where reference_type is not null and reference_id is not null do nothing;
 end loop;
 insert into public.tenant_onboarding_events(onboarding_id,actor_id,event,detail)
 select s.onboarding_id,auth.uid(),'TENANT_TRANSFER_'||p_event,
 jsonb_build_object('requestId',r.id,'version',r.request_version,'status',r.status)
 from public.tenant_stays s where s.id=r.stay_id;
end $$;

create or replace function public._transfer_quote_v1(p_stay uuid,p_bed uuid,p_rent numeric,p_date date) returns jsonb
language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare s public.tenant_stays; a public.tenant_bed_assignments; b public.tenant_billing_agreements;
 t jsonb; rent_date date; today date:=timezone('Asia/Kolkata',now())::date;
 v_conversion_conflict boolean:=false;
begin
 select * into s from public.tenant_stays where id=p_stay;
 if s.id is null or s.status<>'ACTIVE' then raise exception 'Active stay required'; end if;
 if public._transfer_owner_valid_v1(s.property_id,auth.uid()) is distinct from true then raise exception 'An active owner and approved property are required' using errcode='42501'; end if;
 if s.user_id is null then raise exception 'Link the tenant account before sending a transfer request'; end if;
 if p_date is null or p_date<>today or p_date<s.joining_date
 or (s.planned_checkout is not null and p_date>=s.planned_checkout) then
 raise exception 'Accommodation transfers execute immediately; choose today as the effective date'; end if;
 if p_rent is null or p_rent::text in ('NaN','Infinity','-Infinity') or p_rent<>round(p_rent,2) then
 raise exception 'Enter a finite rent with at most two decimal places'; end if;
 select * into a from public.tenant_bed_assignments where stay_id=s.id and ended_at is null;
 if a.id is null or a.bed_id=p_bed then raise exception 'Select a different available bed'; end if;
 if exists(select 1 from public.tenant_checkout_requests where stay_id=s.id and status in ('PENDING','DISPUTED')) then
 raise exception 'Resolve the open checkout or stay-type request before transferring'; end if;
 if to_regclass('public.tenant_stay_conversion_requests') is not null then
 execute 'select exists(select 1 from public.tenant_stay_conversion_requests where stay_id=$1 and status in (''PENDING_TENANT'',''ACCEPTED''))'
 into v_conversion_conflict using s.id;
 if v_conversion_conflict then raise exception 'Resolve the open checkout or stay-type request before transferring'; end if;
 end if;
 if not exists(select 1 from public.property_beds where id=p_bed and property_id=s.property_id) then
  raise exception 'Destination bed must belong to the tenant current property'; end if;
 if not exists(select 1 from public.property_beds bed join public.property_rooms room on room.id=bed.room_id and room.property_id=bed.property_id
 join public.property_floors f on f.id=room.floor_id and f.property_id=room.property_id
 join public.property_sharing_types sh on sh.id=room.sharing_type_id and sh.property_id=room.property_id
 where bed.id=p_bed and bed.property_id=s.property_id and bed.status='AVAILABLE' and bed.archived_at is null
 and room.status='ACTIVE' and room.archived_at is null and f.active and f.archived_at is null and sh.active and sh.archived_at is null)
 then raise exception 'Destination inventory is not active'; end if;
 t:=public._tenant_terms(s.property_id,p_bed,jsonb_build_object('joiningDate',s.joining_date,'stayType',s.stay_type,'days',s.days,'agreedRent',p_rent::text),true);
 t:=t||jsonb_build_object('deposit',s.security_deposit::text);
 select * into b from public.tenant_billing_agreements where stay_id=s.id and status='ACTIVE';
 rent_date:=p_date;
 if p_rent is distinct from s.agreed_rent then
  if s.stay_type='DAILY' and exists(select 1 from public.tenant_rent_invoices where stay_id=s.id and lifecycle_status='ISSUED') then
   raise exception 'An issued daily-stay invoice cannot be repriced. Keep the current agreed daily rent for this transfer';
  end if;
  select greatest(p_date,coalesce(max(period_end),p_date)) into rent_date
  from public.tenant_rent_invoices where stay_id=s.id and lifecycle_status='ISSUED';
 end if;
 return jsonb_build_object('sourceAssignmentId',a.id,'sourceBedId',a.bed_id,'sourceTerms',s.terms,
 'proposedTerms',t,'sourceAgreement',coalesce(to_jsonb(b),'{}'::jsonb),'sourceStayUpdatedAt',s.updated_at,
 'effectiveDate',p_date,'rentApplicableDate',case when p_rent=s.agreed_rent then null else rent_date end);
end $$;

create or replace function public.owner_preview_tenant_transfer_v1(p_stay_id uuid,p_bed_id uuid,p_agreed_rent numeric,p_effective_date date) returns jsonb
language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare prop uuid;
begin
 select property_id into prop from public.tenant_stays where id=p_stay_id;
 if public._rent_owner_authorized(prop) is distinct from true then raise exception 'Owner access required' using errcode='42501'; end if;
 return public._transfer_quote_v1(p_stay_id,p_bed_id,p_agreed_rent,p_effective_date);
end $$;

create or replace function public.owner_request_tenant_transfer_v1(p_stay_id uuid,p_bed_id uuid,p_agreed_rent numeric,p_effective_date date,p_reason text,p_notes text,p_idempotency_key text,p_expected_terms jsonb) returns jsonb
language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare s public.tenant_stays; r public.tenant_transfer_requests; q jsonb; version integer;
begin
 select * into s from public.tenant_stays where id=p_stay_id for update;
 if public._rent_owner_authorized(s.property_id) is distinct from true then raise exception 'Owner access required' using errcode='42501'; end if;
 if p_idempotency_key is null or length(btrim(p_idempotency_key)) not between 8 and 100 then raise exception 'Valid idempotency key required'; end if;
 if p_reason is null or p_reason not in ('Tenant Request','Room Upgrade','Room Downgrade','Maintenance','Sharing Change','Other') then
  raise exception 'Choose a valid same-property transfer reason'; end if;
 select * into r from public.tenant_transfer_requests where owner_id=auth.uid() and idempotency_key=btrim(p_idempotency_key);
 if found then
  if r.stay_id is distinct from p_stay_id or r.destination_bed_id is distinct from p_bed_id
  or r.proposed_agreed_rent is distinct from p_agreed_rent or r.effective_date is distinct from p_effective_date
  or r.reason is distinct from p_reason or r.notes is distinct from nullif(btrim(p_notes),'')
  or r.proposed_terms is distinct from p_expected_terms->'proposedTerms'
  or r.source_terms is distinct from p_expected_terms->'sourceTerms'
  or r.rent_applicable_date is distinct from (p_expected_terms->>'rentApplicableDate')::date
  then raise exception 'Idempotency key reused with different transfer terms'; end if;
  return to_jsonb(r);
 end if;
 if exists(select 1 from public.tenant_transfer_requests where stay_id=s.id and status in ('PENDING_TENANT','ACCEPTED','BLOCKED')) then raise exception 'Cancel the existing transfer request before proposing revised terms'; end if;
 perform 1 from public.property_beds where id in (p_bed_id,(s.terms->>'bedId')::uuid) order by id for update;
 q:=public._transfer_quote_v1(p_stay_id,p_bed_id,p_agreed_rent,p_effective_date);
 if p_expected_terms is distinct from q then raise exception 'Accommodation or billing terms changed. Go back and review the refreshed proposal before sending'; end if;
 select coalesce(max(request_version),0)+1 into version from public.tenant_transfer_requests where stay_id=s.id;
 insert into public.tenant_transfer_requests(stay_id,property_id,tenant_user_id,owner_id,source_assignment_id,source_bed_id,destination_bed_id,
 source_terms,proposed_terms,source_agreement,source_stay_updated_at,proposed_base_rent,proposed_agreed_rent,effective_date,rent_applicable_date,reason,notes,request_version,idempotency_key,expires_at)
 values(s.id,s.property_id,s.user_id,auth.uid(),(q->>'sourceAssignmentId')::uuid,(q->>'sourceBedId')::uuid,p_bed_id,
 q->'sourceTerms',q->'proposedTerms',q->'sourceAgreement',s.updated_at,(q->'proposedTerms'->>'baseRent')::numeric,p_agreed_rent,p_effective_date,(q->>'rentApplicableDate')::date,
 p_reason,nullif(btrim(p_notes),''),version,btrim(p_idempotency_key),now()+interval '7 days') returning * into r;
 perform public._transfer_notify_v1(r.id,'PENDING_TENANT');
 return to_jsonb(r);
end $$;

create or replace function public.tenant_transfer_detail_v1(p_request_id uuid) returns jsonb
language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare r public.tenant_transfer_requests;
begin
 select * into r from public.tenant_transfer_requests where id=p_request_id;
 if r.id is null or not coalesce(((r.tenant_user_id=auth.uid() and public._tenant_actor('TENANT') is true)
 or (r.owner_id=auth.uid() and public._rent_owner_authorized(r.property_id) is true)),false) then raise exception 'Request not found or access denied' using errcode='42501'; end if;
 return to_jsonb(r)||jsonb_build_object('propertyName',(select property_name from public.properties where id=r.property_id),
 'tenantName',(select o.full_name from public.tenant_stays s join public.tenant_onboardings o on o.id=s.onboarding_id where s.id=r.stay_id));
end $$;
create or replace function public.tenant_transfer_list_v1(p_owner boolean default false,p_stay_id uuid default null,p_offset integer default 0,p_limit integer default 20) returns jsonb
language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare result jsonb;
begin
 if p_owner is null or public._tenant_actor(case when p_owner then 'OWNER' else 'TENANT' end) is distinct from true then raise exception 'Active account required' using errcode='42501'; end if;
 if p_offset is null or p_offset<0 or p_limit is null or p_limit not between 1 and 50 then raise exception 'Invalid pagination'; end if;
 with visible as (select r.* from public.tenant_transfer_requests r where (p_stay_id is null or stay_id=p_stay_id)
 and case when p_owner then owner_id=auth.uid() and public._rent_owner_authorized(property_id) else tenant_user_id=auth.uid() end)
 select jsonb_build_object('total',(select count(*) from visible),'items',coalesce((select jsonb_agg(public.tenant_transfer_detail_v1(id) order by (status='PENDING_TENANT') desc,created_at desc,id) from (select * from visible order by (status='PENDING_TENANT') desc,created_at desc,id limit p_limit offset p_offset) page),'[]')) into result;
 return result;
end $$;

create or replace function public._execute_tenant_transfer_v1(p_id uuid) returns jsonb
language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare r public.tenant_transfer_requests; s public.tenant_stays;
 a public.tenant_bed_assignments; b public.tenant_billing_agreements;
 result jsonb; acceptance_date date;
 current_terms jsonb; rent_date date;
 v_conversion_conflict boolean:=false;
begin
 select * into strict r from public.tenant_transfer_requests where id=p_id for update;
 if r.status='COMPLETED' then return to_jsonb(r); end if;
 if r.status is distinct from 'ACCEPTED' or r.accepted_by is distinct from r.tenant_user_id
 or r.accepted_version is distinct from r.request_version or r.accepted_terms is distinct from jsonb_build_object('accommodation',r.proposed_terms,'effectiveDate',r.effective_date,'rentApplicableDate',r.rent_applicable_date,'reason',r.reason,'notes',r.notes,'version',r.request_version)
 or r.accepted_at is null then raise exception 'Valid tenant acceptance required'; end if;
 select * into s from public.tenant_stays where id=r.stay_id for update;
 if not exists(select 1 from public.profiles u join public.user_roles ur on ur.user_id=u.id where u.id=r.tenant_user_id and u.account_status='ACTIVE' and u.registration_status='COMPLETED' and ur.role='TENANT') then raise exception 'The tenant account is no longer active'; end if;
 if s.status is distinct from 'ACTIVE' or s.user_id is distinct from r.tenant_user_id
 or s.terms is distinct from r.source_terms or s.updated_at is distinct from r.source_stay_updated_at
 or (s.planned_checkout is not null and timezone('Asia/Kolkata',now())::date>=s.planned_checkout)
 or public._transfer_owner_valid_v1(r.property_id,r.owner_id) is distinct from true then
 raise exception 'Current stay, rent or property authorization changed. Cancel and send a fresh proposal'; end if;
 acceptance_date:=timezone('Asia/Kolkata',r.accepted_at)::date;
 if acceptance_date<>timezone('Asia/Kolkata',now())::date then
  raise exception 'Acceptance business date changed. Cancel this request and obtain fresh consent'; end if;
 if exists(select 1 from public.tenant_checkout_requests where stay_id=s.id and status in ('PENDING','DISPUTED')) then
 raise exception 'Resolve the conflicting checkout or stay-type request and send a fresh proposal'; end if;
 if to_regclass('public.tenant_stay_conversion_requests') is not null then
  execute 'select exists(select 1 from public.tenant_stay_conversion_requests where stay_id=$1 and status in (''PENDING_TENANT'',''ACCEPTED''))'
  into v_conversion_conflict using s.id;
  if v_conversion_conflict then raise exception 'Resolve the conflicting checkout or stay-type request and send a fresh proposal'; end if;
 end if;
 select * into a from public.tenant_bed_assignments
  where id=r.source_assignment_id and stay_id=s.id and property_id=r.property_id
   and bed_id=r.source_bed_id and ended_at is null for update;
 if not found then
  raise exception 'Source allocation changed'; end if;
 perform 1 from public.property_beds where id in(r.source_bed_id,r.destination_bed_id)
  and property_id=r.property_id order by id for update;
 if not exists(select 1 from public.property_beds bed
   where bed.id=r.destination_bed_id and bed.property_id=r.property_id
    and bed.status='AVAILABLE' and bed.archived_at is null)
 or exists(select 1 from public.tenant_bed_assignments dest_assignment
   where dest_assignment.bed_id=r.destination_bed_id and dest_assignment.property_id=r.property_id and dest_assignment.ended_at is null) then
  raise exception 'Destination bed is no longer available'; end if;
 current_terms:=public._tenant_terms(r.property_id,r.destination_bed_id,
  jsonb_build_object('joiningDate',s.joining_date,'stayType',s.stay_type,
   'days',s.days,'agreedRent',r.proposed_agreed_rent::text),true)
  ||jsonb_build_object('deposit',s.security_deposit::text);
 if current_terms is distinct from r.proposed_terms then
  raise exception 'Destination accommodation or rent changed. Fresh tenant acceptance is required'; end if;
 select * into b from public.tenant_billing_agreements where stay_id=s.id and status='ACTIVE' for update;
 if coalesce(to_jsonb(b),'{}'::jsonb) is distinct from r.source_agreement then
 raise exception 'Billing agreement changed. Fresh tenant acceptance is required'; end if;
 if r.proposed_agreed_rent is distinct from s.agreed_rent then
  if s.stay_type='DAILY' and exists(select 1 from public.tenant_rent_invoices
    where stay_id=s.id and lifecycle_status='ISSUED') then
   raise exception 'An issued daily-stay invoice cannot be repriced. Fresh tenant consent is required'; end if;
  select greatest(acceptance_date,coalesce(max(period_end),acceptance_date))
   into rent_date from public.tenant_rent_invoices
   where stay_id=s.id and lifecycle_status='ISSUED';
  if rent_date is distinct from r.rent_applicable_date then
   raise exception 'Rent applicability changed. Review and accept a fresh proposal'; end if;
 end if;
 perform set_config('app.tenant_transfer_authorization',r.id::text,true);
 result:=public._owner_tenant_transfer_m51_v1(
  r.stay_id,r.destination_bed_id,r.proposed_agreed_rent,acceptance_date,
  r.reason,r.notes,'approved:'||r.id::text
 );
 update public.tenant_transfer_requests set status='COMPLETED',completed_at=now(),updated_at=now(),execution_result=result where id=r.id returning * into r;
 perform public._transfer_notify_v1(r.id,'COMPLETED');
 return to_jsonb(r);
end $$;

create or replace function public.tenant_respond_transfer_v1(p_request_id uuid,p_version integer,p_accept boolean,p_reason text default null) returns jsonb
language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare r public.tenant_transfer_requests;
begin
 select * into r from public.tenant_transfer_requests where id=p_request_id for update;
 if r.id is null or r.tenant_user_id is distinct from auth.uid() or public._tenant_actor('TENANT') is distinct from true then raise exception 'Only the linked tenant may respond' using errcode='42501'; end if;
 if p_accept is null or p_version is distinct from r.request_version then raise exception 'Review the current proposal version'; end if;
 if p_accept and r.status in ('ACCEPTED','COMPLETED') then return to_jsonb(r); end if;
 if not p_accept and r.status='REJECTED' then return to_jsonb(r); end if;
 if r.status<>'PENDING_TENANT' then raise exception 'Request is no longer awaiting a response'; end if;
 if now()>=r.expires_at then
  update public.tenant_transfer_requests set status='EXPIRED',updated_at=now() where id=r.id returning * into r;
  perform public._transfer_notify_v1(r.id,'EXPIRED');
  return to_jsonb(r);
 end if;
 perform 1 from public.tenant_stays where id=r.stay_id and user_id=auth.uid() and status='ACTIVE' for update;
 if not found then raise exception 'The linked active stay changed'; end if;
 if p_accept then
  update public.tenant_transfer_requests set status='ACCEPTED',accepted_by=auth.uid(),accepted_at=now(),
   accepted_version=p_version,accepted_terms=jsonb_build_object('accommodation',proposed_terms,'effectiveDate',effective_date,'rentApplicableDate',rent_applicable_date,'reason',reason,'notes',notes,'version',request_version),updated_at=now() where id=r.id returning * into r;
  perform public._transfer_notify_v1(r.id,'ACCEPTED');
  begin
   return public._execute_tenant_transfer_v1(r.id);
  exception when raise_exception then
   update public.tenant_transfer_requests set status='BLOCKED',updated_at=now(),execution_result=jsonb_build_object('message',sqlerrm,'code',sqlstate) where id=r.id returning * into r;
   perform public._transfer_notify_v1(r.id,'BLOCKED');
   return to_jsonb(r);
  end;
 else
  update public.tenant_transfer_requests set status='REJECTED',rejection_reason=nullif(btrim(p_reason),''),updated_at=now() where id=r.id returning * into r;
  perform public._transfer_notify_v1(r.id,'REJECTED');
 end if;
 return to_jsonb(r);
end $$;

create or replace function public.owner_cancel_tenant_transfer_v1(p_request_id uuid) returns jsonb
language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare r public.tenant_transfer_requests;
begin
 select * into r from public.tenant_transfer_requests where id=p_request_id for update;
 if r.id is null or r.owner_id is distinct from auth.uid()
 or public._rent_owner_authorized(r.property_id) is distinct from true
 then raise exception 'Owner access required' using errcode='42501'; end if;
 if r.status='CANCELLED' then return to_jsonb(r); end if;
 if r.status='PENDING_TENANT' and now()>=r.expires_at then
  update public.tenant_transfer_requests set status='EXPIRED',updated_at=now() where id=r.id returning * into r;
  perform public._transfer_notify_v1(r.id,'EXPIRED');
  return to_jsonb(r);
 end if;
 if r.status not in ('PENDING_TENANT','ACCEPTED','BLOCKED') then raise exception 'Only an open transfer request may be cancelled'; end if;
 update public.tenant_transfer_requests set status='CANCELLED',updated_at=now() where id=r.id returning * into r;
 perform public._transfer_notify_v1(r.id,'CANCELLED'); return to_jsonb(r);
end $$;

-- Legacy public endpoint cannot bypass tenant approval, including after frontend rollback.
create or replace function public.owner_tenant_transfer_v1(p_stay_id uuid,p_bed_id uuid,p_agreed_rent numeric,p_effective_date date,p_reason text,p_notes text,p_idempotency_key text) returns jsonb
language plpgsql security definer set search_path=pg_catalog,public as $$
begin raise exception 'Tenant acceptance is required. Use the accommodation transfer request workflow' using errcode='42501'; end $$;
revoke all on function public.owner_tenant_transfer_v1(uuid,uuid,numeric,date,text,text,text) from public,anon,authenticated,service_role;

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
  v_transfer_release boolean:=false;
  v_transfer_occupy boolean:=false;
begin
  v_property_id:=case when TG_OP='DELETE' then old.property_id else new.property_id end;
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

  if TG_TABLE_NAME='property_beds' and TG_OP='UPDATE'
    and old.status='OCCUPIED' and new.status='AVAILABLE'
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
        and not exists(select 1 from public.property_admin_deletion_jobs j where j.property_id=p.id)
        and not exists(select 1 from public.tenant_bed_assignments active
          where active.bed_id=new.id and active.property_id=v_property_id and active.ended_at is null)
        and not exists(select 1 from public.tenant_bed_assignments active
          where active.stay_id=s.id and active.property_id=s.property_id and active.ended_at is null)
        and (
          (p.owner_id=auth.uid() and c.reviewed_by=auth.uid()
            and c.admin_resolved_at is null and public._tenant_actor('OWNER') is true)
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

    select exists(
      select 1
      from public.tenant_transfer_requests tr
      join public.tenant_stays s on s.id=tr.stay_id and s.property_id=tr.property_id
      join public.tenant_bed_assignments olda
        on olda.stay_id=s.id and olda.property_id=s.property_id
      join public.tenant_bed_assignments newa
        on newa.stay_id=s.id and newa.property_id=s.property_id and newa.ended_at is null
      join public.properties p on p.id=s.property_id
      where tr.id::text=current_setting('app.tenant_transfer_authorization',true)
        and s.id::text=current_setting('app.tenant_transfer',true)
        and tr.status='ACCEPTED'
        and tr.tenant_user_id=auth.uid() and tr.accepted_by=auth.uid()
        and tr.accepted_at is not null and tr.accepted_version=tr.request_version
        and tr.accepted_terms=jsonb_build_object('accommodation',tr.proposed_terms,
          'effectiveDate',tr.effective_date,'rentApplicableDate',tr.rent_applicable_date,
          'reason',tr.reason,'notes',tr.notes,'version',tr.request_version)
        and s.property_id=v_property_id
        and s.status='ACTIVE'
        and tr.source_assignment_id=olda.id and tr.source_bed_id=new.id
        and tr.destination_bed_id=newa.bed_id and tr.destination_bed_id<>new.id
        and olda.ended_at is not null
        and newa.bed_id=tr.destination_bed_id
        and p.owner_id=tr.owner_id
        and public._transfer_owner_valid_v1(v_property_id,tr.owner_id)
        and public._tenant_actor('TENANT') is true
        and not exists(select 1 from public.tenant_bed_assignments active
          where active.bed_id=new.id and active.property_id=v_property_id and active.ended_at is null)
    ) into v_transfer_release;
  elsif TG_TABLE_NAME='property_beds' and TG_OP='UPDATE'
    and old.status='AVAILABLE' and new.status='OCCUPIED' then
    select exists(
      select 1
      from public.tenant_transfer_requests tr
      join public.tenant_stays s on s.id=tr.stay_id and s.property_id=tr.property_id
      join public.tenant_bed_assignments a
        on a.stay_id=s.id and a.property_id=s.property_id and a.ended_at is null
      join public.properties p on p.id=s.property_id
      where tr.id::text=current_setting('app.tenant_transfer_authorization',true)
        and s.id::text=current_setting('app.tenant_transfer',true)
        and tr.status='ACCEPTED'
        and tr.tenant_user_id=auth.uid() and tr.accepted_by=auth.uid()
        and tr.accepted_at is not null and tr.accepted_version=tr.request_version
        and tr.accepted_terms=jsonb_build_object('accommodation',tr.proposed_terms,
          'effectiveDate',tr.effective_date,'rentApplicableDate',tr.rent_applicable_date,
          'reason',tr.reason,'notes',tr.notes,'version',tr.request_version)
        and s.property_id=v_property_id
        and s.status='ACTIVE'
        and tr.destination_bed_id=new.id and a.bed_id=tr.destination_bed_id
        and tr.source_bed_id<>new.id
        and p.owner_id=tr.owner_id
        and public._transfer_owner_valid_v1(v_property_id,tr.owner_id)
        and public._tenant_actor('TENANT') is true
    ) into v_transfer_occupy;
  end if;

  if not v_checkout_release and not v_transfer_release and not v_transfer_occupy then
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
        if not v_checkout_release and not v_transfer_release
          or (to_jsonb(new)-array['status','updated_at']) is distinct from
             (to_jsonb(old)-array['status','updated_at']) then
          raise exception 'Checkout or tenant transfer bed release requires authorization';
        end if;
      elsif new.status='OCCUPIED' or old.status='OCCUPIED' then
        if old.status='AVAILABLE' and new.status='OCCUPIED' and v_transfer_occupy then
          if (to_jsonb(new)-array['status','updated_at']) is distinct from
             (to_jsonb(old)-array['status','updated_at']) then
            raise exception 'Transfer bed occupation changed unexpected inventory fields';
          end if;
        elsif old.status<>'AVAILABLE' or new.status<>'OCCUPIED'
          or (to_jsonb(new)-array['status','updated_at']) is distinct from
             (to_jsonb(old)-array['status','updated_at'])
          or not exists(
            select 1
            from public.tenant_bed_assignments a
            join public.tenant_stays s on s.id=a.stay_id
            where a.bed_id=new.id
              and a.property_id=new.property_id
              and a.ended_at is null
              and s.status='ACTIVE'
              and s.created_by=auth.uid()
              and s.id::text=current_setting('app.tenant_allocation',true)
          ) then
          raise exception 'Occupied status requires validated tenant allocation or transfer';
        end if;
      end if;
    elsif TG_OP='INSERT' and new.status='OCCUPIED' then
      raise exception 'Occupied beds require validated allocation';
    end if;
    if TG_OP='UPDATE' and (new.room_id<>old.room_id or new.code<>old.code) then
      raise exception 'Bed room and code are permanent; edit the label instead';
    end if;
    if TG_OP='INSERT'
      and (v_room.status<> 'ACTIVE'
        or not exists(select 1 from public.property_floors
          where id=v_room.floor_id and active and archived_at is null)) then
      raise exception 'New beds require an active room and floor';
    end if;
    if TG_OP='UPDATE'
      and new.archived_at is null
      and (v_room.status<> 'ACTIVE'
        or v_room.archived_at is not null
        or not exists(select 1 from public.property_floors
          where id=v_room.floor_id and active and archived_at is null))
      and (old.archived_at is not null or old.status='INACTIVE') then
      raise exception 'Cannot reactivate a bed while its room or floor is inactive or archived';
    end if;
    select count(*) into v_count
    from public.property_beds
    where room_id=new.room_id and archived_at is null and id<>new.id;
    if new.archived_at is null and v_count>=v_room.capacity then
      raise exception 'Room capacity exceeded';
    end if;
    if TG_OP='UPDATE'
      and new.archived_at is not null
      and old.status in ('OCCUPIED','RESERVED') then
      raise exception 'Occupied or reserved beds cannot be archived';
    end if;
  elsif TG_TABLE_NAME='property_rooms' then
    if TG_OP='UPDATE'
      and (new.sharing_type_id<>old.sharing_type_id
        or new.status<> 'ACTIVE'
        or new.archived_at is not null)
      and exists(
        select 1
        from public.tenant_bed_assignments a
        join public.property_beds b on b.id=a.bed_id
        where b.room_id=new.id and a.ended_at is null
      ) then
      raise exception 'Active tenant assignments protect this room';
    end if;
    select capacity into v_capacity
    from public.property_sharing_types
    where id=new.sharing_type_id
      and property_id=v_property_id
      and archived_at is null
      and active;
    if not found
      or not exists(select 1 from public.property_floors
        where id=new.floor_id
          and property_id=v_property_id
          and archived_at is null
          and active)
    then
      raise exception 'Floor/sharing configuration does not belong to this active property inventory';
    end if;
    if new.capacity>v_capacity then
      raise exception 'Room capacity cannot exceed sharing capacity';
    end if;
    if TG_OP='UPDATE' then
      if new.floor_id<>old.floor_id then
        raise exception 'Room floor cannot change';
      end if;
      select count(*) into v_count
      from public.property_beds
      where room_id=new.id and archived_at is null;
      if new.capacity<v_count then
        raise exception 'Capacity is below the existing bed count';
      end if;
      if new.status='INACTIVE'
        and exists(select 1 from public.property_beds
          where room_id=new.id and archived_at is null
            and status not in ('INACTIVE','MAINTENANCE'))
      then
        raise exception 'Inactive rooms cannot retain available or occupied beds';
      end if;
      if new.archived_at is not null
        and exists(select 1 from public.property_beds
          where room_id=new.id and archived_at is null)
      then
        raise exception 'Archive all beds in this room before archiving the room';
      end if;
    end if;
  elsif TG_TABLE_NAME='property_floors' then
    if TG_OP='UPDATE'
      and (new.archived_at is not null or not new.active)
      and exists(select 1 from public.property_rooms r
        where r.floor_id=new.id and r.archived_at is null and r.status='ACTIVE')
    then
      raise exception 'Inactive or archived floors cannot retain active rooms';
    end if;
    if TG_OP='UPDATE'
      and new.archived_at is not null
      and exists(select 1 from public.property_rooms r
        where r.floor_id=new.id and r.archived_at is null)
    then
      raise exception 'Archive all rooms on this floor before archiving the floor';
    end if;
    if TG_OP='UPDATE'
      and (new.archived_at is not null or not new.active)
      and exists(
        select 1
        from public.property_beds b
        join public.property_rooms r on r.id=b.room_id
        where r.floor_id=new.id
          and b.archived_at is null
          and b.status<>'INACTIVE'
      )
    then
      raise exception 'Inactive or archived floors cannot retain active beds';
    end if;
  elsif TG_TABLE_NAME='property_sharing_types' then
    if TG_OP='UPDATE'
      and new.capacity<(
        select coalesce(max(r.capacity),0)
        from public.property_rooms r
        where r.sharing_type_id=new.id and r.archived_at is null
      ) then
      raise exception 'Sharing capacity cannot be below existing room capacity';
    end if;
    if TG_OP='UPDATE'
      and (new.archived_at is not null or not new.active)
      and exists(select 1 from public.property_rooms
        where sharing_type_id=new.id and archived_at is null)
    then
      raise exception 'Sharing type is used by existing rooms';
    end if;
  end if;
  return new;
end;
$$;
revoke all on function public._guard_property_inventory() from public,anon,authenticated;



create or replace function public.owner_transfer_inventory_v1(p_property_id uuid,p_kind text,p_filters jsonb default '{}',p_offset integer default 0,p_limit integer default 50) returns jsonb
language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare result jsonb;
begin
 if public._rent_owner_authorized(p_property_id) is distinct from true then raise exception 'Owner access required' using errcode='42501'; end if;
 if p_kind is null or p_kind not in ('floors','sharing','rooms','beds') or p_offset is null or p_offset<0 or p_limit is null or p_limit not between 1 and 100 then raise exception 'Invalid inventory query'; end if;
 with available as (
 select b.* from public._property_bed_pricing b
 join public.property_rooms r on r.id=b.room_id and r.property_id=b.property_id
 join public.property_floors f on f.id=r.floor_id and f.property_id=r.property_id
 join public.property_sharing_types sh on sh.id=r.sharing_type_id and sh.property_id=r.property_id
 where b.property_id=p_property_id and b.effective_status='AVAILABLE' and b.archived_at is null
 and r.status='ACTIVE' and r.archived_at is null and f.active and f.archived_at is null and sh.active and sh.archived_at is null
 and (nullif(p_filters->>'floorId','') is null or b.floor_id=(p_filters->>'floorId')::uuid)
 and (nullif(p_filters->>'sharingId','') is null or b.sharing_type_id=(p_filters->>'sharingId')::uuid)
 and (nullif(p_filters->>'roomId','') is null or b.room_id=(p_filters->>'roomId')::uuid)
 and not exists(select 1 from public.tenant_bed_assignments a where a.bed_id=b.id and a.ended_at is null)
 ), rows as (
 select floor_id id,floor_name label,jsonb_build_object('id',floor_id,'name',floor_name,'property_id',p_property_id) data from available where p_kind='floors' group by floor_id,floor_name
 union all select sharing_type_id,sharing_name,jsonb_build_object('id',sharing_type_id,'name',sharing_name,'property_id',p_property_id) from available where p_kind='sharing' group by sharing_type_id,sharing_name
 union all select room_id,room_number,jsonb_build_object('id',room_id,'room_number',room_number,'sharing_type_id',sharing_type_id,'floor_id',floor_id,'property_id',p_property_id) from available where p_kind='rooms' group by room_id,room_number,sharing_type_id,floor_id
 union all select id,label,to_jsonb(available) from available where p_kind='beds'
 ) select jsonb_build_object('totalCount',(select count(*) from rows),'items',coalesce((select jsonb_agg(data order by label,id) from(select * from rows order by label,id limit p_limit offset p_offset) page),'[]')) into result;
 return result;
end $$;

-- Preserve the established notification resolver for all other categories.
do $$
begin
 if to_regprocedure('public._notification_deep_link_before_transfer_v1(uuid)') is null
    and to_regprocedure('public.notification_deep_link_resolve_v1(uuid)') is not null then
  alter function public.notification_deep_link_resolve_v1(uuid)
   rename to _notification_deep_link_before_transfer_v1;
 end if;
end $$;
revoke all on function public._notification_deep_link_before_transfer_v1(uuid) from public,anon,authenticated;
create or replace function public.notification_deep_link_resolve_v1(p_notification_id uuid) returns jsonb
language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare n public.app_notifications; request jsonb;
begin
 select * into n from public.app_notifications where id=p_notification_id and user_id=auth.uid();
 if n.reference_type like 'tenant_transfer_%' then
  request:=public.tenant_transfer_detail_v1(n.reference_id);
  return jsonb_build_object('route',case when request->>'tenant_user_id'=auth.uid()::text
   then '/tenant/requests/transfers/' else '/owner/tenant-transfers/' end||n.reference_id::text);
 end if;
 return public._notification_deep_link_before_transfer_v1(p_notification_id);
end $$;

revoke all on function public._transfer_owner_valid_v1(uuid,uuid),public._transfer_notify_v1(uuid,text),
 public._transfer_quote_v1(uuid,uuid,numeric,date),
 public._execute_tenant_transfer_v1(uuid),public._owner_tenant_transfer_m51_v1(uuid,uuid,numeric,date,text,text,text)
 from public,anon,authenticated;
revoke all on function public.owner_preview_tenant_transfer_v1(uuid,uuid,numeric,date),
 public.owner_request_tenant_transfer_v1(uuid,uuid,numeric,date,text,text,text,jsonb),
 public.tenant_transfer_detail_v1(uuid),public.tenant_transfer_list_v1(boolean,uuid,integer,integer),
 public.tenant_respond_transfer_v1(uuid,integer,boolean,text),public.owner_cancel_tenant_transfer_v1(uuid),
 public.owner_transfer_inventory_v1(uuid,text,jsonb,integer,integer),public.notification_deep_link_resolve_v1(uuid)
 from public,anon;
grant execute on function public.owner_preview_tenant_transfer_v1(uuid,uuid,numeric,date),
 public.owner_request_tenant_transfer_v1(uuid,uuid,numeric,date,text,text,text,jsonb),
 public.tenant_transfer_detail_v1(uuid),public.tenant_transfer_list_v1(boolean,uuid,integer,integer),
 public.tenant_respond_transfer_v1(uuid,integer,boolean,text),public.owner_cancel_tenant_transfer_v1(uuid),
 public.owner_transfer_inventory_v1(uuid,text,jsonb,integer,integer),public.notification_deep_link_resolve_v1(uuid)
 to authenticated;
notify pgrst,'reload schema';
commit;
