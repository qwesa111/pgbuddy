begin;

alter table public.properties
  add column if not exists approved_revision_id uuid,
  add column if not exists draft_revision_id uuid,
  add column if not exists pending_revision_id uuid;

create table if not exists public.property_revisions (
  id uuid primary key default gen_random_uuid(),
  property_id uuid not null references public.properties(id) on delete cascade,
  revision_number integer not null check (revision_number > 0),
  base_revision_id uuid references public.property_revisions(id),
  status text not null default 'DRAFT'
    check (status in ('DRAFT','PENDING_APPROVAL','UNDER_REVIEW','CORRECTIONS_REQUIRED','APPROVED','REJECTED')),
  snapshot jsonb not null,
  submitted_at timestamptz,
  reviewed_at timestamptz,
  reviewed_by uuid references public.profiles(id),
  review_reason text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (property_id, revision_number),
  constraint property_revision_snapshot_object check (jsonb_typeof(snapshot) = 'object')
);

create index if not exists property_revisions_property_status_idx
  on public.property_revisions(property_id, status, revision_number desc);

alter table public.property_revisions enable row level security;
revoke all on table public.property_revisions from public, anon, authenticated;
grant all on table public.property_revisions to service_role;

create or replace function public.owner_begin_property_revision(
  p_property_id uuid,
  p_data jsonb
)
returns uuid
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_user_id uuid := auth.uid();
  v_property public.properties;
  v_revision_id uuid;
  v_revision_number integer;
begin
  if v_user_id is null or p_data is null or jsonb_typeof(p_data) <> 'object' then
    raise exception 'Revision request is invalid' using errcode = '22023';
  end if;
  if not exists (
    select 1 from public.user_roles r
    join public.profiles p on p.id = r.user_id
    where r.user_id = v_user_id and r.role = 'OWNER'
      and p.registration_status = 'COMPLETED' and p.account_status = 'ACTIVE'
  ) then
    raise exception 'Active Owner account required' using errcode = '42501';
  end if;
  select * into v_property
  from public.properties p
  where p.id = p_property_id and p.owner_id = v_user_id and p.deleted_at is null
  for update;
  if not found or v_property.approval_status <> 'APPROVED' then
    raise exception 'Approved property revision cannot be created' using errcode = '42501';
  end if;
  if v_property.draft_revision_id is not null then
    select r.id into v_revision_id
    from public.property_revisions r
    where r.id = v_property.draft_revision_id
      and r.property_id = p_property_id and r.status = 'DRAFT';
    if found then return v_revision_id; end if;
  end if;
  select coalesce(max(r.revision_number), 0) + 1 into v_revision_number
  from public.property_revisions r
  where r.property_id = p_property_id;
  insert into public.property_revisions(
    property_id, revision_number, base_revision_id, status, snapshot
  ) values (
    p_property_id, v_revision_number, v_property.approved_revision_id, 'DRAFT', p_data
  )
  returning id into v_revision_id;
  update public.properties set draft_revision_id = v_revision_id where id = p_property_id;
  return v_revision_id;
end;
$$;

create or replace function public.owner_save_property_revision(
  p_revision_id uuid,
  p_data jsonb
)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_user_id uuid := auth.uid();
  v_revision public.property_revisions;
begin
  if v_user_id is null or p_data is null or jsonb_typeof(p_data) <> 'object' then
    raise exception 'Revision data is invalid' using errcode = '22023';
  end if;
  select r.* into v_revision
  from public.property_revisions r
  join public.properties p on p.id = r.property_id
  where r.id = p_revision_id and p.owner_id = v_user_id
    and p.draft_revision_id = p_revision_id
    and r.status = 'DRAFT'
  for update;
  if not found then
    raise exception 'Revision is not editable' using errcode = '42501';
  end if;
  update public.property_revisions
  set snapshot = p_data, updated_at = now()
  where id = p_revision_id;
end;
$$;

