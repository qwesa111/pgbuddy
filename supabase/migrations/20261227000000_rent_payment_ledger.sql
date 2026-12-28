-- Phase 5 M30: transactional payment ledger, allocations, receipts and reversals.

create table public.tenant_rent_payments (
  id uuid primary key default gen_random_uuid(),
  property_id uuid not null,
  stay_id uuid not null,
  amount numeric(12,2) not null check(amount > 0),
  method text not null check(method in ('UPI','CASH','BANK_TRANSFER','CARD','OTHER')),
  received_date date not null,
  reference text check(reference is null or char_length(reference)<=120),
  notes text check(notes is null or char_length(notes)<=500),
  receipt_number text not null unique,
  idempotency_key text not null check(char_length(idempotency_key) between 8 and 100),
  idempotency_payload jsonb not null,
  media_id uuid,
  recorded_at timestamptz not null default now(),
  recorded_by uuid not null references public.profiles(id),
  reversed_at timestamptz,
  reversed_by uuid references public.profiles(id),
  reversal_reason text,
  foreign key(stay_id,property_id) references public.tenant_stays(id,property_id),
  unique(stay_id,idempotency_key)
);
create index tenant_rent_payments_property_date on public.tenant_rent_payments(property_id,received_date desc,id);
create index tenant_rent_payments_stay_date on public.tenant_rent_payments(stay_id,received_date desc,id);

create table public.tenant_payment_allocations (
  id uuid primary key default gen_random_uuid(),
  payment_id uuid not null references public.tenant_rent_payments(id),
  invoice_id uuid not null references public.tenant_rent_invoices(id),
  amount numeric(12,2) not null check(amount > 0),
  created_at timestamptz not null default now(),
  unique(payment_id,invoice_id)
);
create index tenant_payment_allocations_invoice on public.tenant_payment_allocations(invoice_id,payment_id);

create sequence public.rent_receipt_seq start 100001;

alter table public.tenant_rent_payments enable row level security;
alter table public.tenant_payment_allocations enable row level security;
revoke all on public.tenant_rent_payments,public.tenant_payment_allocations from public,anon,authenticated;

create policy rent_payments_owner on public.tenant_rent_payments for select to authenticated
  using(public._rent_owner_authorized(property_id));
create policy rent_allocations_owner on public.tenant_payment_allocations for select to authenticated
  using(exists(select 1 from public.tenant_rent_payments p
    where p.id=payment_id and public._rent_owner_authorized(p.property_id)));

