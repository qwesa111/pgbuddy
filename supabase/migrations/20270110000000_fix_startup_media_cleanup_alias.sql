begin;

do $$
declare
  v_function regprocedure;
  v_definition text;
  v_normalized_definition text;
  v_old text := $old$update public.startup_event_media m set claim_token=gen_random_uuid(),claim_expires_at=now()+interval '10 minutes',status=case when m.status='VERIFIED' then 'VERIFIED' else 'CLEANING' end from chosen c where m.id=c.id returning m.*$old$;
  v_new text := $new$update public.startup_event_media sm set claim_token=gen_random_uuid(),claim_expires_at=now()+interval '10 minutes',status=case when sm.status='VERIFIED' then 'VERIFIED' else 'CLEANING' end from chosen c where sm.id=c.id returning sm.*$new$;
  v_normalized_old text;
  v_normalized_new text;
  v_occurrences integer;
begin
  v_function := to_regprocedure('public._startup_media_service_v1(uuid,text,jsonb)');
  if v_function is null then
    raise exception 'Expected public._startup_media_service_v1(uuid,text,jsonb) to exist';
  end if;

  v_definition := pg_get_functiondef(v_function);
  v_normalized_definition := regexp_replace(v_definition, '[[:space:]]+', ' ', 'g');
  v_normalized_old := regexp_replace(v_old, '[[:space:]]+', ' ', 'g');
  v_normalized_new := regexp_replace(v_new, '[[:space:]]+', ' ', 'g');

  if position(v_normalized_new in v_normalized_definition) > 0 then
    if position(v_normalized_old in v_normalized_definition) > 0 then
      raise exception 'Startup media function contains both old and corrected cleanup statements';
    end if;
    return;
  end if;

  v_occurrences := (length(v_definition) - length(replace(v_definition, v_old, ''))) / length(v_old);
  if v_occurrences <> 1 then
    raise exception 'Expected exactly one old startup media cleanup statement; found %', v_occurrences;
  end if;

  execute replace(v_definition, v_old, v_new);
end
$$;

commit;
