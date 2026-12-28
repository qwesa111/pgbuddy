begin;

alter table public.property_photos
  add column if not exists revision_id uuid references public.property_revisions(id);

create index if not exists property_photos_revision_idx
  on public.property_photos(revision_id, upload_status);

create table if not exists public.property_revision_photos (
  revision_id uuid not null references public.property_revisions(id) on delete cascade,
  photo_id uuid not null references public.property_photos(id) on delete restrict,
  relation_role text not null
    check (relation_role in ('UNCHANGED', 'ADDED', 'REPLACEMENT')),
  sort_order integer not null default 0 check (sort_order >= 0),
  is_cover boolean not null default false,
  public_object_key text,
  media_url text,
  created_at timestamptz not null default now(),
  primary key (revision_id, photo_id)
);

create unique index if not exists property_revision_photos_one_cover_idx
  on public.property_revision_photos(revision_id)
  where is_cover;

create table if not exists public.property_revision_publications (
  property_id uuid not null references public.properties(id) on delete cascade,
  revision_id uuid not null references public.property_revisions(id) on delete cascade,
  status text not null default 'PENDING'
    check (status in ('PENDING', 'PUBLISHING', 'PUBLISHED', 'FAILED')),
  claim_token uuid,
  claim_expires_at timestamptz,
  attempt_count integer not null default 0 check (attempt_count >= 0),
  media_manifest jsonb not null default '[]'::jsonb,
  published_media jsonb not null default '[]'::jsonb,
  last_error_code text,
  last_error_message text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (property_id, revision_id),
  constraint property_revision_publication_manifest_array check (
    jsonb_typeof(media_manifest) = 'array'
    and jsonb_typeof(published_media) = 'array'
  )
);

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
  select p.* into v_property
  from public.properties p
  where p.id = p_property_id and p.owner_id = v_user_id
    and p.deleted_at is null and p.approval_status = 'APPROVED'
  for update;
  if not found then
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
    property_id, revision_number, base_revision_id, request_type, status, snapshot
  ) values (
    p_property_id, v_revision_number, v_property.approved_revision_id,
    'PROPERTY_UPDATE', 'DRAFT', p_data
  )
  returning id into v_revision_id;
  insert into public.property_revision_photos(
    revision_id, photo_id, relation_role, sort_order, is_cover,
    public_object_key, media_url
  )
  select v_revision_id, ph.id, 'UNCHANGED', ph.sort_order, ph.is_cover,
         ph.public_object_key, ph.media_url
  from public.property_photos ph
  where ph.property_id = p_property_id
    and ph.upload_status = 'VERIFIED'
    and ph.public_object_key = ph.object_key
    and ph.media_url is not null;
  update public.properties
  set draft_revision_id = v_revision_id
  where id = p_property_id;
  return v_revision_id;
end;
$$;

alter table public.property_revision_photos enable row level security;
alter table public.property_revision_publications enable row level security;
revoke all on table public.property_revision_photos, public.property_revision_publications
  from public, anon, authenticated;
grant all on table public.property_revision_photos, public.property_revision_publications
  to service_role;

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
  v_snapshot jsonb;
  v_photo_manifest jsonb;
begin
  select p.* into v_property
  from public.properties p
  where p.id = p_property_id and p.owner_id = v_user_id and p.deleted_at is null
  for update;
  if not found then
    raise exception 'Property not found' using errcode = '42501';
  end if;
  if v_property.approval_status in ('DRAFT', 'CORRECTIONS_REQUIRED') then
    v_version := public.submit_property_for_approval_v2(p_property_id, true);
    select vr.submission_snapshot into v_snapshot
    from public.property_verification_requests vr
    where vr.property_id = p_property_id
      and vr.submission_version = v_version
      and vr.submitted_by = v_user_id;
    if v_snapshot is null then
      raise exception 'Property submission snapshot is missing' using errcode = '40001';
    end if;
    insert into public.property_revisions(
      property_id, revision_number, base_revision_id, request_type,
      status, snapshot, submitted_at
    ) values (
      p_property_id, v_version, null, 'NEW_PROPERTY',
      'PENDING_APPROVAL', v_snapshot, now()
    )
    returning * into v_revision;
    insert into public.property_revision_photos(
      revision_id, photo_id, relation_role, sort_order, is_cover
    )
    select v_revision.id, ph.id, 'ADDED', ph.sort_order, ph.is_cover
    from public.property_photos ph
    where ph.property_id = p_property_id and ph.upload_status = 'VERIFIED'
    order by ph.sort_order, ph.id;
    select coalesce(jsonb_agg(jsonb_build_object(
      'photoId', photo_id,
      'sortOrder', sort_order,
      'isCover', is_cover,
      'relationRole', relation_role
    ) order by sort_order, photo_id), '[]'::jsonb)
    into v_photo_manifest
    from public.property_revision_photos
    where revision_id = v_revision.id;
    update public.property_revisions
    set snapshot = v_snapshot || jsonb_build_object('photo_manifest', v_photo_manifest)
    where id = v_revision.id;
    update public.properties
    set pending_revision_id = v_revision.id,
        current_submission_version = v_version,
        submitted_at = now()
    where id = p_property_id;
    return v_version;
  end if;
  if v_property.approval_status <> 'APPROVED'
    or v_property.draft_revision_id is null then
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
  insert into public.property_revision_photos(
    revision_id, photo_id, relation_role, sort_order, is_cover
  )
  select v_revision.id, ph.id,
    case
      when ph.public_object_key = ph.object_key and ph.media_url is not null
        and ph.revision_id is null then 'UNCHANGED'
      when ph.replaces_photo_id is not null then 'REPLACEMENT'
      else 'ADDED'
    end,
    ph.sort_order, ph.is_cover
  from public.property_photos ph
  where ph.property_id = p_property_id
    and ph.upload_status = 'VERIFIED'
    and (
      ph.revision_id = v_revision.id
      or exists (
        select 1 from public.property_revision_photos rp
        where rp.revision_id = v_revision.id and rp.photo_id = ph.id
      )
    )
  order by ph.sort_order, ph.id
  on conflict (revision_id, photo_id) do update set
    relation_role = excluded.relation_role,
    sort_order = excluded.sort_order,
    is_cover = excluded.is_cover;
  select coalesce(jsonb_agg(jsonb_build_object(
    'photoId', photo_id,
    'sortOrder', sort_order,
    'isCover', is_cover,
    'relationRole', relation_role
  ) order by sort_order, photo_id), '[]'::jsonb)
  into v_photo_manifest
  from public.property_revision_photos
  where revision_id = v_revision.id;
  v_snapshot := v_revision.snapshot || jsonb_build_object('photo_manifest', v_photo_manifest);
  update public.property_revisions
  set status = 'PENDING_APPROVAL',
      request_type = 'PROPERTY_UPDATE',
      snapshot = v_snapshot,
      submitted_at = now(),
      updated_at = now()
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
    p_property_id, v_user_id, v_version, 'PENDING_APPROVAL', v_snapshot
  );
  insert into public.property_status_history(
    property_id, actor_user_id, action_type, previous_status, new_status
  ) values (
    p_property_id, v_user_id, 'REVISION_SUBMITTED', 'APPROVED', 'APPROVED'
  );
  return v_version;