create function public.rent_collection_summary_v1(p_property_id uuid,p_period_start date,p_period_end date)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare v_expected numeric:=0; v_allocated numeric:=0; v_outstanding numeric:=0;
v_previous_arrears numeric:=0; v_overdue numeric:=0; v_cash_received numeric:=0;
begin
  if not public._rent_owner_authorized(p_property_id) then raise exception 'Owner access required' using errcode='42501'; end if;
  if p_period_start is null or p_period_end is null or p_period_end<=p_period_start then
    raise exception 'Invalid reporting period';
  end if;
  select coalesce(sum(i.invoice_amount),0) into v_expected
  from public.tenant_rent_invoices i
  where i.property_id=p_property_id and i.lifecycle_status='ISSUED'
    and i.original_due_date>=p_period_start and i.original_due_date<p_period_end;
  select coalesce(sum(a.amount),0) into v_allocated
  from public.tenant_payment_allocations a
  join public.tenant_rent_payments p on p.id=a.payment_id
  join public.tenant_rent_invoices i on i.id=a.invoice_id
  where i.property_id=p_property_id and i.lifecycle_status='ISSUED'
    and i.original_due_date>=p_period_start and i.original_due_date<p_period_end
    and p.reversed_at is null;
  select coalesce(sum(greatest(0,i.invoice_amount-coalesce(a.paid,0))),0) into v_outstanding
  from public.tenant_rent_invoices i
  left join (select a.invoice_id,sum(a.amount) paid from public.tenant_payment_allocations a
    join public.tenant_rent_payments p on p.id=a.payment_id where p.reversed_at is null group by a.invoice_id) a on a.invoice_id=i.id
  where i.property_id=p_property_id and i.lifecycle_status='ISSUED'
    and i.original_due_date>=p_period_start and i.original_due_date<p_period_end;
  select coalesce(sum(greatest(0,i.invoice_amount-coalesce(a.paid,0))),0) into v_previous_arrears
  from public.tenant_rent_invoices i
  left join (select a.invoice_id,sum(a.amount) paid from public.tenant_payment_allocations a
    join public.tenant_rent_payments p on p.id=a.payment_id where p.reversed_at is null group by a.invoice_id) a on a.invoice_id=i.id
  where i.property_id=p_property_id and i.lifecycle_status='ISSUED'
    and i.original_due_date<p_period_start and i.invoice_amount>coalesce(a.paid,0);
  select coalesce(sum(greatest(0,i.invoice_amount-coalesce(a.paid,0))),0) into v_overdue
  from public.tenant_rent_invoices i
  left join (select a.invoice_id,sum(a.amount) paid from public.tenant_payment_allocations a
    join public.tenant_rent_payments p on p.id=a.payment_id where p.reversed_at is null group by a.invoice_id) a on a.invoice_id=i.id
  where i.property_id=p_property_id and i.lifecycle_status='ISSUED'
    and i.original_due_date<p_period_end
    and i.final_payment_deadline<timezone('Asia/Kolkata',now())::date
    and i.invoice_amount>coalesce(a.paid,0);
  select coalesce(sum(p.amount),0) into v_cash_received
  from public.tenant_rent_payments p
  where p.property_id=p_property_id and p.received_date>=p_period_start
    and p.received_date<p_period_end and p.reversed_at is null;
  return jsonb_build_object(
    'expectedRent',v_expected,'collectedRent',v_allocated,'outstandingRent',v_outstanding,
    'previousArrears',v_previous_arrears,'overdueRent',v_overdue,
    'totalOverdueOutstanding',v_overdue,'cashReceived',v_cash_received,
    'collectionPercentage',case when v_expected>0 then round(v_allocated/v_expected*100,2) else 0 end);
end $$;
revoke all on function public.rent_collection_summary_v1(uuid,date,date) from public,anon;
grant execute on function public.rent_collection_summary_v1(uuid,date,date) to authenticated;

create or replace function public.rent_collection_cards_v1(p_property_id uuid,p_period_start date,p_period_end date,p_search text,
  p_status text,p_limit integer,p_offset integer) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare v_today date:=timezone('Asia/Kolkata',now())::date;
