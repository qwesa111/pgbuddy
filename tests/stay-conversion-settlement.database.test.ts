import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { PGlite } from '../node_modules/.m43-test-tools/node_modules/@electric-sql/pglite/dist/index.js';

const migration = readFileSync(
  'supabase/migrations/20270129000000_simplified_stay_type_conversion.sql',
  'utf8',
);
const db = new PGlite();

await db.exec(`
create role anon;
create role authenticated;
create role service_role;
create schema auth;
create function auth.uid() returns uuid language sql stable as $$
  select nullif(current_setting('test.uid',true),'')::uuid
$$;
create table public.profiles(
  id uuid primary key,account_status text not null default 'ACTIVE',
  registration_status text not null default 'COMPLETED',
  full_name text not null default 'Test owner'
);
create table public.user_roles(user_id uuid not null,role text not null);
create table public.properties(
  id uuid primary key,owner_id uuid not null,property_name text not null,
  deleted_at timestamptz,approval_status text not null default 'APPROVED'
);
create table public.tenant_onboardings(id uuid primary key,full_name text not null);
create table public.tenant_stays(
  id uuid primary key,onboarding_id uuid not null,property_id uuid not null,user_id uuid,
  status text not null,joining_date date not null,planned_checkout date,
  stay_type text not null,days integer,base_rent numeric(12,2) not null,
  agreed_rent numeric(12,2) not null,discount numeric(12,2),
  security_deposit numeric(12,2),pricing_source text not null,terms jsonb not null,
  updated_at timestamptz not null default now(),
  unique(id,property_id),
  check((stay_type='MONTHLY' and days is null and planned_checkout is null)
    or (stay_type='DAILY' and days between 1 and 3650
      and planned_checkout=joining_date+days))
);
create table public.tenant_bed_assignments(
  id uuid primary key,stay_id uuid not null,property_id uuid not null,
  bed_id uuid not null,ended_at timestamptz
);
create unique index tenant_one_assignment_per_stay
  on public.tenant_bed_assignments(stay_id) where ended_at is null;
create table public.property_rooms(
  id uuid primary key,property_id uuid not null,room_number text,
  floor_id uuid,sharing_type_id uuid,status text not null default 'ACTIVE',
  archived_at timestamptz
);
create table public.property_beds(
  id uuid primary key,property_id uuid not null,room_id uuid not null,label text,
  status text not null,daily_rent numeric(12,2),monthly_rent numeric(12,2),
  archived_at timestamptz,security_deposit numeric(12,2)
);
create view public._property_bed_pricing as
  select b.id,b.property_id,b.room_id,r.room_number,b.label,
    r.floor_id,null::text floor_name,r.sharing_type_id,'Test sharing'::text sharing_name,
    b.archived_at,
    b.daily_rent effective_daily_rent,b.monthly_rent effective_monthly_rent,
    b.security_deposit effective_security_deposit,
    'BED'::text daily_source,'BED'::text monthly_source,
    case when b.status='OCCUPIED' then 'OCCUPIED' else b.status end effective_status
  from public.property_beds b join public.property_rooms r on r.id=b.room_id;
create table public.property_billing_settings(
  property_id uuid primary key,monthly_model text,fixed_billing_day integer,
  grace_days integer,proration_method text,daily_deadline_policy text,daily_deadline_date date
);
create table public.tenant_billing_agreements(
  id uuid primary key default gen_random_uuid(),
  stay_id uuid not null,property_id uuid not null,
  billing_model text not null,anchor_day smallint,agreed_rent numeric(12,2) not null,
  billing_start_date date not null,grace_days smallint not null,
  proration_method text not null,deadline_policy text not null,deadline_date date,
  effective_date date not null,status text not null default 'ACTIVE',
  terms_snapshot jsonb not null default '{}',created_by uuid not null,updated_by uuid not null,
  created_at timestamptz not null default now(),updated_at timestamptz not null default now(),
  constraint tenant_billing_agreements_stay_id_key unique(stay_id),
  unique(id,stay_id,property_id),
  foreign key(stay_id,property_id) references public.tenant_stays(id,property_id)
);
create table public.tenant_rent_invoices(
  id uuid primary key default gen_random_uuid(),invoice_number text not null unique,
  agreement_id uuid not null,stay_id uuid not null,property_id uuid not null,
  invoice_type text not null,billing_model text not null,period_start date not null,
  period_end date not null,chargeable_days integer not null,agreed_rent numeric(12,2) not null,
  discount_snapshot numeric(12,2) not null default 0,invoice_amount numeric(12,2) not null,
  original_due_date date not null,final_payment_deadline date not null,
  calculation_snapshot jsonb not null default '{}',lifecycle_status text not null default 'ISSUED',
  created_at timestamptz not null default now(),
  foreign key(agreement_id,stay_id,property_id)
    references public.tenant_billing_agreements(id,stay_id,property_id),
  check(period_end>period_start),check(final_payment_deadline>=original_due_date)
);
create unique index tenant_rent_invoice_period_unique
  on public.tenant_rent_invoices(agreement_id,period_start,period_end)
  where lifecycle_status='ISSUED';
create table public.tenant_rent_payments(
  id uuid primary key,property_id uuid not null,stay_id uuid not null,
  amount numeric(12,2) not null,reversed_at timestamptz
);
create table public.tenant_payment_allocations(
  id uuid primary key,payment_id uuid not null,invoice_id uuid not null,amount numeric(12,2) not null
);
create table public.tenant_billing_events(
  id bigint generated always as identity primary key,property_id uuid not null,
  stay_id uuid,agreement_id uuid,actor_id uuid,event text not null,detail jsonb not null
);
create table public.app_notifications(
  id uuid primary key default gen_random_uuid(),user_id uuid not null,target_role text not null,
  title text not null,body text not null,route text,category text,reference_type text,reference_id uuid
);
create unique index app_notifications_retry_unique
  on public.app_notifications(user_id,target_role,title,reference_type,reference_id)
  where reference_type is not null and reference_id is not null;
create function public._rent_owner_authorized(p_property_id uuid) returns boolean
language sql stable security definer set search_path=pg_catalog,public,auth as $$
  select exists(select 1 from public.properties p
    where p.id=p_property_id and p.owner_id=auth.uid())
$$;
create function public._rent_anchor_on_or_after(p_date date,p_anchor integer)
returns date language plpgsql immutable as $$
declare candidate date;
begin
  candidate:=make_date(extract(year from p_date)::integer,
    extract(month from p_date)::integer,
    least(p_anchor,extract(day from (date_trunc('month',p_date)+interval '1 month - 1 day'))::integer));
  if candidate<p_date then
    candidate:=make_date(extract(year from p_date+interval '1 month')::integer,
      extract(month from p_date+interval '1 month')::integer,
      least(p_anchor,extract(day from (date_trunc('month',p_date+interval '1 month')+interval '1 month - 1 day'))::integer));
  end if;
  return candidate;
end $$;
create function public._rent_next_anchor(p_date date,p_anchor integer)
returns date language sql immutable as $$
  select public._rent_anchor_on_or_after(p_date+1,p_anchor)
$$;
create function public._rent_fixed_first(p_date date,p_anchor integer)
returns date language sql immutable as $$
  select public._rent_anchor_on_or_after(p_date,p_anchor)
$$;
create function public._rent_first_invoice_period(
  p_model text,p_anchor integer,p_proration_method text,p_effective_date date,
  p_agreed_rent numeric,p_planned_checkout date
) returns record language plpgsql immutable as $$
declare v_end date; v_days integer; v_amount numeric(12,2); v_type text; v_result record;
begin
  v_end:=public._rent_anchor_on_or_after(p_effective_date,p_anchor);
  if v_end=p_effective_date then v_end:=public._rent_next_anchor(v_end,p_anchor); end if;
  v_days:=v_end-p_effective_date;
  v_amount:=case when p_effective_date=public._rent_anchor_on_or_after(p_effective_date,p_anchor)
    then p_agreed_rent else round(p_agreed_rent*v_days/30,2) end;
  v_type:=case when v_amount=p_agreed_rent then 'MONTHLY_FULL' else 'MONTHLY_PRORATED' end;
  select p_effective_date as period_start,v_end as period_end,
    v_days as chargeable_days,v_amount as amount,v_type as invoice_type into v_result;
  return v_result;
end $$;
`);

