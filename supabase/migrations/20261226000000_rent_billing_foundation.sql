-- Phase 5 M29: owner rent billing foundation and recurring invoice generation.

create table public.property_billing_settings (
  property_id uuid primary key references public.properties(id),
  monthly_model text not null default 'JOINING_DATE'
    check(monthly_model in ('JOINING_DATE','FIXED_DATE')),
  fixed_billing_day smallint check(fixed_billing_day between 1 and 31),
  grace_days smallint not null default 5 check(grace_days between 0 and 31),
  due_soon_days smallint not null default 3 check(due_soon_days between 0 and 31),
  proration_method text not null default 'STANDARD_30'
    check(proration_method in ('STANDARD_30','ACTUAL_CALENDAR')),
  daily_deadline_policy text not null default 'JOINING_DATE'
    check(daily_deadline_policy in ('JOINING_DATE','CHECKOUT_DATE','CUSTOM_DATE')),
  daily_deadline_date date,
  partial_payments_enabled boolean not null default true,
  created_by uuid not null references public.profiles(id),
  updated_by uuid not null references public.profiles(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check(monthly_model <> 'FIXED_DATE' or fixed_billing_day is not null),
  check(daily_deadline_policy <> 'CUSTOM_DATE' or daily_deadline_date is not null)
);

create table public.tenant_billing_agreements (
  id uuid primary key default gen_random_uuid(),
  stay_id uuid not null unique references public.tenant_stays(id),
  property_id uuid not null,
  billing_model text not null check(billing_model in ('DAILY','MONTHLY_JOINING_DATE','MONTHLY_FIXED_DATE')),
  anchor_day smallint check(anchor_day between 1 and 31),
  agreed_rent numeric(12,2) not null check(agreed_rent >= 0),
  billing_start_date date not null,
  grace_days smallint not null check(grace_days between 0 and 31),
  proration_method text not null check(proration_method in ('STANDARD_30','ACTUAL_CALENDAR')),
  deadline_policy text not null check(deadline_policy in ('JOINING_DATE','CHECKOUT_DATE','CUSTOM_DATE')),
  deadline_date date,
  effective_date date not null,
  status text not null default 'ACTIVE' check(status in ('ACTIVE','SUPERSEDED','CANCELLED')),
  terms_snapshot jsonb not null default '{}',
  created_by uuid not null references public.profiles(id),
  updated_by uuid not null references public.profiles(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  foreign key(stay_id,property_id) references public.tenant_stays(id,property_id),
  check(billing_model <> 'DAILY' or deadline_policy in ('JOINING_DATE','CHECKOUT_DATE','CUSTOM_DATE')),
  check(billing_model = 'DAILY' or anchor_day is not null),
  check(deadline_policy <> 'CUSTOM_DATE' or deadline_date is not null)
);
create unique index tenant_billing_agreement_identity on public.tenant_billing_agreements(id,stay_id,property_id);

create table public.tenant_rent_invoices (
  id uuid primary key default gen_random_uuid(),
  invoice_number text not null unique,
  agreement_id uuid not null references public.tenant_billing_agreements(id),
  stay_id uuid not null,
  property_id uuid not null,
  invoice_type text not null check(invoice_type in ('DAILY_STAY','MONTHLY_FULL','MONTHLY_PRORATED')),
  billing_model text not null check(billing_model in ('DAILY','MONTHLY_JOINING_DATE','MONTHLY_FIXED_DATE')),
  period_start date not null,
  period_end date not null,
  chargeable_days integer not null check(chargeable_days > 0),
  agreed_rent numeric(12,2) not null check(agreed_rent >= 0),
  discount_snapshot numeric(12,2) not null default 0 check(discount_snapshot >= 0),
  invoice_amount numeric(12,2) not null check(invoice_amount >= 0),
  original_due_date date not null,
  final_payment_deadline date not null,
  calculation_snapshot jsonb not null default '{}',
  lifecycle_status text not null default 'ISSUED' check(lifecycle_status in ('ISSUED','VOID')),
  created_at timestamptz not null default now(),
  foreign key(stay_id,property_id) references public.tenant_stays(id,property_id),
  foreign key(agreement_id,stay_id,property_id) references public.tenant_billing_agreements(id,stay_id,property_id),
  check(period_end > period_start),
  check(final_payment_deadline >= original_due_date)
);
create unique index tenant_rent_invoice_period_unique on public.tenant_rent_invoices(agreement_id,period_start,period_end)
  where lifecycle_status='ISSUED';
create index tenant_rent_invoices_property_due on public.tenant_rent_invoices(property_id,original_due_date,id);
create index tenant_rent_invoices_stay_period on public.tenant_rent_invoices(stay_id,period_start desc);

create table public.tenant_billing_events (
  id bigint generated always as identity primary key,
  property_id uuid not null references public.properties(id),
  stay_id uuid references public.tenant_stays(id),
  agreement_id uuid references public.tenant_billing_agreements(id),
  invoice_id uuid references public.tenant_rent_invoices(id),
  actor_id uuid references public.profiles(id),
  event text not null,
  detail jsonb not null default '{}',
  created_at timestamptz not null default now()
);

alter table public.property_billing_settings enable row level security;
alter table public.tenant_billing_agreements enable row level security;
alter table public.tenant_rent_invoices enable row level security;
alter table public.tenant_billing_events enable row level security;
revoke all on public.property_billing_settings,public.tenant_billing_agreements,public.tenant_rent_invoices,public.tenant_billing_events
  from public,anon,authenticated;

create function public._rent_owner_authorized(p_property_id uuid) returns boolean
language sql stable security definer set search_path='' as $$
  select auth.uid() is not null and exists(
    select 1 from public.properties p
    join public.owner_profiles op on op.user_id=p.owner_id
    join public.profiles pr on pr.id=auth.uid()
    join public.user_roles r on r.user_id=auth.uid() and r.role='OWNER'
    where p.id=p_property_id and p.owner_id=auth.uid()
      and op.user_id=auth.uid() and pr.account_status='ACTIVE'
      and pr.registration_status='COMPLETED'
  )
$$;
revoke all on function public._rent_owner_authorized(uuid) from public,anon,authenticated;

create policy rent_settings_owner on public.property_billing_settings for select to authenticated
  using(public._rent_owner_authorized(property_id));
create policy rent_agreements_owner on public.tenant_billing_agreements for select to authenticated
  using(public._rent_owner_authorized(property_id));
create policy rent_invoices_owner on public.tenant_rent_invoices for select to authenticated
  using(public._rent_owner_authorized(property_id));
create policy rent_events_owner on public.tenant_billing_events for select to authenticated
  using(public._rent_owner_authorized(property_id));

create function public.rent_billing_settings_v1(p_property_id uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
  if auth.role() IS DISTINCT FROM 'service_role' and not public._rent_owner_authorized(p_property_id) then raise exception 'Owner access required' using errcode='42501'; end if;
  return coalesce(
    (select jsonb_build_object(
      'property_id',s.property_id,'monthly_model',s.monthly_model,'fixed_billing_day',s.fixed_billing_day,
      'grace_days',s.grace_days,'due_soon_days',s.due_soon_days,'proration_method',s.proration_method,
      'daily_deadline_policy',s.daily_deadline_policy,'daily_deadline_date',s.daily_deadline_date,
      'partial_payments_enabled',s.partial_payments_enabled)
     from public.property_billing_settings s where s.property_id=p_property_id),
    jsonb_build_object('property_id',p_property_id,'monthly_model','JOINING_DATE','fixed_billing_day',null,
      'grace_days',5,'due_soon_days',3,'proration_method','STANDARD_30',
      'daily_deadline_policy','JOINING_DATE','daily_deadline_date',null,'partial_payments_enabled',true));
end $$;
revoke all on function public.rent_billing_settings_v1(uuid) from public,anon;
grant execute on function public.rent_billing_settings_v1(uuid) to authenticated;

create function public.rent_billing_settings_save_v1(
  p_property_id uuid,p_monthly_model text,p_fixed_billing_day integer,p_grace_days integer,
  p_due_soon_days integer,p_proration_method text,p_daily_deadline_policy text,
  p_daily_deadline_date date,p_partial_payments boolean
) returns jsonb language plpgsql security definer set search_path='' as $$
begin
  if not public._rent_owner_authorized(p_property_id) then raise exception 'Owner access required' using errcode='42501'; end if;
  if p_monthly_model not in ('JOINING_DATE','FIXED_DATE') or p_proration_method not in ('STANDARD_30','ACTUAL_CALENDAR')
     or p_daily_deadline_policy not in ('JOINING_DATE','CHECKOUT_DATE','CUSTOM_DATE')
     or p_grace_days not between 0 and 31 or p_due_soon_days not between 0 and 31
     or (p_monthly_model='FIXED_DATE' and (p_fixed_billing_day is null or p_fixed_billing_day not between 1 and 31))
     or (p_daily_deadline_policy='CUSTOM_DATE' and p_daily_deadline_date is null) then
    raise exception 'Invalid billing settings';
  end if;
  insert into public.property_billing_settings(property_id,monthly_model,fixed_billing_day,grace_days,due_soon_days,
    proration_method,daily_deadline_policy,daily_deadline_date,partial_payments_enabled,created_by,updated_by)
  values(p_property_id,p_monthly_model,p_fixed_billing_day,p_grace_days,p_due_soon_days,p_proration_method,
    p_daily_deadline_policy,p_daily_deadline_date,p_partial_payments,auth.uid(),auth.uid())
  on conflict(property_id) do update set monthly_model=excluded.monthly_model,fixed_billing_day=excluded.fixed_billing_day,
    grace_days=excluded.grace_days,due_soon_days=excluded.due_soon_days,proration_method=excluded.proration_method,
    daily_deadline_policy=excluded.daily_deadline_policy,daily_deadline_date=excluded.daily_deadline_date,
    partial_payments_enabled=excluded.partial_payments_enabled,updated_by=auth.uid(),updated_at=now();
  insert into public.tenant_billing_events(property_id,actor_id,event,detail)
  values(p_property_id,auth.uid(),'BILLING_SETTINGS_SAVED',jsonb_build_object('monthlyModel',p_monthly_model));
  return public.rent_billing_settings_v1(p_property_id);
end $$;
revoke all on function public.rent_billing_settings_save_v1(uuid,text,integer,integer,integer,text,text,date,boolean) from public,anon;
grant execute on function public.rent_billing_settings_save_v1(uuid,text,integer,integer,integer,text,text,date,boolean) to authenticated;

create function public._rent_next_anchor(p_start date,p_anchor integer) returns date
language sql immutable set search_path='' as $$
  select make_date(extract(year from (date_trunc('month',p_start)+interval '1 month'))::int,
    extract(month from (date_trunc('month',p_start)+interval '1 month'))::int,
    least(p_anchor,extract(day from (date_trunc('month',p_start)+interval '2 month'-interval '1 day'))::int))
$$;

create function public._rent_anchor_on_or_after(p_date date,p_anchor integer) returns date
language sql immutable set search_path='' as $$
  select case
    when make_date(extract(year from p_date)::int,extract(month from p_date)::int,
      least(p_anchor,extract(day from (date_trunc('month',p_date)+interval '1 month'-interval '1 day'))::int))>=p_date
    then make_date(extract(year from p_date)::int,extract(month from p_date)::int,
      least(p_anchor,extract(day from (date_trunc('month',p_date)+interval '1 month'-interval '1 day'))::int))
    else public._rent_next_anchor(p_date,p_anchor)
  end
$$;

create function public._rent_fixed_first(p_joining date,p_day integer) returns date
language sql immutable set search_path='' as $$
  select case
    when p_joining = make_date(extract(year from p_joining)::int,extract(month from p_joining)::int,
      least(p_day,extract(day from (date_trunc('month',p_joining)+interval '1 month'-interval '1 day'))::int))
    then p_joining
    when p_joining < make_date(extract(year from p_joining)::int,extract(month from p_joining)::int,
      least(p_day,extract(day from (date_trunc('month',p_joining)+interval '1 month'-interval '1 day'))::int))
    then make_date(extract(year from p_joining)::int,extract(month from p_joining)::int,
      least(p_day,extract(day from (date_trunc('month',p_joining)+interval '1 month'-interval '1 day'))::int))
    else public._rent_next_anchor(p_joining,p_day) end
$$;

create function public._rent_actual_proration(p_rent numeric,p_start date,p_end date) returns numeric
language sql immutable set search_path='' as $$
  select round(p_rent * coalesce(sum(
    (least(p_end,(date_trunc('month',m)+interval '1 month')::date)
      -greatest(p_start,m::date))::numeric
    / ((date_trunc('month',m)+interval '1 month')::date-m::date)
  ),0),2)
  from generate_series(date_trunc('month',p_start)::date,date_trunc('month',p_end-1)::date,'1 month') m
$$;

create function public.rent_billing_agreement_initialize_v1(
  p_stay_id uuid,p_model text,p_fixed_billing_day integer,p_grace_days integer,
  p_proration_method text,p_daily_deadline_policy text,p_daily_deadline_date date,p_effective_date date
) returns jsonb language plpgsql security definer set search_path='' as $$
declare v_s public.tenant_stays%rowtype; v_agreement uuid; v_anchor integer; v_start date;
begin
  select * into v_s from public.tenant_stays where id=p_stay_id for update;
  if not found or not public._rent_owner_authorized(v_s.property_id) then raise exception 'Stay not found or owner access required' using errcode='42501'; end if;
  if exists(select 1 from public.tenant_billing_agreements where stay_id=p_stay_id and status='ACTIVE') then
    return (select to_jsonb(a) from public.tenant_billing_agreements a where stay_id=p_stay_id and status='ACTIVE');
  end if;
  if p_model is null or p_model not in ('DAILY','MONTHLY_JOINING_DATE','MONTHLY_FIXED_DATE') then raise exception 'Invalid billing model'; end if;
  if p_model='DAILY' and v_s.stay_type<> 'DAILY' then raise exception 'DAILY model requires a daily stay'; end if;
  if p_model<> 'DAILY' and v_s.stay_type<> 'MONTHLY' then raise exception 'Monthly model requires a monthly stay'; end if;
  if p_model='MONTHLY_FIXED_DATE' and (p_fixed_billing_day is null or p_fixed_billing_day not between 1 and 31)
    then raise exception 'Invalid fixed billing day'; end if;
  if p_proration_method is null or p_proration_method not in ('STANDARD_30','ACTUAL_CALENDAR')
    then raise exception 'Invalid proration method'; end if;
  if p_effective_date is null or p_effective_date < v_s.joining_date then
    raise exception 'Billing commencement date must be on or after the joining date';
  end if;
  if v_s.planned_checkout is not null and p_effective_date>=v_s.planned_checkout
    then raise exception 'Billing commencement date must precede checkout'; end if;
  v_anchor := case when p_model='MONTHLY_FIXED_DATE' then p_fixed_billing_day else extract(day from v_s.joining_date)::int end;
  v_start := p_effective_date;
  insert into public.tenant_billing_agreements(stay_id,property_id,billing_model,anchor_day,agreed_rent,billing_start_date,
    grace_days,proration_method,deadline_policy,deadline_date,effective_date,terms_snapshot,created_by,updated_by)
  values(p_stay_id,v_s.property_id,p_model,v_anchor,v_s.agreed_rent,v_start,p_grace_days,p_proration_method,
    p_daily_deadline_policy,p_daily_deadline_date,coalesce(p_effective_date,v_s.joining_date),
    jsonb_build_object('baseRent',v_s.base_rent,'agreedRent',v_s.agreed_rent,'discount',v_s.discount),
    auth.uid(),auth.uid()) returning id into v_agreement;
  insert into public.tenant_billing_events(property_id,stay_id,agreement_id,actor_id,event,detail)
  values(v_s.property_id,p_stay_id,v_agreement,auth.uid(),'BILLING_AGREEMENT_INITIALIZED',
    jsonb_build_object('model',p_model,'billingStartDate',v_start));
  return (select to_jsonb(a) from public.tenant_billing_agreements a where id=v_agreement);
end $$;
revoke all on function public.rent_billing_agreement_initialize_v1(uuid,text,integer,integer,text,text,date,date) from public,anon;
grant execute on function public.rent_billing_agreement_initialize_v1(uuid,text,integer,integer,text,text,date,date) to authenticated;

-- Shared helper: compute first invoice period and amount for a monthly agreement.
-- Returns (period_start, period_end, chargeable_days, amount, invoice_type).
create function public._rent_first_invoice_period(
  p_model text, p_anchor integer, p_proration_method text,
  p_effective_date date, p_agreed_rent numeric, p_planned_checkout date
) returns record language plpgsql immutable set search_path='' as $$
declare v_period_start date; v_period_end date; v_natural_end date;
v_days integer; v_amount numeric(12,2); v_full_cycle boolean; v_anchor_date date; r record;
begin
  if p_effective_date is null or p_agreed_rent is null
    or p_proration_method is null or p_proration_method not in ('STANDARD_30','ACTUAL_CALENDAR')
    then raise exception 'Invalid first invoice inputs'; end if;
  if p_planned_checkout is not null and p_effective_date>=p_planned_checkout
    then raise exception 'Billing commencement date must precede checkout'; end if;
  v_period_start:=p_effective_date;
  if p_model='MONTHLY_FIXED_DATE' then
    v_period_end:=public._rent_fixed_first(v_period_start,p_anchor);
    if v_period_end=v_period_start then
      v_period_end:=public._rent_next_anchor(v_period_start,p_anchor);
    end if;
  else
    -- MONTHLY_JOINING_DATE: use the current month's anchor if it is on/after
    -- the commencement date; otherwise use the next month's anchor.
    v_anchor_date:=public._rent_anchor_on_or_after(v_period_start,p_anchor);
    v_period_end:=case
      when v_anchor_date=v_period_start then public._rent_next_anchor(v_period_start,p_anchor)
      else v_anchor_date
    end;
  end if;
  v_natural_end:=v_period_end;
  v_period_end:=least(v_period_end,coalesce(p_planned_checkout,v_period_end));
  v_days:=v_period_end-v_period_start;
  -- Full cycle only when effective date IS the anchor and period is not truncated by checkout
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
  select v_period_start,v_period_end,v_days,v_amount,
    case when v_full_cycle then 'MONTHLY_FULL' else 'MONTHLY_PRORATED' end into r;
  return r;
end $$;
revoke all on function public._rent_first_invoice_period(text,integer,text,date,numeric,date) from public,anon,authenticated;

create function public.rent_billing_agreement_preview_v1(
  p_stay_id uuid,p_model text,p_fixed_billing_day integer,p_proration_method text,p_effective_date date
) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare v_s public.tenant_stays%rowtype; v_period_start date; v_period_end date;
v_days integer; v_amount numeric(12,2); v_anchor integer; v_checkout date; r record;
begin
  select * into v_s from public.tenant_stays where id=p_stay_id;
  if not found or not public._rent_owner_authorized(v_s.property_id) then raise exception 'Stay not found or owner access required' using errcode='42501'; end if;
  if p_effective_date is null or p_effective_date<v_s.joining_date then raise exception 'Invalid billing commencement date'; end if;
  if p_model is null or p_model not in ('DAILY','MONTHLY_JOINING_DATE','MONTHLY_FIXED_DATE') then raise exception 'Invalid billing model'; end if;
  if p_model='DAILY' and v_s.stay_type<>'DAILY' then raise exception 'DAILY model requires a daily stay'; end if;
  if p_model<>'DAILY' and v_s.stay_type<>'MONTHLY' then raise exception 'Monthly model requires a monthly stay'; end if;
  if p_model='MONTHLY_FIXED_DATE' and (p_fixed_billing_day is null or p_fixed_billing_day not between 1 and 31)
    then raise exception 'Invalid fixed billing day'; end if;
  if p_model<>'DAILY' and (p_proration_method is null or p_proration_method not in ('STANDARD_30','ACTUAL_CALENDAR'))
    then raise exception 'Invalid proration method'; end if;
  v_period_start:=p_effective_date;
  if p_model='DAILY' then
    v_period_end:=coalesce(v_s.planned_checkout,v_s.joining_date+v_s.days);
    if p_effective_date>=v_period_end then raise exception 'Billing commencement date must precede the daily checkout'; end if;
    v_days:=v_period_end-v_period_start;
    return jsonb_build_object('periodStart',v_period_start,'periodEnd',v_period_end,'chargeableDays',v_days,
      'amount',v_s.agreed_rent*v_days,'invoiceType','DAILY_STAY','prorationMethod','DAILY');
  end if;
  v_anchor:=case when p_model='MONTHLY_FIXED_DATE' then p_fixed_billing_day
    else extract(day from v_s.joining_date)::int end;
  v_checkout:=v_s.planned_checkout;
  r:=public._rent_first_invoice_period(p_model,v_anchor,p_proration_method,
    v_period_start,v_s.agreed_rent,v_checkout);
  return jsonb_build_object('periodStart',r.f1,'periodEnd',r.f2,'chargeableDays',r.f3,
    'amount',r.f4,'invoiceType',r.f5,'prorationMethod',p_proration_method);
end $$;
revoke all on function public.rent_billing_agreement_preview_v1(uuid,text,integer,text,date) from public,anon;
grant execute on function public.rent_billing_agreement_preview_v1(uuid,text,integer,text,date) to authenticated;

create function public.rent_generate_due_invoices_v1(
  p_property_id uuid, p_through_date date, p_limit integer default 100,
  p_after_stay_id uuid default null, p_after_period_start date default null
) returns jsonb language plpgsql security definer set search_path='' as $$
declare
  v_today date:=timezone('Asia/Kolkata',now())::date;
  v_agreement record; v_period_start date; v_period_end date; v_natural_end date;
  v_days integer; v_amount numeric(12,2); v_invoice_number text; v_count integer:=0;
  v_due date; v_deadline date; v_full_cycle boolean; v_period_count integer;
  v_last_stay_id uuid; v_next_period_start date; v_skipped integer:=0;
  v_has_invoice boolean; v_has_more boolean:=false; r record;
begin
  if auth.role() IS DISTINCT FROM 'service_role' and not public._rent_owner_authorized(p_property_id)
    then raise exception 'Owner access required' using errcode='42501'; end if;
  -- Do not generate invoices for periods beginning after today (IST)
  if p_through_date is null or p_through_date > v_today
    or p_limit is null or p_limit not between 1 and 500
    then raise exception 'Invalid invoice generation date or limit'; end if;
  for v_agreement in
    select a.*,s.stay_type,s.joining_date,s.planned_checkout,s.days as stay_days
    from public.tenant_billing_agreements a
    join public.tenant_stays s on s.id=a.stay_id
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
      -- Cursor-based continuation: skip already-processed agreements
      and (
        p_after_stay_id is null
        or a.stay_id > p_after_stay_id
        or (a.stay_id=p_after_stay_id and p_after_period_start is not null)
      )
    order by a.stay_id
    limit p_limit
    for update of a
  loop
    v_last_stay_id:=v_agreement.stay_id;
    if p_through_date < v_agreement.effective_date then
      v_skipped:=v_skipped+1; continue;
    end if;
    if v_agreement.billing_model='DAILY' then
      -- Daily: one invoice for the entire stay, only if not already issued
      if exists(select 1 from public.tenant_rent_invoices
          where agreement_id=v_agreement.id and lifecycle_status='ISSUED') then
        v_skipped:=v_skipped+1; continue;
      end if;
      if p_through_date < v_agreement.joining_date then
        v_skipped:=v_skipped+1; continue;
      end if;
      v_period_start:=v_agreement.billing_start_date;
      v_period_end:=coalesce(v_agreement.planned_checkout,v_period_start+v_agreement.stay_days);
      v_days:=v_period_end-v_period_start;
      if v_days<=0 then v_skipped:=v_skipped+1; continue; end if;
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
      if found then v_count:=v_count+1;
      else v_skipped:=v_skipped+1; end if;
    else
      -- The cursor is only a continuation hint. Derive the authoritative
      -- chargeable start from issued invoice boundaries after locking the agreement.
      select coalesce(max(i.period_end),v_agreement.effective_date),
        exists(select 1 from public.tenant_rent_invoices i
          where i.agreement_id=v_agreement.id and i.lifecycle_status='ISSUED')
      into v_period_start,v_has_invoice
      from public.tenant_rent_invoices i
      where i.agreement_id=v_agreement.id and i.lifecycle_status='ISSUED';
      v_period_start:=greatest(v_period_start,v_agreement.effective_date);
      -- Skip if already up-to-date through the requested date
      if v_period_start > p_through_date then
        v_skipped:=v_skipped+1; continue;
      end if;
      if not v_has_invoice then
        r:=public._rent_first_invoice_period(
          v_agreement.billing_model,v_agreement.anchor_day,v_agreement.proration_method,
          v_period_start,v_agreement.agreed_rent,v_agreement.planned_checkout);
        v_period_end:=r.f2;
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
        exit when v_count >= p_limit;
        exit when v_period_start > p_through_date;
        exit when v_period_count >= 120;
        exit when v_period_end <= v_period_start;
        exit when v_agreement.planned_checkout is not null
          and v_period_start >= v_agreement.planned_checkout;
        v_natural_end:=v_period_end;
        v_period_end:=least(v_period_end,coalesce(v_agreement.planned_checkout,v_period_end));
        v_days:=v_period_end-v_period_start;
        -- Full cycle: effective date is the anchor itself and period is not truncated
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
        if found then v_count:=v_count+1;
        else v_skipped:=v_skipped+1; end if;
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
          join public.tenant_stays s on s.id=a.stay_id
          where a.property_id=p_property_id and a.status='ACTIVE' and s.status='ACTIVE'
            and a.effective_date<=p_through_date
            and a.stay_id>v_last_stay_id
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
  -- Detect unfinished work after a bounded agreement scan, including a scan
  -- that completed with fewer generated invoices than p_limit.
  if not v_has_more and v_last_stay_id is not null then
    select exists(
      select 1 from public.tenant_billing_agreements a
      join public.tenant_stays s on s.id=a.stay_id
      where a.property_id=p_property_id and a.status='ACTIVE' and s.status='ACTIVE'
        and a.effective_date<=p_through_date
        and a.stay_id>v_last_stay_id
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
end $$;
revoke all on function public.rent_generate_due_invoices_v1(uuid,date,integer,uuid,date) from public,anon;
grant execute on function public.rent_generate_due_invoices_v1(uuid,date,integer,uuid,date) to authenticated,service_role;

create function public.service_rent_generate_due_invoices_v1(
  p_property_id uuid, p_through_date date, p_limit integer,
  p_after_stay_id uuid default null, p_after_period_start date default null
) returns jsonb language plpgsql security definer set search_path='' as $$
begin
  if auth.role() IS DISTINCT FROM 'service_role'
    then raise exception 'Service role required' using errcode='42501'; end if;
  return public.rent_generate_due_invoices_v1(
    p_property_id,p_through_date,p_limit,p_after_stay_id,p_after_period_start);
end $$;
revoke all on function public.service_rent_generate_due_invoices_v1(uuid,date,integer,uuid,date) from public,anon,authenticated;
grant execute on function public.service_rent_generate_due_invoices_v1(uuid,date,integer,uuid,date) to service_role;

create function public.rent_collection_cards_v1(p_property_id uuid,p_period_start date,p_period_end date,p_search text,
  p_status text,p_limit integer,p_offset integer) returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
  if not public._rent_owner_authorized(p_property_id) then raise exception 'Owner access required' using errcode='42501'; end if;
  return (select jsonb_build_object('items',coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb),'total',
    (select count(*) from public.tenant_stays s where s.property_id=p_property_id and s.status='ACTIVE'))
  from (
    select s.id stay_id,o.full_name tenant_name,o.mobile,o.property_id,s.joining_date,s.planned_checkout,s.stay_type,
      s.agreed_rent,a.billing_model,a.id agreement_id,
      i.id invoice_id,i.invoice_number,i.period_start,i.period_end,i.invoice_amount,i.original_due_date,i.final_payment_deadline,
      0::numeric paid_amount,i.invoice_amount outstanding
    from public.tenant_stays s
    join public.tenant_onboardings o on o.id=s.onboarding_id
    left join public.tenant_billing_agreements a on a.stay_id=s.id and a.status='ACTIVE'
    left join lateral (select * from public.tenant_rent_invoices where stay_id=s.id and lifecycle_status='ISSUED'
      and period_start>=p_period_start and period_end<=p_period_end order by period_start desc limit 1) i on true
    where s.property_id=p_property_id and s.status='ACTIVE'
      and (p_search is null or o.full_name ilike '%'||p_search||'%' or o.mobile ilike '%'||p_search||'%')
    order by o.full_name limit greatest(1,least(p_limit,100)) offset greatest(p_offset,0)
  ) x);
end $$;
revoke all on function public.rent_collection_cards_v1(uuid,date,date,text,text,integer,integer) from public,anon;
grant execute on function public.rent_collection_cards_v1(uuid,date,date,text,text,integer,integer) to authenticated;
