begin;

do $$
begin
  if not exists (
    select 1
    from pg_constraint c
    where c.conrelid = 'public.startup_event_media'::regclass
      and c.contype = 'c'
      and pg_get_constraintdef(c.oid) like '%REPLACEMENT%'
  ) then
    alter table public.startup_event_media
      drop constraint if exists startup_event_media_kind_check;
    alter table public.startup_event_media
      add constraint startup_event_media_kind_check
      check (kind in ('BANNER', 'LOGO', 'SPEAKER', 'GALLERY', 'REPLACEMENT'));
  end if;
end
$$;

create or replace function public._startup_event_photo_limit_guard_m46()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  active_photo_count integer;
begin
  if new.kind not in ('BANNER', 'GALLERY')
    or new.status not in ('PENDING', 'FINALIZING', 'VERIFIED') then
    return new;
  end if;

  perform 1
  from public.startup_events
  where id = new.event_id
  for update;

  if not found then
    raise exception 'Event not found';
  end if;

  select count(*) into active_photo_count
  from public.startup_event_media m
  where m.event_id = new.event_id
    and m.kind in ('BANNER', 'GALLERY')
    and m.status in ('PENDING', 'FINALIZING', 'VERIFIED')
    and m.id is distinct from new.id;

  if active_photo_count >= 5 then
    raise exception 'An event can have at most five active photos';
  end if;

  return new;
end
$$;

drop trigger if exists startup_event_photo_limit_guard_m46 on public.startup_event_media;
create trigger startup_event_photo_limit_guard_m46
before insert or update on public.startup_event_media
for each row execute function public._startup_event_photo_limit_guard_m46();

create or replace function public._startup_event_photo_publication_guard_m46()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
begin
  if new.publication in ('PUBLISHED', 'SCHEDULED')
    and (tg_op = 'INSERT' or new.publication is distinct from old.publication)
    and not exists (
      select 1
      from public.startup_event_media m
      where m.event_id = new.id
        and m.kind in ('BANNER', 'GALLERY')
        and m.status = 'VERIFIED'
    ) then
    raise exception 'Add at least one verified event photo before publishing or scheduling';
  end if;

  return new;
end
$$;

drop trigger if exists startup_event_photo_publication_guard_m46 on public.startup_events;
create trigger startup_event_photo_publication_guard_m46
before insert or update on public.startup_events
for each row execute function public._startup_event_photo_publication_guard_m46();

create or replace function public.admin_startup_event_photo_cover_v1(
  p_event_id uuid,
  p_media_id uuid
)
returns uuid
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  actor_id uuid := public._startup_actor_v1(true);
  target public.startup_event_media;
begin
  if p_event_id is null or p_media_id is null then
    raise exception 'Event and photo are required';
  end if;

  perform 1
  from public.startup_events
  where id = p_event_id
  for update;

  if not found then
    raise exception 'Event not found';
  end if;

  select * into target
  from public.startup_event_media
  where id = p_media_id and event_id = p_event_id
  for update;

  if target.id is null
    or target.kind not in ('BANNER', 'GALLERY')
    or target.status <> 'VERIFIED' then
    raise exception 'Verified event photo not found';
  end if;

  update public.startup_event_media
  set kind = 'GALLERY'
  where event_id = p_event_id
    and kind = 'BANNER'
    and id <> p_media_id
    and status not in ('REMOVED', 'DELETED');

  update public.startup_event_media
  set kind = 'BANNER'
  where id = p_media_id;

  return p_media_id;
end
$$;

create or replace function public.admin_startup_event_photo_replace_v1(
  p_event_id uuid,
  p_new_media_id uuid,
  p_replace_media_id uuid
)
returns uuid
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  actor_id uuid := public._startup_actor_v1(true);
  replacement public.startup_event_media;
  previous_photo public.startup_event_media;
