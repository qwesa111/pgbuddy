begin;

-- LOCAL REVIEW ONLY. Reconcile hosted migration history before manual execution.
-- Audit events retain their original IDs, onboarding IDs, payloads and timestamps.
-- This small identity registry lets that FK outlive a permanently deleted draft.
create table public.tenant_onboarding_audit_subjects (
  id uuid primary key,
  property_id uuid not null,
  deleted_at timestamptz,
  deleted_by uuid,
  check ((deleted_at is null) = (deleted_by is null))
);
alter table public.tenant_onboarding_audit_subjects enable row level security;
revoke all on public.tenant_onboarding_audit_subjects from public, anon, authenticated;

-- Block concurrent onboarding/event writes while replacing only the audit FK.
lock table public.tenant_onboardings in share row exclusive mode;
lock table public.tenant_onboarding_events in share row exclusive mode;
insert into public.tenant_onboarding_audit_subjects(id, property_id)
select id, property_id from public.tenant_onboardings;

create function public._tenant_onboarding_audit_subject_v1() returns trigger
language plpgsql security definer set search_path = pg_catalog as $$
begin
  insert into public.tenant_onboarding_audit_subjects(id, property_id)
  values (new.id, new.property_id);
  return new;
end;
$$;
revoke all on function public._tenant_onboarding_audit_subject_v1() from public, anon, authenticated;
create trigger tenant_onboarding_audit_subject
after insert on public.tenant_onboardings
for each row execute function public._tenant_onboarding_audit_subject_v1();

alter table public.tenant_onboarding_events
  drop constraint tenant_onboarding_events_onboarding_id_fkey;
alter table public.tenant_onboarding_events
  add constraint tenant_onboarding_events_onboarding_id_fkey
  foreign key (onboarding_id) references public.tenant_onboarding_audit_subjects(id);

-- Service-only durable outbox: never returned to browser callers.
-- No FK back to tenant_media: the source rows are removed in the same transaction.
create table public.tenant_draft_media_cleanup (
  media_id uuid primary key,
  onboarding_id uuid not null references public.tenant_onboarding_audit_subjects(id),
  bucket text not null,
  upload_key text not null unique,
  object_key text not null unique,
  not_before timestamptz not null,
  lease_token uuid,
  lease_expires_at timestamptz,
  attempts integer not null default 0,
  completed_at timestamptz,
  created_at timestamptz not null default now()
);
alter table public.tenant_draft_media_cleanup enable row level security;
revoke all on public.tenant_draft_media_cleanup from public, anon, authenticated;
create index tenant_draft_media_cleanup_ready
on public.tenant_draft_media_cleanup(not_before, media_id) where completed_at is null;

