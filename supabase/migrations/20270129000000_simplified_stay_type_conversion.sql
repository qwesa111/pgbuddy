begin;
set local lock_timeout = '10s';
set local statement_timeout = '120s';
select pg_advisory_xact_lock(610056, 62);

do $preflight$
begin
  if to_regclass('public.tenant_stay_conversion_events') is not null then
    raise exception 'Legacy stay-conversion event table detected; reconcile it before installing the simplified contract';
  end if;
  if exists (
    select 1
    from pg_constraint c
    where c.conrelid = 'public.tenant_billing_agreements'::regclass
      and c.contype = 'u'
      and pg_get_constraintdef(c.oid) = 'UNIQUE (stay_id)'
  ) is false then
    raise exception 'The existing UNIQUE(stay_id) billing-agreement constraint is required';
  end if;
end
$preflight$;

alter table public.tenant_stays
  add column if not exists stay_type_effective_date date;
alter table public.tenant_billing_agreements
  add column if not exists collection_day smallint
  check (collection_day between 1 and 31);

do $duration_constraint$
declare
  c record;
  removed integer := 0;
begin
  for c in
    select conname
    from pg_constraint
    where conrelid = 'public.tenant_stays'::regclass
      and contype = 'c'
      and pg_get_constraintdef(oid) like '%planned_checkout%'
      and pg_get_constraintdef(oid) like '%joining_date%'
      and pg_get_constraintdef(oid) like '%days%'
  loop
    execute format('alter table public.tenant_stays drop constraint %I', c.conname);
    removed := removed + 1;
  end loop;
  if removed <> 1 then
    raise exception 'Expected exactly one original stay-duration constraint; reconcile the schema first';
  end if;
end
$duration_constraint$;

alter table public.tenant_stays
  add constraint tenant_stay_segment_duration check (
    (stay_type_effective_date is null or stay_type_effective_date >= joining_date)
    and (
      (stay_type = 'MONTHLY' and days is null and planned_checkout is null)
      or (
        stay_type = 'DAILY'
        and days between 1 and 3650
        and planned_checkout is not null
        and planned_checkout = coalesce(stay_type_effective_date, joining_date) + days
      )
    )
  );

