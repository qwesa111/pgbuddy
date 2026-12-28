-- M60: reconcile the eligible current invoice after a validated tenant-approved
-- transfer. Existing daily-stay transfer restrictions remain in M57.

begin;

create or replace function public._rent_apply_current_invoice_revision_v1(
  p_stay_id uuid,
  p_agreement_id uuid,
  p_effective_date date,
  p_agreed_rent numeric,
  p_revision_reason text
) returns jsonb
language plpgsql
security definer
set search_path=''
as $$
declare
  v_stay public.tenant_stays%rowtype;
  v_agreement public.tenant_billing_agreements%rowtype;
  v_invoice public.tenant_rent_invoices%rowtype;
  v_transfer public.tenant_transfer_requests%rowtype;
  v_transfer_marker text;
  v_invoice_count integer;
  v_allocated numeric(12,2);
  v_new_amount numeric(12,2);
  v_discount numeric(12,2);
  v_method text;
  v_source_segments jsonb;
  v_segments jsonb;
  v_segment jsonb;
  v_segment_start date;
  v_segment_end date;
  v_segment_rate numeric(12,2);
  v_cursor date;
  v_updated_snapshot jsonb;
begin
  if p_agreement_id is null then
    return jsonb_build_object('status','NO_ACTIVE_AGREEMENT');
  end if;

  select * into v_stay
  from public.tenant_stays
  where id=p_stay_id and status='ACTIVE'
  for update;
  if not found then
    raise exception 'Active tenant stay not found' using errcode='42501';
  end if;

  if public._rent_owner_authorized(v_stay.property_id) is distinct from true then
    v_transfer_marker:=nullif(current_setting('app.tenant_transfer_authorization',true),'');
    select tr.* into v_transfer
    from public.tenant_transfer_requests tr
    where tr.id::text=v_transfer_marker
      and tr.stay_id=p_stay_id
      and tr.property_id=v_stay.property_id
      and tr.tenant_user_id=auth.uid()
      and tr.accepted_by=auth.uid()
      and tr.status='ACCEPTED'
      and tr.accepted_at is not null
      and tr.accepted_version=tr.request_version
      and tr.effective_date=p_effective_date
      and timezone('Asia/Kolkata',tr.accepted_at)::date=p_effective_date
      and tr.proposed_agreed_rent=round(p_agreed_rent,2)
      and tr.accepted_terms=jsonb_build_object(
        'accommodation',tr.proposed_terms,
        'effectiveDate',tr.effective_date,
        'rentApplicableDate',tr.rent_applicable_date,
        'reason',tr.reason,
        'notes',tr.notes,
        'version',tr.request_version
      )
      and v_stay.user_id=auth.uid()
      and public._tenant_actor('TENANT') is true
      and public._transfer_owner_valid_v1(tr.property_id,tr.owner_id) is true;
    if not found then
      raise exception 'Owner access or a validated accepted tenant transfer is required'
        using errcode='42501';
    end if;
  end if;

  if p_effective_date is distinct from timezone('Asia/Kolkata',now())::date then
    raise exception 'Current invoice corrections must use the current Asia/Kolkata business date';
  end if;

  select * into v_agreement
  from public.tenant_billing_agreements
  where id=p_agreement_id and stay_id=p_stay_id
    and property_id=v_stay.property_id and status='ACTIVE'
  for update;
  if not found then
    return jsonb_build_object('status','NO_ACTIVE_AGREEMENT');
  end if;
  if v_agreement.agreed_rent is distinct from round(p_agreed_rent,2) then
    raise exception 'Active billing agreement does not match the revised rent';
  end if;

  select count(*) into v_invoice_count
  from public.tenant_rent_invoices i
  where i.agreement_id=v_agreement.id
    and i.stay_id=p_stay_id
    and i.property_id=v_stay.property_id
    and i.lifecycle_status='ISSUED'
    and i.period_start<=p_effective_date
    and i.period_end>p_effective_date;

  if v_invoice_count=0 then
    return jsonb_build_object('status','NO_ELIGIBLE_INVOICE');
  end if;
  if v_invoice_count>1 then
    raise exception 'More than one issued invoice covers the effective date; rent revision was not applied';
  end if;

  -- Lock order matches payment recording and correction: tenant stay first,
  -- then agreement and invoice. Allocation writers recheck under these locks.
  select * into v_invoice
  from public.tenant_rent_invoices i
  where i.agreement_id=v_agreement.id
    and i.stay_id=p_stay_id
    and i.property_id=v_stay.property_id
    and i.lifecycle_status='ISSUED'
    and i.period_start<=p_effective_date
    and i.period_end>p_effective_date
  for update;

  v_discount:=greatest(0,v_stay.base_rent-round(p_agreed_rent,2));
  if v_invoice.billing_model='DAILY' then
    if v_invoice.invoice_type<>'DAILY_STAY' then
      raise exception 'Daily billing model has an incompatible issued invoice type';
    end if;

    v_source_segments:=v_invoice.calculation_snapshot->'rateSegments';
    if jsonb_typeof(v_source_segments) is distinct from 'array' then
      v_source_segments:=jsonb_build_array(jsonb_build_object(
        'startDate',v_invoice.period_start,
        'endDate',v_invoice.period_end,
        'dailyRate',v_invoice.agreed_rent
      ));
    elsif jsonb_array_length(v_source_segments)=0 then
      v_source_segments:=jsonb_build_array(jsonb_build_object(
        'startDate',v_invoice.period_start,
        'endDate',v_invoice.period_end,
        'dailyRate',v_invoice.agreed_rent
      ));
    end if;

    v_segments:='[]'::jsonb;
    for v_segment in
      select value from jsonb_array_elements(v_source_segments)
    loop
      if jsonb_typeof(v_segment)<>'object'
        or nullif(v_segment->>'startDate','') is null
        or nullif(v_segment->>'endDate','') is null
        or nullif(v_segment->>'dailyRate','') is null then
        raise exception 'Daily invoice rate history is invalid; rent revision was not applied';
      end if;
      v_segment_start:=(v_segment->>'startDate')::date;
      v_segment_end:=(v_segment->>'endDate')::date;
      v_segment_rate:=(v_segment->>'dailyRate')::numeric;
      if v_segment_start<v_invoice.period_start
        or v_segment_end>v_invoice.period_end
        or v_segment_end<=v_segment_start
        or v_segment_rate<0 then
        raise exception 'Daily invoice rate history is invalid; rent revision was not applied';
      end if;
      if v_segment_start<p_effective_date then
        v_segment_end:=least(v_segment_end,p_effective_date);
        if v_segment_end>v_segment_start then
          v_segments:=v_segments||jsonb_build_array(jsonb_build_object(
            'startDate',v_segment_start,
            'endDate',v_segment_end,
            'dailyRate',v_segment_rate
          ));
        end if;
      end if;
    end loop;

    if p_effective_date<v_invoice.period_end then
      v_segments:=v_segments||jsonb_build_array(jsonb_build_object(
        'startDate',p_effective_date,
        'endDate',v_invoice.period_end,
        'dailyRate',round(p_agreed_rent,2)
      ));
    end if;

    v_cursor:=v_invoice.period_start;
    v_new_amount:=0;
    for v_segment in select value from jsonb_array_elements(v_segments)
    loop
      v_segment_start:=(v_segment->>'startDate')::date;
      v_segment_end:=(v_segment->>'endDate')::date;
      v_segment_rate:=(v_segment->>'dailyRate')::numeric;
      if v_segment_start is distinct from v_cursor then
        raise exception 'Daily invoice rate history has a gap or overlap; rent revision was not applied';
      end if;
      v_new_amount:=v_new_amount+(v_segment_end-v_segment_start)*v_segment_rate;
      v_cursor:=v_segment_end;
    end loop;
    if v_cursor is distinct from v_invoice.period_end
      or v_invoice.chargeable_days<>(v_invoice.period_end-v_invoice.period_start) then
      raise exception 'Daily invoice chargeable days do not match its period; rent revision was not applied';
    end if;
    v_new_amount:=round(v_new_amount,2);
    v_updated_snapshot:=v_invoice.calculation_snapshot||jsonb_build_object(
      'method','DAILY',
      'days',v_invoice.chargeable_days,
      'rent',round(p_agreed_rent,2),
      'rateSegments',v_segments,
      'rentRevisionEffectiveDate',p_effective_date,
      'rentRevisionReason',btrim(p_revision_reason)
    );
  elsif v_invoice.billing_model in ('MONTHLY_JOINING_DATE','MONTHLY_FIXED_DATE') then
    if v_invoice.invoice_type='MONTHLY_FULL' then
      v_new_amount:=round(p_agreed_rent,2);
    elsif v_invoice.invoice_type='MONTHLY_PRORATED' then
      v_method:=v_agreement.proration_method;
      if v_method='STANDARD_30' then
        v_new_amount:=round(p_agreed_rent*v_invoice.chargeable_days/30,2);
      elsif v_method='ACTUAL_CALENDAR' then
        v_new_amount:=public._rent_actual_proration(
          round(p_agreed_rent,2),v_invoice.period_start,v_invoice.period_end
        );
      else
        raise exception 'Monthly invoice proration method is invalid; rent revision was not applied';
      end if;
    else
      raise exception 'Monthly billing model has an incompatible issued invoice type';
    end if;
    v_updated_snapshot:=v_invoice.calculation_snapshot||jsonb_build_object(
      'method',v_agreement.proration_method,
      'days',v_invoice.chargeable_days,
      'rent',round(p_agreed_rent,2),
      'rentRevisionEffectiveDate',p_effective_date,
      'rentRevisionReason',btrim(p_revision_reason)
    );
  else
    raise exception 'Issued invoice billing model is invalid; rent revision was not applied';
  end if;

  select coalesce(sum(a.amount),0)::numeric(12,2) into v_allocated
  from public.tenant_payment_allocations a
  join public.tenant_rent_payments p on p.id=a.payment_id
  where a.invoice_id=v_invoice.id and p.reversed_at is null;

  if v_allocated>v_new_amount then
    raise exception 'Invoice % has % in active allocations, exceeding the revised amount %. The rent and invoice were not changed; resolve the excess through an approved credit or refund workflow.',
      v_invoice.invoice_number,v_allocated,v_new_amount
      using errcode='23514';
  end if;

  if v_invoice.agreed_rent=round(p_agreed_rent,2)
    and v_invoice.discount_snapshot=v_discount
    and v_invoice.invoice_amount=v_new_amount then
    return jsonb_build_object(
      'status','UNCHANGED',
      'invoiceId',v_invoice.id,
      'invoiceAmount',v_invoice.invoice_amount
    );
  end if;

  update public.tenant_rent_invoices
  set agreed_rent=round(p_agreed_rent,2),
      discount_snapshot=v_discount,
      invoice_amount=v_new_amount,
      calculation_snapshot=v_updated_snapshot
  where id=v_invoice.id;

  insert into public.tenant_billing_events(
    property_id,stay_id,agreement_id,invoice_id,actor_id,event,detail
  )
  values(
    v_stay.property_id,p_stay_id,v_agreement.id,v_invoice.id,auth.uid(),
    'CURRENT_CYCLE_INVOICE_REVISED',
    jsonb_build_object(
      'effectiveDate',p_effective_date,
      'reason',btrim(p_revision_reason),
      'invoiceType',v_invoice.invoice_type,
      'billingModel',v_invoice.billing_model,
      'periodStart',v_invoice.period_start,
      'periodEnd',v_invoice.period_end,
      'chargeableDays',v_invoice.chargeable_days,
      'previousAgreedRent',v_invoice.agreed_rent,
      'revisedAgreedRent',round(p_agreed_rent,2),
      'previousDiscount',v_invoice.discount_snapshot,
      'revisedDiscount',v_discount,
      'previousInvoiceAmount',v_invoice.invoice_amount,
      'revisedInvoiceAmount',v_new_amount,
      'previousCalculationSnapshot',v_invoice.calculation_snapshot,
      'revisedCalculationSnapshot',v_updated_snapshot,
      'activeAllocatedPayments',v_allocated
    )
  );

  return jsonb_build_object(
    'status','REVISED',
    'invoiceId',v_invoice.id,
    'previousInvoiceAmount',v_invoice.invoice_amount,
    'revisedInvoiceAmount',v_new_amount,
    'activeAllocatedPayments',v_allocated
  );