begin
  if not public._rent_owner_authorized(p_property_id) then raise exception 'Owner access required' using errcode='42501'; end if;
  if p_period_start is null or p_period_end is null or p_period_end<=p_period_start then raise exception 'Invalid reporting period'; end if;
  return (
    with paid_by_invoice as (
      -- Aggregate non-reversed payments per invoice once
      select a.invoice_id, sum(a.amount) as paid
      from public.tenant_payment_allocations a
      join public.tenant_rent_payments p on p.id=a.payment_id
      where p.reversed_at is null
      group by a.invoice_id
    ),
    period_invoice_rows as (
      select i.*,
        coalesce(pi.paid,0) as paid
      from public.tenant_rent_invoices i
      left join paid_by_invoice pi on pi.invoice_id=i.id
      where i.property_id=p_property_id and i.lifecycle_status='ISSUED'
        and i.original_due_date>=p_period_start and i.original_due_date<p_period_end
    ),
    period_invoices as (
      -- All invoices whose due date falls in the reporting period for this property
      select r.stay_id,
        sum(r.invoice_amount) as period_rent,
        sum(r.paid) as period_paid,
        sum(greatest(0,r.invoice_amount-r.paid)) as period_outstanding,
        array_agg(r.id order by r.original_due_date,r.id)
          filter(where r.invoice_amount>r.paid) as unpaid_invoice_ids,
        -- Earliest unpaid invoice for urgency signals
        min(case when r.invoice_amount>r.paid then r.original_due_date end) as earliest_unpaid_due,
        min(case when r.invoice_amount>r.paid then r.final_payment_deadline end) as earliest_unpaid_deadline
      from period_invoice_rows r
      group by r.stay_id
    ),
    latest_period_invoice as (
      select distinct on (r.stay_id)
        r.stay_id,r.id,r.invoice_number,r.period_start,r.period_end
      from period_invoice_rows r
      order by r.stay_id,r.original_due_date desc,r.period_start desc,r.id desc
    ),
    arrears as (
      -- Unpaid invoices from before the reporting period
      select i.stay_id, sum(greatest(0,i.invoice_amount-coalesce(pi.paid,0))) as previous_arrears,
        array_agg(i.id order by i.original_due_date,i.id)
          filter(where i.invoice_amount>coalesce(pi.paid,0)) as unpaid_invoice_ids,
        min(case when i.invoice_amount>coalesce(pi.paid,0) then i.original_due_date end) as oldest_arrear_due,
        min(case when i.invoice_amount>coalesce(pi.paid,0) then i.final_payment_deadline end) as oldest_arrear_deadline
      from public.tenant_rent_invoices i
      left join paid_by_invoice pi on pi.invoice_id=i.id
      where i.property_id=p_property_id and i.lifecycle_status='ISSUED'
        and i.original_due_date<p_period_start
        and i.invoice_amount>coalesce(pi.paid,0)
      group by i.stay_id
    ),
    overdue_all as (
      -- All unpaid invoices past final deadline (any period)
      select i.stay_id,
        sum(greatest(0,i.invoice_amount-coalesce(pi.paid,0))) as overdue_outstanding,
        max(v_today-i.final_payment_deadline) as max_overdue_days,
        min(i.final_payment_deadline) as oldest_overdue_deadline
      from public.tenant_rent_invoices i
      left join paid_by_invoice pi on pi.invoice_id=i.id
      where i.property_id=p_property_id and i.lifecycle_status='ISSUED'
        and i.original_due_date<p_period_end
        and i.final_payment_deadline<v_today
        and i.invoice_amount>coalesce(pi.paid,0)
      group by i.stay_id
    ),
    base as (
      select
        s.id stay_id, o.full_name tenant_name, o.mobile, r.room_number, b.label bed_label,
        s.joining_date, s.planned_checkout, s.stay_type, s.agreed_rent,
        a.billing_model, a.id agreement_id,
        -- Period invoice aggregates
        coalesce(pi.period_rent,0) period_rent,
        coalesce(pi.period_paid,0) period_paid,
        coalesce(pi.period_outstanding,0) period_outstanding,
        coalesce(arr.previous_arrears,0) previous_arrears,
        coalesce(pi.period_outstanding,0)+coalesce(arr.previous_arrears,0) total_outstanding,
        coalesce(pi.unpaid_invoice_ids,'{}'::uuid[])
          || coalesce(arr.unpaid_invoice_ids,'{}'::uuid[]) unpaid_invoice_ids,
        lp.id invoice_id,
        lp.invoice_number invoice_number,
        lp.period_start period_start,
        lp.period_end period_end,
        coalesce(ov.overdue_outstanding,0) overdue_outstanding,
        -- Oldest unpaid deadline across period + arrears
        least(pi.earliest_unpaid_due, arr.oldest_arrear_due) oldest_unpaid_due,
        least(pi.earliest_unpaid_deadline, arr.oldest_arrear_deadline) oldest_unpaid_deadline,
        -- Overdue days: only non-zero when there are actually overdue invoices
        coalesce(ov.max_overdue_days,0) max_overdue_days,
        -- Billing/payment state
        case when a.id is null then 'BILLING_SETUP_REQUIRED'
          when lp.id is null then 'INVOICE_NOT_GENERATED' end billing_state,
        case
          when lp.id is null then null
          when pi.period_outstanding<=0 then 'PAID'
          when pi.period_paid>0 then 'PARTIAL'
          else 'UNPAID'
        end payment_progress,
        -- Deadline urgency based on oldest unpaid across all periods
        case
          when coalesce(pi.period_outstanding,0)+coalesce(arr.previous_arrears,0)<=0 then null
          when ov.overdue_outstanding>0 then 'OVERDUE'
          when least(pi.earliest_unpaid_due,arr.oldest_arrear_due) is not null
            and least(pi.earliest_unpaid_due,arr.oldest_arrear_due)<=v_today+coalesce(bs.due_soon_days,3)
            and least(pi.earliest_unpaid_due,arr.oldest_arrear_due)>v_today then 'DUE_SOON'
          when least(pi.earliest_unpaid_due,arr.oldest_arrear_due)=v_today then 'DUE_TODAY'
          when least(pi.earliest_unpaid_deadline,arr.oldest_arrear_deadline) is not null
            and least(pi.earliest_unpaid_deadline,arr.oldest_arrear_deadline)>=v_today
            and least(pi.earliest_unpaid_due,arr.oldest_arrear_due)<v_today then 'IN_GRACE_PERIOD'
          when least(pi.earliest_unpaid_due,arr.oldest_arrear_due)>v_today then 'UPCOMING'
          else null
        end deadline_urgency
      from public.tenant_stays s
      join public.tenant_onboardings o on o.id=s.onboarding_id
      left join public.tenant_bed_assignments ba on ba.stay_id=s.id and ba.ended_at is null
      left join public.property_beds b on b.id=ba.bed_id
      left join public.property_rooms r on r.id=b.room_id
      left join public.tenant_billing_agreements a on a.stay_id=s.id and a.status='ACTIVE'
      left join public.property_billing_settings bs on bs.property_id=s.property_id
      left join period_invoices pi on pi.stay_id=s.id
      left join latest_period_invoice lp on lp.stay_id=s.id
      left join arrears arr on arr.stay_id=s.id
      left join overdue_all ov on ov.stay_id=s.id
      where s.property_id=p_property_id
        and (s.status='ACTIVE' or exists(
          select 1 from public.tenant_rent_invoices i
          left join paid_by_invoice pi on pi.invoice_id=i.id
          where i.stay_id=s.id and i.lifecycle_status='ISSUED'
            and i.invoice_amount>coalesce(pi.paid,0)
        ))
        and (p_search is null or o.full_name ilike '%'||p_search||'%'
          or o.mobile ilike '%'||p_search||'%'
          or r.room_number ilike '%'||p_search||'%'
          or b.label ilike '%'||p_search||'%')
    ),
    filtered as (
      select * from base
      where p_status is null or p_status='ALL'
        or p_status=billing_state or p_status=payment_progress or p_status=deadline_urgency
        -- Outstanding/Overdue filters must include tenants with arrears even if current period is paid
        or (p_status='OUTSTANDING' and total_outstanding>0)
        or (p_status='OVERDUE' and overdue_outstanding>0)
    )
    select jsonb_build_object(
      'items', coalesce((
        select jsonb_agg(to_jsonb(f) order by f.tenant_name, f.stay_id)
        from (
          select * from filtered
          order by tenant_name, stay_id
          limit greatest(1,least(coalesce(p_limit,50),100))
          offset greatest(coalesce(p_offset,0),0)
        ) f
      ), '[]'::jsonb),
      'total', (select count(*) from filtered)
    )
  );
