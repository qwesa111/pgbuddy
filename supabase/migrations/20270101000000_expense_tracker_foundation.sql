begin;

create table public.expense_categories (
  id uuid primary key default gen_random_uuid(),
  scope text not null check (scope in ('TENANT_PERSONAL','OWNER_BUSINESS')),
  account_id uuid references public.profiles(id),
  name text not null check (char_length(btrim(name)) between 1 and 60),
  icon_key text not null default 'Receipt',
  color text not null default '#047857' check (color ~ '^#[0-9A-Fa-f]{6}$'),
  is_default boolean not null default false,
  archived_at timestamptz,
  created_at timestamptz not null default now(),
  unique (id,scope),
  check (is_default = (account_id is null))
);
create unique index expense_categories_default_name
  on public.expense_categories(scope,lower(name)) where is_default;
create unique index expense_categories_account_name
  on public.expense_categories(scope,account_id,lower(name)) where account_id is not null;

create table public.expense_recurring_schedules (
  id uuid primary key default gen_random_uuid(),
  scope text not null check (scope in ('TENANT_PERSONAL','OWNER_BUSINESS')),
  account_id uuid not null references public.profiles(id),
  property_id uuid references public.properties(id),
  property_scope_key text generated always as (coalesce(property_id::text,'<NULL_PROPERTY>')) stored,
  category_id uuid not null,
  title text not null check (char_length(btrim(title)) between 1 and 120),
  expected_amount_paise bigint not null check (expected_amount_paise between 1 and 9007199254740991),
  payment_method text check (payment_method is null or payment_method in ('UPI','CASH','DEBIT_CARD','CREDIT_CARD','BANK_TRANSFER','OTHER')),
  vendor text check (vendor is null or char_length(vendor)<=120),
  supplier_mobile text check (supplier_mobile is null or char_length(supplier_mobile)<=20),
  reference_number text check (reference_number is null or char_length(reference_number)<=120),
  notes text check (notes is null or char_length(notes)<=1000),
  anchor_day smallint not null check (anchor_day between 1 and 31),
  next_due_date date not null,
  reminders_enabled boolean not null default false,
  status text not null default 'ACTIVE' check (status in ('ACTIVE','PAUSED','ARCHIVED')),
  last_confirmed_date date,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (id,scope,account_id,property_scope_key),
  foreign key (category_id,scope) references public.expense_categories(id,scope),
  check ((scope='TENANT_PERSONAL' and property_id is null) or (scope='OWNER_BUSINESS' and property_id is not null))
);
create index expense_recurring_due_idx
  on public.expense_recurring_schedules(scope,account_id,status,next_due_date);
create index expense_recurring_property_idx
  on public.expense_recurring_schedules(property_id,status,next_due_date) where property_id is not null;

