begin;

create or replace function public._rent_first_invoice_period(
  p_model text, p_anchor integer, p_proration_method text,
  p_effective_date date, p_agreed_rent numeric, p_planned_checkout date
) returns record
language plpgsql
immutable
set search_path=''
as $$
declare
  v_period_start date;
  v_period_end date;
  v_natural_end date;
  v_days integer;
  v_amount numeric(12,2);
  v_full_cycle boolean;
  v_anchor_date date;
  r record;
begin
  if p_effective_date is null or p_agreed_rent is null
    or p_proration_method is null or p_proration_method not in ('STANDARD_30','ACTUAL_CALENDAR') then
    raise exception 'Invalid first invoice inputs';
  end if;
  if p_planned_checkout is not null and p_effective_date>=p_planned_checkout then
    raise exception 'Billing commencement date must precede checkout';
  end if;
  v_period_start:=p_effective_date;
  if p_model='MONTHLY_FIXED_DATE' then
    v_period_end:=public._rent_fixed_first(v_period_start,p_anchor);
    if v_period_end=v_period_start then
      v_period_end:=public._rent_next_anchor(v_period_start,p_anchor);
    end if;
  else
    v_anchor_date:=public._rent_anchor_on_or_after(v_period_start,p_anchor);
    v_period_end:=case
      when v_anchor_date=v_period_start then public._rent_next_anchor(v_period_start,p_anchor)
      else v_anchor_date
    end;
  end if;
  v_natural_end:=v_period_end;
  v_period_end:=least(v_period_end,coalesce(p_planned_checkout,v_period_end));
  v_days:=v_period_end-v_period_start;
  v_full_cycle:=(
    (p_model='MONTHLY_JOINING_DATE'
      and v_period_start=public._rent_anchor_on_or_after(v_period_start,p_anchor)
      and v_period_end=v_natural_end)
    or (p_model='MONTHLY_FIXED_DATE'
      and public._rent_fixed_first(v_period_start,p_anchor)=v_period_start
      and v_period_end=v_natural_end)
  );
  v_amount:=case
    when v_full_cycle then p_agreed_rent
    when p_proration_method='STANDARD_30' then round(p_agreed_rent*v_days/30,2)
    else public._rent_actual_proration(p_agreed_rent,v_period_start,v_period_end)
  end;
  select
    v_period_start as period_start,
    v_period_end as period_end,
    v_days as chargeable_days,
    v_amount as amount,
    case when v_full_cycle then 'MONTHLY_FULL' else 'MONTHLY_PRORATED' end as invoice_type
  into r;
  return r;
end
$$;

revoke all on function public._rent_first_invoice_period(text,integer,text,date,numeric,date)
  from public,anon,authenticated;

create or replace function public.rent_billing_agreement_preview_v1(
  p_stay_id uuid,p_model text,p_fixed_billing_day integer,p_proration_method text,p_effective_date date
) returns jsonb
language plpgsql
stable
security definer
set search_path=''
as $$
declare
  v_s public.tenant_stays%rowtype;
  v_period_start date;
  v_period_end date;
  v_days integer;
  v_amount numeric(12,2);
  v_anchor integer;
  v_checkout date;
  r record;
begin
  select * into v_s from public.tenant_stays where id=p_stay_id;
  if not found or not public._rent_owner_authorized(v_s.property_id) then
    raise exception 'Stay not found or owner access required' using errcode='42501';
  end if;
  if p_effective_date is null or p_effective_date<v_s.joining_date then
    raise exception 'Invalid billing commencement date';
  end if;
  if p_model is null or p_model not in ('DAILY','MONTHLY_JOINING_DATE','MONTHLY_FIXED_DATE') then
    raise exception 'Invalid billing model';
  end if;
  if p_model='DAILY' and v_s.stay_type<>'DAILY' then
    raise exception 'DAILY model requires a daily stay';
  end if;
  if p_model<>'DAILY' and v_s.stay_type<>'MONTHLY' then
    raise exception 'Monthly model requires a monthly stay';
  end if;
  if p_model='MONTHLY_FIXED_DATE' and (p_fixed_billing_day is null or p_fixed_billing_day not between 1 and 31) then
    raise exception 'Invalid fixed billing day';
  end if;
  if p_model<>'DAILY' and (p_proration_method is null or p_proration_method not in ('STANDARD_30','ACTUAL_CALENDAR')) then
    raise exception 'Invalid proration method';
  end if;
  v_period_start:=p_effective_date;
  if p_model='DAILY' then
    v_period_end:=coalesce(v_s.planned_checkout,v_s.joining_date+v_s.days);
    if p_effective_date>=v_period_end then
      raise exception 'Billing commencement date must precede the daily checkout';
    end if;
    v_days:=v_period_end-v_period_start;
    return jsonb_build_object(
      'periodStart',v_period_start,'periodEnd',v_period_end,'chargeableDays',v_days,
      'amount',v_s.agreed_rent*v_days,'invoiceType','DAILY_STAY','prorationMethod','DAILY'
    );
  end if;
  v_anchor:=case when p_model='MONTHLY_FIXED_DATE' then p_fixed_billing_day
    else extract(day from v_s.joining_date)::int end;
  v_checkout:=v_s.planned_checkout;
  r:=public._rent_first_invoice_period(
    p_model,v_anchor,p_proration_method,v_period_start,v_s.agreed_rent,v_checkout
  );
  return jsonb_build_object(
    'periodStart',r.period_start,
    'periodEnd',r.period_end,
    'chargeableDays',r.chargeable_days,
    'amount',r.amount,
    'invoiceType',r.invoice_type,
    'prorationMethod',p_proration_method
  );
