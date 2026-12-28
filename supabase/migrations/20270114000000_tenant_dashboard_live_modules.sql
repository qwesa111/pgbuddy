-- Additive tenant reads and persistent complaints. Review locally; no hosted execution.
begin;
create function public._tenant_dashboard_stay_v1(p_stay_id uuid) returns public.tenant_stays
language plpgsql stable security definer set search_path=pg_catalog,public,auth as $$
declare s public.tenant_stays;
begin
 if auth.uid() is null or public._tenant_actor('TENANT') is distinct from true then raise exception 'Active tenant account required' using errcode='42501'; end if;
 select * into s from public.tenant_stays where id=p_stay_id and user_id=auth.uid();
 if s.id is null then raise exception 'Stay unavailable' using errcode='42501'; end if;return s;
end $$;

create function public.tenant_food_menu_v1() returns jsonb
language plpgsql stable security definer set search_path=pg_catalog,public,auth as $$
declare stay jsonb; snapshot jsonb;
begin
 stay:=public.tenant_current_stay_v1();
 if stay is null or stay='null'::jsonb then return jsonb_build_object('stay',null,'food',null,'menu','[]'::jsonb); end if;
 -- Owner FOOD saves are drafts until approved. Never read the draft revision.
 select r.snapshot into snapshot from public.properties p join public.property_revisions r on r.id=p.approved_revision_id and r.property_id=p.id and r.status='APPROVED' where p.id=(stay->>'property_id')::uuid;
 return jsonb_build_object('stay',jsonb_build_object('id',stay->'id','property_id',stay->'property_id','property_name',stay->'property_name'),
 'food',snapshot->'food','menu',coalesce(snapshot->'food_menu','[]'::jsonb),'server_time',now());
end $$;
create function public.tenant_pg_rules_v1() returns jsonb
language plpgsql stable security definer set search_path=pg_catalog,public,auth as $$
declare stay jsonb; snapshot jsonb;
begin
 stay:=public.tenant_current_stay_v1();
 if stay is null or stay='null'::jsonb then return jsonb_build_object('stay',null,'rules',null,'custom_rules','[]'::jsonb); end if;
 select r.snapshot into snapshot from public.properties p join public.property_revisions r on r.id=p.approved_revision_id and r.property_id=p.id and r.status='APPROVED' where p.id=(stay->>'property_id')::uuid;
 return jsonb_build_object('stay',jsonb_build_object('property_name',stay->'property_name'),'rules',snapshot->'rules','custom_rules',coalesce(snapshot->'custom_rules','[]'::jsonb));
end $$;

-- Shared read projection mirrors existing ledger allocations and M32 deadline precedence.
-- Private helper: every public caller first verifies the authenticated stay relationship.
create function public._tenant_rent_invoices_v1(p_stay_id uuid) returns table(item jsonb)
language sql stable security definer set search_path=pg_catalog,public as $$
 with paid as (select a.invoice_id,sum(a.amount) amount from public.tenant_payment_allocations a
 join public.tenant_rent_payments p on p.id=a.payment_id and p.reversed_at is null
 join public.tenant_rent_invoices i on i.id=a.invoice_id and i.stay_id=p.stay_id and i.property_id=p.property_id
 where i.stay_id=p_stay_id group by a.invoice_id),
 rows as (select i.*,coalesce(p.amount,0) allocated,greatest(0,i.invoice_amount-coalesce(p.amount,0)) balance,
 coalesce(bs.due_soon_days,3) soon,(now() at time zone 'Asia/Kolkata')::date today
 from public.tenant_rent_invoices i left join paid p on p.invoice_id=i.id left join public.property_billing_settings bs on bs.property_id=i.property_id where i.stay_id=p_stay_id)
 select jsonb_build_object('id',id,'invoice_number',invoice_number,'invoice_type',invoice_type,'billing_model',billing_model,
 'period_start',period_start,'period_end',period_end,'chargeable_days',chargeable_days,'agreed_rent',agreed_rent,'discount',discount_snapshot,
 'invoice_amount',invoice_amount,'allocated',allocated,'balance',case when lifecycle_status='VOID' then 0 else balance end,
 'original_due_date',original_due_date,'final_payment_deadline',final_payment_deadline,'lifecycle_status',lifecycle_status,
 'payment_state',case when lifecycle_status='VOID' then 'VOID' when balance=0 then 'PAID' when allocated>0 then 'PARTIAL' else 'UNPAID' end,
 'deadline_state',case when lifecycle_status='VOID' or balance=0 then null when final_payment_deadline<today then 'OVERDUE'
 when original_due_date=today then 'DUE_TODAY' when final_payment_deadline=today then 'DEADLINE_TODAY'
 when original_due_date>today and original_due_date<=today+soon then 'DUE_SOON'
 when original_due_date<today and final_payment_deadline>=today then 'WITHIN_GRACE_PERIOD' else 'UPCOMING' end)
 from rows
