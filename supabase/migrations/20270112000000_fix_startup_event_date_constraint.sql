begin;

do $$
declare
  constraint_definition text;
  normalized_definition text;
begin
  select pg_get_constraintdef(c.oid)
  into constraint_definition
  from pg_constraint c
  where c.conrelid = 'public.startup_events'::regclass
    and c.conname = 'startup_events_check';

  if constraint_definition is null then
    raise exception 'Expected startup_events_check constraint was not found';
  end if;

  normalized_definition := lower(regexp_replace(constraint_definition, '[[:space:]()]', '', 'g'));

  if position('source=''external''' in normalized_definition) > 0
    and position('source=''pg_buddy''' in normalized_definition) > 0
    and position('ends_at>starts_at' in normalized_definition) > 0
    and position('opens_at<closes_at' in normalized_definition) > 0
    and position('closes_at<=ends_at' in normalized_definition) > 0 then
    null;
  elsif normalized_definition = 'checkends_at>starts_atandopens_at<closes_atandcloses_at<=ends_at' then
    alter table public.startup_events drop constraint startup_events_check;
    alter table public.startup_events
      add constraint startup_events_check
      check (
        ends_at > starts_at
        and (
          source = 'EXTERNAL'
          or (
            source = 'PG_BUDDY'
            and opens_at < closes_at
            and closes_at <= ends_at
          )
        )
      );
  else
    raise exception 'startup_events_check has an unexpected definition: %', constraint_definition;
  end if;
end
$$;

commit;
