begin;

create or replace function public._rent_issue_initial_invoice_v1(p_stay_id uuid)
returns jsonb
language plpgsql
security definer
set search_path=''
as $$
declare
  v_stay public.tenant_stays%rowtype;
  v_agreement public.tenant_billing_agreements%rowtype;
  v_preview jsonb;
  v_existing_invoice jsonb;
  v_invoice_id uuid;
  v_start date;
  v_end date;
  v_due date;
  v_deadline date;
  v_days integer;
  v_amount numeric(12,2);
begin
  select * into v_stay
  from public.tenant_stays
  where id=p_stay_id
  for update;
  if not found or v_stay.status<>'ACTIVE'
    or public._rent_owner_authorized(v_stay.property_id) is distinct from true then
    raise exception 'Active stay not found or owner access required' using errcode='42501';
  end if;

  select * into v_agreement
  from public.tenant_billing_agreements
  where stay_id=p_stay_id and status='ACTIVE'
  for update;
  if not found then
    raise exception 'Active billing agreement required';
  end if;
  if v_agreement.effective_date>timezone('Asia/Kolkata',now())::date then
    return null;
  end if;
  select to_jsonb(i) into v_existing_invoice
  from public.tenant_rent_invoices i
  where i.agreement_id=v_agreement.id and i.lifecycle_status='ISSUED'
  order by i.period_start
  limit 1;
  if found then
    return v_existing_invoice;
  end if;

  v_preview:=public.rent_billing_agreement_preview_v1(
    p_stay_id,v_agreement.billing_model,v_agreement.anchor_day,
    v_agreement.proration_method,v_agreement.billing_start_date
  );
  v_start:=(v_preview->>'periodStart')::date;
  v_end:=(v_preview->>'periodEnd')::date;
  v_days:=(v_preview->>'chargeableDays')::integer;
  v_amount:=(v_preview->>'amount')::numeric(12,2);
  if v_start>timezone('Asia/Kolkata',now())::date then
    return null;
  end if;

  if v_agreement.billing_model='DAILY' then
    v_due:=case v_agreement.deadline_policy
      when 'JOINING_DATE' then v_start
      when 'CHECKOUT_DATE' then v_end
      else v_agreement.deadline_date
    end;
  else
    v_due:=v_start;
  end if;
  v_deadline:=v_due+v_agreement.grace_days;

  insert into public.tenant_rent_invoices(
    invoice_number,agreement_id,stay_id,property_id,invoice_type,billing_model,
    period_start,period_end,chargeable_days,agreed_rent,discount_snapshot,
    invoice_amount,original_due_date,final_payment_deadline,calculation_snapshot
  ) values (
    case when v_agreement.billing_model='DAILY'
      then concat('INV-',to_char(now(),'YYYYMMDD'),'-',upper(replace(v_agreement.id::text,'-','')))
      else concat('INV-',to_char(now(),'YYYYMMDD'),'-',upper(replace(v_agreement.id::text,'-','')),'-',to_char(v_start,'YYYYMMDD'))
    end,
    v_agreement.id,v_stay.id,v_stay.property_id,
    (v_preview->>'invoiceType'),v_agreement.billing_model,
    v_start,v_end,v_days,v_agreement.agreed_rent,
    case when v_agreement.billing_model='DAILY'
      then greatest(0,coalesce(v_stay.base_rent,v_stay.agreed_rent)-v_stay.agreed_rent)
      else 0
    end,
    v_amount,v_due,v_deadline,
    jsonb_build_object(
      'method',case when v_agreement.billing_model='DAILY' then 'DAILY' else v_agreement.proration_method end,
      'days',v_days,'rent',v_agreement.agreed_rent
    )
  )
  on conflict (agreement_id,period_start,period_end)
    where lifecycle_status='ISSUED' do nothing
  returning id into v_invoice_id;

  if v_invoice_id is null then
    select id into v_invoice_id
    from public.tenant_rent_invoices
    where agreement_id=v_agreement.id and period_start=v_start
      and period_end=v_end and lifecycle_status='ISSUED';
    if not found then
      raise exception 'Initial invoice conflicted with an unexpected unique constraint';
    end if;
  end if;
  return (select to_jsonb(i) from public.tenant_rent_invoices i where i.id=v_invoice_id);
end
$$;

revoke all on function public._rent_issue_initial_invoice_v1(uuid) from public,anon,authenticated;