create table public.tenant_stay_conversion_requests (
  id uuid primary key default gen_random_uuid(),
  stay_id uuid not null,
  property_id uuid not null,
  tenant_user_id uuid not null references public.profiles(id),
  source_stay_type text not null check (source_stay_type in ('DAILY', 'MONTHLY')),
  target_stay_type text not null check (target_stay_type in ('DAILY', 'MONTHLY')),
  source_agreement_id uuid not null references public.tenant_billing_agreements(id),
  effective_date date not null,
  request_version integer not null check (request_version > 0),
  status text not null default 'PENDING_TENANT'
    check (status in ('PENDING_TENANT', 'ACCEPTED', 'REJECTED', 'CANCELLED',
                      'SUPERSEDED', 'EXECUTED', 'BLOCKED')),
  tenant_approval_status text not null default 'PENDING'
    check (tenant_approval_status in ('PENDING', 'ACCEPTED', 'REJECTED')),
  old_stay_type text not null check (old_stay_type in ('DAILY', 'MONTHLY')),
  new_stay_type text not null check (new_stay_type in ('DAILY', 'MONTHLY')),
  old_base_rent numeric(12,2) not null check (old_base_rent >= 0),
  old_agreed_rent numeric(12,2) not null check (old_agreed_rent >= 0),
  old_discount numeric(12,2) not null check (old_discount >= 0),
  new_base_rent numeric(12,2) not null check (new_base_rent >= 0),
  new_agreed_rent numeric(12,2) not null check (new_agreed_rent >= 0),
  new_discount numeric(12,2) not null check (new_discount >= 0),
  old_billing_terms jsonb not null,
  new_billing_terms jsonb not null,
  collection_date date not null,
  collection_day smallint check (collection_day between 1 and 31),
  daily_stay_duration integer check (daily_stay_duration between 1 and 3650),
  planned_checkout date,
  grace_days smallint not null check (grace_days between 0 and 31),
  financial_preview jsonb not null,
  settlement_details jsonb not null,
  owner_notes text not null check (char_length(btrim(owner_notes)) between 1 and 2000),
  source_terms_snapshot jsonb not null,
  proposed_terms_snapshot jsonb not null,
  tenant_consented_by uuid references public.profiles(id),
  tenant_consented_at timestamptz,
  consent_version integer,
  reviewed_by uuid references public.profiles(id),
  reviewed_at timestamptz,
  requested_at timestamptz not null default now(),
  accepted_at timestamptz,
  executed_at timestamptz,
  conversion_history jsonb not null default '[]'::jsonb
    check (jsonb_typeof(conversion_history) = 'array'),
  execution_details jsonb not null default '{}'::jsonb,
  idempotency_key text not null
    check (char_length(btrim(idempotency_key)) between 8 and 100),
  created_by uuid not null references public.profiles(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  foreign key (stay_id, property_id)
    references public.tenant_stays(id, property_id),
  unique (stay_id, request_version),
  unique (stay_id, idempotency_key),
  check (source_stay_type <> target_stay_type),
  check (old_stay_type = source_stay_type and new_stay_type = target_stay_type),
  check (new_agreed_rent <= new_base_rent),
  check (
    (status in ('ACCEPTED', 'EXECUTED', 'BLOCKED')
      and tenant_approval_status = 'ACCEPTED'
      and tenant_consented_by = tenant_user_id
      and tenant_consented_at is not null
      and consent_version = request_version)
    or status not in ('ACCEPTED', 'EXECUTED')
  )
);

create index tenant_stay_conversion_tenant_page
  on public.tenant_stay_conversion_requests (tenant_user_id, requested_at desc, id);
create index tenant_stay_conversion_property_page
  on public.tenant_stay_conversion_requests (property_id, requested_at desc, id);
create index tenant_stay_conversion_due
  on public.tenant_stay_conversion_requests (effective_date, id)
  where status = 'ACCEPTED';
create unique index tenant_conversion_one_open_stay
  on public.tenant_stay_conversion_requests (stay_id)
  where status in ('PENDING_TENANT', 'ACCEPTED');

alter table public.tenant_stay_conversion_requests enable row level security;
revoke all on public.tenant_stay_conversion_requests from public, anon, authenticated;

create or replace function public._stay_conversion_actor_v1(p_role text)
returns boolean
language sql stable security definer
set search_path = pg_catalog, public, auth
as $$
  select auth.uid() is not null and exists (
    select 1
    from public.profiles p
    join public.user_roles r on r.user_id = p.id
    where p.id = auth.uid()
      and p.account_status = 'ACTIVE'
      and p.registration_status = 'COMPLETED'
      and r.role = p_role
  )
$$;
revoke all on function public._stay_conversion_actor_v1(text)
  from public, anon, authenticated;

create or replace function public._stay_conversion_notify_v1(
  p_user_id uuid, p_role text, p_request_id uuid, p_event text,
  p_body text, p_route text
) returns void
language plpgsql security definer
set search_path = pg_catalog, public
as $$
begin
  insert into public.app_notifications (
    user_id, target_role, title, body, route, category, reference_type, reference_id
  ) values (
    p_user_id, p_role, 'Stay Type Change Request', p_body, p_route, 'RENT',
    'stay_type_conversion_' || p_event, p_request_id
  )
  on conflict (user_id, target_role, title, reference_type, reference_id)
    where reference_type is not null and reference_id is not null
    do nothing;
end
$$;
revoke all on function public._stay_conversion_notify_v1(uuid,text,uuid,text,text,text)
  from public, anon, authenticated;

create or replace function public._conversion_conflicts_v1(p_stay uuid)
returns void
language plpgsql stable security definer
set search_path = pg_catalog, public
as $$
begin
  if exists (
    select 1 from public.tenant_transfer_requests
    where stay_id = p_stay and status in ('PENDING_TENANT', 'ACCEPTED', 'BLOCKED')
  ) then
    raise exception 'Cancel the open accommodation transfer before changing stay type';
  end if;
  if exists (
    select 1 from public.tenant_checkout_requests
    where stay_id = p_stay and status in ('PENDING', 'DISPUTED')
  ) then
    raise exception 'Resolve the open checkout request before changing stay type';
  end if;
end
$$;
revoke all on function public._conversion_conflicts_v1(uuid)
  from public, anon, authenticated;

create or replace function public._conversion_settlement_v1(
  p_stay uuid, p_agreement uuid, p_date date
) returns jsonb
language plpgsql stable security definer
set search_path = pg_catalog, public
as $$
declare
  a public.tenant_billing_agreements%rowtype;
  i public.tenant_rent_invoices%rowtype;
  plan jsonb := '[]'::jsonb;
  fingerprint jsonb := '[]'::jsonb;
  segments jsonb;
  seg jsonb;
  cursor_date date;
  seg_start date;
  seg_end date;
  rate numeric;
  total numeric;
  amount numeric;
  allocated numeric;
  outstanding numeric := 0;
  reduction numeric := 0;
  received numeric;
  active_allocations numeric;
  previous_end date;
  today date := timezone('Asia/Kolkata', now())::date;
begin
  select * into strict a
  from public.tenant_billing_agreements
  where id = p_agreement and stay_id = p_stay and status = 'ACTIVE';
  if p_date < a.effective_date then
    raise exception 'Effective date precedes the active billing agreement';
  end if;
  perform public._conversion_conflicts_v1(p_stay);

  select max(period_end) into previous_end
  from public.tenant_rent_invoices
  where agreement_id = a.id and lifecycle_status = 'ISSUED' and period_end <= p_date;
  if p_date <= today
    and not exists (
      select 1 from public.tenant_rent_invoices
      where agreement_id = a.id and lifecycle_status = 'ISSUED'
        and period_start <= p_date and period_end > p_date
    )
    and coalesce(previous_end, a.effective_date) <> p_date then
    raise exception 'Billing coverage does not reach the effective date. Generate missing periods before conversion';
  end if;

  if exists (
    select 1
    from public.tenant_rent_invoices x
    join public.tenant_rent_invoices y
      on x.stay_id = y.stay_id and x.id < y.id
     and x.period_start < y.period_end and y.period_start < x.period_end
    where x.stay_id = p_stay and x.lifecycle_status = 'ISSUED'
      and y.lifecycle_status = 'ISSUED'
      and x.period_end > p_date and y.period_end > p_date
  ) then
    raise exception 'Overlapping issued invoices require review before conversion';
  end if;

  for i in
    select * from public.tenant_rent_invoices
    where stay_id = p_stay and lifecycle_status = 'ISSUED'
    order by period_start, id
  loop
    select coalesce(sum(x.amount), 0) into allocated
    from public.tenant_payment_allocations x
    join public.tenant_rent_payments p
      on p.id = x.payment_id and p.reversed_at is null
    where x.invoice_id = i.id;
    outstanding := outstanding + greatest(0, i.invoice_amount - allocated);
    if i.period_end <= p_date then
      fingerprint := fingerprint || jsonb_build_array(jsonb_build_object(
        'invoiceId', i.id, 'invoiceNumber', i.invoice_number,
        'agreementId', i.agreement_id, 'billingModel', i.billing_model,
        'invoiceType', i.invoice_type, 'periodStart', i.period_start,
        'periodEnd', i.period_end, 'chargeableDays', i.chargeable_days,
        'previousAmount', i.invoice_amount, 'revisedAmount', i.invoice_amount,
        'discountSnapshot', i.discount_snapshot, 'agreedRent', i.agreed_rent,
        'originalDueDate', i.original_due_date,
        'finalPaymentDeadline', i.final_payment_deadline,
        'snapshot', i.calculation_snapshot, 'rate', i.agreed_rent
      ));
      continue;
    end if;
    if i.agreement_id <> a.id then
      raise exception 'A different agreement has future issued charges; review billing first';
    end if;

    amount := 0;
    segments := '[]'::jsonb;
    if i.period_start < p_date then
      if i.billing_model = 'DAILY' then
        segments := i.calculation_snapshot -> 'rateSegments';
        if segments is null then
          segments := jsonb_build_array(jsonb_build_object(
            'startDate', i.period_start, 'endDate', i.period_end, 'dailyRate', i.agreed_rent
          ));
        end if;
        if jsonb_typeof(segments) <> 'array' or jsonb_array_length(segments) = 0 then
          raise exception 'Daily invoice rate history is invalid';
        end if;
        cursor_date := i.period_start;
        total := 0;
        for seg in select value from jsonb_array_elements(segments)
        loop
          seg_start := (seg ->> 'startDate')::date;
          seg_end := (seg ->> 'endDate')::date;
          rate := (seg ->> 'dailyRate')::numeric;
          if seg_start is distinct from cursor_date or seg_end is null
            or seg_end <= seg_start or seg_end > i.period_end
            or rate is null or rate < 0
            or rate::text in ('NaN', 'Infinity', '-Infinity') then
            raise exception 'Daily rate history contains invalid rates, gaps or overlaps';
          end if;
          total := total + (seg_end - seg_start) * rate;
          amount := amount + greatest(0, least(seg_end, p_date) - seg_start) * rate;
          cursor_date := seg_end;
        end loop;
        if cursor_date <> i.period_end or round(total, 2) <> i.invoice_amount then
          raise exception 'Daily invoice does not match its recorded rate history';
        end if;
        select coalesce(jsonb_agg(jsonb_build_object(
          'startDate', value ->> 'startDate',
          'endDate', least((value ->> 'endDate')::date, p_date),
          'dailyRate', value -> 'dailyRate'
        ) order by ord), '[]'::jsonb)
        into segments
        from jsonb_array_elements(segments) with ordinality x(value, ord)
        where (value ->> 'startDate')::date < p_date;
      elsif a.proration_method = 'STANDARD_30' then
        amount := round(i.agreed_rent * (p_date - i.period_start) / 30, 2);
      elsif a.proration_method = 'ACTUAL_CALENDAR' then
        amount := public._rent_actual_proration(i.agreed_rent, i.period_start, p_date);
      else
        raise exception 'Unsupported proration policy';
      end if;
    end if;
    amount := round(amount, 2);
    if amount > i.invoice_amount then
      raise exception 'Prorated settlement exceeds the issued charge; financial review is required';
    end if;
    if allocated > amount then
      raise exception 'Invoice % has % allocated but the revised charge is %. Conversion is blocked; payments will not be changed',
        i.invoice_number, allocated, amount;
    end if;

    reduction := reduction + i.invoice_amount - amount;
    fingerprint := fingerprint || jsonb_build_array(jsonb_build_object(
      'invoiceId', i.id, 'invoiceNumber', i.invoice_number,
      'agreementId', i.agreement_id, 'billingModel', i.billing_model,
      'invoiceType', i.invoice_type, 'periodStart', i.period_start,
      'periodEnd', i.period_end, 'chargeableDays', i.chargeable_days,
      'previousAmount', i.invoice_amount, 'revisedAmount', amount,
      'discountSnapshot', i.discount_snapshot, 'agreedRent', i.agreed_rent,
      'originalDueDate', i.original_due_date,
      'finalPaymentDeadline', i.final_payment_deadline,
      'snapshot', i.calculation_snapshot, 'rate', i.agreed_rent
    ));
    plan := plan || jsonb_build_array(jsonb_build_object(
      'invoiceId', i.id, 'invoiceNumber', i.invoice_number,
      'periodStart', i.period_start, 'periodEnd', i.period_end,
      'previousAmount', i.invoice_amount,
      'chargeableDays', greatest(0, p_date - i.period_start),
      'revisedAmount', amount, 'activeAllocations', allocated,
      'rateSegments', segments, 'void', i.period_start >= p_date
    ));
  end loop;

  select coalesce(sum(p.amount), 0) into received
  from public.tenant_rent_payments p
  where p.stay_id = p_stay and p.reversed_at is null;
  select coalesce(sum(x.amount), 0) into active_allocations
  from public.tenant_payment_allocations x
  join public.tenant_rent_payments p
    on p.id = x.payment_id and p.reversed_at is null
  where p.stay_id = p_stay;
  return jsonb_build_object(
    'invoices', plan, 'fingerprint', fingerprint,
    'actualPayments', received, 'activeAllocations', active_allocations,
    'availableCredit', received - active_allocations,
    'outstandingBefore', outstanding,
    'outstandingAfterSettlement', outstanding - reduction,
    'reduction', reduction
  );
end
$$;
revoke all on function public._conversion_settlement_v1(uuid,uuid,date)
  from public, anon, authenticated;

create or replace function public._conversion_fingerprint_matches_v1(
  p_expected jsonb, p_actual jsonb
) returns boolean
language plpgsql immutable
set search_path = pg_catalog
as $$
begin
  return p_expected is not null
    and p_actual is not null
    and jsonb_typeof(p_expected) = 'array'
    and jsonb_typeof(p_actual) = 'array'
    and p_expected is not distinct from p_actual;
end
$$;
revoke all on function public._conversion_fingerprint_matches_v1(jsonb,jsonb)
  from public, anon, authenticated;

create or replace function public._stay_conversion_preview_v2(
  p_stay_id uuid, p_effective_date date, p_daily_stay_days integer,
  p_target_discount numeric, p_daily_deadline_policy text,
  p_daily_deadline_date date, p_owner_notes text, p_grace_days integer,
  p_collection_day integer
) returns jsonb
language plpgsql stable security definer
set search_path = pg_catalog, public, auth
as $$
declare
  s public.tenant_stays%rowtype;
  a public.tenant_billing_agreements%rowtype;
  prop public.properties%rowtype;
  settings public.property_billing_settings%rowtype;
  bed_id uuid;
  room_id uuid;
  room_label text;
  bed_label text;
  target_type text;
  target_base numeric(12,2);
  discount numeric(12,2);
  target_rent numeric(12,2);
  daily_days integer;
  checkout date;
  effective date;
  today date := timezone('Asia/Kolkata', now())::date;
  model text;
  anchor integer;
  grace integer;
  proration text;
  deadline_policy text;
  deadline_date date;
  due_date date;
  new_amount numeric(12,2);
  current_invoice jsonb;
  outstanding numeric(12,2);
  current_paid numeric(12,2);
  current_amount numeric(12,2);
  settlement jsonb;
  period record;
  source_terms jsonb;
  proposed_terms jsonb;
  collection integer;
  pricing_source text;
begin
  if auth.uid() is null or public._stay_conversion_actor_v1('OWNER') is distinct from true then
    raise exception 'Active property owner access is required' using errcode = '42501';
  end if;
  select * into s from public.tenant_stays
  where id = p_stay_id and status = 'ACTIVE';
  if not found or s.user_id is null
    or not public._rent_owner_authorized(s.property_id) then
    raise exception 'Active, associated tenant stay not found or owner access required' using errcode = '42501';
  end if;
  select * into a from public.tenant_billing_agreements
  where stay_id = s.id and property_id = s.property_id and status = 'ACTIVE';
  if not found then
    raise exception 'An active billing agreement is required for conversion';
  end if;
  if (s.stay_type = 'DAILY' and a.billing_model <> 'DAILY')
    or (s.stay_type = 'MONTHLY' and a.billing_model = 'DAILY') then
    raise exception 'Stay type and active billing agreement do not match';
  end if;

  target_type := case when s.stay_type = 'DAILY' then 'MONTHLY' else 'DAILY' end;
  select * into prop from public.properties where id = s.property_id;
  select * into settings from public.property_billing_settings where property_id = s.property_id;
  if (select count(*) from public.tenant_bed_assignments
      where stay_id = s.id and property_id = s.property_id and ended_at is null) <> 1 then
    raise exception 'Exactly one active bed assignment is required';
  end if;
  select x.bed_id into bed_id
  from public.tenant_bed_assignments x
  where x.stay_id = s.id and x.property_id = s.property_id and x.ended_at is null;
  select r.id, p.room_number, p.label
    into room_id, room_label, bed_label
  from public._property_bed_pricing p
  join public.property_rooms r on r.id = p.room_id and r.property_id = p.property_id
  where p.id = bed_id and p.property_id = s.property_id and p.effective_status = 'OCCUPIED';
  if not found then raise exception 'The assigned bed pricing is unavailable'; end if;
  if target_type = 'DAILY' then
    select effective_daily_rent, daily_source into target_base, pricing_source
    from public._property_bed_pricing where id = bed_id and property_id = s.property_id;
  else
    select effective_monthly_rent, monthly_source into target_base, pricing_source
    from public._property_bed_pricing where id = bed_id and property_id = s.property_id;
  end if;
  if target_base is null or target_base < 0 then
    raise exception 'Configured % rent is unavailable for the assigned bed', lower(target_type);
  end if;

  effective := coalesce(p_effective_date, today);
  if effective < today or effective < s.joining_date or effective < a.effective_date then
    raise exception 'Effective date cannot precede today or the active stay segment';
  end if;
  if s.stay_type = 'DAILY'
    and (s.planned_checkout is null or effective > s.planned_checkout) then
    raise exception 'Conversion must start on or before the existing planned checkout';
  end if;
  perform public._conversion_conflicts_v1(s.id);
  settlement := public._conversion_settlement_v1(s.id, a.id, effective);

  daily_days := case when target_type = 'DAILY' then p_daily_stay_days else null end;
  if target_type = 'DAILY' and (daily_days is null or daily_days not between 1 and 3650) then
    raise exception 'Daily stay duration must be between 1 and 3650 days';
  end if;
  discount := coalesce(p_target_discount, 0);
  if discount::text in ('NaN', 'Infinity', '-Infinity')
    or discount <> round(discount, 2) or discount < 0 or discount > target_base then
    raise exception 'Discount must be a finite amount between zero and the configured rent';
  end if;
  target_base := round(target_base, 2);
  target_rent := round(target_base - discount, 2);
  checkout := case when target_type = 'DAILY' then effective + daily_days else null end;
  grace := coalesce(p_grace_days, settings.grace_days, a.grace_days, 5);
  collection := coalesce(p_collection_day, settings.fixed_billing_day, extract(day from effective)::integer);
  if grace not between 0 and 31 or collection not between 1 and 31 then
    raise exception 'Grace days must be 0–31 and collection day 1–31';
  end if;
  proration := coalesce(settings.proration_method, a.proration_method, 'ACTUAL_CALENDAR');
  model := case
    when coalesce(settings.monthly_model,
      case when a.billing_model = 'MONTHLY_FIXED_DATE' then 'FIXED_DATE' else 'JOINING_DATE' end) = 'FIXED_DATE'
      then 'MONTHLY_FIXED_DATE' else 'MONTHLY_JOINING_DATE'
  end;
  anchor := case when model = 'MONTHLY_FIXED_DATE'
    then coalesce(settings.fixed_billing_day, a.anchor_day, extract(day from effective)::integer)
    else extract(day from effective)::integer end;
  deadline_policy := coalesce(p_daily_deadline_policy, settings.daily_deadline_policy,
    a.deadline_policy, 'JOINING_DATE');
  deadline_date := coalesce(p_daily_deadline_date, settings.daily_deadline_date, a.deadline_date);
  if target_type = 'DAILY' then
    if deadline_policy not in ('JOINING_DATE', 'CHECKOUT_DATE', 'CUSTOM_DATE') then
      raise exception 'A valid daily payment deadline policy is required';
    end if;
    if deadline_policy = 'CUSTOM_DATE'
      and (deadline_date is null or deadline_date < effective or deadline_date > checkout) then
      raise exception 'A valid daily rent collection date is required';
    end if;
  else
    deadline_policy := coalesce(settings.daily_deadline_policy, a.deadline_policy, 'JOINING_DATE');
    deadline_date := coalesce(settings.daily_deadline_date, a.deadline_date);
  end if;

  select coalesce(sum(greatest(0, i.invoice_amount - coalesce(paid.amount, 0))), 0)
    into outstanding
  from public.tenant_rent_invoices i
  left join lateral (
    select sum(pa.amount) amount
    from public.tenant_payment_allocations pa
    join public.tenant_rent_payments rp
      on rp.id = pa.payment_id and rp.reversed_at is null
    where pa.invoice_id = i.id
  ) paid on true
  where i.stay_id = s.id and i.lifecycle_status = 'ISSUED';

  select coalesce(sum(pa.amount) filter (where rp.id is not null), 0),
         coalesce(max(i.invoice_amount), 0)
    into current_paid, current_amount
  from public.tenant_rent_invoices i
  left join public.tenant_payment_allocations pa on pa.invoice_id = i.id
  left join public.tenant_rent_payments rp
    on rp.id = pa.payment_id and rp.reversed_at is null
  where i.agreement_id = a.id and i.lifecycle_status = 'ISSUED'
    and i.period_start <= today and i.period_end > today;
  select jsonb_build_object(
    'periodStart', i.period_start, 'periodEnd', i.period_end,
    'invoiceAmount', i.invoice_amount, 'amountPaid', current_paid,
    'outstandingAmount', greatest(0, i.invoice_amount - current_paid),
    'originalDueDate', i.original_due_date,
    'finalPaymentDeadline', i.final_payment_deadline
  ) into current_invoice
  from public.tenant_rent_invoices i
  where i.agreement_id = a.id and i.lifecycle_status = 'ISSUED'
    and i.period_start <= today and i.period_end > today
  order by i.period_start desc limit 1;

  source_terms := jsonb_build_object(
    'stayType', s.stay_type, 'joiningDate', s.joining_date,
    'stayTypeEffectiveDate', s.stay_type_effective_date,
    'days', s.days, 'plannedCheckout', s.planned_checkout,
    'billingModel', a.billing_model, 'billingStartDate', a.billing_start_date,
    'effectiveDate', a.effective_date, 'anchorDay', a.anchor_day,
    'agreedRent', a.agreed_rent, 'baseRent', s.base_rent, 'discount', s.discount,
    'graceDays', a.grace_days, 'prorationMethod', a.proration_method,
    'deadlinePolicy', a.deadline_policy, 'deadlineDate', a.deadline_date,
    'collectionDay', a.collection_day, 'securityDeposit', s.security_deposit,
    'outstandingBalance', outstanding, 'currentBillingPeriod', current_invoice,
    'room', room_label, 'roomId', room_id, 'bed', bed_label, 'bedId', bed_id,
    'sourceAgreementId', a.id
  );

  if target_type = 'DAILY' then
    due_date := case deadline_policy
      when 'JOINING_DATE' then effective
      when 'CHECKOUT_DATE' then checkout
      else deadline_date
    end;
    new_amount := round(target_rent * daily_days, 2);
    proposed_terms := jsonb_build_object(
      'stayType', 'DAILY', 'billingModel', 'DAILY', 'effectiveDate', effective,
      'dailyDurationDays', daily_days, 'plannedCheckout', checkout,
      'baseRent', target_base, 'discount', discount, 'agreedRent', target_rent,
      'dailyTotal', new_amount, 'deadlinePolicy', deadline_policy,
      'deadlineDate', deadline_date, 'graceDays', grace,
      'finalPaymentDeadline', due_date + grace,
      'securityDeposit', s.security_deposit, 'dailyPricingSource', pricing_source,
      'room', room_label, 'bed', bed_label,
      'ownerNotes', nullif(btrim(p_owner_notes), '')
    );
  else
    period := public._rent_first_invoice_period(
      model, anchor, proration, effective, target_rent, null
    );
    due_date := public._rent_anchor_on_or_after(effective, collection);
    new_amount := period.amount;
    proposed_terms := jsonb_build_object(
      'stayType', 'MONTHLY', 'billingModel', model,
      'effectiveDate', effective, 'billingStartDate', effective, 'anchorDay', anchor,
      'baseRent', target_base, 'discount', discount, 'agreedRent', target_rent,
      'monthlyBillingPeriod', jsonb_build_object(
        'periodStart', period.period_start, 'periodEnd', period.period_end,
        'chargeableDays', period.chargeable_days, 'amount', period.amount,
        'invoiceType', period.invoice_type
      ),
      'graceDays', grace, 'prorationMethod', proration,
      'collectionDay', collection, 'originalDueDate', due_date,
      'finalPaymentDeadline', due_date + grace,
      'nextMonthlyBillingDate', period.period_end,
      'securityDeposit', s.security_deposit, 'monthlyPricingSource', pricing_source,
      'room', room_label, 'bed', bed_label,
      'ownerNotes', nullif(btrim(p_owner_notes), '')
    );
  end if;
  proposed_terms := proposed_terms || jsonb_build_object(
    'contractVersion', '3',
    'collectionDay', case when target_type = 'MONTHLY' then collection else null end,
    'originalDueDate', due_date, 'finalPaymentDeadline', due_date + grace,
    'newInvoiceAmount', new_amount, 'settlement', settlement,
    'expectedOutstanding',
      (settlement ->> 'outstandingAfterSettlement')::numeric + new_amount,
    'estimated', effective > today
  );

  return jsonb_build_object(
    'stayId', s.id, 'propertyId', s.property_id, 'tenantUserId', s.user_id,
    'propertyName', prop.property_name,
    'tenantName', (select full_name from public.tenant_onboardings where id = s.onboarding_id),
    'sourceStayType', s.stay_type, 'targetStayType', target_type,
    'currentStay', source_terms, 'proposedStay', proposed_terms,
    'effectiveDate', effective, 'suggestedEffectiveDate', today, 'requestable', true
  );
end
$$;

create or replace function public.owner_preview_stay_conversion_v2(
  p_stay_id uuid, p_effective_date date default null,
  p_daily_stay_days integer default 1, p_target_discount numeric default 0,
  p_daily_deadline_policy text default null, p_daily_deadline_date date default null,
  p_owner_notes text default null, p_grace_days integer default null,
  p_collection_day integer default null
) returns jsonb
language sql stable security definer
set search_path = pg_catalog, public
as $$
  select public._stay_conversion_preview_v2(
    p_stay_id, p_effective_date, p_daily_stay_days, p_target_discount,
    p_daily_deadline_policy, p_daily_deadline_date, p_owner_notes,
    p_grace_days, p_collection_day
  )
$$;
revoke all on function public._stay_conversion_preview_v2(uuid,date,integer,numeric,text,date,text,integer,integer)
  from public, anon, authenticated;
revoke all on function public.owner_preview_stay_conversion_v2(uuid,date,integer,numeric,text,date,text,integer,integer)
  from public, anon;
grant execute on function public.owner_preview_stay_conversion_v2(uuid,date,integer,numeric,text,date,text,integer,integer)
  to authenticated;

create or replace function public._conversion_validate_proposal_v1(p_id uuid)
returns void
language plpgsql stable security definer
set search_path = pg_catalog, public
as $$
declare
  r public.tenant_stay_conversion_requests%rowtype;
  s public.tenant_stays%rowtype;
  a public.tenant_billing_agreements%rowtype;
  price numeric;
  current_settlement jsonb;
begin
  select * into strict r from public.tenant_stay_conversion_requests where id = p_id;
  perform public._conversion_conflicts_v1(r.stay_id);
  if not exists (
    select 1
    from public.properties p
    join public.profiles u on u.id = p.owner_id
    join public.user_roles ur on ur.user_id = u.id and ur.role = 'OWNER'
    where p.id = r.property_id and p.owner_id = r.created_by
      and p.deleted_at is null and p.approval_status = 'APPROVED'
      and u.account_status = 'ACTIVE' and u.registration_status = 'COMPLETED'
  ) then
    raise exception 'The proposing owner is no longer authorized';
  end if;
  select * into strict s from public.tenant_stays where id = r.stay_id;
  select * into strict a from public.tenant_billing_agreements
  where id = r.source_agreement_id and stay_id = r.stay_id and status = 'ACTIVE';
  select case when r.target_stay_type = 'DAILY'
    then p.effective_daily_rent else p.effective_monthly_rent end
  into price
  from public._property_bed_pricing p
  where p.id = (r.source_terms_snapshot ->> 'bedId')::uuid
    and p.property_id = r.property_id and p.effective_status = 'OCCUPIED';
  if price is distinct from r.new_base_rent then
    raise exception 'Configured accommodation pricing changed. Fresh tenant approval is required';
  end if;
  if s.user_id is distinct from r.tenant_user_id
    or s.stay_type is distinct from r.source_stay_type
    or s.joining_date is distinct from (r.source_terms_snapshot ->> 'joiningDate')::date
    or s.stay_type_effective_date is distinct from
      nullif(r.source_terms_snapshot ->> 'stayTypeEffectiveDate', '')::date
    or s.days is distinct from nullif(r.source_terms_snapshot ->> 'days', '')::integer
    or s.planned_checkout is distinct from
      nullif(r.source_terms_snapshot ->> 'plannedCheckout', '')::date
    or s.base_rent is distinct from r.old_base_rent
    or s.agreed_rent is distinct from r.old_agreed_rent
    or s.security_deposit is distinct from
      nullif(r.source_terms_snapshot ->> 'securityDeposit', '')::numeric
    or a.billing_model is distinct from r.source_terms_snapshot ->> 'billingModel'
    or a.agreed_rent is distinct from r.old_agreed_rent
    or a.billing_start_date is distinct from
      (r.source_terms_snapshot ->> 'billingStartDate')::date
    or a.effective_date is distinct from (r.source_terms_snapshot ->> 'effectiveDate')::date
    or a.anchor_day is distinct from nullif(r.source_terms_snapshot ->> 'anchorDay', '')::smallint
    or a.grace_days is distinct from (r.source_terms_snapshot ->> 'graceDays')::smallint
    or a.proration_method is distinct from r.source_terms_snapshot ->> 'prorationMethod'
    or a.deadline_policy is distinct from r.source_terms_snapshot ->> 'deadlinePolicy'
    or a.deadline_date is distinct from
      nullif(r.source_terms_snapshot ->> 'deadlineDate', '')::date
    or a.collection_day is distinct from
      nullif(r.source_terms_snapshot ->> 'collectionDay', '')::smallint
    or not exists (
      select 1 from public.tenant_bed_assignments ba
      where ba.stay_id = r.stay_id and ba.property_id = r.property_id
        and ba.ended_at is null
        and ba.bed_id = (r.source_terms_snapshot ->> 'bedId')::uuid
    ) then
    raise exception 'The source stay or billing terms changed. Fresh tenant approval is required';
  end if;

  current_settlement := public._conversion_settlement_v1(
    r.stay_id, r.source_agreement_id, r.effective_date
  );
  if not public._conversion_fingerprint_matches_v1(
    r.settlement_details -> 'fingerprint',
    current_settlement -> 'fingerprint'
  ) then
    raise exception 'Existing invoice financial terms changed. Fresh tenant approval is required';
  end if;
end
$$;
revoke all on function public._conversion_validate_proposal_v1(uuid)
  from public, anon, authenticated;

create or replace function public._conversion_terms_immutable_v1()
returns trigger
language plpgsql
set search_path = pg_catalog, public
as $$
begin
  if row(
    new.stay_id, new.property_id, new.tenant_user_id, new.source_stay_type,
    new.target_stay_type, new.source_agreement_id, new.effective_date,
    new.request_version, new.old_base_rent, new.old_agreed_rent, new.old_discount,
    new.new_base_rent, new.new_agreed_rent, new.new_discount,
    new.old_billing_terms, new.new_billing_terms, new.collection_date,
    new.collection_day, new.daily_stay_duration, new.planned_checkout,
    new.grace_days, new.financial_preview, new.settlement_details,
    new.owner_notes, new.source_terms_snapshot, new.proposed_terms_snapshot,
    new.created_by, new.idempotency_key
  ) is distinct from row(
    old.stay_id, old.property_id, old.tenant_user_id, old.source_stay_type,
    old.target_stay_type, old.source_agreement_id, old.effective_date,
    old.request_version, old.old_base_rent, old.old_agreed_rent, old.old_discount,
    old.new_base_rent, old.new_agreed_rent, old.new_discount,
    old.old_billing_terms, old.new_billing_terms, old.collection_date,
    old.collection_day, old.daily_stay_duration, old.planned_checkout,
    old.grace_days, old.financial_preview, old.settlement_details,
    old.owner_notes, old.source_terms_snapshot, old.proposed_terms_snapshot,
    old.created_by, old.idempotency_key
  ) then
    raise exception 'Proposed conversion terms are immutable; create a fresh request';
  end if;
  if old.tenant_consented_at is not null
    and row(new.tenant_consented_at, new.tenant_consented_by, new.consent_version)
      is distinct from row(old.tenant_consented_at, old.tenant_consented_by, old.consent_version) then
    raise exception 'Recorded tenant approval is immutable';
  end if;
  return new;
end
$$;
create trigger conversion_terms_immutable
  before update on public.tenant_stay_conversion_requests
  for each row execute function public._conversion_terms_immutable_v1();
revoke all on function public._conversion_terms_immutable_v1()
  from public, anon, authenticated;

create or replace function public._conversion_invoice_guard_v1()
returns trigger
language plpgsql security definer
set search_path = pg_catalog, public
as $$
declare
  a public.tenant_billing_agreements%rowtype;
  request_id text := nullif(current_setting('app.stay_conversion_request', true), '');
begin
  perform 1 from public.tenant_stays where id = new.stay_id for update;
  select * into strict a
  from public.tenant_billing_agreements where id = new.agreement_id;
  if exists (
    select 1
    from public.tenant_stay_conversion_requests r
    where r.stay_id = new.stay_id and r.source_agreement_id = new.agreement_id
      and r.status = 'ACCEPTED' and new.period_end > r.effective_date
      and request_id is distinct from r.id::text
  ) then
    raise exception 'An accepted stay conversion must execute before further billing';
  end if;
  if a.collection_day is not null and new.billing_model <> 'DAILY' then
    new.original_due_date := public._rent_anchor_on_or_after(new.period_start, a.collection_day);
    new.final_payment_deadline := new.original_due_date + a.grace_days;
  end if;
  return new;
end
$$;
create trigger conversion_invoice_guard
  before insert on public.tenant_rent_invoices
  for each row execute function public._conversion_invoice_guard_v1();
revoke all on function public._conversion_invoice_guard_v1()
  from public, anon, authenticated;

create or replace function public._conversion_invoice_discount_snapshot_v1()
returns trigger
language plpgsql security definer
set search_path = pg_catalog, public
as $$
declare
  base numeric(12,2);
begin
  if new.billing_model <> 'DAILY' and new.discount_snapshot = 0 then
    select nullif(a.terms_snapshot ->> 'baseRent', '')::numeric
      into base
    from public.tenant_billing_agreements a
    where a.id = new.agreement_id;
    if base is not null then
      new.discount_snapshot := greatest(0, base - new.agreed_rent);
    end if;
  end if;
  return new;
end
$$;
create trigger rent_invoice_discount_snapshot
  before insert on public.tenant_rent_invoices
  for each row execute function public._conversion_invoice_discount_snapshot_v1();
revoke all on function public._conversion_invoice_discount_snapshot_v1()
  from public, anon, authenticated;

create or replace function public._rent_issue_initial_invoice_v1(p_stay_id uuid)
returns jsonb
language plpgsql security definer
set search_path = ''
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
  where id = p_stay_id
  for update;
  if not found or v_stay.status <> 'ACTIVE'
    or public._rent_owner_authorized(v_stay.property_id) is distinct from true then
    raise exception 'Active stay not found or owner access required' using errcode = '42501';
  end if;

  select * into v_agreement
  from public.tenant_billing_agreements
  where stay_id = p_stay_id and status = 'ACTIVE'
  for update;
  if not found then raise exception 'Active billing agreement required'; end if;
  if v_agreement.effective_date > timezone('Asia/Kolkata', now())::date then
    return null;
  end if;
  select to_jsonb(i) into v_existing_invoice
  from public.tenant_rent_invoices i
  where i.agreement_id = v_agreement.id and i.lifecycle_status = 'ISSUED'
  order by i.period_start desc, i.created_at desc
  limit 1;
  if found then return v_existing_invoice; end if;

  v_preview := public.rent_billing_agreement_preview_v1(
    p_stay_id, v_agreement.billing_model, v_agreement.anchor_day,
    v_agreement.proration_method, v_agreement.billing_start_date
  );
  v_start := (v_preview ->> 'periodStart')::date;
  v_end := (v_preview ->> 'periodEnd')::date;
  v_days := (v_preview ->> 'chargeableDays')::integer;
  v_amount := (v_preview ->> 'amount')::numeric(12,2);
  if v_start > timezone('Asia/Kolkata', now())::date then return null; end if;
  if v_agreement.billing_model = 'DAILY' then
    v_due := case v_agreement.deadline_policy
      when 'JOINING_DATE' then v_start
      when 'CHECKOUT_DATE' then v_end
      else v_agreement.deadline_date
    end;
  else
    v_due := v_start;
  end if;
  v_deadline := v_due + v_agreement.grace_days;

  insert into public.tenant_rent_invoices (
    invoice_number, agreement_id, stay_id, property_id, invoice_type, billing_model,
    period_start, period_end, chargeable_days, agreed_rent, discount_snapshot,
    invoice_amount, original_due_date, final_payment_deadline, calculation_snapshot
  ) values (
    case when v_agreement.billing_model = 'DAILY'
      then concat('INV-', to_char(now(), 'YYYYMMDD'), '-',
        upper(replace(v_agreement.id::text, '-', '')))
      else concat('INV-', to_char(now(), 'YYYYMMDD'), '-',
        upper(replace(v_agreement.id::text, '-', '')), '-', to_char(v_start, 'YYYYMMDD'))
    end,
    v_agreement.id, v_stay.id, v_stay.property_id,
    v_preview ->> 'invoiceType', v_agreement.billing_model,
    v_start, v_end, v_days, v_agreement.agreed_rent,
    case when v_agreement.billing_model = 'DAILY'
      then greatest(0, coalesce(v_stay.base_rent, v_stay.agreed_rent) - v_stay.agreed_rent)
      else 0
    end,
    v_amount, v_due, v_deadline,
    jsonb_build_object(
      'method', case when v_agreement.billing_model = 'DAILY'
        then 'DAILY' else v_agreement.proration_method end,
      'days', v_days, 'rent', v_agreement.agreed_rent
    )
  )
  on conflict (agreement_id, period_start, period_end)
    where lifecycle_status = 'ISSUED'
    do nothing
  returning id into v_invoice_id;

  if v_invoice_id is null then
    select id into v_invoice_id
    from public.tenant_rent_invoices
    where agreement_id = v_agreement.id
      and period_start = v_start and period_end = v_end
      and lifecycle_status = 'ISSUED';
    if not found then
      raise exception 'Initial invoice conflicted with an unexpected unique constraint';
    end if;
  end if;
  return (
    select to_jsonb(i) from public.tenant_rent_invoices i where i.id = v_invoice_id
  );
end
$$;
revoke all on function public._rent_issue_initial_invoice_v1(uuid)
  from public, anon, authenticated;

create or replace function public._conversion_cross_request_guard_v1()
returns trigger
language plpgsql security definer
set search_path = pg_catalog, public
as $$
begin
  if new.status in ('PENDING', 'DISPUTED', 'PENDING_TENANT', 'ACCEPTED', 'BLOCKED') then
    perform 1 from public.tenant_stays where id = new.stay_id for update;
    if exists (
      select 1 from public.tenant_stay_conversion_requests
      where stay_id = new.stay_id and status in ('PENDING_TENANT', 'ACCEPTED')
    ) then
      raise exception 'Resolve the open stay conversion before transferring accommodation';
    end if;
  end if;
  return new;
end
$$;
create trigger conversion_transfer_guard
  before insert or update of status on public.tenant_transfer_requests
  for each row execute function public._conversion_cross_request_guard_v1();
create trigger conversion_checkout_guard
  before insert or update of status on public.tenant_checkout_requests
  for each row execute function public._conversion_cross_request_guard_v1();
revoke all on function public._conversion_cross_request_guard_v1()
  from public, anon, authenticated;

create or replace function public.owner_request_stay_conversion_v2(
  p_stay_id uuid, p_effective_date date, p_daily_stay_days integer,
  p_target_discount numeric, p_daily_deadline_policy text,
  p_daily_deadline_date date, p_owner_notes text, p_idempotency_key text,
  p_grace_days integer, p_collection_day integer, p_expected_terms jsonb
) returns jsonb
language plpgsql security definer
set search_path = pg_catalog, public, auth
as $$
declare
  s public.tenant_stays%rowtype;
  preview jsonb;
  proposed jsonb;
  r public.tenant_stay_conversion_requests%rowtype;
  payload jsonb;
  version integer;
  request_id uuid;
  property_id uuid;
  owner_id uuid := auth.uid();
begin
  if public._stay_conversion_actor_v1('OWNER') is distinct from true
    or p_idempotency_key is null
    or char_length(btrim(p_idempotency_key)) not between 8 and 100
    or nullif(btrim(p_owner_notes), '') is null
    or char_length(p_owner_notes) > 2000 then
    raise exception 'A valid owner request and reason are required' using errcode = '42501';
  end if;
  select ts.property_id into strict property_id
  from public.tenant_stays ts where ts.id = p_stay_id;
  perform 1 from public.properties where id = property_id for update;
  select * into strict s from public.tenant_stays where id = p_stay_id for update;
  if s.status <> 'ACTIVE' or s.user_id is null
    or not public._rent_owner_authorized(s.property_id) then
    raise exception 'Active, associated tenant stay not found or owner access required' using errcode = '42501';
  end if;
  perform 1 from public.tenant_billing_agreements agreement
  where agreement.stay_id = s.id and agreement.property_id = s.property_id
    and agreement.status = 'ACTIVE'
  for update;
  perform 1 from public.tenant_bed_assignments assignment
  where assignment.stay_id = s.id and assignment.property_id = s.property_id
    and assignment.ended_at is null
  for update;

  payload := jsonb_build_object(
    'stayId', p_stay_id, 'effectiveDate', p_effective_date,
    'dailyStayDays', p_daily_stay_days, 'targetDiscount', p_target_discount,
    'dailyDeadlinePolicy', p_daily_deadline_policy,
    'dailyDeadlineDate', p_daily_deadline_date,
    'graceDays', p_grace_days, 'collectionDay', p_collection_day,
    'ownerNotes', nullif(btrim(p_owner_notes), '')
  );
  select * into r
  from public.tenant_stay_conversion_requests
  where stay_id = p_stay_id and idempotency_key = btrim(p_idempotency_key)
  for update;
  if found then
    if r.proposed_terms_snapshot -> 'requestPayload' is distinct from payload then
      raise exception 'Idempotency key reused with different stay-conversion terms';
    end if;
    return jsonb_build_object(
      'requestId', r.id, 'status', r.status,
      'requestVersion', r.request_version, 'idempotent', true
    );
  end if;

  preview := public._stay_conversion_preview_v2(
    p_stay_id, p_effective_date, p_daily_stay_days, p_target_discount,
    p_daily_deadline_policy, p_daily_deadline_date, p_owner_notes,
    p_grace_days, p_collection_day
  );
  proposed := preview -> 'proposedStay';
  if p_expected_terms is null or p_expected_terms is distinct from proposed then
    raise exception 'The financial preview changed. Review the refreshed terms before sending';
  end if;
  if exists (
    select 1 from public.tenant_stay_conversion_requests
    where stay_id = p_stay_id and status = 'ACCEPTED'
  ) then
    raise exception 'An accepted conversion is scheduled. Cancel it before proposing other terms';
  end if;
  for r in
    select * from public.tenant_stay_conversion_requests
    where stay_id = p_stay_id and status = 'PENDING_TENANT'
    for update
  loop
    update public.tenant_stay_conversion_requests
    set status = 'SUPERSEDED', updated_at = now(),
        conversion_history = conversion_history || jsonb_build_array(jsonb_build_object(
          'event', 'SUPERSEDED', 'detail', jsonb_build_object('supersededByNewProposal', true),
          'createdAt', now()
        ))
    where id = r.id;
    perform public._stay_conversion_notify_v1(
      r.tenant_user_id, 'TENANT', r.id, 'SUPERSEDED',
      'The owner replaced this proposal with a newer version.',
      '/tenant/requests/stay-conversion/' || r.id
    );
  end loop;
  select coalesce(max(request_version), 0) + 1 into version
  from public.tenant_stay_conversion_requests where stay_id = p_stay_id;
  proposed := proposed || jsonb_build_object('requestPayload', payload);
  insert into public.tenant_stay_conversion_requests (
    stay_id, property_id, tenant_user_id, source_stay_type, target_stay_type,
    source_agreement_id, effective_date, request_version, status,
    old_stay_type, new_stay_type, old_base_rent, old_agreed_rent, old_discount,
    new_base_rent, new_agreed_rent, new_discount, old_billing_terms, new_billing_terms,
    collection_date, collection_day, daily_stay_duration, planned_checkout, grace_days,
    financial_preview, settlement_details, owner_notes, source_terms_snapshot,
    proposed_terms_snapshot, idempotency_key, created_by, conversion_history
  ) values (
    s.id, s.property_id, s.user_id, s.stay_type, preview ->> 'targetStayType',
    (preview -> 'currentStay' ->> 'sourceAgreementId')::uuid,
    (preview ->> 'effectiveDate')::date, version, 'PENDING_TENANT',
    s.stay_type, preview ->> 'targetStayType', s.base_rent, s.agreed_rent, s.discount,
    (proposed ->> 'baseRent')::numeric, (proposed ->> 'agreedRent')::numeric,
    (proposed ->> 'discount')::numeric, preview -> 'currentStay', proposed,
    (proposed ->> 'originalDueDate')::date,
    nullif(proposed ->> 'collectionDay', '')::smallint,
    nullif(proposed ->> 'dailyDurationDays', '')::integer,
    nullif(proposed ->> 'plannedCheckout', '')::date,
    (proposed ->> 'graceDays')::smallint, proposed, proposed -> 'settlement',
    btrim(p_owner_notes), preview -> 'currentStay', proposed,
    btrim(p_idempotency_key), owner_id,
    jsonb_build_array(jsonb_build_object(
      'event', 'REQUESTED',
      'detail', jsonb_build_object(
        'requestVersion', version, 'sourceStayType', s.stay_type,
        'targetStayType', preview ->> 'targetStayType',
        'effectiveDate', preview ->> 'effectiveDate'
      ),
      'createdAt', now()
    ))
  ) returning id into request_id;
  perform public._stay_conversion_notify_v1(
    s.user_id, 'TENANT', request_id, 'REQUESTED',
    'Your owner proposed a ' || s.stay_type || ' → ' || (preview ->> 'targetStayType')
      || ' stay change. Review and respond to the terms.',
    '/tenant/requests/stay-conversion/' || request_id
  );
  return jsonb_build_object(
    'requestId', request_id, 'status', 'PENDING_TENANT',
    'requestVersion', version, 'idempotent', false
  );
end
$$;
revoke all on function public.owner_request_stay_conversion_v2(uuid,date,integer,numeric,text,date,text,text,integer,integer,jsonb)
  from public, anon;
grant execute on function public.owner_request_stay_conversion_v2(uuid,date,integer,numeric,text,date,text,text,integer,integer,jsonb)
  to authenticated;

create or replace function public.tenant_stay_conversion_list_v1(
  p_owner_view boolean default false, p_limit integer default 20, p_offset integer default 0
) returns jsonb
language plpgsql stable security definer
set search_path = pg_catalog, public, auth
as $$
declare result jsonb;
begin
  if p_owner_view and public._stay_conversion_actor_v1('OWNER') is distinct from true then
    raise exception 'Owner access required' using errcode = '42501';
  elsif not p_owner_view and public._stay_conversion_actor_v1('TENANT') is distinct from true then
    raise exception 'Tenant access required' using errcode = '42501';
  end if;
  with rows as (
    select r.*, p.property_name, o.full_name as tenant_name
    from public.tenant_stay_conversion_requests r
    join public.properties p on p.id = r.property_id
    join public.tenant_stays s on s.id = r.stay_id
    join public.tenant_onboardings o on o.id = s.onboarding_id
    where (p_owner_view and public._rent_owner_authorized(r.property_id))
       or (not p_owner_view and r.tenant_user_id = auth.uid())
  ), page as (
    select * from rows
    order by requested_at desc, id desc
    limit greatest(1, least(coalesce(p_limit, 20), 50))
    offset greatest(0, coalesce(p_offset, 0))
  )
  select jsonb_build_object(
    'total', (select count(*) from rows),
    'items', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', id, 'stayId', stay_id, 'propertyId', property_id,
        'propertyName', property_name, 'tenantName', tenant_name,
        'sourceStayType', source_stay_type, 'targetStayType', target_stay_type,
        'effectiveDate', effective_date, 'requestVersion', request_version,
        'status', status, 'createdAt', requested_at, 'updatedAt', updated_at,
        'oldAgreedRent', old_agreed_rent, 'newAgreedRent', new_agreed_rent,
        'oldBaseRent', old_base_rent, 'newBaseRent', new_base_rent,
        'collectionDate', collection_date, 'collectionDay', collection_day,
        'dailyStayDuration', daily_stay_duration, 'plannedCheckout', planned_checkout,
        'financialPreview', financial_preview
      ) order by requested_at desc, id desc) from page
    ), '[]'::jsonb)
  ) into result;
  return result;
