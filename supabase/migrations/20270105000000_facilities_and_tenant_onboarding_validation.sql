begin;

-- M39: property-scoped tenant contact validation and legacy facility compatibility.

create or replace function public._tenant_normalize_email_v1(p_email text)
returns text
language sql
immutable
set search_path = pg_catalog
as $$
  select case when p_email is null then null
    else lower(regexp_replace(p_email, '^[[:space:]]+|[[:space:]]+$', '', 'g'))
  end
$$;

create or replace function public._tenant_normalize_mobile_v1(p_mobile text)
returns text
language plpgsql
immutable
set search_path = pg_catalog
as $$
declare
  v_digits text;
begin
  if p_mobile is null or p_mobile !~ '^[[:space:]]*\+?[0-9][0-9[:space:]().-]*$' then
    return null;
  end if;
  v_digits := regexp_replace(p_mobile, '[^0-9]', '', 'g');
  if length(v_digits) = 12 and left(v_digits, 2) = '91' then
    v_digits := substring(v_digits from 3);
  end if;
  if v_digits ~ '^[6-9][0-9]{9}$' then
    return v_digits;
  end if;
  return null;
end
$$;

revoke all on function public._tenant_normalize_email_v1(text)
  from public, anon, authenticated;
revoke all on function public._tenant_normalize_mobile_v1(text)
  from public, anon, authenticated;

create or replace function public._tenant_duplicate_contact_v1(
  p_property_id uuid,
  p_email text,
  p_mobile text,
  p_exclude_onboarding_id uuid,
  p_user_id uuid,
  p_lock boolean
)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_email text := public._tenant_normalize_email_v1(p_email);
  v_mobile text := public._tenant_normalize_mobile_v1(p_mobile);
  v_email_conflict boolean;
  v_mobile_conflict boolean;
  v_unresolved_email_conflict boolean;
  v_unresolved_mobile_conflict boolean;
begin
  if p_property_id is null then
    return jsonb_build_object('valid', false, 'code', 'INVALID_PROPERTY');
  end if;
  if v_email is null or v_email !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$' then
    return jsonb_build_object('valid', false, 'code', 'INVALID_EMAIL');
  end if;
  if v_mobile is null then
    return jsonb_build_object('valid', false, 'code', 'INVALID_MOBILE');
  end if;

  if p_lock then
    perform pg_advisory_xact_lock(hashtext('pgbuddy:tenant-email:' || p_property_id::text || ':' || v_email));
    perform pg_advisory_xact_lock(hashtext('pgbuddy:tenant-mobile:' || p_property_id::text || ':' || v_mobile));
  end if;

  if p_user_id is not null and exists (
    select 1
    from public.tenant_stays s
    where s.user_id = p_user_id and s.status = 'ACTIVE'
  ) then
    return jsonb_build_object('valid', false, 'code', 'ACTIVE_STAY');
  end if;

  select
    exists (
      select 1
      from public.tenant_onboardings o
      where o.property_id = p_property_id
        and o.status in ('PENDING', 'AWAITING_CONFIRMATION')
        and o.id is distinct from p_exclude_onboarding_id
        and public._tenant_normalize_email_v1(o.email) = v_email
    ),
    exists (
      select 1
      from public.tenant_onboardings o
      where o.property_id = p_property_id
        and o.status in ('PENDING', 'AWAITING_CONFIRMATION')
        and o.id is distinct from p_exclude_onboarding_id
        and public._tenant_normalize_mobile_v1(o.mobile) = v_mobile
    )
  into v_unresolved_email_conflict, v_unresolved_mobile_conflict;

  select
    v_unresolved_email_conflict or exists (
      select 1
      from public.tenant_stays s
      join public.tenant_onboardings o on o.id = s.onboarding_id
      where s.property_id = p_property_id
        and s.status = 'ACTIVE'
        and o.id is distinct from p_exclude_onboarding_id
        and public._tenant_normalize_email_v1(o.email) = v_email
    ),
    v_unresolved_mobile_conflict or exists (
      select 1
      from public.tenant_stays s
      join public.tenant_onboardings o on o.id = s.onboarding_id
      where s.property_id = p_property_id
        and s.status = 'ACTIVE'
        and o.id is distinct from p_exclude_onboarding_id
        and public._tenant_normalize_mobile_v1(o.mobile) = v_mobile
    )
  into v_email_conflict, v_mobile_conflict;

  if v_email_conflict or v_mobile_conflict then
    return jsonb_build_object(
      'valid', false,
      'code', case
        when v_unresolved_email_conflict or v_unresolved_mobile_conflict then 'UNRESOLVED_REQUEST'
        when v_email_conflict and v_mobile_conflict then 'EMAIL_AND_MOBILE_CONFLICT'
        when v_email_conflict then 'EMAIL_CONFLICT'
        else 'MOBILE_CONFLICT'
      end,
      'email_conflict', v_email_conflict,
      'mobile_conflict', v_mobile_conflict,
      'unresolved_conflict', v_unresolved_email_conflict or v_unresolved_mobile_conflict
    );
  end if;
  return jsonb_build_object('valid', true);
