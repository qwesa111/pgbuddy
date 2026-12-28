begin;

-- M40: stay-verified reviews, owner responses, public aggregates and moderation.

create table public.property_reviews (
  id uuid primary key default gen_random_uuid(),
  property_id uuid not null references public.properties(id) on delete cascade,
  tenant_user_id uuid not null references public.profiles(id) on delete cascade,
  verified_stay_id uuid not null references public.tenant_stays(id) on delete cascade,
  overall_rating smallint not null check (overall_rating between 1 and 5),
  title text,
  review_text text,
  is_anonymous boolean not null default false,
  publication_status text not null default 'PUBLISHED'
    check (publication_status in ('PUBLISHED','RESTRICTED','DELETED')),
  request_key uuid not null,
  last_payload_hash text not null,
  revision_number integer not null default 1 check (revision_number > 0),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  edited_at timestamptz,
  deleted_at timestamptz,
  constraint property_reviews_title_length
    check (title is null or char_length(title) <= 100),
  constraint property_reviews_text_length
    check (review_text is null or char_length(review_text) <= 2000),
  constraint property_reviews_deleted_state
    check ((publication_status = 'DELETED') = (deleted_at is not null)),
  unique (tenant_user_id, request_key)
);

create unique index property_reviews_one_active_per_tenant_property
  on public.property_reviews(tenant_user_id, property_id)
  where deleted_at is null;
create index property_reviews_public_property_page
  on public.property_reviews(property_id, created_at desc, id)
  where publication_status = 'PUBLISHED' and deleted_at is null;
create index property_reviews_public_property_rating_page
  on public.property_reviews(property_id, overall_rating, created_at desc, id)
  where publication_status = 'PUBLISHED' and deleted_at is null;
create index property_reviews_author_page
  on public.property_reviews(tenant_user_id, created_at desc, id);
create index property_reviews_moderation_page
  on public.property_reviews(publication_status, created_at desc, id)
  where deleted_at is null;

create table public.property_review_category_ratings (
  review_id uuid not null references public.property_reviews(id) on delete cascade,
  category_code text not null check (category_code in (
    'FOOD_QUALITY','CLEANLINESS','MAINTENANCE','OWNER_BEHAVIOUR',
    'ROOM_FACILITIES','SAFETY_SECURITY','VALUE_FOR_MONEY','WIFI_UTILITIES'
  )),
  rating smallint not null check (rating between 1 and 5),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (review_id, category_code)
);
create index property_review_category_ratings_code_rating
  on public.property_review_category_ratings(category_code, rating, review_id);

create table public.property_review_media (
  id uuid primary key default gen_random_uuid(),
  review_id uuid references public.property_reviews(id) on delete set null,
  created_by uuid references public.profiles(id) on delete set null,
  bucket_name text not null,
  upload_key text not null unique,
  object_key text not null unique,
  content_type text not null check (content_type in ('image/jpeg','image/png','image/webp')),
  file_size_bytes bigint not null check (file_size_bytes between 1 and 5242880),
  checksum text,
  sort_order smallint not null default 0 check (sort_order between 0 and 3),
  upload_status text not null default 'PENDING'
    check (upload_status in ('PENDING','FINALIZING','VERIFIED','FAILED','DELETED')),
  moderation_status text not null default 'PENDING'
    check (moderation_status in ('PENDING','APPROVED','RESTRICTED','DELETED')),
  upload_expires_at timestamptz not null,
  finalization_token uuid,
  finalization_expires_at timestamptz,
  upload_cleanup_completed_at timestamptz,
  created_at timestamptz not null default now(),
  verified_at timestamptz,
  deleted_at timestamptz,
  cleanup_claimed_at timestamptz,
  cleanup_claim_token uuid,
  cleanup_completed_at timestamptz,
  constraint property_review_media_deleted_state
    check ((upload_status = 'DELETED') = (deleted_at is not null))
);
create index property_review_media_review_order
  on public.property_review_media(review_id, sort_order, id)
  where upload_status = 'VERIFIED' and moderation_status = 'APPROVED' and deleted_at is null;
create index property_review_media_cleanup
  on public.property_review_media(upload_expires_at, id)
  where upload_status in ('PENDING','FINALIZING','FAILED','DELETED')
    or (upload_status='VERIFIED' and upload_cleanup_completed_at is null);
create index property_review_media_finalization_expiry
  on public.property_review_media(finalization_expires_at, id)
  where upload_status='FINALIZING';

