begin;

-- Admin review-center RPCs are deliberately separate from the deployed M40 migration.

create or replace function public.admin_review_center_summary_v1()
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_admin uuid := public._property_review_require_admin_v1();
  v_result jsonb;
begin
  with published as (
    select r.id, r.property_id, r.overall_rating, r.title, r.review_text
    from public.property_reviews r
    where r.publication_status = 'PUBLISHED' and r.deleted_at is null
  )
  select jsonb_build_object(
    'totalActiveReviews', (select count(*) from public.property_reviews r where r.deleted_at is null),
    'publishedReviews', (select count(*) from published),
    'writtenReviews', (select count(*) from published r
      where nullif(btrim(coalesce(r.title, '')), '') is not null
        or nullif(btrim(coalesce(r.review_text, '')), '') is not null),
    'reviewsWithPhotos', (select count(distinct r.id) from published r
      join public.property_review_media m on m.review_id = r.id
      where m.upload_status = 'VERIFIED' and m.moderation_status = 'APPROVED' and m.deleted_at is null),
    'positiveReviews', (select count(*) from published where overall_rating >= 4),
    'neutralReviews', (select count(*) from published where overall_rating = 3),
    'negativeReviews', (select count(*) from published where overall_rating <= 2),
    'averageRating', (select round(avg(overall_rating)::numeric, 2) from published),
    'publishedRatingCount', (select count(*) from published),
    'reportedReviews', (select count(distinct report.review_id) from public.property_review_reports report
      join public.property_reviews r on r.id = report.review_id
      where report.status = 'OPEN' and r.deleted_at is null),
    'pendingReports', (select count(*) from public.property_review_reports where status = 'OPEN'),
    'restrictedReviews', (select count(*) from public.property_reviews
      where publication_status = 'RESTRICTED' and deleted_at is null),
    'deletedReviews', (select count(*) from public.property_reviews
      where publication_status = 'DELETED' and deleted_at is not null),
    'ownerResponses', (select count(*) from public.property_review_responses
      where deleted_at is null and publication_status <> 'DELETED'),
    'reviewsAwaitingResponse', (select count(*) from published r
      where not exists (select 1 from public.property_review_responses response
        where response.review_id = r.id and response.deleted_at is null
          and response.publication_status = 'PUBLISHED'
          and response.review_revision_number = (select current_review.revision_number
            from public.property_reviews current_review where current_review.id = r.id))),
    'propertiesWithReviews', (select count(distinct property_id) from published),
    'propertiesWithoutReviews', (select count(*) from public.properties p
      where p.deleted_at is null and not exists (select 1 from published r where r.property_id = p.id)),
    'ratingDistribution', coalesce((select jsonb_object_agg(stars::text, rating_count)
      from (select stars, count(published_review.id) as rating_count
        from generate_series(1, 5) as distribution(stars)
        left join published published_review on published_review.overall_rating = stars
        group by stars) distribution), '{}'::jsonb),
    'categoryRatings', coalesce((select jsonb_object_agg(category_code,
      jsonb_build_object('average', average_rating, 'count', rating_count))
      from (select category.category_code,
          round(avg(category.rating)::numeric, 2) as average_rating,
          count(*) as rating_count
        from public.property_review_category_ratings category
        join published r on r.id = category.review_id
        group by category.category_code) category_totals), '{}'::jsonb)
  ) into v_result;
  return v_result;
end
$$;

create or replace function public.admin_review_center_list_v1(
  p_status text default 'ALL',
  p_search text default null,
  p_property_id uuid default null,
  p_owner_id uuid default null,
  p_state text default null,
  p_city text default null,
  p_locality text default null,
  p_category text default null,
  p_rating smallint default null,
  p_from_date date default null,
  p_to_date date default null,
  p_anonymous boolean default null,
  p_has_photos boolean default null,
  p_has_written boolean default null,
  p_has_response boolean default null,
  p_reported boolean default null,
  p_sort text default 'NEWEST',
  p_limit integer default 25,
  p_offset integer default 0
)
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_admin uuid := public._property_review_require_admin_v1();
  v_items jsonb;
  v_total integer;
begin
  if p_status is null or p_status not in ('ALL', 'PUBLISHED', 'RESTRICTED', 'DELETED')
    or p_rating is not null and p_rating not between 1 and 5
    or p_from_date is not null and p_to_date is not null and p_from_date > p_to_date
    or p_sort is null or p_sort not in ('NEWEST', 'OLDEST', 'HIGHEST', 'LOWEST')
    or p_limit is null or p_limit not between 1 and 50
    or p_offset is null or p_offset < 0 then
    raise exception 'Invalid review-center filters' using errcode = '22023';
  end if;

  with base as (
    select r.id, r.property_id, r.tenant_user_id, r.verified_stay_id,
      r.overall_rating, r.title, r.review_text, r.is_anonymous,
      r.publication_status, r.revision_number, r.created_at, r.updated_at, r.edited_at,
      p.property_code,
      coalesce(revision.snapshot ->> 'property_name', p.property_name) as property_name,
      coalesce(revision.snapshot ->> 'property_category', p.property_category) as property_category,
      coalesce(revision.snapshot -> 'location' ->> 'state', location.state) as state,
      coalesce(revision.snapshot -> 'location' ->> 'city', location.city) as city,
      coalesce(revision.snapshot -> 'location' ->> 'locality', location.locality) as locality,
      owner.full_name as owner_name,
      tenant.full_name as tenant_name,
      (select count(*) from public.property_review_category_ratings category
        where category.review_id = r.id) as category_count,
      (select count(*) from public.property_review_media media
        where media.review_id = r.id and media.upload_status = 'VERIFIED'
          and media.deleted_at is null) as photo_count,
      (select count(*) from public.property_review_helpful_votes vote
        where vote.review_id = r.id) as helpful_count,
      (select count(*) from public.property_review_reports report
        where report.review_id = r.id) as report_count,
      (select count(*) from public.property_review_reports report
        where report.review_id = r.id and report.status = 'OPEN') as pending_report_count,
      exists (select 1 from public.property_review_responses response
        where response.review_id = r.id and response.deleted_at is null) as has_response,
      (select response.publication_status from public.property_review_responses response
        where response.review_id = r.id and response.deleted_at is null
        order by response.updated_at desc, response.id limit 1) as response_status,
      exists (select 1 from public.property_review_reports report
        where report.review_id = r.id and report.status = 'OPEN') as has_open_report,
      exists (select 1 from public.property_review_media media
        where media.review_id = r.id and media.upload_status = 'VERIFIED'
          and media.moderation_status = 'APPROVED' and media.deleted_at is null) as has_approved_photo
    from public.property_reviews r
    join public.properties p on p.id = r.property_id
    left join public.property_revisions revision on revision.id = p.approved_revision_id
    left join public.property_locations location on location.property_id = p.id
    left join public.profiles owner on owner.id = p.owner_id
    left join public.profiles tenant on tenant.id = r.tenant_user_id
  ), matched as (
    select base.*
    from base
    where (p_status = 'ALL' or base.publication_status = p_status)
      and (p_property_id is null or base.property_id = p_property_id)
      and (p_owner_id is null or exists (select 1 from public.properties p
        where p.id = base.property_id and p.owner_id = p_owner_id))
      and (p_state is null or base.state ilike '%' || left(p_state, 80) || '%')
      and (p_city is null or base.city ilike '%' || left(p_city, 80) || '%')
      and (p_locality is null or base.locality ilike '%' || left(p_locality, 120) || '%')
      and (p_category is null or base.property_category = p_category)
      and (p_rating is null or base.overall_rating = p_rating)
      and (p_from_date is null or (base.created_at at time zone 'Asia/Kolkata')::date >= p_from_date)
      and (p_to_date is null or (base.created_at at time zone 'Asia/Kolkata')::date <= p_to_date)
      and (p_anonymous is null or base.is_anonymous = p_anonymous)
      and (p_has_photos is null or base.has_approved_photo = p_has_photos)
      and (p_has_written is null or
        (nullif(btrim(coalesce(base.title, '')), '') is not null
          or nullif(btrim(coalesce(base.review_text, '')), '') is not null) = p_has_written)
      and (p_has_response is null or base.has_response = p_has_response)
      and (p_reported is null or base.has_open_report = p_reported)
      and (p_search is null or concat_ws(' ', base.property_name, base.property_code,
        base.owner_name, case when base.is_anonymous then 'Anonymous Verified Tenant' else base.tenant_name end,
        base.title, base.review_text) ilike '%' || left(p_search, 100) || '%'
        or lower(base.id::text) = lower(btrim(p_search)))
  ), counted as (
    select matched.*, count(*) over () as total_count from matched
  ), page as (
    select * from counted
    order by
      case when p_sort = 'OLDEST' then created_at end asc,
      case when p_sort = 'HIGHEST' then overall_rating end desc,
      case when p_sort = 'LOWEST' then overall_rating end asc,
      case when p_sort = 'NEWEST' then created_at end desc,
      id
    limit p_limit offset p_offset
  )
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', m.id, 'propertyId', m.property_id, 'propertyCode', m.property_code,
    'propertyName', m.property_name, 'propertyCategory', m.property_category,
    'state', m.state, 'city', m.city, 'locality', m.locality,
    'ownerName', m.owner_name,
    'tenantName', case when m.is_anonymous then 'Anonymous Verified Tenant' else m.tenant_name end,
    'isAnonymous', m.is_anonymous, 'verifiedTenant', true,
    'overallRating', m.overall_rating, 'title', left(m.title, 100),
    'reviewText', left(m.review_text, 180),
    'categoryCount', m.category_count, 'photoCount', m.photo_count,
    'helpfulCount', m.helpful_count, 'reportCount', m.report_count,
    'pendingReportCount', m.pending_report_count, 'hasResponse', m.has_response,
    'responseStatus', m.response_status, 'status', m.publication_status,
    'revisionNumber', m.revision_number, 'createdAt', m.created_at,
    'updatedAt', m.updated_at, 'editedAt', m.edited_at
  ) order by
    case when p_sort = 'OLDEST' then m.created_at end asc,
    case when p_sort = 'HIGHEST' then m.overall_rating end desc,
    case when p_sort = 'LOWEST' then m.overall_rating end asc,
    case when p_sort = 'NEWEST' then m.created_at end desc,
    m.id), '[]'::jsonb),
    coalesce(max(m.total_count)::integer, (select count(*)::integer from matched))
  into v_items, v_total
  from page m;
  return jsonb_build_object('items', v_items, 'totalCount', v_total);
end
$$;

