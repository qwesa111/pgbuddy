-- M43 hosted schema verification: READ ONLY.
-- Run in the Supabase SQL editor after reconciliation, never against a reset/local database.
-- Confirm local M43 migration before any execution. Do not assume this file proves deployment.

-- Existing table inventory and M43 tables.
select table_name from information_schema.tables
where table_schema='public' and table_type='BASE TABLE'
and (table_name in ('profiles','user_roles','app_notifications','auth_users') or table_name like 'startup%')
order by table_name;

select table_name,column_name,data_type,udt_name,is_nullable,column_default,character_maximum_length,numeric_precision,numeric_scale
from information_schema.columns
where table_schema='public'
and (table_name in ('profiles','user_roles','app_notifications') or table_name like 'startup_event%')
order by table_name,ordinal_position;

select conrelid::regclass table_name,conname,contype,pg_get_constraintdef(oid) definition
from pg_constraint
where connamespace='public'::regnamespace
and (conrelid::regclass::text in ('profiles','user_roles','app_notifications') or conrelid::regclass::text like 'startup_event%')
order by conrelid::regclass::text,conname;

select schemaname,tablename,indexname,indexdef
from pg_indexes
where schemaname='public'
and (tablename in ('profiles','user_roles','app_notifications') or tablename like 'startup_event%')
order by tablename,indexname;

select c.relname table_name,c.relrowsecurity,c.relforcerowsecurity
from pg_class c join pg_namespace n on n.oid=c.relnamespace
where n.nspname='public' and c.relkind='r'
and (c.relname in ('profiles','user_roles','app_notifications') or c.relname like 'startup_event%')
order by c.relname;

select schemaname,tablename,policyname,roles,cmd,qual,with_check
from pg_policies
where schemaname='public'
and (tablename in ('profiles','user_roles','app_notifications') or tablename like 'startup_event%')
order by tablename,policyname;

select table_name,grantee,privilege_type
from information_schema.role_table_grants
where table_schema='public'
and (table_name in ('profiles','user_roles','app_notifications') or table_name like 'startup_event%')
order by table_name,grantee,privilege_type;

select p.oid::regprocedure signature,pg_get_function_arguments(p.oid) arguments,
pg_get_function_result(p.oid) result,p.prosecdef security_definer,p.proconfig settings,p.proacl grants
from pg_proc p join pg_namespace n on n.oid=p.pronamespace
where n.nspname='public'
and (p.proname like '%startup%' or p.proname in (
'_property_review_require_admin_v1','_property_review_active_actor_v1',
'consume_property_media_rate_limit','consume_property_media_rate_limit_v2'))
order by p.proname,p.oid::regprocedure::text;

select p.oid::regprocedure signature,pg_get_functiondef(p.oid) definition
from pg_proc p
where p.pronamespace='public'::regnamespace
and p.proname in ('_startup_actor_v1','_startup_visible_v1','_startup_validate_v1',
'_startup_promote_v1','admin_startup_event_save_v1','admin_startup_event_action_v1',
'startup_event_register_v1','startup_event_cancel_registration_v1',
'admin_startup_checkin_v1','_startup_media_service_v1');

select routine_name,routine_type,data_type,external_language,security_type
from information_schema.routines
where routine_schema='public'
and (routine_name like '%startup%' or routine_name like 'admin_startup%')
order by routine_name;

select grantee,routine_name,privilege_type
from information_schema.routine_privileges
where specific_schema='public'
and (routine_name like '%startup%' or routine_name like 'admin_startup%')
order by routine_name,grantee,privilege_type;

select extname,extversion from pg_extension order by extname;

select to_regclass('cron.job') cron_catalog,to_regnamespace('net') net_schema,
to_regclass('supabase_migrations.schema_migrations') migration_history;

-- Notification compatibility.
select column_name,data_type,is_nullable,column_default
from information_schema.columns
where table_schema='public' and table_name='app_notifications'
order by ordinal_position;

select target_role,category,count(*) row_count
from public.app_notifications
group by target_role,category order by target_role,category;

select role,count(*) row_count from public.user_roles group by role order by role;

select column_name,data_type,is_nullable,column_default
from information_schema.columns
where table_schema='public' and table_name='startup_event_deliveries'
order by ordinal_position;

select conname,pg_get_constraintdef(oid) definition
from pg_constraint
where connamespace='public'::regnamespace
and conrelid=to_regclass('public.startup_event_deliveries')
order by conname;

-- M43 business-rule function and source verification.
select pg_get_functiondef(p.oid) definition
from pg_proc p join pg_namespace n on n.oid=p.pronamespace
where n.nspname='public'
and p.proname in ('_startup_validate_v1','admin_startup_event_action_v1',
'_startup_promote_v1','_startup_notify_v1','admin_startup_participants_v1',
'admin_startup_breakdown_v1')
order by p.proname;

-- M45 content/availability verification. Run only after authorized M45 deployment.
select p.oid::regprocedure signature,pg_get_functiondef(p.oid) definition,
p.prosecdef security_definer,p.proconfig settings,p.proacl grants
from pg_proc p
where p.pronamespace='public'::regnamespace
and p.proname in ('_startup_maps_url_v1','_startup_availability_v1',
'_startup_validate_v1','_startup_event_verification_guard_v1')
order by p.proname;

select t.tgname,pg_get_triggerdef(t.oid) definition,t.tgenabled
from pg_trigger t
where t.tgrelid='public.startup_events'::regclass
and not t.tgisinternal
and t.tgname='startup_event_verification_guard_m45';

select source,publication,count(*) event_count,
count(*) filter(where source='PG_BUDDY' and price_inr<>0) paid_pg_buddy_count,
count(*) filter(where source='EXTERNAL' and publication in ('PUBLISHED','SCHEDULED')
 and (coalesce(content->>'verification','')<>'VERIFIED' or nullif(content->>'verified_at','') is null))
 unverified_published_external_count
from public.startup_events
group by source,publication
order by source,publication;

select indexname,indexdef
from pg_indexes
where schemaname='public'
and tablename='app_notifications'
and (indexname like '%notification%' or indexdef like '%reference_type%')
order by indexname;

-- Confirmed hosted role compatibility: public.user_roles uses OWNER; app_notifications uses PG_OWNER.
select role
from public.user_roles
where role in ('OWNER','TENANT','SUPER_ADMIN')
group by role
order by role;

select target_role
from public.app_notifications
where target_role in ('TENANT','PG_OWNER','SUPER_ADMIN','ALL')
group by target_role
order by target_role;

select conrelid::regclass table_name,conname,pg_get_constraintdef(oid) definition
from pg_constraint
where connamespace='public'::regnamespace
and conrelid::regclass::text in ('user_roles','app_notifications');

-- Hosted counts are informational. The migration history must be reconciled separately.
select count(*) public_table_count
from information_schema.tables where table_schema='public' and table_type='BASE TABLE';
select count(*) public_function_count
from pg_proc where pronamespace='public'::regnamespace;
