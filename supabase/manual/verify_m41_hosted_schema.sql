-- Read-only compatibility checks for the pending M41 Admin Reviews Center.
-- Run manually against the intended hosted database only after approval.

-- Required relations and their current columns/types/nullability.
select table_schema, table_name, column_name, data_type, udt_name, is_nullable
from information_schema.columns
where table_schema = 'public'
  and table_name in (
    'property_reviews',
    'property_review_category_ratings',
    'property_review_media',
    'property_review_responses',
    'property_review_reports',
    'property_review_audit_events',
    'app_notifications',
    'properties',
    'property_revisions',
    'property_locations',
    'property_revision_photos',
    'profiles',
    'tenant_stays'
  )
order by table_name, ordinal_position;

-- CHECK constraints and referenced foreign-key behavior for M40 review tables.
select relation.relname as table_name,
  constraint_row.conname,
  constraint_row.contype,
  pg_get_constraintdef(constraint_row.oid, true) as definition
from pg_constraint constraint_row
join pg_class relation on relation.oid = constraint_row.conrelid
join pg_namespace schema_row on schema_row.oid = relation.relnamespace
where schema_row.nspname = 'public'
  and relation.relname in (
    'property_reviews',
    'property_review_category_ratings',
    'property_review_media',
    'property_review_responses',
    'property_review_reports',
    'property_review_audit_events',
    'app_notifications'
  )
order by relation.relname, constraint_row.contype, constraint_row.conname;

-- Relevant indexes, including partial unique notification/report/review indexes.
select schemaname, tablename, indexname, indexdef
from pg_indexes
where schemaname = 'public'
  and tablename in (
    'property_reviews',
    'property_review_category_ratings',
    'property_review_media',
    'property_review_responses',
    'property_review_helpful_votes',
    'property_review_reports',
    'property_review_audit_events',
    'app_notifications',
    'property_revision_photos'
  )
order by tablename, indexname;

-- RLS enablement and policies for the seven review tables.
select relation.relname as table_name, relation.relrowsecurity as rls_enabled,
  relation.relforcerowsecurity as rls_forced
from pg_class relation
join pg_namespace schema_row on schema_row.oid = relation.relnamespace
where schema_row.nspname = 'public'
  and relation.relname in (
    'property_reviews',
    'property_review_category_ratings',
    'property_review_media',
    'property_review_responses',
    'property_review_helpful_votes',
    'property_review_reports',
    'property_review_audit_events'
  )
order by relation.relname;

select schemaname, tablename, policyname, permissive, roles, cmd, qual, with_check
from pg_policies
where schemaname = 'public'
  and tablename in (
    'property_reviews',
    'property_review_category_ratings',
    'property_review_media',
    'property_review_responses',
    'property_review_helpful_votes',
    'property_review_reports',
    'property_review_audit_events'
  )
order by tablename, policyname;

-- Effective table grants relevant to review data privacy and service cleanup.
select grantee, table_name, privilege_type
from information_schema.role_table_grants
where table_schema = 'public'
  and table_name in (
    'property_reviews',
    'property_review_category_ratings',
    'property_review_media',
    'property_review_responses',
    'property_review_helpful_votes',
    'property_review_reports',
    'property_review_audit_events'
  )
  and grantee in ('anon', 'authenticated', 'service_role')
order by table_name, grantee, privilege_type;

-- Function signatures, owners, security mode, execute grants and definitions.
select namespace.nspname as schema_name, procedure.proname as function_name,
  pg_get_function_identity_arguments(procedure.oid) as arguments,
  pg_get_function_result(procedure.oid) as result_type,
  procedure.prosecdef as security_definer,
  pg_get_userbyid(procedure.proowner) as function_owner,
  procedure.proacl as acl,
  pg_get_functiondef(procedure.oid) as definition
from pg_proc procedure
join pg_namespace namespace on namespace.oid = procedure.pronamespace
where namespace.nspname = 'public'
  and procedure.proname in (
    '_property_review_require_admin_v1',
    '_property_review_media_cleanup_v1',
    '_property_review_media_cleanup_complete_v1',
    '_property_review_media_begin_finalize_v1',
    '_property_review_media_finalize_v1',
    '_property_review_media_read_v1',
    'admin_review_media_read_v1',
    'admin_review_moderate_v1',
    'admin_review_report_resolve_v1',
    'admin_review_delete_v1',
    'admin_review_response_delete_v1',
    'get_public_property_listings_v3',
    'get_public_property_listings_v4',
    'nearby_properties_v1',
    'get_public_property_listings_reviews_v1',
    'nearby_properties_reviews_v1',
    'tenant_review_create_v1',
    'tenant_review_update_v1',
    'owner_review_response_save_v1',
    'owner_review_response_delete_v1'
  )
order by procedure.proname, pg_get_function_identity_arguments(procedure.oid);

-- Audit immutability and media lifecycle triggers.
select relation.relname as table_name, trigger_row.tgname,
  pg_get_triggerdef(trigger_row.oid, true) as definition
from pg_trigger trigger_row
join pg_class relation on relation.oid = trigger_row.tgrelid
join pg_namespace schema_row on schema_row.oid = relation.relnamespace
where schema_row.nspname = 'public'
  and not trigger_row.tgisinternal
  and (relation.relname like 'property_review%'
    or trigger_row.tgname ilike '%review%')
order by relation.relname, trigger_row.tgname;

-- Notification role/category constraints and conflict arbiter index definition.
select pg_get_constraintdef(constraint_row.oid, true) as notification_constraint
from pg_constraint constraint_row
where constraint_row.conrelid = 'public.app_notifications'::regclass
order by constraint_row.conname;

select indexname, indexdef
from pg_indexes
where schemaname = 'public'
  and tablename = 'app_notifications'
  and indexname = 'app_notifications_retry_unique';

-- Review/report/response lifecycle and deletion-related foreign keys.
select relation.relname as table_name, constraint_row.conname,
  pg_get_constraintdef(constraint_row.oid, true) as definition
from pg_constraint constraint_row
join pg_class relation on relation.oid = constraint_row.conrelid
join pg_namespace schema_row on schema_row.oid = relation.relnamespace
where schema_row.nspname = 'public'
  and relation.relname in (
    'property_reviews',
    'property_review_responses',
    'property_review_reports',
    'property_review_media',
    'property_review_audit_events'
  )
  and constraint_row.contype = 'f'
order by relation.relname, constraint_row.conname;
