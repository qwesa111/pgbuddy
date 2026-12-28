-- Read-only hosted dependency inspection for M47.
-- Do not run M47, deploy functions, or configure a scheduler from this script.

select table_name,column_name,data_type,is_nullable
from information_schema.columns
where table_schema='public'
  and (
    (table_name='app_notifications' and column_name in
      ('id','user_id','target_role','title','body','route','category','reference_type','reference_id',
       'read_at','created_at','priority','property_id','event_type','dismissed_at','expires_at','in_app_visible'))
    or (table_name='profiles' and column_name in ('id','city','account_status','registration_status'))
    or (table_name='user_roles' and column_name in ('user_id','role'))
    or (table_name='properties' and column_name in
      ('id','owner_id','approval_status','listing_status','publication_status','deleted_at',
       'approved_revision_id','draft_revision_id','pending_revision_id','current_submission_version'))
    or (table_name='tenant_stays' and column_name in
      ('id','onboarding_id','property_id','user_id','status'))
    or (table_name='tenant_rent_payments' and column_name in
      ('id','property_id','stay_id','amount','reversed_at','idempotency_key'))
    or (table_name='tenant_rent_invoices' and column_name in
      ('id','stay_id','property_id','invoice_amount','original_due_date',
       'final_payment_deadline','lifecycle_status'))
    or (table_name='tenant_payment_allocations' and column_name in
      ('id','payment_id','invoice_id','amount','created_at'))
    or (table_name='tenant_payment_corrections' and column_name in
      ('id','property_id','stay_id','logical_payment_id','previous_payment_id',
       'replacement_payment_id','edited_at'))
    or (table_name='tenant_onboardings' and column_name in
      ('id','property_id','user_id','created_by','source','status','request_key',
       'submitted_at','reviewed_at'))
  )
order by table_name,column_name;

select table_name
from information_schema.tables
where table_schema='public'
  and table_name in (
    'notification_device_tokens','notification_preferences','notification_push_queue',
    'notification_rate_limits','owner_notices','owner_notice_recipients',
    'admin_notifications','admin_notification_recipients','notification_audit_events'
  )
order by table_name;

select p.proname,p.prokind,p.oid::regprocedure as signature,
       p.prosecdef as security_definer,
       pg_get_functiondef(p.oid) as definition
from pg_proc p
join pg_namespace n on n.oid=p.pronamespace
where n.nspname='public'
  and p.proname in (
    '_tenant_actor','app_notification_mark_read_v1',
    'notification_register_device_v1','notification_register_device_v2',
    'notification_revoke_device_v1','notification_revoke_device_v2',
    'notification_update_preferences_v1','owner_notice_publish_v1','owner_notice_detail_v1',
    'admin_notification_publish_v1','notification_push_claim_v1',
    'notification_push_claim_rows_v1','notification_push_claim_rows_v2',
    'notification_push_complete_v1','notification_push_revalidate_v1','notification_push_revalidate_v2',
    'notification_push_release_claims_v1','notification_campaign_expand_v1',
    'notification_audience_eligible_v1','notification_push_suppress_ineligible_v1',
    'notification_push_cleanup_expired_v1','notification_rent_reminders_v1',
    'rent_payment_correct_v1','rent_reverse_payment_v1','rent_record_payment_v1',
    '_notification_rent_payment_trigger_v1','_notification_rent_reversal_trigger_v1',
    '_notification_rent_correction_trigger_v1'
  )
order by p.proname,p.oid;

select p.oid::regprocedure as signature,r.rolname as role_name,
       has_function_privilege(r.oid,p.oid,'EXECUTE') as can_execute
from pg_proc p
join pg_namespace n on n.oid=p.pronamespace
cross join pg_roles r
where n.nspname='public'
  and r.rolname in ('anon','authenticated','service_role')
  and (
    p.proname like 'notification_%'
    or p.proname in ('_tenant_actor','app_notification_mark_read_v1')
  )
order by p.proname,p.oid,r.rolname;

select grantee,routine_name,privilege_type
from information_schema.routine_privileges
where specific_schema='public'
  and routine_name in (
    '_tenant_actor','app_notification_mark_read_v1',
    'notification_register_device_v1','notification_register_device_v2',
    'notification_revoke_device_v1','notification_revoke_device_v2',
    'notification_push_claim_v1','notification_push_claim_rows_v1','notification_push_claim_rows_v2',
    'notification_push_complete_v1','notification_push_revalidate_v1','notification_push_revalidate_v2',
    'notification_push_release_claims_v1','notification_campaign_expand_v1',
    'notification_audience_eligible_v1','notification_rent_reminders_v1'
  )
order by routine_name,grantee,privilege_type;

select c.conrelid::regclass as table_name,c.conname,c.contype,
       pg_get_constraintdef(c.oid,true) as constraint_definition
from pg_constraint c
where c.conrelid in ('public.app_notifications'::regclass)
order by c.conname;

select schemaname,tablename,policyname,permissive,roles,cmd,qual,with_check
from pg_policies
where schemaname='public' and tablename='app_notifications'
order by policyname;

select r.rolname as role_name,t.relname as table_name,
       has_table_privilege(r.oid,t.oid,'SELECT') as can_select,
       has_table_privilege(r.oid,t.oid,'INSERT') as can_insert,
       has_table_privilege(r.oid,t.oid,'UPDATE') as can_update,
       has_table_privilege(r.oid,t.oid,'DELETE') as can_delete
from pg_class t
join pg_namespace n on n.oid=t.relnamespace
cross join pg_roles r
where n.nspname='public'
  and t.relname in ('app_notifications','notification_preferences','notification_push_queue')
  and r.rolname in ('anon','authenticated','service_role')
order by t.relname,r.rolname;

select schemaname,indexname,indexdef
from pg_indexes
where schemaname='public'
  and (tablename='app_notifications' or indexname='app_notifications_retry_unique')
order by indexname;

select i.relname as index_name,t.relname as table_name,
       pg_get_expr(x.indpred,x.indrelid) as partial_predicate,
       pg_get_indexdef(x.indexrelid) as index_definition
from pg_index x
join pg_class i on i.oid=x.indexrelid
join pg_class t on t.oid=x.indrelid
join pg_namespace n on n.oid=t.relnamespace
where n.nspname='public' and t.relname='app_notifications'
order by i.relname;

select t.tgrelid::regclass as table_name,t.tgname,
       pg_get_triggerdef(t.oid,true) as trigger_definition,
       t.tgdeferrable,t.tginitdeferred,t.tgenabled,
       p.oid::regprocedure as trigger_function,
       pg_get_functiondef(p.oid) as trigger_function_definition
from pg_trigger t
join pg_proc p on p.oid=t.tgfoid
join pg_class c on c.oid=t.tgrelid
join pg_namespace n on n.oid=c.relnamespace
where not t.tgisinternal
  and n.nspname='public'
  and (
    c.relname in ('tenant_rent_payments','tenant_payment_corrections')
    or t.tgname like 'notification_rent_%'
  )
order by t.tgrelid::regclass::text,t.tgname;
