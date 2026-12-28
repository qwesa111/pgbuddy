-- Read-only diagnostics. Run in SQL Editor and retain all returned fields.
-- This does not invoke the legacy immediate-transfer function.
select p.oid::regprocedure as signature, p.proargnames, p.prosecdef,
       p.proconfig, pg_get_userbyid(p.proowner) as owner, p.proacl,
       has_function_privilege('authenticated',p.oid,'EXECUTE') as authenticated_execute,
       pg_get_functiondef(p.oid) as definition
from pg_proc p join pg_namespace n on n.oid=p.pronamespace
where n.nspname='public' and p.proname in
 ('owner_tenant_transfer_v1','owner_edit_tenant_rent_v1','_tenant_terms',
  '_guard_property_inventory','_inventory_authorize','_rent_owner_authorized');
select t.tgrelid::regclass as relation,t.tgname,t.tgenabled,pg_get_triggerdef(t.oid)
from pg_trigger t where not t.tgisinternal and t.tgrelid in
 ('public.property_beds'::regclass,'public.tenant_stays'::regclass,'public.tenant_bed_assignments'::regclass);
select table_name,column_name,data_type from information_schema.columns
where table_schema='public' and table_name in ('tenant_mutation_requests','tenant_stays',
 'tenant_bed_assignments','property_beds','property_rooms','property_floors','property_sharing_types')
order by table_name,ordinal_position;
select conrelid::regclass as relation,conname,pg_get_constraintdef(oid)
from pg_constraint where conrelid in ('public.tenant_stays'::regclass,
 'public.tenant_mutation_requests'::regclass,'public.tenant_bed_assignments'::regclass);
select version,name from supabase_migrations.schema_migrations order by version;
-- Also capture the failing browser Network RPC response: code, message, details, hint.
-- Do not replay owner_tenant_transfer_v1 merely to diagnose: it can mutate accommodation.