end;
$$;

create or replace function public.admin_get_property_revision_details_v2(
  p_property_id uuid,
  p_revision_id uuid
)
returns jsonb
language plpgsql
security definer
stable
set search_path = pg_catalog, public, auth
as $$
declare
  v_user_id uuid := auth.uid();
  v_revision public.property_revisions;
  v_base public.property_revisions;
  v_snapshot jsonb;
  v_base_snapshot jsonb;
begin
  if v_user_id is null or coalesce(auth.jwt() ->> 'aal', '') <> 'aal2'
    or not exists (
      select 1 from public.user_roles r
      join public.profiles p on p.id = r.user_id
      where r.user_id = v_user_id and r.role = 'SUPER_ADMIN'
        and p.registration_status = 'COMPLETED' and p.account_status = 'ACTIVE'
    ) then
    raise exception 'Active AAL2 Super Admin required' using errcode = '42501';
  end if;
  select * into v_revision
  from public.property_revisions r
  where r.id = p_revision_id and r.property_id = p_property_id;
  if not found then
    raise exception 'Property revision not found' using errcode = 'P0002';
  end if;
  v_snapshot := v_revision.snapshot;
  if v_revision.base_revision_id is not null then
    select * into v_base
    from public.property_revisions r
    where r.id = v_revision.base_revision_id;
    v_base_snapshot := v_base.snapshot;
  end if;
  return jsonb_build_object(
    'propertyId', p_property_id,
    'propertyCode', (
      select p.property_code from public.properties p where p.id = p_property_id
    ),
    'ownerName', (
      select owner_profile.full_name
      from public.properties p
      join public.profiles owner_profile on owner_profile.id = p.owner_id
      where p.id = p_property_id
    ),
    'ownerMobile', (
      select owner_profile.mobile_number
      from public.properties p
      join public.profiles owner_profile on owner_profile.id = p.owner_id
      where p.id = p_property_id
    ),
    'ownerEmail', (
      select owner_auth.email
      from public.properties p
      join auth.users owner_auth on owner_auth.id = p.owner_id
      where p.id = p_property_id
    ),
    'revisionId', v_revision.id,
    'revisionNumber', v_revision.revision_number,
    'requestType', v_revision.request_type,
    'status', v_revision.status,
    'submittedAt', v_revision.submitted_at,
    'submittedRevision', v_snapshot,
    'baseRevision', v_base_snapshot,
    'amenities', (
      select coalesce(jsonb_agg(jsonb_build_object(
        'code', am.amenity_code, 'name', am.amenity_name
      ) order by am.display_order), '[]'::jsonb)
      from public.amenities_master am
      where am.amenity_code in (
        select value from jsonb_array_elements_text(v_snapshot -> 'amenity_codes')
      ) and am.is_active
    ),
    'photos', (
      select coalesce(jsonb_agg(jsonb_build_object(
        'id', ph.id,
        'objectKey', ph.object_key,
        'mediaUrl', ph.media_url,
        'contentType', ph.content_type,
        'fileSizeBytes', ph.file_size_bytes,
        'imageWidth', ph.image_width,
        'imageHeight', ph.image_height,
        'sortOrder', rp.sort_order,
        'isCover', rp.is_cover,
        'uploadStatus', ph.upload_status,
        'relationRole', rp.relation_role
      ) order by rp.sort_order, rp.photo_id), '[]'::jsonb)
      from public.property_revision_photos rp
      join public.property_photos ph on ph.id = rp.photo_id
      where rp.revision_id = v_revision.id
    ),
    'changedPaths', coalesce((
      select jsonb_agg(key)
      from jsonb_each(v_snapshot) as e(key, value)
      where v_base_snapshot is null or value is distinct from v_base_snapshot -> key
    ), '[]'::jsonb)
  );
end;
$$;

