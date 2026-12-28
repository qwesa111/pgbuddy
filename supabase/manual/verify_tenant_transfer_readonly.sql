-- Read-only checks AFTER an approved deployment of M57.
select version,name from supabase_migrations.schema_migrations order by version desc limit 12;
select id,status,stay_id,destination_bed_id,effective_date,expires_at,
       accepted_version,request_version,accepted_at,completed_at
from public.tenant_transfer_requests order by created_at desc limit 50;
select stay_id,count(*) from public.tenant_transfer_requests
where status in ('PENDING_TENANT','ACCEPTED','BLOCKED') group by stay_id having count(*)>1;
select destination_bed_id,count(*) from public.tenant_transfer_requests
where status in ('PENDING_TENANT','ACCEPTED','BLOCKED') group by destination_bed_id having count(*)>1;
select r.id from public.tenant_transfer_requests r where r.status in ('ACCEPTED','COMPLETED') and
 (r.accepted_by is distinct from r.tenant_user_id or r.accepted_version is distinct from r.request_version
  or r.accepted_terms is distinct from jsonb_build_object('accommodation',r.proposed_terms,'effectiveDate',r.effective_date,'rentApplicableDate',r.rent_applicable_date,'reason',r.reason,'notes',r.notes,'version',r.request_version) or r.accepted_at is null);
select s.id,count(a.id) from public.tenant_stays s left join public.tenant_bed_assignments a
on a.stay_id=s.id and a.ended_at is null where s.status='ACTIVE' group by s.id having count(a.id)<>1;
select a.id from public.tenant_bed_assignments a join public.property_beds b on b.id=a.bed_id
where a.ended_at is null and b.status<>'OCCUPIED';
select c.relname,c.relrowsecurity,c.relacl from pg_class c join pg_namespace n on n.oid=c.relnamespace
where n.nspname='public' and c.relname in ('tenant_transfer_requests','tenant_transfer_scheduler_policy');
select p.oid::regprocedure,p.prosecdef,p.proconfig,p.proacl,
has_function_privilege('anon',p.oid,'EXECUTE') anon_execute,
has_function_privilege('authenticated',p.oid,'EXECUTE') authenticated_execute
from pg_proc p join pg_namespace n on n.oid=p.pronamespace
where n.nspname='public' and p.proname in ('owner_tenant_transfer_v1','_execute_tenant_transfer_v1',
'process_scheduled_tenant_transfers_v1','tenant_respond_transfer_v1','owner_request_tenant_transfer_v1');
select * from public.tenant_transfer_scheduler_policy;
select status,count(*),min(effective_date),min(expires_at) from public.tenant_transfer_requests group by status;
select * from cron.job where jobname='tenant-approved-transfers-v1';
select * from cron.job_run_details where jobid in
(select jobid from cron.job where jobname='tenant-approved-transfers-v1') order by start_time desc limit 20;
select user_id,target_role,reference_type,reference_id,route from public.app_notifications
where reference_type like 'tenant_transfer_%' order by created_at desc limit 40;