$$;

create function public.tenant_rent_summary_v1(p_stay_id uuid) returns jsonb
language plpgsql stable security definer set search_path=pg_catalog,public,auth as $$
declare s public.tenant_stays:=public._tenant_dashboard_stay_v1(p_stay_id); result jsonb; received numeric; allocated numeric;
begin
 select coalesce(sum(amount),0) into received from public.tenant_rent_payments where stay_id=s.id and reversed_at is null;
 select coalesce(sum(a.amount),0) into allocated from public.tenant_payment_allocations a join public.tenant_rent_payments p on p.id=a.payment_id and p.reversed_at is null
 join public.tenant_rent_invoices i on i.id=a.invoice_id and i.stay_id=p.stay_id and i.property_id=p.property_id and i.lifecycle_status='ISSUED' where p.stay_id=s.id;
 select jsonb_build_object('billed',coalesce(sum((item->>'invoice_amount')::numeric),0),'allocated',coalesce(sum((item->>'allocated')::numeric),0),
 'outstanding',coalesce(sum((item->>'balance')::numeric),0),'invoice_count',count(*),'received',received,'unallocated_credit',greatest(0,received-allocated)) into result
 from public._tenant_rent_invoices_v1(s.id) where item->>'lifecycle_status'='ISSUED';
 return result||jsonb_build_object('billing_initialized',exists(select 1 from public.tenant_billing_agreements where stay_id=s.id),
 'billing_model',(select billing_model from public.tenant_billing_agreements where stay_id=s.id order by created_at desc limit 1),'server_time',now());
end $$;

create function public.tenant_rent_bills_v1(p_stay_id uuid,p_filter text default '',p_from date default null,p_to date default null,p_page integer default 0) returns jsonb
language plpgsql stable security definer set search_path=pg_catalog,public,auth as $$
declare s public.tenant_stays:=public._tenant_dashboard_stay_v1(p_stay_id); result jsonb;
begin
 if p_page is null or p_page not between 0 and 10000 or p_filter is null or p_filter not in ('','PAID','UNPAID','PARTIAL','DUE_SOON','OVERDUE','OUTSTANDING','VOID') or p_from>p_to then raise exception 'Invalid bill filters'; end if;
 with rows as (select item from public._tenant_rent_invoices_v1(s.id) where
 (p_filter='' or item->>'payment_state'=p_filter or item->>'deadline_state'=p_filter or p_filter='OUTSTANDING' and (item->>'balance')::numeric>0)
 and (p_from is null or (item->>'original_due_date')::date>=p_from) and (p_to is null or (item->>'original_due_date')::date<=p_to)),
 page as (select item from rows order by item->>'original_due_date' desc,item->>'id' limit 20 offset p_page*20)
 select jsonb_build_object('items',coalesce((select jsonb_agg(item) from page),'[]'),'total',(select count(*) from rows)) into result;return result;
end $$;