create or replace function public.admin_review_center_detail_v1(p_review_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_admin uuid := public._property_review_require_admin_v1();
  v_result jsonb;
begin
  select jsonb_build_object(
    'id', r.id, 'propertyId', r.property_id, 'tenantReference', r.tenant_user_id,
    'propertyCode', p.property_code,
    'propertyName', coalesce(revision.snapshot ->> 'property_name', p.property_name),
    'propertyCategory', coalesce(revision.snapshot ->> 'property_category', p.property_category),
    'state', coalesce(revision.snapshot -> 'location' ->> 'state', location.state),
    'city', coalesce(revision.snapshot -> 'location' ->> 'city', location.city),
    'locality', coalesce(revision.snapshot -> 'location' ->> 'locality', location.locality),
    'ownerName', owner.full_name,
    'tenantName', case when r.is_anonymous then 'Anonymous Verified Tenant' else tenant.full_name end,
    'verifiedTenant', true,
    'verifiedStayId', r.verified_stay_id, 'overallRating', r.overall_rating,
    'title', r.title, 'reviewText', r.review_text, 'isAnonymous', r.is_anonymous,
    'status', r.publication_status, 'revisionNumber', r.revision_number,
    'createdAt', r.created_at, 'updatedAt', r.updated_at, 'editedAt', r.edited_at,
    'property', jsonb_build_object(
      'id', p.id, 'propertyCode', p.property_code,
      'name', coalesce(revision.snapshot ->> 'property_name', p.property_name),
      'category', coalesce(revision.snapshot ->> 'property_category', p.property_category),
      'ownerName', owner.full_name,
      'state', coalesce(revision.snapshot -> 'location' ->> 'state', location.state),
      'city', coalesce(revision.snapshot -> 'location' ->> 'city', location.city),
      'locality', coalesce(revision.snapshot -> 'location' ->> 'locality', location.locality)
    ),
    'tenant', jsonb_build_object(
      'id', tenant.id, 'name', tenant.full_name,
      'publicName', case when r.is_anonymous then 'Anonymous Verified Tenant' else tenant.full_name end,
      'anonymous', r.is_anonymous, 'stayStatus', stay.status,
      'joiningDate', stay.joining_date, 'actualCheckoutDate', stay.actual_checkout_date
    ),
    'categories', coalesce((select jsonb_object_agg(category.category_code, category.rating)
      from public.property_review_category_ratings category where category.review_id = r.id), '{}'::jsonb),
    'categoryCount', (select count(*) from public.property_review_category_ratings category
      where category.review_id = r.id),
    'photoCount', (select count(*) from public.property_review_media media
      where media.review_id = r.id and media.upload_status = 'VERIFIED' and media.deleted_at is null),
    'helpfulCount', (select count(*) from public.property_review_helpful_votes vote
      where vote.review_id = r.id),
    'reportCount', (select count(*) from public.property_review_reports report
      where report.review_id = r.id),
    'reportsTruncated', (select count(*) > 100 from public.property_review_reports report
      where report.review_id = r.id),
    'pendingReportCount', (select count(*) from public.property_review_reports report
      where report.review_id = r.id and report.status = 'OPEN'),
    'hasResponse', exists (select 1 from public.property_review_responses response
      where response.review_id = r.id and response.deleted_at is null),
    'responseStatus', (select response.publication_status from public.property_review_responses response
      where response.review_id = r.id and response.deleted_at is null
      order by response.updated_at desc, response.id limit 1),
    'media', coalesce((select jsonb_agg(jsonb_build_object(
        'id', media.id, 'sortOrder', media.sort_order, 'status', media.moderation_status,
        'uploadStatus', media.upload_status)
      order by media.sort_order, media.id)
      from (select media.id, media.sort_order, media.moderation_status, media.upload_status
        from public.property_review_media media
        where media.review_id = r.id and media.upload_status = 'VERIFIED'
          and media.deleted_at is null
        order by media.sort_order, media.id limit 4) media), '[]'::jsonb),
    'response', (select jsonb_build_object(
        'id', response.id, 'text', response.response_text,
        'status', response.publication_status, 'createdAt', response.created_at,
        'updatedAt', response.updated_at, 'reviewRevisionNumber', response.review_revision_number,
        'isCurrentReviewRevision', response.review_revision_number = r.revision_number)
      from public.property_review_responses response
      where response.review_id = r.id and response.deleted_at is null
      order by response.updated_at desc, response.id limit 1),
    'reports', coalesce((select jsonb_agg(jsonb_build_object(
        'id', report.id, 'targetType', report.target_type, 'targetId', report.target_id,
        'reasonCode', report.reason_code, 'explanation', report.explanation,
        'status', report.status, 'createdAt', report.created_at,
        'reporterName', coalesce(reporter.full_name, 'Deleted account'),
        'resolutionReason', report.resolution_reason, 'resolvedAt', report.resolved_at,
        'resolvedBy', resolver.full_name)
      order by report.created_at desc, report.id)
      from (select report.*
        from public.property_review_reports report
        where report.review_id = r.id
        order by report.created_at desc, report.id limit 100) report
      left join public.profiles reporter on reporter.id = report.reported_by
      left join public.profiles resolver on resolver.id = report.reviewed_by), '[]'::jsonb),
    'audit', coalesce((select jsonb_agg(jsonb_build_object(
        'id', event.id, 'eventType', event.event_type,
        'actorName', coalesce(actor.full_name, 'Deleted account'),
        'previousValues', event.previous_values, 'updatedValues', event.updated_values,
        'reason', event.reason, 'createdAt', event.created_at)
      order by event.created_at desc, event.id desc)
      from (select event.*
        from public.property_review_audit_events event
        where event.review_id = r.id
        order by event.created_at desc, event.id desc limit 100) event
      left join public.profiles actor on actor.id = event.actor_user_id), '[]'::jsonb)
    ,'auditTruncated', (select count(*) > 100 from public.property_review_audit_events event
      where event.review_id = r.id)
  ) into v_result
  from public.property_reviews r
  join public.properties p on p.id = r.property_id
  left join public.property_revisions revision on revision.id = p.approved_revision_id
  left join public.property_locations location on location.property_id = p.id
  left join public.profiles owner on owner.id = p.owner_id
  left join public.profiles tenant on tenant.id = r.tenant_user_id
  left join public.tenant_stays stay on stay.id = r.verified_stay_id
  where r.id = p_review_id;
  if v_result is null then raise exception 'Review not found' using errcode = 'P0002'; end if;
  return v_result;
end
$$;

create or replace function public.admin_review_property_analytics_v1(
  p_search text default null,
  p_limit integer default 25,
  p_offset integer default 0
)
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_admin uuid := public._property_review_require_admin_v1();
  v_items jsonb;
  v_total integer;
begin
  if p_limit is null or p_limit not between 1 and 50 or p_offset is null or p_offset < 0 then
    raise exception 'Invalid property analytics pagination' using errcode = '22023';
  end if;
  with properties_with_metrics as (
    select p.id, p.property_code,
      coalesce(revision.snapshot ->> 'property_name', p.property_name) as property_name,
      coalesce(revision.snapshot ->> 'property_category', p.property_category) as property_category,
      coalesce(revision.snapshot -> 'location' ->> 'state', location.state) as state,
      coalesce(revision.snapshot -> 'location' ->> 'city', location.city) as city,
      coalesce(revision.snapshot -> 'location' ->> 'locality', location.locality) as locality,
      owner.full_name as owner_name,
      count(review.id) filter (where review.publication_status = 'PUBLISHED' and review.deleted_at is null) as published_count,
      round((avg(review.overall_rating) filter (where review.publication_status = 'PUBLISHED' and review.deleted_at is null))::numeric, 2) as overall_average,
      max(review.created_at) filter (where review.publication_status = 'PUBLISHED' and review.deleted_at is null) as last_review_at,
      count(*) filter (where review.publication_status = 'PUBLISHED' and review.deleted_at is null and review.overall_rating >= 4) as positive_count,
      count(*) filter (where review.publication_status = 'PUBLISHED' and review.deleted_at is null and review.overall_rating = 3) as neutral_count,
      count(*) filter (where review.publication_status = 'PUBLISHED' and review.deleted_at is null and review.overall_rating <= 2) as negative_count,
      (select count(*) from public.property_review_reports report
        join public.property_reviews reported on reported.id = report.review_id
        where reported.property_id = p.id and report.status = 'OPEN') as pending_reports,
      (select count(*) from public.property_review_responses response
        join public.property_reviews responded on responded.id = response.review_id
        where responded.property_id = p.id and responded.publication_status = 'PUBLISHED'
          and responded.deleted_at is null and response.publication_status = 'PUBLISHED'
          and response.deleted_at is null
          and response.review_revision_number = responded.revision_number) as current_response_count,
      (select jsonb_object_agg(category.category_code,
          jsonb_build_object('average', category.average_rating, 'count', category.rating_count))
        from (select rating.category_code, round(avg(rating.rating)::numeric, 2) as average_rating,
            count(*) as rating_count
          from public.property_review_category_ratings rating
          join public.property_reviews rated_review on rated_review.id = rating.review_id
          where rated_review.property_id = p.id and rated_review.publication_status = 'PUBLISHED'
            and rated_review.deleted_at is null
          group by rating.category_code) category) as category_averages
    from public.properties p
    left join public.property_revisions revision on revision.id = p.approved_revision_id
    left join public.property_locations location on location.property_id = p.id
    left join public.profiles owner on owner.id = p.owner_id
    left join public.property_reviews review on review.property_id = p.id
    where p.deleted_at is null
    group by p.id, p.property_code, p.property_name, p.property_category,
      revision.snapshot, location.state, location.city, location.locality, owner.full_name
  ), matched as (
    select * from properties_with_metrics property
    where p_search is null or concat_ws(' ', property.property_name, property.property_code,
      property.owner_name, property.state, property.city, property.locality)
      ilike '%' || left(p_search, 100) || '%'
  )
  select count(*)::integer into v_total from matched;
  with properties_with_metrics as (
    select p.id, p.property_code,
      coalesce(revision.snapshot ->> 'property_name', p.property_name) as property_name,
      coalesce(revision.snapshot ->> 'property_category', p.property_category) as property_category,
      coalesce(revision.snapshot -> 'location' ->> 'state', location.state) as state,
      coalesce(revision.snapshot -> 'location' ->> 'city', location.city) as city,
      coalesce(revision.snapshot -> 'location' ->> 'locality', location.locality) as locality,
      owner.full_name as owner_name,
      count(review.id) filter (where review.publication_status = 'PUBLISHED' and review.deleted_at is null) as published_count,
      round((avg(review.overall_rating) filter (where review.publication_status = 'PUBLISHED' and review.deleted_at is null))::numeric, 2) as overall_average,
      max(review.created_at) filter (where review.publication_status = 'PUBLISHED' and review.deleted_at is null) as last_review_at,
      count(*) filter (where review.publication_status = 'PUBLISHED' and review.deleted_at is null and review.overall_rating >= 4) as positive_count,
      count(*) filter (where review.publication_status = 'PUBLISHED' and review.deleted_at is null and review.overall_rating = 3) as neutral_count,
      count(*) filter (where review.publication_status = 'PUBLISHED' and review.deleted_at is null and review.overall_rating <= 2) as negative_count,
      (select count(*) from public.property_review_reports report
        join public.property_reviews reported on reported.id = report.review_id
        where reported.property_id = p.id and report.status = 'OPEN') as pending_reports,
      (select count(*) from public.property_review_responses response
        join public.property_reviews responded on responded.id = response.review_id
        where responded.property_id = p.id and responded.publication_status = 'PUBLISHED'
          and responded.deleted_at is null and response.publication_status = 'PUBLISHED'
          and response.deleted_at is null
          and response.review_revision_number = responded.revision_number) as current_response_count,
      (select jsonb_object_agg(category.category_code,
          jsonb_build_object('average', category.average_rating, 'count', category.rating_count))
        from (select rating.category_code, round(avg(rating.rating)::numeric, 2) as average_rating,
            count(*) as rating_count
          from public.property_review_category_ratings rating
          join public.property_reviews rated_review on rated_review.id = rating.review_id
          where rated_review.property_id = p.id and rated_review.publication_status = 'PUBLISHED'
            and rated_review.deleted_at is null
          group by rating.category_code) category) as category_averages
    from public.properties p
    left join public.property_revisions revision on revision.id = p.approved_revision_id
    left join public.property_locations location on location.property_id = p.id
    left join public.profiles owner on owner.id = p.owner_id
    left join public.property_reviews review on review.property_id = p.id
    where p.deleted_at is null
    group by p.id, p.property_code, p.property_name, p.property_category,
      revision.snapshot, location.state, location.city, location.locality, owner.full_name
  ), matched as (
    select * from properties_with_metrics property
    where p_search is null or concat_ws(' ', property.property_name, property.property_code,
      property.owner_name, property.state, property.city, property.locality)
      ilike '%' || left(p_search, 100) || '%'
  )
  select coalesce(jsonb_agg(jsonb_build_object(
    'propertyId', property.id, 'propertyCode', property.property_code,
    'propertyName', property.property_name, 'propertyCategory', property.property_category,
    'state', property.state, 'city', property.city, 'locality', property.locality,
    'ownerName', property.owner_name, 'publishedCount', property.published_count,
    'overallAverage', property.overall_average, 'lastReviewAt', property.last_review_at,
    'positiveCount', property.positive_count, 'neutralCount', property.neutral_count,
    'negativeCount', property.negative_count, 'pendingReports', property.pending_reports,
    'currentResponseCount', property.current_response_count,
    'responseRate', case when property.published_count = 0 then null
      else round(property.current_response_count::numeric * 100 / property.published_count, 1) end,
    'categoryAverages', coalesce(property.category_averages, '{}'::jsonb)
  ) order by property.published_count desc, property.property_name, property.id), '[]'::jsonb)
  into v_items
  from (select * from matched order by published_count desc, property_name, id limit p_limit offset p_offset) property;
  return jsonb_build_object('items', v_items, 'totalCount', v_total);
end
$$;

create or replace function public.admin_review_responses_list_v1(
  p_status text default 'ALL',
  p_search text default null,
  p_limit integer default 25,
  p_offset integer default 0
)
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_admin uuid := public._property_review_require_admin_v1();
  v_items jsonb;
  v_total integer;
begin
  if p_status is null or p_status not in ('ALL', 'PUBLISHED', 'RESTRICTED', 'DELETED')
    or p_limit is null or p_limit not between 1 and 50 or p_offset is null or p_offset < 0 then
    raise exception 'Invalid response filters' using errcode = '22023';
  end if;
  with matched as (
    select response.id, response.review_id, response.owner_user_id, response.response_text,
      response.publication_status, response.created_at, response.updated_at,
      response.review_revision_number, review.revision_number, review.overall_rating,
      review.publication_status as review_status, review.deleted_at as review_deleted_at,
      review.is_anonymous, property.property_code,
      coalesce(revision.snapshot ->> 'property_name', property.property_name) as property_name,
      owner.full_name as owner_name,
      (select count(*) from public.property_review_reports report
        where report.response_id = response.id) as report_count
    from public.property_review_responses response
    join public.property_reviews review on review.id = response.review_id
    join public.properties property on property.id = review.property_id
    left join public.property_revisions revision on revision.id = property.approved_revision_id
    left join public.profiles owner on owner.id = response.owner_user_id
    where (p_status = 'ALL' or response.publication_status = p_status)
      and (p_search is null or concat_ws(' ', property.property_name, property.property_code,
        owner.full_name, response.response_text) ilike '%' || left(p_search, 100) || '%')
  )
  select count(*)::integer into v_total from matched;
  with matched as (
    select response.id, response.review_id, response.owner_user_id, response.response_text,
      response.publication_status, response.created_at, response.updated_at,
      response.review_revision_number, review.revision_number, review.overall_rating,
      review.publication_status as review_status, review.deleted_at as review_deleted_at,
      review.is_anonymous, property.property_code,
      coalesce(revision.snapshot ->> 'property_name', property.property_name) as property_name,
      owner.full_name as owner_name,
      (select count(*) from public.property_review_reports report
        where report.response_id = response.id) as report_count
    from public.property_review_responses response
    join public.property_reviews review on review.id = response.review_id
    join public.properties property on property.id = review.property_id
    left join public.property_revisions revision on revision.id = property.approved_revision_id
    left join public.profiles owner on owner.id = response.owner_user_id
    where (p_status = 'ALL' or response.publication_status = p_status)
      and (p_search is null or concat_ws(' ', property.property_name, property.property_code,
        owner.full_name, response.response_text) ilike '%' || left(p_search, 100) || '%')
  )
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', item.id, 'reviewId', item.review_id, 'ownerUserId', item.owner_user_id,
    'propertyCode', item.property_code, 'propertyName', item.property_name,
    'ownerName', item.owner_name, 'overallRating', item.overall_rating,
    'reviewStatus', item.review_status, 'reviewDeleted', item.review_deleted_at is not null,
    'responseText', item.response_text, 'status', item.publication_status,
    'createdAt', item.created_at, 'updatedAt', item.updated_at,
    'reviewRevisionNumber', item.review_revision_number, 'currentReviewRevision', item.revision_number,
    'isCurrentReviewRevision', item.review_revision_number = item.revision_number,
    'reportCount', item.report_count
  ) order by item.updated_at desc, item.id), '[]'::jsonb)
  into v_items from (select * from matched order by updated_at desc, id limit p_limit offset p_offset) item;
  return jsonb_build_object('items', v_items, 'totalCount', v_total);