end
$$;

revoke all on function public._tenant_duplicate_contact_v1(uuid,text,text,uuid,uuid,boolean)
  from public, anon, authenticated;

create or replace function public.tenant_onboarding_contact_check_v1(
  p_id uuid,
  p_email text,
  p_mobile text
)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_o public.tenant_onboardings;
  v_owner boolean;
  v_tenant boolean;
  v_email text := public._tenant_normalize_email_v1(p_email);
  v_mobile text := public._tenant_normalize_mobile_v1(p_mobile);
  v_email_valid boolean;
  v_mobile_valid boolean;
  v_conflict jsonb;
  v_verified_email text;
  v_verified_mobile text;
begin
  if p_id is null or not public._tenant_can_read(p_id) then
    raise exception 'Request not found or access denied' using errcode = '42501';
  end if;
  select * into v_o
  from public.tenant_onboardings
  where id = p_id;
  if v_o.status <> 'DRAFT' or v_o.created_by is distinct from auth.uid() then
    raise exception 'Editable onboarding draft required' using errcode = '42501';
  end if;

  v_owner := v_o.source = 'MANUAL'
    and public._tenant_actor('OWNER')
    and exists (
      select 1 from public.properties p
      where p.id = v_o.property_id and p.owner_id = auth.uid()
    );
  v_tenant := v_o.source = 'QR'
    and public._tenant_actor('TENANT')
    and v_o.user_id is not distinct from auth.uid();
  if not v_owner and not v_tenant then
    raise exception 'Editable onboarding draft required' using errcode = '42501';
  end if;

  if v_tenant then
    select public._tenant_normalize_email_v1(u.email)
    into v_verified_email
    from auth.users u
    where u.id = auth.uid() and u.email_confirmed_at is not null;
    select public._tenant_normalize_mobile_v1(p.mobile_number)
    into v_verified_mobile
    from public.profiles p
    where p.id = auth.uid() and p.mobile_verified_at is not null;
    if v_verified_email is not null and v_email is distinct from v_verified_email then
      return jsonb_build_object(
        'valid', false,
        'message', 'Use the email address verified for your account.'
      );
    end if;
    if v_verified_mobile is not null and v_mobile is distinct from v_verified_mobile then
      return jsonb_build_object(
        'valid', false,
        'message', 'Use the mobile number verified for your account.'
      );
    end if;
  end if;

  v_email_valid := v_email is not null
    and v_email ~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$';
  v_mobile_valid := v_mobile is not null;
  if not v_email_valid or not v_mobile_valid then
    if v_owner then
      return jsonb_build_object(
        'valid', false,
        'emailValid', v_email_valid,
        'mobileValid', v_mobile_valid,
        'message', case
          when not v_email_valid and not v_mobile_valid then 'Enter a valid email address and Indian mobile number.'
          when not v_email_valid then 'Enter a valid email address.'
          else 'Enter a valid Indian mobile number.'
        end
      );
    end if;
    return jsonb_build_object(
      'valid', false,
      'message', 'Enter a valid email address and Indian mobile number.'
    );
  end if;

  v_conflict := public._tenant_duplicate_contact_v1(
    v_o.property_id, v_email, v_mobile, p_id,
    case when v_tenant then v_o.user_id else null end,
    false
  );
  if v_owner then
    return jsonb_build_object(
      'valid', coalesce((v_conflict->>'valid')::boolean, false),
      'emailValid', not coalesce((v_conflict->>'email_conflict')::boolean, false),
      'mobileValid', not coalesce((v_conflict->>'mobile_conflict')::boolean, false),
      'message', case
        when v_conflict->>'code' = 'ACTIVE_STAY'
          then 'The tenant must complete checkout before joining another PG.'
        when coalesce((v_conflict->>'unresolved_conflict')::boolean, false)
          then 'A joining request with these contact details already exists.'
        when coalesce((v_conflict->>'email_conflict')::boolean, false)
          then 'This email is already registered to an active tenant in this PG.'
        when coalesce((v_conflict->>'mobile_conflict')::boolean, false)
          then 'This mobile number is already registered to an active tenant in this PG.'
        else null
      end
    );
  end if;
  if v_conflict->>'code' = 'ACTIVE_STAY' then
    return jsonb_build_object(
      'valid', false,
      'message', 'You already have an active PG stay. Please complete checkout before joining another PG.'
    );
  end if;
  return jsonb_build_object(
    'valid', coalesce((v_conflict->>'valid')::boolean, false),
    'message', case when coalesce((v_conflict->>'valid')::boolean, false)
      then null
      else 'These contact details cannot be used for a new joining request at this PG. Please contact the PG owner.'
    end
  );