create function public.owner_delete_tenant_draft_v1(p_id uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog as $$
declare
  v_actor uuid := auth.uid();
  v_property uuid;
  v_draft public.tenant_onboardings;
  v_subject public.tenant_onboarding_audit_subjects;
  v_media_count integer;
begin
  if v_actor is null or public._tenant_actor('OWNER') is not true or p_id is null then
    raise exception 'Draft not found or access denied' using errcode = '42501';
  end if;

  select property_id into v_property from public.tenant_onboarding_audit_subjects where id = p_id;
  -- Same property -> onboarding lock order as save/allocation/media editing.
  perform 1 from public.properties
  where id = v_property and owner_id = v_actor and deleted_at is null for update;
  if not found then
    raise exception 'Draft not found or access denied' using errcode = '42501';
  end if;
  if exists (select 1 from public.property_admin_deletion_jobs where property_id = v_property) then
    raise exception 'Property is unavailable for draft changes';
  end if;

  select * into v_subject from public.tenant_onboarding_audit_subjects where id = p_id for update;
  if v_subject.deleted_at is not null then
    if v_subject.deleted_by is distinct from v_actor then
      raise exception 'Draft not found or access denied' using errcode = '42501';
    end if;
    return jsonb_build_object('deleted', true, 'alreadyDeleted', true,
      'mediaCleanupPending', exists (select 1 from public.tenant_draft_media_cleanup where onboarding_id = p_id and completed_at is null));
  end if;

  select * into v_draft from public.tenant_onboardings where id = p_id for update;
  if not found or v_draft.property_id is distinct from v_property
    or v_draft.created_by is distinct from v_actor then
    raise exception 'Draft not found or access denied' using errcode = '42501';
  end if;
  if v_draft.status is distinct from 'DRAFT'
    or v_draft.submitted_at is not null or v_draft.reviewed_at is not null
    or v_draft.claimed_at is not null or v_draft.accepted_version is not null
    or coalesce(v_draft.proposal_version, 0) <> 0
    or exists (select 1 from public.tenant_stays where onboarding_id = p_id) then
    raise exception 'Only an unfinished draft without stay history can be deleted';
  end if;
  -- Every billing agreement/invoice/payment is linked through tenant_stays.
  -- No stay (ACTIVE or ENDED) is ever deleted; its FK also prevents a race.
  perform 1 from public.tenant_media where onboarding_id = p_id order by id for update;
  if exists (select 1 from public.tenant_media where onboarding_id = p_id
    and status = 'FINALIZING' and finalization_expires_at > now()) then
    raise exception 'An upload is being confirmed. Please retry shortly';
  end if;
  -- Refuse non-canonical or cross-record keys instead of risking another object.
  if exists (select 1 from public.tenant_media m where m.onboarding_id = p_id and (
    m.property_id is distinct from v_property
    or m.upload_key !~ ('^tenant-onboarding/' || v_property || '/' || p_id || '/uploads/' || m.id || '\.(jpg|png|webp|pdf)$')
    or m.object_key !~ ('^tenant-onboarding/' || v_property || '/' || p_id || '/(photos|documents)/' || m.id || '\.(jpg|png|webp|pdf)$')
    or exists (select 1 from public.tenant_media other where other.id <> m.id
      and (other.upload_key in (m.upload_key, m.object_key) or other.object_key in (m.upload_key, m.object_key)))
  )) then
    raise exception 'Draft media needs administrator review before deletion';
  end if;

  insert into public.tenant_draft_media_cleanup(media_id, onboarding_id, bucket, upload_key, object_key, not_before)
  select id, onboarding_id, bucket, upload_key, object_key,
    greatest(now(), upload_expires_at, coalesce(finalization_expires_at, now())) + interval '1 day'
  from public.tenant_media where onboarding_id = p_id and status <> 'DELETED';
  get diagnostics v_media_count = row_count;

  insert into public.tenant_onboarding_events(onboarding_id, actor_id, event, detail)
  values (p_id, v_actor, 'DRAFT_DELETED', jsonb_build_object('mediaQueued', v_media_count));
  update public.tenant_onboarding_audit_subjects
  set deleted_at = now(), deleted_by = v_actor where id = p_id;
  delete from public.tenant_media where onboarding_id = p_id;
  delete from public.tenant_onboardings where id = p_id and status = 'DRAFT';
  if not found then raise exception 'Draft changed. Refresh and retry'; end if;
  return jsonb_build_object('deleted', true, 'alreadyDeleted', false, 'mediaCleanupPending', v_media_count > 0);
end;
$$;
revoke all on function public.owner_delete_tenant_draft_v1(uuid) from public, anon, authenticated;
grant execute on function public.owner_delete_tenant_draft_v1(uuid) to authenticated;

-- Called only by the existing explicitly authorized tenant-media-cleanup worker.
-- Retries use a lease and delete only exact keys; expired PUT/finalization windows
-- plus the existing one-day safety interval must elapse before any claim.
create function public.service_tenant_draft_cleanup_v1(
  p_action text, p_media uuid default null, p_token uuid default null
) returns jsonb
language plpgsql security definer set search_path = pg_catalog as $$
declare
  v_row public.tenant_draft_media_cleanup;
  v_result jsonb := '[]'::jsonb;
begin
  if p_action = 'CLAIM' then
    for v_row in select * from public.tenant_draft_media_cleanup
      where completed_at is null and not_before <= now()
        and (lease_expires_at is null or lease_expires_at <= now())
      order by not_before, media_id limit 25 for update skip locked
    loop
      update public.tenant_draft_media_cleanup
      set lease_token = gen_random_uuid(), lease_expires_at = now() + interval '5 minutes', attempts = attempts + 1
      where media_id = v_row.media_id returning * into v_row;
      v_result := v_result || jsonb_build_array(jsonb_build_object(
        'id', v_row.media_id, 'bucket', v_row.bucket, 'uploadKey', v_row.upload_key,
        'objectKey', v_row.object_key, 'token', v_row.lease_token));
    end loop;
    return v_result;
  elsif p_action = 'COMPLETE' then
    update public.tenant_draft_media_cleanup
    set completed_at = now(), lease_expires_at = null
    where media_id = p_media and lease_token = p_token and completed_at is null;
    if not found then raise exception 'Cleanup claim stale'; end if;
    return '{}'::jsonb;
  else
    raise exception 'Invalid cleanup operation';
  end if;
end;
$$;
revoke all on function public.service_tenant_draft_cleanup_v1(text, uuid, uuid) from public, anon, authenticated;
grant execute on function public.service_tenant_draft_cleanup_v1(text, uuid, uuid) to service_role;

notify pgrst, 'reload schema';
commit;