end
$$;
revoke all on function public.tenant_stay_conversion_list_v1(boolean,integer,integer)
  from public, anon;
grant execute on function public.tenant_stay_conversion_list_v1(boolean,integer,integer)
  to authenticated;

create or replace function public.tenant_stay_conversion_detail_v1(p_request_id uuid)
returns jsonb
language plpgsql stable security definer
set search_path = pg_catalog, public, auth
as $$
declare
  r public.tenant_stay_conversion_requests%rowtype;
  result jsonb;
begin
  select * into r from public.tenant_stay_conversion_requests where id = p_request_id;
  if not found or not (
    (r.tenant_user_id = auth.uid() and public._stay_conversion_actor_v1('TENANT'))
    or (public._rent_owner_authorized(r.property_id)
      and public._stay_conversion_actor_v1('OWNER'))
  ) then
    raise exception 'Stay conversion request not found or access denied' using errcode = '42501';
  end if;
  select to_jsonb(r) || jsonb_build_object(
    'propertyName', p.property_name,
    'tenantName', o.full_name,
    'ownerName', (select full_name from public.profiles where id = r.created_by),
    'events', r.conversion_history
  ) into result
  from public.properties p
  join public.tenant_stays s on s.id = r.stay_id
  join public.tenant_onboardings o on o.id = s.onboarding_id
  where p.id = r.property_id;
  return result;