end
$$;

create or replace function public.admin_review_audit_list_v1(
  p_property_id uuid default null,
  p_search text default null,
  p_limit integer default 50,
  p_offset integer default 0
)
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_admin uuid := public._property_review_require_admin_v1();
  v_items jsonb;
  v_total integer;
begin
  if p_limit is null or p_limit not between 1 and 100 or p_offset is null or p_offset < 0 then
    raise exception 'Invalid audit pagination' using errcode = '22023';
  end if;
  with matched as (
    select event.id, event.review_id, event.event_type, event.previous_values,
      event.updated_values, event.reason, event.created_at,
      actor.full_name as actor_name, review.property_id, property.property_code,
      coalesce(revision.snapshot ->> 'property_name', property.property_name) as property_name
    from public.property_review_audit_events event
    left join public.property_reviews review on review.id = event.review_id
    left join public.properties property on property.id = review.property_id
    left join public.property_revisions revision on revision.id = property.approved_revision_id
    left join public.profiles actor on actor.id = event.actor_user_id
    where (p_property_id is null or review.property_id = p_property_id)
      and (p_search is null or concat_ws(' ', event.event_type, event.reason, actor.full_name,
        property.property_name, property.property_code, event.review_id::text)
        ilike '%' || left(p_search, 100) || '%')
  )
  select count(*)::integer into v_total from matched;
  with matched as (
    select event.id, event.review_id, event.event_type, event.previous_values,
      event.updated_values, event.reason, event.created_at,
      actor.full_name as actor_name, review.property_id, property.property_code,
      coalesce(revision.snapshot ->> 'property_name', property.property_name) as property_name
    from public.property_review_audit_events event
    left join public.property_reviews review on review.id = event.review_id
    left join public.properties property on property.id = review.property_id
    left join public.property_revisions revision on revision.id = property.approved_revision_id
    left join public.profiles actor on actor.id = event.actor_user_id
    where (p_property_id is null or review.property_id = p_property_id)
      and (p_search is null or concat_ws(' ', event.event_type, event.reason, actor.full_name,
        property.property_name, property.property_code, event.review_id::text)
        ilike '%' || left(p_search, 100) || '%')
  )
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', item.id, 'reviewId', item.review_id, 'propertyId', item.property_id,
    'propertyCode', item.property_code, 'propertyName', item.property_name,
    'eventType', item.event_type, 'actorName', coalesce(item.actor_name, 'Deleted account'),
    'previousValues', item.previous_values, 'updatedValues', item.updated_values,
    'reason', item.reason, 'createdAt', item.created_at
  ) order by item.created_at desc, item.id desc), '[]'::jsonb)
  into v_items from (select * from matched order by created_at desc, id desc limit p_limit offset p_offset) item;
  return jsonb_build_object('items', v_items, 'totalCount', v_total);
end
$$;

create or replace function public.admin_review_delete_v1(p_review_id uuid, p_reason text)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_admin uuid := public._property_review_require_admin_v1();
  v_review public.property_reviews;
  v_response record;
begin
  if p_review_id is null or char_length(btrim(coalesce(p_reason, ''))) not between 5 and 1000 then
    raise exception 'Review and moderation reason are required' using errcode = '22023';
  end if;
  select * into v_review from public.property_reviews where id = p_review_id for update;
  if not found or v_review.deleted_at is not null then
    raise exception 'Review not found or already deleted' using errcode = 'P0002';
  end if;

  update public.property_reviews
  set publication_status = 'DELETED', deleted_at = now(),
      title = null, review_text = null, updated_at = now()
  where id = p_review_id;
  delete from public.property_review_category_ratings where review_id = p_review_id;
  delete from public.property_review_helpful_votes where review_id = p_review_id;

  for v_response in
    select id, owner_user_id, publication_status
    from public.property_review_responses
    where review_id = p_review_id and deleted_at is null
    for update
  loop
    update public.property_review_responses
    set publication_status = 'DELETED', deleted_at = now(), response_text = '', updated_at = now()
    where id = v_response.id;
    insert into public.property_review_audit_events(
      review_id, actor_user_id, event_type, previous_values, updated_values, reason
    ) values (
      p_review_id, v_admin, 'ADMIN_RESPONSE_DELETED',
      jsonb_build_object('responseId', v_response.id, 'status', v_response.publication_status),
      jsonb_build_object('responseId', v_response.id, 'status', 'DELETED'),
      btrim(p_reason)
    );
    insert into public.app_notifications(
      user_id, target_role, title, body, route, category, reference_type, reference_id
    ) values (
      v_response.owner_user_id, 'PG_OWNER', 'Owner response removed by moderation',
      'Your response was removed after moderation review.',
      '/owner/reviews', 'REVIEWS', 'property_review_moderation', v_response.id
    )
    on conflict(user_id, target_role, title, reference_type, reference_id)
      where reference_type is not null and reference_id is not null do nothing;
  end loop;

  -- Leave FINALIZING records leased; finalization rejects the deleted review and
  -- the existing cleanup job removes expired staging/final objects safely.
  update public.property_review_media
  set upload_status = 'DELETED', moderation_status = 'DELETED',
      deleted_at = coalesce(deleted_at, now()), upload_expires_at = least(upload_expires_at, now())
  where review_id = p_review_id and deleted_at is null and upload_status <> 'FINALIZING';

  insert into public.property_review_audit_events(
    review_id, actor_user_id, event_type, previous_values, updated_values, reason
  ) values (
    p_review_id, v_admin, 'ADMIN_REVIEW_DELETED',
    jsonb_build_object('status', v_review.publication_status,
      'revisionNumber', v_review.revision_number, 'overallRating', v_review.overall_rating),
    jsonb_build_object('status', 'DELETED', 'deleted', true),
    btrim(p_reason)
  );
  insert into public.app_notifications(
    user_id, target_role, title, body, route, category, reference_type, reference_id
  ) values (
    v_review.tenant_user_id, 'TENANT', 'Review moderation update',
    'Your review was removed after moderation review.',
    '/tenant/reviews', 'REVIEWS', 'property_review_moderation', p_review_id
  )
  on conflict(user_id, target_role, title, reference_type, reference_id)
    where reference_type is not null and reference_id is not null do nothing;
  return jsonb_build_object('id', p_review_id, 'status', 'DELETED');
