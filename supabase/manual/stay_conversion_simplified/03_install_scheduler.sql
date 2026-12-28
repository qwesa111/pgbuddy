-- Run separately after the simplified stay-conversion installer is approved.
-- This only installs/updates the one stay-conversion job.
begin;

do $scheduler$
declare
  job_id bigint;
begin
  if not exists (select 1 from pg_extension where extname = 'pg_cron') then
    raise exception 'pg_cron is not installed; enable it through the approved Supabase process first';
  end if;
  if to_regprocedure('public.process_scheduled_stay_conversions_v1(integer)') is null then
    raise exception 'The simplified stay-conversion installer must be applied first';
  end if;
  select jobid into job_id
  from cron.job
  where jobname = 'pgbuddy-process-stay-conversions';
  if job_id is null then
    perform cron.schedule(
      'pgbuddy-process-stay-conversions',
      '*/5 * * * *',
      'select public.process_scheduled_stay_conversions_v1(100);'
    );
  else
    perform cron.alter_job(
      job_id,
      schedule := '*/5 * * * *',
      command := 'select public.process_scheduled_stay_conversions_v1(100);',
      active := true
    );
  end if;
end
$scheduler$;

commit;