create table public.expense_records (
  id uuid primary key default gen_random_uuid(),
  scope text not null check (scope in ('TENANT_PERSONAL','OWNER_BUSINESS')),
  account_id uuid not null references public.profiles(id),
  property_id uuid references public.properties(id),
  property_scope_key text generated always as (coalesce(property_id::text,'<NULL_PROPERTY>')) stored,
  category_id uuid not null,
  title text not null check (char_length(btrim(title)) between 1 and 120),
  amount_paise bigint not null check (amount_paise between 1 and 9007199254740991),
  expense_date date not null,
  payment_method text check (payment_method is null or payment_method in ('UPI','CASH','DEBIT_CARD','CREDIT_CARD','BANK_TRANSFER','OTHER')),
  vendor text check (vendor is null or char_length(vendor)<=120),
  supplier_mobile text check (supplier_mobile is null or char_length(supplier_mobile)<=20),
  reference_number text check (reference_number is null or char_length(reference_number)<=120),
  notes text check (notes is null or char_length(notes)<=1000),
  recurring_schedule_id uuid,
  recurrence_date date,
  source_rent_payment_id uuid references public.tenant_rent_payments(id),
  source_rent_payment_active boolean not null default true,
  excluded_from_analytics boolean not null default false,
  idempotency_key uuid,
  idempotency_payload jsonb,
  archived_at timestamptz,
  archived_by uuid references public.profiles(id),
  archive_reason text,
  created_by uuid not null references public.profiles(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (id,scope,account_id),
  unique (id,scope,account_id,property_scope_key),
  foreign key (category_id,scope) references public.expense_categories(id,scope),
  foreign key (recurring_schedule_id,scope,account_id,property_scope_key)
    references public.expense_recurring_schedules(id,scope,account_id,property_scope_key),
  unique (recurring_schedule_id,recurrence_date),
  check ((scope='TENANT_PERSONAL') or (scope='OWNER_BUSINESS' and property_id is not null)),
  check ((recurring_schedule_id is null and recurrence_date is null)
    or (recurring_schedule_id is not null and recurrence_date is not null)),
  check (source_rent_payment_id is null or (scope='TENANT_PERSONAL' and recurring_schedule_id is null)),
  check ((archived_at is null and archived_by is null and archive_reason is null)
    or (archived_at is not null and archived_by is not null and char_length(btrim(archive_reason)) between 3 and 500))
);
create unique index expense_records_idempotency
  on public.expense_records(scope,account_id,idempotency_key) where idempotency_key is not null;
create unique index expense_records_rent_payment
  on public.expense_records(source_rent_payment_id) where source_rent_payment_id is not null;
create index expense_records_account_date
  on public.expense_records(scope,account_id,expense_date desc,id);
create index expense_records_property_date
  on public.expense_records(property_id,expense_date desc,id) where property_id is not null;
create index expense_records_category_date
  on public.expense_records(category_id,expense_date desc,id);
create index expense_records_active
  on public.expense_records(scope,account_id,expense_date desc,id)
  where archived_at is null and source_rent_payment_active and not excluded_from_analytics;

create table public.expense_budgets (
  id uuid primary key default gen_random_uuid(),
  scope text not null check (scope in ('TENANT_PERSONAL','OWNER_BUSINESS')),
  account_id uuid not null references public.profiles(id),
  property_id uuid references public.properties(id),
  month_start date not null check (extract(day from month_start)=1),
  category_id uuid,
  limit_paise bigint not null check (limit_paise between 1 and 9007199254740991),
  alert_threshold_pct smallint not null default 80 check (alert_threshold_pct between 50 and 100),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  foreign key (category_id,scope) references public.expense_categories(id,scope),
  check ((scope='TENANT_PERSONAL' and property_id is null) or (scope='OWNER_BUSINESS' and property_id is not null))
);
create index expense_budgets_lookup on public.expense_budgets(scope,account_id,month_start,property_id);
create unique index expense_budgets_tenant_unique
  on public.expense_budgets(account_id,month_start,coalesce(category_id,'00000000-0000-0000-0000-000000000000'::uuid))
  where scope='TENANT_PERSONAL';
create unique index expense_budgets_owner_unique
  on public.expense_budgets(account_id,property_id,month_start,coalesce(category_id,'00000000-0000-0000-0000-000000000000'::uuid))
  where scope='OWNER_BUSINESS';

create table public.expense_media (
  id uuid primary key default gen_random_uuid(),
  scope text not null check (scope in ('TENANT_PERSONAL','OWNER_BUSINESS')),
  account_id uuid not null references public.profiles(id),
  property_id uuid references public.properties(id),
  expense_id uuid,
  request_key uuid not null,
  bucket text not null check (bucket='pgbuddy-expense-private'),
  upload_key text not null unique,
  object_key text not null unique,
  filename text not null check (char_length(filename) between 1 and 120),
  mime text not null check (mime in ('image/jpeg','image/png','image/webp')),
  bytes integer not null check (bytes between 1 and 5242880),
  sha256 text not null check (sha256 ~ '^[0-9a-f]{64}$'),
  status text not null default 'PENDING' check (status in ('PENDING','FINALIZING','VERIFIED','FAILED','DELETING','DELETED')),
  upload_expires_at timestamptz not null,
  finalization_token uuid,
  finalization_expires_at timestamptz,
  cleanup_token uuid,
  cleanup_expires_at timestamptz,
  cleanup_previous_status text,
  created_at timestamptz not null default now(),
  verified_at timestamptz,
  linked_at timestamptz,
  detached_at timestamptz,
  deleted_at timestamptz,
  staging_deleted_at timestamptz,
  unique (account_id,request_key),
  foreign key (expense_id,scope,account_id)
    references public.expense_records(id,scope,account_id),
  check ((scope='TENANT_PERSONAL' and property_id is null) or (scope='OWNER_BUSINESS' and property_id is not null)),
  check ((expense_id is null and linked_at is null) or (expense_id is not null and linked_at is not null))
);
create unique index expense_media_one_active_attachment
  on public.expense_media(expense_id) where expense_id is not null and detached_at is null;
create index expense_media_cleanup
  on public.expense_media(status,upload_expires_at,created_at);
create index expense_media_expense_history
  on public.expense_media(expense_id,created_at desc) where expense_id is not null;

create or replace function public.expense_media_scope_guard_v1()
returns trigger language plpgsql security definer set search_path='' as $$
begin
  if new.expense_id is not null and new.detached_at is null and not exists(
    select 1 from public.expense_records e
    where e.id=new.expense_id and e.scope=new.scope and e.account_id=new.account_id
      and e.property_id is not distinct from new.property_id
  ) then
    raise exception 'Bill and expense scope, account and property must match'
      using errcode='23503';
  end if;
  return new;
end $$;
revoke all on function public.expense_media_scope_guard_v1() from public,anon,authenticated,service_role;
create trigger expense_media_scope_guard
  before insert or update of expense_id,scope,account_id,property_id,detached_at
  on public.expense_media for each row execute function public.expense_media_scope_guard_v1();

create table public.expense_audit_events (
  id bigint generated always as identity primary key,
  expense_id uuid not null references public.expense_records(id),
  scope text not null check (scope in ('TENANT_PERSONAL','OWNER_BUSINESS')),
  account_id uuid not null references public.profiles(id),
  property_id uuid references public.properties(id),
  event text not null check (event in ('CREATED','UPDATED','ARCHIVED','RESTORED','BILL_REPLACED','BILL_REMOVED','RENT_PAYMENT_SYNCED','RECURRING_PAID')),
  previous_values jsonb,
  updated_values jsonb,
  reason text,
  actor_id uuid not null references public.profiles(id),
  created_at timestamptz not null default now()
);
create index expense_audit_history on public.expense_audit_events(expense_id,id desc);
create index expense_audit_scope on public.expense_audit_events(scope,account_id,created_at desc);

create table public.expense_recurring_audit_events (
  id bigint generated always as identity primary key,
  schedule_id uuid not null references public.expense_recurring_schedules(id),
  scope text not null check (scope in ('TENANT_PERSONAL','OWNER_BUSINESS')),
  account_id uuid not null references public.profiles(id),
  property_id uuid references public.properties(id),
  event text not null check (event in ('CREATED','UPDATED','PAUSED','RESUMED','ARCHIVED','PAYMENT_CONFIRMED')),
  previous_values jsonb,
  updated_values jsonb,
  reason text,
  actor_id uuid not null references public.profiles(id),
  created_at timestamptz not null default now()
);
create index expense_recurring_audit_history on public.expense_recurring_audit_events(schedule_id,id desc);

create or replace function public._expense_actor_valid(p_actor uuid,p_scope text)
returns boolean language sql stable security definer set search_path='' as $$
  select coalesce(p_actor is not null and p_scope is not null
    and p_scope in ('TENANT_PERSONAL','OWNER_BUSINESS') and exists(
    select 1 from public.profiles p
    join public.user_roles r on r.user_id=p.id
    where p.id=p_actor and p.account_status='ACTIVE' and p.registration_status='COMPLETED'
      and r.role=case when p_scope='TENANT_PERSONAL' then 'TENANT' else 'OWNER' end
  ),false)
$$;
revoke all on function public._expense_actor_valid(uuid,text) from public,anon;
grant execute on function public._expense_actor_valid(uuid,text) to authenticated,service_role;

create or replace function public._expense_actor_scope(p_actor uuid,p_scope text,p_property_id uuid)
returns boolean language plpgsql stable security definer set search_path='' as $$
begin
  if public._expense_actor_valid(p_actor,p_scope) is not true then return false; end if;
  if p_scope='OWNER_BUSINESS' then
    return p_property_id is not null
      and public._rent_owner_authorized_actor(p_property_id,p_actor) is true;
  end if;
  if p_scope='TENANT_PERSONAL' then
    return p_property_id is null or exists(
      select 1 from public.tenant_stays s where s.user_id=p_actor and s.property_id=p_property_id
    );
  end if;
  return false;
end $$;
revoke all on function public._expense_actor_scope(uuid,text,uuid) from public,anon;
grant execute on function public._expense_actor_scope(uuid,text,uuid) to authenticated,service_role;

create or replace function public._expense_rent_payment_current(p_actor uuid,p_payment_id uuid)
returns boolean language sql stable security definer set search_path='' as $$
  select case when p_payment_id is null then true else exists(
    select 1 from public.tenant_rent_payments p
    join public.tenant_stays s on s.id=p.stay_id
    where p.id=p_payment_id and s.user_id=p_actor and p.reversed_at is null
      and not exists(
        select 1 from public.tenant_payment_corrections c where c.previous_payment_id=p.id
      )
  ) end
$$;
revoke all on function public._expense_rent_payment_current(uuid,uuid) from public,anon,authenticated,service_role;

alter table public.expense_categories enable row level security;
alter table public.expense_recurring_schedules enable row level security;
alter table public.expense_records enable row level security;
alter table public.expense_budgets enable row level security;
alter table public.expense_media enable row level security;
alter table public.expense_audit_events enable row level security;
alter table public.expense_recurring_audit_events enable row level security;
revoke all on public.expense_categories,public.expense_recurring_schedules,public.expense_records,
  public.expense_budgets,public.expense_media,public.expense_audit_events,
  public.expense_recurring_audit_events from public,anon,authenticated;

create policy expense_categories_scope_read on public.expense_categories for select to authenticated
  using (public._expense_actor_valid(auth.uid(),scope) is true and (is_default or account_id=auth.uid()));
create policy expense_recurring_scope_read on public.expense_recurring_schedules for select to authenticated
  using (account_id=auth.uid() and public._expense_actor_scope(auth.uid(),scope,property_id) is true);
create policy expense_records_scope_read on public.expense_records for select to authenticated
  using (account_id=auth.uid() and public._expense_actor_scope(auth.uid(),scope,property_id) is true);
create policy expense_budgets_scope_read on public.expense_budgets for select to authenticated
  using (account_id=auth.uid() and (scope='TENANT_PERSONAL'
    or public._expense_actor_scope(auth.uid(),scope,property_id) is true));
create policy expense_audit_scope_read on public.expense_audit_events for select to authenticated
  using (account_id=auth.uid() and (scope='TENANT_PERSONAL'
    or public._expense_actor_scope(auth.uid(),scope,property_id) is true));
create policy expense_recurring_audit_scope_read on public.expense_recurring_audit_events for select to authenticated
  using (account_id=auth.uid() and (scope='TENANT_PERSONAL'
    or public._expense_actor_scope(auth.uid(),scope,property_id) is true));

insert into public.expense_categories(scope,account_id,name,icon_key,color,is_default) values
 ('TENANT_PERSONAL',null,'PG Rent','House','#047857',true),
 ('TENANT_PERSONAL',null,'Food','Utensils','#F97316',true),
 ('TENANT_PERSONAL',null,'Groceries','ShoppingBasket','#22C55E',true),
 ('TENANT_PERSONAL',null,'Transport','Bus','#3B82F6',true),
 ('TENANT_PERSONAL',null,'Education','GraduationCap','#8B5CF6',true),
 ('TENANT_PERSONAL',null,'Mobile Recharge','Smartphone','#06B6D4',true),
 ('TENANT_PERSONAL',null,'Internet','Wifi','#0EA5E9',true),
 ('TENANT_PERSONAL',null,'Laundry','WashingMachine','#14B8A6',true),
 ('TENANT_PERSONAL',null,'Electricity','Zap','#EAB308',true),
 ('TENANT_PERSONAL',null,'Shopping','ShoppingBag','#EC4899',true),
 ('TENANT_PERSONAL',null,'Entertainment','Film','#A855F7',true),
 ('TENANT_PERSONAL',null,'Health','HeartPulse','#EF4444',true),
 ('TENANT_PERSONAL',null,'Subscriptions','Repeat','#6366F1',true),
 ('TENANT_PERSONAL',null,'Travel','Plane','#0284C7',true),
 ('TENANT_PERSONAL',null,'Personal Care','Sparkles','#F472B6',true),
 ('TENANT_PERSONAL',null,'Other','Receipt','#64748B',true),
 ('OWNER_BUSINESS',null,'Building Rent','Building2','#047857',true),
 ('OWNER_BUSINESS',null,'Food & Groceries','Utensils','#F97316',true),
 ('OWNER_BUSINESS',null,'Staff Salaries','Users','#8B5CF6',true),
 ('OWNER_BUSINESS',null,'Electricity','Zap','#EAB308',true),
 ('OWNER_BUSINESS',null,'Water','Droplets','#06B6D4',true),
 ('OWNER_BUSINESS',null,'Internet & Wi-Fi','Wifi','#0EA5E9',true),
 ('OWNER_BUSINESS',null,'Gas & Fuel','Fuel','#F97316',true),
 ('OWNER_BUSINESS',null,'Maintenance & Repairs','Wrench','#3B82F6',true),
 ('OWNER_BUSINESS',null,'Cleaning Supplies','SprayCan','#14B8A6',true),
 ('OWNER_BUSINESS',null,'Laundry','WashingMachine','#22C55E',true),
 ('OWNER_BUSINESS',null,'Furniture & Appliances','Armchair','#A855F7',true),
 ('OWNER_BUSINESS',null,'Security','ShieldCheck','#0F766E',true),
 ('OWNER_BUSINESS',null,'Property Taxes','Landmark','#64748B',true),
 ('OWNER_BUSINESS',null,'Licenses & Registration','FileCheck2','#6366F1',true),
 ('OWNER_BUSINESS',null,'Marketing & Advertising','Megaphone','#EC4899',true),
 ('OWNER_BUSINESS',null,'Software & Subscriptions','MonitorCog','#0284C7',true),
 ('OWNER_BUSINESS',null,'Loan Repayment','Banknote','#DC2626',true),
 ('OWNER_BUSINESS',null,'Transportation','Truck','#3B82F6',true),
 ('OWNER_BUSINESS',null,'Waste Management','Recycle','#64748B',true),
 ('OWNER_BUSINESS',null,'Pest Control','Bug','#84CC16',true),
 ('OWNER_BUSINESS',null,'Generator & Power Backup','BatteryCharging','#EAB308',true),
 ('OWNER_BUSINESS',null,'Miscellaneous','Ellipsis','#64748B',true),
 ('OWNER_BUSINESS',null,'Other','Receipt','#64748B',true)
on conflict do nothing;

create or replace function public._expense_next_monthly_date(p_date date,p_anchor smallint)
returns date language sql immutable set search_path='' as $$
  select v.next_month + least(p_anchor,extract(day from (v.next_month + interval '1 month - 1 day'))::integer)-1
  from (select (date_trunc('month',p_date::timestamp)+interval '1 month')::date next_month) v
$$;
revoke all on function public._expense_next_monthly_date(date,smallint) from public,anon,authenticated;

create or replace function public.expense_categories_list_v1(p_scope text)
returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
  if public._expense_actor_valid(auth.uid(),p_scope) is not true then
    raise exception 'An active account with the matching role is required' using errcode='42501';
  end if;
  return coalesce((select jsonb_agg(jsonb_build_object(
    'id',c.id,'scope',c.scope,'name',c.name,'iconKey',c.icon_key,'color',c.color,
    'isDefault',c.is_default,'archivedAt',c.archived_at,
    'usageCount',(select count(*) from public.expense_records e
      where e.category_id=c.id and e.account_id=auth.uid()
        and public._expense_actor_scope(auth.uid(),e.scope,e.property_id) is true)
  ) order by c.is_default desc,c.name)
    from public.expense_categories c
    where c.scope=p_scope and (c.is_default or c.account_id=auth.uid())), '[]'::jsonb);
end $$;
revoke all on function public.expense_categories_list_v1(text) from public,anon;
grant execute on function public.expense_categories_list_v1(text) to authenticated;

create or replace function public.expense_category_save_v1(
  p_scope text,p_name text,p_icon_key text,p_color text,p_category_id uuid default null
) returns jsonb language plpgsql security definer set search_path='' as $$
declare v_category public.expense_categories%rowtype;
begin
  if public._expense_actor_valid(auth.uid(),p_scope) is not true then
    raise exception 'An active account with the matching role is required' using errcode='42501';
  end if;
  if p_name is null or char_length(btrim(p_name)) not between 1 and 60
    or p_icon_key is null or char_length(p_icon_key) not between 1 and 40
    or p_color is null or p_color !~ '^#[0-9A-Fa-f]{6}$' then
    raise exception 'Enter a category name and valid icon and color';
  end if;
  if p_category_id is null then
    insert into public.expense_categories(scope,account_id,name,icon_key,color)
    values(p_scope,auth.uid(),btrim(p_name),p_icon_key,p_color)
    returning * into v_category;
  else
    update public.expense_categories c
    set name=btrim(p_name),icon_key=p_icon_key,color=p_color
    where c.id=p_category_id and c.scope=p_scope and c.account_id=auth.uid()
      and c.is_default=false and c.archived_at is null
    returning * into v_category;
    if not found then raise exception 'Custom category not found or cannot be changed' using errcode='42501'; end if;
  end if;
  return jsonb_build_object('id',v_category.id,'scope',v_category.scope,'name',v_category.name,
    'iconKey',v_category.icon_key,'color',v_category.color,'isDefault',v_category.is_default,
    'archivedAt',v_category.archived_at,
    'usageCount',(select count(*) from public.expense_records e
      where e.category_id=v_category.id and e.account_id=auth.uid()
        and public._expense_actor_scope(auth.uid(),e.scope,e.property_id) is true));
end $$;
revoke all on function public.expense_category_save_v1(text,text,text,text,uuid) from public,anon;
grant execute on function public.expense_category_save_v1(text,text,text,text,uuid) to authenticated;

create or replace function public.expense_category_archive_v1(p_scope text,p_category_id uuid,p_archive boolean)
returns jsonb language plpgsql security definer set search_path='' as $$
declare v_category public.expense_categories%rowtype;
begin
  if public._expense_actor_valid(auth.uid(),p_scope) is not true then
    raise exception 'An active account with the matching role is required' using errcode='42501';
  end if;
  update public.expense_categories c set archived_at=case when p_archive then now() else null end
  where c.id=p_category_id and c.scope=p_scope and c.account_id=auth.uid() and not c.is_default
  returning * into v_category;
  if not found then raise exception 'Custom category not found or cannot be archived' using errcode='42501'; end if;
  return jsonb_build_object('id',v_category.id,'archivedAt',v_category.archived_at);
end $$;
revoke all on function public.expense_category_archive_v1(text,uuid,boolean) from public,anon;
grant execute on function public.expense_category_archive_v1(text,uuid,boolean) to authenticated;

create or replace function public.expense_owner_properties_v1()
returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
  if public._expense_actor_valid(auth.uid(),'OWNER_BUSINESS') is not true then
    raise exception 'Owner access required' using errcode='42501';
  end if;
  return coalesce((select jsonb_agg(jsonb_build_object(
    'id',p.id,'name',p.property_name
  ) order by p.property_name,p.id)
    from public.properties p
    where p.owner_id=auth.uid() and public._rent_owner_authorized(p.id) is true), '[]'::jsonb);
end $$;
revoke all on function public.expense_owner_properties_v1() from public,anon;
grant execute on function public.expense_owner_properties_v1() to authenticated;

create or replace function public.expense_save_v1(
  p_scope text,p_expense_id uuid,p_payload jsonb,p_idempotency_key uuid,
  p_expected_updated_at timestamptz default null,p_reason text default null
) returns jsonb language plpgsql security definer set search_path='' as $$
declare
  v_account uuid:=auth.uid();
  v_property uuid:=nullif(p_payload->>'propertyId','')::uuid;
  v_category uuid:=nullif(p_payload->>'categoryId','')::uuid;
  v_amount bigint;
  v_date date;
  v_title text:=btrim(coalesce(p_payload->>'title',''));
  v_method text:=nullif(p_payload->>'paymentMethod','');
  v_vendor text:=nullif(btrim(p_payload->>'vendor'),'');
  v_mobile text:=nullif(btrim(p_payload->>'supplierMobile'),'');
  v_reference text:=nullif(btrim(p_payload->>'referenceNumber'),'');
  v_notes text:=nullif(btrim(p_payload->>'notes'),'');
  v_media uuid:=nullif(p_payload->>'attachmentId','')::uuid;
  v_recurring boolean:=coalesce((p_payload->>'recurring')::boolean,false);
  v_recurring_day smallint;
  v_record public.expense_records%rowtype;
  v_old public.expense_records%rowtype;
  v_schedule public.expense_recurring_schedules%rowtype;
  v_payload_key jsonb;
  v_event text;
  v_previous jsonb;
  v_updated jsonb;
begin
  if p_scope not in ('TENANT_PERSONAL','OWNER_BUSINESS')
    or public._expense_actor_scope(v_account,p_scope,v_property) is not true then
    raise exception 'Expense access denied' using errcode='42501';
  end if;
  if p_payload is null or jsonb_typeof(p_payload)<>'object'
    or p_payload->>'amountPaise' !~ '^[0-9]{1,16}$'
    or p_payload->>'expenseDate' is null then
    raise exception 'Enter a valid amount and expense date';
  end if;
  v_amount:=(p_payload->>'amountPaise')::bigint;
  v_date:=(p_payload->>'expenseDate')::date;
  if v_amount not between 1 and 9007199254740991 then raise exception 'Expense amount is outside the supported range'; end if;
  if v_date>timezone('Asia/Kolkata',now())::date then raise exception 'Expense date cannot be in the future'; end if;
  if char_length(v_title) not between 1 and 120
    or char_length(coalesce(v_vendor,''))>120
    or char_length(coalesce(v_mobile,''))>20
    or char_length(coalesce(v_reference,''))>120
    or char_length(coalesce(v_notes,''))>1000
    or (v_method is not null and v_method not in ('UPI','CASH','DEBIT_CARD','CREDIT_CARD','BANK_TRANSFER','OTHER')) then
    raise exception 'Expense details contain invalid values';
  end if;
  if p_scope='TENANT_PERSONAL' and v_property is not null then
    raise exception 'Personal expenses are not tied to a property';
  end if;
  if v_category is null or not exists(
    select 1 from public.expense_categories c where c.id=v_category and c.scope=p_scope
      and (c.is_default or c.account_id=v_account)
      and (c.archived_at is null or exists(
        select 1 from public.expense_records existing
        where existing.id=p_expense_id and existing.category_id=c.id and existing.account_id=v_account
      ))
  ) then raise exception 'Choose an available category'; end if;
  v_payload_key:=jsonb_build_object('propertyId',v_property,'categoryId',v_category,'title',v_title,
    'amountPaise',v_amount,'expenseDate',v_date,'paymentMethod',v_method,'vendor',v_vendor,
    'supplierMobile',v_mobile,'referenceNumber',v_reference,'notes',v_notes,
    'recurring',v_recurring,'recurringFrequency',coalesce(p_payload->>'recurringFrequency','MONTHLY'),
    'recurringDay',p_payload->>'recurringDay',
    'remindersEnabled',coalesce((p_payload->>'remindersEnabled')::boolean,false),
    'attachmentId',v_media);

  if p_expense_id is null then
    if p_idempotency_key is null then raise exception 'An idempotency key is required'; end if;
    perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
      p_scope||':'||v_account::text||':'||p_idempotency_key::text,0));
    select * into v_record from public.expense_records e
    where e.scope=p_scope and e.account_id=v_account and e.idempotency_key=p_idempotency_key for update;
    if found then
      if v_record.idempotency_payload is distinct from v_payload_key then
        raise exception 'Idempotency key reused with different expense details';
      end if;
      return public.expense_get_v1(v_record.id);
    end if;
    insert into public.expense_records(scope,account_id,property_id,category_id,title,amount_paise,
      expense_date,payment_method,vendor,supplier_mobile,reference_number,notes,idempotency_key,
      idempotency_payload,created_by)
    values(p_scope,v_account,v_property,v_category,v_title,v_amount,v_date,v_method,v_vendor,
      v_mobile,v_reference,v_notes,p_idempotency_key,v_payload_key,v_account)
    returning * into v_record;
    v_event:='CREATED';
    v_previous:=null;
  else
    select * into v_old from public.expense_records e
    where e.id=p_expense_id and e.scope=p_scope and e.account_id=v_account for update;
    if not found or v_old.archived_at is not null
      or public._expense_actor_scope(v_account,p_scope,v_old.property_id) is not true then
      raise exception 'Expense not found or access denied' using errcode='42501';
    end if;
    if v_old.source_rent_payment_id is not null then
      raise exception 'Synchronized rent payments cannot be edited';
    end if;
    if p_expected_updated_at is null or v_old.updated_at is distinct from p_expected_updated_at then
      raise exception 'This expense changed elsewhere. Reload it before saving';
    end if;
    if p_scope='OWNER_BUSINESS' and (p_reason is null or char_length(btrim(p_reason)) not between 3 and 500) then
      raise exception 'Provide an edit reason between 3 and 500 characters';
    end if;
    v_previous:=jsonb_build_object('propertyId',v_old.property_id,'categoryId',v_old.category_id,
      'title',v_old.title,'amountPaise',v_old.amount_paise,'expenseDate',v_old.expense_date,
      'paymentMethod',v_old.payment_method,'vendor',v_old.vendor,'supplierMobile',v_old.supplier_mobile,
      'referenceNumber',v_old.reference_number,'notes',v_old.notes,
      'attachmentId',(select m.id from public.expense_media m where m.expense_id=v_old.id
        and m.detached_at is null and m.status='VERIFIED' order by m.linked_at desc limit 1));
    update public.expense_records e set property_id=v_property,category_id=v_category,title=v_title,
      amount_paise=v_amount,expense_date=v_date,payment_method=v_method,vendor=v_vendor,
      supplier_mobile=v_mobile,reference_number=v_reference,notes=v_notes,updated_at=now()
    where e.id=p_expense_id returning * into v_record;
    v_event:='UPDATED';
  end if;

  if v_media is not null then
    perform 1 from public.expense_media m
    where m.id=v_media and m.scope=p_scope and m.account_id=v_account
      and m.property_id is not distinct from v_record.property_id
      and m.status='VERIFIED' and (m.expense_id is null or m.expense_id=v_record.id)
    for update;
    if not found then raise exception 'Bill is not verified for this expense'; end if;
  end if;
  update public.expense_media m set detached_at=now()
  where m.expense_id=v_record.id and m.detached_at is null and (v_media is null or m.id<>v_media);
  if v_media is not null then
    update public.expense_media m set expense_id=v_record.id,linked_at=coalesce(m.linked_at,now()),detached_at=null
    where m.id=v_media;
  end if;

  if v_recurring then
    if p_scope='OWNER_BUSINESS' and v_property is null then raise exception 'Choose a property for a recurring business expense'; end if;
    if coalesce(p_payload->>'recurringFrequency','MONTHLY')<>'MONTHLY' then raise exception 'Only monthly recurrence is supported'; end if;
    if p_payload->>'recurringDay' !~ '^[0-9]{1,2}$' then raise exception 'Choose a recurring payment day'; end if;
    v_recurring_day:=(p_payload->>'recurringDay')::smallint;
    if v_recurring_day not between 1 and 31 then raise exception 'Recurring payment day must be between 1 and 31'; end if;
    if v_record.recurring_schedule_id is null then
      insert into public.expense_recurring_schedules(scope,account_id,property_id,category_id,title,
        expected_amount_paise,payment_method,vendor,supplier_mobile,reference_number,notes,
        anchor_day,next_due_date,reminders_enabled)
      values(p_scope,v_account,v_property,v_category,v_title,v_amount,v_method,v_vendor,v_mobile,
        v_reference,v_notes,v_recurring_day,public._expense_next_monthly_date(v_date,v_recurring_day),
        coalesce((p_payload->>'remindersEnabled')::boolean,false))
      returning * into v_schedule;
      update public.expense_records set recurring_schedule_id=v_schedule.id,
        recurrence_date=v_record.expense_date where id=v_record.id returning * into v_record;
    else
      update public.expense_recurring_schedules s set category_id=v_category,title=v_title,
        expected_amount_paise=v_amount,payment_method=v_method,vendor=v_vendor,supplier_mobile=v_mobile,
        reference_number=v_reference,notes=v_notes,anchor_day=v_recurring_day,
        reminders_enabled=coalesce((p_payload->>'remindersEnabled')::boolean,false),updated_at=now()
      where s.id=v_record.recurring_schedule_id and s.account_id=v_account
      returning * into v_schedule;
    end if;
    insert into public.expense_recurring_audit_events(schedule_id,scope,account_id,property_id,event,
      updated_values,reason,actor_id)
    values(v_schedule.id,p_scope,v_account,v_property,
      case when p_expense_id is null then 'CREATED' else 'UPDATED' end,
      jsonb_build_object('categoryId',v_schedule.category_id,'title',v_schedule.title,
        'expectedAmountPaise',v_schedule.expected_amount_paise,'anchorDay',v_schedule.anchor_day,
        'nextDueDate',v_schedule.next_due_date,'remindersEnabled',v_schedule.reminders_enabled),
      nullif(btrim(p_reason),''),v_account);
  end if;

  v_updated:=jsonb_build_object('propertyId',v_record.property_id,'categoryId',v_record.category_id,
    'title',v_record.title,'amountPaise',v_record.amount_paise,'expenseDate',v_record.expense_date,
    'paymentMethod',v_record.payment_method,'vendor',v_record.vendor,'supplierMobile',v_record.supplier_mobile,
    'referenceNumber',v_record.reference_number,'notes',v_record.notes,'attachmentId',v_media);
  if p_expense_id is not null and v_previous->>'attachmentId' is distinct from v_updated->>'attachmentId' then
    v_event:=case when v_media is null then 'BILL_REMOVED' else 'BILL_REPLACED' end;
  end if;
  insert into public.expense_audit_events(expense_id,scope,account_id,property_id,event,
    previous_values,updated_values,reason,actor_id)
  values(v_record.id,p_scope,v_account,v_record.property_id,v_event,v_previous,v_updated,
    nullif(btrim(p_reason),''),v_account);
  return public.expense_get_v1(v_record.id);
