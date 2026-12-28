-- Read-only pre-deployment checks for the local M45 Startup Events migration.
-- Do not treat these catalog checks as migration-history reconciliation.

select c.column_name,c.data_type,c.is_nullable
from information_schema.columns c
where c.table_schema='public' and c.table_name='startup_events'
  and c.column_name in ('id','source','publication','starts_at','ends_at','opens_at','closes_at','registration_enabled','price_inr','content')
order by c.ordinal_position;

select conrelid::regclass as table_name,conname,pg_get_constraintdef(oid) as definition
from pg_constraint
where conrelid in ('public.startup_events'::regclass,'public.user_roles'::regclass,'public.app_notifications'::regclass)
  and contype in ('c','u','p')
order by conrelid::regclass::text,conname;

with expected(signature) as (values
 ('public._startup_https_v1(text)'),
 ('public._startup_validate_v1(public.startup_events)'),
 ('public._startup_availability_v1(public.startup_events)'),
 ('public._startup_event_verification_guard_v1()'),
 ('public.startup_events_list_v1(jsonb,integer,boolean)'),
 ('public.startup_event_track_v1(uuid,text)'),
 ('public.admin_startup_event_save_v1(uuid,integer,jsonb)'),
 ('public.admin_startup_event_action_v1(uuid,integer,text,text)')
)
select expected.signature,p.oid is not null as function_exists,
       p.prosecdef as security_definer,p.proconfig as function_settings,
       case when p.oid is null then null else has_function_privilege('authenticated',p.oid,'EXECUTE') end as authenticated_execute,
       case when p.oid is null then null else has_function_privilege('anon',p.oid,'EXECUTE') end as anon_execute
from expected
left join pg_proc p on p.oid=to_regprocedure(expected.signature)
order by expected.signature;

select count(*) as active_external_publications_missing_trusted_verification
from public.startup_events e
where e.source='EXTERNAL' and e.publication in ('PUBLISHED','SCHEDULED') and e.cancelled_at is null
  and (
    coalesce(e.content->>'verification','')<>'VERIFIED'
    or coalesce(e.content->>'verified_at','') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}[ T][0-9]{2}:[0-9]{2}:[0-9]{2}([.][0-9]+)?([+-][0-9]{2}(:?[0-9]{2})?|Z)?$'
    or coalesce(e.content->>'verified_by','') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
  );

select p.oid is not null as verification_trigger_exists,
       case when p.oid is null then false else
         position('trusted_verified_at' in pg_get_functiondef(p.oid))>0
         and position('trusted_verified_by' in pg_get_functiondef(p.oid))>0
         and position('External publication requires trusted source verification metadata' in pg_get_functiondef(p.oid))>0
       end as final_verification_guard_present
from (select to_regprocedure('public._startup_event_verification_guard_v1()') as oid) expected
left join pg_proc p on p.oid=expected.oid;

with expected(trigger_name) as (values ('startup_event_verification_guard_m45'))
select expected.trigger_name,t.tgenabled,p.oid::regprocedure as trigger_function
from expected
left join pg_trigger t on t.tgrelid='public.startup_events'::regclass and t.tgname=expected.trigger_name and not t.tgisinternal
left join pg_proc p on p.oid=t.tgfoid;

select t.tgname,t.tgenabled,p.oid::regprocedure as trigger_function
from pg_trigger t join pg_proc p on p.oid=t.tgfoid
where t.tgrelid='public.startup_events'::regclass and not t.tgisinternal
order by t.tgname;

do $$
declare
  v_function regprocedure:=to_regprocedure('public._startup_maps_url_v1(text)');
  v_actual boolean;
  test_case record;
begin
  if v_function is null then
    raise notice 'M45 Maps assertions deferred until the migration is installed.';
    return;
  end if;
  for test_case in
    select * from (values
      ('https://google.com/maps',true),
      ('https://www.google.com/maps/place/Delhi',true),
      ('https://maps.google.com/?q=Delhi',true),
      ('https://maps.app.goo.gl/example',true),
      ('https://goo.gl/maps/example',true),
      ('https://maps.google.com:444/maps',false),
      ('https://user:pass@maps.google.com/maps',false),
      ('https://google.com.evil.example/maps',false),
      (E'https://maps.google.com\\@evil.example/maps',false),
      ('https://maps.google.com:443@evil.example/maps',false),
      ('https:///maps.google.com/maps',false),
      ('https://google.com/mapsomething',false)
    ) as cases(url,expected)
  loop
    execute 'select public._startup_maps_url_v1($1)' into v_actual using test_case.url;
    if v_actual is distinct from test_case.expected then
      raise exception 'M45 Maps URL validation failed for %',test_case.url;
    end if;
  end loop;
end $$;

select i.indexname,i.indexdef
from pg_indexes i
where i.schemaname='public' and i.tablename='app_notifications'
  and i.indexname='app_notifications_retry_unique';

select has_table_privilege('authenticated','public.startup_events','SELECT') as authenticated_direct_select,
       has_table_privilege('authenticated','public.startup_events','INSERT') as authenticated_direct_insert,
       has_table_privilege('authenticated','public.startup_events','UPDATE') as authenticated_direct_update,
       has_table_privilege('authenticated','public.startup_events','DELETE') as authenticated_direct_delete;
