import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { PGlite } from '../node_modules/.m43-test-tools/node_modules/@electric-sql/pglite/dist/index.js';
// Isolated PostgreSQL fixture. No hosted connection or billing writes.
const db = new PGlite();
await db.exec(`
create role anon; create role authenticated;
create function _rent_owner_authorized(uuid) returns boolean language sql stable as $$select $1::text=current_setting('test.property',true)$$;
create function _rent_anchor_on_or_after(date,integer) returns date language sql immutable as $$select $1+30$$;
create function _rent_next_anchor(date,integer) returns date language sql immutable as $$select $1+30$$;
create table tenant_stays(id uuid primary key,onboarding_id uuid,property_id uuid,user_id uuid,status text,joining_date date,planned_checkout date,ended_at timestamptz,actual_checkout_date date,stay_type_effective_date date,stay_type text,days integer,base_rent numeric,agreed_rent numeric,discount numeric,security_deposit numeric,pricing_source text,terms jsonb);
create table tenant_onboardings(id uuid primary key,property_id uuid,full_name text,mobile text,alternate_mobile text,email text);
create table tenant_media(id uuid,onboarding_id uuid,property_id uuid,category text,status text,verified_at timestamptz);
create table tenant_bed_assignments(id uuid,stay_id uuid,property_id uuid,bed_id uuid,started_at timestamptz,ended_at timestamptz);
create table property_beds(id uuid,property_id uuid,room_id uuid,code text,label text);
create table property_rooms(id uuid,property_id uuid,room_number text,name text,floor_id uuid,sharing_type_id uuid);
create table property_floors(id uuid,property_id uuid,name text,floor_number integer);
create table property_sharing_types(id uuid,property_id uuid,name text,capacity integer);
create table property_billing_settings(property_id uuid,due_soon_days integer);
create table tenant_billing_agreements(id uuid,stay_id uuid,property_id uuid,billing_model text,anchor_day integer,billing_start_date date,effective_date date,grace_days integer,proration_method text,deadline_policy text,deadline_date date,status text,terms_snapshot jsonb);
create table tenant_rent_invoices(id uuid primary key,stay_id uuid,property_id uuid,agreement_id uuid,invoice_number text,invoice_type text,period_start date,period_end date,chargeable_days integer,invoice_amount numeric,original_due_date date,final_payment_deadline date,calculation_snapshot jsonb,lifecycle_status text);
create table tenant_rent_payments(id uuid primary key,property_id uuid,stay_id uuid,amount numeric,received_date date,reversed_at timestamptz,receipt_number text,recorded_at timestamptz default now());
create table tenant_payment_allocations(payment_id uuid,invoice_id uuid,amount numeric);
`);
await db.exec(readFileSync('supabase/migrations/20270130000000_rent_collection_dashboard_read_contract.sql','utf8'));
const property=crypto.randomUUID();
await db.query("select set_config('test.property',$1,false)",[property]);
const day = (await db.query<{today:string}>("select timezone('Asia/Kolkata',now())::date::text today")).rows[0].today;
const date = (offset:number) => new Date(Date.parse(day+'T00:00:00Z')+offset*86400000).toISOString().slice(0,10);
const start=date(-30),end=date(30);
await db.query('insert into property_billing_settings values($1,5)',[property]);
async function stay(name:string, options:{due?:number;deadline?:number;paid?:number;daily?:boolean;missing?:boolean;ended?:boolean}={}) {
 const id=crypto.randomUUID(),onboarding=crypto.randomUUID(),agreement=crypto.randomUUID(),invoice=crypto.randomUUID();
 await db.query('insert into tenant_onboardings(id,property_id,full_name) values($1,$2,$3)',[onboarding,property,name]);
 await db.query("insert into tenant_stays(id,onboarding_id,property_id,status,joining_date,planned_checkout,stay_type,days,base_rent,agreed_rent,stay_type_effective_date) values($1,$2,$3,$4,$5,$6,$7,$8,1000,1000,$5)",[id,onboarding,property,options.ended?'ENDED':'ACTIVE',date(-10),options.daily?date(-2):null,options.daily?'DAILY':'MONTHLY',options.daily?8:null]);
 await db.query("insert into tenant_billing_agreements(id,stay_id,property_id,billing_model,anchor_day,effective_date,status) values($1,$2,$3,$4,1,$5,'ACTIVE')",[agreement,id,property,options.daily?'DAILY':'MONTHLY_JOINING_DATE',date(-10)]);
 if(!options.missing) await db.query("insert into tenant_rent_invoices(id,stay_id,property_id,agreement_id,invoice_number,period_start,period_end,invoice_amount,original_due_date,final_payment_deadline,lifecycle_status) values($1,$2,$3,$4,$5,$6,$7,1000,$8,$9,'ISSUED')",[invoice,id,property,agreement,name,date(-10),date(20),date(options.due??10),date(options.deadline??15)]);
 if(options.paid) await pay(id,invoice,options.paid);
 return {id,invoice};
}
async function pay(stayId:string,invoice:string,amount:number,reversed=false) {
 const id=crypto.randomUUID();
 await db.query('insert into tenant_rent_payments(id,property_id,stay_id,amount,received_date,reversed_at) values($1,$2,$3,$4,$5,$6)',[id,property,stayId,amount,day,reversed?day:null]);
 await db.query('insert into tenant_payment_allocations values($1,$2,$3)',[id,invoice,amount]);return id;
}
async function cards(status='ALL',search:string|null=null,offset=0,includeEnded=false) {
 return (await db.query<{v:any}>('select rent_collection_cards_v2($1,$2,$3,$4,$5,null,null,null,null,null,null,2,$6,$7) v',[property,start,end,search,status,offset,includeEnded])).rows[0].v;
}
const paid=await stay('Paid daily',{paid:1000,daily:true,due:-5,deadline:-3});
const unpaid=await stay('Unpaid monthly');
await stay('Partial future',{paid:200});
await stay('Due today',{due:0,deadline:3});
await stay('Grace',{due:-2,deadline:2});
await stay('Deadline today',{due:-3,deadline:0});
const overdue=await stay('Overdue partial',{paid:200,due:-10,deadline:-5});
await stay('Not issued',{missing:true});
await stay('Due threshold',{due:4,deadline:8});
const historical=await stay('Ended',{ended:true,paid:1000});
await pay(overdue.id,overdue.invoice,800,true);
const summary=(await db.query<{v:any}>('select rent_collection_summary_v2($1,$2,$3,false) v',[property,start,end])).rows[0].v;
assert.equal(summary.expected_rent,8000);assert.equal(summary.allocated_rent,1400);assert.equal(summary.outstanding_rent,6600);
assert.equal(summary.active_tenant_count,9);assert.equal(summary.paid_tenant_count,1);assert.equal(summary.unpaid_tenant_count,1);assert.equal(summary.partial_tenant_count,1);assert.equal(summary.due_soon_tenant_count,4);assert.equal(summary.overdue_tenant_count,1);assert.equal(summary.not_invoiced_tenant_count,1);
for(const [status,count] of [['PAID',1],['UNPAID',1],['PARTIAL',1],['DUE',4],['OVERDUE',1],['NOT_INVOICED',1]] as const)assert.equal((await cards(status)).total,count);
assert.equal((await cards()).items.length,2);assert.equal((await cards('ALL',null,2)).items.length,2);
const paidCard=(await cards('PAID')).items[0];assert.equal(paidCard.checkout_overdue_days,2);assert.equal(paidCard.deadline_state,null);
assert.equal((await cards('ALL','Ended')).total,0);assert.equal((await cards('ALL','Ended',0,true)).total,1);
assert.equal((await cards('ALL','Overdue')).items[0].period_paid,200);
const room=crypto.randomUUID(),bed=crypto.randomUUID();
await db.query("insert into property_rooms(id,property_id,room_number) values($1,$2,'105')",[room,property]);
await db.query("insert into property_beds(id,property_id,room_id,code) values($1,$2,$3,'105-A')",[bed,property,room]);
await db.query('insert into tenant_bed_assignments(id,stay_id,property_id,bed_id,started_at) values($1,$2,$3,$4,now())',[crypto.randomUUID(),paid.id,property,bed]);
assert.equal((await cards('ALL','105-A')).total,1);
// Deadline dates must belong to one invoice even when due/deadline order differs.
for (const [label,due,deadline,amount] of [['Arrears',-45,2,500],['Urgent',-5,-1,250]] as const) {
 await db.query("insert into tenant_rent_invoices(id,stay_id,property_id,invoice_number,period_start,period_end,invoice_amount,original_due_date,final_payment_deadline,lifecycle_status) values($1,$2,$3,$4,$5,$6,$7,$8,$9,'ISSUED')",[crypto.randomUUID(),unpaid.id,property,label,date(-50),date(-20),amount,date(due),date(deadline)]);
}
const arrears=(await cards('ALL','Unpaid monthly')).items[0];
assert.equal(arrears.previous_arrears,500);assert.equal(arrears.total_outstanding,1750);
assert.equal(arrears.oldest_unpaid_due,date(-5));assert.equal(arrears.oldest_unpaid_deadline,date(-1));assert.equal(arrears.deadline_invoice_number,'Urgent');
// Corrected payments: only the valid replacement allocation contributes.
await db.query('update tenant_rent_payments set reversed_at=now() where stay_id=$1 and reversed_at is null',[overdue.id]);
await pay(overdue.id,overdue.invoice,300);
assert.equal((await cards('ALL','Overdue')).items[0].period_paid,300);
const nextPeriod=(await db.query<{v:any}>('select rent_collection_summary_v2($1,$2,$3,false) v',[property,date(31),date(60)])).rows[0].v;
assert.equal(nextPeriod.expected_rent,0);assert.equal(nextPeriod.collection_percentage,0);assert.equal(nextPeriod.active_tenant_count,9);
assert.equal((await cards('ALL','105-A')).facets.rooms[0].name,'105');
// VOID invoices and reversed payments never inflate balances.
await db.query("update tenant_rent_invoices set lifecycle_status='VOID' where id=$1",[overdue.invoice]);
assert.equal((await cards('ALL','Overdue')).items[0].total_outstanding,0);
// Different owner/property is rejected, rather than returning empty/zero success.
await db.query("select set_config('test.property','',false)");
await assert.rejects(()=>cards());
await assert.rejects(()=>db.query('select rent_collection_summary_v2($1,$2,$3,false)',[property,start,end]));
await db.close();
console.log('Isolated PostgreSQL: summary scope, exclusive statuses, active stays, date states, reversed payments, VOID invoices, lifecycle, bed search, pagination and authorization passed.');