const query = async <T>(sql: string, params: unknown[] = []) => {
  const result = await db.query<T>(sql, params);
  return result.rows;
};
const today = (await query<{ today: string }>(
  "select timezone('Asia/Kolkata',now())::date::text today",
))[0].today;
const dateOffset = (value: string, days: number) => {
  const date = new Date(`${value}T00:00:00Z`);
  date.setUTCDate(date.getUTCDate() + days);
  return date.toISOString().slice(0, 10);
};
const ownerId = crypto.randomUUID();
const tenantDailyId = crypto.randomUUID();
const tenantMonthlyId = crypto.randomUUID();
const propertyId = crypto.randomUUID();
const roomId = crypto.randomUUID();
const bedId = crypto.randomUUID();
const dailyStayId = crypto.randomUUID();
const monthlyStayId = crypto.randomUUID();
const dailyOnboardingId = crypto.randomUUID();
const monthlyOnboardingId = crypto.randomUUID();
const dailyAgreementId = crypto.randomUUID();
const monthlyAgreementId = crypto.randomUUID();
const dailyInvoiceId = crypto.randomUUID();

await db.query("insert into public.profiles(id) values($1),($2),($3)", [ownerId, tenantDailyId, tenantMonthlyId]);
await db.query("insert into public.user_roles(user_id,role) values($1,'OWNER'),($2,'TENANT'),($3,'TENANT')", [ownerId, tenantDailyId, tenantMonthlyId]);
await db.query("insert into public.properties(id,owner_id,property_name) values($1,$2,'Test PG')", [propertyId, ownerId]);
await db.query("insert into public.tenant_onboardings(id,full_name) values($1,'Daily tenant'),($2,'Monthly tenant')", [dailyOnboardingId, monthlyOnboardingId]);
await db.query("insert into public.property_rooms(id,property_id,room_number) values($1,$2,'101')", [roomId, propertyId]);
await db.query("insert into public.property_beds(id,property_id,room_id,label,status,daily_rent,monthly_rent) values($1,$2,$3,'A','OCCUPIED',400,10000)", [bedId, propertyId, roomId]);
await db.query("insert into public.property_billing_settings values($1,'JOINING_DATE',null,5,'ACTUAL_CALENDAR','JOINING_DATE',null)", [propertyId]);
await db.query(
  "insert into public.tenant_stays(id,onboarding_id,property_id,user_id,status,joining_date,planned_checkout,stay_type,days,base_rent,agreed_rent,discount,security_deposit,pricing_source,terms) values($1,$2,$3,$4,'ACTIVE',$5,$6,'DAILY',5,500,450,50,1000,'BED',$7)",
  [dailyStayId, dailyOnboardingId, propertyId, tenantDailyId, dateOffset(today, -5), today, { stayType: 'DAILY' }],
);
await db.query(
  "insert into public.tenant_stays(id,onboarding_id,property_id,user_id,status,joining_date,planned_checkout,stay_type,days,base_rent,agreed_rent,discount,security_deposit,pricing_source,terms) values($1,$2,$3,$4,'ACTIVE',$5,null,'MONTHLY',null,10000,9500,500,2000,'BED',$6)",
  [monthlyStayId, monthlyOnboardingId, propertyId, tenantMonthlyId, dateOffset(today, -100), { stayType: 'MONTHLY' }],
);
await db.query(
  "insert into public.tenant_bed_assignments values($1,$2,$3,$4,null),($5,$6,$3,$4,null)",
  [crypto.randomUUID(), dailyStayId, propertyId, bedId, crypto.randomUUID(), monthlyStayId],
);
await db.query(
  "insert into public.tenant_billing_agreements(id,stay_id,property_id,billing_model,anchor_day,agreed_rent,billing_start_date,grace_days,proration_method,deadline_policy,deadline_date,effective_date,status,terms_snapshot,created_by,updated_by) values ($1,$2,$3,'DAILY',null,450,$4,5,'ACTUAL_CALENDAR','JOINING_DATE',null,$4,'ACTIVE',$5,$6,$6),($7,$8,$3,'MONTHLY_JOINING_DATE',$9,9500,$10,5,'ACTUAL_CALENDAR','JOINING_DATE',null,$11,'ACTIVE',$12,$6,$6)",
  [
    dailyAgreementId, dailyStayId, propertyId, dateOffset(today, -5), { baseRent: 500 },
    ownerId, monthlyAgreementId, monthlyStayId, Number(today.slice(8, 10)),
    today, today, { baseRent: 10000 },
  ],
);
await db.query(
  "insert into public.tenant_rent_invoices(id,invoice_number,agreement_id,stay_id,property_id,invoice_type,billing_model,period_start,period_end,chargeable_days,agreed_rent,discount_snapshot,invoice_amount,original_due_date,final_payment_deadline) values($1,'OLD-DAILY',$2,$3,$4,'DAILY_STAY','DAILY',$5,$6,5,450,50,2250,$5,$6)",
  [dailyInvoiceId, dailyAgreementId, dailyStayId, propertyId, dateOffset(today, -5), today],
);