create or replace function public.service_begin_property_revision_publication(
  p_admin_user_id uuid,
  p_admin_aal text,
  p_property_id uuid,
  p_revision_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_property public.properties;
  v_revision public.property_revisions;
  v_publication public.property_revision_publications;
  v_claim_token uuid;
  v_manifest jsonb;
begin
  if coalesce(auth.role(), '') <> 'service_role'
    or p_admin_user_id is null
    or p_admin_aal is distinct from 'aal2'
    or not exists (
      select 1 from public.user_roles r
      join public.profiles p on p.id = r.user_id
      where r.user_id = p_admin_user_id and r.role = 'SUPER_ADMIN'
        and p.registration_status = 'COMPLETED' and p.account_status = 'ACTIVE'
    ) then
    raise exception 'Active AAL2 Super Admin required' using errcode = '42501';
  end if;
  select p.* into v_property
  from public.properties p
  where p.id = p_property_id and p.deleted_at is null
  for update;
  select * into v_revision
  from public.property_revisions r
  where r.id = p_revision_id and r.property_id = p_property_id
  for update;
  if not found then
    raise exception 'Revision is stale or no longer pending' using errcode = '40001';
  end if;
  if v_revision.status = 'APPROVED'
    and v_property.approved_revision_id = v_revision.id then
    return jsonb_build_object(
      'status', 'PUBLISHED',
      'propertyId', p_property_id,
      'revisionId', p_revision_id
    );
  end if;
  if v_property.pending_revision_id is distinct from v_revision.id
    or v_revision.status not in ('PENDING_APPROVAL','UNDER_REVIEW','CORRECTIONS_REQUIRED')
    or v_property.approved_revision_id is distinct from v_revision.base_revision_id then
    raise exception 'Revision is stale or no longer pending' using errcode = '40001';
  end if;
  select * into v_publication
  from public.property_revision_publications pub
  where pub.property_id = p_property_id and pub.revision_id = p_revision_id
  for update;
  if found and v_publication.status = 'PUBLISHED'
    and v_revision.status = 'APPROVED'
    and v_property.approved_revision_id = v_revision.id then
    return jsonb_build_object(
      'status', 'PUBLISHED',
      'propertyId', p_property_id,
      'revisionId', p_revision_id
    );
  end if;
  if found and v_publication.status = 'PUBLISHING'
    and v_publication.claim_expires_at > now() then
    raise exception 'Revision publication already in progress' using errcode = '40001';
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'photoId', ph.id,
    'objectKey', ph.object_key,
    'contentType', ph.content_type,
    'fileSizeBytes', ph.file_size_bytes,
    'imageWidth', ph.image_width,
    'imageHeight', ph.image_height,
    'checksum', ph.checksum,
    'sortOrder', rp.sort_order,
    'isCover', rp.is_cover,
    'relationRole', rp.relation_role,
    'isChanged', rp.relation_role in ('ADDED','REPLACEMENT'),
    'publicObjectKey', ph.public_object_key,
    'mediaUrl', ph.media_url
  ) order by rp.sort_order, rp.photo_id), '[]'::jsonb)
  into v_manifest
  from public.property_revision_photos rp
  join public.property_photos ph on ph.id = rp.photo_id
  where rp.revision_id = p_revision_id
    and ph.upload_status = 'VERIFIED';
  if jsonb_array_length(v_manifest) not between 1 and 7
    or (select count(*) from jsonb_array_elements(v_manifest) item where item ->> 'isCover' = 'true') <> 1 then
    raise exception 'Revision photo manifest is invalid' using errcode = '22023';
  end if;
  v_claim_token := gen_random_uuid();
  insert into public.property_revision_publications(
    property_id, revision_id, status, claim_token, claim_expires_at,
    attempt_count, media_manifest, updated_at
  ) values (
    p_property_id, p_revision_id, 'PUBLISHING', v_claim_token, now() + interval '10 minutes',
    1, v_manifest, now()
  )
  on conflict (property_id, revision_id) do update set
    status = 'PUBLISHING',
    claim_token = excluded.claim_token,
    claim_expires_at = excluded.claim_expires_at,
    attempt_count = public.property_revision_publications.attempt_count + 1,
    media_manifest = excluded.media_manifest,
    published_media = '[]'::jsonb,
    last_error_code = null,
    last_error_message = null,
    updated_at = now();
  return jsonb_build_object(
    'status', 'CLAIMED',
    'propertyId', p_property_id,
    'revisionId', p_revision_id,
    'claimToken', v_claim_token,
    'expectedBaseRevisionId', v_revision.base_revision_id,
    'manifest', v_manifest
  );
end;
$$;

create or replace function public.service_fail_property_revision_publication(
  p_property_id uuid,
  p_revision_id uuid,
  p_claim_token uuid,
  p_error_code text,
  p_error_message text
)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Service role required' using errcode = '42501';
  end if;
  update public.property_revision_publications
  set status = 'FAILED',
      claim_token = null,
      claim_expires_at = null,
      last_error_code = left(p_error_code, 100),
      last_error_message = left(p_error_message, 1000),
      updated_at = now()
  where property_id = p_property_id
    and revision_id = p_revision_id
    and claim_token = p_claim_token
    and status = 'PUBLISHING';
  if not found then
    raise exception 'Publication claim is stale' using errcode = '40001';
  end if;
end;
$$;

create or replace function public.service_get_property_revision_publication(
  p_property_id uuid,
  p_revision_id uuid
)
returns jsonb
language sql
stable
security definer
set search_path = pg_catalog, public, auth
as $$
  select jsonb_build_object(
    'status', pub.status,
    'claimExpiresAt', pub.claim_expires_at,
    'attemptCount', pub.attempt_count,
    'publishedMedia', pub.published_media,
    'lastErrorCode', pub.last_error_code,
    'lastErrorMessage', pub.last_error_message
  )
  from public.property_revision_publications pub
  where pub.property_id = p_property_id and pub.revision_id = p_revision_id;
$$;