end $$;
revoke all on function public.expense_save_v1(text,uuid,jsonb,uuid,timestamptz,text) from public,anon;
grant execute on function public.expense_save_v1(text,uuid,jsonb,uuid,timestamptz,text) to authenticated;

create or replace function public.expense_get_v1(p_expense_id uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare v_expense public.expense_records%rowtype;
begin
  select * into v_expense from public.expense_records e where e.id=p_expense_id;
  if not found or v_expense.account_id is distinct from auth.uid()
    or public._expense_actor_scope(auth.uid(),v_expense.scope,v_expense.property_id) is not true then
    raise exception 'Expense not found or access denied' using errcode='42501';
  end if;
  return (select jsonb_build_object(
    'id',e.id,'scope',e.scope,'propertyId',e.property_id,'propertyName',p.property_name,
    'categoryId',e.category_id,'categoryName',c.name,'categoryIcon',c.icon_key,'categoryColor',c.color,
    'title',e.title,'amountPaise',e.amount_paise,'expenseDate',e.expense_date,
    'paymentMethod',e.payment_method,'vendor',e.vendor,'supplierMobile',e.supplier_mobile,
    'referenceNumber',e.reference_number,'notes',e.notes,'recurringScheduleId',e.recurring_schedule_id,
    'recurringDay',(select s.anchor_day from public.expense_recurring_schedules s where s.id=e.recurring_schedule_id),
    'remindersEnabled',(select s.reminders_enabled from public.expense_recurring_schedules s where s.id=e.recurring_schedule_id),
    'recurrenceDate',e.recurrence_date,'sourceRentPaymentId',e.source_rent_payment_id,
    'sourceRentPaymentActive',e.source_rent_payment_active
      and public._expense_rent_payment_current(e.account_id,e.source_rent_payment_id),
    'excludedFromAnalytics',e.excluded_from_analytics,
    'archivedAt',e.archived_at,'archiveReason',e.archive_reason,'createdAt',e.created_at,'updatedAt',e.updated_at,
    'attachmentId',(select m.id from public.expense_media m where m.expense_id=e.id
      and m.detached_at is null and m.status='VERIFIED' order by m.linked_at desc limit 1)
  ) from public.expense_records e
    join public.expense_categories c on c.id=e.category_id
    left join public.properties p on p.id=e.property_id
    where e.id=p_expense_id);
end $$;
revoke all on function public.expense_get_v1(uuid) from public,anon;
grant execute on function public.expense_get_v1(uuid) to authenticated;

create or replace function public.expense_list_v1(
  p_scope text,p_property_id uuid default null,p_from date default null,p_to date default null,
  p_search text default null,p_category_id uuid default null,p_method text default null,
  p_recurring text default 'ALL',p_attachment text default 'ALL',p_state text default 'ACTIVE',
  p_limit integer default 50,p_offset integer default 0
) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare v_user uuid:=auth.uid(); v_result jsonb;
begin
  if p_scope='TENANT_PERSONAL' then
    if public._expense_actor_valid(v_user,p_scope) is not true or p_property_id is not null then
      raise exception 'Personal expense access denied' using errcode='42501';
    end if;
  elsif p_scope='OWNER_BUSINESS' then
    if public._expense_actor_valid(v_user,p_scope) is not true
      or (p_property_id is not null and public._rent_owner_authorized(p_property_id) is not true) then
      raise exception 'Owner expense access denied' using errcode='42501';
    end if;
  else raise exception 'Invalid expense scope'; end if;
  if p_limit is null or p_limit not between 1 and 100 or p_offset is null or p_offset<0
    or (p_from is not null and p_to is not null and p_to<p_from)
    or coalesce(p_recurring,'ALL') not in ('ALL','YES','NO')
    or coalesce(p_attachment,'ALL') not in ('ALL','YES','NO')
    or coalesce(p_state,'ACTIVE') not in ('ACTIVE','ARCHIVED','ALL')
    or (p_method is not null and p_method not in ('UPI','CASH','DEBIT_CARD','CREDIT_CARD','BANK_TRANSFER','OTHER')) then
    raise exception 'Invalid expense history filters';
  end if;
  with filtered as (
    select e.*,c.name category_name,c.icon_key,c.color category_color,p.property_name,
      public._expense_rent_payment_current(v_user,e.source_rent_payment_id) source_rent_payment_current,
      exists(select 1 from public.expense_media m where m.expense_id=e.id and m.detached_at is null and m.status='VERIFIED') has_attachment,
      (select m.id from public.expense_media m where m.expense_id=e.id and m.detached_at is null and m.status='VERIFIED' order by m.linked_at desc limit 1) attachment_id
    from public.expense_records e
    join public.expense_categories c on c.id=e.category_id
    left join public.properties p on p.id=e.property_id
    where e.account_id=v_user and e.scope=p_scope
      and public._expense_actor_scope(v_user,e.scope,e.property_id) is true
      and (p_property_id is null or e.property_id=p_property_id)
      and (p_from is null or e.expense_date>=p_from) and (p_to is null or e.expense_date<=p_to)
      and (p_category_id is null or e.category_id=p_category_id)
      and (p_method is null or e.payment_method=p_method)
      and (coalesce(p_recurring,'ALL')='ALL' or (p_recurring='YES')=(e.recurring_schedule_id is not null))
      and (coalesce(p_attachment,'ALL')='ALL'
        or (p_attachment='YES')=exists(select 1 from public.expense_media m
          where m.expense_id=e.id and m.detached_at is null and m.status='VERIFIED'))
      and (p_search is null or concat_ws(' ',e.title,e.vendor,e.reference_number,c.name,p.property_name)
        ilike '%'||left(btrim(p_search),120)||'%')
      and (coalesce(p_state,'ACTIVE')='ALL'
        or (p_state='ACTIVE' and e.archived_at is null and e.source_rent_payment_active
          and public._expense_rent_payment_current(v_user,e.source_rent_payment_id))
        or (p_state='ARCHIVED' and e.archived_at is not null))
  ), page as (
    select * from filtered order by expense_date desc,created_at desc,id desc limit p_limit offset p_offset
  )
  select jsonb_build_object(
    'items',coalesce((select jsonb_agg(jsonb_build_object(
      'id',x.id,'scope',x.scope,'propertyId',x.property_id,'propertyName',x.property_name,
      'categoryId',x.category_id,'categoryName',x.category_name,'categoryIcon',x.icon_key,
      'categoryColor',x.category_color,'title',x.title,'amountPaise',x.amount_paise,
      'expenseDate',x.expense_date,'paymentMethod',x.payment_method,'vendor',x.vendor,
      'supplierMobile',x.supplier_mobile,'referenceNumber',x.reference_number,'notes',x.notes,
      'recurringScheduleId',x.recurring_schedule_id,
      'recurringDay',(select s.anchor_day from public.expense_recurring_schedules s where s.id=x.recurring_schedule_id),
      'remindersEnabled',(select s.reminders_enabled from public.expense_recurring_schedules s where s.id=x.recurring_schedule_id),
      'recurrenceDate',x.recurrence_date,
      'sourceRentPaymentId',x.source_rent_payment_id,
      'sourceRentPaymentActive',x.source_rent_payment_active and x.source_rent_payment_current,
      'excludedFromAnalytics',x.excluded_from_analytics,'archivedAt',x.archived_at,'archiveReason',x.archive_reason,
      'createdAt',x.created_at,'updatedAt',x.updated_at,'hasAttachment',x.has_attachment,'attachmentId',x.attachment_id
    ) order by x.expense_date desc,x.created_at desc,x.id desc) from page x),'[]'::jsonb),
    'total',(select count(*) from filtered),
    'totalAmountPaise',(select coalesce(sum(amount_paise),0) from filtered
      where archived_at is null and source_rent_payment_active and source_rent_payment_current
        and not excluded_from_analytics),
    'activeCount',(select count(*) from filtered
      where archived_at is null and source_rent_payment_active and source_rent_payment_current
        and not excluded_from_analytics)
  ) into v_result;
  return v_result;
end $$;
revoke all on function public.expense_list_v1(text,uuid,date,date,text,uuid,text,text,text,text,integer,integer) from public,anon;
grant execute on function public.expense_list_v1(text,uuid,date,date,text,uuid,text,text,text,text,integer,integer) to authenticated;

create or replace function public.expense_summary_v1(p_scope text,p_property_id uuid,p_from date,p_to date)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare
  v_user uuid:=auth.uid();
  v_total bigint:=0; v_count bigint:=0; v_income numeric:=0;
  v_previous_total bigint:=0; v_previous_income numeric:=0;
  v_previous_from date; v_previous_to date;
  v_result jsonb;
begin
  if p_from is null or p_to is null or p_to<p_from then raise exception 'Invalid expense reporting period'; end if;
  if p_scope='TENANT_PERSONAL' then
    if public._expense_actor_valid(v_user,p_scope) is not true or p_property_id is not null then
      raise exception 'Personal expense access denied' using errcode='42501';
    end if;
  elsif p_scope='OWNER_BUSINESS' then
    if public._expense_actor_valid(v_user,p_scope) is not true
      or (p_property_id is not null and public._rent_owner_authorized(p_property_id) is not true) then
      raise exception 'Owner expense access denied' using errcode='42501';
    end if;
  else raise exception 'Invalid expense scope'; end if;
  v_previous_to:=p_from-1;
  v_previous_from:=v_previous_to-(p_to-p_from);

  select coalesce(sum(e.amount_paise),0),count(*) into v_total,v_count
  from public.expense_records e
  where e.scope=p_scope and e.account_id=v_user
    and public._expense_actor_scope(v_user,e.scope,e.property_id) is true
    and (p_property_id is null or e.property_id=p_property_id)
    and e.expense_date between p_from and p_to and e.archived_at is null
    and e.source_rent_payment_active and not e.excluded_from_analytics
    and public._expense_rent_payment_current(v_user,e.source_rent_payment_id);
  select coalesce(sum(e.amount_paise),0) into v_previous_total
  from public.expense_records e
  where e.scope=p_scope and e.account_id=v_user
    and public._expense_actor_scope(v_user,e.scope,e.property_id) is true
    and (p_property_id is null or e.property_id=p_property_id)
    and e.expense_date between v_previous_from and v_previous_to and e.archived_at is null
    and e.source_rent_payment_active and not e.excluded_from_analytics
    and public._expense_rent_payment_current(v_user,e.source_rent_payment_id);

  if p_scope='OWNER_BUSINESS' then
    select coalesce(sum(p.amount),0) into v_income
    from public.tenant_rent_payments p
    join public.properties prop on prop.id=p.property_id and prop.owner_id=v_user
    where (p_property_id is null or p.property_id=p_property_id)
      and public._rent_owner_authorized(p.property_id) is true
      and p.received_date between p_from and p_to and p.reversed_at is null
      and not exists(select 1 from public.tenant_payment_corrections c where c.previous_payment_id=p.id);
    select coalesce(sum(p.amount),0) into v_previous_income
    from public.tenant_rent_payments p
    join public.properties prop on prop.id=p.property_id and prop.owner_id=v_user
    where (p_property_id is null or p.property_id=p_property_id)
      and public._rent_owner_authorized(p.property_id) is true
      and p.received_date between v_previous_from and v_previous_to and p.reversed_at is null
      and not exists(select 1 from public.tenant_payment_corrections c where c.previous_payment_id=p.id);
  end if;

  with categories as (
    select c.id,c.name,c.icon_key,c.color,coalesce(sum(e.amount_paise),0) amount_paise
    from public.expense_categories c
    left join public.expense_records e on e.category_id=c.id and e.scope=p_scope and e.account_id=v_user
      and public._expense_actor_scope(v_user,e.scope,e.property_id) is true
      and e.expense_date between p_from and p_to and e.archived_at is null
      and e.source_rent_payment_active and not e.excluded_from_analytics
      and public._expense_rent_payment_current(v_user,e.source_rent_payment_id)
      and (p_property_id is null or e.property_id=p_property_id)
    where c.scope=p_scope and (c.is_default or c.account_id=v_user)
    group by c.id,c.name,c.icon_key,c.color
  ), methods as (
    select coalesce(payment_method,'UNSPECIFIED') method,sum(amount_paise) amount_paise
    from public.expense_records e
    where e.scope=p_scope and e.account_id=v_user and e.expense_date between p_from and p_to
      and e.archived_at is null and e.source_rent_payment_active and not e.excluded_from_analytics
      and public._expense_actor_scope(v_user,e.scope,e.property_id) is true
      and public._expense_rent_payment_current(v_user,e.source_rent_payment_id)
      and (p_property_id is null or e.property_id=p_property_id)
    group by coalesce(payment_method,'UNSPECIFIED')
  ), months as (
    select generate_series(
      date_trunc('month',p_from)::date,
      date_trunc('month',p_to)::date,
      interval '1 month'
    )::date month_start
  ), monthly_expenses as (
    select date_trunc('month',e.expense_date)::date month_start,sum(e.amount_paise) amount_paise
    from public.expense_records e
    where e.scope=p_scope and e.account_id=v_user and e.expense_date between p_from and p_to
      and e.archived_at is null and e.source_rent_payment_active and not e.excluded_from_analytics
      and public._expense_actor_scope(v_user,e.scope,e.property_id) is true
      and public._expense_rent_payment_current(v_user,e.source_rent_payment_id)
      and (p_property_id is null or e.property_id=p_property_id)
    group by date_trunc('month',e.expense_date)::date
  ), monthly_income as (
    select date_trunc('month',p.received_date)::date month_start,sum(p.amount) amount
    from public.tenant_rent_payments p
    join public.properties prop on prop.id=p.property_id and prop.owner_id=v_user
    where p_scope='OWNER_BUSINESS'
      and (p_property_id is null or p.property_id=p_property_id)
      and public._rent_owner_authorized(p.property_id) is true
      and p.received_date between p_from and p_to and p.reversed_at is null
      and not exists(select 1 from public.tenant_payment_corrections c where c.previous_payment_id=p.id)
    group by date_trunc('month',p.received_date)::date
  ), monthly as (
    select m.month_start,
      coalesce(e.amount_paise,0)::bigint expense_amount_paise,
      round(coalesce(i.amount,0)*100)::bigint income_amount_paise
    from months m
    left join monthly_expenses e on e.month_start=m.month_start
    left join monthly_income i on i.month_start=m.month_start
  ), budget_rows as (
    select b.id,b.category_id,b.limit_paise,b.alert_threshold_pct,c.name category_name,
      coalesce(sum(e.amount_paise),0) spent_paise
    from public.expense_budgets b
    left join public.expense_categories c on c.id=b.category_id
    left join public.expense_records e on e.account_id=b.account_id and e.scope=b.scope
      and (
        b.scope='TENANT_PERSONAL'
        or (
          b.scope='OWNER_BUSINESS'
          and e.property_id is not distinct from b.property_id
        )
      )
      and date_trunc('month',e.expense_date)::date=b.month_start
      and (b.category_id is null or e.category_id=b.category_id)
      and e.archived_at is null and e.source_rent_payment_active and not e.excluded_from_analytics
      and public._expense_actor_scope(v_user,e.scope,e.property_id) is true
      and public._expense_rent_payment_current(v_user,e.source_rent_payment_id)
    where b.scope=p_scope and b.account_id=v_user
      and b.month_start=date_trunc('month',p_to)::date
      and public._expense_actor_scope(v_user,b.scope,b.property_id) is true
      and (p_property_id is null or b.property_id is not distinct from p_property_id)
    group by b.id,b.category_id,b.limit_paise,b.alert_threshold_pct,c.name
  ), supplier_totals as (
    select coalesce(nullif(btrim(e.vendor),''),'Unspecified') supplier,sum(e.amount_paise)::bigint amount_paise
    from public.expense_records e
    where p_scope='OWNER_BUSINESS' and e.scope=p_scope and e.account_id=v_user
      and (p_property_id is null or e.property_id=p_property_id)
      and e.expense_date between p_from and p_to and e.archived_at is null
      and e.source_rent_payment_active and not e.excluded_from_analytics
      and public._expense_actor_scope(v_user,e.scope,e.property_id) is true
      and public._expense_rent_payment_current(v_user,e.source_rent_payment_id)
    group by coalesce(nullif(btrim(e.vendor),''),'Unspecified')
  ), property_totals as (
    select p.id property_id,p.property_name name,coalesce(sum(e.amount_paise),0)::bigint amount_paise
    from public.properties p
    left join public.expense_records e on e.property_id=p.id and e.scope='OWNER_BUSINESS'
      and e.account_id=v_user and e.expense_date between p_from and p_to and e.archived_at is null
      and e.source_rent_payment_active and not e.excluded_from_analytics
      and public._expense_actor_scope(v_user,e.scope,e.property_id) is true
      and public._expense_rent_payment_current(v_user,e.source_rent_payment_id)
    where p_scope='OWNER_BUSINESS' and p.owner_id=v_user
      and public._rent_owner_authorized(p.id) is true
      and (p_property_id is null or p.id=p_property_id)
    group by p.id,p.property_name
  )
  select jsonb_build_object(
    'scope',p_scope,'from',p_from,'to',p_to,'totalExpensePaise',v_total,
    'transactionCount',v_count,'previousExpensePaise',v_previous_total,
    'rentIncomePaise',round(v_income*100)::bigint,'previousRentIncomePaise',round(v_previous_income*100)::bigint,
    'netCashSurplusPaise',round(v_income*100)::bigint-v_total,
    'expenseToIncomePct',case when v_income>0 then round(v_total/(v_income*100)*100,2) else null end,
    'byCategory',coalesce((select jsonb_agg(jsonb_build_object(
      'categoryId',id,'name',name,'iconKey',icon_key,'color',color,'amountPaise',amount_paise
    ) order by amount_paise desc,name) from categories),'[]'::jsonb),
    'byMethod',coalesce((select jsonb_object_agg(method,amount_paise) from methods),'{}'::jsonb),
    'monthlyTrend',coalesce((select jsonb_agg(jsonb_build_object(
      'month',month_start,'amountPaise',expense_amount_paise,
      'expenseAmountPaise',expense_amount_paise,'incomeAmountPaise',income_amount_paise
    )
      order by month_start) from monthly),'[]'::jsonb),
    'supplierTotals',coalesce((select jsonb_agg(jsonb_build_object(
      'supplier',supplier,'amountPaise',amount_paise) order by amount_paise desc,supplier)
      from supplier_totals),'[]'::jsonb),
    'propertyTotals',coalesce((select jsonb_agg(jsonb_build_object(
      'propertyId',property_id,'propertyName',name,'amountPaise',amount_paise)
      order by amount_paise desc,name) from property_totals),'[]'::jsonb),
    'budgets',coalesce((select jsonb_agg(jsonb_build_object('id',id,'categoryId',category_id,
      'categoryName',category_name,'limitPaise',limit_paise,'spentPaise',spent_paise,
      'alertThresholdPct',alert_threshold_pct) order by category_name nulls first) from budget_rows),'[]'::jsonb)
  ) into v_result;
  return v_result;
end $$;
revoke all on function public.expense_summary_v1(text,uuid,date,date) from public,anon;
grant execute on function public.expense_summary_v1(text,uuid,date,date) to authenticated;

create or replace function public.expense_archive_v1(p_expense_id uuid,p_reason text)
returns jsonb language plpgsql security definer set search_path='' as $$
declare v_expense public.expense_records%rowtype; v_previous jsonb;
begin
  select * into v_expense from public.expense_records e where e.id=p_expense_id for update;
  if not found or v_expense.account_id is distinct from auth.uid()
    or public._expense_actor_scope(auth.uid(),v_expense.scope,v_expense.property_id) is not true then
    raise exception 'Expense not found or access denied' using errcode='42501';
  end if;
  if v_expense.source_rent_payment_id is not null then
    raise exception 'Synchronized rent payments cannot be archived';
  end if;
  if p_reason is null or char_length(btrim(p_reason)) not between 3 and 500 then
    raise exception 'Provide a reason between 3 and 500 characters';
  end if;
  if v_expense.archived_at is not null then
    return jsonb_build_object('id',v_expense.id,'archivedAt',v_expense.archived_at);
  end if;
  v_previous:=jsonb_build_object('title',v_expense.title,'amountPaise',v_expense.amount_paise,
    'expenseDate',v_expense.expense_date,'categoryId',v_expense.category_id,
    'sourceRentPaymentId',v_expense.source_rent_payment_id);
  update public.expense_records set archived_at=now(),archived_by=auth.uid(),
    archive_reason=btrim(p_reason),updated_at=now() where id=p_expense_id returning * into v_expense;
  insert into public.expense_audit_events(expense_id,scope,account_id,property_id,event,
    previous_values,updated_values,reason,actor_id)
  values(v_expense.id,v_expense.scope,v_expense.account_id,v_expense.property_id,'ARCHIVED',
    v_previous,jsonb_build_object('archivedAt',v_expense.archived_at),btrim(p_reason),auth.uid());
  return jsonb_build_object('id',v_expense.id,'archivedAt',v_expense.archived_at);
end $$;
revoke all on function public.expense_archive_v1(uuid,text) from public,anon;
grant execute on function public.expense_archive_v1(uuid,text) to authenticated;

create or replace function public.expense_audit_history_v1(p_expense_id uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare v_expense public.expense_records%rowtype;
begin
  select * into v_expense from public.expense_records where id=p_expense_id;
  if not found or v_expense.account_id is distinct from auth.uid()
    or public._expense_actor_scope(auth.uid(),v_expense.scope,v_expense.property_id) is not true then
    raise exception 'Expense not found or access denied' using errcode='42501';
  end if;
  return coalesce((select jsonb_agg(jsonb_build_object(
    'id',a.id,'event',a.event,'previousValues',a.previous_values,'updatedValues',a.updated_values,
    'reason',a.reason,'actorId',a.actor_id,'actorName',p.full_name,'createdAt',a.created_at
  ) order by a.id desc) from public.expense_audit_events a
    left join public.profiles p on p.id=a.actor_id where a.expense_id=p_expense_id),'[]'::jsonb);
end $$;
revoke all on function public.expense_audit_history_v1(uuid) from public,anon;
grant execute on function public.expense_audit_history_v1(uuid) to authenticated;

create or replace function public.expense_recurring_history_v1(p_schedule_id uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare v_schedule public.expense_recurring_schedules%rowtype;
begin
  select * into v_schedule from public.expense_recurring_schedules s where s.id=p_schedule_id;
  if not found or v_schedule.account_id is distinct from auth.uid()
    or public._expense_actor_scope(auth.uid(),v_schedule.scope,v_schedule.property_id) is not true then
    raise exception 'Recurring expense not found or access denied' using errcode='42501';
  end if;
  return coalesce((select jsonb_agg(jsonb_build_object(
    'id',a.id,'event',a.event,'previousValues',a.previous_values,'updatedValues',a.updated_values,
    'reason',a.reason,'actorId',a.actor_id,'actorName',p.full_name,'createdAt',a.created_at
  ) order by a.id desc) from public.expense_recurring_audit_events a
    left join public.profiles p on p.id=a.actor_id where a.schedule_id=p_schedule_id),'[]'::jsonb);
end $$;
revoke all on function public.expense_recurring_history_v1(uuid) from public,anon;
grant execute on function public.expense_recurring_history_v1(uuid) to authenticated;

create or replace function public.expense_budget_upsert_v1(
  p_scope text,p_property_id uuid,p_month_start date,p_category_id uuid,p_limit_paise bigint,p_threshold smallint
) returns jsonb language plpgsql security definer set search_path='' as $$
declare v_budget public.expense_budgets%rowtype;
begin
  if public._expense_actor_scope(auth.uid(),p_scope,p_property_id) is not true
    or (p_scope='TENANT_PERSONAL' and p_property_id is not null)
    or p_month_start is null or extract(day from p_month_start)<>1
    or p_limit_paise not between 1 and 9007199254740991
    or p_threshold not between 50 and 100 then
    raise exception 'Invalid budget or expense access';
  end if;
  if p_category_id is not null and not exists(
    select 1 from public.expense_categories c where c.id=p_category_id and c.scope=p_scope
      and (c.is_default or c.account_id=auth.uid())
  ) then raise exception 'Budget category is unavailable'; end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    p_scope||':'||auth.uid()::text||':'||coalesce(p_property_id::text,'<NULL_PROPERTY>')||':'||
      p_month_start::text||':'||coalesce(p_category_id::text,'<NULL_CATEGORY>'),0));
  select * into v_budget from public.expense_budgets b
  where b.scope=p_scope and b.account_id=auth.uid()
    and b.property_id is not distinct from p_property_id
    and b.month_start=p_month_start and b.category_id is not distinct from p_category_id
  for update;
  if found then
    update public.expense_budgets set limit_paise=p_limit_paise,
      alert_threshold_pct=p_threshold,updated_at=now()
    where id=v_budget.id returning * into v_budget;
  else
    insert into public.expense_budgets(scope,account_id,property_id,month_start,category_id,limit_paise,alert_threshold_pct)
    values(p_scope,auth.uid(),p_property_id,p_month_start,p_category_id,p_limit_paise,p_threshold)
    returning * into v_budget;
  end if;
  return jsonb_build_object('id',v_budget.id,'scope',v_budget.scope,'propertyId',v_budget.property_id,
    'monthStart',v_budget.month_start,'categoryId',v_budget.category_id,'limitPaise',v_budget.limit_paise,
    'alertThresholdPct',v_budget.alert_threshold_pct);
end $$;
revoke all on function public.expense_budget_upsert_v1(text,uuid,date,uuid,bigint,smallint) from public,anon;
grant execute on function public.expense_budget_upsert_v1(text,uuid,date,uuid,bigint,smallint) to authenticated;

create or replace function public.expense_recurring_list_v1(p_scope text,p_property_id uuid default null)
returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
  if p_scope='TENANT_PERSONAL' then
    if public._expense_actor_valid(auth.uid(),p_scope) is not true or p_property_id is not null then
      raise exception 'Personal expense access denied' using errcode='42501';
    end if;
  elsif p_scope='OWNER_BUSINESS' then
    if public._expense_actor_valid(auth.uid(),p_scope) is not true
      or (p_property_id is not null and public._rent_owner_authorized(p_property_id) is not true) then
      raise exception 'Owner expense access denied' using errcode='42501';
    end if;
  else raise exception 'Invalid expense scope'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object(
    'id',s.id,'scope',s.scope,'propertyId',s.property_id,'propertyName',p.property_name,
    'categoryId',s.category_id,'categoryName',c.name,'categoryIcon',c.icon_key,'categoryColor',c.color,
    'title',s.title,'expectedAmountPaise',s.expected_amount_paise,'paymentMethod',s.payment_method,
    'vendor',s.vendor,'supplierMobile',s.supplier_mobile,'referenceNumber',s.reference_number,
    'notes',s.notes,'anchorDay',s.anchor_day,'nextDueDate',s.next_due_date,
    'remindersEnabled',s.reminders_enabled,'status',s.status,'lastConfirmedDate',s.last_confirmed_date,
    'updatedAt',s.updated_at,
    'history',(select coalesce(jsonb_agg(jsonb_build_object('id',e.id,'date',e.recurrence_date,
      'amountPaise',e.amount_paise,'expenseDate',e.expense_date) order by e.recurrence_date desc),'[]'::jsonb)
      from public.expense_records e where e.recurring_schedule_id=s.id)
  ) order by s.next_due_date,s.title,s.id)
  from public.expense_recurring_schedules s
  join public.expense_categories c on c.id=s.category_id
  left join public.properties p on p.id=s.property_id
  where s.account_id=auth.uid() and s.scope=p_scope
    and public._expense_actor_scope(auth.uid(),s.scope,s.property_id) is true
    and (p_property_id is null or s.property_id=p_property_id)), '[]'::jsonb);