end $$;
revoke all on function public.rent_collection_cards_v1(uuid,date,date,text,text,integer,integer) from public,anon;
grant execute on function public.rent_collection_cards_v1(uuid,date,date,text,text,integer,integer) to authenticated;

create function public.rent_payment_preview_v1(p_stay_id uuid,p_invoice_ids uuid[],p_amount numeric)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare v_property uuid; v_remaining numeric:=p_amount; v_allocations jsonb:='[]'::jsonb;
v_invoice_ids uuid[]; v_selected_outstanding numeric:=0; v_remaining_balance numeric:=0;
v_partial boolean:=true; r record;
begin
  select property_id into v_property from public.tenant_stays where id=p_stay_id;
  if not found or not public._rent_owner_authorized(v_property) then raise exception 'Stay not found or owner access required' using errcode='42501'; end if;
  if p_amount is null or p_amount<=0 or p_amount<>round(p_amount,2) then raise exception 'Payment amount must be positive with at most two decimals'; end if;
  if p_invoice_ids is null or cardinality(p_invoice_ids)=0 then raise exception 'Select at least one invoice'; end if;
  v_invoice_ids:=array(select distinct x from unnest(p_invoice_ids) x order by x);
  if (select count(*) from public.tenant_rent_invoices
      where id=any(v_invoice_ids) and stay_id=p_stay_id and lifecycle_status='ISSUED')<>cardinality(v_invoice_ids)
    then raise exception 'Selected invoices do not belong to this stay'; end if;
  select coalesce((select partial_payments_enabled from public.property_billing_settings
    where property_id=v_property),true) into v_partial;
  for r in select i.id,i.invoice_number,greatest(0,i.invoice_amount-coalesce(a.paid,0)) outstanding
    from public.tenant_rent_invoices i
    left join (select a.invoice_id,sum(a.amount) paid from public.tenant_payment_allocations a
      join public.tenant_rent_payments p on p.id=a.payment_id where p.reversed_at is null group by a.invoice_id) a on a.invoice_id=i.id
    where i.stay_id=p_stay_id and i.id=any(v_invoice_ids) and i.lifecycle_status='ISSUED'
    order by i.period_start,i.id
  loop
    v_selected_outstanding:=v_selected_outstanding+r.outstanding;
    if v_remaining>0 and r.outstanding>0 then
      v_allocations:=v_allocations||jsonb_build_object('invoiceId',r.id,'invoiceNumber',r.invoice_number,
        'amount',least(v_remaining,r.outstanding));
      v_remaining:=v_remaining-least(v_remaining,r.outstanding);
    end if;
  end loop;
  if not v_partial and p_amount<>v_selected_outstanding then
    raise exception 'Partial payments are disabled for this property';
  end if;
  if v_remaining>0 then raise exception 'Payment exceeds selected outstanding balance'; end if;
  v_remaining_balance:=v_selected_outstanding-p_amount;
  return jsonb_build_object('allocations',v_allocations,'remainingBalance',v_remaining_balance);