end
$$;

create or replace function public.admin_review_response_delete_v1(p_response_id uuid, p_reason text)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_admin uuid := public._property_review_require_admin_v1();
  v_response public.property_review_responses;
begin
  if p_response_id is null or char_length(btrim(coalesce(p_reason, ''))) not between 5 and 1000 then
    raise exception 'Response and moderation reason are required' using errcode = '22023';
  end if;
  select response.* into v_response
  from public.property_review_responses response
  join public.property_reviews review on review.id = response.review_id
  where response.id = p_response_id and response.deleted_at is null
  for update of review, response;
  if not found then raise exception 'Response not found or already deleted' using errcode = 'P0002'; end if;

  update public.property_review_responses
  set publication_status = 'DELETED', deleted_at = now(), response_text = '', updated_at = now()
  where id = p_response_id;
  insert into public.property_review_audit_events(
    review_id, actor_user_id, event_type, previous_values, updated_values, reason
  ) values (
    v_response.review_id, v_admin, 'ADMIN_RESPONSE_DELETED',
    jsonb_build_object('responseId', p_response_id, 'status', v_response.publication_status),
    jsonb_build_object('responseId', p_response_id, 'status', 'DELETED'),
    btrim(p_reason)
  );
  insert into public.app_notifications(
    user_id, target_role, title, body, route, category, reference_type, reference_id
  ) values (
    v_response.owner_user_id, 'PG_OWNER', 'Owner response removed by moderation',
    'Your response was removed after moderation review.',
    '/owner/reviews', 'REVIEWS', 'property_review_moderation', p_response_id
  )
  on conflict(user_id, target_role, title, reference_type, reference_id)
    where reference_type is not null and reference_id is not null do nothing;
  return jsonb_build_object('id', p_response_id, 'status', 'DELETED');
end
$$;

revoke all on function public.admin_review_center_summary_v1() from public, anon, authenticated;
revoke all on function public.admin_review_center_list_v1(text,text,uuid,uuid,text,text,text,text,smallint,date,date,boolean,boolean,boolean,boolean,boolean,text,integer,integer) from public, anon, authenticated;
revoke all on function public.admin_review_center_detail_v1(uuid) from public, anon, authenticated;
revoke all on function public.admin_review_property_analytics_v1(text,integer,integer) from public, anon, authenticated;
revoke all on function public.admin_review_responses_list_v1(text,text,integer,integer) from public, anon, authenticated;
revoke all on function public.admin_review_audit_list_v1(uuid,text,integer,integer) from public, anon, authenticated;
revoke all on function public.admin_review_delete_v1(uuid,text) from public, anon, authenticated;
revoke all on function public.admin_review_response_delete_v1(uuid,text) from public, anon, authenticated;
grant execute on function public.admin_review_center_summary_v1() to authenticated;
grant execute on function public.admin_review_center_list_v1(text,text,uuid,uuid,text,text,text,text,smallint,date,date,boolean,boolean,boolean,boolean,boolean,text,integer,integer) to authenticated;
grant execute on function public.admin_review_center_detail_v1(uuid) to authenticated;
grant execute on function public.admin_review_property_analytics_v1(text,integer,integer) to authenticated;
grant execute on function public.admin_review_responses_list_v1(text,text,integer,integer) to authenticated;
grant execute on function public.admin_review_audit_list_v1(uuid,text,integer,integer) to authenticated;
grant execute on function public.admin_review_delete_v1(uuid,text) to authenticated;
grant execute on function public.admin_review_response_delete_v1(uuid,text) to authenticated;

create or replace function public.admin_review_center_summary_v2(p_filters jsonb default '{}'::jsonb)
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_admin uuid := public._property_review_require_admin_v1();
  v_property_id uuid := nullif(p_filters ->> 'propertyId', '')::uuid;
  v_owner_id uuid := nullif(p_filters ->> 'ownerId', '')::uuid;
  v_from_date date := nullif(p_filters ->> 'fromDate', '')::date;
  v_to_date date := nullif(p_filters ->> 'toDate', '')::date;
  v_status text := coalesce(nullif(p_filters ->> 'status', ''), 'ALL');
  v_rating smallint := nullif(p_filters ->> 'rating', '')::smallint;
  v_filtered jsonb;
begin
  if p_filters is null or jsonb_typeof(p_filters) <> 'object'
    or v_status not in ('ALL', 'PUBLISHED', 'RESTRICTED', 'DELETED')
    or v_rating is not null and v_rating not between 1 and 5
    or v_from_date is not null and v_to_date is not null and v_from_date > v_to_date
    or length(coalesce(p_filters ->> 'state', '')) > 80
    or length(coalesce(p_filters ->> 'city', '')) > 80
    or length(coalesce(p_filters ->> 'locality', '')) > 120 then
    raise exception 'Invalid review analytics filters' using errcode = '22023';
  end if;

  with matched as (
    select r.id, r.property_id, r.overall_rating, r.title, r.review_text,
      r.publication_status, r.created_at, p.owner_id,
      coalesce(revision.snapshot ->> 'property_category', p.property_category) as property_category,
      coalesce(revision.snapshot -> 'location' ->> 'state', location.state) as state,
      coalesce(revision.snapshot -> 'location' ->> 'city', location.city) as city,
      coalesce(revision.snapshot -> 'location' ->> 'locality', location.locality) as locality
    from public.property_reviews r
    join public.properties p on p.id = r.property_id
    left join public.property_revisions revision on revision.id = p.approved_revision_id
    left join public.property_locations location on location.property_id = p.id
    where (v_status = 'ALL' or r.publication_status = v_status)
      and (v_property_id is null or r.property_id = v_property_id)
      and (v_owner_id is null or p.owner_id = v_owner_id)
      and (nullif(p_filters ->> 'state', '') is null or
        coalesce(revision.snapshot -> 'location' ->> 'state', location.state) ilike '%' || p_filters ->> 'state' || '%')
      and (nullif(p_filters ->> 'city', '') is null or
        coalesce(revision.snapshot -> 'location' ->> 'city', location.city) ilike '%' || p_filters ->> 'city' || '%')
      and (nullif(p_filters ->> 'locality', '') is null or
        coalesce(revision.snapshot -> 'location' ->> 'locality', location.locality) ilike '%' || p_filters ->> 'locality' || '%')
      and (nullif(p_filters ->> 'category', '') is null or
        coalesce(revision.snapshot ->> 'property_category', p.property_category) = p_filters ->> 'category')
      and (v_rating is null or r.overall_rating = v_rating)
      and (v_from_date is null or (r.created_at at time zone 'Asia/Kolkata')::date >= v_from_date)
      and (v_to_date is null or (r.created_at at time zone 'Asia/Kolkata')::date <= v_to_date)
  ), published as (
    select * from matched where publication_status = 'PUBLISHED'
  )
  select jsonb_build_object(
    'totalActiveReviews', count(*) filter (where publication_status <> 'DELETED'),
    'publishedReviews', count(*) filter (where publication_status = 'PUBLISHED'),
    'writtenReviews', count(*) filter (where publication_status = 'PUBLISHED'
      and (nullif(btrim(coalesce(title, '')), '') is not null
        or nullif(btrim(coalesce(review_text, '')), '') is not null)),
    'positiveReviews', count(*) filter (where publication_status = 'PUBLISHED' and overall_rating >= 4),
    'neutralReviews', count(*) filter (where publication_status = 'PUBLISHED' and overall_rating = 3),
    'negativeReviews', count(*) filter (where publication_status = 'PUBLISHED' and overall_rating <= 2),
    'averageRating', round(avg(overall_rating) filter (where publication_status = 'PUBLISHED'), 2),
    'publishedRatingCount', count(*) filter (where publication_status = 'PUBLISHED'),
    'positivePercentage', case when count(*) filter (where publication_status = 'PUBLISHED') = 0 then null
      else round((count(*) filter (where publication_status = 'PUBLISHED' and overall_rating >= 4))::numeric * 100
        / (count(*) filter (where publication_status = 'PUBLISHED')), 1) end,
    'neutralPercentage', case when count(*) filter (where publication_status = 'PUBLISHED') = 0 then null
      else round((count(*) filter (where publication_status = 'PUBLISHED' and overall_rating = 3))::numeric * 100
        / (count(*) filter (where publication_status = 'PUBLISHED')), 1) end,
    'negativePercentage', case when count(*) filter (where publication_status = 'PUBLISHED') = 0 then null
      else round((count(*) filter (where publication_status = 'PUBLISHED' and overall_rating <= 2))::numeric * 100
        / (count(*) filter (where publication_status = 'PUBLISHED')), 1) end,
    'ratingDistribution', coalesce((
      select jsonb_object_agg(stars::text, coalesce(counts.rating_count, 0))
      from generate_series(1, 5) stars
      left join (
        select overall_rating, count(*) as rating_count
        from published group by overall_rating
      ) counts on counts.overall_rating = stars
    ), '{}'::jsonb),
    'categoryRatings', coalesce((
      select jsonb_object_agg(category_code,
        jsonb_build_object('average', average_rating, 'count', rating_count))
      from (
        select category.category_code, round(avg(category.rating)::numeric, 2) as average_rating,
          count(*) as rating_count
      from public.property_review_category_ratings category
      join published review on review.id = category.review_id
        group by category.category_code
      ) category_totals
    ), '{}'::jsonb),
    'pendingReports', (select count(*) from public.property_review_reports report
      join matched review on review.id = report.review_id where report.status = 'OPEN'),
    'reportedReviews', (select count(distinct report.review_id) from public.property_review_reports report
      join matched review on review.id = report.review_id where report.status = 'OPEN'),
    'reviewsWithPhotos', (select count(distinct review.id) from published review
      join public.property_review_media media on media.review_id = review.id
      where media.upload_status = 'VERIFIED' and media.moderation_status = 'APPROVED'
        and media.deleted_at is null),
    'restrictedReviews', count(*) filter (where publication_status = 'RESTRICTED'),
    'deletedReviews', count(*) filter (where publication_status = 'DELETED'),
    'ownerResponses', (select count(*) from public.property_review_responses response
      join matched review on review.id = response.review_id
      where response.deleted_at is null and response.publication_status <> 'DELETED'),
    'reviewsAwaitingResponse', (select count(*) from published review
      where not exists (select 1 from public.property_review_responses response
        where response.review_id = review.id and response.deleted_at is null
          and response.publication_status = 'PUBLISHED'
          and response.review_revision_number = (select current_review.revision_number
            from public.property_reviews current_review where current_review.id = review.id))),
    'propertiesWithReviews', count(distinct property_id) filter (where publication_status = 'PUBLISHED'),
    'propertiesWithoutReviews', (select count(*) from public.properties property
      left join public.property_revisions property_revision on property_revision.id = property.approved_revision_id
      left join public.property_locations property_location on property_location.property_id = property.id
      where property.deleted_at is null
        and (v_property_id is null or property.id = v_property_id)
        and (v_owner_id is null or property.owner_id = v_owner_id)
        and (nullif(p_filters ->> 'state', '') is null or
          coalesce(property_revision.snapshot -> 'location' ->> 'state', property_location.state) ilike '%' || p_filters ->> 'state' || '%')
        and (nullif(p_filters ->> 'city', '') is null or
          coalesce(property_revision.snapshot -> 'location' ->> 'city', property_location.city) ilike '%' || p_filters ->> 'city' || '%')
        and (nullif(p_filters ->> 'locality', '') is null or
          coalesce(property_revision.snapshot -> 'location' ->> 'locality', property_location.locality) ilike '%' || p_filters ->> 'locality' || '%')
        and (nullif(p_filters ->> 'category', '') is null or
          coalesce(property_revision.snapshot ->> 'property_category', property.property_category) = p_filters ->> 'category')
        and not exists (select 1 from published review where review.property_id = property.id))
  ) into v_filtered from matched;

  return jsonb_build_object(
    'platformWide', public.admin_review_center_summary_v1(),
    'filtered', v_filtered
  ) || v_filtered;
