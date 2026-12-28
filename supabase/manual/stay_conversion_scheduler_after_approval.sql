-- Retired before deployment. Do not install the legacy scheduler separately.
-- Use stay_conversion_simplified/03_install_scheduler.sql after approval.
do $retired$
begin
  raise exception 'This scheduler is superseded. Use supabase/manual/stay_conversion_simplified/03_install_scheduler.sql';
end
$retired$;