end $$;
revoke all on function public.rent_payment_preview_v1(uuid,uuid[],numeric) from public,anon;
grant execute on function public.rent_payment_preview_v1(uuid,uuid[],numeric) to authenticated;

create function public.rent_record_payment_v1(p_stay_id uuid,p_invoice_ids uuid[],p_amount numeric,p_method text,
  p_received_date date,p_reference text,p_notes text,p_idempotency_key text,p_media_id uuid)
returns jsonb language plpgsql security definer set search_path='' as $$
declare v_property uuid; v_existing public.tenant_rent_payments%rowtype; v_payload jsonb;
v_payment uuid; v_remaining numeric:=p_amount; v_receipt text; v_invoice record; v_allocated numeric;
v_invoice_ids uuid[]; v_selected_outstanding numeric:=0; v_partial boolean:=true;
begin
  select property_id into v_property from public.tenant_stays where id=p_stay_id for update;
  if not found or not public._rent_owner_authorized(v_property) then raise exception 'Stay not found or owner access required' using errcode='42501'; end if;
  if p_method is null or p_method not in ('UPI','CASH','BANK_TRANSFER','CARD','OTHER')
    or p_received_date is null or p_received_date>timezone('Asia/Kolkata',now())::date
    or p_amount is null or p_amount<=0 or p_amount<>round(p_amount,2)
    or p_idempotency_key is null or char_length(p_idempotency_key) not between 8 and 100 then
    raise exception 'Invalid payment request';
  end if;
  if p_invoice_ids is null or cardinality(p_invoice_ids)=0 then raise exception 'Select at least one invoice'; end if;
  v_invoice_ids:=array(select distinct x from unnest(p_invoice_ids) x order by x);
  if (select count(*) from public.tenant_rent_invoices
      where id=any(v_invoice_ids) and stay_id=p_stay_id and lifecycle_status='ISSUED')<>cardinality(v_invoice_ids)
    then raise exception 'Selected invoices do not belong to this stay'; end if;
  v_payload:=jsonb_build_object('stayId',p_stay_id,'invoiceIds',to_jsonb(v_invoice_ids),'amount',p_amount,'method',p_method,
    'receivedDate',p_received_date,'reference',p_reference,'notes',p_notes,'mediaId',p_media_id);
  select * into v_existing from public.tenant_rent_payments
    where stay_id=p_stay_id and idempotency_key=p_idempotency_key for update;
  if found then
    if v_existing.idempotency_payload<>v_payload then raise exception 'Idempotency key reused with different payment data'; end if;
    return jsonb_build_object('paymentId',v_existing.id,'receiptNumber',v_existing.receipt_number,
      'status','RECOVERED','amount',v_existing.amount);
  end if;
  select coalesce((select partial_payments_enabled from public.property_billing_settings
    where property_id=v_property),true) into v_partial;
  for v_invoice in select i.* from public.tenant_rent_invoices i
    where i.stay_id=p_stay_id and i.id=any(v_invoice_ids) and i.lifecycle_status='ISSUED'
    order by i.period_start,i.id for update
  loop
    v_selected_outstanding:=v_selected_outstanding+greatest(0,v_invoice.invoice_amount-
      coalesce((select sum(a.amount) from public.tenant_payment_allocations a
        join public.tenant_rent_payments p on p.id=a.payment_id
        where a.invoice_id=v_invoice.id and p.reversed_at is null),0));
  end loop;
  if not v_partial and p_amount<>v_selected_outstanding then
    raise exception 'Partial payments are disabled for this property';
  end if;
  if p_amount>v_selected_outstanding then raise exception 'Payment exceeds selected outstanding balance'; end if;
  for v_invoice in select i.* from public.tenant_rent_invoices i
    where i.stay_id=p_stay_id and i.id=any(v_invoice_ids) and i.lifecycle_status='ISSUED'
    order by i.period_start,i.id for update
  loop
    v_allocated:=least(v_remaining,greatest(0,v_invoice.invoice_amount-
      coalesce((select sum(a.amount) from public.tenant_payment_allocations a
        join public.tenant_rent_payments p on p.id=a.payment_id
        where a.invoice_id=v_invoice.id and p.reversed_at is null),0)));
    if v_allocated>0 then
      if v_payment is null then
        v_receipt:=concat('PG-RCP-',nextval('public.rent_receipt_seq')::text);
        insert into public.tenant_rent_payments(property_id,stay_id,amount,method,received_date,reference,notes,
          receipt_number,idempotency_key,idempotency_payload,media_id,recorded_by)
        values(v_property,p_stay_id,p_amount,p_method,p_received_date,p_reference,p_notes,v_receipt,
          p_idempotency_key,v_payload,p_media_id,auth.uid()) returning id into v_payment;
      end if;
      insert into public.tenant_payment_allocations(payment_id,invoice_id,amount)
      values(v_payment,v_invoice.id,v_allocated);
      v_remaining:=v_remaining-v_allocated;
    end if;
  end loop;
  if v_remaining>0 then raise exception 'Payment exceeds selected outstanding balance'; end if;
  insert into public.tenant_billing_events(property_id,stay_id,actor_id,event,detail)
  values(v_property,p_stay_id,auth.uid(),'PAYMENT_RECORDED',
    jsonb_build_object('paymentId',v_payment,'amount',p_amount,'receiptNumber',v_receipt));
  return jsonb_build_object('paymentId',v_payment,'receiptNumber',v_receipt,'status','RECORDED','amount',p_amount);
