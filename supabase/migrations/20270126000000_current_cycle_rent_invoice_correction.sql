-- Reprice only the current issued invoice as part of an owner rent revision.
-- Payment rows and allocations remain unchanged; any over-allocation blocks the
-- entire rent revision until an explicit credit/refund workflow exists.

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
  if not found or public._rent_owner_authorized(v_stay.property_id) is distinct from true then
    raise exception 'Active tenant stay not found or owner access required' using errcode='42501';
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

  -- Keep the lock order consistent with rent_record_payment_v1:
  -- stay, active agreement, then invoice. Payment correction locks the stay
  -- before its payments, allocations, and invoices.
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
  v_invoice_result jsonb;
  v_invoice_eligible boolean;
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
    v_invoice_result:=public._rent_apply_current_invoice_revision_v1(
      p_stay_id,v_agreement.id,p_effective_date,round(p_agreed_rent,2),p_revision_reason
    );
    select exists(
      select 1 from public.tenant_rent_invoices i
      where i.agreement_id=v_agreement.id
        and i.stay_id=p_stay_id
        and i.property_id=v_property
        and i.lifecycle_status='ISSUED'
        and i.period_start<=p_effective_date
        and i.period_end>p_effective_date
    ) into v_invoice_eligible;
    v_result:=jsonb_build_object(
      'stayId',p_stay_id,
      'previousAgreedRent',v_agreement.agreed_rent,
      'revisedAgreedRent',v_agreement.agreed_rent,
      'previousDiscount',greatest(0,v_stay.base_rent-v_agreement.agreed_rent),
      'revisedDiscount',greatest(0,v_stay.base_rent-v_agreement.agreed_rent),
      'effectiveDate',p_effective_date,
      'currentInvoiceCorrection',v_invoice_result,
      'subsequentBillingOnly',not v_invoice_eligible,
      'billingNotCommenced',false,
      'status',case when v_invoice_result->>'status'='REVISED' then 'RECORDED' else 'UNCHANGED' end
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

    v_invoice_result:=public._rent_apply_current_invoice_revision_v1(
      p_stay_id,v_agreement.id,p_effective_date,round(p_agreed_rent,2),p_revision_reason
    );
  else
    v_invoice_result:=jsonb_build_object('status','NO_ACTIVE_AGREEMENT');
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
        'subsequentBillingOnly',v_invoice_result->>'status'='NO_ELIGIBLE_INVOICE',
        'billingNotCommenced',false,
        'currentInvoiceCorrection',v_invoice_result,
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
      'currentInvoiceCorrection',v_invoice_result,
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
    'currentInvoiceCorrection',v_invoice_result,
    'subsequentBillingOnly',v_invoice_result->>'status'='NO_ELIGIBLE_INVOICE',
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
revoke all on function public.owner_edit_tenant_rent_v1(uuid,numeric,date,text,text)
  from public,anon,authenticated;
grant execute on function public.owner_edit_tenant_rent_v1(uuid,numeric,date,text,text)
  to authenticated;

create or replace function public._tenant_rent_invoices_v1(p_stay_id uuid)
returns table(item jsonb)
language sql
stable
security definer
set search_path=pg_catalog,public
as $$
  with paid as (
    select a.invoice_id,sum(a.amount) amount
    from public.tenant_payment_allocations a
    join public.tenant_rent_payments p
      on p.id=a.payment_id and p.reversed_at is null
    join public.tenant_rent_invoices i
      on i.id=a.invoice_id and i.stay_id=p.stay_id and i.property_id=p.property_id
    where i.stay_id=p_stay_id
    group by a.invoice_id
  ),
  rows as (
    select i.*,
      coalesce(p.amount,0) allocated,
      greatest(0,i.invoice_amount-coalesce(p.amount,0)) balance,
      coalesce(bs.due_soon_days,3) soon,
      (now() at time zone 'Asia/Kolkata')::date today,
      revision.original_invoice_amount,
      greatest(0,i.invoice_amount-coalesce(revision.original_invoice_amount,i.invoice_amount)) adjustment_debit,
      greatest(0,coalesce(revision.original_invoice_amount,i.invoice_amount)-i.invoice_amount) adjustment_credit
    from public.tenant_rent_invoices i
    left join paid p on p.invoice_id=i.id
    left join public.property_billing_settings bs on bs.property_id=i.property_id
    left join lateral (
      select (array_agg(
        (e.detail->>'previousInvoiceAmount')::numeric
        order by e.created_at,e.id
      ))[1] original_invoice_amount
      from public.tenant_billing_events e
      where e.invoice_id=i.id and e.event='CURRENT_CYCLE_INVOICE_REVISED'
    ) revision on true
    where i.stay_id=p_stay_id
  )
  select jsonb_build_object(
    'id',id,
    'invoice_number',invoice_number,
    'invoice_type',invoice_type,
    'billing_model',billing_model,
    'period_start',period_start,
    'period_end',period_end,
    'chargeable_days',chargeable_days,
    'agreed_rent',agreed_rent,
    'discount',discount_snapshot,
    'invoice_amount',invoice_amount,
    'original_invoice_amount',original_invoice_amount,
    'adjustment_debit',adjustment_debit,
    'adjustment_credit',adjustment_credit,
    'adjustment_net',adjustment_debit-adjustment_credit,
    'effective_invoice_amount',invoice_amount,
    'allocated',allocated,
    'balance',case when lifecycle_status='VOID' then 0 else balance end,
    'original_due_date',original_due_date,
    'final_payment_deadline',final_payment_deadline,
    'lifecycle_status',lifecycle_status,
    'payment_state',case
      when lifecycle_status='VOID' then 'VOID'
      when balance=0 then 'PAID'
      when allocated>0 then 'PARTIAL'
      else 'UNPAID'
    end,
    'deadline_state',case
      when lifecycle_status='VOID' or balance=0 then null
      when final_payment_deadline<today then 'OVERDUE'
      when original_due_date=today then 'DUE_TODAY'
      when final_payment_deadline=today then 'DEADLINE_TODAY'
      when original_due_date>today and original_due_date<=today+soon then 'DUE_SOON'
      when original_due_date<today and final_payment_deadline>=today then 'WITHIN_GRACE_PERIOD'
      else 'UPCOMING'
    end
  )
  from rows
$$;

-- This projection remains private. Its public callers enforce the tenant/stay
-- relationship before invoking it from their SECURITY DEFINER bodies.
revoke all on function public._tenant_rent_invoices_v1(uuid)
  from public,anon,authenticated;

notify pgrst, 'reload schema';
commit;
