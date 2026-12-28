begin;

create function public.consume_property_media_rate_limit_v2(
  p_user_id uuid,
  p_action text,
  p_limit integer,
  p_cost integer
)
returns boolean
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_count integer;
  v_started timestamptz;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Service role required' using errcode = '42501';
  end if;
  if p_user_id is null or p_action <> 'read_url'
    or p_limit not between 1 and 100
    or p_cost not between 1 and 7
    or p_cost > p_limit then
    raise exception 'Invalid rate limit request' using errcode = '22023';
  end if;

  perform pg_advisory_xact_lock(
    hashtextextended(p_user_id::text || ':' || p_action, 0)
  );
  select request_count, window_started_at into v_count, v_started
  from public.property_media_rate_limits
  where user_id = p_user_id and action = p_action
  for update;

  if not found or v_started < now() - interval '1 minute' then
    insert into public.property_media_rate_limits(
      user_id, action, window_started_at, request_count
    )
    values (p_user_id, p_action, now(), p_cost)
    on conflict (user_id, action) do update
      set window_started_at = excluded.window_started_at,
          request_count = excluded.request_count;
    return true;
  end if;

  if v_count + p_cost > p_limit then
    return false;
  end if;

  update public.property_media_rate_limits
  set request_count = request_count + p_cost
  where user_id = p_user_id and action = p_action;
  return true;
end;
$$;

revoke all on function public.consume_property_media_rate_limit_v2(uuid,text,integer,integer)
  from public, anon, authenticated;
grant execute on function public.consume_property_media_rate_limit_v2(uuid,text,integer,integer)
  to service_role;

commit;
