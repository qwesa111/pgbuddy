-- Read-only preflight for the Phase 2 property migration.
-- Review this output before applying 20261211160000_phase2_property_registration.sql.
select
  table_schema,
  table_name,
  column_name,
  data_type,
  is_nullable,
  column_default
from information_schema.columns
where table_schema = 'public'
  and table_name in (
    'properties',
    'property_locations',
    'property_photos',
    'amenities_master',
    'property_amenities',
    'property_food_settings',
    'property_food_menus',
    'property_rules',
    'nearby_facilities_master',
    'property_nearby_facilities',
    'property_amenity_settings',
    'property_service_timings',
    'property_custom_rules',
    'property_revisions',
    'property_revision_photos',
    'property_revision_publications',
    'property_verification_requests',
    'property_status_history',
    'property_media_rate_limits',
    'profiles',
    'user_roles',
    'owner_profiles'
  )
order by table_name, ordinal_position;

select
  c.relname as table_name,
  c.relrowsecurity as row_level_security_enabled,
  c.relforcerowsecurity as row_level_security_forced
from pg_class c
join pg_namespace n on n.oid = c.relnamespace
where n.nspname = 'public'
  and c.relname in (
    'properties',
    'property_locations',
    'property_photos',
    'amenities_master',
    'property_amenities',
    'property_food_settings',
    'property_food_menus',
    'property_rules',
    'nearby_facilities_master',
    'property_nearby_facilities',
    'property_amenity_settings',
    'property_service_timings',
    'property_custom_rules',
    'property_revisions',
    'property_revision_photos',
    'property_revision_publications',
    'property_verification_requests',
    'property_status_history',
    'property_media_rate_limits'
  )
order by c.relname;

select
  ns.nspname as schema_name,
  tbl.relname as table_name,
  con.conname as constraint_name,
  con.contype as constraint_type,
  pg_get_constraintdef(con.oid) as constraint_definition
from pg_constraint con
join pg_class tbl on tbl.oid = con.conrelid
join pg_namespace ns on ns.oid = tbl.relnamespace
where ns.nspname = 'public'
  and tbl.relname in (
    'properties',
    'property_locations',
    'property_photos',
    'amenities_master',
    'property_amenities',
    'property_food_settings',
    'property_food_menus',
    'property_rules',
    'nearby_facilities_master',
    'property_nearby_facilities',
    'property_amenity_settings',
    'property_service_timings',
    'property_custom_rules',
    'property_revisions',
    'property_revision_photos',
    'property_revision_publications',
    'property_verification_requests',
    'property_status_history',
    'property_media_rate_limits'
  )
order by tbl.relname, con.conname;

select
  n.nspname as schema_name,
  c.relname as table_name,
  t.tgname as trigger_name,
  pg_get_triggerdef(t.oid) as trigger_definition
from pg_trigger t
join pg_class c on c.oid = t.tgrelid
join pg_namespace n on n.oid = c.relnamespace
where n.nspname = 'public'
  and c.relname in (
    'properties',
    'property_locations',
    'property_photos',
    'amenities_master',
    'property_amenities',
    'property_food_settings',
    'property_food_menus',
    'property_rules',
    'property_revisions',
    'property_revision_photos',
    'property_revision_publications',
    'property_verification_requests',
    'property_status_history'
  )
  and not t.tgisinternal
order by c.relname, t.tgname;

select
table_name,
grantee,
privilege_type,
is_grantable
from information_schema.table_privileges
where table_schema = 'public'
and table_name in (
  'properties',
  'property_locations',
  'property_photos',
  'amenities_master',
  'property_amenities',
  'property_food_settings',
  'property_food_menus',
  'property_rules',
  'nearby_facilities_master',
  'property_nearby_facilities',
  'property_amenity_settings',
  'property_service_timings',
  'property_custom_rules',
  'property_revisions',
  'property_revision_photos',
  'property_revision_publications',
  'property_verification_requests',
  'property_status_history',
  'property_media_rate_limits'
)
order by table_name, grantee, privilege_type;