const setActor = (id: string) => db.query("select set_config('test.uid',$1,false)", [id]);
const rpc = async <T>(name: string, params: unknown[]) => (
  await query<{ value: T }>(`select public.${name}(${params.map((_, index) => `$${index + 1}`).join(',')}) value`, params)
)[0].value;

// Load the real shared calendar/proration implementation and dependencies.
const foundation = readFileSync('supabase/migrations/20261226000000_rent_billing_foundation.sql','utf8');
const helperStart = foundation.indexOf('create function public._rent_actual_proration(');
await db.exec(foundation.slice(helperStart, foundation.indexOf('$$;',helperStart)+3));
const billing = readFileSync('supabase/migrations/20270104000000_tenant_onboarding_regression_fix.sql','utf8');
await db.exec(billing.slice(billing.indexOf('create or replace function public._rent_first_invoice_period('), billing.indexOf('revoke all on function public._rent_first_invoice_period')));
await db.exec(`
alter table public.tenant_billing_events add column invoice_id uuid;
create table public.tenant_transfer_requests(id uuid,stay_id uuid,status text);
create table public.tenant_checkout_requests(id uuid,stay_id uuid,status text);
create table public.property_floors(id uuid);
create table public.property_sharing_types(
  id uuid primary key,property_id uuid,active boolean not null default true,
  archived_at timestamptz
);
create table public.tenant_mutation_requests(id uuid);
create function public._tenant_terms(uuid,uuid,jsonb,boolean)
returns jsonb language sql as $$ select $3 $$;
create function public._transfer_quote_v1(p_stay uuid,p_bed uuid,p_rent numeric,p_date date)
returns jsonb language plpgsql as $$
declare s public.tenant_stays; t jsonb;
begin
  select * into s from public.tenant_stays where id=p_stay;
  t:=public._tenant_terms(s.property_id,p_bed,jsonb_build_object('joiningDate',s.joining_date,'stayType',s.stay_type,'days',s.days,'agreedRent',p_rent::text),true);
  return t;
end $$;
create function public._execute_tenant_transfer_v1(uuid)
returns jsonb language plpgsql as $$
declare s public.tenant_stays; r record; current_terms jsonb;
begin
  select * into s from public.tenant_stays limit 1;
  current_terms:=public._tenant_terms(s.property_id,s.id,
  jsonb_build_object('joiningDate',s.joining_date,'stayType',s.stay_type,
   'days',s.days,'agreedRent',r.proposed_agreed_rent::text),true);
  return current_terms;
end $$;
create function public._owner_tenant_transfer_m51_v1(
  p_stay_id uuid,p_bed_id uuid,p_agreed_rent numeric,p_effective_date date,
  p_reason text,p_notes text,p_idempotency_key text
)
returns jsonb language plpgsql as $$
declare v_stay public.tenant_stays; v_terms jsonb;
begin
  select * into v_stay from public.tenant_stays where id=p_stay_id;
  v_terms:=public._tenant_terms(v_stay.property_id,p_bed_id,jsonb_build_object(
    'joiningDate',v_stay.joining_date,'stayType',v_stay.stay_type,
    'days',v_stay.days,'agreedRent',p_agreed_rent::text),true);
  return v_terms;
end $$;
`);
const transferSharingId = crypto.randomUUID();
const transferRoomId = crypto.randomUUID();
const transferBedId = crypto.randomUUID();
await db.query('insert into property_sharing_types(id,property_id) values($1,$2)',[transferSharingId,propertyId]);
await db.query(`insert into property_rooms(id,property_id,room_number,sharing_type_id)
  values($1,$2,'102',$3)`,[transferRoomId,propertyId,transferSharingId]);