end;
$$;
revoke all on function public._rent_apply_current_invoice_revision_v1(uuid,uuid,date,numeric,text)
  from public,anon,authenticated;

create or replace function public._transfer_quote_v1(
  p_stay uuid,
  p_bed uuid,
  p_rent numeric,
  p_date date
) returns jsonb
language plpgsql
security definer
set search_path=pg_catalog,public,auth
as $$
declare
  s public.tenant_stays;
  a public.tenant_bed_assignments;
  b public.tenant_billing_agreements;
  t jsonb;
  rent_date date;
  today date:=timezone('Asia/Kolkata',now())::date;
  v_conversion_conflict boolean:=false;
begin
  select * into s from public.tenant_stays where id=p_stay;
  if s.id is null or s.status<>'ACTIVE' then raise exception 'Active stay required'; end if;
  if public._transfer_owner_valid_v1(s.property_id,auth.uid()) is distinct from true then
    raise exception 'An active owner and approved property are required' using errcode='42501';
  end if;
  if s.user_id is null then raise exception 'Link the tenant account before sending a transfer request'; end if;
  if p_date is null or p_date<>today or p_date<s.joining_date
    or (s.planned_checkout is not null and p_date>=s.planned_checkout) then
    raise exception 'Accommodation transfers execute immediately; choose today as the effective date';
  end if;
  if p_rent is null or p_rent::text in ('NaN','Infinity','-Infinity')
    or p_rent<>round(p_rent,2) then
    raise exception 'Enter a finite rent with at most two decimal places';
  end if;
  select * into a from public.tenant_bed_assignments where stay_id=s.id and ended_at is null;
  if a.id is null or a.bed_id=p_bed then raise exception 'Select a different available bed'; end if;
  if exists(
    select 1 from public.tenant_checkout_requests
    where stay_id=s.id and status in ('PENDING','DISPUTED')
  ) then
    raise exception 'Resolve the open checkout or stay-type request before transferring';
  end if;
  if to_regclass('public.tenant_stay_conversion_requests') is not null then
    execute 'select exists(select 1 from public.tenant_stay_conversion_requests where stay_id=$1 and status in (''PENDING_TENANT'',''ACCEPTED''))'
      into v_conversion_conflict using s.id;
    if v_conversion_conflict then
      raise exception 'Resolve the open checkout or stay-type request before transferring';
    end if;
  end if;
  if not exists(
    select 1 from public.property_beds
    where id=p_bed and property_id=s.property_id
  ) then
    raise exception 'Destination bed must belong to the tenant current property';
  end if;
  if not exists(
    select 1
    from public.property_beds bed
    join public.property_rooms room
      on room.id=bed.room_id and room.property_id=bed.property_id
    join public.property_floors f
      on f.id=room.floor_id and f.property_id=room.property_id
    join public.property_sharing_types sh
      on sh.id=room.sharing_type_id and sh.property_id=room.property_id
    where bed.id=p_bed and bed.property_id=s.property_id
      and bed.status='AVAILABLE' and bed.archived_at is null
      and room.status='ACTIVE' and room.archived_at is null
      and f.active and f.archived_at is null
      and sh.active and sh.archived_at is null
  ) then
    raise exception 'Destination inventory is not active';
  end if;

  -- Keep destination pricing sourced from the configured bed/sharing/property
  -- contract for the stay's selected MONTHLY or DAILY type.
  t:=public._tenant_terms(
    s.property_id,
    p_bed,
    jsonb_build_object(
      'joiningDate',s.joining_date,
      'stayType',s.stay_type,
      'days',s.days,
      'agreedRent',p_rent::text
    ),
    true
  );
  t:=t||jsonb_build_object('deposit',s.security_deposit::text);
  select * into b
  from public.tenant_billing_agreements
  where stay_id=s.id and status='ACTIVE';

  rent_date:=p_date;
  if p_rent is distinct from s.agreed_rent then
    if s.stay_type='DAILY' and exists(
      select 1 from public.tenant_rent_invoices
      where stay_id=s.id and lifecycle_status='ISSUED'
    ) then
      raise exception 'An issued daily-stay invoice cannot be repriced. Keep the current agreed daily rent for this transfer';
    end if;
    -- Changed rent takes effect for the current cycle; do not defer it to the
    -- last issued invoice period_end. M59 applies the monthly invoice formula.
    rent_date:=p_date;
  end if;

  return jsonb_build_object(
    'sourceAssignmentId',a.id,
    'sourceBedId',a.bed_id,
    'sourceTerms',s.terms,
    'proposedTerms',t,
    'sourceAgreement',coalesce(to_jsonb(b),'{}'::jsonb),
    'sourceStayUpdatedAt',s.updated_at,
    'effectiveDate',p_date,
    'rentApplicableDate',case when p_rent=s.agreed_rent then null else rent_date end
  );