end
$$;
revoke all on function public.tenant_stay_conversion_detail_v1(uuid)
  from public, anon;
grant execute on function public.tenant_stay_conversion_detail_v1(uuid)
  to authenticated;

create or replace function public._stay_conversion_execute_one_v1(p_request_id uuid)
returns jsonb
language plpgsql security definer
set search_path = pg_catalog, public, auth
as $$
declare
  r public.tenant_stay_conversion_requests%rowtype;
  s public.tenant_stays%rowtype;
  a public.tenant_billing_agreements%rowtype;
  prop public.properties%rowtype;
  settlement jsonb;
  item jsonb;
  previous_invoice jsonb;
  target_terms jsonb;
  target_model text;
  anchor integer;
  proration text;
  v_deadline_policy text;
  v_deadline_date date;
  rent numeric(12,2);
  discount numeric(12,2);
  grace integer;
  due_date date;
  deadline date;
  start_date date;
  end_date date;
  chargeable_days integer;
  amount numeric(12,2);
  invoice_type text;
  v_invoice_number text;
  period record;
  today date := timezone('Asia/Kolkata', now())::date;
begin
  select * into r from public.tenant_stay_conversion_requests where id = p_request_id;
  if not found then return jsonb_build_object('skipped', true); end if;
  perform 1 from public.properties where id = r.property_id for update;
  select * into s from public.tenant_stays
  where id = r.stay_id and property_id = r.property_id for update;
  select * into r from public.tenant_stay_conversion_requests
  where id = p_request_id for update;
  if r.status = 'EXECUTED' then
    return r.execution_details || jsonb_build_object('requestId', r.id, 'status', r.status);
  end if;
  if r.status <> 'ACCEPTED' or r.effective_date > today then
    return jsonb_build_object('skipped', true);
  end if;
  if r.effective_date <> today then
    raise exception 'Scheduled conversion date was missed. Fresh terms and tenant approval are required';
  end if;
  if r.tenant_consented_by is distinct from r.tenant_user_id
    or r.consent_version is distinct from r.request_version then
    raise exception 'Current tenant approval is required';
  end if;
  perform 1 from public.tenant_billing_agreements
  where id = r.source_agreement_id and stay_id = s.id for update;
  perform 1 from public.tenant_bed_assignments
  where stay_id = s.id and property_id = s.property_id and ended_at is null for update;
  perform public._conversion_validate_proposal_v1(r.id);
  if s.status <> 'ACTIVE' or s.stay_type <> r.source_stay_type
    or s.user_id <> r.tenant_user_id then
    raise exception 'Accepted conversion no longer matches an active tenant stay';
  end if;
  select * into a from public.tenant_billing_agreements
  where id = r.source_agreement_id and stay_id = s.id
    and property_id = s.property_id and status = 'ACTIVE' for update;
  if not found then raise exception 'The approved billing agreement is no longer active'; end if;
  select * into prop from public.properties where id = s.property_id;

  settlement := public._conversion_settlement_v1(s.id, a.id, r.effective_date);
  if not public._conversion_fingerprint_matches_v1(
    r.settlement_details -> 'fingerprint', settlement -> 'fingerprint'
  ) then
    raise exception 'Old-period invoice terms changed. Fresh tenant approval is required';
  end if;
  for item in select value from jsonb_array_elements(settlement -> 'invoices')
  loop
    select to_jsonb(i) into previous_invoice
    from public.tenant_rent_invoices i
    where i.id = (item ->> 'invoiceId')::uuid for update;
    if (item ->> 'void')::boolean then
      update public.tenant_rent_invoices
      set lifecycle_status = 'VOID'
      where id = (item ->> 'invoiceId')::uuid;
    else
      update public.tenant_rent_invoices invoice
      set period_end = r.effective_date,
          chargeable_days = r.effective_date - invoice.period_start,
          invoice_amount = (item ->> 'revisedAmount')::numeric,
          invoice_type = case when invoice.billing_model = 'DAILY'
            then invoice.invoice_type else 'MONTHLY_PRORATED' end,
          calculation_snapshot = invoice.calculation_snapshot || jsonb_build_object(
            'conversionRequestId', r.id, 'settledThrough', r.effective_date,
            'days', r.effective_date - invoice.period_start
          ) || case when invoice.billing_model = 'DAILY'
            then jsonb_build_object('rateSegments', item -> 'rateSegments')
            else '{}'::jsonb end
      where invoice.id = (item ->> 'invoiceId')::uuid;
    end if;
    insert into public.tenant_billing_events (
      property_id, stay_id, agreement_id, invoice_id, actor_id, event, detail
    ) values (
      s.property_id, s.id, a.id, (item ->> 'invoiceId')::uuid,
      r.created_by, 'STAY_CONVERSION_SETTLEMENT',
      jsonb_build_object('requestId', r.id, 'previousInvoice', previous_invoice, 'settlement', item)
    );
  end loop;

  target_terms := r.proposed_terms_snapshot;
  rent := r.new_agreed_rent;
  discount := r.new_discount;
  grace := r.grace_days;
  proration := coalesce(target_terms ->> 'prorationMethod', a.proration_method);
  if r.target_stay_type = 'MONTHLY' then
    target_model := target_terms ->> 'billingModel';
    anchor := (target_terms ->> 'anchorDay')::integer;
    v_deadline_policy := coalesce(a.deadline_policy, 'JOINING_DATE');
    v_deadline_date := a.deadline_date;
  else
    target_model := 'DAILY';
    anchor := null;
    v_deadline_policy := target_terms ->> 'deadlinePolicy';
    v_deadline_date := nullif(target_terms ->> 'deadlineDate', '')::date;
  end if;
  if target_model not in ('DAILY', 'MONTHLY_JOINING_DATE', 'MONTHLY_FIXED_DATE')
    or (target_model = 'DAILY' and r.target_stay_type <> 'DAILY')
    or (target_model <> 'DAILY' and r.target_stay_type <> 'MONTHLY') then
    raise exception 'Approved target billing model is invalid';
  end if;

  update public.tenant_stays
  set stay_type = r.target_stay_type,
      stay_type_effective_date = r.effective_date,
      days = case when r.target_stay_type = 'DAILY' then r.daily_stay_duration else null end,
      planned_checkout = case when r.target_stay_type = 'DAILY' then r.planned_checkout else null end,
      base_rent = r.new_base_rent,
      agreed_rent = r.new_agreed_rent,
      terms = terms || jsonb_build_object(
        'stayType', r.target_stay_type,
        'days', case when r.target_stay_type = 'DAILY' then r.daily_stay_duration else null end,
        'plannedCheckout', case when r.target_stay_type = 'DAILY' then r.planned_checkout else null end,
        'stayTypeEffectiveDate', r.effective_date,
        'baseRent', r.new_base_rent, 'agreedRent', r.new_agreed_rent,
        'discount', r.new_discount, 'conversionRequestId', r.id
      ),
      updated_at = now()
  where id = s.id and property_id = s.property_id and status = 'ACTIVE';
  if not found then raise exception 'Active tenant stay changed during conversion'; end if;

  due_date := (target_terms ->> 'originalDueDate')::date;
  deadline := coalesce(
    nullif(target_terms ->> 'finalPaymentDeadline', '')::date,
    due_date + grace
  );
  if target_model = 'DAILY' then
    start_date := r.effective_date;
    end_date := r.planned_checkout;
    chargeable_days := r.daily_stay_duration;
    amount := round(rent * chargeable_days, 2);
    invoice_type := 'DAILY_STAY';
  else
    period := public._rent_first_invoice_period(
      target_model, anchor, proration, r.effective_date, rent, null
    );
    start_date := period.period_start;
    end_date := period.period_end;
    chargeable_days := period.chargeable_days;
    amount := period.amount;
    invoice_type := period.invoice_type;
  end if;
  if end_date <= start_date or deadline < due_date then
    raise exception 'Approved conversion produced an invalid initial invoice period';
  end if;

  update public.tenant_billing_agreements
  set billing_model = target_model,
      anchor_day = anchor,
      agreed_rent = rent,
      billing_start_date = r.effective_date,
      grace_days = grace,
      proration_method = proration,
      deadline_policy = v_deadline_policy,
      deadline_date = v_deadline_date,
      effective_date = r.effective_date,
      collection_day = case when r.target_stay_type = 'MONTHLY'
        then r.collection_day else null end,
      terms_snapshot = target_terms || jsonb_build_object(
        'baseRent', r.new_base_rent, 'discount', discount,
        'conversionRequestId', r.id, 'conversionHistory',
        coalesce(terms_snapshot -> 'conversionHistory', '[]'::jsonb)
          || jsonb_build_array(jsonb_build_object(
            'requestId', r.id, 'from', r.source_stay_type,
            'to', r.target_stay_type, 'effectiveDate', r.effective_date
          ))
      ),
      updated_by = prop.owner_id,
      updated_at = now()
  where id = a.id and stay_id = s.id and property_id = s.property_id and status = 'ACTIVE';
  if not found then raise exception 'The existing billing agreement changed during conversion'; end if;

  v_invoice_number := 'INV-' || to_char(now(), 'YYYYMMDD') || '-CV-'
    || upper(replace(r.id::text, '-', ''));
  perform set_config('app.stay_conversion_request', r.id::text, true);
  insert into public.tenant_rent_invoices (
    invoice_number, agreement_id, stay_id, property_id, invoice_type, billing_model,
    period_start, period_end, chargeable_days, agreed_rent, discount_snapshot,
    invoice_amount, original_due_date, final_payment_deadline, calculation_snapshot
  ) values (
    v_invoice_number, a.id, s.id, s.property_id, invoice_type, target_model,
    start_date, end_date, chargeable_days, rent, discount, amount,
    due_date, deadline,
    jsonb_build_object(
      'method', case when target_model = 'DAILY' then 'DAILY' else proration end,
      'days', chargeable_days, 'rent', rent, 'baseRent', r.new_base_rent,
      'discount', discount, 'conversionRequestId', r.id
    )
  );

  update public.tenant_stay_conversion_requests
  set status = 'EXECUTED', executed_at = now(), updated_at = now(),
      execution_details = jsonb_build_object(
        'executedAt', now(), 'agreementId', a.id,
        'invoiceNumber', v_invoice_number,
        'invoiceId', (select id from public.tenant_rent_invoices
          where tenant_rent_invoices.invoice_number = v_invoice_number),
        'invoicePeriodStart', start_date, 'invoicePeriodEnd', end_date,
        'invoiceAmount', amount, 'settlement', settlement
      ),
      conversion_history = conversion_history || jsonb_build_array(jsonb_build_object(
        'event', 'EXECUTED',
        'detail', jsonb_build_object(
          'sourceStayType', r.source_stay_type, 'targetStayType', r.target_stay_type,
          'effectiveDate', r.effective_date, 'agreementId', a.id,
          'invoiceNumber', v_invoice_number
        ),
        'createdAt', now()
      ))
  where id = r.id and status = 'ACCEPTED';
  insert into public.tenant_billing_events (
    property_id, stay_id, agreement_id, actor_id, event, detail
  ) values (
    s.property_id, s.id, a.id, prop.owner_id, 'STAY_TYPE_CONVERSION_EXECUTED',
    jsonb_build_object(
      'requestId', r.id, 'sourceStayType', r.source_stay_type,
      'targetStayType', r.target_stay_type, 'effectiveDate', r.effective_date,
      'agreementId', a.id, 'initialInvoiceNumber', v_invoice_number,
      'settlement', settlement
    )
  );
  perform public._stay_conversion_notify_v1(
    r.tenant_user_id, 'TENANT', r.id, 'EXECUTED',
    'Your accepted ' || r.source_stay_type || ' → ' || r.target_stay_type
      || ' stay change is now effective.',
    '/tenant/requests/stay-conversion/' || r.id
  );
  perform public._stay_conversion_notify_v1(
    prop.owner_id, 'PG_OWNER', r.id, 'EXECUTED',
    'The accepted ' || r.source_stay_type || ' → ' || r.target_stay_type
      || ' stay change is now effective.',
    '/owner/stay-conversions/' || r.id
  );
  return jsonb_build_object(
    'requestId', r.id, 'status', 'EXECUTED',
    'agreementId', a.id, 'invoiceNumber', v_invoice_number
  );