end
$$;

create or replace function public.admin_review_property_analytics_v2(
  p_filters jsonb default '{}'::jsonb,
  p_search text default null,
  p_limit integer default 25,
  p_offset integer default 0
)
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_admin uuid := public._property_review_require_admin_v1();
  v_property_id uuid := nullif(p_filters ->> 'propertyId', '')::uuid;
  v_owner_id uuid := nullif(p_filters ->> 'ownerId', '')::uuid;
  v_from_date date := nullif(p_filters ->> 'fromDate', '')::date;
  v_to_date date := nullif(p_filters ->> 'toDate', '')::date;
  v_rating smallint := nullif(p_filters ->> 'rating', '')::smallint;
  v_status text := coalesce(nullif(p_filters ->> 'status', ''), 'ALL');
  v_items jsonb;
  v_total integer;
begin
  if p_filters is null or jsonb_typeof(p_filters) <> 'object'
    or p_limit is null or p_limit not between 1 and 50
    or p_offset is null or p_offset < 0
    or v_rating is not null and v_rating not between 1 and 5
    or v_status not in ('ALL','PUBLISHED','RESTRICTED','DELETED')
    or v_from_date is not null and v_to_date is not null and v_from_date > v_to_date then
    raise exception 'Invalid property analytics filters' using errcode = '22023';
  end if;

  with scoped_properties as (
    select p.id, p.property_code, p.property_name, p.property_category,
      p.owner_id, p.approved_revision_id,
      coalesce(revision.snapshot ->> 'property_name', p.property_name) as display_name,
      coalesce(revision.snapshot ->> 'property_category', p.property_category) as display_category,
      coalesce(revision.snapshot -> 'location' ->> 'state', location.state) as state,
      coalesce(revision.snapshot -> 'location' ->> 'city', location.city) as city,
      coalesce(revision.snapshot -> 'location' ->> 'locality', location.locality) as locality,
      owner.full_name as owner_name
    from public.properties p
    left join public.property_revisions revision on revision.id = p.approved_revision_id
    left join public.property_locations location on location.property_id = p.id
    left join public.profiles owner on owner.id = p.owner_id
    where p.deleted_at is null
      and (v_property_id is null or p.id = v_property_id)
      and (v_owner_id is null or p.owner_id = v_owner_id)
      and (nullif(p_filters ->> 'state', '') is null or
        coalesce(revision.snapshot -> 'location' ->> 'state', location.state) ilike '%' || p_filters ->> 'state' || '%')
      and (nullif(p_filters ->> 'city', '') is null or
        coalesce(revision.snapshot -> 'location' ->> 'city', location.city) ilike '%' || p_filters ->> 'city' || '%')
      and (nullif(p_filters ->> 'locality', '') is null or
        coalesce(revision.snapshot -> 'location' ->> 'locality', location.locality) ilike '%' || p_filters ->> 'locality' || '%')
      and (nullif(p_filters ->> 'category', '') is null or
        coalesce(revision.snapshot ->> 'property_category', p.property_category) = p_filters ->> 'category')
      and (v_status = 'ALL' or exists (
        select 1 from public.property_reviews status_review
        where status_review.property_id = p.id and status_review.publication_status = v_status
          and (v_status <> 'DELETED' or status_review.deleted_at is not null)
          and (v_status = 'DELETED' or status_review.deleted_at is null)
      ))
      and (p_search is null or concat_ws(' ', coalesce(revision.snapshot ->> 'property_name', p.property_name),
        p.property_code, owner.full_name, coalesce(revision.snapshot -> 'location' ->> 'state', location.state),
        coalesce(revision.snapshot -> 'location' ->> 'city', location.city),
        coalesce(revision.snapshot -> 'location' ->> 'locality', location.locality))
        ilike '%' || left(p_search, 100) || '%')
  ), matching_properties as (
    select property.*
    from scoped_properties property
    where (v_from_date is null and v_to_date is null and v_rating is null)
      or exists (
        select 1 from public.property_reviews review
        where review.property_id = property.id
          and review.publication_status = case when v_status = 'ALL' then 'PUBLISHED' else v_status end
          and ((v_status = 'DELETED' and review.deleted_at is not null)
            or (v_status <> 'DELETED' and review.deleted_at is null))
          and (v_rating is null or review.overall_rating = v_rating)
          and (v_from_date is null or (review.created_at at time zone 'Asia/Kolkata')::date >= v_from_date)
          and (v_to_date is null or (review.created_at at time zone 'Asia/Kolkata')::date <= v_to_date)
      )
  )
  select count(*)::integer into v_total from matching_properties;

  with scoped_properties as (
    select p.id, p.property_code, p.property_name, p.property_category,
      p.owner_id, p.approved_revision_id,
      coalesce(revision.snapshot ->> 'property_name', p.property_name) as display_name,
      coalesce(revision.snapshot ->> 'property_category', p.property_category) as display_category,
      coalesce(revision.snapshot -> 'location' ->> 'state', location.state) as state,
      coalesce(revision.snapshot -> 'location' ->> 'city', location.city) as city,
      coalesce(revision.snapshot -> 'location' ->> 'locality', location.locality) as locality,
      owner.full_name as owner_name
    from public.properties p
    left join public.property_revisions revision on revision.id = p.approved_revision_id
    left join public.property_locations location on location.property_id = p.id
    left join public.profiles owner on owner.id = p.owner_id
    where p.deleted_at is null
      and (v_property_id is null or p.id = v_property_id)
      and (v_owner_id is null or p.owner_id = v_owner_id)
      and (nullif(p_filters ->> 'state', '') is null or
        coalesce(revision.snapshot -> 'location' ->> 'state', location.state) ilike '%' || p_filters ->> 'state' || '%')
      and (nullif(p_filters ->> 'city', '') is null or
        coalesce(revision.snapshot -> 'location' ->> 'city', location.city) ilike '%' || p_filters ->> 'city' || '%')
      and (nullif(p_filters ->> 'locality', '') is null or
        coalesce(revision.snapshot -> 'location' ->> 'locality', location.locality) ilike '%' || p_filters ->> 'locality' || '%')
      and (nullif(p_filters ->> 'category', '') is null or
        coalesce(revision.snapshot ->> 'property_category', p.property_category) = p_filters ->> 'category')
      and (v_status = 'ALL' or exists (
        select 1 from public.property_reviews status_review
        where status_review.property_id = p.id and status_review.publication_status = v_status
          and (v_status <> 'DELETED' or status_review.deleted_at is not null)
          and (v_status = 'DELETED' or status_review.deleted_at is null)
      ))
      and (p_search is null or concat_ws(' ', coalesce(revision.snapshot ->> 'property_name', p.property_name),
        p.property_code, owner.full_name, coalesce(revision.snapshot -> 'location' ->> 'state', location.state),
        coalesce(revision.snapshot -> 'location' ->> 'city', location.city),
        coalesce(revision.snapshot -> 'location' ->> 'locality', location.locality))
        ilike '%' || left(p_search, 100) || '%')
  ), matching_properties as (
    select property.*
    from scoped_properties property
    where (v_from_date is null and v_to_date is null and v_rating is null)
      or exists (
        select 1 from public.property_reviews review
        where review.property_id = property.id
          and review.publication_status = case when v_status = 'ALL' then 'PUBLISHED' else v_status end
          and ((v_status = 'DELETED' and review.deleted_at is not null)
            or (v_status <> 'DELETED' and review.deleted_at is null))
          and (v_rating is null or review.overall_rating = v_rating)
          and (v_from_date is null or (review.created_at at time zone 'Asia/Kolkata')::date >= v_from_date)
          and (v_to_date is null or (review.created_at at time zone 'Asia/Kolkata')::date <= v_to_date)
      )
  ), review_metrics as (
    select review.property_id, count(*) as published_count,
      round(avg(review.overall_rating)::numeric, 2) as overall_average,
      max(review.created_at) as last_review_at,
      count(*) filter (where review.overall_rating >= 4) as positive_count,
      count(*) filter (where review.overall_rating = 3) as neutral_count,
      count(*) filter (where review.overall_rating <= 2) as negative_count
    from public.property_reviews review
    join matching_properties property on property.id = review.property_id
    where review.publication_status = 'PUBLISHED' and review.deleted_at is null
      and (v_rating is null or review.overall_rating = v_rating)
      and (v_from_date is null or (review.created_at at time zone 'Asia/Kolkata')::date >= v_from_date)
      and (v_to_date is null or (review.created_at at time zone 'Asia/Kolkata')::date <= v_to_date)
    group by review.property_id
  ), matched as (
    select property.*, coalesce(metrics.published_count, 0) as published_count,
      metrics.overall_average, metrics.last_review_at,
      coalesce(metrics.positive_count, 0) as positive_count,
      coalesce(metrics.neutral_count, 0) as neutral_count,
      coalesce(metrics.negative_count, 0) as negative_count
    from matching_properties property
    left join review_metrics metrics on metrics.property_id = property.id
  ), page as (
    select * from matched
    order by published_count desc, overall_average desc nulls last, display_name, id
    limit p_limit offset p_offset
  )
  select coalesce(jsonb_agg(jsonb_build_object(
    'propertyId', property.id, 'propertyCode', property.property_code,
    'propertyName', property.display_name, 'propertyCategory', property.display_category,
    'state', property.state, 'city', property.city, 'locality', property.locality,
    'ownerName', property.owner_name, 'publishedCount', property.published_count,
    'overallAverage', property.overall_average, 'lastReviewAt', property.last_review_at,
    'positiveCount', property.positive_count, 'neutralCount', property.neutral_count,
    'negativeCount', property.negative_count,
    'writtenCount', (select count(*) from public.property_reviews written
      where written.property_id = property.id and written.publication_status = 'PUBLISHED'
        and written.deleted_at is null
        and (nullif(btrim(coalesce(written.title, '')), '') is not null
          or nullif(btrim(coalesce(written.review_text, '')), '') is not null)
        and (v_rating is null or written.overall_rating = v_rating)
        and (v_from_date is null or (written.created_at at time zone 'Asia/Kolkata')::date >= v_from_date)
        and (v_to_date is null or (written.created_at at time zone 'Asia/Kolkata')::date <= v_to_date)),
    'positivePercentage', case when property.published_count = 0 then null
      else round(property.positive_count::numeric * 100 / property.published_count, 1) end,
    'neutralPercentage', case when property.published_count = 0 then null
      else round(property.neutral_count::numeric * 100 / property.published_count, 1) end,
    'negativePercentage', case when property.published_count = 0 then null
      else round(property.negative_count::numeric * 100 / property.published_count, 1) end,
    'ratingDistribution', (select jsonb_object_agg(stars::text, coalesce(counts.rating_count, 0))
      from generate_series(1, 5) as distribution(stars)
      left join (select overall_rating, count(*) as rating_count
        from public.property_reviews review
        where review.property_id = property.id and review.publication_status = 'PUBLISHED'
          and review.deleted_at is null
          and (v_rating is null or review.overall_rating = v_rating)
          and (v_from_date is null or (review.created_at at time zone 'Asia/Kolkata')::date >= v_from_date)
          and (v_to_date is null or (review.created_at at time zone 'Asia/Kolkata')::date <= v_to_date)
        group by overall_rating) counts on counts.overall_rating = stars),
    'restrictedReviewCount', (select count(*) from public.property_reviews review
      where review.property_id = property.id and review.publication_status = 'RESTRICTED'
        and review.deleted_at is null
        and (v_rating is null or review.overall_rating = v_rating)
        and (v_from_date is null or (review.created_at at time zone 'Asia/Kolkata')::date >= v_from_date)
        and (v_to_date is null or (review.created_at at time zone 'Asia/Kolkata')::date <= v_to_date)),
    'deletedReviewCount', (select count(*) from public.property_reviews review
      where review.property_id = property.id and review.publication_status = 'DELETED'
        and review.deleted_at is not null
        and (v_rating is null or review.overall_rating = v_rating)
        and (v_from_date is null or (review.created_at at time zone 'Asia/Kolkata')::date >= v_from_date)
        and (v_to_date is null or (review.created_at at time zone 'Asia/Kolkata')::date <= v_to_date)),
    'pendingReports', (select count(*) from public.property_review_reports report
      join public.property_reviews review on review.id = report.review_id
      where review.property_id = property.id and report.status = 'OPEN'
        and (v_rating is null or review.overall_rating = v_rating)
        and (v_from_date is null or (report.created_at at time zone 'Asia/Kolkata')::date >= v_from_date)
        and (v_to_date is null or (report.created_at at time zone 'Asia/Kolkata')::date <= v_to_date)),
    'currentResponseCount', (select count(*) from public.property_review_responses response
      join public.property_reviews review on review.id = response.review_id
      where review.property_id = property.id and review.publication_status = 'PUBLISHED'
        and review.deleted_at is null and response.publication_status = 'PUBLISHED'
        and response.deleted_at is null and response.review_revision_number = review.revision_number
        and (v_rating is null or review.overall_rating = v_rating)
        and (v_from_date is null or (review.created_at at time zone 'Asia/Kolkata')::date >= v_from_date)
        and (v_to_date is null or (review.created_at at time zone 'Asia/Kolkata')::date <= v_to_date)),
    'responseRate', case when property.published_count = 0 then null else round((
      select count(*)::numeric * 100 / property.published_count
      from public.property_review_responses response
      join public.property_reviews review on review.id = response.review_id
      where review.property_id = property.id and review.publication_status = 'PUBLISHED'
        and review.deleted_at is null and response.publication_status = 'PUBLISHED'
        and response.deleted_at is null and response.review_revision_number = review.revision_number
        and (v_rating is null or review.overall_rating = v_rating)
        and (v_from_date is null or (review.created_at at time zone 'Asia/Kolkata')::date >= v_from_date)
        and (v_to_date is null or (review.created_at at time zone 'Asia/Kolkata')::date <= v_to_date)
    ), 1) end,
    'coverPhotoId', (select photo.photo_id from public.property_revision_photos photo
      where photo.revision_id = property.approved_revision_id and photo.is_cover limit 1),
    'categoryAverages', coalesce((
      select jsonb_object_agg(rating.category_code,
        jsonb_build_object('average', round(avg(rating.rating)::numeric, 2), 'count', count(*)))
      from public.property_review_category_ratings rating
      join public.property_reviews review on review.id = rating.review_id
      where review.property_id = property.id and review.publication_status = 'PUBLISHED'
        and review.deleted_at is null
        and (v_rating is null or review.overall_rating = v_rating)
        and (v_from_date is null or (review.created_at at time zone 'Asia/Kolkata')::date >= v_from_date)
        and (v_to_date is null or (review.created_at at time zone 'Asia/Kolkata')::date <= v_to_date)
      group by rating.category_code
    ), '{}'::jsonb)
  ) order by property.published_count desc, property.overall_average desc nulls last,
    property.display_name, property.id), '[]'::jsonb)
  into v_items from page property;

  return jsonb_build_object('items', v_items, 'totalCount', v_total);