select
n.nspname as schema_name,
p.proname as function_name,
pg_get_function_identity_arguments(p.oid) as arguments,
pg_get_function_result(p.oid) as result_type,
p.prosecdef as security_definer,
p.proconfig as function_settings,
p.proacl as function_acl
from pg_proc p
join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public'
and p.proname in (
  'owner_save_property_draft',
  'owner_find_property_draft',
  'owner_list_properties',
  'owner_delete_property_draft',
  'submit_property_for_approval',
  'admin_list_properties',
  'admin_begin_property_approval',
  'admin_complete_property_approval',
  'admin_fail_property_publication',
  'admin_review_property',
  'admin_finish_property_unpublish',
  'get_public_property_listings',
  'get_public_property_listings_v2',
  'get_public_property_detail',
  'get_public_property_detail_v2',
  'get_public_property_filter_facets',
  'owner_save_property_draft_v2',
  'owner_list_properties_v2',
  'owner_list_property_summaries',
  'admin_list_properties_v2',
  'admin_list_property_summaries',
  'admin_get_property_details',
  'admin_get_property_filter_facets',
  'submit_property_for_approval_v2',
  'consume_property_media_rate_limit',
  'service_reserve_property_photo',
  'service_reserve_property_photo_v2',
  'service_begin_property_photo_finalization',
  'service_cancel_property_photo_finalization',
  'service_confirm_property_photo',
  'service_confirm_property_photo_v2',
  'service_delete_property_photo',
  'service_reject_property_photo',
  'service_claim_property_photo_cleanup',
  'service_complete_property_photo_cleanup',
  'service_release_property_photo_cleanup',
  'owner_update_property_photos',
  'get_active_amenities'
  ,'owner_save_property_draft_v3'
  ,'owner_save_property_draft_v4'
  ,'owner_save_property_draft_v5'
  ,'owner_save_property_draft_v6'
  ,'owner_begin_property_revision'
  ,'owner_save_property_revision'
  ,'owner_get_property_revision_draft'
  ,'owner_get_property_revision_status'
  ,'submit_property_revision_v6'
  ,'admin_list_property_revisions'
  ,'admin_list_property_revisions_v2'
  ,'admin_get_property_revision_details'
  ,'admin_get_property_revision_details_v2'
  ,'admin_review_property_revision_v1'
  ,'get_public_property_listings_v3'
  ,'get_public_property_listings_v4'
  ,'get_public_property_detail_v3'
  ,'get_public_property_detail_v4'
  ,'service_begin_property_revision_publication'
  ,'service_fail_property_revision_publication'
  ,'service_get_property_revision_publication'
  ,'service_complete_property_revision_publication'
  ,'service_reserve_property_photo_v3'
  ,'service_begin_property_photo_finalization_v3'
  ,'service_confirm_property_photo_v3'
  ,'service_delete_property_photo_v3'
  ,'service_reject_property_photo_v3'
  ,'owner_list_properties_v3'
  ,'owner_update_property_photos_v3'
  ,'get_active_nearby_facilities'
)
order by p.proname, arguments;

select
  schemaname,
  tablename,
  indexname,
  indexdef
from pg_indexes
where schemaname = 'public'
  and tablename in (
    'property_photos',
    'property_revisions',
    'property_revision_photos',
    'property_revision_publications',
    'property_nearby_facilities',
    'property_amenity_settings',
    'property_service_timings',
    'property_custom_rules'
  )
order by indexname;

select
  schemaname,
  tablename,
  policyname,
  roles,
  cmd,
  qual,
  with_check