end
$$;
revoke all on function public._stay_conversion_execute_one_v1(uuid)
  from public, anon, authenticated;

create or replace function public.tenant_accept_stay_conversion_v2(
  p_request_id uuid, p_version integer
) returns jsonb
language plpgsql security definer
set search_path = pg_catalog, public, auth
as $$
declare
  r public.tenant_stay_conversion_requests%rowtype;
  s public.tenant_stays%rowtype;
begin
  if public._stay_conversion_actor_v1('TENANT') is distinct from true then
    raise exception 'Active tenant account required' using errcode = '42501';
  end if;
  select * into r from public.tenant_stay_conversion_requests where id = p_request_id;
  if not found or r.tenant_user_id is distinct from auth.uid() then
    raise exception 'Stay conversion request not found or tenant access required' using errcode = '42501';
  end if;
  perform 1 from public.properties where id = r.property_id for update;
  select * into s from public.tenant_stays
  where id = r.stay_id and property_id = r.property_id for update;
  perform 1 from public.tenant_billing_agreements
  where id = r.source_agreement_id and stay_id = r.stay_id for update;
  perform 1 from public.tenant_bed_assignments
  where stay_id = r.stay_id and property_id = r.property_id and ended_at is null for update;
  select * into r from public.tenant_stay_conversion_requests
  where id = p_request_id for update;
  if r.status in ('ACCEPTED', 'EXECUTED')
    and r.tenant_user_id = auth.uid() and s.user_id = auth.uid() then
    return jsonb_build_object(
      'requestId', r.id, 'status', r.status,
      'effectiveDate', r.effective_date, 'requestVersion', r.request_version, 'idempotent', true
    );
  end if;
  if p_version is distinct from r.request_version then
    raise exception 'Reload and review the current proposal version';
  end if;
  if r.effective_date < timezone('Asia/Kolkata', now())::date then
    raise exception 'This proposal expired. Ask the owner for fresh terms';
  end if;
  if r.tenant_user_id <> auth.uid() or s.user_id <> auth.uid()
    or s.status <> 'ACTIVE' or r.status <> 'PENDING_TENANT' then
    raise exception 'This request is not available for tenant acceptance' using errcode = '42501';
  end if;
  perform public._conversion_validate_proposal_v1(r.id);
  update public.tenant_stay_conversion_requests
  set status = 'ACCEPTED', tenant_approval_status = 'ACCEPTED',
      tenant_consented_by = auth.uid(), tenant_consented_at = now(),
      consent_version = request_version, accepted_at = now(),
      reviewed_by = auth.uid(), reviewed_at = now(), updated_at = now(),
      conversion_history = conversion_history || jsonb_build_array(jsonb_build_object(
        'event', 'TENANT_ACCEPTED',
        'detail', jsonb_build_object('requestVersion', request_version, 'acceptedAt', now()),
        'createdAt', now()
      ))
  where id = r.id and status = 'PENDING_TENANT';
  perform public._stay_conversion_notify_v1(
    (select owner_id from public.properties where id = r.property_id),
    'PG_OWNER', r.id, 'ACCEPTED',
    'The tenant accepted the proposed ' || r.source_stay_type || ' → '
      || r.target_stay_type || ' change.',
    '/owner/stay-conversions/' || r.id
  );
  if r.effective_date = timezone('Asia/Kolkata', now())::date then
    return public._stay_conversion_execute_one_v1(r.id);
  end if;
  perform public._stay_conversion_notify_v1(
    r.tenant_user_id, 'TENANT', r.id, 'SCHEDULED',
    'Your accepted stay type change is scheduled for ' || r.effective_date || '.',
    '/tenant/requests/stay-conversion/' || r.id
  );
  return jsonb_build_object(
    'requestId', r.id, 'status', 'ACCEPTED',
    'effectiveDate', r.effective_date, 'requestVersion', r.request_version
  );