end $$;
revoke all on function public.rent_record_payment_v1(uuid,uuid[],numeric,text,date,text,text,text,uuid) from public,anon;
grant execute on function public.rent_record_payment_v1(uuid,uuid[],numeric,text,date,text,text,text,uuid) to authenticated;

create function public.rent_reverse_payment_v1(p_payment_id uuid,p_reason text)
returns jsonb language plpgsql security definer set search_path='' as $$
declare v_payment public.tenant_rent_payments%rowtype; v_property uuid; v_stay uuid;
begin
  select property_id,stay_id into v_property,v_stay from public.tenant_rent_payments where id=p_payment_id;
  if not found or not public._rent_owner_authorized(v_property) then raise exception 'Payment not found or owner access required' using errcode='42501'; end if;
  perform 1 from public.tenant_stays where id=v_stay for update;
  select * into v_payment from public.tenant_rent_payments where id=p_payment_id for update;
  if p_reason is null or char_length(btrim(p_reason)) not between 3 and 500 then
    raise exception 'A reversal reason between 3 and 500 characters is required';
  end if;
  if v_payment.reversed_at is not null then raise exception 'Payment already reversed'; end if;
  update public.tenant_rent_payments set reversed_at=now(),reversed_by=auth.uid(),reversal_reason=btrim(p_reason)
    where id=p_payment_id;
  insert into public.tenant_billing_events(property_id,stay_id,actor_id,event,detail)
  values(v_payment.property_id,v_payment.stay_id,auth.uid(),'PAYMENT_REVERSED',
    jsonb_build_object('paymentId',p_payment_id,'reason',btrim(p_reason)));
  return jsonb_build_object('paymentId',p_payment_id,'status','REVERSED');
end $$;
revoke all on function public.rent_reverse_payment_v1(uuid,text) from public,anon;
grant execute on function public.rent_reverse_payment_v1(uuid,text) to authenticated;