end;
$$;

create or replace function public._execute_tenant_transfer_v1(p_id uuid)
returns jsonb
language plpgsql
security definer
set search_path=pg_catalog,public,auth
as $$
declare
  r public.tenant_transfer_requests;
  s public.tenant_stays;
  a public.tenant_bed_assignments;
  b public.tenant_billing_agreements;
  result jsonb;
  acceptance_date date;
  current_terms jsonb;
  v_invoice_correction jsonb;
  v_conversion_conflict boolean:=false;
begin
  select * into strict r
  from public.tenant_transfer_requests
  where id=p_id
  for update;
  if r.status='COMPLETED' then return to_jsonb(r); end if;
  if r.status is distinct from 'ACCEPTED'
    or r.accepted_by is distinct from r.tenant_user_id
    or r.accepted_version is distinct from r.request_version
    or r.accepted_terms is distinct from jsonb_build_object(
      'accommodation',r.proposed_terms,
      'effectiveDate',r.effective_date,
      'rentApplicableDate',r.rent_applicable_date,
      'reason',r.reason,
      'notes',r.notes,
      'version',r.request_version
    )
    or r.accepted_at is null then
    raise exception 'Valid tenant acceptance required';
  end if;

  select * into s
  from public.tenant_stays
  where id=r.stay_id
  for update;
  if not exists(
    select 1
    from public.profiles u
    join public.user_roles ur on ur.user_id=u.id
    where u.id=r.tenant_user_id
      and u.account_status='ACTIVE'
      and u.registration_status='COMPLETED'
      and ur.role='TENANT'
  ) then
    raise exception 'The tenant account is no longer active';
  end if;
  if s.status is distinct from 'ACTIVE'
    or s.user_id is distinct from r.tenant_user_id
    or s.terms is distinct from r.source_terms
    or s.updated_at is distinct from r.source_stay_updated_at
    or (s.planned_checkout is not null
      and timezone('Asia/Kolkata',now())::date>=s.planned_checkout)
    or public._transfer_owner_valid_v1(r.property_id,r.owner_id) is distinct from true then
    raise exception 'Current stay, rent or property authorization changed. Cancel and send a fresh proposal';
  end if;

  acceptance_date:=timezone('Asia/Kolkata',r.accepted_at)::date;
  if acceptance_date<>timezone('Asia/Kolkata',now())::date then
    raise exception 'Acceptance business date changed. Cancel this request and obtain fresh consent';
  end if;
  if exists(
    select 1 from public.tenant_checkout_requests
    where stay_id=s.id and status in ('PENDING','DISPUTED')
  ) then
    raise exception 'Resolve the conflicting checkout or stay-type request and send a fresh proposal';
  end if;
  if to_regclass('public.tenant_stay_conversion_requests') is not null then
    execute 'select exists(select 1 from public.tenant_stay_conversion_requests where stay_id=$1 and status in (''PENDING_TENANT'',''ACCEPTED''))'
      into v_conversion_conflict using s.id;
    if v_conversion_conflict then
      raise exception 'Resolve the conflicting checkout or stay-type request and send a fresh proposal';
    end if;
  end if;

  select * into a
  from public.tenant_bed_assignments
  where id=r.source_assignment_id
    and stay_id=s.id
    and property_id=r.property_id
    and bed_id=r.source_bed_id
    and ended_at is null
  for update;
  if not found then raise exception 'Source allocation changed'; end if;

  perform 1
  from public.property_beds
  where id in(r.source_bed_id,r.destination_bed_id)
    and property_id=r.property_id
  order by id
  for update;
  if not exists(
    select 1 from public.property_beds bed
    where bed.id=r.destination_bed_id
      and bed.property_id=r.property_id
      and bed.status='AVAILABLE'
      and bed.archived_at is null
  )
  or exists(
    select 1 from public.tenant_bed_assignments dest_assignment
    where dest_assignment.bed_id=r.destination_bed_id
      and dest_assignment.property_id=r.property_id
      and dest_assignment.ended_at is null
  ) then
    raise exception 'Destination bed is no longer available';
  end if;

  current_terms:=public._tenant_terms(
    r.property_id,
    r.destination_bed_id,
    jsonb_build_object(
      'joiningDate',s.joining_date,
      'stayType',s.stay_type,
      'days',s.days,
      'agreedRent',r.proposed_agreed_rent::text
    ),
    true
  )||jsonb_build_object('deposit',s.security_deposit::text);
  if current_terms is distinct from r.proposed_terms then
    raise exception 'Destination accommodation or rent changed. Fresh tenant acceptance is required';
  end if;

  select * into b
  from public.tenant_billing_agreements
  where stay_id=s.id and status='ACTIVE'
  for update;
  if coalesce(to_jsonb(b),'{}'::jsonb) is distinct from r.source_agreement then
    raise exception 'Billing agreement changed. Fresh tenant acceptance is required';
  end if;

  if r.proposed_agreed_rent is distinct from s.agreed_rent then
    if s.stay_type='DAILY' and exists(
      select 1 from public.tenant_rent_invoices
      where stay_id=s.id and lifecycle_status='ISSUED'
    ) then
      raise exception 'An issued daily-stay invoice cannot be repriced. Fresh tenant consent is required';
    end if;
    if r.effective_date is distinct from acceptance_date
      or r.rent_applicable_date is distinct from acceptance_date then
      raise exception 'Rent applicability has changed. Cancel and send a fresh proposal for current-cycle correction';
    end if;
  end if;

  perform set_config('app.tenant_transfer_authorization',r.id::text,true);
  result:=public._owner_tenant_transfer_m51_v1(
    r.stay_id,
    r.destination_bed_id,
    r.proposed_agreed_rent,
    acceptance_date,
    r.reason,
    r.notes,
    'approved:'||r.id::text
  );

  if r.proposed_agreed_rent is distinct from s.agreed_rent and b.id is not null then
    v_invoice_correction:=public._rent_apply_current_invoice_revision_v1(
      r.stay_id,
      b.id,
      acceptance_date,
      r.proposed_agreed_rent,
      'Tenant-approved transfer: '||r.reason
    );
    result:=result||jsonb_build_object('currentInvoiceCorrection',v_invoice_correction);
  end if;

  update public.tenant_transfer_requests
  set status='COMPLETED',
      completed_at=now(),
      updated_at=now(),
      execution_result=result
  where id=r.id
  returning * into r;
  perform public._transfer_notify_v1(r.id,'COMPLETED');
  return to_jsonb(r);