end $$;
revoke all on function public.expense_recurring_list_v1(text,uuid) from public,anon;
grant execute on function public.expense_recurring_list_v1(text,uuid) to authenticated;

create or replace function public.expense_recurring_action_v1(p_schedule_id uuid,p_action text)
returns jsonb language plpgsql security definer set search_path='' as $$
declare v_schedule public.expense_recurring_schedules%rowtype;
  v_previous_status text;
begin
  select * into v_schedule from public.expense_recurring_schedules s
  where s.id=p_schedule_id and s.account_id=auth.uid() for update;
  if not found or public._expense_actor_scope(auth.uid(),v_schedule.scope,v_schedule.property_id) is not true then
    raise exception 'Recurring expense not found or access denied' using errcode='42501';
  end if;
  if p_action is null or p_action not in ('PAUSE','RESUME','ARCHIVE') then
    raise exception 'Invalid recurring expense action';
  end if;
  v_previous_status:=v_schedule.status;
  update public.expense_recurring_schedules set
    status=case p_action when 'PAUSE' then 'PAUSED' when 'RESUME' then 'ACTIVE' else 'ARCHIVED' end,
    updated_at=now()
  where id=p_schedule_id returning * into v_schedule;
  insert into public.expense_recurring_audit_events(schedule_id,scope,account_id,property_id,event,
    previous_values,updated_values,actor_id)
  values(v_schedule.id,v_schedule.scope,v_schedule.account_id,v_schedule.property_id,
    case p_action when 'PAUSE' then 'PAUSED' when 'RESUME' then 'RESUMED' else 'ARCHIVED' end,
    jsonb_build_object('status',v_previous_status),jsonb_build_object('status',v_schedule.status),auth.uid());
  return jsonb_build_object('id',v_schedule.id,'status',v_schedule.status,'updatedAt',v_schedule.updated_at);
