-- Read-only checks for the simplified stay-conversion contract.
select
  to_regclass('public.tenant_stay_conversion_requests') as conversion_requests,
  to_regclass('public.tenant_stay_conversion_events') as unexpected_legacy_events,
  to_regclass('public.tenant_billing_agreements_stay_id_key') as stay_id_unique_index;

select c.conname, pg_get_constraintdef(c.oid) as definition
from pg_constraint c
where c.conrelid = 'public.tenant_billing_agreements'::regclass
  and c.contype = 'u'
order by c.conname;

select c.relname, c.relrowsecurity
from pg_class c
where c.oid = to_regclass('public.tenant_stay_conversion_requests');

-- Each query below should return no rows.
select stay_id, count(*)
from public.tenant_billing_agreements
group by stay_id
having count(*) > 1;

select stay_id, count(*)
from public.tenant_stay_conversion_requests
where status in ('PENDING_TENANT', 'ACCEPTED')
group by stay_id
having count(*) > 1;

select r.id, r.status, r.source_agreement_id, r.execution_details ->> 'agreementId' executed_agreement_id
from public.tenant_stay_conversion_requests r
where r.status = 'EXECUTED'
  and r.execution_details ->> 'agreementId' is distinct from r.source_agreement_id::text;

select s.id, s.joining_date, s.stay_type_effective_date, s.days, s.planned_checkout
from public.tenant_stays s
where s.stay_type = 'DAILY'
  and (s.days is null or s.planned_checkout is null
    or s.planned_checkout <> coalesce(s.stay_type_effective_date, s.joining_date) + s.days);

select i.id, i.invoice_number, i.invoice_amount, sum(a.amount) active_allocations
from public.tenant_rent_invoices i
join public.tenant_payment_allocations a on a.invoice_id = i.id
join public.tenant_rent_payments p on p.id = a.payment_id and p.reversed_at is null
group by i.id
having sum(a.amount) > i.invoice_amount;

select x.stay_id, x.id first_invoice, y.id second_invoice
from public.tenant_rent_invoices x
join public.tenant_rent_invoices y
  on x.stay_id = y.stay_id and x.id < y.id
 and x.period_start < y.period_end and y.period_start < x.period_end
where x.lifecycle_status = 'ISSUED' and y.lifecycle_status = 'ISSUED'
limit 100;