end;
$$;
revoke all on function public._execute_tenant_transfer_v1(uuid)
  from public,anon,authenticated;

create or replace function public.tenant_respond_transfer_v1(
  p_request_id uuid,
  p_version integer,
  p_accept boolean,
  p_reason text default null
) returns jsonb
language plpgsql
security definer
set search_path=pg_catalog,public,auth
as $$
declare
  r public.tenant_transfer_requests;
  v_stay public.tenant_stays;
  v_business_date date;
begin
  select * into r
  from public.tenant_transfer_requests
  where id=p_request_id
  for update;
  if r.id is null
    or r.tenant_user_id is distinct from auth.uid()
    or public._tenant_actor('TENANT') is distinct from true then
    raise exception 'Only the linked tenant may respond' using errcode='42501';
  end if;
  if p_accept is null or p_version is distinct from r.request_version then
    raise exception 'Review the current proposal version';
  end if;
  if p_accept and r.status in ('ACCEPTED','COMPLETED') then return to_jsonb(r); end if;
  if not p_accept and r.status='REJECTED' then return to_jsonb(r); end if;
  if r.status<>'PENDING_TENANT' then
    raise exception 'Request is no longer awaiting a response';
  end if;
  if now()>=r.expires_at then
    update public.tenant_transfer_requests
    set status='EXPIRED',updated_at=now()
    where id=r.id
    returning * into r;
    perform public._transfer_notify_v1(r.id,'EXPIRED');
    return to_jsonb(r);
  end if;
  select * into v_stay
  from public.tenant_stays
  where id=r.stay_id and user_id=auth.uid() and status='ACTIVE'
  for update;
  if not found then raise exception 'The linked active stay changed'; end if;

  if p_accept then
    v_business_date:=timezone('Asia/Kolkata',now())::date;
    if r.proposed_agreed_rent is distinct from v_stay.agreed_rent
      and (r.effective_date is distinct from v_business_date
        or r.rent_applicable_date is distinct from v_business_date) then
      update public.tenant_transfer_requests
      set status='BLOCKED',
          updated_at=now(),
          execution_result=jsonb_build_object(
            'message','This proposal uses outdated rent-applicability terms. Ask the owner for a fresh proposal and review the current-cycle invoice impact before accepting.',
            'code','STALE_RENT_APPLICABILITY'
          )
      where id=r.id
      returning * into r;
      perform public._transfer_notify_v1(r.id,'BLOCKED');
      return to_jsonb(r);
    end if;

    update public.tenant_transfer_requests
    set status='ACCEPTED',
        accepted_by=auth.uid(),
        accepted_at=now(),
        accepted_version=p_version,
        accepted_terms=jsonb_build_object(
          'accommodation',proposed_terms,
          'effectiveDate',effective_date,
          'rentApplicableDate',rent_applicable_date,
          'reason',reason,
          'notes',notes,
          'version',request_version
        ),
        updated_at=now()
    where id=r.id
    returning * into r;
    perform public._transfer_notify_v1(r.id,'ACCEPTED');
    begin
      return public._execute_tenant_transfer_v1(r.id);
    exception when raise_exception or check_violation then
      update public.tenant_transfer_requests
      set status='BLOCKED',
          updated_at=now(),
          execution_result=jsonb_build_object('message',sqlerrm,'code',sqlstate)
      where id=r.id
      returning * into r;
      perform public._transfer_notify_v1(r.id,'BLOCKED');
      return to_jsonb(r);
    end;
  else
    update public.tenant_transfer_requests
    set status='REJECTED',
        rejection_reason=nullif(btrim(p_reason),''),
        updated_at=now()
    where id=r.id
    returning * into r;
    perform public._transfer_notify_v1(r.id,'REJECTED');
  end if;
  return to_jsonb(r);
end;
$$;
revoke all on function public.tenant_respond_transfer_v1(uuid,integer,boolean,text)
  from public,anon,authenticated;
grant execute on function public.tenant_respond_transfer_v1(uuid,integer,boolean,text)
  to authenticated;

notify pgrst, 'reload schema';
commit;