create or replace function public.service_complete_property_revision_publication(
  p_admin_user_id uuid,
  p_admin_aal text,
  p_property_id uuid,
  p_revision_id uuid,
  p_claim_token uuid,
  p_media_urls jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_property public.properties;
  v_revision public.property_revisions;
  v_publication public.property_revision_publications;
  v_owner_id uuid;
  v_media jsonb;
  v_changed_count integer;
  v_media_count integer;
begin
  if coalesce(auth.role(), '') <> 'service_role'
    or p_admin_user_id is null
    or p_admin_aal is distinct from 'aal2'
    or p_media_urls is null or jsonb_typeof(p_media_urls) <> 'array'
    or not exists (
      select 1 from public.user_roles r
      join public.profiles p on p.id = r.user_id
      where r.user_id = p_admin_user_id and r.role = 'SUPER_ADMIN'
        and p.registration_status = 'COMPLETED' and p.account_status = 'ACTIVE'
    ) then
    raise exception 'Active AAL2 Super Admin required' using errcode = '42501';
  end if;
  select p.* into v_property
  from public.properties p
  where p.id = p_property_id and p.deleted_at is null
  for update;
  select * into v_revision
  from public.property_revisions r
  where r.id = p_revision_id and r.property_id = p_property_id
  for update;
  select * into v_publication
  from public.property_revision_publications pub
  where pub.property_id = p_property_id and pub.revision_id = p_revision_id
  for update;
  if not found or v_property.pending_revision_id is distinct from v_revision.id
    or v_publication.status <> 'PUBLISHING'
    or v_publication.claim_token is distinct from p_claim_token
    or v_publication.claim_expires_at <= now() then
    raise exception 'Publication claim is stale' using errcode = '40001';
  end if;
  select count(*) into v_changed_count
  from public.property_revision_photos rp
  where rp.revision_id = p_revision_id and rp.relation_role in ('ADDED','REPLACEMENT');
  select count(*) into v_media_count
  from jsonb_array_elements(p_media_urls);
  if v_media_count <> v_changed_count then
    raise exception 'Published media manifest is incomplete' using errcode = '22023';
  end if;
  for v_media in select value from jsonb_array_elements(p_media_urls)
  loop
    if jsonb_typeof(v_media) <> 'object'
      or coalesce(v_media ->> 'photo_id', '') !~ '^[0-9a-f-]{36}$'
      or coalesce(v_media ->> 'public_object_key', '') = ''
      or coalesce(v_media ->> 'media_url', '') !~ '^https://' then
      raise exception 'Published media metadata is invalid' using errcode = '22023';
    end if;
    if not exists (
      select 1
      from public.property_revision_photos rp
      where rp.revision_id = p_revision_id
        and rp.photo_id = (v_media ->> 'photo_id')::uuid
        and rp.relation_role in ('ADDED','REPLACEMENT')
    ) then
      raise exception 'Published media is not in the submitted manifest' using errcode = '22023';
    end if;
  end loop;

  for v_media in select value from jsonb_array_elements(p_media_urls)
  loop
    update public.property_photos
    set public_object_key = v_media ->> 'public_object_key',
        media_url = v_media ->> 'media_url'
    where id = (v_media ->> 'photo_id')::uuid
      and property_id = p_property_id;
    update public.property_revision_photos
    set public_object_key = v_media ->> 'public_object_key',
        media_url = v_media ->> 'media_url'
    where revision_id = p_revision_id
      and photo_id = (v_media ->> 'photo_id')::uuid;
  end loop;

  update public.property_revision_photos rp
  set public_object_key = ph.public_object_key,
      media_url = ph.media_url
  from public.property_photos ph
  where rp.revision_id = p_revision_id
    and rp.photo_id = ph.id
    and rp.relation_role = 'UNCHANGED';

  select p.owner_id into v_owner_id
  from public.properties p
  where p.id = p_property_id;
  perform set_config('request.jwt.claim.sub', v_owner_id::text, true);
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  update public.properties
  set approval_status = 'DRAFT',
      listing_status = 'NOT_LISTED',
      publication_status = 'NOT_PUBLISHED'
  where id = p_property_id;
  perform public.owner_save_property_draft_v5(
    p_property_id,
    v_revision.id,
    v_revision.snapshot
  );

  update public.property_revisions
  set status = 'APPROVED',
      reviewed_at = now(),
      reviewed_by = p_admin_user_id,
      review_reason = null,
      updated_at = now()
  where id = p_revision_id;
  update public.properties
  set approved_revision_id = p_revision_id,
      pending_revision_id = null,
      approval_status = 'APPROVED',
      listing_status = 'PUBLISHED',
      publication_status = 'PUBLISHED',
      approved_at = now()
  where id = p_property_id;
  update public.property_locations
  set verification_status = 'VERIFIED',
      verified_at = now(),
      verified_by = p_admin_user_id
  where property_id = p_property_id;
  update public.property_verification_requests
  set review_status = 'APPROVED',
      reviewed_by = p_admin_user_id,
      reviewed_at = now()
  where property_id = p_property_id
    and submission_version = v_revision.revision_number;
  update public.property_revision_publications
  set status = 'PUBLISHED',
      claim_token = null,
      claim_expires_at = null,
      published_media = p_media_urls,
      updated_at = now()
  where property_id = p_property_id and revision_id = p_revision_id;
  insert into public.property_status_history(
    property_id, actor_user_id, action_type, previous_status, new_status
  ) values (
    p_property_id, p_admin_user_id, 'REVISION_APPROVED',
    v_revision.status, 'APPROVED'
  );
  return jsonb_build_object(
    'propertyId', p_property_id,
    'revisionId', p_revision_id,
    'status', 'APPROVED'
  );
end;
$$;

create or replace function public.admin_list_property_revisions_v2(
  p_limit integer default 20,
  p_offset integer default 0,
  p_search text default null,
  p_status text default null,
  p_request_type text default null,
  p_city text default null,
  p_category text default null
)
returns jsonb
language plpgsql
security definer
stable
set search_path = pg_catalog, public, auth
as $$
declare
  v_result jsonb;
begin
  v_result := public.admin_list_property_revisions(
    p_limit, p_offset, p_search, p_status, p_request_type, p_city, p_category
  );
  return jsonb_build_object(
    'items', coalesce((
      select jsonb_agg(
        e.item || jsonb_build_object(
          'photos', coalesce((
            select jsonb_agg(jsonb_build_object(
              'id', ph.id,
              'mediaUrl', ph.media_url,
              'sortOrder', rp.sort_order,
              'isCover', rp.is_cover
            ) order by rp.sort_order, rp.photo_id)
            from public.property_revision_photos rp
            join public.property_photos ph on ph.id = rp.photo_id
            where rp.revision_id = (e.item ->> 'revisionId')::uuid
              and rp.is_cover
              and ph.upload_status = 'VERIFIED'
              and ph.media_url is not null
          ), '[]'::jsonb)
        )
        order by e.ordinality
      )
      from jsonb_array_elements(coalesce(v_result -> 'items', '[]'::jsonb))
        with ordinality as e(item, ordinality)
    ), '[]'::jsonb),
    'totalCount', coalesce(v_result -> 'totalCount', '0'::jsonb)
  );
end;
$$;

create or replace function public.get_public_property_listings_v4(
  p_limit integer default 24,
  p_offset integer default 0,
  p_search text default null,
  p_city text default null,
  p_locality text default null,
  p_category text default null,
  p_amenity_code text default null,
  p_food_available boolean default null,
  p_food_type text default null,
  p_nearby_facility_code text default null,
  p_nearby_distance_code text default null
)
returns jsonb
language plpgsql
security definer
stable
set search_path = pg_catalog, public
as $$
declare
  v_result jsonb;
begin
  v_result := public.get_public_property_listings_v3(
    p_limit, p_offset, p_search, p_city, p_locality, p_category,
    p_amenity_code, p_food_available, p_food_type,
    p_nearby_facility_code, p_nearby_distance_code
  );
  return jsonb_build_object(
    'items', coalesce((
      select jsonb_agg(
        e.item || jsonb_build_object(
          'photos', coalesce((
            select jsonb_agg(jsonb_build_object(
              'id', ph.id,
              'mediaUrl', ph.media_url,
              'sortOrder', rp.sort_order,
              'isCover', rp.is_cover
            ) order by rp.sort_order, rp.photo_id)
            from public.properties p
            join public.property_revision_photos rp on rp.revision_id = p.approved_revision_id
            join public.property_photos ph on ph.id = rp.photo_id
            where p.id = (e.item ->> 'id')::uuid
              and ph.upload_status = 'VERIFIED'
              and ph.media_url is not null
              and ph.public_object_key = ph.object_key
          ), '[]'::jsonb)
        )
        order by e.ordinality
      )
      from jsonb_array_elements(coalesce(v_result -> 'items', '[]'::jsonb))
        with ordinality as e(item, ordinality)
    ), '[]'::jsonb),
    'totalCount', coalesce(v_result -> 'totalCount', '0'::jsonb)
  );
end;
$$;

create or replace function public.get_public_property_listings_v3(
  p_limit integer default 24,
  p_offset integer default 0,
  p_search text default null,
  p_city text default null,
  p_locality text default null,
  p_category text default null,
  p_amenity_code text default null,
  p_food_available boolean default null,
  p_food_type text default null,
  p_nearby_facility_code text default null,
  p_nearby_distance_code text default null
)
returns jsonb
language plpgsql
security definer
stable
set search_path = pg_catalog, public
as $$
declare
  v_result jsonb;
begin
  if p_limit is null or p_offset is null or p_limit not between 1 and 50 or p_offset < 0 then
    raise exception 'Invalid pagination' using errcode = '22023';
  end if;
  select jsonb_build_object(
    'items', coalesce(jsonb_agg(q.item order by q.property_name, q.id), '[]'::jsonb),
    'totalCount', (
      select count(*)
      from public.properties p
      join public.property_revisions r on r.id = p.approved_revision_id
      join public.property_locations l on l.property_id = p.id
      join public.profiles owner_profile on owner_profile.id = p.owner_id
      where p.deleted_at is null
        and p.approval_status = 'APPROVED'
        and p.listing_status = 'PUBLISHED'
        and l.verification_status = 'VERIFIED'
        and r.status = 'APPROVED'
        and owner_profile.registration_status = 'COMPLETED'
        and owner_profile.account_status = 'ACTIVE'
        and (p_city is null or r.snapshot -> 'location' ->> 'city' ilike p_city)
        and (p_locality is null or r.snapshot -> 'location' ->> 'locality' ilike p_locality)
        and (p_category is null or r.snapshot ->> 'property_category' = p_category)
        and (p_search is null or concat_ws(' ', r.snapshot ->> 'property_name',
          r.snapshot -> 'location' ->> 'city', r.snapshot -> 'location' ->> 'locality')
          ilike '%' || left(p_search, 100) || '%')
        and (p_amenity_code is null or r.snapshot -> 'amenity_codes' @> jsonb_build_array(p_amenity_code))
        and (p_food_available is null or coalesce(
          (r.snapshot -> 'food' ->> 'food_available')::boolean,
          (r.snapshot -> 'food' ->> 'foodAvailable')::boolean,
          false
        ) = p_food_available)
        and (p_food_type is null or coalesce(
          r.snapshot -> 'food' ->> 'food_type',
          r.snapshot -> 'food' ->> 'foodType'
        ) = p_food_type)
        and (p_nearby_facility_code is null or exists (
          select 1
          from jsonb_array_elements(coalesce(
            r.snapshot -> 'nearby_facilities',
            r.snapshot -> 'nearbyFacilities',
            '[]'::jsonb
          )) n
          where coalesce(n ->> 'facility_code', n ->> 'facilityCode') = p_nearby_facility_code
            and (p_nearby_distance_code is null or coalesce(
              n ->> 'distance_code', n ->> 'distanceCode'
            ) = p_nearby_distance_code)
        ))
    )
  ) into v_result
  from (
    select p.id, r.snapshot ->> 'property_name' as property_name,
      jsonb_build_object(
        'id', p.id,
        'propertyCode', p.property_code,
        'propertyName', r.snapshot ->> 'property_name',
        'propertyCategory', r.snapshot ->> 'property_category',
        'description', r.snapshot ->> 'description',
        'location', jsonb_build_object(
          'state', r.snapshot -> 'location' ->> 'state',
          'city', r.snapshot -> 'location' ->> 'city',
          'locality', r.snapshot -> 'location' ->> 'locality',
          'completeAddress', r.snapshot -> 'location' ->> 'complete_address',
          'pinCode', r.snapshot -> 'location' ->> 'pin_code',
          'landmark', r.snapshot -> 'location' ->> 'landmark',
          'latitude', (r.snapshot -> 'location' ->> 'latitude')::double precision,
          'longitude', (r.snapshot -> 'location' ->> 'longitude')::double precision
        ),
        'amenities', (
          select coalesce(jsonb_agg(jsonb_build_object('code', am.amenity_code, 'name', am.amenity_name)
            order by am.display_order), '[]'::jsonb)
          from public.amenities_master am
          where am.amenity_code in (
            select value from jsonb_array_elements_text(r.snapshot -> 'amenity_codes')
          ) and am.is_active
        ),
        'food', jsonb_build_object(
          'foodAvailable', coalesce(
            (r.snapshot -> 'food' ->> 'food_available')::boolean,
            (r.snapshot -> 'food' ->> 'foodAvailable')::boolean,
            false
          ),
          'vegetarianAvailable', coalesce(
            (r.snapshot -> 'food' ->> 'vegetarian_available')::boolean,
            (r.snapshot -> 'food' ->> 'vegetarianAvailable')::boolean,
            false
          ),
          'nonVegetarianAvailable', coalesce(
            (r.snapshot -> 'food' ->> 'non_vegetarian_available')::boolean,
            (r.snapshot -> 'food' ->> 'nonVegetarianAvailable')::boolean,
            false
          ),
          'foodCarriageAvailable', coalesce(
            (r.snapshot -> 'food' ->> 'food_carriage_available')::boolean,
            (r.snapshot -> 'food' ->> 'foodCarriageAvailable')::boolean,
            false
          ),
          'selfCookingAvailable', coalesce(
            (r.snapshot -> 'food' ->> 'self_cooking_available')::boolean,
            (r.snapshot -> 'food' ->> 'selfCookingAvailable')::boolean,
            false
          )
        ),
        'photos', (
          select coalesce(jsonb_agg(jsonb_build_object(
            'id', ph.id, 'mediaUrl', ph.media_url,
            'sortOrder', ph.sort_order, 'isCover', ph.is_cover
          ) order by ph.sort_order), '[]'::jsonb)
          from public.property_photos ph
          where ph.property_id = p.id and ph.upload_status = 'VERIFIED'
            and ph.media_url is not null and ph.public_object_key = ph.object_key
        )
      ) as item
    from public.properties p
    join public.property_revisions r on r.id = p.approved_revision_id
    join public.property_locations l on l.property_id = p.id
    join public.profiles owner_profile on owner_profile.id = p.owner_id
    where p.deleted_at is null
      and p.approval_status = 'APPROVED'
      and p.listing_status = 'PUBLISHED'
      and l.verification_status = 'VERIFIED'
      and r.status = 'APPROVED'
      and owner_profile.registration_status = 'COMPLETED'
      and owner_profile.account_status = 'ACTIVE'
      and (p_city is null or r.snapshot -> 'location' ->> 'city' ilike p_city)
      and (p_locality is null or r.snapshot -> 'location' ->> 'locality' ilike p_locality)
      and (p_category is null or r.snapshot ->> 'property_category' = p_category)
      and (p_search is null or concat_ws(' ', r.snapshot ->> 'property_name',
        r.snapshot -> 'location' ->> 'city', r.snapshot -> 'location' ->> 'locality')
        ilike '%' || left(p_search, 100) || '%')
      and (p_amenity_code is null or r.snapshot -> 'amenity_codes' @> jsonb_build_array(p_amenity_code))
      and (p_food_available is null or coalesce(
        (r.snapshot -> 'food' ->> 'food_available')::boolean,
        (r.snapshot -> 'food' ->> 'foodAvailable')::boolean,
        false
      ) = p_food_available)
      and (p_food_type is null or coalesce(
        r.snapshot -> 'food' ->> 'food_type',
        r.snapshot -> 'food' ->> 'foodType'
      ) = p_food_type)
      and (p_nearby_facility_code is null or exists (
        select 1
        from jsonb_array_elements(coalesce(
          r.snapshot -> 'nearby_facilities',
          r.snapshot -> 'nearbyFacilities',
          '[]'::jsonb
        )) n
        where coalesce(n ->> 'facility_code', n ->> 'facilityCode') = p_nearby_facility_code
          and (p_nearby_distance_code is null or coalesce(
            n ->> 'distance_code', n ->> 'distanceCode'
          ) = p_nearby_distance_code)
      ))
    order by r.snapshot ->> 'property_name', p.id
    limit p_limit offset p_offset
  ) q;
  return coalesce(v_result, jsonb_build_object('items', '[]'::jsonb, 'totalCount', 0));
end;
$$;

create or replace function public.get_public_property_detail_v4(p_property_id uuid)
returns jsonb
language plpgsql
security definer
stable
set search_path = pg_catalog, public
as $$
declare
  v_result jsonb;
begin
  v_result := public.get_public_property_detail_v3(p_property_id);
  if v_result is null then return null; end if;
  return v_result || jsonb_build_object(
    'photos', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', ph.id,
        'mediaUrl', ph.media_url,
        'sortOrder', rp.sort_order,
        'isCover', rp.is_cover
      ) order by rp.sort_order, rp.photo_id)
      from public.properties p
      join public.property_revision_photos rp on rp.revision_id = p.approved_revision_id
      join public.property_photos ph on ph.id = rp.photo_id
      where p.id = p_property_id
        and ph.upload_status = 'VERIFIED'
        and ph.media_url is not null
        and ph.public_object_key = ph.object_key
    ), '[]'::jsonb)
  );