end
$$;

create or replace function public.admin_review_property_analytics_v1(
  p_search text default null,
  p_limit integer default 25,
  p_offset integer default 0
)
returns jsonb
language sql
stable
security definer
set search_path = pg_catalog, public, auth
as $$
  select public.admin_review_property_analytics_v2('{}'::jsonb, p_search, p_limit, p_offset)
$$;

create or replace function public.admin_review_facility_analytics_v1(
  p_category_code text,
  p_filters jsonb default '{}'::jsonb,
  p_minimum_property_ratings integer default 5,
  p_limit integer default 25,
  p_offset integer default 0
)
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_admin uuid := public._property_review_require_admin_v1();
  v_property_id uuid := nullif(p_filters ->> 'propertyId', '')::uuid;
  v_owner_id uuid := nullif(p_filters ->> 'ownerId', '')::uuid;
  v_from_date date := nullif(p_filters ->> 'fromDate', '')::date;
  v_to_date date := nullif(p_filters ->> 'toDate', '')::date;
  v_rating smallint := nullif(p_filters ->> 'rating', '')::smallint;
  v_items jsonb;
  v_highest jsonb;
  v_lowest jsonb;
  v_trend jsonb;
  v_recent jsonb;
  v_summary jsonb;
  v_total integer;
begin
  if p_category_code is null or p_category_code not in ('FOOD_QUALITY','CLEANLINESS','MAINTENANCE','OWNER_BEHAVIOUR',
      'ROOM_FACILITIES','SAFETY_SECURITY','VALUE_FOR_MONEY','WIFI_UTILITIES')
    or p_filters is null or jsonb_typeof(p_filters) <> 'object'
    or p_minimum_property_ratings is null or p_minimum_property_ratings not between 1 and 10000
    or p_limit is null or p_limit not between 1 and 50 or p_offset is null or p_offset < 0
    or v_rating is not null and v_rating not between 1 and 5
    or v_from_date is not null and v_to_date is not null and v_from_date > v_to_date then
    raise exception 'Invalid facility analytics filters' using errcode = '22023';
  end if;

  with ratings as (
    select category.rating, category.category_code, review.id as review_id,
      review.property_id, review.overall_rating, review.title, review.review_text,
      review.created_at, property.property_code, property.owner_id,
      coalesce(revision.snapshot ->> 'property_name', property.property_name) as property_name,
      owner.full_name as owner_name,
      coalesce(revision.snapshot -> 'location' ->> 'state', location.state) as state,
      coalesce(revision.snapshot -> 'location' ->> 'city', location.city) as city,
      coalesce(revision.snapshot -> 'location' ->> 'locality', location.locality) as locality
    from public.property_review_category_ratings category
    join public.property_reviews review on review.id = category.review_id
    join public.properties property on property.id = review.property_id
    left join public.property_revisions revision on revision.id = property.approved_revision_id
    left join public.property_locations location on location.property_id = property.id
    left join public.profiles owner on owner.id = property.owner_id
    where category.category_code = p_category_code
      and review.publication_status = 'PUBLISHED' and review.deleted_at is null
      and property.deleted_at is null
      and (v_property_id is null or property.id = v_property_id)
      and (v_owner_id is null or property.owner_id = v_owner_id)
      and (nullif(p_filters ->> 'state', '') is null or
        coalesce(revision.snapshot -> 'location' ->> 'state', location.state) ilike '%' || p_filters ->> 'state' || '%')
      and (nullif(p_filters ->> 'city', '') is null or
        coalesce(revision.snapshot -> 'location' ->> 'city', location.city) ilike '%' || p_filters ->> 'city' || '%')
      and (nullif(p_filters ->> 'locality', '') is null or
        coalesce(revision.snapshot -> 'location' ->> 'locality', location.locality) ilike '%' || p_filters ->> 'locality' || '%')
      and (nullif(p_filters ->> 'category', '') is null or
        coalesce(revision.snapshot ->> 'property_category', property.property_category) = p_filters ->> 'category')
      and (v_rating is null or review.overall_rating = v_rating)
      and (v_from_date is null or (review.created_at at time zone 'Asia/Kolkata')::date >= v_from_date)
      and (v_to_date is null or (review.created_at at time zone 'Asia/Kolkata')::date <= v_to_date)
  )
  select jsonb_build_object(
    'average', round(avg(rating)::numeric, 2),
    'count', count(*),
    'distribution', (select jsonb_object_agg(stars::text, coalesce(counts.rating_count, 0))
      from generate_series(1, 5) as distribution(stars)
      left join (select rating, count(*) as rating_count from ratings group by rating) counts
        on counts.rating = stars)
  ) into v_summary from ratings;

  with ratings as (
    select category.rating, review.id as review_id, review.property_id,
      review.overall_rating, review.title, review.review_text, review.created_at,
      property.property_code, coalesce(revision.snapshot ->> 'property_name', property.property_name) as property_name,
      coalesce(revision.snapshot -> 'location' ->> 'city', location.city) as city,
      property.owner_id, property.property_category
    from public.property_review_category_ratings category
    join public.property_reviews review on review.id = category.review_id
    join public.properties property on property.id = review.property_id
    left join public.property_revisions revision on revision.id = property.approved_revision_id
    left join public.property_locations location on location.property_id = property.id
    where category.category_code = p_category_code
      and review.publication_status = 'PUBLISHED' and review.deleted_at is null
      and property.deleted_at is null
      and (v_property_id is null or property.id = v_property_id)
      and (v_owner_id is null or property.owner_id = v_owner_id)
      and (nullif(p_filters ->> 'state', '') is null or
        coalesce(revision.snapshot -> 'location' ->> 'state', location.state) ilike '%' || p_filters ->> 'state' || '%')
      and (nullif(p_filters ->> 'city', '') is null or
        coalesce(revision.snapshot -> 'location' ->> 'city', location.city) ilike '%' || p_filters ->> 'city' || '%')
      and (nullif(p_filters ->> 'locality', '') is null or
        coalesce(revision.snapshot -> 'location' ->> 'locality', location.locality) ilike '%' || p_filters ->> 'locality' || '%')
      and (nullif(p_filters ->> 'category', '') is null or
        coalesce(revision.snapshot ->> 'property_category', property.property_category) = p_filters ->> 'category')
      and (v_rating is null or review.overall_rating = v_rating)
      and (v_from_date is null or (review.created_at at time zone 'Asia/Kolkata')::date >= v_from_date)
      and (v_to_date is null or (review.created_at at time zone 'Asia/Kolkata')::date <= v_to_date)
  ), property_ratings as (
    select property_id, property_code, property_name, city, count(*) as rating_count,
      avg(rating)::numeric as average_rating
    from ratings
    group by property_id, property_code, property_name, city
    having count(*) >= p_minimum_property_ratings
  )
  select count(*)::integer into v_total from property_ratings;

  with ratings as (
    select category.rating, review.id as review_id, review.property_id,
      review.overall_rating, review.created_at,
      property.property_code, property.property_name,
      coalesce(revision.snapshot -> 'location' ->> 'city', location.city) as city
    from public.property_review_category_ratings category
    join public.property_reviews review on review.id = category.review_id
    join public.properties property on property.id = review.property_id
    left join public.property_revisions revision on revision.id = property.approved_revision_id
    left join public.property_locations location on location.property_id = property.id
    where category.category_code = p_category_code
      and review.publication_status = 'PUBLISHED' and review.deleted_at is null
      and property.deleted_at is null
      and (v_property_id is null or property.id = v_property_id)
      and (v_owner_id is null or property.owner_id = v_owner_id)
      and (nullif(p_filters ->> 'state', '') is null or
        coalesce(revision.snapshot -> 'location' ->> 'state', location.state) ilike '%' || p_filters ->> 'state' || '%')
      and (nullif(p_filters ->> 'city', '') is null or
        coalesce(revision.snapshot -> 'location' ->> 'city', location.city) ilike '%' || p_filters ->> 'city' || '%')
      and (nullif(p_filters ->> 'locality', '') is null or
        coalesce(revision.snapshot -> 'location' ->> 'locality', location.locality) ilike '%' || p_filters ->> 'locality' || '%')
      and (nullif(p_filters ->> 'category', '') is null or
        coalesce(revision.snapshot ->> 'property_category', property.property_category) = p_filters ->> 'category')
      and (v_rating is null or review.overall_rating = v_rating)
      and (v_from_date is null or (review.created_at at time zone 'Asia/Kolkata')::date >= v_from_date)
      and (v_to_date is null or (review.created_at at time zone 'Asia/Kolkata')::date <= v_to_date)
  ), property_ratings as (
    select property_id, property_code, property_name, city, count(*) as rating_count,
      avg(rating)::numeric as average_rating
    from ratings group by property_id, property_code, property_name, city
    having count(*) >= p_minimum_property_ratings
  ), ranked as (
    select property_ratings.*,
      row_number() over (order by average_rating desc, rating_count desc, property_name, property_id) as rank
    from property_ratings
  ), page as (
    select * from ranked
    order by average_rating desc, rating_count desc, property_name, property_id
    limit p_limit offset p_offset
  )
  select coalesce(jsonb_agg(jsonb_build_object(
    'propertyId', property_id, 'propertyCode', property_code, 'propertyName', property_name,
    'city', city, 'ratingCount', rating_count, 'average', round(average_rating, 2),
    'rank', rank
  ) order by average_rating desc, rating_count desc, property_name, property_id), '[]'::jsonb)
  into v_items from page;

  with ratings as (
    select category.rating, review.property_id, property.property_code,
      coalesce(revision.snapshot ->> 'property_name', property.property_name) as property_name,
      coalesce(revision.snapshot -> 'location' ->> 'city', location.city) as city
    from public.property_review_category_ratings category
    join public.property_reviews review on review.id = category.review_id
    join public.properties property on property.id = review.property_id
    left join public.property_revisions revision on revision.id = property.approved_revision_id
    left join public.property_locations location on location.property_id = property.id
    where category.category_code = p_category_code and review.publication_status = 'PUBLISHED'
      and review.deleted_at is null and property.deleted_at is null
      and (v_property_id is null or property.id = v_property_id)
      and (v_owner_id is null or property.owner_id = v_owner_id)
      and (nullif(p_filters ->> 'state', '') is null or
        coalesce(revision.snapshot -> 'location' ->> 'state', location.state) ilike '%' || p_filters ->> 'state' || '%')
      and (nullif(p_filters ->> 'city', '') is null or
        coalesce(revision.snapshot -> 'location' ->> 'city', location.city) ilike '%' || p_filters ->> 'city' || '%')
      and (nullif(p_filters ->> 'locality', '') is null or
        coalesce(revision.snapshot -> 'location' ->> 'locality', location.locality) ilike '%' || p_filters ->> 'locality' || '%')
      and (nullif(p_filters ->> 'category', '') is null or
        coalesce(revision.snapshot ->> 'property_category', property.property_category) = p_filters ->> 'category')
      and (v_rating is null or review.overall_rating = v_rating)
      and (v_from_date is null or (review.created_at at time zone 'Asia/Kolkata')::date >= v_from_date)
      and (v_to_date is null or (review.created_at at time zone 'Asia/Kolkata')::date <= v_to_date)
  ), property_ratings as (
    select property_id, property_code, property_name, city, count(*) as rating_count,
      avg(rating)::numeric as average_rating
    from ratings group by property_id, property_code, property_name, city
    having count(*) >= p_minimum_property_ratings
  )
  select
    (select coalesce(jsonb_agg(jsonb_build_object(
      'propertyId', top_item.property_id, 'propertyCode', top_item.property_code,
      'propertyName', top_item.property_name, 'city', top_item.city,
      'ratingCount', top_item.rating_count, 'average', round(top_item.average_rating, 2)
    ) order by top_item.average_rating desc, top_item.rating_count desc,
      top_item.property_name, top_item.property_id), '[]'::jsonb)
      from (select * from property_ratings order by average_rating desc, rating_count desc,
        property_name, property_id limit 5) top_item),
    (select coalesce(jsonb_agg(jsonb_build_object(
      'propertyId', bottom_item.property_id, 'propertyCode', bottom_item.property_code,
      'propertyName', bottom_item.property_name, 'city', bottom_item.city,
      'ratingCount', bottom_item.rating_count, 'average', round(bottom_item.average_rating, 2)
    ) order by bottom_item.average_rating, bottom_item.rating_count desc,
      bottom_item.property_name, bottom_item.property_id), '[]'::jsonb)
      from (select * from property_ratings order by average_rating, rating_count desc,
        property_name, property_id limit 5) bottom_item)
  into v_highest, v_lowest;

  with ratings as (
    select category.rating, review.created_at
    from public.property_review_category_ratings category
    join public.property_reviews review on review.id = category.review_id
    join public.properties property on property.id = review.property_id
    left join public.property_revisions revision on revision.id = property.approved_revision_id
    left join public.property_locations location on location.property_id = property.id
    where category.category_code = p_category_code and review.publication_status = 'PUBLISHED'
      and review.deleted_at is null and property.deleted_at is null
      and (v_property_id is null or property.id = v_property_id)
      and (v_owner_id is null or property.owner_id = v_owner_id)
      and (nullif(p_filters ->> 'state', '') is null or
        coalesce(revision.snapshot -> 'location' ->> 'state', location.state) ilike '%' || p_filters ->> 'state' || '%')
      and (nullif(p_filters ->> 'city', '') is null or
        coalesce(revision.snapshot -> 'location' ->> 'city', location.city) ilike '%' || p_filters ->> 'city' || '%')
      and (nullif(p_filters ->> 'locality', '') is null or
        coalesce(revision.snapshot -> 'location' ->> 'locality', location.locality) ilike '%' || p_filters ->> 'locality' || '%')
      and (nullif(p_filters ->> 'category', '') is null or
        coalesce(revision.snapshot ->> 'property_category', property.property_category) = p_filters ->> 'category')
      and (v_rating is null or review.overall_rating = v_rating)
      and (v_from_date is null or (review.created_at at time zone 'Asia/Kolkata')::date >= v_from_date)
      and (v_to_date is null or (review.created_at at time zone 'Asia/Kolkata')::date <= v_to_date)
  )
  select coalesce(jsonb_agg(jsonb_build_object(
    'month', to_char(month_start, 'YYYY-MM-DD'), 'average', round(average_rating, 2), 'count', rating_count
  ) order by month_start), '[]'::jsonb)
  into v_trend
  from (select date_trunc('month', created_at at time zone 'Asia/Kolkata') as month_start,
      avg(rating)::numeric as average_rating, count(*) as rating_count
    from ratings group by 1) trend;

  with ratings as (
    select category.rating, review.id as review_id, review.overall_rating,
      review.title, review.review_text, review.created_at, property.id as property_id,
      property.property_name, property.property_code
    from public.property_review_category_ratings category
    join public.property_reviews review on review.id = category.review_id
    join public.properties property on property.id = review.property_id
    left join public.property_revisions revision on revision.id = property.approved_revision_id
    left join public.property_locations location on location.property_id = property.id
    where category.category_code = p_category_code and review.publication_status = 'PUBLISHED'
      and review.deleted_at is null and property.deleted_at is null
      and (v_property_id is null or property.id = v_property_id)
      and (v_owner_id is null or property.owner_id = v_owner_id)
      and (nullif(p_filters ->> 'state', '') is null or
        coalesce(revision.snapshot -> 'location' ->> 'state', location.state) ilike '%' || p_filters ->> 'state' || '%')
      and (nullif(p_filters ->> 'city', '') is null or
        coalesce(revision.snapshot -> 'location' ->> 'city', location.city) ilike '%' || p_filters ->> 'city' || '%')
      and (nullif(p_filters ->> 'locality', '') is null or
        coalesce(revision.snapshot -> 'location' ->> 'locality', location.locality) ilike '%' || p_filters ->> 'locality' || '%')
      and (nullif(p_filters ->> 'category', '') is null or
        coalesce(revision.snapshot ->> 'property_category', property.property_category) = p_filters ->> 'category')
      and (v_rating is null or review.overall_rating = v_rating)
      and (v_from_date is null or (review.created_at at time zone 'Asia/Kolkata')::date >= v_from_date)
      and (v_to_date is null or (review.created_at at time zone 'Asia/Kolkata')::date <= v_to_date)
  )
  select coalesce(jsonb_agg(jsonb_build_object(
    'reviewId', review_id, 'propertyId', property_id, 'propertyName', property_name,
    'propertyCode', property_code, 'categoryRating', rating, 'overallRating', overall_rating,
    'title', title, 'reviewText', left(review_text, 180), 'createdAt', created_at
  ) order by created_at desc, review_id), '[]'::jsonb)
  into v_recent from (select * from ratings order by created_at desc, review_id limit 10) recent;

  return jsonb_build_object(
    'categoryCode', p_category_code, 'minimumPropertyRatings', p_minimum_property_ratings,
    'summary', v_summary, 'rankings', v_items, 'rankingTotalCount', v_total,
    'highestRatedProperties', v_highest, 'lowestRatedProperties', v_lowest,
    'trend', v_trend, 'recentReviews', v_recent
  );