create function public.tenant_rent_payments_v1(p_stay_id uuid,p_method text default '',p_from date default null,p_to date default null,p_page integer default 0) returns jsonb
language plpgsql stable security definer set search_path=pg_catalog,public,auth as $$
declare s public.tenant_stays:=public._tenant_dashboard_stay_v1(p_stay_id); result jsonb;
begin
 if p_page is null or p_page not between 0 and 10000 or p_method is null or p_method not in ('','UPI','CASH','BANK_TRANSFER','CARD','OTHER') or p_from>p_to then raise exception 'Invalid payment filters'; end if;
 with rows as (select p.id,p.amount,p.method,p.received_date,p.receipt_number,p.reversed_at,
 exists(select 1 from public.tenant_payment_corrections c where c.replacement_payment_id=p.id) corrected
 from public.tenant_rent_payments p where p.stay_id=s.id and (p_method='' or p.method=p_method)
 and (p_from is null or p.received_date>=p_from) and (p_to is null or p.received_date<=p_to)
 -- A correction replaces its predecessor. Ordinary reversals stay visible and labelled.
 and not exists(select 1 from public.tenant_payment_corrections c where c.previous_payment_id=p.id)),
 page as (select * from rows order by received_date desc,id limit 20 offset p_page*20)
 select jsonb_build_object('items',coalesce((select jsonb_agg(to_jsonb(page)||jsonb_build_object('allocations',coalesce((select jsonb_agg(jsonb_build_object('invoice_number',i.invoice_number,'amount',a.amount,'period_start',i.period_start,'period_end',i.period_end,'void',i.lifecycle_status='VOID')) from public.tenant_payment_allocations a join public.tenant_rent_invoices i on i.id=a.invoice_id and i.stay_id=s.id where a.payment_id=page.id),'[]'))) from page),'[]'),'total',(select count(*) from rows)) into result;return result;
end $$;

create function public.tenant_rent_payment_detail_v1(p_payment_id uuid) returns jsonb
language plpgsql stable security definer set search_path=pg_catalog,public,auth as $$
declare p public.tenant_rent_payments; s public.tenant_stays; media uuid;
begin
 select * into p from public.tenant_rent_payments where id=p_payment_id;
 s:=public._tenant_dashboard_stay_v1(p.stay_id);
 if exists(select 1 from public.tenant_payment_corrections where previous_payment_id=p.id) then raise exception 'This payment was corrected. Open its replacement in Payment History.'; end if;
 media:=coalesce(p.media_id,(select updated_media_id from public.tenant_payment_corrections where replacement_payment_id=p.id order by edited_at desc limit 1));
 if not exists(select 1 from public.tenant_payment_media where id=media and status='VERIFIED' and stay_id=s.id and property_id=s.property_id) then media:=null; end if;
 return jsonb_build_object('id',p.id,'receipt_number',p.receipt_number,'amount',p.amount,'method',p.method,'received_date',p.received_date,'reference',p.reference,'reversed_at',p.reversed_at,
 'property_name',(select property_name from public.properties where id=s.property_id),'tenant_name',(select full_name from public.profiles where id=auth.uid()),
 'corrected',exists(select 1 from public.tenant_payment_corrections where replacement_payment_id=p.id),'media_id',media,
 'allocations',coalesce((select jsonb_agg(jsonb_build_object('invoice_number',i.invoice_number,'amount',a.amount,'period_start',i.period_start,'period_end',i.period_end,'void',i.lifecycle_status='VOID')) from public.tenant_payment_allocations a join public.tenant_rent_invoices i on i.id=a.invoice_id and i.stay_id=s.id and i.property_id=s.property_id where a.payment_id=p.id),'[]'));
end $$;