create or replace function public.rent_billing_commence_v1(
  p_stay_id uuid,p_model text,p_fixed_billing_day integer,p_grace_days integer,
  p_proration_method text,p_daily_deadline_policy text,p_daily_deadline_date date,p_effective_date date
) returns jsonb
language plpgsql
security definer
set search_path=''
as $$
declare
  v_stay public.tenant_stays%rowtype;
  v_existing public.tenant_billing_agreements%rowtype;
  v_agreement jsonb;
  v_invoice jsonb;
begin
  if p_effective_date is null then
    raise exception 'Billing commencement date is required';
  end if;
  select * into v_stay from public.tenant_stays where id=p_stay_id;
  if not found or public._rent_owner_authorized(v_stay.property_id) is distinct from true then
    raise exception 'Stay not found or owner access required' using errcode='42501';
  end if;
  select * into v_stay from public.tenant_stays where id=p_stay_id for update;
  if not found or v_stay.status<>'ACTIVE'
    or public._rent_owner_authorized(v_stay.property_id) is distinct from true then
    raise exception 'Stay not found or owner access required' using errcode='42501';
  end if;

  select * into v_existing
  from public.tenant_billing_agreements
  where stay_id=p_stay_id and status='ACTIVE';
  if found then
    if v_existing.effective_date>=timezone('Asia/Kolkata',now())::date then
      v_invoice:=public._rent_issue_initial_invoice_v1(p_stay_id);
    else
      select to_jsonb(i) into v_invoice
      from public.tenant_rent_invoices i
      where i.agreement_id=v_existing.id and i.lifecycle_status='ISSUED'
      order by i.period_start desc
      limit 1;
    end if;
    return jsonb_build_object('agreement',to_jsonb(v_existing),'invoice',v_invoice);
  end if;

  if p_effective_date<timezone('Asia/Kolkata',now())::date then
    raise exception 'Existing tenant billing commencement cannot be backdated';
  end if;
  if p_effective_date<v_stay.joining_date then
    raise exception 'Billing commencement date must be on or after the joining date';
  end if;
  if v_stay.planned_checkout is not null and p_effective_date>=v_stay.planned_checkout then
    raise exception 'Billing commencement date must precede checkout';
  end if;

  v_agreement:=public.rent_billing_agreement_initialize_v1(
    p_stay_id,p_model,p_fixed_billing_day,p_grace_days,
    p_proration_method,p_daily_deadline_policy,p_daily_deadline_date,p_effective_date
  );
  v_invoice:=public._rent_issue_initial_invoice_v1(p_stay_id);
  return jsonb_build_object('agreement',v_agreement,'invoice',v_invoice);
end
$$;

revoke all on function public.rent_billing_commence_v1(uuid,text,integer,integer,text,text,date,date) from public,anon;
grant execute on function public.rent_billing_commence_v1(uuid,text,integer,integer,text,text,date,date) to authenticated;

create or replace function public._rent_initialize_approved_stay_v1()
returns trigger
language plpgsql
security definer
set search_path=''
as $$
declare
  v_settings jsonb;
  v_model text;
  v_effective_date date;
begin
  if new.status<>'ACTIVE' then
    return new;
  end if;
  v_settings:=public.rent_billing_settings_v1(new.property_id);
  v_model:=case
    when new.stay_type='DAILY' then 'DAILY'
    when v_settings->>'monthly_model'='FIXED_DATE' then 'MONTHLY_FIXED_DATE'
    else 'MONTHLY_JOINING_DATE'
  end;
  v_effective_date:=greatest(new.joining_date,timezone('Asia/Kolkata',now())::date);
  if new.planned_checkout is not null and v_effective_date>=new.planned_checkout then
    raise exception 'Cannot initialize rent billing: planned checkout must be after the billing commencement date';
  end if;
  perform public.rent_billing_agreement_initialize_v1(
    new.id,v_model,
    nullif(v_settings->>'fixed_billing_day','')::integer,
    (v_settings->>'grace_days')::integer,
    v_settings->>'proration_method',
    v_settings->>'daily_deadline_policy',
    nullif(v_settings->>'daily_deadline_date','')::date,
    v_effective_date
  );
  perform public._rent_issue_initial_invoice_v1(new.id);
  return new;
end
$$;

revoke all on function public._rent_initialize_approved_stay_v1() from public,anon,authenticated;
drop trigger if exists tenant_stays_initialize_rent_billing on public.tenant_stays;
create trigger tenant_stays_initialize_rent_billing
after insert on public.tenant_stays
for each row execute function public._rent_initialize_approved_stay_v1();

commit;