end
$$;

create or replace function public.admin_review_audit_list_v2(
  p_actor_id uuid default null,
  p_action text default null,
  p_target_type text default null,
  p_property_id uuid default null,
  p_from_date date default null,
  p_to_date date default null,
  p_review_id uuid default null,
  p_search text default null,
  p_limit integer default 50,
  p_offset integer default 0
)
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_admin uuid := public._property_review_require_admin_v1();
  v_items jsonb;
  v_total integer;
begin
  if p_from_date is not null and p_to_date is not null and p_from_date > p_to_date
    or p_target_type is not null and p_target_type not in ('REVIEW','RESPONSE','MEDIA','REPORT')
    or p_limit is null or p_limit not between 1 and 100
    or p_offset is null or p_offset < 0 then
    raise exception 'Invalid moderation history filters' using errcode = '22023';
  end if;
  with matched as (
    select event.id, event.review_id, event.event_type, event.previous_values,
      event.updated_values, event.reason, event.created_at, actor.id as actor_id,
      actor.full_name as actor_name, review.property_id, property.property_code,
      coalesce(revision.snapshot ->> 'property_name', property.property_name) as property_name,
      coalesce(event.previous_values ->> 'targetType', event.updated_values ->> 'targetType',
        case when event.event_type like '%RESPONSE%' then 'RESPONSE'
          when event.event_type like '%MEDIA%' then 'MEDIA'
          when event.event_type like '%REPORT%' then 'REPORT' else 'REVIEW' end) as target_type
    from public.property_review_audit_events event
    left join public.property_reviews review on review.id = event.review_id
    left join public.properties property on property.id = review.property_id
    left join public.property_revisions revision on revision.id = property.approved_revision_id
    left join public.profiles actor on actor.id = event.actor_user_id
    where (p_actor_id is null or event.actor_user_id = p_actor_id)
      and (p_action is null or event.event_type = p_action)
      and (p_target_type is null or coalesce(event.previous_values ->> 'targetType',
        event.updated_values ->> 'targetType',
        case when event.event_type like '%RESPONSE%' then 'RESPONSE'
          when event.event_type like '%MEDIA%' then 'MEDIA'
          when event.event_type like '%REPORT%' then 'REPORT' else 'REVIEW' end) = p_target_type)
      and (p_property_id is null or review.property_id = p_property_id)
      and (p_review_id is null or event.review_id = p_review_id
        or event.previous_values ->> 'targetId' = p_review_id::text
        or event.updated_values ->> 'targetId' = p_review_id::text)
      and (p_from_date is null or (event.created_at at time zone 'Asia/Kolkata')::date >= p_from_date)
      and (p_to_date is null or (event.created_at at time zone 'Asia/Kolkata')::date <= p_to_date)
      and (p_search is null or concat_ws(' ', event.event_type, event.reason, actor.full_name,
        property.property_name, property.property_code, event.review_id::text)
        ilike '%' || left(p_search, 100) || '%')
  ), counted as (
    select matched.*, count(*) over () as total_count from matched
  ), page as (
    select * from counted
    order by created_at desc, id desc
    limit p_limit offset p_offset
  )
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', item.id, 'reviewId', item.review_id, 'propertyId', item.property_id,
    'propertyCode', item.property_code, 'propertyName', item.property_name,
    'actorId', item.actor_id, 'eventType', item.event_type,
    'targetType', item.target_type, 'actorName', coalesce(item.actor_name, 'Deleted account'),
    'previousValues', item.previous_values, 'updatedValues', item.updated_values,
    'reason', item.reason, 'createdAt', item.created_at
  ) order by item.created_at desc, item.id desc), '[]'::jsonb),
    coalesce(max(item.total_count)::integer, (select count(*)::integer from matched))
  into v_items, v_total
  from page item;
  return jsonb_build_object('items', v_items, 'totalCount', v_total);