end
$$;
revoke all on function public.tenant_accept_stay_conversion_v2(uuid,integer)
  from public, anon;
grant execute on function public.tenant_accept_stay_conversion_v2(uuid,integer)
  to authenticated;

create or replace function public.tenant_reject_stay_conversion_v1(
  p_request_id uuid, p_reason text default null
) returns jsonb
language plpgsql security definer
set search_path = pg_catalog, public, auth
as $$
declare r public.tenant_stay_conversion_requests%rowtype;
begin
  if public._stay_conversion_actor_v1('TENANT') is distinct from true
    or (p_reason is not null and char_length(p_reason) > 1000) then
    raise exception 'Tenant access required' using errcode = '42501';
  end if;
  select * into r from public.tenant_stay_conversion_requests
  where id = p_request_id and tenant_user_id = auth.uid() for update;
  if not found or r.status <> 'PENDING_TENANT' then
    raise exception 'This request is not available for rejection';
  end if;
  update public.tenant_stay_conversion_requests
  set status = 'REJECTED', tenant_approval_status = 'REJECTED',
      reviewed_by = auth.uid(), reviewed_at = now(), updated_at = now(),
      conversion_history = conversion_history || jsonb_build_array(jsonb_build_object(
        'event', 'REJECTED', 'detail', jsonb_build_object('reason', nullif(btrim(p_reason), '')),
        'createdAt', now()
      ))
  where id = r.id;
  perform public._stay_conversion_notify_v1(
    (select owner_id from public.properties where id = r.property_id),
    'PG_OWNER', r.id, 'REJECTED', 'The tenant rejected the stay type change request.',
    '/owner/stay-conversions/' || r.id
  );
  return jsonb_build_object('requestId', r.id, 'status', 'REJECTED');