end
$$;

revoke all on function public.rent_billing_agreement_preview_v1(uuid,text,integer,text,date) from public,anon;
grant execute on function public.rent_billing_agreement_preview_v1(uuid,text,integer,text,date) to authenticated;

create or replace function public.rent_generate_due_invoices_v1(
  p_property_id uuid, p_through_date date, p_limit integer default 100,
  p_after_stay_id uuid default null, p_after_period_start date default null
) returns jsonb
language plpgsql
security definer
set search_path=''
as $$
declare
  v_today date:=timezone('Asia/Kolkata',now())::date;
  v_candidate record;
  v_stay public.tenant_stays%rowtype;
  v_agreement record;
  v_period_start date;
  v_period_end date;
  v_natural_end date;
  v_days integer;
  v_amount numeric(12,2);
  v_invoice_number text;
  v_count integer:=0;
  v_due date;
  v_deadline date;
  v_full_cycle boolean;
  v_period_count integer;
  v_last_stay_id uuid;
  v_next_period_start date;
  v_skipped integer:=0;
  v_has_invoice boolean;
  v_has_more boolean:=false;
  r record;
begin
  if auth.role() is distinct from 'service_role'
    and not public._rent_owner_authorized(p_property_id) then
    raise exception 'Owner access required' using errcode='42501';
  end if;
  if p_through_date is null or p_through_date>v_today
    or p_limit is null or p_limit not between 1 and 500 then
    raise exception 'Invalid invoice generation date or limit';
  end if;

  perform 1
  from public.properties property_row
  where property_row.id=p_property_id
  for key share;

  for v_candidate in
    select s.id as stay_id
    from public.tenant_billing_agreements a
    join public.tenant_stays s on s.id=a.stay_id and s.property_id=a.property_id
    where a.property_id=p_property_id and a.status='ACTIVE' and s.status='ACTIVE'
      and a.effective_date<=p_through_date
      and (
        (a.billing_model='DAILY'
          and not exists(select 1 from public.tenant_rent_invoices i
            where i.agreement_id=a.id and i.lifecycle_status='ISSUED'))
        or (a.billing_model<>'DAILY'
          and coalesce((select max(i.period_end) from public.tenant_rent_invoices i
            where i.agreement_id=a.id and i.lifecycle_status='ISSUED'),a.effective_date)
            <=p_through_date
            and (s.planned_checkout is null
              or coalesce((select max(i.period_end) from public.tenant_rent_invoices i
                where i.agreement_id=a.id and i.lifecycle_status='ISSUED'),a.effective_date)
                <s.planned_checkout))
      )
      and (
        p_after_stay_id is null
        or s.id>p_after_stay_id
        or (s.id=p_after_stay_id and p_after_period_start is not null)
      )
    order by s.id
    limit p_limit
    for update of s
  loop
    v_last_stay_id:=v_candidate.stay_id;

    select stay_row.* into v_stay
    from public.tenant_stays stay_row
    where stay_row.id=v_candidate.stay_id
    for update;
    if not found or v_stay.property_id is distinct from p_property_id
      or v_stay.status is distinct from 'ACTIVE' then
      v_skipped:=v_skipped+1;
      continue;
    end if;

    select a.*,s.stay_type,s.joining_date,s.planned_checkout,s.days as stay_days
    into v_agreement
    from public.tenant_billing_agreements a
    join public.tenant_stays s on s.id=a.stay_id and s.property_id=a.property_id
    where a.stay_id=v_stay.id and a.property_id=p_property_id
      and a.status='ACTIVE' and s.status='ACTIVE'
    for update of a;
    if not found or v_agreement.stay_id is distinct from v_stay.id
      or v_agreement.property_id is distinct from p_property_id
      or v_agreement.status is distinct from 'ACTIVE' then
      v_skipped:=v_skipped+1;
      continue;
    end if;

    if p_through_date<v_agreement.effective_date then
      v_skipped:=v_skipped+1;
      continue;
    end if;
    if v_agreement.billing_model='DAILY' then
      if exists(select 1 from public.tenant_rent_invoices
          where agreement_id=v_agreement.id and lifecycle_status='ISSUED') then
        v_skipped:=v_skipped+1;
        continue;
      end if;
      if p_through_date<v_agreement.joining_date then
        v_skipped:=v_skipped+1;
        continue;
      end if;
      v_period_start:=v_agreement.billing_start_date;
      v_period_end:=coalesce(v_agreement.planned_checkout,v_period_start+v_agreement.stay_days);
      v_days:=v_period_end-v_period_start;
      if v_days<=0 then
        v_skipped:=v_skipped+1;
        continue;
      end if;
      v_due:=case v_agreement.deadline_policy
        when 'JOINING_DATE' then v_period_start
        when 'CHECKOUT_DATE' then v_period_end
        else v_agreement.deadline_date end;
      v_deadline:=v_due+v_agreement.grace_days;
      v_invoice_number:=concat('INV-',to_char(now(),'YYYYMMDD'),'-',
        upper(replace(v_agreement.id::text,'-','')));
      insert into public.tenant_rent_invoices(invoice_number,agreement_id,stay_id,property_id,
        invoice_type,billing_model,period_start,period_end,chargeable_days,agreed_rent,
        discount_snapshot,invoice_amount,original_due_date,final_payment_deadline,calculation_snapshot)
      values(v_invoice_number,v_agreement.id,v_agreement.stay_id,v_agreement.property_id,
        'DAILY_STAY','DAILY',v_period_start,v_period_end,v_days,v_agreement.agreed_rent,
        greatest(0,coalesce((v_agreement.terms_snapshot->>'baseRent')::numeric,v_agreement.agreed_rent)-v_agreement.agreed_rent),
        v_agreement.agreed_rent*v_days,v_due,v_deadline,
        jsonb_build_object('method','DAILY','days',v_days,'rent',v_agreement.agreed_rent))
      on conflict do nothing;
      if found then
        v_count:=v_count+1;
      else
        v_skipped:=v_skipped+1;
      end if;
    else
      select coalesce(max(i.period_end),v_agreement.effective_date),
        exists(select 1 from public.tenant_rent_invoices i
          where i.agreement_id=v_agreement.id and i.lifecycle_status='ISSUED')
      into v_period_start,v_has_invoice
      from public.tenant_rent_invoices i
      where i.agreement_id=v_agreement.id and i.lifecycle_status='ISSUED';
      v_period_start:=greatest(v_period_start,v_agreement.effective_date);
      if v_period_start>p_through_date then
        v_skipped:=v_skipped+1;
        continue;
      end if;
      if not v_has_invoice then
        r:=public._rent_first_invoice_period(
          v_agreement.billing_model,v_agreement.anchor_day,v_agreement.proration_method,
          v_period_start,v_agreement.agreed_rent,v_agreement.planned_checkout
        );
        v_period_end:=r.period_end;
      elsif v_agreement.billing_model='MONTHLY_FIXED_DATE' then
        v_period_end:=public._rent_fixed_first(v_period_start,v_agreement.anchor_day);
        if v_period_end=v_period_start then
          v_period_end:=public._rent_next_anchor(v_period_start,v_agreement.anchor_day);
        end if;
      else
        v_period_end:=public._rent_next_anchor(v_period_start,v_agreement.anchor_day);
      end if;
      v_period_count:=0;
      loop
        exit when v_count>=p_limit;
        exit when v_period_start>p_through_date;
        exit when v_period_count>=120;
        exit when v_period_end<=v_period_start;
        exit when v_agreement.planned_checkout is not null
          and v_period_start>=v_agreement.planned_checkout;
        v_natural_end:=v_period_end;
        v_period_end:=least(v_period_end,coalesce(v_agreement.planned_checkout,v_period_end));
        v_days:=v_period_end-v_period_start;
        v_full_cycle:=(
          (v_agreement.billing_model='MONTHLY_JOINING_DATE'
            and v_period_start=public._rent_anchor_on_or_after(
              v_period_start,v_agreement.anchor_day)
            and v_period_end=v_natural_end)
          or (v_agreement.billing_model='MONTHLY_FIXED_DATE'
            and public._rent_fixed_first(v_period_start,v_agreement.anchor_day)=v_period_start
            and v_period_end=v_natural_end)
        );
        v_amount:=case
          when v_full_cycle then v_agreement.agreed_rent
          when v_agreement.proration_method='STANDARD_30'
            then round(v_agreement.agreed_rent*v_days/30,2)
          else public._rent_actual_proration(v_agreement.agreed_rent,v_period_start,v_period_end)
        end;
        v_due:=v_period_start;
        v_deadline:=v_due+v_agreement.grace_days;
        v_invoice_number:=concat('INV-',to_char(now(),'YYYYMMDD'),'-',
          upper(replace(v_agreement.id::text,'-','')),'-',to_char(v_period_start,'YYYYMMDD'));
        insert into public.tenant_rent_invoices(invoice_number,agreement_id,stay_id,property_id,
          invoice_type,billing_model,period_start,period_end,chargeable_days,agreed_rent,
          discount_snapshot,invoice_amount,original_due_date,final_payment_deadline,calculation_snapshot)
        values(v_invoice_number,v_agreement.id,v_agreement.stay_id,v_agreement.property_id,
          case when v_full_cycle then 'MONTHLY_FULL' else 'MONTHLY_PRORATED' end,
          v_agreement.billing_model,v_period_start,v_period_end,v_days,v_agreement.agreed_rent,0,
          v_amount,v_due,v_deadline,
          jsonb_build_object('method',v_agreement.proration_method,'days',v_days,'rent',v_agreement.agreed_rent))
        on conflict do nothing;
        if found then
          v_count:=v_count+1;
        else
          v_skipped:=v_skipped+1;
        end if;
        v_period_start:=v_period_end;
        v_period_end:=public._rent_next_anchor(v_period_start,v_agreement.anchor_day);
        v_period_count:=v_period_count+1;
      end loop;
      if (v_count>=p_limit or v_period_count>=120)
        and v_period_start<=p_through_date
        and (v_agreement.planned_checkout is null
          or v_period_start<v_agreement.planned_checkout)
        and v_period_end>v_period_start then
        v_has_more:=true;
        v_next_period_start:=v_period_start;
      end if;
      if v_period_count>=120 then
        exit;
      end if;
    end if;

    if v_count>=p_limit then
      if not v_has_more then
        select exists(
          select 1 from public.tenant_billing_agreements a
          join public.tenant_stays s on s.id=a.stay_id and s.property_id=a.property_id
          where a.property_id=p_property_id and a.status='ACTIVE' and s.status='ACTIVE'
            and a.effective_date<=p_through_date
            and s.id>v_last_stay_id
            and (
              (a.billing_model='DAILY'
                and not exists(select 1 from public.tenant_rent_invoices i
                  where i.agreement_id=a.id and i.lifecycle_status='ISSUED'))
              or (a.billing_model<>'DAILY'
                and coalesce((select max(i.period_end) from public.tenant_rent_invoices i
                  where i.agreement_id=a.id and i.lifecycle_status='ISSUED'),a.effective_date)
                  <=p_through_date
                and (s.planned_checkout is null
                  or coalesce((select max(i.period_end) from public.tenant_rent_invoices i
                    where i.agreement_id=a.id and i.lifecycle_status='ISSUED'),a.effective_date)
                    <s.planned_checkout))
            )
        ) into v_has_more;
      end if;
      exit;
    end if;
  end loop;

  if not v_has_more and v_last_stay_id is not null then
    select exists(
      select 1 from public.tenant_billing_agreements a
      join public.tenant_stays s on s.id=a.stay_id and s.property_id=a.property_id
      where a.property_id=p_property_id and a.status='ACTIVE' and s.status='ACTIVE'
        and a.effective_date<=p_through_date
        and s.id>v_last_stay_id
        and (
          (a.billing_model='DAILY'
            and not exists(select 1 from public.tenant_rent_invoices i
              where i.agreement_id=a.id and i.lifecycle_status='ISSUED'))
          or (a.billing_model<>'DAILY'
            and coalesce((select max(i.period_end) from public.tenant_rent_invoices i
              where i.agreement_id=a.id and i.lifecycle_status='ISSUED'),a.effective_date)
              <=p_through_date
            and (s.planned_checkout is null
              or coalesce((select max(i.period_end) from public.tenant_rent_invoices i
                where i.agreement_id=a.id and i.lifecycle_status='ISSUED'),a.effective_date)
                <s.planned_checkout))
        )
    ) into v_has_more;
  end if;
  return jsonb_build_object(
    'generated',v_count,'skipped',v_skipped,'throughDate',p_through_date,
    'lastStayId',v_last_stay_id,'nextPeriodStart',v_next_period_start,
    'hasMore',v_has_more
  );
end
$$;

revoke all on function public.rent_generate_due_invoices_v1(uuid,date,integer,uuid,date) from public,anon;
grant execute on function public.rent_generate_due_invoices_v1(uuid,date,integer,uuid,date)
  to authenticated,service_role;

commit;