end;
$$;

create or replace function public.admin_review_property_revision_v1(
  p_property_id uuid,
  p_revision_id uuid,
  p_decision text,
  p_reason text default null
)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_user_id uuid := auth.uid();
  v_property public.properties;
  v_revision public.property_revisions;
begin
  if v_user_id is null or coalesce(auth.jwt() ->> 'aal', '') <> 'aal2'
    or not exists (
      select 1 from public.user_roles r
      join public.profiles p on p.id = r.user_id
      where r.user_id = v_user_id and r.role = 'SUPER_ADMIN'
        and p.registration_status = 'COMPLETED' and p.account_status = 'ACTIVE'
    ) then
    raise exception 'Active AAL2 Super Admin required' using errcode = '42501';
  end if;
  if p_decision = 'APPROVE' then
    raise exception 'Use the publication RPC for approval' using errcode = 'P0001';
  end if;
  if p_decision not in ('UNDER_REVIEW','CORRECTIONS_REQUIRED','REJECTED')
    or p_decision in ('CORRECTIONS_REQUIRED','REJECTED')
      and char_length(btrim(coalesce(p_reason,''))) not between 1 and 2000 then
    raise exception 'Review decision is invalid' using errcode = '22023';
  end if;
  select p.* into v_property
  from public.properties p
  where p.id = p_property_id and p.deleted_at is null
  for update;
  select * into v_revision
  from public.property_revisions r
  where r.id = p_revision_id and r.property_id = p_property_id
    and r.status in ('PENDING_APPROVAL','UNDER_REVIEW','CORRECTIONS_REQUIRED')
  for update;
  if not found or v_property.pending_revision_id is distinct from v_revision.id then
    raise exception 'Revision is no longer pending' using errcode = '40001';
  end if;
  update public.property_revisions
  set status = case p_decision
        when 'UNDER_REVIEW' then 'UNDER_REVIEW'
        when 'CORRECTIONS_REQUIRED' then 'CORRECTIONS_REQUIRED'
        else 'REJECTED'
      end,
      reviewed_at = now(),
      reviewed_by = v_user_id,
      review_reason = nullif(btrim(p_reason), ''),
      updated_at = now()
  where id = v_revision.id;
  if p_decision <> 'UNDER_REVIEW' then
    update public.properties
    set pending_revision_id = null,
        approval_status = case
          when v_revision.request_type = 'NEW_PROPERTY' and p_decision = 'CORRECTIONS_REQUIRED'
            then 'CORRECTIONS_REQUIRED'
          when v_revision.request_type = 'NEW_PROPERTY' and p_decision = 'REJECTED'
            then 'REJECTED'
          else approval_status
        end,
        listing_status = case
          when v_revision.request_type = 'NEW_PROPERTY' then 'NOT_LISTED'
          else listing_status
        end
    where id = p_property_id;
  end if;
  update public.property_verification_requests
  set review_status = p_decision,
      reviewed_by = v_user_id,
      reviewed_at = now(),
      review_reason = case when p_decision = 'REJECTED' then nullif(btrim(p_reason), '') else review_reason end,
      correction_notes = case when p_decision = 'CORRECTIONS_REQUIRED' then nullif(btrim(p_reason), '') else correction_notes end
  where property_id = p_property_id
    and submission_version = v_revision.revision_number;
  insert into public.property_status_history(
    property_id, actor_user_id, action_type, previous_status, new_status, reason
  ) values (
    p_property_id, v_user_id, p_decision,
    v_revision.status,
    case p_decision
      when 'UNDER_REVIEW' then 'UNDER_REVIEW'
      when 'CORRECTIONS_REQUIRED' then 'CORRECTIONS_REQUIRED'
      else 'REJECTED'
    end,
    nullif(btrim(p_reason), '')
  );