end
$$;
revoke all on function public.tenant_reject_stay_conversion_v1(uuid,text)
  from public, anon;
grant execute on function public.tenant_reject_stay_conversion_v1(uuid,text)
  to authenticated;

create or replace function public.owner_cancel_stay_conversion_v1(
  p_request_id uuid, p_reason text default null
) returns jsonb
language plpgsql security definer
set search_path = pg_catalog, public, auth
as $$
declare r public.tenant_stay_conversion_requests%rowtype;
begin
  select * into r from public.tenant_stay_conversion_requests where id = p_request_id;
  if not found or public._stay_conversion_actor_v1('OWNER') is distinct from true
    or not public._rent_owner_authorized(r.property_id)
    or (p_reason is not null and char_length(p_reason) > 1000) then
    raise exception 'Owner access required' using errcode = '42501';
  end if;
  select * into r from public.tenant_stay_conversion_requests
  where id = p_request_id for update;
  if r.status not in ('PENDING_TENANT', 'ACCEPTED') then
    raise exception 'This request can no longer be cancelled';
  end if;
  update public.tenant_stay_conversion_requests
  set status = 'CANCELLED', updated_at = now(),
      conversion_history = conversion_history || jsonb_build_array(jsonb_build_object(
        'event', 'CANCELLED', 'detail', jsonb_build_object('reason', nullif(btrim(p_reason), '')),
        'createdAt', now()
      ))
  where id = r.id;
  perform public._stay_conversion_notify_v1(
    r.tenant_user_id, 'TENANT', r.id, 'CANCELLED',
    'The owner cancelled the stay type change request.',
    '/tenant/requests/stay-conversion/' || r.id
  );
  return jsonb_build_object('requestId', r.id, 'status', 'CANCELLED');
