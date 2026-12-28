-- OPTIONAL LATER SETUP ONLY. Not part of M54; never execute without explicit approval.
-- Reconcile hosted migrations and verify M54 plus its Edge Functions in staging first.
-- Proposed initial cleanup schedule: every two minutes, bounded at 1,000 location rows
-- and 1,000 auxiliary rows per invocation. The theoretical maximum is 720,000 location
-- rows per day, but actual capacity depends on database performance and successful runs.
-- Archive scheduling remains disabled and must be approved separately.
begin;
update public.governance_retention_policy
set local_hours=24,
    location_days=30,
    archive_after_days=90,
    archive_days=365,
    cleanup_batch_size=1000,
    auxiliary_batch_size=1000,
    archive_enabled=false
where singleton;
select cron.schedule(
  'pgbuddy-governance-location-cleanup',
  '*/2 * * * *',
  'select public.governance_retention_cleanup_v1();'
);
commit;