end
$$;

drop function if exists public.admin_review_delete_v1(uuid, text);
create function public.admin_review_delete_v1(
  p_review_id uuid,
  p_expected_revision integer,
  p_reason_code text,
  p_explanation text,
  p_confirm boolean
)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_admin uuid := public._property_review_require_admin_v1();
  v_review public.property_reviews;
  v_response record;
  v_reason text;
begin
  if p_review_id is null or p_expected_revision is null
    or p_reason_code not in ('SPAM','ABUSIVE_LANGUAGE','HARASSMENT','PERSONAL_INFORMATION',
      'INAPPROPRIATE_PHOTOS','SUSPECTED_FRAUD','UNRELATED_CONTENT','OTHER')
    or char_length(btrim(coalesce(p_explanation, ''))) not between 5 and 1000
    or p_confirm is distinct from true then
    raise exception 'Deletion requires a reason, explanation and explicit confirmation'
      using errcode = '22023';
  end if;
  v_reason := p_reason_code || ': ' || btrim(p_explanation);
  select * into v_review from public.property_reviews where id = p_review_id for update;
  if not found or v_review.deleted_at is not null then
    raise exception 'Review not found or already deleted' using errcode = 'P0002';
  end if;
  if v_review.revision_number <> p_expected_revision then
    raise exception 'Review changed after it was opened. Reload before deleting.'
      using errcode = '40001';
  end if;

  update public.property_reviews
  set publication_status = 'DELETED', deleted_at = now(),
      title = null, review_text = null, updated_at = now()
  where id = p_review_id and revision_number = p_expected_revision;
  if not found then
    raise exception 'Review changed during deletion. Reload before retrying.'
      using errcode = '40001';
  end if;
  delete from public.property_review_category_ratings where review_id = p_review_id;
  delete from public.property_review_helpful_votes where review_id = p_review_id;

  for v_response in
    select id, owner_user_id, publication_status
    from public.property_review_responses
    where review_id = p_review_id and deleted_at is null
    order by id for update
  loop
    update public.property_review_responses
    set publication_status = 'DELETED', deleted_at = now(), response_text = '', updated_at = now()
    where id = v_response.id and deleted_at is null;
    insert into public.property_review_audit_events(
      review_id, actor_user_id, event_type, previous_values, updated_values, reason
    ) values (
      p_review_id, v_admin, 'ADMIN_RESPONSE_DELETED',
      jsonb_build_object('responseId', v_response.id, 'status', v_response.publication_status),
      jsonb_build_object('responseId', v_response.id, 'status', 'DELETED'),
      v_reason
    );
    insert into public.app_notifications(
      user_id, target_role, title, body, route, category, reference_type, reference_id
    ) values (
      v_response.owner_user_id, 'PG_OWNER', 'Owner response removed by moderation',
      'Your response was removed after moderation review.',
      '/owner/reviews', 'REVIEWS', 'property_review_moderation', v_response.id
    )
    on conflict(user_id, target_role, title, reference_type, reference_id)
      where reference_type is not null and reference_id is not null do nothing;
  end loop;

  update public.property_review_media
  set upload_status = 'DELETED', moderation_status = 'DELETED',
      deleted_at = coalesce(deleted_at, now())
  where review_id = p_review_id and deleted_at is null
    and upload_status = 'VERIFIED';

  insert into public.property_review_audit_events(
    review_id, actor_user_id, event_type, previous_values, updated_values, reason
  ) values (
    p_review_id, v_admin, 'ADMIN_REVIEW_DELETED',
    jsonb_build_object('status', v_review.publication_status,
      'revisionNumber', v_review.revision_number, 'overallRating', v_review.overall_rating),
    jsonb_build_object('status', 'DELETED', 'deleted', true),
    v_reason
  );
  insert into public.app_notifications(
    user_id, target_role, title, body, route, category, reference_type, reference_id
  ) values (
    v_review.tenant_user_id, 'TENANT', 'Review moderation update',
    'Your review was removed after moderation review.',
    '/tenant/reviews', 'REVIEWS', 'property_review_moderation', p_review_id
  )
  on conflict(user_id, target_role, title, reference_type, reference_id)
    where reference_type is not null and reference_id is not null do nothing;
  return jsonb_build_object('id', p_review_id, 'status', 'DELETED', 'reversible', false);
end
$$;

drop function if exists public.admin_review_response_delete_v1(uuid, text);
create function public.admin_review_response_delete_v1(
  p_response_id uuid,
  p_expected_updated_at timestamptz,
  p_reason_code text,
  p_explanation text,
  p_confirm boolean
)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_admin uuid := public._property_review_require_admin_v1();
  v_review_id uuid;
  v_response public.property_review_responses;
  v_reason text;
begin
  if p_response_id is null or p_expected_updated_at is null
    or p_reason_code not in ('SPAM','ABUSIVE_LANGUAGE','HARASSMENT','PERSONAL_INFORMATION',
      'INAPPROPRIATE_PHOTOS','SUSPECTED_FRAUD','UNRELATED_CONTENT','OTHER')
    or char_length(btrim(coalesce(p_explanation, ''))) not between 5 and 1000
    or p_confirm is distinct from true then
    raise exception 'Response deletion requires a reason, explanation and explicit confirmation'
      using errcode = '22023';
  end if;
  v_reason := p_reason_code || ': ' || btrim(p_explanation);
  select review.id into v_review_id
  from public.property_review_responses response
  join public.property_reviews review on review.id = response.review_id
  where response.id = p_response_id for update of review;
  if not found then raise exception 'Response not found' using errcode = 'P0002'; end if;
  select * into v_response from public.property_review_responses
  where id = p_response_id and review_id = v_review_id for update;
  if not found or v_response.deleted_at is not null then
    raise exception 'Response not found or already deleted' using errcode = 'P0002';
  end if;
  if v_response.updated_at is distinct from p_expected_updated_at then
    raise exception 'Response changed after it was opened. Reload before deleting.'
      using errcode = '40001';
  end if;
  update public.property_review_responses
  set publication_status = 'DELETED', deleted_at = now(), response_text = '', updated_at = now()
  where id = p_response_id and updated_at = p_expected_updated_at and deleted_at is null;
  if not found then
    raise exception 'Response changed during deletion. Reload before retrying.'
      using errcode = '40001';
  end if;
  insert into public.property_review_audit_events(
    review_id, actor_user_id, event_type, previous_values, updated_values, reason
  ) values (
    v_review_id, v_admin, 'ADMIN_RESPONSE_DELETED',
    jsonb_build_object('responseId', p_response_id, 'status', v_response.publication_status),
    jsonb_build_object('responseId', p_response_id, 'status', 'DELETED'),
    v_reason
  );
  insert into public.app_notifications(
    user_id, target_role, title, body, route, category, reference_type, reference_id
  ) values (
    v_response.owner_user_id, 'PG_OWNER', 'Owner response removed by moderation',
    'Your response was removed after moderation review.',
    '/owner/reviews', 'REVIEWS', 'property_review_moderation', p_response_id
  )
  on conflict(user_id, target_role, title, reference_type, reference_id)
    where reference_type is not null and reference_id is not null do nothing;
  return jsonb_build_object('id', p_response_id, 'status', 'DELETED', 'reversible', false);
end
$$;

revoke all on function public.admin_review_center_summary_v2(jsonb) from public, anon, authenticated;
revoke all on function public.admin_review_property_analytics_v2(jsonb,text,integer,integer) from public, anon, authenticated;
revoke all on function public.admin_review_facility_analytics_v1(text,jsonb,integer,integer,integer) from public, anon, authenticated;
revoke all on function public.admin_review_audit_list_v2(uuid,text,text,uuid,date,date,uuid,text,integer,integer) from public, anon, authenticated;
revoke all on function public.admin_review_delete_v1(uuid,integer,text,text,boolean) from public, anon, authenticated;
revoke all on function public.admin_review_response_delete_v1(uuid,timestamptz,text,text,boolean) from public, anon, authenticated;
grant execute on function public.admin_review_center_summary_v2(jsonb) to authenticated;
grant execute on function public.admin_review_property_analytics_v2(jsonb,text,integer,integer) to authenticated;
grant execute on function public.admin_review_facility_analytics_v1(text,jsonb,integer,integer,integer) to authenticated;
grant execute on function public.admin_review_audit_list_v2(uuid,text,text,uuid,date,date,uuid,text,integer,integer) to authenticated;
grant execute on function public.admin_review_delete_v1(uuid,integer,text,text,boolean) to authenticated;
grant execute on function public.admin_review_response_delete_v1(uuid,timestamptz,text,text,boolean) to authenticated;

commit;