end;
$$;

insert into public.property_revisions(
  property_id, revision_number, base_revision_id, request_type,
  status, snapshot, submitted_at, reviewed_at
)
select
  p.id,
  greatest(p.current_submission_version, 1),
  null,
  'NEW_PROPERTY',
  'APPROVED',
  jsonb_build_object(
    'property_name', p.property_name,
    'property_category', p.property_category,
    'accommodation_type', p.accommodation_type,
    'established_year', p.established_year,
    'managed_by', p.managed_by,
    'contact_person_name', p.contact_person_name,
    'primary_mobile', p.primary_mobile,
    'alternate_mobile', p.alternate_mobile,
    'whatsapp_contact', p.whatsapp_contact,
    'preferred_contact_hours', p.preferred_contact_hours,
    'property_visiting_hours', p.property_visiting_hours,
    'description', p.description,
    'amenity_codes', coalesce((
      select jsonb_agg(am.amenity_code order by am.display_order)
      from public.property_amenities pa
      join public.amenities_master am on am.id = pa.amenity_id
      where pa.property_id = p.id
    ), '[]'::jsonb),
    'amenity_settings', public.property_amenity_settings_payload(p.id),
    'service_timings', public.property_service_timings_payload(p.id),
    'photo_manifest', coalesce((
      select jsonb_agg(jsonb_build_object(
        'photoId', ph.id,
        'sortOrder', ph.sort_order,
        'isCover', ph.is_cover,
        'relationRole', 'UNCHANGED'
      ) order by ph.sort_order, ph.id)
      from public.property_photos ph
      where ph.property_id = p.id and ph.upload_status = 'VERIFIED'
    ), '[]'::jsonb)
  )
  || public.property_registration_payload(p.id)
  || public.property_food_payload(p.id)
  || jsonb_build_object(
    'rules', public.property_rules_payload(p.id)
  ),
  coalesce(p.approved_at, p.created_at),
  p.approved_at