await db.query(`insert into property_beds(id,property_id,room_id,label,status,daily_rent,monthly_rent,security_deposit)
  values($1,$2,$3,'B','AVAILABLE',400,10000,1000)`,[transferBedId,propertyId,transferRoomId]);
await db.exec(migration);

const convertedDailyTerms = (await query<{ terms: any }>(
  `select public._tenant_terms($1,$2,$3,true) terms`,
  [propertyId,transferBedId,{
    joiningDate:dateOffset(today,-100),stayType:'DAILY',days:10,
    stayTypeEffectiveDate:dateOffset(today,-5),agreedRent:'350',
  }],
))[0].terms;
assert.equal(convertedDailyTerms.joiningDate,dateOffset(today,-100));
assert.equal(convertedDailyTerms.days,10);
assert.equal(convertedDailyTerms.stayTypeEffectiveDate,dateOffset(today,-5));
assert.equal(convertedDailyTerms.plannedCheckout,dateOffset(today,5));
for (const signature of [
  '_transfer_quote_v1(uuid,uuid,numeric,date)',
  '_execute_tenant_transfer_v1(uuid)',
  '_owner_tenant_transfer_m51_v1(uuid,uuid,numeric,date,text,text,text)',
]) {
  const definition=(await query<{ definition: string }>(
    "select pg_get_functiondef($1::regprocedure) definition",[signature],
  ))[0].definition;
  assert.match(definition,/stayTypeEffectiveDate/);
}

const preview = (stay: string, date = today, days = 10, discount = 50, collection = dateOffset(date, 5)) =>
  rpc<any>('owner_preview_stay_conversion_v2', [stay, date, days, discount, 'CUSTOM_DATE', collection, 'Change agreed with tenant', 2, 31]);
const propose = (stay: string, quote: any, key = crypto.randomUUID()) =>
  rpc<any>('owner_request_stay_conversion_v2', [stay, quote.effectiveDate, quote.proposedStay.dailyDurationDays || 10,
    quote.proposedStay.discount, 'CUSTOM_DATE', quote.proposedStay.deadlineDate || dateOffset(quote.effectiveDate, 5),
    'Change agreed with tenant', key, 2, 31, quote.proposedStay]);