create function public.service_tenant_payment_media_read_v1(p_actor uuid,p_media uuid,p_payment uuid) returns jsonb
language plpgsql stable security definer set search_path=pg_catalog,public as $$
declare m public.tenant_payment_media; p public.tenant_rent_payments; effective_media uuid;
begin
 if p_actor is null or p_media is null or p_payment is null or not exists(select 1 from public.profiles a join public.user_roles r on r.user_id=a.id where a.id=p_actor and a.account_status='ACTIVE' and a.registration_status='COMPLETED' and r.role='TENANT') then raise exception 'Tenant access required' using errcode='42501'; end if;
 select * into p from public.tenant_rent_payments where id=p_payment;
 if p.id is null or not exists(select 1 from public.tenant_stays where id=p.stay_id and user_id=p_actor and property_id=p.property_id) or exists(select 1 from public.tenant_payment_corrections where previous_payment_id=p.id) then raise exception 'Payment unavailable' using errcode='42501'; end if;
 effective_media:=coalesce(p.media_id,(select updated_media_id from public.tenant_payment_corrections where replacement_payment_id=p.id order by edited_at desc limit 1));
 select * into m from public.tenant_payment_media where id=p_media and id=effective_media and status='VERIFIED' and stay_id=p.stay_id and property_id=p.property_id and bucket='pgbuddy-payment-private';
 if m.id is null then raise exception 'Verified payment proof unavailable' using errcode='42501'; end if;
 return jsonb_build_object('id',m.id,'property_id',m.property_id,'stay_id',m.stay_id,'bucket',m.bucket,'object_key',m.object_key,'upload_key',m.upload_key,'mime',m.mime,'status',m.status);
end $$;

create table public.tenant_complaints (
 id uuid primary key default gen_random_uuid(),reference text not null unique default ('CMP-'||upper(substr(replace(gen_random_uuid()::text,'-',''),1,12))),
 tenant_id uuid not null references public.profiles(id),stay_id uuid not null references public.tenant_stays(id),property_id uuid not null references public.properties(id),
 room_number text,category text not null check(category in ('Food & Mess','Water Supply','Electricity','Wi-Fi','Cleaning','Room Maintenance','Bathroom','Safety & Security','Staff Behaviour','Other')),
 title text not null check(length(btrim(title)) between 3 and 120),description text not null check(length(btrim(description)) between 10 and 4000),
 priority text not null check(priority in ('LOW','NORMAL','HIGH','URGENT')),
 status text not null default 'OPEN' check(status in ('OPEN','ACKNOWLEDGED','IN_PROGRESS','RESOLVED','CLOSED')),
 version integer not null default 1,request_key uuid not null,created_at timestamptz not null default now(),updated_at timestamptz not null default now(),resolved_at timestamptz,
 unique(tenant_id,request_key)
);
create table public.tenant_complaint_history (
 id uuid primary key default gen_random_uuid(),complaint_id uuid not null references public.tenant_complaints(id),actor_id uuid not null references public.profiles(id),
 previous_status text,new_status text not null,response text check(length(response)<=2000),request_key uuid not null,
 created_at timestamptz not null default now(),unique(actor_id,request_key)
);
create index tenant_complaints_tenant_idx on public.tenant_complaints(tenant_id,created_at desc,id);
create index tenant_complaints_owner_idx on public.tenant_complaints(property_id,status,created_at desc,id);
create index tenant_complaint_history_idx on public.tenant_complaint_history(complaint_id,created_at,id);
alter table public.tenant_complaints enable row level security;
alter table public.tenant_complaint_history enable row level security;
revoke all on public.tenant_complaints,public.tenant_complaint_history from public,anon,authenticated;

create function public._complaint_access_v1(c public.tenant_complaints,p_owner boolean) returns boolean
language sql stable security definer set search_path=pg_catalog,public,auth as $$
 select coalesce(case when p_owner then public._tenant_actor('OWNER') and exists(select 1 from public.properties where id=c.property_id and owner_id=auth.uid()) else public._tenant_actor('TENANT') and c.tenant_id=auth.uid() end,false)