end $$;
revoke all on function public.expense_recurring_action_v1(uuid,text) from public,anon;
grant execute on function public.expense_recurring_action_v1(uuid,text) to authenticated;

create or replace function public.expense_recurring_update_v1(
  p_schedule_id uuid,p_payload jsonb,p_expected_updated_at timestamptz,p_reason text default null
) returns jsonb language plpgsql security definer set search_path='' as $$
declare
  v_schedule public.expense_recurring_schedules%rowtype;
  v_category uuid:=nullif(p_payload->>'categoryId','')::uuid;
  v_title text:=btrim(coalesce(p_payload->>'title',''));
  v_amount bigint;
  v_method text:=nullif(p_payload->>'paymentMethod','');
  v_vendor text:=nullif(btrim(p_payload->>'vendor'),'');
  v_mobile text:=nullif(btrim(p_payload->>'supplierMobile'),'');
  v_reference text:=nullif(btrim(p_payload->>'referenceNumber'),'');
  v_notes text:=nullif(btrim(p_payload->>'notes'),'');
  v_day smallint;
  v_previous jsonb;
begin
  select * into v_schedule from public.expense_recurring_schedules s
  where s.id=p_schedule_id and s.account_id=auth.uid() for update;
  if not found or public._expense_actor_scope(auth.uid(),v_schedule.scope,v_schedule.property_id) is not true then
    raise exception 'Recurring expense not found or access denied' using errcode='42501';
  end if;
  if p_expected_updated_at is null or v_schedule.updated_at is distinct from p_expected_updated_at then
    raise exception 'This recurring expense changed elsewhere. Reload it before saving';
  end if;
  if p_payload is null or jsonb_typeof(p_payload)<>'object'
    or p_payload->>'amountPaise' !~ '^[0-9]{1,16}$'
    or p_payload->>'anchorDay' !~ '^[0-9]{1,2}$' then
    raise exception 'Enter valid recurring expense details';
  end if;
  v_amount:=(p_payload->>'amountPaise')::bigint;
  v_day:=(p_payload->>'anchorDay')::smallint;
  if char_length(v_title) not between 1 and 120
    or v_amount not between 1 and 9007199254740991 or v_day not between 1 and 31
    or char_length(coalesce(v_vendor,''))>120 or char_length(coalesce(v_mobile,''))>20
    or char_length(coalesce(v_reference,''))>120 or char_length(coalesce(v_notes,''))>1000
    or (v_method is not null and v_method not in ('UPI','CASH','DEBIT_CARD','CREDIT_CARD','BANK_TRANSFER','OTHER'))
    or not exists(select 1 from public.expense_categories c
      where c.id=v_category and c.scope=v_schedule.scope and c.archived_at is null
        and (c.is_default or c.account_id=auth.uid())) then
    raise exception 'Recurring expense details are invalid';
  end if;
  if v_schedule.scope='OWNER_BUSINESS' and (p_reason is null or char_length(btrim(p_reason)) not between 3 and 500) then
    raise exception 'Provide an edit reason between 3 and 500 characters';
  end if;
  v_previous:=jsonb_build_object('categoryId',v_schedule.category_id,'title',v_schedule.title,
    'expectedAmountPaise',v_schedule.expected_amount_paise,'paymentMethod',v_schedule.payment_method,
    'vendor',v_schedule.vendor,'supplierMobile',v_schedule.supplier_mobile,
    'referenceNumber',v_schedule.reference_number,'notes',v_schedule.notes,
    'anchorDay',v_schedule.anchor_day,'remindersEnabled',v_schedule.reminders_enabled);
  update public.expense_recurring_schedules set category_id=v_category,title=v_title,
    expected_amount_paise=v_amount,payment_method=v_method,vendor=v_vendor,supplier_mobile=v_mobile,
    reference_number=v_reference,notes=v_notes,anchor_day=v_day,
    reminders_enabled=coalesce((p_payload->>'remindersEnabled')::boolean,false),updated_at=now()
  where id=p_schedule_id returning * into v_schedule;
  insert into public.expense_recurring_audit_events(schedule_id,scope,account_id,property_id,event,
    previous_values,updated_values,reason,actor_id)
  values(v_schedule.id,v_schedule.scope,v_schedule.account_id,v_schedule.property_id,'UPDATED',v_previous,
    jsonb_build_object('categoryId',v_schedule.category_id,'title',v_schedule.title,
      'expectedAmountPaise',v_schedule.expected_amount_paise,'paymentMethod',v_schedule.payment_method,
      'vendor',v_schedule.vendor,'supplierMobile',v_schedule.supplier_mobile,
      'referenceNumber',v_schedule.reference_number,'notes',v_schedule.notes,
      'anchorDay',v_schedule.anchor_day,'nextDueDate',v_schedule.next_due_date,
      'remindersEnabled',v_schedule.reminders_enabled),nullif(btrim(p_reason),''),auth.uid());
  return jsonb_build_object('id',v_schedule.id,'title',v_schedule.title,
    'expectedAmountPaise',v_schedule.expected_amount_paise,'nextDueDate',v_schedule.next_due_date,
    'anchorDay',v_schedule.anchor_day,'updatedAt',v_schedule.updated_at);
