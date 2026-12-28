-- SEPARATE APPROVAL REQUIRED. Do not run automatically.
-- Apply and verify M57 first; reconcile hosted migration history before doing so.
-- Run as postgres in the approved environment. pg_cron must already be available.
begin;
do $$ begin
 if not exists(select 1 from pg_extension where extname='pg_cron') then
  raise exception 'pg_cron is not installed. Obtain operational approval before enabling it';
 end if;
end $$;
select cron.schedule('tenant-approved-transfers-v1','* * * * *',
 'select public.process_scheduled_tenant_transfers_v1(100);');
update public.tenant_transfer_scheduler_policy set enabled=true where singleton;
commit;
-- Disable new future proposals before intentionally pausing the job:
-- update public.tenant_transfer_scheduler_policy set enabled=false where singleton;
-- select cron.unschedule('tenant-approved-transfers-v1');
-- Existing ACCEPTED requests retain reservations and need processing or owner cancellation.