begin
  if p_event_id is null or p_new_media_id is null or p_replace_media_id is null
    or p_new_media_id = p_replace_media_id then
    raise exception 'Event and distinct replacement photos are required';
  end if;

  perform 1
  from public.startup_events
  where id = p_event_id
  for update;

  if not found then
    raise exception 'Event not found';
  end if;

  select * into replacement
  from public.startup_event_media
  where id = p_new_media_id and event_id = p_event_id
  for update;

  select * into previous_photo
  from public.startup_event_media
  where id = p_replace_media_id and event_id = p_event_id
  for update;

  if replacement.id is null or replacement.kind <> 'REPLACEMENT' or replacement.status <> 'VERIFIED'
    or previous_photo.id is null or previous_photo.kind not in ('BANNER', 'GALLERY')
    or previous_photo.status <> 'VERIFIED' then
    raise exception 'Verified replacement and existing event photos are required';
  end if;

  update public.startup_event_media
  set status = 'REMOVED', removed_at = now()
  where id = previous_photo.id;

  if previous_photo.kind = 'BANNER' then
    update public.startup_event_media
    set kind = 'GALLERY'
    where event_id = p_event_id
      and kind = 'BANNER'
      and id not in (p_new_media_id, p_replace_media_id)
      and status not in ('REMOVED', 'DELETED');
  end if;

  update public.startup_event_media
  set kind = previous_photo.kind
  where id = replacement.id;

  insert into public.startup_event_audit_events(event_id, actor_id, action, updated_state)
  values (
    p_event_id,
    actor_id,
    'MEDIA_REPLACED',
    jsonb_build_object('media_id', previous_photo.id, 'replacement_media_id', replacement.id)
  );

  return replacement.id;
end
$$;

create or replace function public.startup_event_media_list_v1(p_event_id uuid, p_admin boolean default false)
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public, auth
as $$
begin
  perform public.startup_event_detail_v1(p_event_id, p_admin);

  return coalesce((
    select jsonb_agg(
      jsonb_build_object(
        'id', id,
        'kind', kind,
        'caption', caption,
        'status', status,
        'created_at', created_at
      )
      order by created_at, id
    )
    from public.startup_event_media
    where event_id = p_event_id
      and (
        status = 'VERIFIED'
        or p_admin and status in ('PENDING', 'FINALIZING')
      )
  ), '[]');
end
$$;

create or replace function public._startup_card_v1(e public.startup_events)
returns jsonb
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select jsonb_build_object(
    'id', e.id,
    'version', e.version,
    'title', e.title,
    'source', e.source,
    'category', e.category,
    'organizer', e.organizer,
    'mode', e.mode,
    'city', e.city,
    'state', e.state,
    'starts_at', e.starts_at,
    'ends_at', e.ends_at,
    'closes_at', e.closes_at,
    'timezone', e.timezone,
    'price_inr', e.price_inr,
    'featured', e.featured,
    'publication', case when e.publication = 'SCHEDULED' and e.publish_at <= now() then 'PUBLISHED' else e.publication end,
    'event_status', public._startup_event_state_v1(e),
    'availability', public._startup_availability_v1(e),
    'short_description', e.content->>'short_description',
    'content', jsonb_strip_nulls(jsonb_build_object(
      'short_description', e.content->>'short_description',
      'external_price_type', e.content->>'external_price_type',
      'ticket_price_label', e.content->>'ticket_price_label'
    )),
    'cancellation_reason', e.cancellation_reason,
    'banner_id', coalesce(
      (
        select m.id from public.startup_event_media m
        where m.event_id = e.id and m.kind = 'BANNER' and m.status = 'VERIFIED'
        order by m.created_at desc, m.id desc limit 1
      ),
      (
        select m.id from public.startup_event_media m
        where m.event_id = e.id and m.kind = 'GALLERY' and m.status = 'VERIFIED'
        order by m.created_at, m.id limit 1
      )
    ),
    'created_at', e.created_at,
    'registration_count', (
      select count(*) from public.startup_event_registrations r
      where r.event_id = e.id and r.status = 'CONFIRMED'
    ),
    'external_clicks', (
      select count(*) from public.startup_event_analytics a
      where a.event_id = e.id and a.kind = 'EXTERNAL_CLICK'
    ),
    'saved', exists(
      select 1 from public.startup_event_bookmarks b
      where b.event_id = e.id and b.user_id = auth.uid()
    )
  )
$$;

revoke all on function public._startup_event_photo_limit_guard_m46() from public, anon, authenticated;
revoke all on function public._startup_event_photo_publication_guard_m46() from public, anon, authenticated;
revoke all on function public.admin_startup_event_photo_cover_v1(uuid, uuid) from public, anon, authenticated;
revoke all on function public.admin_startup_event_photo_replace_v1(uuid, uuid, uuid) from public, anon, authenticated;
grant execute on function public.admin_startup_event_photo_cover_v1(uuid, uuid) to authenticated;
grant execute on function public.admin_startup_event_photo_replace_v1(uuid, uuid, uuid) to authenticated;

notify pgrst, 'reload schema';
commit;