end $$;
revoke all on function public.expense_recurring_update_v1(uuid,jsonb,timestamptz,text) from public,anon;
grant execute on function public.expense_recurring_update_v1(uuid,jsonb,timestamptz,text) to authenticated;

create or replace function public.expense_recurring_mark_paid_v1(
  p_schedule_id uuid,p_occurrence_date date,p_amount_paise bigint,p_idempotency_key uuid
) returns jsonb language plpgsql security definer set search_path='' as $$
declare v_schedule public.expense_recurring_schedules%rowtype; v_record public.expense_records%rowtype;
  v_previous_due date;
begin
  select * into v_schedule from public.expense_recurring_schedules s
  where s.id=p_schedule_id and s.account_id=auth.uid() for update;
  if not found or public._expense_actor_scope(auth.uid(),v_schedule.scope,v_schedule.property_id) is not true then
    raise exception 'Recurring expense not found or access denied' using errcode='42501';
  end if;
  if p_amount_paise is null or p_amount_paise not between 1 and 9007199254740991
    or p_occurrence_date is null or p_idempotency_key is null then
    raise exception 'This recurring expense is not due or has invalid payment details';
  end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    v_schedule.scope||':'||v_schedule.account_id::text||':'||p_idempotency_key::text,0));
  select * into v_record from public.expense_records e
    where e.scope=v_schedule.scope and e.account_id=v_schedule.account_id
      and e.idempotency_key=p_idempotency_key for update;
  if found then
    if v_record.recurring_schedule_id is distinct from p_schedule_id
      or v_record.recurrence_date is distinct from p_occurrence_date
      or v_record.amount_paise is distinct from p_amount_paise then
      raise exception 'This idempotency key was already used for different expense details';
    end if;
    return public.expense_get_v1(v_record.id);
  end if;
  v_previous_due:=v_schedule.next_due_date;
  select * into v_record from public.expense_records e
    where e.recurring_schedule_id=p_schedule_id and e.recurrence_date=p_occurrence_date
    for update;
  if found then
    if v_record.idempotency_key is distinct from p_idempotency_key
      or v_record.amount_paise is distinct from p_amount_paise then
      raise exception 'This recurring occurrence was already recorded with different details';
    end if;
    return public.expense_get_v1(v_record.id);
  end if;
  if v_schedule.status<>'ACTIVE' or p_occurrence_date is distinct from v_schedule.next_due_date
    or p_occurrence_date>timezone('Asia/Kolkata',now())::date then
    raise exception 'This recurring expense is not due or has invalid payment details';
  end if;
  insert into public.expense_records(scope,account_id,property_id,category_id,title,amount_paise,
    expense_date,payment_method,vendor,supplier_mobile,reference_number,notes,
    recurring_schedule_id,recurrence_date,idempotency_key,created_by)
  values(v_schedule.scope,v_schedule.account_id,v_schedule.property_id,v_schedule.category_id,
    v_schedule.title,p_amount_paise,p_occurrence_date,v_schedule.payment_method,v_schedule.vendor,
    v_schedule.supplier_mobile,v_schedule.reference_number,v_schedule.notes,
    v_schedule.id,p_occurrence_date,p_idempotency_key,auth.uid())
  returning * into v_record;
  update public.expense_recurring_schedules set next_due_date=
    public._expense_next_monthly_date(p_occurrence_date,v_schedule.anchor_day),
    last_confirmed_date=p_occurrence_date,updated_at=now() where id=p_schedule_id;
  insert into public.expense_audit_events(expense_id,scope,account_id,property_id,event,
    previous_values,updated_values,actor_id)
  values(v_record.id,v_record.scope,v_record.account_id,v_record.property_id,'RECURRING_PAID',
    null,jsonb_build_object('occurrenceDate',p_occurrence_date,'amountPaise',p_amount_paise),auth.uid());
  insert into public.expense_recurring_audit_events(schedule_id,scope,account_id,property_id,event,
    previous_values,updated_values,actor_id)
  values(v_schedule.id,v_schedule.scope,v_schedule.account_id,v_schedule.property_id,'PAYMENT_CONFIRMED',
    jsonb_build_object('nextDueDate',v_previous_due),
    jsonb_build_object('occurrenceDate',p_occurrence_date,'amountPaise',p_amount_paise),auth.uid());
  return public.expense_get_v1(v_record.id);