end
$$;
revoke all on function public.owner_cancel_stay_conversion_v1(uuid,text)
  from public, anon;
grant execute on function public.owner_cancel_stay_conversion_v1(uuid,text)
  to authenticated;

create or replace function public.process_scheduled_stay_conversions_v1(
  p_limit integer default 100
) returns jsonb
language plpgsql security definer
set search_path = pg_catalog, public
as $$
declare
  request_id uuid;
  item jsonb;
  results jsonb := '[]'::jsonb;
  processed integer := 0;
begin
  if p_limit is null or p_limit not between 1 and 500 then
    raise exception 'Invalid processing limit';
  end if;
  for request_id in
    select id from public.tenant_stay_conversion_requests
    where status = 'ACCEPTED'
      and effective_date <= timezone('Asia/Kolkata', now())::date
    order by effective_date, requested_at, id
    limit p_limit
    for update skip locked
  loop
    begin
      item := public._stay_conversion_execute_one_v1(request_id);
      results := results || jsonb_build_array(item);
      processed := processed + 1;
    exception when others then
      update public.tenant_stay_conversion_requests
      set status = 'BLOCKED', updated_at = now(),
          execution_details = jsonb_build_object(
            'blockedAt', now(), 'error', sqlerrm
          ),
          conversion_history = conversion_history || jsonb_build_array(jsonb_build_object(
            'event', 'BLOCKED', 'detail', jsonb_build_object('error', sqlerrm),
            'createdAt', now()
          ))
      where id = request_id and status = 'ACCEPTED';
      perform public._stay_conversion_notify_v1(
        (select tenant_user_id from public.tenant_stay_conversion_requests where id = request_id),
        'TENANT', request_id, 'BLOCKED',
        'The stay type change was blocked. Your existing rent remains unchanged; contact the owner.',
        '/tenant/requests/stay-conversion/' || request_id
      );
      perform public._stay_conversion_notify_v1(
        (select p.owner_id from public.tenant_stay_conversion_requests r
         join public.properties p on p.id = r.property_id where r.id = request_id),
        'PG_OWNER', request_id, 'BLOCKED',
        'The scheduled stay type change was blocked. Existing rent remains unchanged.',
        '/owner/stay-conversions/' || request_id
      );
      results := results || jsonb_build_array(jsonb_build_object(
        'requestId', request_id, 'status', 'BLOCKED', 'error', sqlerrm
      ));
      processed := processed + 1;
    end;
  end loop;
  return jsonb_build_object('processed', processed, 'items', results);
end
$$;
revoke all on function public.process_scheduled_stay_conversions_v1(integer)
  from public, anon, authenticated;
grant execute on function public.process_scheduled_stay_conversions_v1(integer)
  to service_role;

create or replace function public._tenant_terms(
  p_property uuid, p_bed uuid, p_terms jsonb, p_discount boolean
) returns jsonb
language plpgsql security definer
set search_path = pg_catalog, public
as $$
declare
  b public._property_bed_pricing;
  v_base numeric(12,2);
  v_final numeric(12,2);
  v_days integer;
  v_date date;
  v_checkout_origin date;
  v_type text;
begin
  select * into b
  from public._property_bed_pricing
  where id = p_bed and property_id = p_property
    and archived_at is null and effective_status = 'AVAILABLE';
  if not found
    or exists (
      select 1 from public.tenant_bed_assignments
      where bed_id = p_bed and ended_at is null
    )
    or not exists (
      select 1
      from public.property_rooms r
      join public.property_sharing_types s on s.id = r.sharing_type_id
      where r.id = b.room_id and r.status = 'ACTIVE'
        and r.archived_at is null and s.active and s.archived_at is null
    ) then
    raise exception 'Selected bed is no longer available. Please select another available bed.';
  end if;
  v_type := p_terms ->> 'stayType';
  v_date := (p_terms ->> 'joiningDate')::date;
  if v_type is null or v_type not in ('MONTHLY', 'DAILY') or v_date is null then
    raise exception 'Joining date and stay type required';
  end if;
  if v_type = 'DAILY' then
    v_days := (p_terms ->> 'days')::integer;
    if v_days is null or v_days not between 1 and 3650 then
      raise exception 'Enter a positive whole number of days';
    end if;
    v_checkout_origin := coalesce(
      nullif(p_terms ->> 'stayTypeEffectiveDate', '')::date, v_date
    );
    if v_checkout_origin < v_date then
      raise exception 'Daily stay effective date cannot precede the joining date';
    end if;
  else
    v_checkout_origin := v_date;
  end if;
  v_base := case when v_type = 'DAILY'
    then b.effective_daily_rent else b.effective_monthly_rent end;
  if v_base is null then raise exception 'Rent not configured for this stay type'; end if;
  if not p_discount and p_terms ? 'agreedRent'
    and p_terms ->> 'agreedRent' is not null then
    raise exception 'Only the owner may grant discounts' using errcode = '42501';
  end if;
  v_final := case when p_discount
    then coalesce(nullif(p_terms ->> 'agreedRent', '')::numeric, v_base)
    else v_base end;
  if v_final < 0 or v_final > v_base or v_final::text = 'NaN' then
    raise exception 'After-discount price must be between zero and the original rent';
  end if;
  return jsonb_build_object(
    'bedId', b.id, 'bedLabel', b.label, 'roomId', b.room_id,
    'roomNumber', b.room_number, 'floorId', b.floor_id,
    'floorName', b.floor_name, 'sharingId', b.sharing_type_id,
    'sharingName', b.sharing_name, 'joiningDate', v_date,
    'stayType', v_type, 'days', v_days,
    'plannedCheckout', case when v_type = 'DAILY'
      then v_checkout_origin + v_days end,
    'baseRent', v_base::text, 'agreedRent', v_final::text,
    'discount', (v_base - v_final)::text,
    'discountPercent', case when v_base > 0
      then round((v_base - v_final) / v_base * 100, 2)::text else '0' end,
    'totalRent', case when v_type = 'DAILY'
      then (v_final * v_days)::text else v_final::text end,
    'deposit', b.effective_security_deposit::text,
    'pricingSource', case when v_type = 'DAILY'
      then b.daily_source else b.monthly_source end
  ) || case when v_type = 'DAILY' and p_terms ? 'stayTypeEffectiveDate'
    then jsonb_build_object('stayTypeEffectiveDate', v_checkout_origin)
    else '{}'::jsonb end;
end
$$;

do $transfer_compatibility$
declare
  patch record;
  v_definition text;
  v_matches integer;
begin
  for patch in
    select *
    from (values
      (
        'public._transfer_quote_v1(uuid,uuid,numeric,date)'::regprocedure,
        $old$'stayType',s.stay_type,$old$,
        $new$'stayType',s.stay_type,'stayTypeEffectiveDate',
          case when s.stay_type = 'DAILY'
            then coalesce(s.stay_type_effective_date,s.joining_date) end,$new$
      ),
      (
        'public._execute_tenant_transfer_v1(uuid)'::regprocedure,
        $old$'stayType',s.stay_type,$old$,
        $new$'stayType',s.stay_type,'stayTypeEffectiveDate',
          case when s.stay_type = 'DAILY'
            then coalesce(s.stay_type_effective_date,s.joining_date) end,$new$
      ),
      (
        'public._owner_tenant_transfer_m51_v1(uuid,uuid,numeric,date,text,text,text)'::regprocedure,
        $old$'stayType',v_stay.stay_type,$old$,
        $new$'stayType',v_stay.stay_type,'stayTypeEffectiveDate',
          case when v_stay.stay_type = 'DAILY'
            then coalesce(v_stay.stay_type_effective_date,v_stay.joining_date) end,$new$
      )
    ) as replacements(signature, old_fragment, new_fragment)
  loop
    v_definition := pg_get_functiondef(patch.signature);
    v_matches := (
      length(v_definition) - length(replace(v_definition, patch.old_fragment, ''))
    ) / length(patch.old_fragment);
    if v_matches <> 1 then
      raise exception 'M60 transfer function % has an unexpected body; refusing compatibility patch',
        patch.signature;
    end if;
    execute replace(v_definition, patch.old_fragment, patch.new_fragment);
  end loop;
end
$transfer_compatibility$;

notify pgrst, 'reload schema';
commit;