create function public.rent_payment_history_v1(p_property_id uuid,p_from date,p_to date,p_search text,p_limit integer,p_offset integer,
  p_method text default null,p_reversal text default null,p_stay_id uuid default null)
returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
  if not public._rent_owner_authorized(p_property_id) then raise exception 'Owner access required' using errcode='42501'; end if;
  if p_from is null or p_to is null or p_to<p_from then raise exception 'Invalid payment history period'; end if;
  return (
    with filtered as (
      select p.id,p.property_id,p.stay_id,o.full_name tenant_name,p.amount,p.method,p.received_date,
        p.reference,p.notes,p.receipt_number,p.recorded_at,p.reversed_at,p.reversal_reason,p.media_id
      from public.tenant_rent_payments p
      join public.tenant_stays s on s.id=p.stay_id
      join public.tenant_onboardings o on o.id=s.onboarding_id
      where p.property_id=p_property_id and p.received_date>=p_from and p.received_date<p_to
        and (p_search is null or o.full_name ilike '%'||p_search||'%'
          or p.receipt_number ilike '%'||p_search||'%' or p.reference ilike '%'||p_search||'%')
        and (p_method is null or p.method=p_method)
        and (p_reversal is null or p_reversal='ALL'
          or (p_reversal='REVERSED' and p.reversed_at is not null)
          or (p_reversal='ACTIVE' and p.reversed_at is null))
        and (p_stay_id is null or p.stay_id=p_stay_id)
    )
    select jsonb_build_object(
      'items',coalesce((select jsonb_agg(to_jsonb(x) order by x.received_date desc,x.recorded_at desc,x.id desc)
        from (select * from filtered order by received_date desc,recorded_at desc,id desc
          limit greatest(1,least(coalesce(p_limit,50),100)) offset greatest(coalesce(p_offset,0),0)) x),'[]'::jsonb),
      'total',(select count(*) from filtered)
    )
  );
end $$;
revoke all on function public.rent_payment_history_v1(uuid,date,date,text,integer,integer,text,text,uuid) from public,anon;
grant execute on function public.rent_payment_history_v1(uuid,date,date,text,integer,integer,text,text,uuid) to authenticated;

create function public.rent_receipt_v1(p_payment_id uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare v_payment public.tenant_rent_payments%rowtype; v_tenant text; v_property_name text;
v_room text; v_bed text;
begin
  select * into v_payment from public.tenant_rent_payments where id=p_payment_id;
  if not found or not public._rent_owner_authorized(v_payment.property_id) then raise exception 'Payment not found or owner access required' using errcode='42501'; end if;
  select o.full_name,p.property_name,r.room_number,b.label
  into v_tenant,v_property_name,v_room,v_bed
  from public.tenant_stays s
  join public.tenant_onboardings o on o.id=s.onboarding_id
  join public.properties p on p.id=s.property_id
  left join public.tenant_bed_assignments ba on ba.stay_id=s.id and ba.ended_at is null
  left join public.property_beds b on b.id=ba.bed_id
  left join public.property_rooms r on r.id=b.room_id
  where s.id=v_payment.stay_id;
  return jsonb_build_object(
    'payment',jsonb_build_object(
      'id',v_payment.id,'property_id',v_payment.property_id,'stay_id',v_payment.stay_id,
      'tenant_name',v_tenant,'property_name',v_property_name,'room_number',v_room,'bed_label',v_bed,
      'amount',v_payment.amount,'method',v_payment.method,'received_date',v_payment.received_date,
      'reference',v_payment.reference,'notes',v_payment.notes,'receipt_number',v_payment.receipt_number,
      'recorded_at',v_payment.recorded_at,'reversed_at',v_payment.reversed_at,
      'reversal_reason',v_payment.reversal_reason,'media_id',v_payment.media_id),
    'allocations',(select coalesce(jsonb_agg(jsonb_build_object(
      'invoice_id',a.invoice_id,'amount',a.amount,'invoice_number',i.invoice_number,
      'period_start',i.period_start,'period_end',i.period_end) order by i.period_start,i.id),'[]'::jsonb)
      from public.tenant_payment_allocations a
      join public.tenant_rent_invoices i on i.id=a.invoice_id
      where a.payment_id=p_payment_id));
end $$;
revoke all on function public.rent_receipt_v1(uuid) from public,anon;
grant execute on function public.rent_receipt_v1(uuid) to authenticated;