end $$;
revoke all on function public.expense_recurring_mark_paid_v1(uuid,date,bigint,uuid) from public,anon;
grant execute on function public.expense_recurring_mark_paid_v1(uuid,date,bigint,uuid) to authenticated;

create or replace function public.expense_sync_rent_payments_v1()
returns jsonb language plpgsql security definer set search_path='' as $$
declare v_user uuid:=auth.uid(); v_inserted integer:=0; v_updated integer:=0; v_category uuid;
begin
  if public._expense_actor_valid(v_user,'TENANT_PERSONAL') is not true then
    raise exception 'An active tenant account is required' using errcode='42501';
  end if;
  select id into v_category from public.expense_categories
  where scope='TENANT_PERSONAL' and is_default and lower(name)='pg rent';
  with changed as (
    update public.expense_records e set source_rent_payment_active=false,updated_at=now()
    where e.account_id=v_user and e.scope='TENANT_PERSONAL' and e.source_rent_payment_id is not null
      and e.source_rent_payment_active and (
        exists(select 1 from public.tenant_rent_payments p
          where p.id=e.source_rent_payment_id and p.reversed_at is not null)
        or exists(select 1 from public.tenant_payment_corrections c
          where c.previous_payment_id=e.source_rent_payment_id)
      )
    returning e.id,e.scope,e.account_id,e.property_id,e.source_rent_payment_id,e.source_rent_payment_active
  ), logged as (
    insert into public.expense_audit_events(expense_id,scope,account_id,property_id,event,updated_values,actor_id)
    select id,scope,account_id,property_id,'RENT_PAYMENT_SYNCED',
      jsonb_build_object('rentPaymentId',source_rent_payment_id,'active',source_rent_payment_active),v_user
    from changed returning id
  )
  select count(*) into v_updated from logged;

  with inserted as (
    insert into public.expense_records(scope,account_id,property_id,category_id,title,amount_paise,
      expense_date,payment_method,notes,source_rent_payment_id,source_rent_payment_active,created_by)
    select 'TENANT_PERSONAL',v_user,s.property_id,v_category,
      'PG Rent - '||coalesce(i.invoice_number,'Rent payment'),
      round(p.amount*100)::bigint,p.received_date,
      case p.method when 'CASH' then 'CASH' when 'UPI' then 'UPI' when 'BANK_TRANSFER' then 'BANK_TRANSFER' when 'CARD' then 'CREDIT_CARD' else 'OTHER' end,
      'Imported from verified PG rent payment '||p.receipt_number,p.id,true,v_user
    from public.tenant_rent_payments p
    join public.tenant_stays s on s.id=p.stay_id and s.user_id=v_user
    left join lateral (
      select i.invoice_number from public.tenant_payment_allocations a
      join public.tenant_rent_invoices i on i.id=a.invoice_id
      where a.payment_id=p.id order by i.period_start,i.id limit 1
    ) i on true
    where p.reversed_at is null
      and not exists(select 1 from public.tenant_payment_corrections c where c.previous_payment_id=p.id)
      and not exists(select 1 from public.expense_records e where e.source_rent_payment_id=p.id)
    on conflict do nothing
    returning id,scope,account_id,property_id,source_rent_payment_id,source_rent_payment_active
  ), logged as (
    insert into public.expense_audit_events(expense_id,scope,account_id,property_id,event,updated_values,actor_id)
    select id,scope,account_id,property_id,'RENT_PAYMENT_SYNCED',
      jsonb_build_object('rentPaymentId',source_rent_payment_id,'active',source_rent_payment_active),v_user
    from inserted returning id
  )
  select count(*) into v_inserted from logged;
  return jsonb_build_object('inserted',v_inserted,'superseded',v_updated);
end $$;
revoke all on function public.expense_sync_rent_payments_v1() from public,anon;
grant execute on function public.expense_sync_rent_payments_v1() to authenticated;

create or replace function public.expense_owner_rent_income_v1(
  p_property_id uuid,p_from date,p_to date,p_search text,p_limit integer,p_offset integer
) returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
  if public._expense_actor_valid(auth.uid(),'OWNER_BUSINESS') is not true
    or (p_property_id is not null and public._rent_owner_authorized(p_property_id) is not true)
    or p_limit is null or p_limit not between 1 and 100 or p_offset is null or p_offset<0
    or (p_from is not null and p_to is not null and p_to<p_from) then
    raise exception 'Invalid rent income request or owner access denied' using errcode='42501';
  end if;
  return (
    with filtered as (
      select p.id,p.property_id,prop.property_name,p.stay_id,o.full_name tenant_name,p.amount,
        p.method,p.received_date,p.receipt_number,p.reference,p.media_id
      from public.tenant_rent_payments p
      join public.properties prop on prop.id=p.property_id
      join public.tenant_stays s on s.id=p.stay_id
      join public.tenant_onboardings o on o.id=s.onboarding_id
      where prop.owner_id=auth.uid() and public._rent_owner_authorized(p.property_id) is true
        and (p_property_id is null or p.property_id=p_property_id)
        and (p_from is null or p.received_date>=p_from) and (p_to is null or p.received_date<=p_to)
        and p.reversed_at is null
        and not exists(select 1 from public.tenant_payment_corrections c where c.previous_payment_id=p.id)
        and (p_search is null or concat_ws(' ',o.full_name,p.receipt_number,p.reference,prop.property_name)
          ilike '%'||left(btrim(p_search),120)||'%')
    ), page as (
      select * from filtered order by received_date desc,id desc limit p_limit offset p_offset
    )
    select jsonb_build_object(
      'items',coalesce((select jsonb_agg(jsonb_build_object(
        'id',id,'propertyId',property_id,'propertyName',property_name,'stayId',stay_id,
        'tenantName',tenant_name,'amount',amount,'paymentMethod',method,'receivedDate',received_date,
        'receiptNumber',receipt_number,'reference',reference,'mediaId',media_id
      ) order by received_date desc,id desc) from page),'[]'::jsonb),
      'total',(select count(*) from filtered),
      'totalAmount',coalesce((select sum(amount) from filtered),0)
    )
  );
end $$;
revoke all on function public.expense_owner_rent_income_v1(uuid,date,date,text,integer,integer) from public,anon;
grant execute on function public.expense_owner_rent_income_v1(uuid,date,date,text,integer,integer) to authenticated;

create or replace function public.expense_audit_immutable_v1()
returns trigger language plpgsql set search_path='' as $$
begin
  raise exception 'Expense audit history is immutable';
end $$;
revoke all on function public.expense_audit_immutable_v1() from public,anon,authenticated;
create trigger expense_audit_immutable before update or delete on public.expense_audit_events
  for each row execute function public.expense_audit_immutable_v1();
