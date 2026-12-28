-- Read-only inspection: run these queries in Supabase SQL Editor before applying migration.
-- Do not run the migration until conflicting columns, constraints, or policies are resolved.

select table_schema, table_name, column_name, data_type, is_nullable, column_default
from information_schema.columns
where table_schema = 'public'
  and table_name in (
    'profiles',
    'user_roles',
    'owner_profiles',
    'tenant_profiles',
    'admin_profiles',
    'user_consents',
    'user_referral_codes',
    'referral_attributions',
    'admin_invitations',
    'auth_audit_logs'
  )
order by table_name, ordinal_position;

select table_name, constraint_name, constraint_type
from information_schema.table_constraints
where table_schema = 'public'
  and table_name in (
    'profiles',
    'user_roles',
    'owner_profiles',
    'tenant_profiles',
    'admin_profiles',
    'user_consents',
    'user_referral_codes',
    'referral_attributions'
  )
order by table_name, constraint_type, constraint_name;

select schemaname, tablename, policyname, permissive, roles, cmd, qual, with_check
from pg_policies
where schemaname = 'public'
  and tablename in (
    'profiles',
    'user_roles',
    'owner_profiles',
    'tenant_profiles',
    'admin_profiles',
    'user_consents',
    'user_referral_codes',
    'referral_attributions',
    'admin_invitations',
    'auth_audit_logs'
  )
order by tablename, policyname;

select n.nspname as extension_schema, e.extname
from pg_extension e
join pg_namespace n on n.oid = e.extnamespace
where e.extname in ('pgcrypto');

select t.tgname as trigger_name,
       c.relname as table_name,
       n.nspname as table_schema,
       pg_get_triggerdef(t.oid) as trigger_definition,
       p.proname as function_name,
       pg_get_functiondef(p.oid) as function_definition
from pg_trigger t
join pg_class c on c.oid = t.tgrelid
join pg_namespace n on n.oid = c.relnamespace
join pg_proc p on p.oid = t.tgfoid
where not t.tgisinternal
  and n.nspname = 'auth'
  and c.relname = 'users';

select p.oid::regprocedure as function_signature,
       pg_get_function_result(p.oid) as return_type,
       pg_get_function_arguments(p.oid) as arguments,
       pg_get_functiondef(p.oid) as function_definition
from pg_proc p
join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public'
  and p.proname in ('complete_registration', 'update_profile');

-- Inspect legacy tenant_profiles.referral_code constraints before migration.
select column_name, data_type, is_nullable, column_default
from information_schema.columns
where table_schema = 'public'
  and table_name = 'tenant_profiles'
  and column_name = 'referral_code';

select tc.constraint_name, tc.constraint_type, cc.check_clause
from information_schema.table_constraints tc
left join information_schema.check_constraints cc
  on cc.constraint_schema = tc.constraint_schema
 and cc.constraint_name = tc.constraint_name
where tc.table_schema = 'public'
  and tc.table_name = 'tenant_profiles'
  and tc.constraint_name like '%referral%';