create table public.property_review_responses (
  id uuid primary key default gen_random_uuid(),
  review_id uuid not null references public.property_reviews(id) on delete cascade,
  owner_user_id uuid not null references public.profiles(id) on delete cascade,
  response_text text not null check (
    (deleted_at is not null and response_text = '')
    or (deleted_at is null and char_length(btrim(response_text)) between 1 and 1000)
  ),
  review_revision_number integer not null check (review_revision_number > 0),
  publication_status text not null default 'PUBLISHED'
    check (publication_status in ('PUBLISHED','RESTRICTED','DELETED')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  deleted_at timestamptz,
  constraint property_review_responses_deleted_state
    check ((publication_status = 'DELETED') = (deleted_at is not null))
);
create unique index property_review_responses_one_active_per_review
  on public.property_review_responses(review_id)
  where deleted_at is null;
create index property_review_responses_owner_page
  on public.property_review_responses(owner_user_id, updated_at desc, id)
  where deleted_at is null;

create table public.property_review_helpful_votes (
  review_id uuid not null references public.property_reviews(id) on delete cascade,
  voter_user_id uuid not null references public.profiles(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (review_id, voter_user_id)
);
create index property_review_helpful_votes_voter
  on public.property_review_helpful_votes(voter_user_id, created_at desc);

create table public.property_review_reports (
  id uuid primary key default gen_random_uuid(),
  review_id uuid references public.property_reviews(id) on delete set null,
  response_id uuid references public.property_review_responses(id) on delete set null,
  target_type text not null check (target_type in ('REVIEW','RESPONSE')),
  target_id uuid not null,
  reported_by uuid references public.profiles(id) on delete set null,
  reason_code text not null check (reason_code in (
    'SPAM','ABUSIVE_LANGUAGE','HARASSMENT','PERSONAL_INFORMATION',
    'INAPPROPRIATE_PHOTOS','SUSPECTED_FRAUD','UNRELATED_CONTENT','OTHER'
  )),
  explanation text check (explanation is null or char_length(explanation) <= 500),
  status text not null default 'OPEN' check (status in ('OPEN','DISMISSED','ACTIONED')),
  reviewed_by uuid references public.profiles(id) on delete set null,
  resolution_reason text,
  created_at timestamptz not null default now(),
  resolved_at timestamptz,
  constraint property_review_reports_resolution
    check ((status = 'OPEN' and reviewed_by is null and resolved_at is null)
      or (status <> 'OPEN' and resolved_at is not null)),
  constraint property_review_reports_resolution_reason
    check (resolution_reason is null or char_length(btrim(resolution_reason)) between 1 and 1000),
  constraint property_review_reports_target_relation
    check (
      (target_type='REVIEW' and response_id is null
        and (review_id is null or target_id=review_id))
      or (target_type='RESPONSE' and (response_id is null or target_id=response_id))
    )
);
create unique index property_review_reports_one_open_target_per_reporter
  on public.property_review_reports(reported_by, target_type, target_id)
  where reported_by is not null and status='OPEN';
create index property_review_reports_queue
  on public.property_review_reports(status, created_at, id);
create index property_review_reports_open_review
  on public.property_review_reports(review_id, id)
  where status='OPEN';

create table public.property_review_audit_events (
  id bigint generated always as identity primary key,
  review_id uuid references public.property_reviews(id) on delete set null,
  actor_user_id uuid references public.profiles(id) on delete set null,
  event_type text not null check (char_length(event_type) between 1 and 80),
  previous_values jsonb not null default '{}'::jsonb check (jsonb_typeof(previous_values) = 'object'),
  updated_values jsonb not null default '{}'::jsonb check (jsonb_typeof(updated_values) = 'object'),
  reason text,
  created_at timestamptz not null default now()
);
create index property_review_audit_review_page
  on public.property_review_audit_events(review_id, created_at desc, id);
create index property_review_audit_event_page
  on public.property_review_audit_events(event_type, created_at desc, id);

alter table public.property_reviews enable row level security;
alter table public.property_review_category_ratings enable row level security;
alter table public.property_review_media enable row level security;
alter table public.property_review_responses enable row level security;
alter table public.property_review_helpful_votes enable row level security;
alter table public.property_review_reports enable row level security;
alter table public.property_review_audit_events enable row level security;

revoke all on public.property_reviews, public.property_review_category_ratings,
  public.property_review_media, public.property_review_responses,
  public.property_review_helpful_votes, public.property_review_reports,
  public.property_review_audit_events from public, anon, authenticated;
grant all on public.property_reviews, public.property_review_category_ratings,
  public.property_review_media, public.property_review_responses,
  public.property_review_helpful_votes, public.property_review_reports,
  public.property_review_audit_events to service_role;

create or replace function public._property_review_audit_immutable_v1()
returns trigger
language plpgsql
set search_path = pg_catalog, public
as $$
begin
  if tg_op = 'UPDATE'
    and new.id = old.id
    and new.event_type = old.event_type
    and new.previous_values = old.previous_values
    and new.updated_values = old.updated_values
    and new.reason is not distinct from old.reason
    and new.created_at = old.created_at
    and (new.review_id is distinct from old.review_id
      or new.actor_user_id is distinct from old.actor_user_id)
    and (
      new.review_id is not distinct from old.review_id
      or (old.review_id is not null and new.review_id is null
        and not exists (select 1 from public.property_reviews r where r.id = old.review_id))
    )
    and (
      new.actor_user_id is not distinct from old.actor_user_id
      or (old.actor_user_id is not null and new.actor_user_id is null
        and not exists (select 1 from public.profiles p where p.id = old.actor_user_id))
    ) then
    return new;
  end if;
  raise exception 'Review audit events are immutable' using errcode = '42501';
end
$$;
create trigger property_review_audit_immutable
before update or delete on public.property_review_audit_events
for each row execute function public._property_review_audit_immutable_v1();

create or replace function public._property_review_check_stay_v1()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
begin
  if tg_op = 'UPDATE' and (
    new.property_id is distinct from old.property_id
    or new.tenant_user_id is distinct from old.tenant_user_id
    or new.verified_stay_id is distinct from old.verified_stay_id
  ) then
    raise exception 'Review author, property and verified stay are immutable'
      using errcode = '42501';
  end if;
  if not exists (
    select 1 from public.tenant_stays s
    where s.id = new.verified_stay_id
      and s.property_id = new.property_id
      and s.user_id = new.tenant_user_id
  ) then
    raise exception 'A verified account-linked stay at this property is required'
      using errcode = '42501';
  end if;
  return new;
end
$$;
create trigger property_review_stay_guard
before insert or update on public.property_reviews
for each row execute function public._property_review_check_stay_v1();

create or replace function public._property_review_active_actor_v1(
  p_user_id uuid,
  p_role text
)
returns boolean
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select p_user_id is not null and exists (
    select 1
    from public.profiles p
    join public.user_roles r on r.user_id = p.id
    where p.id = p_user_id
      and p.account_status = 'ACTIVE'
      and p.registration_status = 'COMPLETED'
      and r.role = p_role
  )
$$;

create or replace function public._property_review_require_admin_v1()
returns uuid
language plpgsql
stable
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_user_id uuid := auth.uid();
begin
  if coalesce(auth.jwt() ->> 'aal', '') <> 'aal2'
    or not public._property_review_active_actor_v1(v_user_id, 'SUPER_ADMIN') then
    raise exception 'Active AAL2 Super Admin required' using errcode = '42501';
  end if;
  return v_user_id;
end
$$;

create or replace function public._property_review_summary_v1(p_property_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  with reviews as (
    select r.id, r.overall_rating, r.title, r.review_text
    from public.property_reviews r
    where r.property_id = p_property_id
      and r.publication_status = 'PUBLISHED'
      and r.deleted_at is null
  ),
  category_codes(code) as (
    values
      ('FOOD_QUALITY'),('CLEANLINESS'),('MAINTENANCE'),('OWNER_BEHAVIOUR'),
      ('ROOM_FACILITIES'),('SAFETY_SECURITY'),('VALUE_FOR_MONEY'),('WIFI_UTILITIES')
  ),
  category_values as (
    select c.code, round(avg(cr.rating)::numeric, 1) as average, count(cr.rating)::integer as rating_count
    from category_codes c
    left join reviews r on true
    left join public.property_review_category_ratings cr
      on cr.review_id = r.id and cr.category_code = c.code
    group by c.code
  ),
  distribution as (
    select stars.rating, count(r.id)::integer as rating_count
    from generate_series(1, 5) as stars(rating)
    left join reviews r on r.overall_rating = stars.rating
    group by stars.rating
  ),
  overall as (
    select count(*)::integer as total_ratings,
      count(*) filter (where nullif(btrim(coalesce(review_text, '') || coalesce(title, '')), '') is not null)::integer as written_reviews,
      round(avg(overall_rating)::numeric, 1) as average,
      round(100.0 * count(*) filter (where overall_rating >= 4) / nullif(count(*),  0), 1) as positive_percentage
    from reviews
  )
  select jsonb_build_object(
    'overallAverage', overall.average,
    'totalRatings', overall.total_ratings,
    'writtenReviews', overall.written_reviews,
    'positivePercentage', overall.positive_percentage,
    'categories', (select jsonb_object_agg(code, jsonb_build_object(
      'average', average, 'count', rating_count
    )) from category_values),
    'distribution', (select jsonb_object_agg(rating::text, rating_count) from distribution)
  )
  from overall
$$;

create or replace function public._property_review_validate_filters_v1(p_filters jsonb)
returns void
language plpgsql
immutable
set search_path = pg_catalog
as $$
declare
  v_key text;
  v_value jsonb;
  v_number numeric;
begin
  if p_filters is null then return; end if;
  if jsonb_typeof(p_filters) <> 'object' or length(p_filters::text) > 1000 then
    raise exception 'Review rating filters must be a small JSON object' using errcode = '22023';
  end if;
  for v_key, v_value in select key, value from jsonb_each(p_filters)
  loop
    if v_key <> 'minimumRating' and v_key not in (
      'FOOD_QUALITY','CLEANLINESS','MAINTENANCE','OWNER_BEHAVIOUR',
      'ROOM_FACILITIES','SAFETY_SECURITY','VALUE_FOR_MONEY','WIFI_UTILITIES'
    ) then
      raise exception 'Unsupported review rating filter' using errcode = '22023';
    end if;
    if jsonb_typeof(v_value) <> 'number' then
      raise exception 'Review rating thresholds must be numbers' using errcode = '22023';
    end if;
    v_number := (v_value #>> '{}')::numeric;
    if v_number < 1 or v_number > 5 then
      raise exception 'Review rating thresholds must be between 1 and 5' using errcode = '22023';
    end if;
  end loop;
end
$$;

create or replace function public._property_review_matches_filters_v1(
  p_property_id uuid,
  p_filters jsonb
)
returns boolean
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
declare
  v_key text;
  v_threshold numeric;
  v_average numeric;
begin
  perform public._property_review_validate_filters_v1(p_filters);
  if coalesce(p_filters, '{}'::jsonb) = '{}'::jsonb then return true; end if;
  for v_key, v_threshold in
    select key, (value #>> '{}')::numeric from jsonb_each(coalesce(p_filters, '{}'::jsonb))
  loop
    if v_key = 'minimumRating' then
      select avg(r.overall_rating)::numeric into v_average
      from public.property_reviews r
      where r.property_id = p_property_id
        and r.publication_status = 'PUBLISHED' and r.deleted_at is null;
    else
      select avg(c.rating)::numeric into v_average
      from public.property_reviews r
      join public.property_review_category_ratings c on c.review_id = r.id
      where r.property_id = p_property_id
        and r.publication_status = 'PUBLISHED' and r.deleted_at is null
        and c.category_code = v_key;
    end if;
    if v_average is null or v_average < v_threshold then return false; end if;
  end loop;
  return true;
end
$$;

create or replace function public.tenant_review_eligibility_v1(p_property_id uuid default null)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_user_id uuid := auth.uid();
  v_today date := (now() at time zone 'Asia/Kolkata')::date;
  v_items jsonb;
begin
  if not public._property_review_active_actor_v1(v_user_id, 'TENANT') then
    raise exception 'Active Tenant account required' using errcode = '42501';
  end if;
  with eligible_stays as (
    select distinct on (s.property_id)
      s.id as stay_id, s.property_id, s.status, s.joining_date, s.actual_checkout_date,
      (
        (s.status = 'ACTIVE' and s.joining_date <= v_today)
        or (s.status = 'ENDED' and s.actual_checkout_date between v_today - 30 and v_today)
      ) as can_submit
    from public.tenant_stays s
    where s.user_id = v_user_id
      and (p_property_id is null or s.property_id = p_property_id)
      and (
        (s.status = 'ACTIVE' and s.joining_date <= v_today)
        or (s.status = 'ENDED' and s.actual_checkout_date between v_today - 30 and v_today)
      )
    order by s.property_id, (s.status = 'ACTIVE') desc, s.actual_checkout_date desc nulls first, s.created_at desc, s.id
  ),
  rows as (
    select es.property_id, es.stay_id, es.status, es.joining_date, es.actual_checkout_date,
      es.can_submit, r.id as review_id, r.overall_rating, r.title, r.review_text,
      r.is_anonymous, r.publication_status as review_status, r.revision_number, r.edited_at,
      p.property_code, rev.snapshot ->> 'property_name' as property_name,
      rev.snapshot -> 'location' ->> 'city' as city,
      rev.snapshot -> 'location' ->> 'locality' as locality,
      (
        select ph.media_url
        from public.property_revision_photos rp
        join public.property_photos ph on ph.id = rp.photo_id
        where rp.revision_id = p.approved_revision_id
          and rp.is_cover and ph.upload_status = 'VERIFIED'
          and ph.public_object_key = ph.object_key and ph.media_url is not null
        order by rp.sort_order limit 1
      ) as cover_url
    from eligible_stays es
    join public.properties p on p.id = es.property_id
    join public.property_revisions rev on rev.id = p.approved_revision_id and rev.status = 'APPROVED'
    left join public.property_reviews r on r.property_id = es.property_id
      and r.tenant_user_id = v_user_id and r.deleted_at is null
  )
  select coalesce(jsonb_agg(jsonb_build_object(
    'propertyId', property_id, 'propertyCode', property_code, 'propertyName', property_name,
    'city', city, 'locality', locality, 'imageUrl', cover_url,
    'verifiedStay', true, 'stayStatus', status,
    'canSubmit', can_submit or review_id is not null,
    'eligibilityReason', case when can_submit or review_id is not null then null
      else 'The checkout review window has expired.' end,
    'reviewId', review_id, 'overallRating', overall_rating, 'title', title,
    'reviewText', review_text, 'isAnonymous', is_anonymous, 'reviewStatus', review_status,
    'revisionNumber', revision_number, 'editedAt', edited_at,
    'ownerResponse', (
      select jsonb_build_object('text', response.response_text,
        'createdAt', response.created_at, 'updatedAt', response.updated_at,
        'reviewRevisionNumber', response.review_revision_number,
        'isCurrentReviewRevision', response.review_revision_number = rows.revision_number)
      from public.property_review_responses response
      where response.review_id = rows.review_id and response.deleted_at is null
        and response.publication_status = 'PUBLISHED'
    )
  ) order by property_name, property_id), '[]'::jsonb)
  into v_items from rows;
  if p_property_id is not null and v_items = '[]'::jsonb then
    return jsonb_build_object('eligible', false, 'canSubmit', false, 'items', '[]'::jsonb);
  end if;
  return jsonb_build_object('eligible', jsonb_array_length(v_items) > 0, 'items', v_items);
end
$$;

create or replace function public._tenant_review_save_v1(
  p_review_id uuid,
  p_property_id uuid,
  p_overall_rating smallint,
  p_title text,
  p_review_text text,
  p_category_ratings jsonb,
  p_is_anonymous boolean,
  p_request_key uuid,
  p_expected_revision integer
)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_user_id uuid := auth.uid();
  v_today date := (now() at time zone 'Asia/Kolkata')::date;
  v_existing public.property_reviews;
  v_stay_id uuid;
  v_payload_hash text;
  v_code text;
  v_value text;
begin
  if not public._property_review_active_actor_v1(v_user_id, 'TENANT') then
    raise exception 'Active Tenant account required' using errcode = '42501';
  end if;
  if p_overall_rating is null or p_overall_rating not between 1 and 5
    or p_is_anonymous is null
    or p_request_key is null
    or p_category_ratings is null
    or jsonb_typeof(p_category_ratings) <> 'object'
    or char_length(coalesce(p_title, '')) > 100
    or char_length(coalesce(p_review_text, '')) > 2000 then
    raise exception 'Review details are invalid' using errcode = '22023';
  end if;
  for v_code, v_value in select key, value #>> '{}' from jsonb_each(p_category_ratings)
  loop
    if v_code not in (
      'FOOD_QUALITY','CLEANLINESS','MAINTENANCE','OWNER_BEHAVIOUR',
      'ROOM_FACILITIES','SAFETY_SECURITY','VALUE_FOR_MONEY','WIFI_UTILITIES'
    ) or jsonb_typeof(p_category_ratings -> v_code) <> 'number'
      or v_value !~ '^[1-5]$' then
      raise exception 'Category ratings must use a supported code and a whole number from 1 to 5'
        using errcode = '22023';
    end if;
  end loop;
  v_payload_hash := md5(jsonb_build_object(
    'propertyId', coalesce(p_property_id, (
      select r.property_id from public.property_reviews r
      where r.id = p_review_id and r.tenant_user_id = v_user_id
    )), 'overallRating', p_overall_rating, 'title', p_title,
    'reviewText', p_review_text, 'categoryRatings', p_category_ratings,
    'isAnonymous', p_is_anonymous
  )::text);
  perform pg_advisory_xact_lock(hashtextextended(
    'property-review:' || v_user_id::text || ':' || coalesce(p_property_id::text, p_review_id::text), 0
  ));
  if p_review_id is not null then
    select * into v_existing from public.property_reviews r
    where r.id = p_review_id and r.tenant_user_id = v_user_id
    for update;
    if not found or v_existing.deleted_at is not null then
      raise exception 'Review not found or cannot be edited' using errcode = '42501';
    end if;
    if v_existing.request_key = p_request_key then
      if v_existing.last_payload_hash = v_payload_hash then
        return jsonb_build_object('id', v_existing.id, 'revisionNumber', v_existing.revision_number, 'status', v_existing.publication_status);
      end if;
      raise exception 'Review request key was reused with different content' using errcode = '22023';
    end if;
    if p_expected_revision is null or p_expected_revision <> v_existing.revision_number then
      raise exception 'Review changed in another session. Reload before editing.' using errcode = '40001';
    end if;
    update public.property_reviews
    set overall_rating = p_overall_rating,
        title = nullif(btrim(p_title), ''),
        review_text = nullif(btrim(p_review_text), ''),
        is_anonymous = p_is_anonymous,
        request_key = p_request_key,
        last_payload_hash = v_payload_hash,
        revision_number = revision_number + 1,
        updated_at = now(),
        edited_at = now()
    where id = v_existing.id
    returning * into v_existing;
    delete from public.property_review_category_ratings where review_id = v_existing.id;
    insert into public.property_review_category_ratings(review_id, category_code, rating)
    select v_existing.id, key, (value #>> '{}')::smallint
    from jsonb_each(p_category_ratings);
    insert into public.property_review_audit_events(review_id, actor_user_id, event_type, previous_values, updated_values)
    values(v_existing.id, v_user_id, 'TENANT_REVIEW_EDITED',
      jsonb_build_object('revisionNumber', v_existing.revision_number - 1),
      jsonb_build_object('revisionNumber', v_existing.revision_number, 'overallRating', p_overall_rating));
    return jsonb_build_object('id', v_existing.id, 'revisionNumber', v_existing.revision_number, 'status', v_existing.publication_status);
  end if;

  if p_property_id is null then
    raise exception 'Property is required' using errcode = '22023';
  end if;
  select r.* into v_existing from public.property_reviews r
  where r.property_id = p_property_id and r.tenant_user_id = v_user_id and r.deleted_at is null
  for update;
  if found then
    if v_existing.request_key = p_request_key and v_existing.last_payload_hash = v_payload_hash then
      return jsonb_build_object('id',v_existing.id,'revisionNumber',v_existing.revision_number,
        'status',v_existing.publication_status);
    end if;
    raise exception 'An active review already exists. Edit the existing review.' using errcode='23505';
  end if;
  select s.id into v_stay_id from public.tenant_stays s
  where s.property_id = p_property_id and s.user_id = v_user_id
    and (
      (s.status = 'ACTIVE' and s.joining_date <= v_today)
      or (s.status = 'ENDED' and s.actual_checkout_date between v_today - 30 and v_today)
    )
  order by (s.status = 'ACTIVE') desc, s.actual_checkout_date desc nulls first, s.created_at desc
  limit 1 for update;
  if v_stay_id is null then
    raise exception 'A verified eligible stay is required to submit a review'
      using errcode = '42501';
  end if;
  insert into public.property_reviews(
    property_id, tenant_user_id, verified_stay_id, overall_rating, title, review_text,
    is_anonymous, request_key, last_payload_hash
  ) values (
    p_property_id, v_user_id, v_stay_id, p_overall_rating, nullif(btrim(p_title), ''),
    nullif(btrim(p_review_text), ''), p_is_anonymous, p_request_key, v_payload_hash
  ) returning * into v_existing;
  insert into public.property_review_category_ratings(review_id, category_code, rating)
  select v_existing.id, key, (value #>> '{}')::smallint
  from jsonb_each(p_category_ratings);
  insert into public.property_review_audit_events(review_id, actor_user_id, event_type, updated_values)
  values(v_existing.id, v_user_id, 'TENANT_REVIEW_CREATED',
    jsonb_build_object('revisionNumber', 1, 'overallRating', p_overall_rating));
  insert into public.app_notifications(user_id,target_role,title,body,route,category,reference_type,reference_id)
  select p.owner_id, 'PG_OWNER', 'New tenant review received',
    'A verified tenant has shared a review for your property.',
    '/owner/reviews?propertyId=' || p_property_id::text,
    'REVIEWS', 'property_review', v_existing.id
  from public.properties p where p.id = p_property_id
  on conflict(user_id,target_role,title,reference_type,reference_id)
    where reference_type is not null and reference_id is not null do nothing;
  return jsonb_build_object('id', v_existing.id, 'revisionNumber', 1, 'status', 'PUBLISHED');
end
$$;

create or replace function public.tenant_review_create_v1(
  p_property_id uuid,
  p_overall_rating smallint,
  p_title text default null,
  p_review_text text default null,
  p_category_ratings jsonb default '{}'::jsonb,
  p_is_anonymous boolean default false,
  p_request_key uuid default null
)
returns jsonb
language sql
security definer
set search_path = pg_catalog, public, auth
as $$
  select public._tenant_review_save_v1(
    null, p_property_id, p_overall_rating, p_title, p_review_text,
    p_category_ratings, p_is_anonymous, p_request_key, null
  )
$$;

create or replace function public.tenant_review_update_v1(
  p_review_id uuid,
  p_expected_revision integer,
  p_overall_rating smallint,
  p_title text default null,
  p_review_text text default null,
  p_category_ratings jsonb default '{}'::jsonb,
  p_is_anonymous boolean default false,
  p_request_key uuid default null
)
returns jsonb
language sql
security definer
set search_path = pg_catalog, public, auth
as $$
  select public._tenant_review_save_v1(
    p_review_id, null, p_overall_rating, p_title, p_review_text,
    p_category_ratings, p_is_anonymous, p_request_key, p_expected_revision
  )
$$;

create or replace function public.tenant_review_delete_v1(p_review_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_review public.property_reviews;
  v_user_id uuid := auth.uid();
begin
  if not public._property_review_active_actor_v1(v_user_id, 'TENANT') then
    raise exception 'Active Tenant account required' using errcode = '42501';
  end if;
  select * into v_review from public.property_reviews
  where id = p_review_id and tenant_user_id = v_user_id
  for update;
  if not found or v_review.deleted_at is not null then
    raise exception 'Review not found' using errcode = '42501';
  end if;
  update public.property_reviews
  set publication_status = 'DELETED', deleted_at = now(),
      title = null, review_text = null, updated_at = now()
  where id = p_review_id;
  delete from public.property_review_category_ratings where review_id = p_review_id;
  update public.property_review_media
  set upload_status = 'DELETED', moderation_status = 'DELETED',
      deleted_at = now(), upload_expires_at = least(upload_expires_at, now())
  where review_id = p_review_id and deleted_at is null;
  update public.property_review_responses
  set publication_status = 'DELETED', deleted_at = now(), response_text = '', updated_at = now()
  where review_id = p_review_id and deleted_at is null;
  delete from public.property_review_helpful_votes where review_id = p_review_id;
  insert into public.property_review_audit_events(review_id, actor_user_id, event_type, previous_values, updated_values)
  values(p_review_id, v_user_id, 'TENANT_REVIEW_DELETED',
    jsonb_build_object('revisionNumber', v_review.revision_number, 'overallRating', v_review.overall_rating),
    jsonb_build_object('deleted', true));
  return jsonb_build_object('deleted', true);
end
$$;

create or replace function public.tenant_review_media_delete_v1(p_media_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_user_id uuid := auth.uid();
  v_review_id uuid;
begin
  if not public._property_review_active_actor_v1(v_user_id, 'TENANT') then
    raise exception 'Active Tenant account required' using errcode = '42501';
  end if;
  select r.id into v_review_id
  from public.property_reviews r
  join public.property_review_media m on m.review_id=r.id
  where m.id=p_media_id and r.tenant_user_id=v_user_id
    and r.deleted_at is null and m.deleted_at is null
  for update of r;
  if not found then
    raise exception 'Review image not found or access denied' using errcode = '42501';
  end if;
  update public.property_review_media
  set upload_status='DELETED', moderation_status='DELETED',
      deleted_at=now(), upload_expires_at=least(upload_expires_at,now())
  where id=p_media_id;
  return jsonb_build_object('deleted',true);
end
$$;

create or replace function public.tenant_my_reviews_v1(
  p_limit integer default 20,
  p_offset integer default 0
)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_user_id uuid := auth.uid();
  v_items jsonb;
  v_count integer;
begin
  if not public._property_review_active_actor_v1(v_user_id, 'TENANT') then
    raise exception 'Active Tenant account required' using errcode = '42501';
  end if;
  if p_limit is null or p_offset is null or p_limit not between 1 and 50 or p_offset < 0 then
    raise exception 'Invalid pagination' using errcode = '22023';
  end if;
  select count(*)::integer into v_count from public.property_reviews r
  where r.tenant_user_id = v_user_id and r.deleted_at is null;
  select coalesce(jsonb_agg(item order by created_at desc, id), '[]'::jsonb)
  into v_items
  from (
    select r.id, r.created_at, jsonb_build_object(
      'id', r.id, 'propertyId', r.property_id, 'propertyName', rev.snapshot ->> 'property_name',
      'city', rev.snapshot -> 'location' ->> 'city',
      'imageUrl', (
        select ph.media_url from public.property_revision_photos rp
        join public.property_photos ph on ph.id = rp.photo_id
        where rp.revision_id = p.approved_revision_id and rp.is_cover
          and ph.upload_status = 'VERIFIED' and ph.public_object_key = ph.object_key
          and ph.media_url is not null order by rp.sort_order limit 1
      ),
      'overallRating', r.overall_rating, 'title', r.title, 'reviewText', r.review_text,
      'isAnonymous', r.is_anonymous, 'status', r.publication_status,
      'revisionNumber', r.revision_number, 'createdAt', r.created_at,
      'updatedAt', r.updated_at, 'editedAt', r.edited_at,
      'categoryRatings', coalesce((
        select jsonb_object_agg(c.category_code, c.rating)
        from public.property_review_category_ratings c where c.review_id = r.id
      ), '{}'::jsonb),
      'media', coalesce((
        select jsonb_agg(jsonb_build_object('id', m.id, 'sortOrder', m.sort_order)
          order by m.sort_order, m.id)
        from public.property_review_media m
        where m.review_id = r.id and m.deleted_at is null
      ), '[]'::jsonb),
      'response', (
        select jsonb_build_object('text', response.response_text, 'createdAt', response.created_at,
          'updatedAt', response.updated_at, 'edited', response.updated_at > response.created_at,
          'reviewRevisionNumber', response.review_revision_number,
          'isCurrentReviewRevision', response.review_revision_number = r.revision_number)
        from public.property_review_responses response
        where response.review_id = r.id and response.deleted_at is null
          and response.publication_status = 'PUBLISHED'
      )
    ) as item
    from public.property_reviews r
    join public.properties p on p.id = r.property_id
    left join public.property_revisions rev on rev.id = p.approved_revision_id
    where r.tenant_user_id = v_user_id and r.deleted_at is null
    order by r.created_at desc, r.id
    limit p_limit offset p_offset
  ) page;
  return jsonb_build_object('items', v_items, 'totalCount', v_count);
end
$$;

create or replace function public._property_review_owner_check_v1(
  p_user_id uuid,
  p_property_id uuid
)
returns boolean
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select public._property_review_active_actor_v1(p_user_id, 'OWNER')
    and exists (
      select 1 from public.properties p
      where p.id = p_property_id and p.owner_id = p_user_id and p.deleted_at is null
    )
$$;

create or replace function public.owner_review_summary_v1(p_property_id uuid default null)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_user_id uuid := auth.uid();
  v_property_ids uuid[];
  v_result jsonb;
begin
  if not public._property_review_active_actor_v1(v_user_id, 'OWNER') then
    raise exception 'Active Owner account required' using errcode = '42501';
  end if;
  select coalesce(array_agg(p.id), '{}'::uuid[]) into v_property_ids
  from public.properties p
  where p.owner_id = v_user_id and p.deleted_at is null
    and (p_property_id is null or p.id = p_property_id);
  if p_property_id is not null and not (p_property_id = any(v_property_ids)) then
    raise exception 'Property not found or access denied' using errcode = '42501';
  end if;
  with reviews as (
    select r.*
    from public.property_reviews r
    where r.property_id = any(v_property_ids)
      and r.publication_status = 'PUBLISHED' and r.deleted_at is null
  ),
  categories as (
    select c.category_code, avg(c.rating)::numeric as average, count(*)::integer as rating_count
    from public.property_review_category_ratings c
    join reviews r on r.id = c.review_id
    group by c.category_code
  ),
  distribution as (
    select stars.rating, count(r.id)::integer as rating_count
    from generate_series(1, 5) stars(rating)
    left join reviews r on r.overall_rating = stars.rating
    group by stars.rating
  ),
  overall as (
    select count(*)::integer as total_ratings,
      count(*) filter (where nullif(btrim(coalesce(title,'') || coalesce(review_text,'')), '') is not null)::integer as written_reviews,
      round(avg(overall_rating)::numeric, 1) as average,
      round(100.0 * count(*) filter (where overall_rating >= 4) / nullif(count(*),0), 1) as positive_percentage
    from reviews
  ),
  response_stats as (
    select count(distinct r.id) filter (where response.id is null
      or response.publication_status <> 'PUBLISHED'
      or response.review_revision_number <> r.revision_number)::integer as awaiting_response,
      count(distinct report.id) filter (where report.status = 'OPEN')::integer as open_reports
    from reviews r
    left join public.property_review_responses response
      on response.review_id = r.id and response.deleted_at is null
    left join public.property_review_reports report on report.review_id = r.id
  ),
  monthly as (
    select to_char(date_trunc('month', r.created_at at time zone 'Asia/Kolkata'), 'YYYY-MM') as month,
      count(*)::integer as count, round(avg(r.overall_rating)::numeric, 1) as average
    from reviews r
    where r.created_at >= now() - interval '6 months'
    group by 1 order by 1
  ),
  properties as (
    select p.id, rev.snapshot ->> 'property_name' as name,
      count(r.id)::integer as count, round(avg(r.overall_rating)::numeric,1) as average
    from public.properties p
    left join public.property_revisions rev on rev.id = p.approved_revision_id
    left join reviews r on r.property_id = p.id
    where p.id = any(v_property_ids)
    group by p.id, rev.snapshot
  )
  select jsonb_build_object(
    'overallAverage', overall.average,
    'totalRatings', overall.total_ratings,
    'writtenReviews', overall.written_reviews,
    'positivePercentage', overall.positive_percentage,
    'awaitingResponse', response_stats.awaiting_response,
    'openReports', response_stats.open_reports,
    'categories', coalesce((select jsonb_object_agg(category_code,
      jsonb_build_object('average', round(average,1), 'count', rating_count)) from categories), '{}'::jsonb),
    'distribution', (select jsonb_object_agg(rating::text, rating_count) from distribution),
    'monthlyTrend', coalesce((select jsonb_agg(to_jsonb(monthly)) from monthly), '[]'::jsonb),
    'properties', coalesce((select jsonb_agg(to_jsonb(properties)) from properties), '[]'::jsonb)
  ) into v_result from overall cross join response_stats;
  return v_result;
end
$$;

create or replace function public.owner_reviews_list_v1(
  p_property_id uuid default null,
  p_rating smallint default null,
  p_category_code text default null,
  p_category_min_rating smallint default null,
  p_from_date date default null,
  p_to_date date default null,
  p_has_photos boolean default null,
  p_has_response boolean default null,
  p_awaiting_response boolean default null,
  p_search text default null,
  p_sort text default 'NEWEST',
  p_limit integer default 20,
  p_offset integer default 0
)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_user_id uuid := auth.uid();
  v_property_ids uuid[];
  v_items jsonb;
  v_total integer;
begin
  if not public._property_review_active_actor_v1(v_user_id, 'OWNER') then
    raise exception 'Active Owner account required' using errcode = '42501';
  end if;
  if p_limit is null or p_offset is null or p_limit not between 1 and 50 or p_offset < 0
    or p_rating is not null and p_rating not between 1 and 5
    or p_category_code is not null and p_category_code not in (
      'FOOD_QUALITY','CLEANLINESS','MAINTENANCE','OWNER_BEHAVIOUR',
      'ROOM_FACILITIES','SAFETY_SECURITY','VALUE_FOR_MONEY','WIFI_UTILITIES'
    )
    or p_category_min_rating is not null and p_category_min_rating not between 1 and 5
    or p_from_date is not null and p_to_date is not null and p_from_date > p_to_date
    or p_sort is null or p_sort not in ('NEWEST','OLDEST','HIGHEST','LOWEST','MOST_HELPFUL') then
    raise exception 'Invalid review filters or pagination' using errcode = '22023';
  end if;
  select coalesce(array_agg(p.id), '{}'::uuid[]) into v_property_ids
  from public.properties p
  where p.owner_id = v_user_id and p.deleted_at is null
    and (p_property_id is null or p.id = p_property_id);
  if p_property_id is not null and not (p_property_id = any(v_property_ids)) then
    raise exception 'Property not found or access denied' using errcode = '42501';
  end if;
  with matched as (
    select r.*, p.approved_revision_id, rev.snapshot,
      (select count(*)::integer from public.property_review_helpful_votes v where v.review_id = r.id) as helpful_count,
      (select count(*)::integer from public.property_review_reports report
        where report.review_id = r.id and report.status = 'OPEN') as open_report_count
    from public.property_reviews r
    join public.properties p on p.id = r.property_id
    left join public.property_revisions rev on rev.id = p.approved_revision_id
    where r.property_id = any(v_property_ids)
      and r.publication_status in ('PUBLISHED','RESTRICTED') and r.deleted_at is null
      and (p_rating is null or r.overall_rating = p_rating)
      and (p_from_date is null or (r.created_at at time zone 'Asia/Kolkata')::date >= p_from_date)
      and (p_to_date is null or (r.created_at at time zone 'Asia/Kolkata')::date <= p_to_date)
      and (p_search is null or concat_ws(' ', r.title, r.review_text) ilike '%' || left(p_search,100) || '%')
      and (p_has_photos is null or (
        exists(select 1 from public.property_review_media m where m.review_id = r.id
          and m.deleted_at is null and m.upload_status='VERIFIED' and m.moderation_status='APPROVED')
      ) = p_has_photos)
      and (p_has_response is null or (
        exists(select 1 from public.property_review_responses response
          where response.review_id = r.id and response.deleted_at is null
            and response.publication_status = 'PUBLISHED'
            and response.review_revision_number = r.revision_number)
      ) = p_has_response)
      and (p_awaiting_response is null or (
        not exists(select 1 from public.property_review_responses response
          where response.review_id = r.id and response.deleted_at is null
            and response.publication_status = 'PUBLISHED'
            and response.review_revision_number = r.revision_number)
      ) = p_awaiting_response)
      and (p_category_code is null or exists(
        select 1 from public.property_review_category_ratings c
        where c.review_id = r.id and c.category_code = p_category_code
          and (p_category_min_rating is null or c.rating >= p_category_min_rating)
      ))
  )
  select count(*)::integer into v_total from matched;
  with matched as (
    select r.*, p.approved_revision_id, rev.snapshot,
      (select count(*)::integer from public.property_review_helpful_votes v where v.review_id = r.id) as helpful_count
    from public.property_reviews r
    join public.properties p on p.id = r.property_id
    left join public.property_revisions rev on rev.id = p.approved_revision_id
    where r.property_id = any(v_property_ids)
      and r.publication_status in ('PUBLISHED','RESTRICTED') and r.deleted_at is null
      and (p_rating is null or r.overall_rating = p_rating)
      and (p_from_date is null or (r.created_at at time zone 'Asia/Kolkata')::date >= p_from_date)
      and (p_to_date is null or (r.created_at at time zone 'Asia/Kolkata')::date <= p_to_date)
      and (p_search is null or concat_ws(' ', r.title, r.review_text) ilike '%' || left(p_search,100) || '%')
      and (p_has_photos is null or exists(select 1 from public.property_review_media m where m.review_id=r.id
        and m.deleted_at is null and m.upload_status='VERIFIED' and m.moderation_status='APPROVED')=p_has_photos)
      and (p_has_response is null or exists(select 1 from public.property_review_responses response where response.review_id=r.id and response.deleted_at is null and response.publication_status='PUBLISHED' and response.review_revision_number=r.revision_number)=p_has_response)
      and (p_awaiting_response is null or not exists(select 1 from public.property_review_responses response where response.review_id=r.id and response.deleted_at is null and response.publication_status='PUBLISHED' and response.review_revision_number=r.revision_number)=p_awaiting_response)
      and (p_category_code is null or exists(select 1 from public.property_review_category_ratings c where c.review_id=r.id and c.category_code=p_category_code and (p_category_min_rating is null or c.rating>=p_category_min_rating)))
  )
  select coalesce(jsonb_agg(item order by
    case when p_sort = 'OLDEST' then created_at end asc,
    case when p_sort = 'HIGHEST' then (item->>'overallRating')::integer end desc,
    case when p_sort = 'LOWEST' then (item->>'overallRating')::integer end asc,
    case when p_sort = 'MOST_HELPFUL' then (item->>'helpfulCount')::integer end desc,
    case when p_sort = 'NEWEST' then created_at end desc, created_at desc, id), '[]'::jsonb)
  into v_items
  from (
    select item, created_at, id
    from (
      select r.created_at, r.id, jsonb_build_object(
      'id', r.id, 'propertyId', r.property_id, 'propertyName', r.snapshot ->> 'property_name',
      'displayName', case when r.is_anonymous then 'Anonymous Tenant'
        else coalesce(nullif(split_part(btrim(author.full_name), ' ', 1), ''), 'Verified Tenant') end,
      'verifiedTenant', true, 'overallRating', r.overall_rating,
      'reviewStatus', r.publication_status,
      'title', r.title, 'reviewText', r.review_text, 'createdAt', r.created_at,
      'editedAt', r.edited_at, 'revisionNumber', r.revision_number,
      'helpfulCount', r.helpful_count,
      'openReportCount', (select count(*)::integer from public.property_review_reports report where report.review_id=r.id and report.status='OPEN'),
      'categoryRatings', coalesce((select jsonb_object_agg(c.category_code,c.rating)
        from public.property_review_category_ratings c where c.review_id=r.id), '{}'::jsonb),
      'media', coalesce((select jsonb_agg(jsonb_build_object('id',m.id,'sortOrder',m.sort_order) order by m.sort_order,m.id)
        from public.property_review_media m where m.review_id=r.id and r.publication_status='PUBLISHED'
          and m.deleted_at is null
          and m.upload_status='VERIFIED' and m.moderation_status='APPROVED'), '[]'::jsonb),
      'response', (select jsonb_build_object('id',response.id,'text',response.response_text,
        'createdAt',response.created_at,'updatedAt',response.updated_at,
        'edited',response.updated_at>response.created_at,'status',response.publication_status,
        'reviewRevisionNumber',response.review_revision_number,
        'isCurrentReviewRevision',response.review_revision_number=r.revision_number)
        from public.property_review_responses response
        where response.review_id=r.id and response.deleted_at is null),
      'reported', exists(select 1 from public.property_review_reports report
        where report.review_id=r.id and report.status='OPEN')
      ) as item
      from matched r
      join public.profiles author on author.id = r.tenant_user_id
    ) items
    order by case when p_sort = 'OLDEST' then created_at end asc,
      case when p_sort = 'HIGHEST' then (item->>'overallRating')::integer end desc,
      case when p_sort = 'LOWEST' then (item->>'overallRating')::integer end asc,
      case when p_sort = 'MOST_HELPFUL' then (item->>'helpfulCount')::integer end desc,
      case when p_sort = 'NEWEST' then created_at end desc,
      created_at desc, id
    limit p_limit offset p_offset
  ) page;
  return jsonb_build_object('items', coalesce(v_items,'[]'::jsonb), 'totalCount', v_total);
end
$$;

create or replace function public.owner_review_details_v1(p_review_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_user_id uuid := auth.uid();
  v_property_id uuid;
  v_result jsonb;
begin
  if not public._property_review_active_actor_v1(v_user_id, 'OWNER') then
    raise exception 'Active Owner account required' using errcode = '42501';
  end if;
  select property_id into v_property_id from public.property_reviews
  where id = p_review_id and deleted_at is null;
  if v_property_id is null or not public._property_review_owner_check_v1(v_user_id, v_property_id) then
    raise exception 'Review not found or access denied' using errcode = '42501';
  end if;
  select jsonb_build_object(
    'id', r.id, 'propertyId', r.property_id, 'propertyName', rev.snapshot ->> 'property_name',
    'displayName', case when r.is_anonymous then 'Anonymous Tenant'
      else coalesce(nullif(split_part(btrim(author.full_name), ' ', 1), ''), 'Verified Tenant') end,
    'verifiedTenant', true, 'overallRating', r.overall_rating,
    'title', r.title, 'reviewText', r.review_text, 'createdAt', r.created_at,
    'editedAt', r.edited_at, 'revisionNumber', r.revision_number,
    'publicationStatus', r.publication_status,
    'helpfulCount', (select count(*)::integer from public.property_review_helpful_votes v where v.review_id=r.id),
    'openReportCount', (select count(*)::integer from public.property_review_reports report
      where report.review_id=r.id and report.status='OPEN'),
    'categoryRatings', coalesce((select jsonb_object_agg(c.category_code,c.rating)
      from public.property_review_category_ratings c where c.review_id=r.id), '{}'::jsonb),
    'media', coalesce((select jsonb_agg(jsonb_build_object('id',m.id,'sortOrder',m.sort_order) order by m.sort_order,m.id)
      from public.property_review_media m where m.review_id=r.id and r.publication_status='PUBLISHED'
        and m.deleted_at is null
        and m.upload_status='VERIFIED' and m.moderation_status='APPROVED'), '[]'::jsonb),
    'response', (select jsonb_build_object('id',response.id,'text',response.response_text,
      'status',response.publication_status,'createdAt',response.created_at,'updatedAt',response.updated_at,
      'edited',response.updated_at>response.created_at,
      'reviewRevisionNumber',response.review_revision_number,
      'isCurrentReviewRevision',response.review_revision_number=r.revision_number)
      from public.property_review_responses response
      where response.review_id=r.id and response.deleted_at is null)
  ) into v_result
  from public.property_reviews r
  join public.properties p on p.id=r.property_id
  left join public.property_revisions rev on rev.id=p.approved_revision_id
  join public.profiles author on author.id=r.tenant_user_id
  where r.id=p_review_id and r.deleted_at is null;
  return v_result;
end
$$;

create or replace function public.owner_review_response_save_v1(
  p_review_id uuid,
  p_response_text text
)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_user_id uuid := auth.uid();
  v_review public.property_reviews;
  v_property public.properties;
  v_response public.property_review_responses;
  v_previous_hash text;
begin
  if p_response_text is null or char_length(btrim(p_response_text)) not between 1 and 1000 then
    raise exception 'Owner response must contain 1 to 1000 characters' using errcode = '22023';
  end if;
  select * into v_review from public.property_reviews
  where id = p_review_id and deleted_at is null and publication_status = 'PUBLISHED'
  for update;
  if not found then raise exception 'Review not found' using errcode = '42501'; end if;
  select * into v_property from public.properties
  where id = v_review.property_id and owner_id = v_user_id and deleted_at is null
  for update;
  if not found or not public._property_review_active_actor_v1(v_user_id, 'OWNER') then
    raise exception 'Authorized property owner required' using errcode = '42501';
  end if;
  select * into v_response from public.property_review_responses
  where review_id = p_review_id and deleted_at is null for update;
  if found then
    if v_response.owner_user_id <> v_user_id or v_response.deleted_at is not null then
      raise exception 'Response not found or access denied' using errcode = '42501';
    end if;
    v_previous_hash := md5(v_response.response_text);
    update public.property_review_responses
    set response_text = btrim(p_response_text),
        review_revision_number = v_review.revision_number,
        publication_status = case when v_response.publication_status='RESTRICTED'
          then 'RESTRICTED' else 'PUBLISHED' end,
        updated_at = now()
    where id = v_response.id returning * into v_response;
    insert into public.property_review_audit_events(review_id, actor_user_id, event_type, previous_values, updated_values)
    values(p_review_id, v_user_id, 'OWNER_RESPONSE_EDITED',
      jsonb_build_object('responseHash', v_previous_hash),
      jsonb_build_object('responseId', v_response.id, 'reviewRevision', v_review.revision_number));
  else
    insert into public.property_review_responses(review_id, owner_user_id, response_text, review_revision_number)
    values(p_review_id, v_user_id, btrim(p_response_text), v_review.revision_number)
    returning * into v_response;
    insert into public.property_review_audit_events(review_id, actor_user_id, event_type, updated_values)
    values(p_review_id, v_user_id, 'OWNER_RESPONSE_CREATED',
      jsonb_build_object('responseId', v_response.id, 'reviewRevision', v_review.revision_number));
  end if;
  if v_response.publication_status='PUBLISHED' then
    insert into public.app_notifications(user_id,target_role,title,body,route,category,reference_type,reference_id)
    values(v_review.tenant_user_id,'TENANT','The PG owner responded to your review',
      'An owner response is available on your review.',
      '/tenant/reviews/mine','REVIEWS','property_review_response',v_review.id)
    on conflict(user_id,target_role,title,reference_type,reference_id)
      where reference_type is not null and reference_id is not null do nothing;
  end if;
  return jsonb_build_object('id',v_response.id,'text',v_response.response_text,
    'createdAt',v_response.created_at,'updatedAt',v_response.updated_at);
end
$$;

create or replace function public.owner_review_response_delete_v1(p_review_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_user_id uuid := auth.uid();
  v_response public.property_review_responses;
begin
  select response.* into v_response
  from public.property_review_responses response
  join public.property_reviews review on review.id=response.review_id
  join public.properties p on p.id=review.property_id
  where response.review_id=p_review_id and response.owner_user_id=v_user_id and response.deleted_at is null
    and p.owner_id=v_user_id and p.deleted_at is null
  for update of response;
  if not found or not public._property_review_active_actor_v1(v_user_id,'OWNER') then
    raise exception 'Authorized response not found' using errcode='42501';
  end if;
  update public.property_review_responses
  set publication_status='DELETED', deleted_at=now(), response_text='', updated_at=now()
  where id=v_response.id;
  insert into public.property_review_audit_events(review_id,actor_user_id,event_type,previous_values,updated_values)
  values(p_review_id,v_user_id,'OWNER_RESPONSE_DELETED',
    jsonb_build_object('responseHash',md5(v_response.response_text)),
    jsonb_build_object('responseId',v_response.id,'deleted',true));
  return jsonb_build_object('deleted',true);
end
$$;

create or replace function public.public_property_rating_summary_v1(p_property_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select case when exists (
    select 1 from public.properties p
    join public.property_revisions rev on rev.id=p.approved_revision_id and rev.status='APPROVED'
    join public.property_locations l on l.property_id=p.id and l.verification_status='VERIFIED'
    join public.profiles owner_profile on owner_profile.id=p.owner_id
    where p.id=p_property_id and p.deleted_at is null and p.approval_status='APPROVED'
      and p.listing_status='PUBLISHED' and p.publication_status='PUBLISHED'
      and owner_profile.registration_status='COMPLETED' and owner_profile.account_status='ACTIVE'
  ) then public._property_review_summary_v1(p_property_id) else null end
$$;

create or replace function public.public_property_rating_summaries_v1(p_property_ids uuid[])
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
declare
  v_result jsonb;
begin
  if p_property_ids is null or cardinality(p_property_ids) > 100 then
    raise exception 'At most 100 property IDs may be summarized' using errcode='22023';
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'propertyId', p.id, 'summary', public._property_review_summary_v1(p.id)
  ) order by p.id), '[]'::jsonb) into v_result
  from public.properties p
  join public.property_revisions rev on rev.id=p.approved_revision_id and rev.status='APPROVED'
  join public.property_locations l on l.property_id=p.id and l.verification_status='VERIFIED'
  join public.profiles owner_profile on owner_profile.id=p.owner_id
  where p.id=any(p_property_ids) and p.deleted_at is null
    and p.approval_status='APPROVED' and p.listing_status='PUBLISHED'
    and p.publication_status='PUBLISHED'
    and owner_profile.registration_status='COMPLETED' and owner_profile.account_status='ACTIVE';
  return v_result;
end
$$;

create or replace function public.public_property_reviews_v1(
  p_property_id uuid,
  p_rating smallint default null,
  p_category_code text default null,
  p_category_min_rating smallint default null,
  p_photos_only boolean default false,
  p_search text default null,
  p_sort text default 'NEWEST',
  p_limit integer default 20,
  p_offset integer default 0
)
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_items jsonb;
  v_total integer;
begin
  if not exists (
    select 1 from public.properties p
    join public.property_revisions rev on rev.id=p.approved_revision_id and rev.status='APPROVED'
    join public.property_locations l on l.property_id=p.id and l.verification_status='VERIFIED'
    join public.profiles owner_profile on owner_profile.id=p.owner_id
    where p.id=p_property_id and p.deleted_at is null and p.approval_status='APPROVED'
      and p.listing_status='PUBLISHED' and p.publication_status='PUBLISHED'
      and owner_profile.registration_status='COMPLETED' and owner_profile.account_status='ACTIVE'
  ) then raise exception 'Published property not found' using errcode='P0002'; end if;
  if p_limit is null or p_offset is null or p_limit not between 1 and 50 or p_offset<0
    or p_rating is not null and p_rating not between 1 and 5
    or p_category_code is not null and p_category_code not in (
      'FOOD_QUALITY','CLEANLINESS','MAINTENANCE','OWNER_BEHAVIOUR',
      'ROOM_FACILITIES','SAFETY_SECURITY','VALUE_FOR_MONEY','WIFI_UTILITIES'
    )
    or p_category_min_rating is not null and p_category_min_rating not between 1 and 5
    or p_sort is null or p_sort not in ('NEWEST','OLDEST','HIGHEST','LOWEST','MOST_HELPFUL') then
    raise exception 'Invalid review filters or pagination' using errcode='22023';
  end if;
  with matched as (
    select r.*, (select count(*)::integer from public.property_review_helpful_votes v where v.review_id=r.id) helpful_count
    from public.property_reviews r
    where r.property_id=p_property_id and r.publication_status='PUBLISHED' and r.deleted_at is null
      and (p_rating is null or r.overall_rating=p_rating)
      and (p_search is null or concat_ws(' ',r.title,r.review_text) ilike '%'||left(p_search,100)||'%')
      and (not p_photos_only or exists(select 1 from public.property_review_media m
        where m.review_id=r.id and m.deleted_at is null and m.upload_status='VERIFIED'
          and m.moderation_status='APPROVED'))
      and (p_category_code is null or exists(select 1 from public.property_review_category_ratings c
        where c.review_id=r.id and c.category_code=p_category_code
          and (p_category_min_rating is null or c.rating>=p_category_min_rating)))
  )
  select count(*)::integer into v_total from matched;
  with matched as (
    select r.*, (select count(*)::integer from public.property_review_helpful_votes v where v.review_id=r.id) helpful_count
    from public.property_reviews r
    where r.property_id=p_property_id and r.publication_status='PUBLISHED' and r.deleted_at is null
      and (p_rating is null or r.overall_rating=p_rating)
      and (p_search is null or concat_ws(' ',r.title,r.review_text) ilike '%'||left(p_search,100)||'%')
      and (not p_photos_only or exists(select 1 from public.property_review_media m
        where m.review_id=r.id and m.deleted_at is null and m.upload_status='VERIFIED'
          and m.moderation_status='APPROVED'))
      and (p_category_code is null or exists(select 1 from public.property_review_category_ratings c
        where c.review_id=r.id and c.category_code=p_category_code
          and (p_category_min_rating is null or c.rating>=p_category_min_rating)))
  )
  select coalesce(jsonb_agg(item order by
    case when p_sort='OLDEST' then created_at end asc,
    case when p_sort='HIGHEST' then (item->>'overallRating')::integer end desc,
    case when p_sort='LOWEST' then (item->>'overallRating')::integer end asc,
    case when p_sort='MOST_HELPFUL' then (item->>'helpfulCount')::integer end desc,
    case when p_sort='NEWEST' then created_at end desc,created_at desc,id),'[]'::jsonb) into v_items
  from (
    select item, created_at, id
    from (
      select r.created_at,r.id,jsonb_build_object(
      'id',r.id,'displayName',case when r.is_anonymous then 'Anonymous Tenant'
        else coalesce(nullif(split_part(btrim(p.full_name),' ',1),''),'Verified Tenant') end,
      'verifiedTenant',true,'overallRating',r.overall_rating,'title',r.title,'reviewText',r.review_text,
      'createdAt',r.created_at,'editedAt',r.edited_at,'helpfulCount',r.helpful_count,
      'categoryRatings',coalesce((select jsonb_object_agg(c.category_code,c.rating)
        from public.property_review_category_ratings c where c.review_id=r.id),'{}'::jsonb),
      'media',coalesce((select jsonb_agg(jsonb_build_object('id',m.id,'sortOrder',m.sort_order)
        order by m.sort_order,m.id) from public.property_review_media m
        where m.review_id=r.id and m.deleted_at is null and m.upload_status='VERIFIED'
          and m.moderation_status='APPROVED'),'[]'::jsonb),
      'ownerResponse',(select jsonb_build_object('text',response.response_text,
        'createdAt',response.created_at,'updatedAt',response.updated_at,
        'edited',response.updated_at>response.created_at,
        'reviewRevisionNumber',response.review_revision_number,
        'isCurrentReviewRevision',response.review_revision_number=r.revision_number)
        from public.property_review_responses response
        where response.review_id=r.id and response.deleted_at is null
          and response.publication_status='PUBLISHED'
          and response.review_revision_number=r.revision_number)
      ) item
      from matched r join public.profiles p on p.id=r.tenant_user_id
    ) items
    order by case when p_sort='OLDEST' then created_at end asc,
      case when p_sort='HIGHEST' then (item->>'overallRating')::integer end desc,
      case when p_sort='LOWEST' then (item->>'overallRating')::integer end asc,
      case when p_sort='MOST_HELPFUL' then (item->>'helpfulCount')::integer end desc,
      case when p_sort='NEWEST' then created_at end desc,created_at desc,id
    limit p_limit offset p_offset
  ) page;
  return jsonb_build_object('items',coalesce(v_items,'[]'::jsonb),'totalCount',v_total);
end
$$;

create or replace function public.tenant_review_helpful_toggle_v1(p_review_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_user_id uuid := auth.uid();
  v_property_id uuid;
  v_voted boolean;
  v_count integer;
begin
  if not public._property_review_active_actor_v1(v_user_id,'TENANT') then
    raise exception 'Active Tenant account required' using errcode='42501';
  end if;
  select property_id into v_property_id from public.property_reviews
  where id=p_review_id and publication_status='PUBLISHED' and deleted_at is null
  for update;
  if v_property_id is null then raise exception 'Review not found' using errcode='P0002'; end if;
  if exists(select 1 from public.property_reviews where id=p_review_id and tenant_user_id=v_user_id)
    or exists(select 1 from public.properties where id=v_property_id and owner_id=v_user_id) then
    raise exception 'You cannot vote on your own review or a review of your property' using errcode='42501';
  end if;
  delete from public.property_review_helpful_votes
  where review_id=p_review_id and voter_user_id=v_user_id;
  if found then
    v_voted := false;
  else
    insert into public.property_review_helpful_votes(review_id,voter_user_id)
    values(p_review_id,v_user_id) on conflict do nothing;
    v_voted := true;
  end if;
  select count(*)::integer into v_count from public.property_review_helpful_votes where review_id=p_review_id;
  return jsonb_build_object('voted',v_voted,'helpfulCount',v_count);
end
$$;

create or replace function public.property_review_report_v1(
  p_review_id uuid,
  p_response_id uuid,
  p_reason_code text,
  p_explanation text default null
)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_user_id uuid := auth.uid();
  v_report_id uuid;
begin
  if v_user_id is null or not exists(select 1 from public.profiles p
    where p.id=v_user_id and p.account_status='ACTIVE' and p.registration_status='COMPLETED') then
    raise exception 'Active authenticated account required' using errcode='42501';
  end if;
  if p_reason_code is null or p_reason_code not in ('SPAM','ABUSIVE_LANGUAGE','HARASSMENT','PERSONAL_INFORMATION',
    'INAPPROPRIATE_PHOTOS','SUSPECTED_FRAUD','UNRELATED_CONTENT','OTHER')
    or char_length(coalesce(p_explanation,''))>500 then
    raise exception 'Report details are invalid' using errcode='22023';
  end if;
  if not exists(select 1 from public.property_reviews r
    where r.id=p_review_id and r.publication_status='PUBLISHED' and r.deleted_at is null) then
    raise exception 'Review not found' using errcode='P0002';
  end if;
  if p_response_id is not null and not exists(select 1 from public.property_review_responses response
    where response.id=p_response_id and response.review_id=p_review_id
      and response.publication_status='PUBLISHED' and response.deleted_at is null) then
    raise exception 'Owner response not found' using errcode='P0002';
  end if;
  if exists(select 1 from public.property_reviews where id=p_review_id and tenant_user_id=v_user_id)
    or exists(select 1 from public.property_review_responses where id=p_response_id and owner_user_id=v_user_id) then
    raise exception 'You cannot report your own content' using errcode='42501';
  end if;
  insert into public.property_review_reports(
    review_id,response_id,target_type,target_id,reported_by,reason_code,explanation
  )
  values(
    p_review_id,p_response_id,
    case when p_response_id is null then 'REVIEW' else 'RESPONSE' end,
    coalesce(p_response_id,p_review_id),v_user_id,p_reason_code,nullif(btrim(p_explanation),'')
  )
  returning id into v_report_id;
  insert into public.property_review_audit_events(review_id,actor_user_id,event_type,updated_values)
  values(p_review_id,v_user_id,'CONTENT_REPORTED',
    jsonb_build_object('reportId',v_report_id,
      'targetType',case when p_response_id is null then 'REVIEW' else 'RESPONSE' end,
      'targetId',coalesce(p_response_id,p_review_id)));
  return jsonb_build_object('id',v_report_id,'status','OPEN');
exception when unique_violation then
  raise exception 'An unresolved report for this content already exists' using errcode='23505';
end
$$;

create or replace function public.admin_review_summary_v1()
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_admin uuid := public._property_review_require_admin_v1();
  v_result jsonb;
begin
  select jsonb_build_object(
    'publishedReviews',(select count(*) from public.property_reviews where publication_status='PUBLISHED' and deleted_at is null),
    'reportedReviews',(select count(distinct review_id) from public.property_review_reports where status='OPEN'),
    'pendingReports',(select count(*) from public.property_review_reports where status='OPEN'),
    'restrictedReviews',(select count(*) from public.property_reviews where publication_status='RESTRICTED' and deleted_at is null),
    'resolvedReports',(select count(*) from public.property_review_reports where status<>'OPEN'),
    'averageRating',(select round(avg(overall_rating)::numeric,1) from public.property_reviews where publication_status='PUBLISHED' and deleted_at is null)
  ) into v_result;
  return v_result;
end
$$;

create or replace function public.admin_review_reports_list_v1(
  p_status text default 'OPEN',
  p_search text default null,
  p_limit integer default 25,
  p_offset integer default 0
)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_admin uuid := public._property_review_require_admin_v1();
  v_items jsonb;
  v_total integer;
begin
  if p_status is null or p_status not in ('OPEN','DISMISSED','ACTIONED','ALL')
    or p_limit is null or p_offset is null or p_limit not between 1 and 50 or p_offset<0 then
    raise exception 'Invalid report queue filters' using errcode='22023';
  end if;
  with matched as (
    select report.*, r.property_id, r.overall_rating, r.tenant_user_id, r.verified_stay_id,
      r.publication_status as review_status, r.revision_number, r.title, r.review_text,
      r.deleted_at as review_deleted_at,
      rev.snapshot ->> 'property_name' as property_name,
      reporter.full_name as reporter_name,
      owner_response.response_text,
      owner_response.publication_status as response_status,
      owner_response.review_revision_number as response_revision_number,
      owner_response.id as current_response_id,
      owner_response.deleted_at as response_deleted_at,
      stay.status as stay_status, stay.joining_date, stay.actual_checkout_date
    from public.property_review_reports report
    left join public.property_reviews r on r.id=report.review_id
    left join public.properties p on p.id=r.property_id
    left join public.property_revisions rev on rev.id=p.approved_revision_id
    left join public.profiles reporter on reporter.id=report.reported_by
    left join public.property_review_responses owner_response on owner_response.id=report.response_id
    left join public.tenant_stays stay on stay.id=r.verified_stay_id
    where (p_status='ALL' or report.status=p_status)
      and (p_search is null or concat_ws(' ',rev.snapshot->>'property_name',r.title,r.review_text,
        report.reason_code,report.explanation,reporter.full_name) ilike '%'||left(p_search,100)||'%')
  )
  select count(*)::integer into v_total from matched;
  with matched as (
    select report.*, r.property_id, r.overall_rating, r.tenant_user_id, r.verified_stay_id,
      r.publication_status as review_status, r.revision_number, r.title, r.review_text,
      r.deleted_at as review_deleted_at,
      rev.snapshot ->> 'property_name' as property_name,
      reporter.full_name as reporter_name,
      owner_response.response_text,
      owner_response.publication_status as response_status,
      owner_response.review_revision_number as response_revision_number,
      owner_response.id as current_response_id,
      owner_response.deleted_at as response_deleted_at,
      stay.status as stay_status, stay.joining_date, stay.actual_checkout_date
    from public.property_review_reports report
    left join public.property_reviews r on r.id=report.review_id
    left join public.properties p on p.id=r.property_id
    left join public.property_revisions rev on rev.id=p.approved_revision_id
    left join public.profiles reporter on reporter.id=report.reported_by
    left join public.property_review_responses owner_response on owner_response.id=report.response_id
    left join public.tenant_stays stay on stay.id=r.verified_stay_id
    where (p_status='ALL' or report.status=p_status)
      and (p_search is null or concat_ws(' ',rev.snapshot->>'property_name',r.title,r.review_text,
        report.reason_code,report.explanation,reporter.full_name) ilike '%'||left(p_search,100)||'%')
  )
  select coalesce(jsonb_agg(jsonb_build_object(
    'id',m.id,'reviewId',m.review_id,'responseId',m.response_id,
    'targetType',m.target_type,'targetId',m.target_id,
    'targetAvailable',case when m.target_type='REVIEW'
      then m.review_id is not null and m.review_deleted_at is null
      else m.response_id is not null and m.current_response_id is not null
        and m.response_deleted_at is null end,
    'propertyId',m.property_id,'propertyName',m.property_name,
    'overallRating',m.overall_rating,'title',m.title,'reviewText',m.review_text,
    'reviewStatus',m.review_status,'reasonCode',m.reason_code,'explanation',m.explanation,
    'reporterName',coalesce(m.reporter_name,'Deleted account'),
    'status',m.status,'createdAt',m.created_at,
    'resolutionReason',m.resolution_reason,'responseText',m.response_text,'responseStatus',m.response_status,
    'responseRevisionNumber',m.response_revision_number,
    'responseIsCurrentReviewRevision',m.response_revision_number=m.revision_number,
    'media',coalesce((
      select jsonb_agg(jsonb_build_object('id',media.id,'sortOrder',media.sort_order,'status',media.moderation_status)
        order by media.sort_order,media.id)
      from public.property_review_media media
      where media.review_id=m.review_id and media.upload_status='VERIFIED'
        and media.moderation_status<>'DELETED' and media.deleted_at is null
    ),'[]'::jsonb),
    'verifiedStay',jsonb_build_object('linked',m.tenant_user_id is not null and m.verified_stay_id is not null,
      'status',m.stay_status,'joiningDate',m.joining_date,'actualCheckoutDate',m.actual_checkout_date)
  ) order by m.created_at desc,m.id),'[]'::jsonb) into v_items from (
    select * from matched order by created_at desc,id limit p_limit offset p_offset
  ) m;
  return jsonb_build_object('items',v_items,'totalCount',v_total);
end
$$;

create or replace function public.admin_review_moderate_v1(
  p_target_type text,
  p_target_id uuid,
  p_action text,
  p_reason text
)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_admin uuid := public._property_review_require_admin_v1();
  v_review_id uuid;
  v_author_id uuid;
  v_old_status text;
  v_media_upload_status text;
begin
  if p_target_type is null or p_target_type not in ('REVIEW','RESPONSE','MEDIA')
    or p_action is null or p_action not in ('RESTRICT','RESTORE')
    or char_length(btrim(coalesce(p_reason,''))) not between 5 and 1000 then
    raise exception 'Moderation action and reason are required' using errcode='22023';
  end if;
  if p_target_type='REVIEW' then
    select id,tenant_user_id,publication_status into v_review_id,v_author_id,v_old_status
    from public.property_reviews where id=p_target_id and deleted_at is null for update;
    if not found then raise exception 'Review not found' using errcode='P0002'; end if;
    update public.property_reviews set publication_status=case p_action
      when 'RESTRICT' then 'RESTRICTED' else 'PUBLISHED' end, updated_at=now()
    where id=p_target_id and publication_status<>'DELETED';
  elsif p_target_type='RESPONSE' then
    select review_id,owner_user_id,publication_status into v_review_id,v_author_id,v_old_status
    from public.property_review_responses where id=p_target_id and deleted_at is null for update;
    if not found then raise exception 'Response not found' using errcode='P0002'; end if;
    update public.property_review_responses set publication_status=case p_action
      when 'RESTRICT' then 'RESTRICTED' else 'PUBLISHED' end, updated_at=now()
    where id=p_target_id and publication_status<>'DELETED';
  else
    select review_id,created_by,moderation_status,upload_status
      into v_review_id,v_author_id,v_old_status,v_media_upload_status
    from public.property_review_media where id=p_target_id and deleted_at is null for update;
    if not found then raise exception 'Review image not found' using errcode='P0002'; end if;
    if v_media_upload_status <> 'VERIFIED' then
      raise exception 'Only verified review images can be moderated' using errcode='22023';
    end if;
    update public.property_review_media set moderation_status=case p_action
      when 'RESTRICT' then 'RESTRICTED' else 'APPROVED' end
    where id=p_target_id and upload_status='VERIFIED';
  end if;
  insert into public.property_review_audit_events(review_id,actor_user_id,event_type,previous_values,updated_values,reason)
  values(v_review_id,v_admin,'ADMIN_'||p_action,
    jsonb_build_object('targetType',p_target_type,'targetId',p_target_id,'status',v_old_status),
    jsonb_build_object('status',p_action),btrim(p_reason));
  insert into public.app_notifications(user_id,target_role,title,body,route,category,reference_type,reference_id)
  values(v_author_id,case when p_target_type='RESPONSE' then 'PG_OWNER' else 'TENANT' end,
    'Review content moderation update',
    case when p_action='RESTRICT' then 'Content was restricted after moderation review.'
      else 'Content was restored after moderation review.' end,
    case when p_target_type='RESPONSE' then '/owner/reviews' else '/tenant/reviews/mine' end,
    'REVIEWS','property_review_moderation',p_target_id)
  on conflict(user_id,target_role,title,reference_type,reference_id)
    where reference_type is not null and reference_id is not null do nothing;
  return jsonb_build_object('targetType',p_target_type,'targetId',p_target_id,'status',p_action);
end
$$;

create or replace function public.admin_review_report_resolve_v1(
  p_report_id uuid,
  p_resolution text,
  p_reason text
)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_admin uuid := public._property_review_require_admin_v1();
  v_report public.property_review_reports;
begin
  if p_resolution is null or p_resolution not in ('DISMISSED','ACTIONED')
    or char_length(btrim(coalesce(p_reason,''))) not between 3 and 1000 then
    raise exception 'Report resolution and reason are required' using errcode='22023';
  end if;
  select * into v_report from public.property_review_reports
  where id=p_report_id for update;
  if not found or v_report.status<>'OPEN' then
    raise exception 'Open report not found' using errcode='P0002';
  end if;
  update public.property_review_reports
  set status=p_resolution,reviewed_by=v_admin,resolution_reason=btrim(p_reason),resolved_at=now()
  where id=p_report_id;
  insert into public.property_review_audit_events(review_id,actor_user_id,event_type,previous_values,updated_values,reason)
  values(v_report.review_id,v_admin,'ADMIN_REPORT_'||p_resolution,
    jsonb_build_object('reportId',p_report_id,'status','OPEN'),
    jsonb_build_object('reportId',p_report_id,'status',p_resolution),btrim(p_reason));
  return jsonb_build_object('id',p_report_id,'status',p_resolution);
end
$$;

create or replace function public._property_review_media_reserve_v1(
  p_review_id uuid,
  p_user_id uuid,
  p_bucket_name text,
  p_content_type text,
  p_file_size_bytes bigint
)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_review public.property_reviews;
  v_media_id uuid := gen_random_uuid();
  v_upload_key text;
  v_object_key text;
  v_sort_order smallint;
begin
  if p_bucket_name is null or p_bucket_name<>'pgbuddy-review-private'
    or p_content_type not in ('image/jpeg','image/png','image/webp')
    or p_file_size_bytes not between 1 and 5242880 then
    raise exception 'Invalid review image reservation' using errcode='22023';
  end if;
  select * into v_review from public.property_reviews
  where id=p_review_id and tenant_user_id=p_user_id
    and publication_status='PUBLISHED' and deleted_at is null
  for update;
  if not found then raise exception 'Review not found or access denied' using errcode='42501'; end if;
  select min(slot)::smallint into v_sort_order
  from generate_series(0,3) as slots(slot)
  where not exists (
    select 1 from public.property_review_media m
    where m.review_id=p_review_id and m.deleted_at is null and m.sort_order=slots.slot
  );
  if v_sort_order is null or (select count(*) from public.property_review_media
    where review_id=p_review_id and deleted_at is null)>=4 then
    raise exception 'REVIEW_MEDIA_LIMIT_REACHED' using errcode='22023';
  end if;
  v_upload_key := 'reviews/'||p_review_id::text||'/uploads/'||v_media_id::text||'/'||gen_random_uuid()::text;
  v_object_key := 'reviews/'||p_review_id::text||'/private/'||v_media_id::text;
  insert into public.property_review_media(
    id,review_id,created_by,bucket_name,upload_key,object_key,content_type,file_size_bytes,
    sort_order,upload_expires_at
  ) values(v_media_id,p_review_id,p_user_id,p_bucket_name,v_upload_key,v_object_key,
    p_content_type,p_file_size_bytes,v_sort_order,now()+interval '15 minutes');
  return jsonb_build_object('id',v_media_id,'uploadKey',v_upload_key,'objectKey',v_object_key,
    'expiresAt',now()+interval '15 minutes','sortOrder',v_sort_order);
end
$$;

create or replace function public._property_review_media_finalize_v1(
  p_media_id uuid,
  p_user_id uuid,
  p_finalization_token uuid,
  p_checksum text,
  p_final_size bigint,
  p_final_content_type text
)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_media public.property_review_media;
begin
  select * into v_media from public.property_review_media
  where id=p_media_id and created_by=p_user_id for update;
  if not found or v_media.review_id is null or v_media.deleted_at is not null
    or v_media.upload_status <> 'FINALIZING'
    or v_media.finalization_token is distinct from p_finalization_token
    or v_media.finalization_expires_at is null or v_media.finalization_expires_at <= now()
    or not exists (
      select 1 from public.property_reviews r
      where r.id=v_media.review_id and r.tenant_user_id=p_user_id
        and r.publication_status='PUBLISHED' and r.deleted_at is null
    )
    or p_checksum is null or p_final_content_type is null
    or p_final_size not between 1 and 5242880
    or p_final_content_type not in ('image/jpeg','image/png','image/webp')
    or p_final_content_type<>v_media.content_type
    or p_checksum !~ '^[0-9a-f]{64}$' then
    raise exception 'Review image verification failed' using errcode='42501';
  end if;
  update public.property_review_media
  set upload_status='VERIFIED', moderation_status='APPROVED',
      checksum=p_checksum,file_size_bytes=p_final_size,verified_at=now(),
      finalization_token=null,finalization_expires_at=null
  where id=p_media_id;
  return jsonb_build_object('id',p_media_id,'status','VERIFIED');
end
$$;

create or replace function public._property_review_media_begin_finalize_v1(
  p_media_id uuid,
  p_user_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_media public.property_review_media;
  v_token uuid;
  v_expires_at timestamptz;
begin
  select * into v_media
  from public.property_review_media
  where id=p_media_id and created_by=p_user_id
  for update;
  if not found or v_media.review_id is null or v_media.deleted_at is not null
    or not exists (
      select 1 from public.property_reviews r
      where r.id=v_media.review_id and r.tenant_user_id=p_user_id
        and r.publication_status='PUBLISHED' and r.deleted_at is null
    ) then
    raise exception 'Review image reservation not found' using errcode='42501';
  end if;
  if v_media.upload_status='VERIFIED' then
    return jsonb_build_object('id',v_media.id,'status','VERIFIED');
  end if;
  if v_media.upload_status<>'PENDING' or v_media.upload_expires_at<=now() then
    raise exception 'Review image reservation expired or is already finalizing'
      using errcode='40001';
  end if;
  v_token := gen_random_uuid();
  v_expires_at := now()+interval '10 minutes';
  update public.property_review_media
  set upload_status='FINALIZING',finalization_token=v_token,
      finalization_expires_at=v_expires_at
  where id=p_media_id;
  return jsonb_build_object(
    'id',v_media.id,'status','FINALIZING','bucketName',v_media.bucket_name,
    'uploadKey',v_media.upload_key,'objectKey',v_media.object_key,
    'contentType',v_media.content_type,'fileSizeBytes',v_media.file_size_bytes,
    'finalizationToken',v_token,'finalizationExpiresAt',v_expires_at
  );
end
$$;

create or replace function public._property_review_media_read_v1(p_media_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select jsonb_build_object('bucketName',m.bucket_name,'objectKey',m.object_key)
  from public.property_review_media m
  join public.property_reviews r on r.id=m.review_id
  join public.properties p on p.id=r.property_id
  join public.property_revisions rev on rev.id=p.approved_revision_id and rev.status='APPROVED'
  join public.property_locations l on l.property_id=p.id and l.verification_status='VERIFIED'
  join public.profiles owner_profile on owner_profile.id=p.owner_id
  where m.id=p_media_id and m.upload_status='VERIFIED' and m.moderation_status='APPROVED'
    and m.deleted_at is null and r.publication_status='PUBLISHED' and r.deleted_at is null
    and p.deleted_at is null and p.approval_status='APPROVED'
    and p.listing_status='PUBLISHED' and p.publication_status='PUBLISHED'
    and owner_profile.account_status='ACTIVE' and owner_profile.registration_status='COMPLETED'
$$;

create or replace function public.tenant_review_media_read_v1(p_media_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_user_id uuid := auth.uid();
  v_result jsonb;
begin
  if not public._property_review_active_actor_v1(v_user_id, 'TENANT') then
    raise exception 'Active Tenant account required' using errcode='42501';
  end if;
  select jsonb_build_object('bucketName',m.bucket_name,'objectKey',m.object_key)
  into v_result
  from public.property_review_media m
  join public.property_reviews r on r.id=m.review_id
  where m.id=p_media_id and m.created_by=v_user_id
    and m.upload_status='VERIFIED' and m.deleted_at is null
    and r.tenant_user_id=v_user_id and r.deleted_at is null;
  if v_result is null then raise exception 'Review image not found' using errcode='P0002'; end if;
  return v_result;
end
$$;

create or replace function public.admin_review_media_read_v1(p_media_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_result jsonb;
begin
  perform public._property_review_require_admin_v1();
  select jsonb_build_object('bucketName',m.bucket_name,'objectKey',m.object_key)
  into v_result
  from public.property_review_media m
  where m.id=p_media_id and m.upload_status='VERIFIED'
    and m.moderation_status<>'DELETED' and m.deleted_at is null;
  if v_result is null then raise exception 'Review image not found' using errcode='P0002'; end if;
  return v_result;
end
$$;

create or replace function public._property_review_media_cleanup_v1(p_limit integer default 100)
returns table(
  bucket_name text,
  upload_key text,
  object_key text,
  media_id uuid,
  cleanup_token uuid
)
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
begin
  if p_limit is null or p_limit not between 1 and 500 then raise exception 'Invalid cleanup batch limit'; end if;
  return query
  with stale as (
    select m.id,
      (m.upload_status='VERIFIED' and m.review_id is not null and m.created_by is not null
        and m.upload_cleanup_completed_at is null) as staging_only
    from public.property_review_media m
    where (
      (m.upload_status in ('PENDING','FAILED') and m.upload_expires_at<now())
      or (m.upload_status='FINALIZING' and m.finalization_expires_at<=now())
      or (m.upload_status='DELETED'
        and (m.finalization_expires_at is null or m.finalization_expires_at<=now()))
      or (m.upload_status='VERIFIED' and m.review_id is not null and m.created_by is not null
        and m.upload_cleanup_completed_at is null)
      or ((m.review_id is null or m.created_by is null)
        and (m.finalization_expires_at is null or m.finalization_expires_at<=now()))
    )
      and m.cleanup_completed_at is null
      and (m.cleanup_claimed_at is null or m.cleanup_claimed_at < now()-interval '10 minutes')
    order by m.upload_expires_at,m.id
    limit p_limit for update skip locked
  ), claimed as (
  update public.property_review_media m
  set upload_status=case when stale.staging_only then 'VERIFIED' else 'DELETED' end,
      moderation_status=case when stale.staging_only then m.moderation_status else 'DELETED' end,
      deleted_at=case when stale.staging_only then m.deleted_at else coalesce(m.deleted_at,now()) end,
      finalization_token=case when stale.staging_only then m.finalization_token else null end,
      finalization_expires_at=case when stale.staging_only then m.finalization_expires_at else null end,
      cleanup_claimed_at=now(),cleanup_claim_token=gen_random_uuid()
  from stale
  where m.id=stale.id
  returning m.bucket_name,m.upload_key,
    case when stale.staging_only then null else m.object_key end as object_key,
    m.id,m.cleanup_claim_token
  )
  select claimed.bucket_name,claimed.upload_key,claimed.object_key,claimed.id,claimed.cleanup_claim_token
  from claimed;
end
$$;

create or replace function public._property_review_media_cleanup_complete_v1(
  p_media_id uuid,
  p_cleanup_token uuid,
  p_staging_only boolean
)
returns boolean
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
begin
  if p_cleanup_token is null or p_staging_only is null then
    raise exception 'Cleanup lease token and object scope are required' using errcode='22023';
  end if;
  if p_staging_only then
    update public.property_review_media
    set upload_cleanup_completed_at=now(),cleanup_claimed_at=null,cleanup_claim_token=null
    where id=p_media_id and upload_status='VERIFIED'
      and cleanup_claim_token=p_cleanup_token and upload_cleanup_completed_at is null;
    if found then return true; end if;
    return exists (
      select 1 from public.property_review_media
      where id=p_media_id and upload_status='VERIFIED'
        and upload_cleanup_completed_at is not null
    );
  else
    update public.property_review_media
    set cleanup_completed_at=now(),cleanup_claimed_at=null,cleanup_claim_token=null
    where id=p_media_id and upload_status='DELETED'
      and cleanup_claim_token=p_cleanup_token and cleanup_completed_at is null;
    return found;
  end if;
end
$$;

create or replace function public._property_review_media_staging_cleanup_complete_v1(p_media_id uuid)
returns boolean
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
begin
  update public.property_review_media
  set upload_cleanup_completed_at=now(),cleanup_claimed_at=null,cleanup_claim_token=null
  where id=p_media_id and upload_status='VERIFIED'
    and upload_cleanup_completed_at is null;
  if found then return true; end if;
  return exists (
    select 1 from public.property_review_media
    where id=p_media_id and upload_status='VERIFIED'
      and upload_cleanup_completed_at is not null
  );
end
$$;

create or replace function public._property_review_retention_purge_v1(
  p_before timestamptz,
  p_limit integer default 100
)
returns integer
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_count integer;
begin
  if p_before is null or p_before>now()-interval '365 days'
    or p_limit is null or p_limit not between 1 and 500 then
    raise exception 'Review retention purge requires a cutoff at least 365 days old'
      using errcode='22023';
  end if;
  with purge as (
    select id from public.property_review_reports
    where created_at<p_before
      and (explanation is not null or resolution_reason is not null)
    order by created_at,id limit p_limit for update skip locked
  )
  update public.property_review_reports report
  set explanation=null,resolution_reason=null
  from purge where report.id=purge.id;
  get diagnostics v_count = row_count;
  return v_count;
end
$$;

-- Apply rating predicates inside the existing pre-pagination WHERE clauses.
do $migration$
declare
  v_definition text;
  v_updated text;
  v_needle text := 'and (p_city is null';
  v_replacement text := 'and public._property_review_matches_filters_v1(p.id, coalesce(nullif(current_setting(''app.property_review_filters'', true), '''')::jsonb, ''{}''::jsonb))' || E'\n        ' || v_needle;
  v_occurrences integer;
begin
  select pg_get_functiondef(
    'public.get_public_property_listings_v3(integer,integer,text,text,text,text,text,boolean,text,text,text)'::regprocedure
  ) into v_definition;
  v_definition := replace(v_definition,E'\r\n',E'\n');
  v_occurrences := (length(v_definition)-length(replace(v_definition,v_needle,''))) / length(v_needle);
  if v_occurrences <> 2 then
    raise exception 'Expected both public listing rating filter locations; found %',v_occurrences;
  end if;
  v_updated := replace(v_definition,v_needle,v_replacement);
  if v_updated = v_definition then
    raise exception 'Public listing rating filter insertion failed';
  end if;
  execute v_updated;
end
$migration$;

do $migration$
declare
  v_definition text;
  v_updated text;
  v_needle text := 'where c.distance_m<=p_radius_meters';
  v_replacement text := v_needle || E'\n      and public._property_review_matches_filters_v1(c.id, coalesce(nullif(current_setting(''app.property_review_filters'', true), '''')::jsonb, ''{}''::jsonb))';
  v_occurrences integer;
begin
  select pg_get_functiondef(
    'public.nearby_properties_v1(double precision,double precision,integer,jsonb,integer,integer)'::regprocedure
  ) into v_definition;
  v_definition := replace(v_definition,E'\r\n',E'\n');
  v_occurrences := (length(v_definition)-length(replace(v_definition,v_needle,''))) / length(v_needle);
  if v_occurrences <> 1 then
    raise exception 'Expected one nearby distance filter location; found %',v_occurrences;
  end if;
  v_updated := replace(v_definition,v_needle,v_replacement);
  if v_updated = v_definition then
    raise exception 'Expected nearby distance filter location was not found';
  end if;
  execute v_updated;
end
$migration$;

create or replace function public.get_public_property_listings_reviews_v1(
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
  p_nearby_distance_code text default null,
  p_review_filters jsonb default '{}'::jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_result jsonb;
begin
  perform public._property_review_validate_filters_v1(p_review_filters);
  perform set_config('app.property_review_filters',coalesce(p_review_filters,'{}'::jsonb)::text,true);
  v_result := public.get_public_property_listings_v4(
    p_limit,p_offset,p_search,p_city,p_locality,p_category,p_amenity_code,
    p_food_available,p_food_type,p_nearby_facility_code,p_nearby_distance_code
  );
  return jsonb_build_object(
    'items',coalesce((
      select jsonb_agg(e.item || jsonb_build_object(
        'ratingSummary',public._property_review_summary_v1((e.item->>'id')::uuid)
      ) order by e.ordinality)
      from jsonb_array_elements(coalesce(v_result->'items','[]'::jsonb))
        with ordinality as e(item,ordinality)
    ),'[]'::jsonb),
    'totalCount',coalesce(v_result->'totalCount','0'::jsonb)
  );
end
$$;

create or replace function public.nearby_properties_reviews_v1(
  p_latitude double precision,
  p_longitude double precision,
  p_radius_meters integer default 5000,
  p_filters jsonb default '{}',
  p_offset integer default 0,
  p_limit integer default 24
)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_review_filters jsonb := '{}'::jsonb;
  v_base_filters jsonb := coalesce(p_filters,'{}'::jsonb);
  v_key text;
  v_result jsonb;
begin
  if jsonb_typeof(v_base_filters)<>'object' then
    raise exception 'Nearby filters must be a JSON object' using errcode='22023';
  end if;
  for v_key in select key from jsonb_each(v_base_filters)
    where key in ('minimumRating','FOOD_QUALITY','CLEANLINESS','MAINTENANCE',
      'OWNER_BEHAVIOUR','ROOM_FACILITIES','SAFETY_SECURITY','VALUE_FOR_MONEY','WIFI_UTILITIES')
  loop
    v_review_filters := v_review_filters || jsonb_build_object(v_key,v_base_filters->v_key);
  end loop;
  perform public._property_review_validate_filters_v1(v_review_filters);
  v_base_filters := v_base_filters - array[
    'minimumRating','FOOD_QUALITY','CLEANLINESS','MAINTENANCE','OWNER_BEHAVIOUR',
    'ROOM_FACILITIES','SAFETY_SECURITY','VALUE_FOR_MONEY','WIFI_UTILITIES'
  ];
  perform set_config('app.property_review_filters',v_review_filters::text,true);
  v_result := public.nearby_properties_v1(
    p_latitude,p_longitude,p_radius_meters,v_base_filters,p_offset,p_limit
  );
  return jsonb_build_object(
    'totalCount',coalesce(v_result->'totalCount','0'::jsonb),
    'items',coalesce((
      select jsonb_agg(e.item || jsonb_build_object(
        'ratingSummary',public._property_review_summary_v1((e.item->>'id')::uuid)
      ) order by e.ordinality)
      from jsonb_array_elements(coalesce(v_result->'items','[]'::jsonb))
        with ordinality as e(item,ordinality)
    ),'[]'::jsonb)
  );
end
$$;

revoke all on function public._property_review_audit_immutable_v1() from public,anon,authenticated;
revoke all on function public._property_review_check_stay_v1() from public,anon,authenticated;
revoke all on function public._property_review_active_actor_v1(uuid,text) from public,anon,authenticated;
revoke all on function public._property_review_require_admin_v1() from public,anon,authenticated;
revoke all on function public._property_review_summary_v1(uuid) from public,anon,authenticated;
revoke all on function public._property_review_validate_filters_v1(jsonb) from public,anon,authenticated;
revoke all on function public._property_review_matches_filters_v1(uuid,jsonb) from public,anon,authenticated;
revoke all on function public._tenant_review_save_v1(uuid,uuid,smallint,text,text,jsonb,boolean,uuid,integer) from public,anon,authenticated;
revoke all on function public._property_review_owner_check_v1(uuid,uuid) from public,anon,authenticated;
revoke all on function public._property_review_media_reserve_v1(uuid,uuid,text,text,bigint) from public,anon,authenticated;
revoke all on function public._property_review_media_begin_finalize_v1(uuid,uuid) from public,anon,authenticated;
revoke all on function public._property_review_media_finalize_v1(uuid,uuid,uuid,text,bigint,text) from public,anon,authenticated;
revoke all on function public._property_review_media_staging_cleanup_complete_v1(uuid) from public,anon,authenticated;
revoke all on function public._property_review_media_read_v1(uuid) from public,anon,authenticated;
revoke all on function public.tenant_review_media_read_v1(uuid) from public,anon;
revoke all on function public.admin_review_media_read_v1(uuid) from public,anon;
revoke all on function public._property_review_media_cleanup_v1(integer) from public,anon,authenticated;
revoke all on function public._property_review_media_cleanup_complete_v1(uuid,uuid,boolean) from public,anon,authenticated;
revoke all on function public._property_review_retention_purge_v1(timestamptz,integer) from public,anon,authenticated;
grant execute on function public._property_review_media_reserve_v1(uuid,uuid,text,text,bigint) to service_role;
grant execute on function public._property_review_media_begin_finalize_v1(uuid,uuid) to service_role;
grant execute on function public._property_review_media_finalize_v1(uuid,uuid,uuid,text,bigint,text) to service_role;
grant execute on function public._property_review_media_staging_cleanup_complete_v1(uuid) to service_role;
grant execute on function public._property_review_media_read_v1(uuid) to service_role;
grant execute on function public._property_review_media_cleanup_v1(integer) to service_role;
grant execute on function public._property_review_media_cleanup_complete_v1(uuid,uuid,boolean) to service_role;
grant execute on function public._property_review_retention_purge_v1(timestamptz,integer) to service_role;

revoke all on function public.tenant_review_eligibility_v1(uuid) from public,anon;
revoke all on function public.tenant_review_create_v1(uuid,smallint,text,text,jsonb,boolean,uuid) from public,anon;
revoke all on function public.tenant_review_update_v1(uuid,integer,smallint,text,text,jsonb,boolean,uuid) from public,anon;
revoke all on function public.tenant_review_delete_v1(uuid) from public,anon;
revoke all on function public.tenant_review_media_delete_v1(uuid) from public,anon;
revoke all on function public.tenant_my_reviews_v1(integer,integer) from public,anon;
revoke all on function public.owner_review_summary_v1(uuid) from public,anon;
revoke all on function public.owner_reviews_list_v1(uuid,smallint,text,smallint,date,date,boolean,boolean,boolean,text,text,integer,integer) from public,anon;
revoke all on function public.owner_review_details_v1(uuid) from public,anon;
revoke all on function public.owner_review_response_save_v1(uuid,text) from public,anon;
revoke all on function public.owner_review_response_delete_v1(uuid) from public,anon;
revoke all on function public.public_property_rating_summary_v1(uuid) from public;
revoke all on function public.public_property_rating_summaries_v1(uuid[]) from public;
revoke all on function public.public_property_reviews_v1(uuid,smallint,text,smallint,boolean,text,text,integer,integer) from public;
revoke all on function public.get_public_property_listings_reviews_v1(integer,integer,text,text,text,text,text,boolean,text,text,text,jsonb) from public;
revoke all on function public.nearby_properties_reviews_v1(double precision,double precision,integer,jsonb,integer,integer) from public;
revoke all on function public.tenant_review_helpful_toggle_v1(uuid) from public,anon;
revoke all on function public.property_review_report_v1(uuid,uuid,text,text) from public,anon;
revoke all on function public.admin_review_summary_v1() from public,anon,authenticated;
revoke all on function public.admin_review_reports_list_v1(text,text,integer,integer) from public,anon,authenticated;
revoke all on function public.admin_review_moderate_v1(text,uuid,text,text) from public,anon,authenticated;
revoke all on function public.admin_review_report_resolve_v1(uuid,text,text) from public,anon,authenticated;

grant execute on function public.tenant_review_eligibility_v1(uuid) to authenticated;
grant execute on function public.tenant_review_create_v1(uuid,smallint,text,text,jsonb,boolean,uuid) to authenticated;
grant execute on function public.tenant_review_update_v1(uuid,integer,smallint,text,text,jsonb,boolean,uuid) to authenticated;
grant execute on function public.tenant_review_delete_v1(uuid) to authenticated;
grant execute on function public.tenant_review_media_delete_v1(uuid) to authenticated;
grant execute on function public.tenant_review_media_read_v1(uuid) to authenticated;
grant execute on function public.admin_review_media_read_v1(uuid) to authenticated;
grant execute on function public.tenant_my_reviews_v1(integer,integer) to authenticated;
grant execute on function public.owner_review_summary_v1(uuid) to authenticated;
grant execute on function public.owner_reviews_list_v1(uuid,smallint,text,smallint,date,date,boolean,boolean,boolean,text,text,integer,integer) to authenticated;
grant execute on function public.owner_review_details_v1(uuid) to authenticated;
grant execute on function public.owner_review_response_save_v1(uuid,text) to authenticated;
grant execute on function public.owner_review_response_delete_v1(uuid) to authenticated;
grant execute on function public.public_property_rating_summary_v1(uuid) to anon,authenticated;
grant execute on function public.public_property_rating_summaries_v1(uuid[]) to anon,authenticated;
grant execute on function public.public_property_reviews_v1(uuid,smallint,text,smallint,boolean,text,text,integer,integer) to anon,authenticated;
grant execute on function public.get_public_property_listings_reviews_v1(integer,integer,text,text,text,text,text,boolean,text,text,text,jsonb) to anon,authenticated;
grant execute on function public.nearby_properties_reviews_v1(double precision,double precision,integer,jsonb,integer,integer) to anon,authenticated;
grant execute on function public.tenant_review_helpful_toggle_v1(uuid) to authenticated;
grant execute on function public.property_review_report_v1(uuid,uuid,text,text) to authenticated;
grant execute on function public.admin_review_summary_v1() to authenticated;
grant execute on function public.admin_review_reports_list_v1(text,text,integer,integer) to authenticated;
grant execute on function public.admin_review_moderate_v1(text,uuid,text,text) to authenticated;
grant execute on function public.admin_review_report_resolve_v1(uuid,text,text) to authenticated;

notify pgrst,'reload schema';
commit;