end
$$;

revoke all on function public.tenant_onboarding_contact_check_v1(uuid,text,text)
  from public, anon;
grant execute on function public.tenant_onboarding_contact_check_v1(uuid,text,text)
  to authenticated;

create or replace function public.tenant_onboarding_save_v1(
  p_id uuid, p_details jsonb, p_bed uuid, p_terms jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  o public.tenant_onboardings;
  v_terms jsonb;
  v_mobile text;
  v_email text;
  v_alt text;
  v_conflict jsonb;
  v_verified_email text;
  v_verified_mobile text;
begin
  if not public._tenant_can_read(p_id) then
    raise exception 'Request not found or access denied' using errcode = '42501';
  end if;
  select * into o from public.tenant_onboardings where id = p_id;
  perform public._tenant_property(o.property_id, o.source = 'MANUAL');
  select * into o from public.tenant_onboardings where id = p_id for update;
  if o.status <> 'DRAFT' or o.created_by <> auth.uid() then
    raise exception 'Only your editable draft can be changed';
  end if;

  v_email := public._tenant_normalize_email_v1(p_details->>'email');
  v_mobile := public._tenant_normalize_mobile_v1(p_details->>'mobile');
  v_alt := public._tenant_normalize_mobile_v1(p_details->>'alternateMobile');
  if length(btrim(coalesce(p_details->>'fullName', ''))) not between 2 and 160
    or v_email is null
    or v_email !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$'
    or v_mobile is null
    or (nullif(btrim(p_details->>'alternateMobile'), '') is not null and v_alt is null) then
    raise exception 'Enter a valid name, email and Indian mobile number';
  end if;
  if coalesce((p_details->>'consent')::boolean, false) is not true then
    raise exception 'Privacy acknowledgment and authority to provide this information are required';
  end if;

  if o.user_id is not null then
    perform 1 from public.profiles where id = o.user_id for update;
  end if;
  if o.source = 'QR' then
    select public._tenant_normalize_email_v1(u.email)
    into v_verified_email
    from auth.users u
    where u.id = o.user_id and u.email_confirmed_at is not null;
    select public._tenant_normalize_mobile_v1(p.mobile_number)
    into v_verified_mobile
    from public.profiles p
    where p.id = o.user_id and p.mobile_verified_at is not null;
    if v_verified_email is not null and v_email is distinct from v_verified_email then
      raise exception 'Use the email address verified for your account.' using errcode = '22023';
    end if;
    if v_verified_mobile is not null and v_mobile is distinct from v_verified_mobile then
      raise exception 'Use the mobile number verified for your account.' using errcode = '22023';
    end if;
  end if;

  v_conflict := public._tenant_duplicate_contact_v1(
    o.property_id, v_email, v_mobile, p_id, o.user_id, true
  );
  if v_conflict->>'valid' = 'false' then
    raise exception 'DUPLICATE_CONTACT:%', v_conflict->>'code'
      using errcode = '23505';
  end if;
  v_terms := public._tenant_terms(o.property_id, p_bed, p_terms, o.source = 'MANUAL');
  update public.tenant_onboardings
  set full_name = btrim(p_details->>'fullName'),
      email = v_email,
      mobile = v_mobile,
      alternate_mobile = v_alt,
      joining_date = (v_terms->>'joiningDate')::date,
      stay_type = v_terms->>'stayType',
      days = (v_terms->>'days')::integer,
      preferred_bed_id = p_bed,
      requested_terms = v_terms,
      consent_at = now(),
      consent_version = 'tenant-onboarding-v1',
      updated_at = now()
  where id = p_id;
  return v_terms;
end
$$;
revoke all on function public.tenant_onboarding_save_v1(uuid,jsonb,uuid,jsonb)
  from public, anon, authenticated;
grant execute on function public.tenant_onboarding_save_v1(uuid,jsonb,uuid,jsonb)
  to authenticated;

create or replace function public.tenant_onboarding_submit_v1(
  p_id uuid, p_expected_terms jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  o public.tenant_onboardings;
  v_terms jsonb;
  v_conflict jsonb;
begin
  if not public._tenant_can_read(p_id) then
    raise exception 'Request not found or access denied' using errcode = '42501';
  end if;
  select * into o from public.tenant_onboardings where id = p_id;
  perform public._tenant_property(o.property_id);
  select * into o from public.tenant_onboardings where id = p_id for update;
  if o.user_id <> auth.uid() or o.source <> 'QR' then
    raise exception 'Only the applicant may submit' using errcode = '42501';
  end if;
  if o.status <> 'DRAFT' then
    return jsonb_build_object('id', o.id, 'status', o.status);
  end if;
  if o.consent_at is null or o.requested_terms is null then
    raise exception 'Complete the onboarding details';
  end if;
  perform 1 from public.profiles where id = o.user_id for update;
  v_conflict := public._tenant_duplicate_contact_v1(
    o.property_id, o.email, o.mobile, p_id, o.user_id, true
  );
  if v_conflict->>'valid' = 'false' then
    raise exception 'DUPLICATE_CONTACT:%', v_conflict->>'code'
      using errcode = '23505';
  end if;
  v_terms := public._tenant_terms(
    o.property_id, o.preferred_bed_id, o.requested_terms-'agreedRent', false
  );
  if v_terms is distinct from p_expected_terms or v_terms is distinct from o.requested_terms then
    raise exception 'Pricing or availability changed. Review Room & Rent again.';
  end if;
  perform public._tenant_required_media(p_id);
  update public.tenant_onboardings
  set status = 'PENDING', submitted_at = now(), updated_at = now()
  where id = p_id;
  insert into public.tenant_onboarding_events(onboarding_id, actor_id, event)
  values(p_id, auth.uid(), 'QR_SUBMITTED');
  return jsonb_build_object('id', p_id, 'status', 'PENDING');
end
$$;
revoke all on function public.tenant_onboarding_submit_v1(uuid,jsonb)
  from public, anon, authenticated;
grant execute on function public.tenant_onboarding_submit_v1(uuid,jsonb)
  to authenticated;

create or replace function public.tenant_onboarding_allocate_v1(
  p_id uuid, p_bed uuid, p_terms jsonb, p_expected_terms jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  o public.tenant_onboardings;
  v_terms jsonb;
  v_stay uuid;
  v_changed boolean;
  v_conflict jsonb;
begin
  select * into o from public.tenant_onboardings where id = p_id;
  perform public._tenant_property(o.property_id, true);
  select * into o from public.tenant_onboardings where id = p_id for update;
  if o.status = 'APPROVED' then
    return jsonb_build_object(
      'status', 'APPROVED',
      'stayId', (select id from public.tenant_stays where onboarding_id = p_id)
    );
  end if;
  if (o.source = 'MANUAL' and o.status <> 'DRAFT')
    or (o.source = 'QR' and o.status not in ('PENDING', 'AWAITING_CONFIRMATION')) then
    raise exception 'Request already reviewed';
  end if;
  if o.source = 'QR' then
    perform public._tenant_property(o.property_id, false);
  end if;
  if o.user_id is not null then
    perform 1 from public.profiles where id = o.user_id for update;
    if not exists (
      select 1 from public.profiles u
      join public.user_roles r on r.user_id = u.id
      where u.id = o.user_id
        and u.account_status = 'ACTIVE'
        and u.registration_status = 'COMPLETED'
        and r.role = 'TENANT'
    ) then
      raise exception 'The tenant account is not eligible for an active stay';
    end if;
  end if;
  v_conflict := public._tenant_duplicate_contact_v1(
    o.property_id, o.email, o.mobile, p_id, o.user_id, true
  );
  if v_conflict->>'valid' = 'false' then
    raise exception 'DUPLICATE_CONTACT:%', v_conflict->>'code'
      using errcode = '23505';
  end if;
  perform 1
  from public.property_rooms
  where id = (
    select room_id from public.property_beds
    where id = p_bed and property_id = o.property_id
  )
  for update;
  perform 1
  from public.property_beds
  where id = p_bed and property_id = o.property_id
  for update;

  v_terms := public._tenant_terms(o.property_id, p_bed, p_terms, true);
  if v_terms is distinct from p_expected_terms then
    raise exception 'Pricing changed. Refresh and confirm the final agreed price.';
  end if;
  if o.consent_at is null or o.requested_terms is null then
    raise exception 'Complete the onboarding details';
  end if;
  perform public._tenant_required_media(p_id);
  v_changed :=
    (v_terms-array['discount','discountPercent','agreedRent','totalRent']) is distinct
      from (o.requested_terms-array['discount','discountPercent','agreedRent','totalRent'])
    or (v_terms->>'agreedRent')::numeric > (o.requested_terms->>'agreedRent')::numeric;
  if o.source = 'QR'
    and v_changed
    and not (o.proposed_terms is not distinct from v_terms
      and coalesce(o.accepted_version = o.proposal_version, false)) then
    update public.tenant_onboardings
    set status = 'AWAITING_CONFIRMATION',
        proposed_terms = v_terms,
        proposal_version = proposal_version + 1,
        accepted_version = null,
        acknowledged_at = null,
        updated_at = now()
    where id = p_id;
    insert into public.tenant_onboarding_events(onboarding_id, actor_id, event, detail)
    values(p_id, auth.uid(), 'TERMS_PROPOSED', v_terms);
    return jsonb_build_object('status', 'AWAITING_CONFIRMATION');
  end if;

  insert into public.tenant_stays(
    onboarding_id, property_id, user_id, joining_date, planned_checkout,
    stay_type, days, base_rent, agreed_rent, security_deposit,
    pricing_source, terms, created_by
  )
  values(
    p_id, o.property_id, o.user_id, (v_terms->>'joiningDate')::date,
    (v_terms->>'plannedCheckout')::date, v_terms->>'stayType',
    (v_terms->>'days')::integer, (v_terms->>'baseRent')::numeric,
    (v_terms->>'agreedRent')::numeric, (v_terms->>'deposit')::numeric,
    v_terms->>'pricingSource', v_terms, auth.uid()
  )
  returning id into v_stay;
  insert into public.tenant_bed_assignments(stay_id, property_id, bed_id, created_by)
  values(v_stay, o.property_id, p_bed, auth.uid());
  perform set_config('app.tenant_allocation', v_stay::text, true);
  update public.property_beds set status = 'OCCUPIED' where id = p_bed;
  perform set_config('app.tenant_allocation', '', true);
  update public.tenant_onboardings
  set status = 'APPROVED',
      reviewed_by = auth.uid(),
      reviewed_at = now(),
      updated_at = now(),
      submitted_at = coalesce(submitted_at, now())
  where id = p_id;
  insert into public.tenant_onboarding_events(onboarding_id, actor_id, event, detail)
  values(
    p_id, auth.uid(),
    case when o.source = 'MANUAL' then 'MANUAL_ONBOARDED' else 'REQUEST_APPROVED' end,
    jsonb_build_object('stayId', v_stay)
  );
  insert into public.tenant_onboarding_events(onboarding_id, actor_id, event, detail)
  values(p_id, auth.uid(), 'BED_ALLOCATED', v_terms);
  return jsonb_build_object('status', 'APPROVED', 'stayId', v_stay);
end
$$;
revoke all on function public.tenant_onboarding_allocate_v1(uuid,uuid,jsonb,jsonb)
  from public, anon, authenticated;
grant execute on function public.tenant_onboarding_allocate_v1(uuid,uuid,jsonb,jsonb)
  to authenticated;

create or replace function public.tenant_onboarding_review_v1(
  p_id uuid, p_action text, p_version integer default null, p_reason text default null
)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  o public.tenant_onboardings;
  v_conflict jsonb;
begin
  if not public._tenant_can_read(p_id) then
    raise exception 'Request not found or access denied' using errcode = '42501';
  end if;
  select * into o from public.tenant_onboardings where id = p_id;
  perform 1 from public.properties where id = o.property_id for update;
  select * into o from public.tenant_onboardings where id = p_id for update;
  if p_action = 'ACCEPT' then
    if not public._tenant_actor('TENANT')
      or o.user_id is distinct from auth.uid()
      or o.status <> 'AWAITING_CONFIRMATION'
      or p_version is distinct from o.proposal_version then
      raise exception 'Terms changed or cannot be confirmed';
    end if;
    perform 1 from public.profiles where id = o.user_id for update;
    v_conflict := public._tenant_duplicate_contact_v1(
      o.property_id, o.email, o.mobile, p_id, o.user_id, true
    );
    if v_conflict->>'valid' = 'false' then
      raise exception 'DUPLICATE_CONTACT:%', v_conflict->>'code'
        using errcode = '23505';
    end if;
    update public.tenant_onboardings
    set accepted_version = proposal_version,
        acknowledged_at = now(),
        updated_at = now()
    where id = p_id;
  elsif p_action = 'REJECT' then
    if not public._tenant_actor('OWNER')
      or not exists (
        select 1 from public.properties
        where id = o.property_id and owner_id = auth.uid()
      ) then
      raise exception 'Owner access required' using errcode = '42501';
    end if;
    if o.status = 'REJECTED' then
      return jsonb_build_object('status', 'REJECTED');
    end if;
    if o.status not in ('PENDING', 'AWAITING_CONFIRMATION') then
      raise exception 'Request already reviewed';
    end if;
    update public.tenant_onboardings
    set status = 'REJECTED',
        rejection_reason = nullif(btrim(p_reason), ''),
        reviewed_by = auth.uid(),
        reviewed_at = now(),
        updated_at = now()
    where id = p_id;
  elsif p_action = 'CANCEL' then
    if o.user_id is not distinct from auth.uid()
      and o.status in ('DRAFT', 'PENDING', 'AWAITING_CONFIRMATION') then
      null;
    elsif o.source = 'MANUAL'
      and o.status = 'DRAFT'
      and public._tenant_actor('OWNER')
      and exists (
        select 1 from public.properties
        where id = o.property_id and owner_id = auth.uid()
      ) then
      null;
    else
      raise exception 'Only your pending request can be cancelled';
    end if;
    update public.tenant_onboardings
    set status = 'CANCELLED', updated_at = now()
    where id = p_id;
  else
    raise exception 'Invalid review action';
  end if;
  insert into public.tenant_onboarding_events(onboarding_id, actor_id, event)
  values(p_id, auth.uid(), p_action);
  return jsonb_build_object(
    'status',
    (select status from public.tenant_onboardings where id = p_id)
  );
end
$$;
revoke all on function public.tenant_onboarding_review_v1(uuid,text,integer,text)
  from public, anon, authenticated;
grant execute on function public.tenant_onboarding_review_v1(uuid,text,integer,text)
  to authenticated;

create index if not exists tenant_onboardings_property_email_norm
  on public.tenant_onboardings(property_id, public._tenant_normalize_email_v1(email));
create index if not exists tenant_onboardings_property_mobile_norm
  on public.tenant_onboardings(property_id, public._tenant_normalize_mobile_v1(mobile));
create index if not exists tenant_stays_property_active
  on public.tenant_stays(property_id, status)
  where status = 'ACTIVE';

-- Raise the old internal facilities cap while preserving its full validation path.
do $migration$
declare
  v_definition text;
  v_updated text;
  v_old_amenity_validation text := $old$
    select count(*) into v_count
    from jsonb_array_elements_text(p_patch -> 'amenity_codes') a(code)
    join public.amenities_master am on am.amenity_code = a.code and am.is_active;
    if v_count <> jsonb_array_length(p_patch -> 'amenity_codes') then
      raise exception 'An unsupported facility was selected' using errcode = '22023';
    end if;
$old$;
  v_new_amenity_validation text := $new$
    select count(*) into v_count
    from jsonb_array_elements_text(p_patch -> 'amenity_codes') a(code)
    where a.code in (
      select jsonb_array_elements_text(coalesce(v_snapshot -> 'amenity_codes', '[]'::jsonb))
    )
    or exists (
      select 1 from public.amenities_master am
      where am.amenity_code = a.code and am.is_active
    );
    if v_count <> jsonb_array_length(p_patch -> 'amenity_codes') then
      raise exception 'An unsupported facility was selected' using errcode = '22023';
    end if;
$new$;
begin
  select pg_get_functiondef(
    'public._owner_save_property_module_non_food_v1(uuid,text,uuid,jsonb,timestamptz)'::regprocedure
  ) into v_definition;

  v_definition := replace(v_definition, E'\r\n', E'\n');
  v_old_amenity_validation := replace(v_old_amenity_validation, E'\r\n', E'\n');
  v_new_amenity_validation := replace(v_new_amenity_validation, E'\r\n', E'\n');

  v_updated := replace(
    v_definition,
    'jsonb_array_length(p_patch -> ''amenity_codes'') > 40',
    'jsonb_array_length(p_patch -> ''amenity_codes'') > 79'
  );
  if v_updated = v_definition then
    raise exception 'Expected facilities amenity limit was not found in the internal save function';
  end if;
  v_definition := v_updated;

  v_updated := replace(v_definition, v_old_amenity_validation, v_new_amenity_validation);
  if v_updated = v_definition then
    raise exception 'Expected facilities master validation was not found in the internal save function';
  end if;
  execute v_updated;
end
$migration$;

create or replace function public.owner_save_property_module_v1(
  p_property_id uuid,
  p_module text,
  p_expected_revision_id uuid,
  p_patch jsonb,
  p_expected_revision_updated_at timestamptz
)
returns uuid
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_user_id uuid := auth.uid();
  v_property public.properties;
  v_revision public.property_revisions;
  v_snapshot jsonb;
  v_amenity_count integer;
  v_distinct_amenity_count integer;
  v_timing_count integer;
  v_distinct_timing_count integer;
  v_code text;
  v_setting_code text;
  v_setting jsonb;
  v_setting_key text;
  v_setting_value jsonb;
  v_setting_text text;
  v_allowed boolean;
  v_essential_codes text[] := array[
    'ATTACHED_BATHROOM','COMMON_BATHROOM','HOT_WATER','WESTERN_TOILET',
    'WIFI','POWER_BACKUP','LIFT','DRINKING_WATER','REFRIGERATOR',
    'COMMON_TELEVISION','GYM','COMMON_DINING_HALL','SELF_COOKING_KITCHEN',
    'HOUSEKEEPING','WASHING_MACHINE','LAUNDRY_SERVICE','CLOTHES_DRYING_AREA',
    'TWO_WHEELER_PARKING','FOUR_WHEELER_PARKING','AIR_CONDITIONING','FAN',
    'BED_MATTRESS','CUPBOARD','STUDY_TABLE','BALCONY','CCTV_COMMON',
    'SECURITY_GUARD','FIRE_EXTINGUISHERS','EMERGENCY_EXIT','BIOMETRIC_ENTRY'
  ];
begin
  if p_module <> 'FACILITIES' then
    if p_module = 'FOOD' then
      return public.owner_save_property_food_module_v1(
        p_property_id, p_expected_revision_id, p_patch, p_expected_revision_updated_at
      );
    end if;
    return public._owner_save_property_module_non_food_v1(
      p_property_id, p_module, p_expected_revision_id, p_patch,
      p_expected_revision_updated_at
    );
  end if;

  if v_user_id is null or not exists (
    select 1
    from public.user_roles r
    join public.profiles p on p.id = r.user_id
    where r.user_id = v_user_id
      and r.role = 'OWNER'
      and p.registration_status = 'COMPLETED'
      and p.account_status = 'ACTIVE'
  ) then
    raise exception 'Active Owner account required' using errcode = '42501';
  end if;
  if p_patch is null
    or jsonb_typeof(p_patch) <> 'object'
    or p_patch - array['amenity_codes','amenity_settings','service_timings'] <> '{}'
    or jsonb_typeof(p_patch -> 'amenity_codes') is distinct from 'array'
    or jsonb_typeof(p_patch -> 'amenity_settings') is distinct from 'object'
    or jsonb_typeof(p_patch -> 'service_timings') is distinct from 'array' then
    raise exception 'Facility module patch is invalid' using errcode = '22023';
  end if;

  select * into v_property
  from public.properties p
  where p.id = p_property_id
    and p.owner_id = v_user_id
    and p.deleted_at is null
  for update;
  if not found
    or v_property.approval_status <> 'APPROVED'
    or v_property.pending_revision_id is not null then
    raise exception 'Property updates are unavailable while this property is under review'
      using errcode = '42501';
  end if;
  select * into v_revision
  from public.property_revisions r
  where r.id = coalesce(v_property.draft_revision_id, v_property.approved_revision_id)
    and r.property_id = p_property_id
    and r.status in ('DRAFT', 'APPROVED')
  for update;
  if not found then
    raise exception 'Property revision is unavailable' using errcode = '22023';
  end if;
  if p_expected_revision_updated_at is null
    or coalesce(v_property.draft_revision_id, v_property.approved_revision_id)
      is distinct from p_expected_revision_id
    or v_revision.updated_at is distinct from p_expected_revision_updated_at then
    raise exception 'Property revision conflict; reload the module before saving'
      using errcode = '40001';
  end if;

  v_snapshot := public.property_module_snapshot_compat_v1(p_property_id, v_revision.snapshot);
  v_amenity_count := jsonb_array_length(p_patch -> 'amenity_codes');
  select count(distinct value)
  into v_distinct_amenity_count
  from jsonb_array_elements_text(p_patch -> 'amenity_codes');
  if v_amenity_count > 79 then
    raise exception 'Amenity selection exceeds the supported limit of 79 codes'
      using errcode = '22023';
  end if;
  if v_distinct_amenity_count is distinct from v_amenity_count then
    raise exception 'Amenity selection contains duplicate codes'
      using errcode = '22023';
  end if;

  for v_code in select jsonb_array_elements_text(p_patch -> 'amenity_codes')
  loop
    if not ((v_snapshot -> 'amenity_codes') @> jsonb_build_array(v_code)) then
      if not (v_code = any(v_essential_codes)) or not exists (
        select 1 from public.amenities_master am
        where am.amenity_code = v_code and am.is_active
      ) then
        raise exception 'New facilities must use an active essential amenity'
          using errcode = '22023';
      end if;
    end if;
  end loop;

  if public.property_jsonb_object_length(p_patch -> 'amenity_settings') > 40 then
    raise exception 'Amenity settings exceed the supported limit of 40 entries'
      using errcode = '22023';
  end if;
  for v_setting_code, v_setting in
    select key, value from jsonb_each(p_patch -> 'amenity_settings')
  loop
    if jsonb_typeof(v_setting) <> 'object' then
      raise exception 'Amenity settings must belong to a selected facility and contain valid objects'
        using errcode = '22023';
    end if;
    if public.property_jsonb_object_length(v_setting) > 10
      or not ((p_patch -> 'amenity_codes') @> jsonb_build_array(v_setting_code)) then
      raise exception 'Amenity settings must belong to a selected facility and contain valid objects'
        using errcode = '22023';
    end if;
    for v_setting_key, v_setting_value in
      select key, value from jsonb_each(v_setting)
    loop
      v_allowed := case
        when v_setting_code = 'WIFI'
          and v_setting_key in ('internet_speed', 'charge_mode') then true
        when v_setting_code = 'POWER_BACKUP'
          and v_setting_key = 'scope' then true
        when v_setting_code = 'HOT_WATER'
          and v_setting_key = 'mode' then true
        when v_setting_code = 'WASHING_MACHINE'
          and v_setting_key in ('charge_mode', 'usage_timings') then true
        when v_setting_code = 'LAUNDRY_SERVICE'
          and v_setting_key in ('charge_mode', 'collection_timings', 'delivery_timings') then true
        when v_setting_code in ('ROOM_CLEANING', 'BATHROOM_CLEANING', 'HOUSEKEEPING')
          and v_setting_key = 'frequency' then true
        when v_setting_code = 'PARKING'
          and v_setting_key in ('charge_mode', 'supported_vehicle_types') then true
        when v_setting_code = 'AIR_CONDITIONING'
          and v_setting_key = 'charge_mode' then true
        when v_setting_code in ('GYM', 'SELF_COOKING_KITCHEN')
          and v_setting_key = 'timings' then true
        else false
      end;
      if not v_allowed then
        raise exception 'Amenity setting is not supported' using errcode = '22023';
      end if;
      if v_setting_key = 'supported_vehicle_types' then
        if jsonb_typeof(v_setting_value) <> 'array' then
          raise exception 'Amenity setting is invalid' using errcode = '22023';
        end if;
        if jsonb_array_length(v_setting_value) > 10 then
          raise exception 'Amenity setting is invalid' using errcode = '22023';
        end if;
        if exists (
          select 1 from jsonb_array_elements_text(v_setting_value) as vehicle(value)
          where vehicle.value not in ('TWO_WHEELER','FOUR_WHEELER','BICYCLE','EV')
        ) then
          raise exception 'Amenity setting is invalid' using errcode = '22023';
        end if;
      elsif jsonb_typeof(v_setting_value) <> 'string'
        or char_length(v_setting_value #>> '{}') > 100 then
        raise exception 'Amenity setting is invalid' using errcode = '22023';
      end if;
      if jsonb_typeof(v_setting_value) = 'string' then
        v_setting_text := v_setting_value #>> '{}';
        if v_setting_key = 'scope'
          and v_setting_text not in ('FULL_PROPERTY', 'COMMON_AREAS_ONLY') then
          raise exception 'Amenity setting is invalid' using errcode = '22023';
        elsif v_setting_key = 'mode'
          and v_setting_text not in ('AVAILABLE_24_HOURS', 'FIXED_TIMINGS') then
          raise exception 'Amenity setting is invalid' using errcode = '22023';
        elsif v_setting_key = 'frequency'
          and (
            (v_setting_code = 'HOUSEKEEPING'
              and v_setting_text not in ('DAILY','ALTERNATE_DAYS','WEEKLY'))
            or (v_setting_code in ('ROOM_CLEANING','BATHROOM_CLEANING')
              and v_setting_text not in ('DAILY','ALTERNATE_DAYS','WEEKLY','CUSTOM'))
          ) then
          raise exception 'Amenity setting is invalid' using errcode = '22023';
        elsif v_setting_key = 'charge_mode'
          and not (
            (v_setting_code = 'WIFI' and v_setting_text in ('INCLUDED','CHARGEABLE'))
            or (v_setting_code = 'WASHING_MACHINE' and v_setting_text in ('FREE','CHARGEABLE'))
            or (v_setting_code = 'LAUNDRY_SERVICE' and v_setting_text in ('INCLUDED','SEPARATE'))
            or (v_setting_code = 'PARKING' and v_setting_text in ('FREE','CHARGEABLE'))
            or (v_setting_code = 'AIR_CONDITIONING'
              and v_setting_text in ('INCLUDED','SEPARATE_ELECTRICITY'))
          ) then
          raise exception 'Amenity setting is invalid' using errcode = '22023';
        end if;
      end if;
    end loop;
  end loop;

  v_timing_count := jsonb_array_length(p_patch -> 'service_timings');
  select count(distinct value ->> 'service_code')
  into v_distinct_timing_count
  from jsonb_array_elements(p_patch -> 'service_timings');
  if v_timing_count > 16 then
    raise exception 'Service timing selection exceeds the supported limit of 16 codes'
      using errcode = '22023';
  end if;
  if v_distinct_timing_count is distinct from v_timing_count then
    raise exception 'Service timing selection contains duplicate service codes'
      using errcode = '22023';
  end if;

  return public._owner_save_property_module_non_food_v1(
    p_property_id, p_module, p_expected_revision_id, p_patch,
    p_expected_revision_updated_at
  );
end
$$;

revoke all on function public.owner_save_property_module_v1(uuid,text,uuid,jsonb,timestamptz)
  from public, anon;
grant execute on function public.owner_save_property_module_v1(uuid,text,uuid,jsonb,timestamptz)
  to authenticated;

notify pgrst, 'reload schema';

commit;