create trigger expense_recurring_audit_immutable before update or delete on public.expense_recurring_audit_events
  for each row execute function public.expense_audit_immutable_v1();

create or replace function public.service_expense_media_reserve_v1(
  p_actor uuid,p_scope text,p_property_id uuid,p_request_key uuid,p_filename text,
  p_mime text,p_bytes integer,p_sha256 text,p_bucket text
) returns jsonb language plpgsql security definer set search_path='' as $$
declare v_media public.expense_media%rowtype;
begin
  if p_bucket is distinct from 'pgbuddy-expense-private'
    or p_request_key is null or p_filename is null or char_length(btrim(p_filename)) not between 1 and 120
    or p_mime not in ('image/jpeg','image/png','image/webp')
    or p_bytes not between 1 and 5242880 or p_sha256 !~ '^[0-9a-f]{64}$'
    or public._expense_actor_scope(p_actor,p_scope,p_property_id) is not true then
    raise exception 'Invalid bill upload request or expense access denied' using errcode='42501';
  end if;
  select * into v_media from public.expense_media m
  where m.account_id=p_actor and m.request_key=p_request_key for update;
  if found then
    if v_media.scope<>p_scope or v_media.property_id is distinct from p_property_id
      or v_media.filename<>btrim(p_filename) or v_media.mime<>p_mime
      or v_media.bytes<>p_bytes or v_media.sha256<>p_sha256 or v_media.bucket<>p_bucket then
      raise exception 'Upload request key was reused with different file details';
    end if;
    if v_media.status='FINALIZING' and v_media.finalization_expires_at<=now() then
      update public.expense_media set status='PENDING',finalization_token=null,
        finalization_expires_at=null,upload_expires_at=now()+interval '5 minutes'
      where id=v_media.id returning * into v_media;
    elsif v_media.status='PENDING' and v_media.upload_expires_at<=now() then
      update public.expense_media set upload_expires_at=now()+interval '5 minutes'
      where id=v_media.id returning * into v_media;
    end if;
    return to_jsonb(v_media);
  end if;
  perform 1 from public.profiles where id=p_actor for update;
  select * into v_media from public.expense_media m
  where m.account_id=p_actor and m.request_key=p_request_key for update;
  if found then
    if v_media.scope<>p_scope or v_media.property_id is distinct from p_property_id
      or v_media.filename<>btrim(p_filename) or v_media.mime<>p_mime
      or v_media.bytes<>p_bytes or v_media.sha256<>p_sha256 or v_media.bucket<>p_bucket then
      raise exception 'Upload request key was reused with different file details';
    end if;
    if v_media.status='FINALIZING' and v_media.finalization_expires_at<=now() then
      update public.expense_media set status='PENDING',finalization_token=null,
        finalization_expires_at=null,upload_expires_at=now()+interval '5 minutes'
      where id=v_media.id returning * into v_media;
    elsif v_media.status='PENDING' and v_media.upload_expires_at<=now() then
      update public.expense_media set upload_expires_at=now()+interval '5 minutes'
      where id=v_media.id returning * into v_media;
    end if;
    return to_jsonb(v_media);
  end if;
  if (select count(*) from public.expense_media m where m.account_id=p_actor
      and m.status in ('PENDING','FINALIZING') and m.upload_expires_at>now())>=20 then
    raise exception 'Too many active bill uploads; wait and retry';
  end if;
  insert into public.expense_media(scope,account_id,property_id,request_key,bucket,upload_key,
    object_key,filename,mime,bytes,sha256,upload_expires_at)
  values(p_scope,p_actor,p_property_id,p_request_key,p_bucket,
    concat('expense-bills/',lower(p_scope),'/',p_actor::text,'/',coalesce(p_property_id::text,'personal'),
      '/',p_request_key::text,'/uploads/',p_request_key::text),
    concat('expense-bills/',lower(p_scope),'/',p_actor::text,'/',coalesce(p_property_id::text,'personal'),
      '/',p_request_key::text,'/verified/',p_request_key::text),
    btrim(p_filename),p_mime,p_bytes,p_sha256,now()+interval '5 minutes')
  returning * into v_media;
  return to_jsonb(v_media);
end $$;
revoke all on function public.service_expense_media_reserve_v1(uuid,text,uuid,uuid,text,text,integer,text,text) from public,anon,authenticated;
grant execute on function public.service_expense_media_reserve_v1(uuid,text,uuid,uuid,text,text,integer,text,text) to service_role;

create or replace function public.service_expense_media_confirm_v1(p_actor uuid,p_media uuid,p_action text,p_token uuid default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare v_media public.expense_media%rowtype;
begin
  select * into v_media from public.expense_media m where m.id=p_media for update;
  if not found or v_media.account_id is distinct from p_actor
    or public._expense_actor_scope(p_actor,v_media.scope,v_media.property_id) is not true then
    raise exception 'Bill not found or expense access denied' using errcode='42501';
  end if;
  if p_action='BEGIN' then
    if v_media.status='VERIFIED' then return to_jsonb(v_media); end if;
    if v_media.status='FINALIZING' and v_media.finalization_expires_at>now() then
      return jsonb_build_object('id',v_media.id,'status','FINALIZING','inProgress',true);
    end if;
    if v_media.status='FINALIZING' and v_media.finalization_expires_at<=now() then
      update public.expense_media set status='PENDING',finalization_token=null,
        finalization_expires_at=null where id=p_media returning * into v_media;
    end if;
    if v_media.status<>'PENDING' or v_media.upload_expires_at<=now() then
      raise exception 'Bill upload expired; select the image again';
    end if;
    update public.expense_media set status='FINALIZING',finalization_token=gen_random_uuid(),
      finalization_expires_at=now()+interval '2 minutes' where id=p_media returning * into v_media;
  elsif p_action='COMPLETE' then
    if p_token is null or v_media.status<>'FINALIZING'
      or v_media.finalization_token is distinct from p_token
      or v_media.finalization_expires_at is null or v_media.finalization_expires_at<=now() then
      raise exception 'Bill finalization lease expired';
    end if;
    update public.expense_media set status='VERIFIED',verified_at=now(),
      finalization_token=null,finalization_expires_at=null where id=p_media returning * into v_media;
  elsif p_action='STAGING_CLEANED' then
    if v_media.status<>'VERIFIED' then raise exception 'Verified bill required before staging cleanup'; end if;
    update public.expense_media set staging_deleted_at=coalesce(staging_deleted_at,now())
      where id=p_media returning * into v_media;
  elsif p_action='RETRY' then
    if v_media.status='FINALIZING' and (p_token is null or v_media.finalization_token=p_token) then
      update public.expense_media set status='PENDING',finalization_token=null,
        finalization_expires_at=null where id=p_media returning * into v_media;
    end if;
  else raise exception 'Invalid bill media action'; end if;
  return to_jsonb(v_media);
end $$;
revoke all on function public.service_expense_media_confirm_v1(uuid,uuid,text,uuid) from public,anon,authenticated;
grant execute on function public.service_expense_media_confirm_v1(uuid,uuid,text,uuid) to service_role;

create or replace function public.service_expense_media_read_v1(p_actor uuid,p_media uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare v_media public.expense_media%rowtype;
begin
  select * into v_media from public.expense_media m where m.id=p_media;
  if not found or v_media.account_id is distinct from p_actor or v_media.status<>'VERIFIED'
    or v_media.expense_id is null or v_media.detached_at is not null
    or public._expense_actor_scope(p_actor,v_media.scope,v_media.property_id) is not true then
    raise exception 'Bill not found or access denied' using errcode='42501';
  end if;
  return to_jsonb(v_media);
end $$;
revoke all on function public.service_expense_media_read_v1(uuid,uuid) from public,anon,authenticated;
grant execute on function public.service_expense_media_read_v1(uuid,uuid) to service_role;

create or replace function public.service_expense_media_cleanup_v1(p_actor uuid,p_media uuid,p_action text,p_token uuid default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare v_media public.expense_media%rowtype;
begin
  select * into v_media from public.expense_media m where m.id=p_media for update;
  if not found or v_media.account_id is distinct from p_actor
    or public._expense_actor_scope(p_actor,v_media.scope,v_media.property_id) is not true then
    raise exception 'Bill not found or access denied' using errcode='42501';
  end if;
  if p_action='CLAIM' then
    if v_media.expense_id is not null then raise exception 'A bill referenced by an expense cannot be deleted'; end if;
    if v_media.upload_expires_at>now()-interval '30 seconds' then raise exception 'Upload URL has not yet expired'; end if;
    if not ((v_media.status='PENDING' and v_media.upload_expires_at<=now())
      or (v_media.status='FINALIZING' and v_media.finalization_expires_at<=now())
      or v_media.status='FAILED'
      or (v_media.status='VERIFIED' and v_media.created_at<now()-interval '1 day')
      or (v_media.status='DELETING' and v_media.cleanup_expires_at<=now())) then
      raise exception 'Unlinked bill is not eligible for cleanup';
    end if;
    update public.expense_media set status='DELETING',
      cleanup_previous_status=case when status='DELETING' then cleanup_previous_status else status end,
      cleanup_token=gen_random_uuid(),cleanup_expires_at=now()+interval '2 minutes'
    where id=p_media returning * into v_media;
  elsif p_action='COMPLETE' then
    if p_token is null or v_media.status<>'DELETING' or v_media.cleanup_token is distinct from p_token
      or v_media.cleanup_expires_at<=now() then raise exception 'Bill cleanup lease expired'; end if;
    update public.expense_media set status='DELETED',deleted_at=now(),cleanup_token=null,
      cleanup_expires_at=null,cleanup_previous_status=null where id=p_media returning * into v_media;
  elsif p_action='RETRY' then
    if v_media.status<>'DELETING' or v_media.cleanup_token is distinct from p_token then
      raise exception 'Bill cleanup lease does not match';
    end if;
    update public.expense_media set status='FAILED',cleanup_token=null,
      cleanup_expires_at=null,cleanup_previous_status=null where id=p_media returning * into v_media;
  else raise exception 'Invalid bill cleanup action'; end if;
  return to_jsonb(v_media);
end $$;
revoke all on function public.service_expense_media_cleanup_v1(uuid,uuid,text,uuid) from public,anon,authenticated;
grant execute on function public.service_expense_media_cleanup_v1(uuid,uuid,text,uuid) to service_role;

create or replace function public.service_expense_media_discover_cleanup_v1(p_limit integer default 50)
returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
  if auth.role() is distinct from 'service_role' then
    raise exception 'Service role required' using errcode='42501';
  end if;
  if p_limit is null or p_limit not between 1 and 200 then raise exception 'Invalid cleanup limit'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id',m.id,'account_id',m.account_id,
    'status',m.status,'upload_key',m.upload_key,'object_key',m.object_key,'bucket',m.bucket,
    'cleanup_action',case when m.status='VERIFIED' then 'FULL' else 'FULL' end)
    order by m.created_at,m.id)
    from (select * from public.expense_media m where m.expense_id is null and (
      (m.status='PENDING' and m.upload_expires_at<=now()-interval '30 seconds')
      or (m.status='FINALIZING' and m.finalization_expires_at<=now())
      or m.status='FAILED'
      or (m.status='VERIFIED' and m.created_at<now()-interval '1 day')
      or (m.status='DELETING' and m.cleanup_expires_at<=now())
    ) order by m.created_at,m.id limit p_limit) m),'[]'::jsonb);
end $$;
revoke all on function public.service_expense_media_discover_cleanup_v1(integer) from public,anon,authenticated;
grant execute on function public.service_expense_media_discover_cleanup_v1(integer) to service_role;

commit;