from public.properties p
where p.approval_status = 'APPROVED'
  and p.approved_revision_id is null
  and not exists (
    select 1 from public.property_revisions r
    where r.property_id = p.id and r.status = 'APPROVED'
  );

update public.properties p
set approved_revision_id = r.id
from public.property_revisions r
where r.property_id = p.id
  and r.status = 'APPROVED'
  and p.approved_revision_id is null;

insert into public.property_revision_photos(
  revision_id, photo_id, relation_role, sort_order, is_cover,
  public_object_key, media_url
)
select r.id, ph.id, 'UNCHANGED', ph.sort_order, ph.is_cover,
       ph.public_object_key, ph.media_url
from public.property_revisions r
join public.properties p on p.id = r.property_id
join public.property_photos ph on ph.property_id = p.id
where r.status = 'APPROVED'
  and r.request_type = 'NEW_PROPERTY'
  and p.approved_revision_id = r.id
  and ph.upload_status = 'VERIFIED'
  and not exists (
    select 1 from public.property_revision_photos rp
    where rp.revision_id = r.id and rp.photo_id = ph.id
  );

insert into public.property_revision_publications(
  property_id, revision_id, status, attempt_count,
  media_manifest, published_media, updated_at
)
select p.id, r.id, 'PUBLISHED', 0,
       coalesce((
         select jsonb_agg(jsonb_build_object(
           'photoId', ph.id,
           'objectKey', ph.object_key,
           'contentType', ph.content_type,
           'fileSizeBytes', ph.file_size_bytes,
           'imageWidth', ph.image_width,
           'imageHeight', ph.image_height,
           'checksum', ph.checksum,
           'sortOrder', rp.sort_order,
           'isCover', rp.is_cover,
           'relationRole', rp.relation_role,
           'isChanged', false,
           'publicObjectKey', ph.public_object_key,
           'mediaUrl', ph.media_url
         ) order by rp.sort_order, rp.photo_id)
         from public.property_revision_photos rp
         join public.property_photos ph on ph.id = rp.photo_id
         where rp.revision_id = r.id
       ), '[]'::jsonb),
       coalesce((
         select jsonb_agg(jsonb_build_object(
           'photo_id', ph.id,
           'public_object_key', ph.public_object_key,
           'media_url', ph.media_url
         ) order by rp.sort_order, rp.photo_id)
         from public.property_revision_photos rp
         join public.property_photos ph on ph.id = rp.photo_id
         where rp.revision_id = r.id
       ), '[]'::jsonb),
       now()