$$;
create function public.tenant_complaint_create_v1(p_category text,p_title text,p_description text,p_priority text,p_request_key uuid) returns jsonb
language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare s public.tenant_stays; c public.tenant_complaints; room text;
begin
 if auth.uid() is null or public._tenant_actor('TENANT') is distinct from true or p_request_key is null then raise exception 'Active tenant and request key required' using errcode='42501'; end if;
 perform pg_advisory_xact_lock(hashtextextended(auth.uid()::text||p_request_key::text,44));
 select * into c from public.tenant_complaints where tenant_id=auth.uid() and request_key=p_request_key;
 if c.id is not null then
 if (c.category,c.title,c.description,c.priority) is distinct from (p_category,btrim(p_title),btrim(p_description),p_priority) then raise exception 'Request key reused with different content'; end if;
 return jsonb_build_object('id',c.id,'reference',c.reference); end if;
 select * into s from public.tenant_stays where user_id=auth.uid() and status='ACTIVE' for update;
 if s.id is null then raise exception 'Join a PG before raising a complaint'; end if;
 if (select count(*) from public.tenant_complaints where tenant_id=auth.uid() and created_at>now()-interval '1 hour')>=10 then raise exception 'Too many complaints. Please try later.'; end if;
 select r.room_number into room from public.tenant_bed_assignments a join public.property_beds b on b.id=a.bed_id join public.property_rooms r on r.id=b.room_id where a.stay_id=s.id and a.ended_at is null limit 1;
 insert into public.tenant_complaints(tenant_id,stay_id,property_id,room_number,category,title,description,priority,request_key)
 values(auth.uid(),s.id,s.property_id,room,p_category,btrim(p_title),btrim(p_description),p_priority,p_request_key) returning * into c;
 insert into public.tenant_complaint_history(complaint_id,actor_id,new_status,request_key) values(c.id,auth.uid(),'OPEN',p_request_key);
 insert into public.app_notifications(user_id,target_role,title,body,route,category,reference_type,reference_id)
 select owner_id,'PG_OWNER','New tenant complaint',c.reference||': '||c.title,'/owner/more?section=complaints&complaint='||c.id::text,'COMPLAINT','COMPLAINT_CREATED',c.id from public.properties where id=s.property_id;
 return jsonb_build_object('id',c.id,'reference',c.reference);
end $$;
create function public.complaints_list_v1(p_owner boolean default false,p_property_id uuid default null,p_status text default '',p_page integer default 0) returns jsonb
language plpgsql stable security definer set search_path=pg_catalog,public,auth as $$
declare result jsonb;
begin
 if p_owner is null or public._tenant_actor(case when p_owner then 'OWNER' else 'TENANT' end) is distinct from true then raise exception 'Authorized account required' using errcode='42501'; end if;
 if p_page is null or p_page not between 0 and 10000 then raise exception 'Invalid page'; end if;
 with scoped as(select c.*,p.property_name,u.full_name tenant_name,
 (select response from public.tenant_complaint_history where complaint_id=c.id and response is not null order by created_at desc,id desc limit 1) latest_response
 from public.tenant_complaints c join public.properties p on p.id=c.property_id join public.profiles u on u.id=c.tenant_id
 where public._complaint_access_v1(c,p_owner) and (p_property_id is null or c.property_id=p_property_id)),
 filtered as(select * from scoped where coalesce(p_status,'')='' or status=p_status),page as(select * from filtered order by created_at desc,id limit 20 offset p_page*20)
 select jsonb_build_object('items',coalesce((select jsonb_agg(to_jsonb(page)-'request_key'-'tenant_id') from page),'[]'),'total',(select count(*) from filtered),
 'counts',(select jsonb_build_object('total',count(*),'open',count(*) filter(where status='OPEN'),'in_progress',count(*) filter(where status in ('ACKNOWLEDGED','IN_PROGRESS')),'resolved',count(*) filter(where status in ('RESOLVED','CLOSED'))) from scoped)) into result;return result;