try {
  await setActor(ownerId);
  // Boundary daily -> monthly, independent recurring collection day.
  const quote = await preview(dailyStayId, today, 10, 500);
  assert.equal(quote.proposedStay.collectionDay, 31);
  assert.equal(quote.proposedStay.monthlyBillingPeriod.periodStart, today);
  const request = await propose(dailyStayId, quote);
  await setActor(tenantMonthlyId);
  await assert.rejects(() => rpc('tenant_accept_stay_conversion_v2', [request.requestId, 1]), /tenant access/i);
  await setActor(tenantDailyId);
  await assert.rejects(() => rpc('tenant_accept_stay_conversion_v2', [request.requestId, 99]), /version/);
  const accepted = await rpc<any>('tenant_accept_stay_conversion_v2', [request.requestId, 1]);
  assert.equal(accepted.status, 'EXECUTED');
  assert.equal((await rpc<any>('tenant_accept_stay_conversion_v2', [request.requestId, 1])).status, 'EXECUTED');
  const converted = (await query<any>('select * from tenant_stays where id=$1', [dailyStayId]))[0];
  assert.equal(converted.stay_type, 'MONTHLY');
  assert.equal(converted.planned_checkout, null);
  assert.equal((await query<any>('select joining_date::text d from tenant_stays where id=$1', [dailyStayId]))[0].d, dateOffset(today, -5));
  const newAgreement = (await query<any>("select * from tenant_billing_agreements where stay_id=$1 and status='ACTIVE'", [dailyStayId]))[0];
  assert.equal(newAgreement.id, dailyAgreementId);
  assert.equal((await query<any>('select count(*)::int n from tenant_billing_agreements where stay_id=$1', [dailyStayId]))[0].n, 1);
  assert.equal(newAgreement.collection_day, 31);
  assert.equal((await query<any>('select lifecycle_status from tenant_rent_invoices where id=$1', [dailyInvoiceId]))[0].lifecycle_status, 'ISSUED');
  assert.equal((await query<any>("select to_regclass('public.tenant_stay_conversion_events') is null as no_events"))[0].no_events, true);
  // Date clamping uses the existing shared helper, including leap years.
  for (const [date, expected] of [['2028-02-01','2028-02-29'],['2027-02-01','2027-02-28'],['2027-04-01','2027-04-30']]) {
    assert.equal((await query<any>('select _rent_anchor_on_or_after($1::date,31)::text d', [date]))[0].d, expected);
  }

  await setActor(ownerId);
  // Mid-cycle monthly settlement with a real partial payment preserved verbatim.
  await db.query("update tenant_billing_agreements set effective_date=$2,billing_start_date=$2,proration_method='STANDARD_30' where id=$1", [monthlyAgreementId, dateOffset(today, -10)]);
  const oldInvoice = crypto.randomUUID(), payment = crypto.randomUUID();
  await db.query(`insert into tenant_rent_invoices(id,invoice_number,agreement_id,stay_id,property_id,invoice_type,billing_model,period_start,period_end,chargeable_days,agreed_rent,invoice_amount,original_due_date,final_payment_deadline)
    values($1,'MONTHLY-SOURCE',$2,$3,$4,'MONTHLY_FULL','MONTHLY_JOINING_DATE',$5,$6,30,9500,9500,$5,$5)`,
  [oldInvoice,monthlyAgreementId,monthlyStayId,propertyId,dateOffset(today,-10),dateOffset(today,20)]);
  await db.query('insert into tenant_rent_payments values($1,$2,$3,1000,null)', [payment,propertyId,monthlyStayId]);
  await db.query('insert into tenant_payment_allocations values($1,$2,$3,1000)', [crypto.randomUUID(),payment,oldInvoice]);
  const paymentsBefore = await query('select * from tenant_rent_payments order by id');
  const allocationsBefore = await query('select * from tenant_payment_allocations order by id');
  const assignmentsBefore = await query('select * from tenant_bed_assignments order by id');
  const monthlyQuote = await preview(monthlyStayId);
  assert.equal(monthlyQuote.proposedStay.dailyTotal, 3500);
  assert.equal(monthlyQuote.proposedStay.plannedCheckout, dateOffset(today,10));
  assert.equal(monthlyQuote.proposedStay.originalDueDate, dateOffset(today,5));
  assert.equal(monthlyQuote.proposedStay.finalPaymentDeadline, dateOffset(today,7));
  assert.equal(monthlyQuote.proposedStay.settlement.invoices[0].revisedAmount, 3166.67);
  const key=crypto.randomUUID();
  const monthlyRequest=await propose(monthlyStayId,monthlyQuote,key);
  assert.equal((await propose(monthlyStayId,monthlyQuote,key)).requestId,monthlyRequest.requestId);
  await assert.rejects(() => db.query("insert into tenant_checkout_requests values($1,$2,'PENDING')", [crypto.randomUUID(),monthlyStayId]), /open stay conversion/);
  await assert.rejects(() => db.query('update tenant_stay_conversion_requests set effective_date=effective_date+1 where id=$1',[monthlyRequest.requestId]), /immutable/);
  await setActor(tenantMonthlyId);
  assert.equal((await rpc<any>('tenant_accept_stay_conversion_v2',[monthlyRequest.requestId,1])).status,'EXECUTED');
  assert.deepEqual(await query('select * from tenant_rent_payments order by id'),paymentsBefore);
  assert.deepEqual(await query('select * from tenant_payment_allocations order by id'),allocationsBefore);
  assert.deepEqual(await query('select * from tenant_bed_assignments order by id'),assignmentsBefore);
  const daily=(await query<any>('select days,joining_date::text joining,planned_checkout::text checkout from tenant_stays where id=$1',[monthlyStayId]))[0];
  assert.equal(daily.days,10); assert.equal(daily.joining,dateOffset(today,-100)); assert.equal(daily.checkout,dateOffset(today,10));
  assert.equal((await query<any>('select id from tenant_billing_agreements where stay_id=$1',[monthlyStayId]))[0].id,monthlyAgreementId);
  assert.equal((await query<any>('select count(*)::int n from tenant_billing_agreements where stay_id=$1',[monthlyStayId]))[0].n,1);
  assert.equal(Number((await query<any>('select invoice_amount from tenant_rent_invoices where id=$1',[oldInvoice]))[0].invoice_amount),3166.67);
  assert.equal((await query<any>(`select count(*)::int n from tenant_rent_invoices x join tenant_rent_invoices y on x.stay_id=y.stay_id and x.id<y.id
    and x.period_start<y.period_end and y.period_start<x.period_end where x.lifecycle_status='ISSUED' and y.lifecycle_status='ISSUED'`))[0].n,0);
  assert.equal((await rpc<any>('process_scheduled_stay_conversions_v1',[100])).processed,0);

  // Scheduled daily -> monthly preserves current stay until execution.
  await setActor(ownerId);
  const future=await preview(monthlyStayId,dateOffset(today,5),10,500);
  const staleInvoiceProposal=await propose(monthlyStayId,future);
  const addedInvoice=crypto.randomUUID();
  const addedInvoiceStart=dateOffset(today,-20);
  const addedInvoiceEnd=dateOffset(today,-10);
  await db.query(`insert into tenant_rent_invoices(
    id,invoice_number,agreement_id,stay_id,property_id,invoice_type,billing_model,
    period_start,period_end,chargeable_days,agreed_rent,discount_snapshot,
    invoice_amount,original_due_date,final_payment_deadline
  ) values($1,'CONSENT-HISTORY-ADDED',$2,$3,$4,'MONTHLY_PRORATED',
    'MONTHLY_JOINING_DATE',$5,$6,10,9500,500,3166.67,$5,$5)`,
  [addedInvoice,monthlyAgreementId,monthlyStayId,propertyId,addedInvoiceStart,addedInvoiceEnd]);
  await setActor(tenantMonthlyId);
  await assert.rejects(
    () => rpc('tenant_accept_stay_conversion_v2',[staleInvoiceProposal.requestId,staleInvoiceProposal.requestVersion]),
    /Existing invoice financial terms changed/,
  );
  await setActor(ownerId);
  await rpc('owner_cancel_stay_conversion_v1',[staleInvoiceProposal.requestId,'Invoice changed']);
  const refreshedQuote=await preview(monthlyStayId,dateOffset(today,5),10,500);
  const scheduled=await propose(monthlyStayId,refreshedQuote);
  await db.query('update tenant_rent_invoices set invoice_amount=invoice_amount+1 where id=$1',[addedInvoice]);
  await setActor(tenantMonthlyId);
  await assert.rejects(
    () => rpc('tenant_accept_stay_conversion_v2',[scheduled.requestId,scheduled.requestVersion]),
    /Existing invoice financial terms changed/,
  );
  await setActor(ownerId);
  await db.query('update tenant_rent_invoices set invoice_amount=invoice_amount-1 where id=$1',[addedInvoice]);
  await setActor(tenantMonthlyId);
  assert.equal((await rpc<any>('tenant_accept_stay_conversion_v2',[scheduled.requestId,scheduled.requestVersion])).status,'ACCEPTED');
  assert.equal((await query<any>('select stay_type from tenant_stays where id=$1',[monthlyStayId]))[0].stay_type,'DAILY');
  assert.equal((await rpc<any>('process_scheduled_stay_conversions_v1',[100])).processed,0);
  await setActor(ownerId);
  await rpc('owner_cancel_stay_conversion_v1',[scheduled.requestId,'Cancelled']);
  const rejectRequest=await propose(monthlyStayId,refreshedQuote);
  await setActor(tenantMonthlyId);
  await rpc('tenant_reject_stay_conversion_v1',[rejectRequest.requestId,'Prefer daily']);
  assert.equal((await query<any>('select stay_type from tenant_stays where id=$1',[monthlyStayId]))[0].stay_type,'DAILY');

  // Excess allocation blocks settlement without reversing received cash.
  await setActor(ownerId);
  const dailyCurrent=(await query<any>("select id from tenant_rent_invoices where stay_id=$1 and billing_model='DAILY' and lifecycle_status='ISSUED'",[monthlyStayId]))[0].id;
  await db.query('insert into tenant_rent_payments values($1,$2,$3,3500,null)',[crypto.randomUUID(),propertyId,monthlyStayId]);
  const fullPayment=(await query<any>('select id from tenant_rent_payments where amount=3500'))[0].id;
  await db.query('insert into tenant_payment_allocations values($1,$2,$3,3500)',[crypto.randomUUID(),fullPayment,dailyCurrent]);
  await assert.rejects(()=>preview(monthlyStayId,dateOffset(today,5),10,500),/Conversion is blocked/);
  await assert.rejects(()=>preview(monthlyStayId,dateOffset(today,-1)),/precede today/);
  await assert.rejects(()=>preview(monthlyStayId,dateOffset(today,11)),/planned checkout/);
  await assert.rejects(()=>preview(dailyStayId,today,2,50,dateOffset(today,3)),/collection date/);
  // A due scheduled conversion with historical daily rate segments. This fixture
  // represents consent recorded yesterday; no wall-clock mocking or hosted SQL.
  const scheduledStay=crypto.randomUUID(), scheduledAgreement=crypto.randomUUID(), scheduledInvoice=crypto.randomUUID();
  await db.query(`insert into tenant_stays(id,onboarding_id,property_id,user_id,status,joining_date,planned_checkout,stay_type,days,base_rent,agreed_rent,discount,security_deposit,pricing_source,terms)
    values($1,$2,$3,$4,'ACTIVE',$5,$6,'DAILY',10,400,200,200,1000,'BED','{}')`,
  [scheduledStay,crypto.randomUUID(),propertyId,tenantDailyId,dateOffset(today,-5),dateOffset(today,5)]);
  await db.query('insert into tenant_bed_assignments values($1,$2,$3,$4,null)',[crypto.randomUUID(),scheduledStay,propertyId,bedId]);
  await db.query(`insert into tenant_billing_agreements(id,stay_id,property_id,billing_model,agreed_rent,billing_start_date,grace_days,proration_method,deadline_policy,effective_date,created_by,updated_by)
    values($1,$2,$3,'DAILY',200,$4,2,'ACTUAL_CALENDAR','JOINING_DATE',$4,$5,$5)`,[scheduledAgreement,scheduledStay,propertyId,dateOffset(today,-5),ownerId]);
  const segments={rateSegments:[{startDate:dateOffset(today,-5),endDate:dateOffset(today,-2),dailyRate:100},{startDate:dateOffset(today,-2),endDate:dateOffset(today,5),dailyRate:200}]};
  await db.query(`insert into tenant_rent_invoices(id,invoice_number,agreement_id,stay_id,property_id,invoice_type,billing_model,period_start,period_end,chargeable_days,agreed_rent,invoice_amount,original_due_date,final_payment_deadline,calculation_snapshot)
    values($1,'SEGMENTED',$2,$3,$4,'DAILY_STAY','DAILY',$5,$6,10,200,1700,$5,$5,$7)`,
  [scheduledInvoice,scheduledAgreement,scheduledStay,propertyId,dateOffset(today,-5),dateOffset(today,5),segments]);
  const scheduledQuote=await preview(scheduledStay,today,10,500);
  assert.equal(scheduledQuote.proposedStay.settlement.invoices[0].revisedAmount,700);
  const due=await propose(scheduledStay,scheduledQuote);
  await db.query(`update tenant_stay_conversion_requests set status='ACCEPTED',
    tenant_approval_status='ACCEPTED',tenant_consented_by=$2,
    tenant_consented_at=now()-interval '1 day',accepted_at=now()-interval '1 day',
    consent_version=request_version where id=$1`,[due.requestId,tenantDailyId]);
  const laterPayment=crypto.randomUUID();
  await db.query('insert into tenant_rent_payments values($1,$2,$3,500,null)',[laterPayment,propertyId,scheduledStay]);
  await db.query('insert into tenant_payment_allocations values($1,$2,$3,500)',[crypto.randomUUID(),laterPayment,scheduledInvoice]);
  assert.equal((await rpc<any>('process_scheduled_stay_conversions_v1',[100])).processed,1);
  assert.equal((await rpc<any>('process_scheduled_stay_conversions_v1',[100])).processed,0);
  assert.equal(Number((await query<any>('select amount from tenant_rent_payments where id=$1',[laterPayment]))[0].amount),500);
  const settled=(await query<any>('select invoice_amount,calculation_snapshot from tenant_rent_invoices where id=$1',[scheduledInvoice]))[0];
  assert.equal(Number(settled.invoice_amount),700);
  assert.equal(settled.calculation_snapshot.rateSegments.length,2);

  // A later monthly invoice uses the independent collection day through the
  // same trigger used by the unchanged recurring generator.
  const target=(await query<any>("select * from tenant_billing_agreements where stay_id=$1 and status='ACTIVE'",[scheduledStay]))[0];
  const nextStart=(await query<any>('select max(period_end)::text d from tenant_rent_invoices where agreement_id=$1',[target.id]))[0].d;
  const nextEnd=(await query<any>('select _rent_next_anchor($1::date,$2)::text d',[nextStart,target.anchor_day]))[0].d;
  await db.query(`insert into tenant_rent_invoices(invoice_number,agreement_id,stay_id,property_id,invoice_type,billing_model,period_start,period_end,chargeable_days,agreed_rent,invoice_amount,original_due_date,final_payment_deadline)
    values('NEXT-MONTH',$1,$2,$3,'MONTHLY_FULL','MONTHLY_JOINING_DATE',$4,$5,($5::date-$4::date),9500,9500,$4,$4)`,[target.id,scheduledStay,propertyId,nextStart,nextEnd]);
  assert.equal((await query<any>("select original_due_date::text d from tenant_rent_invoices where invoice_number='NEXT-MONTH'"))[0].d,
    (await query<any>('select _rent_anchor_on_or_after($1::date,31)::text d',[nextStart]))[0].d);

  // Changed pricing blocks a scheduled execution atomically, retaining source.
  const changed=await preview(dailyStayId,today,2,50,today);
  const blocked=await rpc<any>('owner_request_stay_conversion_v2',[dailyStayId,today,2,50,'CUSTOM_DATE',today,'Change agreed with tenant',crypto.randomUUID(),2,31,changed.proposedStay]);
  await db.query("update tenant_stay_conversion_requests set status='ACCEPTED',tenant_approval_status='ACCEPTED',tenant_consented_by=$2,tenant_consented_at=now(),accepted_at=now(),consent_version=request_version where id=$1",[blocked.requestId,tenantDailyId]);
  await db.query('update property_beds set daily_rent=450 where id=$1',[bedId]);
  const beforeFailure=await query('select * from tenant_rent_invoices order by id');
  assert.equal((await rpc<any>('process_scheduled_stay_conversions_v1',[100])).items[0].status,'BLOCKED');
  assert.deepEqual(await query('select * from tenant_rent_invoices order by id'),beforeFailure);
  assert.equal((await query<any>('select stay_type from tenant_stays where id=$1',[dailyStayId]))[0].stay_type,'MONTHLY');
  await db.query('update property_beds set daily_rent=400 where id=$1',[bedId]);

  // Missed-date fixture: request terms are immutable, so insert an historical
  // request instead of rewriting an existing request to simulate downtime.
  const missedId=crypto.randomUUID();
  await db.query(`insert into tenant_stay_conversion_requests
    select (jsonb_populate_record(null::tenant_stay_conversion_requests,to_jsonb(r)||
      jsonb_build_object('id',$1::uuid,'effective_date',$2::date,'request_version',99,
        'status','ACCEPTED','tenant_approval_status','ACCEPTED',
        'idempotency_key',$3::text,'tenant_consented_by',r.tenant_user_id,
        'tenant_consented_at',now()-interval '2 days',
        'accepted_at',now()-interval '2 days','consent_version',99))).*
    from tenant_stay_conversion_requests r where r.id=$4`,
  [missedId,dateOffset(today,-1),crypto.randomUUID(),blocked.requestId]);
  assert.equal((await rpc<any>('process_scheduled_stay_conversions_v1',[100])).items[0].status,'BLOCKED');
  assert.match((await query<any>('select execution_details from tenant_stay_conversion_requests where id=$1',[missedId]))[0].execution_details.error,/missed/);
  const expiredId=crypto.randomUUID();
  await db.query(`insert into tenant_stay_conversion_requests
    select (jsonb_populate_record(null::tenant_stay_conversion_requests,to_jsonb(r)||
      jsonb_build_object('id',$1::uuid,'effective_date',$2::date,'request_version',100,
        'status','PENDING_TENANT','tenant_approval_status','PENDING',
        'idempotency_key',$3::text,'tenant_consented_by',null,'tenant_consented_at',null,
        'accepted_at',null,'consent_version',null,'reviewed_by',null,'reviewed_at',null,
        'executed_at',null,'execution_details','{}'::jsonb))).*
    from tenant_stay_conversion_requests r where r.id=$4`,
  [expiredId,dateOffset(today,-1),crypto.randomUUID(),blocked.requestId]);
  await setActor(tenantDailyId);
  await assert.rejects(()=>rpc('tenant_accept_stay_conversion_v2',[expiredId,100]),/expired/);
  // Exercise the unchanged M60/M59 invoice-revision operation against a new
  // converted agreement. This is not the conversion settlement formula.
  const m60=readFileSync('supabase/migrations/20270127000000_transfer_rent_invoice_synchronization.sql','utf8');
  const revisionStart=m60.indexOf('create or replace function public._rent_apply_current_invoice_revision_v1(');
  await db.exec(m60.slice(revisionStart,m60.indexOf('$$;',revisionStart)+3));
  await setActor(ownerId);
  await db.query('update tenant_billing_agreements set agreed_rent=9000 where id=$1',[target.id]);
  await db.query('update tenant_stays set agreed_rent=9000 where id=$1',[scheduledStay]);
  const revised=await rpc<any>('_rent_apply_current_invoice_revision_v1',[scheduledStay,target.id,today,9000,'Agreed rent revision']);
  assert.equal(revised.status,'REVISED');
  assert.equal(revised.revisedInvoiceAmount,9000);
  const actualQuote=await preview(dailyStayId,dateOffset(today,5),2,50,dateOffset(today,5));
  let expectedActual=0;
  for(let day=0;day<5;day++) {
    const date=new Date(`${dateOffset(today,day)}T00:00:00Z`);
    const monthDays=new Date(Date.UTC(date.getUTCFullYear(),date.getUTCMonth()+1,0)).getUTCDate();
    expectedActual+=9500/monthDays;
  }
  assert.equal(actualQuote.proposedStay.settlement.invoices[0].revisedAmount,Math.round(expectedActual*100)/100);
  // Already-issued unpaid future invoices are explicitly voided and audited.
  const withFuture=await preview(scheduledStay,today,2,50,today);
  assert.equal(withFuture.proposedStay.settlement.invoices.filter((i:any)=>i.void).length,2);
  const futureRequest=await rpc<any>('owner_request_stay_conversion_v2',[scheduledStay,today,2,50,'CUSTOM_DATE',today,'Change agreed with tenant',crypto.randomUUID(),2,31,withFuture.proposedStay]);
  await setActor(tenantDailyId);
  await rpc('tenant_accept_stay_conversion_v2',[futureRequest.requestId,futureRequest.requestVersion]);
  assert.equal((await query<any>("select lifecycle_status from tenant_rent_invoices where invoice_number='NEXT-MONTH'"))[0].lifecycle_status,'VOID');
  for(const signature of ['_conversion_settlement_v1(uuid,uuid,date)','_stay_conversion_execute_one_v1(uuid)',
    '_conversion_validate_proposal_v1(uuid)','_rent_issue_initial_invoice_v1(uuid)']) {
    assert.equal((await query<any>("select has_function_privilege('authenticated',$1,'EXECUTE') allowed",[signature]))[0].allowed,false);
  }
  console.log('Simplified conversion database tests passed: directions, proration, immediate and scheduled execution, idempotency, payments, failure blocking, immutable consent, collection dates and identity preservation.');
} finally { await db.close(); }