from public.properties p
join public.property_revisions r on r.id = p.approved_revision_id
where r.status = 'APPROVED'
  and not exists (
    select 1 from public.property_revision_publications pub
    where pub.property_id = p.id and pub.revision_id = r.id
  );

revoke all on function public.submit_property_revision_v6(uuid) from public, anon;
revoke all on function public.admin_list_property_revisions_v2(integer,integer,text,text,text,text,text) from public, anon;
revoke all on function public.get_public_property_listings_v4(integer,integer,text,text,text,text,text,boolean,text,text,text) from public;
revoke all on function public.get_public_property_detail_v4(uuid) from public;
revoke all on function public.admin_review_property_revision_v1(uuid,uuid,text,text) from public, anon;
revoke all on function public.admin_get_property_revision_details_v2(uuid,uuid) from public, anon;
revoke all on function public.service_begin_property_revision_publication(uuid,text,uuid,uuid) from public, anon, authenticated;
revoke all on function public.service_fail_property_revision_publication(uuid,uuid,uuid,text,text) from public, anon, authenticated;
revoke all on function public.service_get_property_revision_publication(uuid,uuid) from public, anon, authenticated;
revoke all on function public.service_complete_property_revision_publication(uuid,text,uuid,uuid,uuid,jsonb) from public, anon, authenticated;

grant execute on function public.submit_property_revision_v6(uuid) to authenticated;
grant execute on function public.admin_list_property_revisions_v2(integer,integer,text,text,text,text,text) to authenticated;
grant execute on function public.get_public_property_listings_v4(integer,integer,text,text,text,text,text,boolean,text,text,text) to anon, authenticated;
grant execute on function public.get_public_property_detail_v4(uuid) to anon, authenticated;
grant execute on function public.admin_review_property_revision_v1(uuid,uuid,text,text) to authenticated;
grant execute on function public.admin_get_property_revision_details_v2(uuid,uuid) to authenticated;
grant execute on function public.service_begin_property_revision_publication(uuid,text,uuid,uuid) to service_role;
grant execute on function public.service_fail_property_revision_publication(uuid,uuid,uuid,text,text) to service_role;
grant execute on function public.service_get_property_revision_publication(uuid,uuid) to service_role;
grant execute on function public.service_complete_property_revision_publication(uuid,text,uuid,uuid,uuid,jsonb) to service_role;

notify pgrst, 'reload schema';
commit;