end $$;
create function public.complaint_detail_v1(p_id uuid,p_owner boolean default false) returns jsonb
language plpgsql stable security definer set search_path=pg_catalog,public,auth as $$
declare c public.tenant_complaints;
begin
 select * into c from public.tenant_complaints where id=p_id;
 if p_owner is null or c.id is null or public._complaint_access_v1(c,p_owner) is distinct from true then raise exception 'Complaint unavailable' using errcode='42501'; end if;
 return (to_jsonb(c)-'request_key'-'tenant_id')||jsonb_build_object('property_name',(select property_name from public.properties where id=c.property_id),
 'history',coalesce((select jsonb_agg(jsonb_build_object('id',h.id,'previous_status',h.previous_status,'status',h.new_status,'response',h.response,'created_at',h.created_at,'actor_name',p.full_name) order by h.created_at,h.id) from public.tenant_complaint_history h join public.profiles p on p.id=h.actor_id where h.complaint_id=c.id),'[]'));
end $$;
create function public.owner_complaint_update_v1(p_id uuid,p_version integer,p_status text,p_response text,p_request_key uuid) returns void
language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare c public.tenant_complaints; h public.tenant_complaint_history;
begin
 select * into c from public.tenant_complaints where id=p_id for update;
 if c.id is null or public._complaint_access_v1(c,true) is distinct from true then raise exception 'Owner access required' using errcode='42501'; end if;
 if p_request_key is null or p_version is null or p_status is null then raise exception 'Required update fields missing'; end if;
 select * into h from public.tenant_complaint_history where actor_id=auth.uid() and request_key=p_request_key;
 if h.id is not null then
 if h.complaint_id<>c.id or h.new_status<>p_status or h.response is distinct from nullif(btrim(p_response),'') then raise exception 'Request key reused'; end if; return; end if;
 if c.version<>p_version then raise exception 'Complaint changed. Reload before updating.' using errcode='40001'; end if;
 if p_status in ('RESOLVED','CLOSED') and length(coalesce(btrim(p_response),''))<3 then raise exception 'Resolution response required'; end if;
 update public.tenant_complaints set status=p_status,version=version+1,updated_at=now(),resolved_at=case when p_status in ('RESOLVED','CLOSED') then coalesce(resolved_at,now()) else null end where id=c.id;
 insert into public.tenant_complaint_history(complaint_id,actor_id,previous_status,new_status,response,request_key) values(c.id,auth.uid(),c.status,p_status,nullif(btrim(p_response),''),p_request_key) returning * into h;
 insert into public.app_notifications(user_id,target_role,title,body,route,category,reference_type,reference_id)
 values(c.tenant_id,'TENANT','Complaint updated',c.reference||': '||replace(lower(p_status),'_',' '),'/tenant/complaints?complaint='||c.id::text,'COMPLAINT','COMPLAINT_UPDATED',h.id);
end $$;

do $$ declare f record; begin
 for f in select oid::regprocedure signature,proname from pg_proc where pronamespace='public'::regnamespace and proname in
 ('_tenant_dashboard_stay_v1','tenant_food_menu_v1','tenant_pg_rules_v1','_tenant_rent_invoices_v1','tenant_rent_summary_v1','tenant_rent_bills_v1','tenant_rent_payments_v1','tenant_rent_payment_detail_v1','service_tenant_payment_media_read_v1','_complaint_access_v1','tenant_complaint_create_v1','complaints_list_v1','complaint_detail_v1','owner_complaint_update_v1') loop
 execute format('revoke all on function %s from public,anon,authenticated',f.signature);
 if left(f.proname,1)<>'_' and f.proname<>'service_tenant_payment_media_read_v1' then execute format('grant execute on function %s to authenticated',f.signature); end if;
 end loop;
end $$;
grant execute on function public.service_tenant_payment_media_read_v1(uuid,uuid,uuid) to service_role;
notify pgrst,'reload schema';
commit;