create or replace function public.owner_get_property_revision_draft(p_property_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = pg_catalog, public, auth
as $$
  select r.snapshot
  from public.property_revisions r
  join public.properties p on p.id = r.property_id
  where p.id = p_property_id
    and p.owner_id = auth.uid()
    and p.draft_revision_id = r.id
    and r.status = 'DRAFT';
$$;

create or replace function public.owner_save_property_draft_v6(
  p_property_id uuid,
  p_draft_request_id uuid,
  p_data jsonb
)
returns uuid
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_property public.properties;
  v_revision_id uuid;
begin
  if p_property_id is null then
    return public.owner_save_property_draft_v5(p_property_id, p_draft_request_id, p_data);
  end if;
  select * into v_property
  from public.properties p
  where p.id = p_property_id and p.owner_id = auth.uid() and p.deleted_at is null
  for update;
  if not found then
    raise exception 'Property not found' using errcode = '42501';
  end if;
  if v_property.approval_status in ('DRAFT', 'CORRECTIONS_REQUIRED') then
    return public.owner_save_property_draft_v5(p_property_id, p_draft_request_id, p_data);
  end if;
  if v_property.approval_status <> 'APPROVED' then
    raise exception 'Property is locked while under review' using errcode = '42501';
  end if;
  v_revision_id := public.owner_begin_property_revision(p_property_id, p_data);
  perform public.owner_save_property_revision(v_revision_id, p_data);
  return p_property_id;
end;
$$;

create or replace function public.submit_property_revision_v6(p_property_id uuid)
returns integer
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_user_id uuid := auth.uid();
  v_property public.properties;
  v_revision public.property_revisions;
  v_version integer;
begin
  select * into v_property
  from public.properties p
  where p.id = p_property_id and p.owner_id = v_user_id and p.deleted_at is null
  for update;
  if v_property.approval_status in ('DRAFT', 'CORRECTIONS_REQUIRED') then
    return public.submit_property_for_approval_v2(p_property_id, true);
  end if;
  if not found or v_property.draft_revision_id is null then
    raise exception 'Property revision is not ready' using errcode = '42501';
  end if;
  select * into v_revision
  from public.property_revisions r
  where r.id = v_property.draft_revision_id
    and r.property_id = p_property_id and r.status = 'DRAFT'
  for update;
  if not found then
    raise exception 'Property revision is not editable' using errcode = '42501';
  end if;
  v_version := v_property.current_submission_version + 1;
  update public.property_revisions
  set status = 'PENDING_APPROVAL', submitted_at = now(), updated_at = now()
  where id = v_revision.id;
  update public.properties
  set pending_revision_id = v_revision.id,
      draft_revision_id = null,
      current_submission_version = v_version,
      submitted_at = now()
  where id = p_property_id;
  insert into public.property_verification_requests(
    property_id, submitted_by, submission_version, review_status, submission_snapshot
  ) values (
    p_property_id, v_user_id, v_version, 'PENDING_APPROVAL', v_revision.snapshot
  );
  insert into public.property_status_history(
    property_id, actor_user_id, action_type, previous_status, new_status
  ) values (
    p_property_id, v_user_id, 'REVISION_SUBMITTED', 'APPROVED', 'APPROVED'
  );
  return v_version;
end;
$$;

revoke all on function public.owner_begin_property_revision(uuid,jsonb) from public, anon;
revoke all on function public.owner_save_property_revision(uuid,jsonb) from public, anon;
revoke all on function public.owner_get_property_revision_draft(uuid) from public, anon;
revoke all on function public.owner_save_property_draft_v6(uuid,uuid,jsonb) from public, anon;
revoke all on function public.submit_property_revision_v6(uuid) from public, anon;

grant execute on function public.owner_begin_property_revision(uuid,jsonb) to authenticated;
grant execute on function public.owner_save_property_revision(uuid,jsonb) to authenticated;
grant execute on function public.owner_get_property_revision_draft(uuid) to authenticated;
grant execute on function public.owner_save_property_draft_v6(uuid,uuid,jsonb) to authenticated;
grant execute on function public.submit_property_revision_v6(uuid) to authenticated;

notify pgrst, 'reload schema';
commit;