from pg_policies
where schemaname = 'public'
  and tablename in (
    'properties',
    'property_locations',
    'property_photos',
    'amenities_master',
    'property_amenities',
    'property_food_settings',
    'property_food_menus',
    'property_rules',
    'nearby_facilities_master',
    'property_nearby_facilities',
    'property_amenity_settings',
    'property_service_timings',
    'property_custom_rules',
    'property_revisions',
    'property_revision_photos',
    'property_revision_publications',
    'property_verification_requests',
    'property_status_history'
  )
order by tablename, policyname;

-- Property lifecycle counts. These queries are read-only and do not return personal data.
select
  count(*) filter (where approval_status = 'APPROVED') as approved_properties,
  count(*) filter (where approval_status in ('PENDING_APPROVAL', 'UNDER_REVIEW', 'RESUBMITTED')) as pending_properties,
  count(*) filter (where approval_status in ('DRAFT', 'CORRECTIONS_REQUIRED')) as draft_properties,
  count(*) filter (where approval_status = 'REJECTED') as rejected_properties,
  count(*) filter (where approval_status = 'SUSPENDED') as suspended_properties
from public.properties
where deleted_at is null;

do $$
declare
  v_approved bigint;
  v_draft bigint;
  v_pending bigint;
begin
  if exists (
    select 1 from information_schema.columns
    where table_schema = 'public'
      and table_name = 'properties'
      and column_name in ('approved_revision_id','draft_revision_id','pending_revision_id')
    having count(*) = 3
  ) then
    execute $query$
      select
        count(*) filter (where approved_revision_id is not null),
        count(*) filter (where draft_revision_id is not null),
        count(*) filter (where pending_revision_id is not null)
      from public.properties
      where deleted_at is null
    $query$
    into v_approved, v_draft, v_pending;
    raise notice 'Revision pointers: approved=%, draft=%, pending=%',
      v_approved, v_draft, v_pending;
  else
    raise notice 'Revision pointer columns are not present yet.';
  end if;
end;
$$;

select
  p.id as property_id,
  p.approval_status,
  p.listing_status,
  p.publication_status,
  count(ph.id) filter (where ph.upload_status = 'VERIFIED') as verified_photo_count,
  count(ph.id) filter (where ph.upload_status = 'PENDING') as pending_photo_count
from public.properties p
left join public.property_photos ph on ph.property_id = p.id
where p.deleted_at is null
group by p.id, p.approval_status, p.listing_status, p.publication_status
order by p.id;

do $$
declare
  v_status text;
  v_request_type text;
  v_count bigint;
begin
  if to_regclass('public.property_revisions') is not null then
    for v_status, v_request_type, v_count in
      execute $query$
        select status, request_type, count(*)
        from public.property_revisions
        group by status, request_type
        order by status, request_type
      $query$
    loop
      raise notice 'Revision status=% request_type=% count=%',
        v_status, v_request_type, v_count;
    end loop;
  else
    raise notice 'property_revisions is not present yet.';
  end if;
end;
$$;

do $$
declare
  v_status text;
  v_count bigint;
begin
  if to_regclass('public.property_revision_publications') is not null then
    for v_status, v_count in
      execute $query$
        select status, count(*)
        from public.property_revision_publications
        group by status
        order by status
      $query$
    loop
      raise notice 'Publication status=% count=%', v_status, v_count;
    end loop;
  else
    raise notice 'property_revision_publications is not present yet.';
  end if;
end;
$$;

select upload_status, count(*) as photo_count
from public.property_photos
group by upload_status
order by upload_status;

do $$
declare
  v_migration record;
begin
  if to_regclass('supabase_migrations.schema_migrations') is not null then
    for v_migration in
      execute 'select version, name
               from supabase_migrations.schema_migrations
               order by version'
    loop
      raise notice 'Migration: % - %',
        v_migration.version,
        v_migration.name;
    end loop;
  else
    raise notice 'Migration history table does not exist.';
  end if;
end;
$$;
select
  to_regnamespace('supabase_migrations') as migration_schema,
  to_regclass('supabase_migrations.schema_migrations') as migration_history_table;


