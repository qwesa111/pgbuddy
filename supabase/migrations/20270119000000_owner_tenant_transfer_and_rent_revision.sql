begin;

-- M51: simple same-property tenant transfer and independent rent revision.
-- LOCAL REVIEW ONLY. M50 is the only earlier tenant migration in this sequence.

create table public.tenant_mutation_requests (
  id uuid primary key default gen_random_uuid(),
  kind text not null check(kind in ('RENT_REVISION','TENANT_TRANSFER')),
  stay_id uuid not null,
  property_id uuid not null,
  idempotency_key text not null check(char_length(btrim(idempotency_key)) between 8 and 100),
  payload jsonb not null,
  result jsonb not null,
  actor_id uuid not null references public.profiles(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  foreign key(stay_id,property_id) references public.tenant_stays(id,property_id),
  unique(kind,stay_id,idempotency_key)
);
alter table public.tenant_mutation_requests enable row level security;
revoke all on public.tenant_mutation_requests from public,anon,authenticated;

create or replace function public.owner_edit_tenant_rent_v1(
  p_stay_id uuid,
  p_agreed_rent numeric,
  p_effective_date date,
  p_revision_reason text,
  p_idempotency_key text
) returns jsonb
language plpgsql
security definer
set search_path=pg_catalog,public,auth
as $$
declare
  v_property uuid;
  v_stay public.tenant_stays;
  v_agreement public.tenant_billing_agreements;
  v_existing public.tenant_mutation_requests;
  v_payload jsonb;
  v_result jsonb;
begin
  if p_stay_id is null
    or p_idempotency_key is null
    or char_length(btrim(p_idempotency_key)) not between 8 and 100
    or p_revision_reason is null
    or char_length(btrim(p_revision_reason)) not between 3 and 500
  then
    raise exception 'Invalid rent revision request';
  end if;

  select property_id into v_property
  from public.tenant_stays
  where id=p_stay_id
  for update;
  if not found or public._rent_owner_authorized(v_property) is distinct from true then
    raise exception 'Active tenant stay not found or owner access required' using errcode='42501';
  end if;

  select * into v_stay
  from public.tenant_stays
  where id=p_stay_id and property_id=v_property and status='ACTIVE'
  for update;
  if not found then raise exception 'Active tenant stay not found'; end if;

  v_payload:=jsonb_build_object(
    'agreedRent',p_agreed_rent,
    'effectiveDate',p_effective_date,
    'reason',btrim(p_revision_reason)
  );
  select * into v_existing
  from public.tenant_mutation_requests
  where kind='RENT_REVISION'
    and stay_id=p_stay_id
    and idempotency_key=btrim(p_idempotency_key)
  for update;
  if found then
    if v_existing.property_id is distinct from v_property
      or v_existing.payload is distinct from v_payload then
      raise exception 'Idempotency key reused with different rent revision data';
    end if;
    return v_existing.result||jsonb_build_object('status','RECOVERED');
  end if;

  if p_agreed_rent is null
    or p_agreed_rent::text in ('NaN','Infinity','-Infinity')
    or p_agreed_rent<>round(p_agreed_rent,2)
    or p_agreed_rent<0
    or p_agreed_rent>v_stay.base_rent
  then
    raise exception 'Revised rent must be finite and between zero and the configured base rent';
  end if;
  if p_effective_date is distinct from timezone('Asia/Kolkata',now())::date then
    raise exception 'Rent revisions must use the current Asia/Kolkata business date';
  end if;
  if p_effective_date<v_stay.joining_date
    or (v_stay.planned_checkout is not null and p_effective_date>=v_stay.planned_checkout)
  then
    raise exception 'Effective date must be within the active stay';
  end if;

  select * into v_agreement
  from public.tenant_billing_agreements
  where stay_id=p_stay_id
    and property_id=v_property
    and status='ACTIVE'
  for update;

  if v_agreement.id is not null
    and p_agreed_rent=round(v_agreement.agreed_rent,2)
    and v_stay.agreed_rent=round(v_agreement.agreed_rent,2)
  then
    v_result:=jsonb_build_object(
      'stayId',p_stay_id,
      'previousAgreedRent',v_agreement.agreed_rent,
      'revisedAgreedRent',v_agreement.agreed_rent,
      'previousDiscount',greatest(0,v_stay.base_rent-v_agreement.agreed_rent),
      'revisedDiscount',greatest(0,v_stay.base_rent-v_agreement.agreed_rent),
      'effectiveDate',p_effective_date,
      'subsequentBillingOnly',exists(
        select 1 from public.tenant_rent_invoices i
        where i.agreement_id=v_agreement.id
          and i.stay_id=p_stay_id
          and i.property_id=v_property
          and i.lifecycle_status='ISSUED'
          and i.period_start<=p_effective_date
          and i.period_end>p_effective_date
      ),
      'billingNotCommenced',false,
      'subsequentBillingOnly',exists(
        select 1 from public.tenant_rent_invoices i
        where i.agreement_id=v_agreement.id
          and i.stay_id=p_stay_id
          and i.property_id=v_property
          and i.lifecycle_status='ISSUED'
          and i.period_start<=p_effective_date
          and i.period_end>p_effective_date
      ),
      'status','UNCHANGED'
    );
    insert into public.tenant_mutation_requests(
      kind,stay_id,property_id,idempotency_key,payload,result,actor_id
    )
    values('RENT_REVISION',p_stay_id,v_property,btrim(p_idempotency_key),
      v_payload,v_result,auth.uid());
    return v_result;
  end if;

  insert into public.tenant_mutation_requests(
    kind,stay_id,property_id,idempotency_key,payload,result,actor_id
  )
  values('RENT_REVISION',p_stay_id,v_property,btrim(p_idempotency_key),
    v_payload,'{}'::jsonb,auth.uid());

  update public.tenant_stays
  set agreed_rent=round(p_agreed_rent,2),
      terms=terms||jsonb_build_object(
        'agreedRent',round(p_agreed_rent,2)::text,
        'discount',(base_rent-round(p_agreed_rent,2))::text,
        'discountPercent',
          case when base_rent>0
            then round((base_rent-round(p_agreed_rent,2))/base_rent*100,2)::text
            else '0' end
      ),
      updated_at=now()
  where id=p_stay_id;

  if v_agreement.id is not null then
    update public.tenant_billing_agreements
    set agreed_rent=round(p_agreed_rent,2),
        terms_snapshot=terms_snapshot||jsonb_build_object(
          'baseRent',v_stay.base_rent,
          'previousAgreedRent',v_agreement.agreed_rent,
          'agreedRent',round(p_agreed_rent,2),
          'previousDiscount',greatest(0,v_stay.base_rent-v_agreement.agreed_rent),
          'discount',greatest(0,v_stay.base_rent-round(p_agreed_rent,2)),
          'rentRevisionReason',btrim(p_revision_reason),
          'rentRevisionEffectiveDate',p_effective_date
        ),
        updated_by=auth.uid(),
        updated_at=now()
    where id=v_agreement.id
      and status='ACTIVE';
  end if;

  if v_agreement.id is not null then
    insert into public.tenant_billing_events(
      property_id,stay_id,agreement_id,actor_id,event,detail
    )
    values(
      v_property,p_stay_id,v_agreement.id,auth.uid(),'TENANT_RENT_REVISED',
      jsonb_build_object(
        'previousAgreedRent',coalesce(v_agreement.agreed_rent,v_stay.agreed_rent),
        'revisedAgreedRent',round(p_agreed_rent,2),
        'previousDiscount',greatest(0,v_stay.base_rent-coalesce(v_agreement.agreed_rent,v_stay.agreed_rent)),
        'revisedDiscount',greatest(0,v_stay.base_rent-round(p_agreed_rent,2)),
        'effectiveDate',p_effective_date,
        'subsequentBillingOnly',exists(
          select 1 from public.tenant_rent_invoices i
          where i.agreement_id=v_agreement.id
            and i.stay_id=p_stay_id
            and i.property_id=v_property
            and i.lifecycle_status='ISSUED'
            and i.period_start<=p_effective_date
            and i.period_end>p_effective_date
        ),
        'billingNotCommenced',false,
        'reason',btrim(p_revision_reason)
      )
    );
  end if;

  insert into public.tenant_onboarding_events(
    onboarding_id,actor_id,event,detail
  )
  values(
    v_stay.onboarding_id,auth.uid(),'TENANT_RENT_REVISED',
    jsonb_build_object(
      'stayId',p_stay_id,
      'previousAgreedRent',coalesce(v_agreement.agreed_rent,v_stay.agreed_rent),
      'revisedAgreedRent',round(p_agreed_rent,2),
      'effectiveDate',p_effective_date,
      'reason',btrim(p_revision_reason)
    )
  );

  v_result:=jsonb_build_object(
    'stayId',p_stay_id,
    'previousAgreedRent',coalesce(v_agreement.agreed_rent,v_stay.agreed_rent),
    'revisedAgreedRent',round(p_agreed_rent,2),
    'previousDiscount',greatest(0,v_stay.base_rent-coalesce(v_agreement.agreed_rent,v_stay.agreed_rent)),
    'revisedDiscount',greatest(0,v_stay.base_rent-round(p_agreed_rent,2)),
    'effectiveDate',p_effective_date,
    'subsequentBillingOnly',v_agreement.id is not null and exists(
      select 1 from public.tenant_rent_invoices i
      where i.agreement_id=v_agreement.id
        and i.stay_id=p_stay_id
        and i.property_id=v_property
        and i.lifecycle_status='ISSUED'
        and i.period_start<=p_effective_date
        and i.period_end>p_effective_date
    ),
    'billingNotCommenced',v_agreement.id is null,
    'status','RECORDED'
  );
  update public.tenant_mutation_requests
  set result=v_result,updated_at=now()
  where kind='RENT_REVISION'
    and stay_id=p_stay_id
    and idempotency_key=btrim(p_idempotency_key);
  return v_result;
end;
$$;
revoke all on function public.owner_edit_tenant_rent_v1(uuid,numeric,date,text,text) from public,anon,authenticated;
grant execute on function public.owner_edit_tenant_rent_v1(uuid,numeric,date,text,text) to authenticated;

create or replace function public.owner_tenant_transfer_v1(
  p_stay_id uuid,
  p_bed_id uuid,
  p_agreed_rent numeric,
  p_effective_date date,
  p_reason text,
  p_notes text,
  p_idempotency_key text
) returns jsonb
language plpgsql
security definer
set search_path=pg_catalog,public,auth
as $$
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
  if p_stay_id is null
    or p_bed_id is null
    or p_idempotency_key is null
    or char_length(btrim(p_idempotency_key)) not between 8 and 100
    or p_reason is null
    or char_length(btrim(p_reason)) not between 3 and 100
    or (p_notes is not null and char_length(p_notes)>2000)
  then
    raise exception 'Invalid tenant transfer request';
  end if;

  select property_id into v_property
  from public.tenant_stays
  where id=p_stay_id
  for update;
  if not found or public._rent_owner_authorized(v_property) is distinct from true then
    raise exception 'Active tenant stay not found or owner access required' using errcode='42501';
  end if;

  select * into v_stay
  from public.tenant_stays
  where id=p_stay_id and property_id=v_property and status='ACTIVE'
  for update;
  if not found then raise exception 'Active tenant stay not found'; end if;

  v_payload:=jsonb_build_object(
    'bedId',p_bed_id,
    'agreedRent',p_agreed_rent,
    'effectiveDate',p_effective_date,
    'reason',btrim(p_reason),
    'notes',nullif(btrim(p_notes),'')
  );
  select * into v_existing
  from public.tenant_mutation_requests
  where kind='TENANT_TRANSFER'
    and stay_id=p_stay_id
    and idempotency_key=btrim(p_idempotency_key)
  for update;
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
    or (v_stay.planned_checkout is not null and p_effective_date>=v_stay.planned_checkout)
  then
    raise exception 'Effective date must be within the active stay';
  end if;

  select * into v_old_assignment
  from public.tenant_bed_assignments
  where stay_id=v_stay.id
    and property_id=v_property
    and ended_at is null
  order by started_at desc,id desc
  for update;
  if not found then raise exception 'Exactly one active bed assignment is required'; end if;
  if exists(
    select 1
    from public.tenant_bed_assignments
    where stay_id=v_stay.id
      and property_id=v_property
      and ended_at is null
      and id<>v_old_assignment.id
  ) then raise exception 'Exactly one active bed assignment is required'; end if;

  select * into v_old_bed
  from public.property_beds
  where id=v_old_assignment.bed_id and property_id=v_property
  for update;
  select * into v_new_bed
  from public.property_beds
  where id=p_bed_id and property_id=v_property
  for update;
  if not found
    or v_old_assignment.bed_id=v_new_bed.id
  then
    raise exception 'Select a different available bed';
  end if;
  if v_new_bed.status<> 'AVAILABLE'
    or v_new_bed.archived_at is not null
    or exists(
      select 1
      from public.tenant_bed_assignments
      where bed_id=p_bed_id
        and property_id=v_property
        and ended_at is null
    )
  then
    raise exception 'Selected bed is no longer available';
  end if;

  select * into v_room
  from public.property_rooms
  where id=v_new_bed.room_id and property_id=v_property
  for update;
  if not found
    or v_room.status<> 'ACTIVE'
    or v_room.archived_at is not null
  then
    raise exception 'Destination room is not active';
  end if;
  select * into v_floor
  from public.property_floors
  where id=v_room.floor_id
    and property_id=v_property
  for update;
  if not found
    or not v_floor.active
    or v_floor.archived_at is not null
  then
    raise exception 'Destination floor is not active';
  end if;
  select * into v_sharing
  from public.property_sharing_types
  where id=v_room.sharing_type_id
    and property_id=v_property
  for update;
  if not found
    or not v_sharing.active
    or v_sharing.archived_at is not null
  then
    raise exception 'Destination sharing configuration is not active';
  end if;

  v_terms:=public._tenant_terms(
    v_property,
    p_bed_id,
    jsonb_build_object(
      'joiningDate',v_stay.joining_date,
      'stayType',v_stay.stay_type,
      'days',v_stay.days,
      'agreedRent',p_agreed_rent::text
    ),
    true
  );
  v_security_deposit:=v_stay.security_deposit;
  v_terms:=(v_stay.terms||v_terms)||jsonb_build_object(
    'deposit',
    case when v_security_deposit is null then null else v_security_deposit::text end
  );

  select * into v_agreement
  from public.tenant_billing_agreements
  where stay_id=p_stay_id
    and property_id=v_property
    and status='ACTIVE'
  for update;

  insert into public.tenant_mutation_requests(
    kind,stay_id,property_id,idempotency_key,payload,result,actor_id
  )
  values('TENANT_TRANSFER',p_stay_id,v_property,btrim(p_idempotency_key),
    v_payload,'{}'::jsonb,auth.uid());

  update public.tenant_bed_assignments
  set ended_at=now()
  where id=v_old_assignment.id
    and ended_at is null;
  if not found then
    raise exception 'Active bed allocation changed; refresh and retry';
  end if;

  insert into public.tenant_bed_assignments(
    stay_id,property_id,bed_id,created_by
  )
  values(p_stay_id,v_property,p_bed_id,auth.uid());

  perform set_config('app.tenant_transfer',p_stay_id::text,true);
  update public.property_beds
  set status='AVAILABLE'
  where id=v_old_bed.id
    and property_id=v_property
    and status='OCCUPIED';
  if not found then
    raise exception 'Old bed release conflicted with allocation state';
  end if;
  update public.property_beds
  set status='OCCUPIED'
  where id=p_bed_id
    and property_id=v_property
    and status='AVAILABLE';
  if not found then
    raise exception 'New bed allocation conflicted with inventory state';
  end if;

  update public.tenant_stays
  set base_rent=(v_terms->>'baseRent')::numeric,
      agreed_rent=(v_terms->>'agreedRent')::numeric,
      security_deposit=v_security_deposit,
      terms=v_terms,
      updated_at=now()
  where id=p_stay_id
    and status='ACTIVE';
  if not found then
    raise exception 'Active tenant stay changed; refresh and retry';
  end if;

  if v_agreement.id is not null then
    update public.tenant_billing_agreements
    set agreed_rent=(v_terms->>'agreedRent')::numeric,
        terms_snapshot=terms_snapshot||jsonb_build_object(
          'baseRent',(v_terms->>'baseRent')::numeric,
          'previousAgreedRent',coalesce(v_agreement.agreed_rent,v_stay.agreed_rent),
          'agreedRent',(v_terms->>'agreedRent')::numeric,
          'previousDiscount',greatest(0,v_stay.base_rent-coalesce(v_agreement.agreed_rent,v_stay.agreed_rent)),
          'discount',(v_terms->>'discount')::numeric,
          'transferReason',btrim(p_reason),
          'transferEffectiveDate',p_effective_date
        ),
        updated_by=auth.uid(),
        updated_at=now()
    where id=v_agreement.id
      and status='ACTIVE';
  end if;

  if v_agreement.id is not null then
    insert into public.tenant_billing_events(
      property_id,stay_id,agreement_id,actor_id,event,detail
    )
    values(
      v_property,p_stay_id,v_agreement.id,auth.uid(),'TENANT_TRANSFERRED',
      jsonb_build_object(
        'fromBedId',v_old_bed.id,
        'toBedId',p_bed_id,
        'effectiveDate',p_effective_date,
        'reason',btrim(p_reason),
        'notes',nullif(btrim(p_notes),''),
        'previousAgreedRent',coalesce(v_agreement.agreed_rent,v_stay.agreed_rent),
        'revisedAgreedRent',(v_terms->>'agreedRent')::numeric
      )
    );
  end if;
  insert into public.tenant_onboarding_events(
    onboarding_id,actor_id,event,detail
  )
  values(
    v_stay.onboarding_id,auth.uid(),'TENANT_TRANSFERRED',
    jsonb_build_object(
      'stayId',p_stay_id,
      'fromBedId',v_old_bed.id,
      'toBedId',p_bed_id,
      'terms',v_terms,
      'effectiveDate',p_effective_date,
      'reason',btrim(p_reason),
      'notes',nullif(btrim(p_notes),'')
    )
  );

  v_result:=jsonb_build_object(
    'stayId',p_stay_id,
    'bedId',p_bed_id,
    'terms',v_terms,
    'effectiveDate',p_effective_date,
    'subsequentBillingOnly',v_agreement.id is not null and exists(
      select 1 from public.tenant_rent_invoices i
      where i.agreement_id=v_agreement.id
        and i.stay_id=p_stay_id
        and i.property_id=v_property
        and i.lifecycle_status='ISSUED'
        and i.period_start<=p_effective_date
        and i.period_end>p_effective_date
    ),
    'billingNotCommenced',v_agreement.id is null,
    'status','RECORDED'
  );
  update public.tenant_mutation_requests
  set result=v_result,updated_at=now()
  where kind='TENANT_TRANSFER'
    and stay_id=p_stay_id
    and idempotency_key=btrim(p_idempotency_key);
  return v_result;
end;
$$;
revoke all on function public.owner_tenant_transfer_v1(uuid,uuid,numeric,date,text,text,text) from public,anon,authenticated;
grant execute on function public.owner_tenant_transfer_v1(uuid,uuid,numeric,date,text,text,text) to authenticated;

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
      from public.tenant_stays s
      join public.tenant_bed_assignments olda
        on olda.stay_id=s.id and olda.property_id=s.property_id
      join public.tenant_bed_assignments newa
        on newa.stay_id=s.id and newa.property_id=s.property_id and newa.ended_at is null
      join public.properties p on p.id=s.property_id
      where s.id::text=current_setting('app.tenant_transfer',true)
        and s.property_id=v_property_id
        and s.status='ACTIVE'
        and olda.bed_id=new.id
        and olda.ended_at is not null
        and p.owner_id=auth.uid()
        and public._tenant_actor('OWNER') is true
        and not exists(select 1 from public.tenant_bed_assignments active
          where active.bed_id=new.id and active.property_id=v_property_id and active.ended_at is null)
    ) into v_transfer_release;
  elsif TG_TABLE_NAME='property_beds' and TG_OP='UPDATE'
    and old.status='AVAILABLE' and new.status='OCCUPIED' then
    select exists(
      select 1
      from public.tenant_stays s
      join public.tenant_bed_assignments a
        on a.stay_id=s.id and a.property_id=s.property_id and a.ended_at is null
      join public.properties p on p.id=s.property_id
      where s.id::text=current_setting('app.tenant_transfer',true)
        and s.property_id=v_property_id
        and s.status='ACTIVE'
        and a.bed_id=new.id
        and p.owner_id=auth.uid()
        and public._tenant_actor('OWNER') is true
    ) into v_transfer_occupy;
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

-- Preserve the latest effective list contract and add stayId.
create or replace function public.tenant_onboarding_list_v1(
  p_mode text default 'REQUESTS',
  p_filters jsonb default '{}',
  p_offset integer default 0,
  p_limit integer default 20
) returns jsonb
language plpgsql stable security definer
set search_path=pg_catalog,public,auth
as $$
declare v_result jsonb;
begin
 if not public._tenant_actor() then
   raise exception 'Sign in required' using errcode='42501';
 end if;
 if p_mode is null
   or p_mode not in ('REQUESTS','STAYS','DOCUMENTS')
   or p_limit is null
   or p_limit not between 1 and 50
   or p_offset is null
   or p_offset<0
   or length(p_filters::text)>3000
 then
   raise exception 'Invalid list request';
 end if;
 with scoped as (
   select o.*,p.property_name,s.id stay_id,s.status stay_status,s.terms agreed_terms
   from public.tenant_onboardings o
   join public.properties p on p.id=o.property_id
   left join public.tenant_stays s on s.onboarding_id=o.id
   where public._tenant_can_read(o.id)
     and (o.status<>'DRAFT' or o.created_by=auth.uid())
     and (p_mode='REQUESTS' or s.id is not null)
     and (nullif(p_filters->>'propertyId','') is null or o.property_id=(p_filters->>'propertyId')::uuid)
     and (nullif(p_filters->>'source','') is null or o.source=p_filters->>'source')
     and (nullif(p_filters->>'stayType','') is null or coalesce(s.stay_type,o.stay_type)=p_filters->>'stayType')
     and (nullif(p_filters->>'date','') is null or o.joining_date=(p_filters->>'date')::date)
     and (nullif(p_filters->>'floorId','') is null
       or (s.id is not null and s.terms->>'floorId'=p_filters->>'floorId')
       or (s.id is null and coalesce(o.proposed_terms,o.requested_terms)->>'floorId'=p_filters->>'floorId'))
     and (nullif(p_filters->>'roomId','') is null
       or (s.id is not null and s.terms->>'roomId'=p_filters->>'roomId')
       or (s.id is null and coalesce(o.proposed_terms,o.requested_terms)->>'roomId'=p_filters->>'roomId'))
     and (nullif(p_filters->>'sharingId','') is null
       or (s.id is not null and s.terms->>'sharingId'=p_filters->>'sharingId')
       or (s.id is null and coalesce(o.proposed_terms,o.requested_terms)->>'sharingId'=p_filters->>'sharingId'))
     and (nullif(p_filters->>'documentType','') is null
       or exists(select 1 from public.tenant_media m
         where m.onboarding_id=o.id
           and m.status='VERIFIED'
           and m.document_type=p_filters->>'documentType'))
     and (nullif(p_filters->>'search','') is null
       or position(lower(p_filters->>'search') in lower(o.full_name||' '||o.mobile))>0)
 ), filtered as (
   select * from scoped
   where nullif(p_filters->>'status','') is null
     or (p_mode<>'REQUESTS' and stay_status=p_filters->>'status')
     or (p_mode='REQUESTS'
       and (status=p_filters->>'status'
         or (p_filters->>'status'='PENDING' and status='AWAITING_CONFIRMATION')))
 )
 select jsonb_build_object(
   'total',(select count(*) from filtered),
   'counts',jsonb_build_object(
     'pending',(select count(*) from scoped where status in ('PENDING','AWAITING_CONFIRMATION')),
     'approved',(select count(*) from scoped where status='APPROVED'),
     'rejected',(select count(*) from scoped where status='REJECTED'),
     'all',(select count(*) from scoped)
   ),
   'items',coalesce((
     select jsonb_agg(jsonb_build_object(
       'id',id,'stayId',stay_id,'fullName',full_name,'mobile',mobile,
       'propertyName',property_name,'propertyId',property_id,'status',status,
       'source',source,'joiningDate',joining_date,'stayType',stay_type,
       'submittedAt',submitted_at,'createdAt',created_at,
       'terms',coalesce(agreed_terms,requested_terms),
       'stayStatus',stay_status,
       'accountStatus',case when user_id is null then 'Unclaimed' else 'Associated' end
     ) order by created_at desc,id)
     from (
       select * from filtered
       order by created_at desc,id
       limit p_limit offset p_offset
     ) page
   ),'[]'::jsonb)
 ) into v_result;
 return v_result;
end;
$$;
revoke all on function public.tenant_onboarding_list_v1(text,jsonb,integer,integer) from public,anon,authenticated;
grant execute on function public.tenant_onboarding_list_v1(text,jsonb,integer,integer) to authenticated;

notify pgrst,'reload schema';
commit;
