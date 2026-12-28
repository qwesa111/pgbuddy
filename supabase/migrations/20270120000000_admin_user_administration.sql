begin;

create or replace function public.admin_list_accounts_v1(
  p_role text,
  p_limit integer default 10,
  p_offset integer default 0,
  p_search text default null,
  p_account_status text default null,
  p_registration_status text default null,
  p_city text default null,
  p_stay_status text default null,
  p_stay_type text default null,
  p_source text default null,
  p_registered_after timestamptz default null,
  p_registered_before timestamptz default null
)
returns jsonb
language plpgsql
security definer
stable
set search_path = pg_catalog, public, auth
as $$
declare
  v_admin uuid := auth.uid();
  v_result jsonb;
begin
  if v_admin is null
    or coalesce(auth.jwt() ->> 'aal', '') <> 'aal2'
    or not exists (
      select 1
      from public.user_roles r
      join public.profiles p on p.id = r.user_id
      where r.user_id = v_admin
        and r.role = 'SUPER_ADMIN'
        and p.registration_status = 'COMPLETED'
        and p.account_status = 'ACTIVE'
    ) then
    raise exception 'Active AAL2 Super Admin required' using errcode = '42501';
  end if;

  if p_role is null or p_role not in ('OWNER', 'TENANT') then
    raise exception 'Invalid account role' using errcode = '22023';
  end if;
  if p_limit is null or p_limit not between 1 and 100
    or p_offset is null or p_offset < 0
    or (p_search is not null and char_length(p_search) > 160)
    or (p_city is not null and char_length(p_city) > 80)
    or (p_account_status is not null and p_account_status not in ('ACTIVE', 'SUSPENDED', 'DEACTIVATED'))
    or (p_registration_status is not null and p_registration_status not in ('COMPLETED', 'INCOMPLETE'))
    or (p_stay_status is not null and p_stay_status not in ('ACTIVE', 'NOT_CURRENTLY_STAYING'))
    or (p_stay_type is not null and p_stay_type not in ('MONTHLY', 'DAILY'))
    or (p_source is not null and p_source not in ('MANUAL', 'QR'))
    or (p_registered_after is not null and p_registered_before is not null
      and p_registered_before <= p_registered_after) then
    raise exception 'Invalid filter or pagination parameters' using errcode = '22023';
  end if;

  if p_role = 'OWNER' then
    with base as (
      select p.*, u.email, u.email_confirmed_at,
             (u.email_confirmed_at is not null) as email_verified
      from public.profiles p
      join public.user_roles r
        on r.user_id = p.id
       and r.role = 'OWNER'
      join auth.users u on u.id = p.id
      where (p_account_status is null or p.account_status = p_account_status)
        and (p_registration_status is null or p.registration_status = p_registration_status)
        and (p_city is null or p.city = p_city)
        and (p_registered_after is null or p.created_at >= p_registered_after)
        and (p_registered_before is null or p.created_at < p_registered_before)
        and (
          p_search is null
          or p.id::text ilike '%' || left(btrim(p_search), 160) || '%'
          or p.full_name ilike '%' || left(btrim(p_search), 160) || '%'
          or p.mobile_number ilike '%' || left(btrim(p_search), 160) || '%'
          or u.email ilike '%' || left(btrim(p_search), 160) || '%'
          or exists (
            select 1
            from public.properties owned_property
            where owned_property.owner_id = p.id
              and owned_property.deleted_at is null
              and (
                owned_property.property_name ilike '%' || left(btrim(p_search), 160) || '%'
                or owned_property.property_code ilike '%' || left(btrim(p_search), 160) || '%'
              )
          )
        )
    ), enriched as (
      select b.*,
        (select count(*)::integer
         from public.properties pr
         where pr.owner_id = b.id and pr.deleted_at is null) as total_properties,
        (select count(*)::integer
         from public.properties pr
         where pr.owner_id = b.id
           and pr.deleted_at is null
           and pr.approval_status = 'APPROVED') as approved_properties,
        (select count(*)::integer
         from public.properties pr
         where pr.owner_id = b.id
           and pr.deleted_at is null
           and pr.listing_status = 'PUBLISHED'
           and pr.publication_status = 'PUBLISHED') as published_properties,
        (select count(distinct s.user_id)::integer
         from public.properties pr
         join public.tenant_stays s
           on s.property_id = pr.id
          and s.status = 'ACTIVE'
          and s.user_id is not null
         where pr.owner_id = b.id
           and pr.deleted_at is null) as active_tenants,
        (select count(*)::integer
         from public.properties pr
         join public.tenant_stays s
           on s.property_id = pr.id
          and s.status = 'ACTIVE'
         where pr.owner_id = b.id
           and pr.deleted_at is null) as occupied_stays
      from base b
    ), paged as (
      select *
      from enriched
      order by created_at desc, id
      limit p_limit offset p_offset
    ), totals as (
      select count(*)::integer as total_count
      from base
    ), summary as (
      select
        count(*)::integer as total,
        count(*) filter (where p.account_status = 'ACTIVE')::integer as active,
        count(*) filter (where p.account_status = 'SUSPENDED')::integer as suspended,
        count(*) filter (where p.account_status = 'DEACTIVATED')::integer as deactivated,
        count(*) filter (where p.registration_status = 'COMPLETED')::integer as completed,
        count(*) filter (where p.registration_status = 'INCOMPLETE')::integer as incomplete,
        count(*) filter (where p.created_at >= now() - interval '30 days')::integer as new_recent
      from public.profiles p
      join public.user_roles r
        on r.user_id = p.id
       and r.role = 'OWNER'
    ), property_summary as (
      select
        count(*) filter (where pr.approval_status = 'APPROVED')::integer as approved_properties,
        count(*) filter (where pr.approval_status in (
          'PENDING_APPROVAL','UNDER_REVIEW','CORRECTIONS_REQUIRED','RESUBMITTED'
        ))::integer as pending_properties,
        count(*) filter (where pr.listing_status = 'PUBLISHED'
                          and pr.publication_status = 'PUBLISHED')::integer as published_properties
      from public.properties pr
      join public.profiles p on p.id = pr.owner_id
      join public.user_roles r on r.user_id = p.id and r.role = 'OWNER'
      where pr.deleted_at is null
    ), city_rows as (
      select distinct p.city
      from public.profiles p
      join public.user_roles r
        on r.user_id = p.id
       and r.role = 'OWNER'
      where p.city is not null
    )
    select jsonb_build_object(
      'items', coalesce((
        select jsonb_agg(
          jsonb_build_object(
            'id', e.id,
            'fullName', e.full_name,
            'avatarUrl', e.avatar_url,
            'mobileNumber', e.mobile_number,
            'email', e.email,
            'emailVerified', e.email_verified,
            'mobileVerifiedAt', e.mobile_verified_at,
            'gender', e.gender,
            'city', e.city,
            'preferredLanguage', e.preferred_language,
            'registrationStatus', e.registration_status,
            'accountStatus', e.account_status,
            'createdAt', e.created_at,
            'updatedAt', e.updated_at,
            'totalProperties', e.total_properties,
            'approvedProperties', e.approved_properties,
            'publishedProperties', e.published_properties,
            'activeTenants', e.active_tenants,
            'occupiedStays', e.occupied_stays
          ) order by e.created_at desc, e.id
        )
        from paged e
      ), '[]'::jsonb),
      'totalCount', (select total_count from totals),
      'summary', (select jsonb_build_object(
        'total', s.total,
        'active', s.active,
        'suspended', s.suspended,
        'deactivated', s.deactivated,
        'completed', s.completed,
        'incomplete', s.incomplete,
        'newRecent', s.new_recent,
        'approvedProperties', ps.approved_properties,
        'pendingProperties', ps.pending_properties,
        'publishedProperties', ps.published_properties
      ) from summary s cross join property_summary ps),
      'cities', (select coalesce(jsonb_agg(city order by city), '[]'::jsonb)
                 from city_rows)
    )
    into v_result;
  else
    with active_stay_counts as (
      select s.user_id, count(*)::integer as active_stay_count
      from public.tenant_stays s
      join public.properties pr
        on pr.id = s.property_id
       and pr.deleted_at is null
      where s.status = 'ACTIVE'
        and s.user_id is not null
      group by s.user_id
    ), active_assignment_counts as (
      select s.user_id, count(*)::integer as active_assignment_count
      from public.tenant_stays s
      join public.tenant_bed_assignments ba
        on ba.stay_id = s.id
       and ba.property_id = s.property_id
       and ba.ended_at is null
      join public.properties pr
        on pr.id = s.property_id
       and pr.deleted_at is null
      where s.status = 'ACTIVE'
        and s.user_id is not null
      group by s.user_id
    ), base as (
      select p.*, u.email, (u.email_confirmed_at is not null) as email_verified,
             case when active_count.count_active_stays = 1 then s.id else null end as active_stay_id,
             case when active_count.count_active_stays = 1 then s.property_id else null end as active_property_id,
             case when active_count.count_active_stays = 1 then pr.property_name else null end as property_name,
             case when active_count.count_active_stays = 1 then pr.property_code else null end as property_code,
             case when active_count.count_active_stays = 1 then inv.floor_name else null end as floor_name,
             case when active_count.count_active_stays = 1 then inv.floor_number else null end as floor_number,
             case when active_count.count_active_stays = 1 then inv.room_number else null end as room_number,
             case when active_count.count_active_stays = 1 then inv.room_name else null end as room_name,
             case when active_count.count_active_stays = 1 then inv.bed_label else null end as bed_label,
             case when active_count.count_active_stays = 1 then inv.sharing_type else null end as sharing_type,
             case when active_count.count_active_stays = 1 then s.stay_type else null end as stay_type,
             case when active_count.count_active_stays = 1 then s.status else null end as stay_status,
             case when active_count.count_active_stays = 1 then s.joining_date else null end as joining_date,
             case when active_count.count_active_stays = 1 then o.source else null end as source,
             coalesce(active_count.count_active_stays, 0) > 1 as active_stay_conflict,
             coalesce(aac.active_assignment_count, 0) > 1 as active_assignment_conflict
      from public.profiles p
      join public.user_roles r
        on r.user_id = p.id
       and r.role = 'TENANT'
      join auth.users u on u.id = p.id
      cross join lateral (
        select coalesce((select active_stay_count
                         from active_stay_counts counts
                         where counts.user_id = p.id), 0) as count_active_stays
      ) active_count
      left join lateral (
        select s.*
        from public.tenant_stays s
        join public.properties active_property
          on active_property.id = s.property_id
         and active_property.deleted_at is null
        where s.user_id = p.id
          and s.status = 'ACTIVE'
          and active_count.count_active_stays = 1
        order by s.created_at desc
        limit 1
      ) s on true
      left join public.tenant_onboardings o
        on o.id = s.onboarding_id
       and o.property_id = s.property_id
       and o.user_id = p.id
      left join public.properties pr
        on pr.id = s.property_id
       and pr.deleted_at is null
      left join active_assignment_counts aac on aac.user_id = p.id
      left join lateral (
        select fr.name as floor_name,
               fr.floor_number,
               rm.room_number,
               rm.name as room_name,
               pb.label as bed_label,
               sh.name as sharing_type
        from public.tenant_bed_assignments ba
        join public.property_beds pb
          on pb.id = ba.bed_id
         and pb.property_id = s.property_id
         and pb.archived_at is null
        join public.property_rooms rm
          on rm.id = pb.room_id
         and rm.property_id = s.property_id
         and rm.archived_at is null
        join public.property_floors fr
          on fr.id = rm.floor_id
         and fr.property_id = s.property_id
         and fr.archived_at is null
        left join public.property_sharing_types sh
          on sh.id = rm.sharing_type_id
         and sh.property_id = s.property_id
         and sh.archived_at is null
        where ba.stay_id = s.id
          and ba.property_id = s.property_id
          and ba.ended_at is null
          and active_count.count_active_stays = 1
          and coalesce(aac.active_assignment_count, 0) <= 1
        order by ba.started_at desc
        limit 1
      ) inv on true
      where (p_account_status is null or p_account_status = p_account_status)
        and (p_registration_status is null or p.registration_status = p_registration_status)
        and (p_city is null or p.city = p_city)
        and (p_registered_after is null or p.created_at >= p_registered_after)
        and (p_registered_before is null or p.created_at < p_registered_before)
        and (
          p_search is null
          or p.id::text ilike '%' || left(btrim(p_search), 160) || '%'
          or p.full_name ilike '%' || left(btrim(p_search), 160) || '%'
          or p.mobile_number ilike '%' || left(btrim(p_search), 160) || '%'
          or u.email ilike '%' || left(btrim(p_search), 160) || '%'
          or pr.property_name ilike '%' || left(btrim(p_search), 160) || '%'
          or pr.property_code ilike '%' || left(btrim(p_search), 160) || '%'
          or inv.room_number ilike '%' || left(btrim(p_search), 160) || '%'
        )
        and (
          p_stay_status is null
          or (p_stay_status = 'ACTIVE' and active_count.count_active_stays >= 1)
          or (p_stay_status = 'NOT_CURRENTLY_STAYING' and active_count.count_active_stays = 0)
        )
        and (
          p_stay_type is null
          or exists (
            select 1
            from public.tenant_stays filtered_stay
            join public.properties filtered_property
              on filtered_property.id = filtered_stay.property_id
             and filtered_property.deleted_at is null
            where filtered_stay.user_id = p.id
              and filtered_stay.status = 'ACTIVE'
              and filtered_stay.stay_type = p_stay_type
          )
        )
        and (
          p_source is null
          or exists (
            select 1
            from public.tenant_stays filtered_stay
            join public.tenant_onboardings filtered_onboarding
              on filtered_onboarding.id = filtered_stay.onboarding_id
             and filtered_onboarding.property_id = filtered_stay.property_id
            join public.properties filtered_property
              on filtered_property.id = filtered_stay.property_id
             and filtered_property.deleted_at is null
            where filtered_stay.user_id = p.id
              and filtered_stay.status = 'ACTIVE'
              and filtered_onboarding.source = p_source
          )
        )
    ), paged as (
      select *
      from base
      order by created_at desc, id
      limit p_limit offset p_offset
    ), totals as (
      select count(*)::integer as total_count
      from base
    ), summary as (
      select
        count(*)::integer as total,
        count(*) filter (where p.account_status = 'ACTIVE')::integer as active,
        count(*) filter (where p.account_status = 'SUSPENDED')::integer as suspended,
        count(*) filter (where p.account_status = 'DEACTIVATED')::integer as deactivated,
        count(*) filter (where p.registration_status = 'COMPLETED')::integer as completed,
        count(*) filter (where p.registration_status = 'INCOMPLETE')::integer as incomplete,
        count(*) filter (where p.created_at >= now() - interval '30 days')::integer as new_recent,
        (select count(distinct s.user_id)
         from public.tenant_stays s
         join public.profiles registered
           on registered.id = s.user_id
         join public.user_roles registered_role
           on registered_role.user_id = registered.id
          and registered_role.role = 'TENANT'
         join public.properties pr
           on pr.id = s.property_id
          and pr.deleted_at is null
         where s.status = 'ACTIVE')::integer as currently_staying,
        (select count(*)
         from public.profiles registered
         join public.user_roles registered_role
           on registered_role.user_id = registered.id
          and registered_role.role = 'TENANT'
         where not exists (
           select 1
           from public.tenant_stays active_stay
           join public.properties active_property
             on active_property.id = active_stay.property_id
            and active_property.deleted_at is null
           where active_stay.user_id = registered.id
             and active_stay.status = 'ACTIVE'
         ))::integer as not_currently_staying,
        (select count(*)::integer
         from public.tenant_stays s
         join public.tenant_onboardings o
           on o.id = s.onboarding_id
          and o.property_id = s.property_id
         join public.properties pr
           on pr.id = s.property_id
          and pr.deleted_at is null
         where s.status = 'ACTIVE'
           and s.user_id is null
           and o.source = 'MANUAL') as unclaimed_manual_stays
      from public.profiles p
      join public.user_roles r
        on r.user_id = p.id
       and r.role = 'TENANT'
    ), city_rows as (
      select distinct p.city
      from public.profiles p
      join public.user_roles r
        on r.user_id = p.id
       and r.role = 'TENANT'
      where p.city is not null
    )
    select jsonb_build_object(
      'items', coalesce((
        select jsonb_agg(
          jsonb_build_object(
            'id', b.id,
            'fullName', b.full_name,
            'avatarUrl', b.avatar_url,
            'mobileNumber', b.mobile_number,
            'email', b.email,
            'emailVerified', b.email_verified,
            'mobileVerifiedAt', b.mobile_verified_at,
            'gender', b.gender,
            'city', b.city,
            'preferredLanguage', b.preferred_language,
            'registrationStatus', b.registration_status,
            'accountStatus', b.account_status,
            'createdAt', b.created_at,
            'updatedAt', b.updated_at,
            'activeStayId', b.active_stay_id,
            'propertyId', b.active_property_id,
            'propertyName', b.property_name,
            'propertyCode', b.property_code,
            'floorName', b.floor_name,
            'floorNumber', b.floor_number,
            'roomNumber', b.room_number,
            'roomName', b.room_name,
            'bedLabel', b.bed_label,
            'sharingType', b.sharing_type,
            'stayType', b.stay_type,
            'stayStatus', b.stay_status,
            'joiningDate', b.joining_date,
            'activeAssignmentConflict', b.active_assignment_conflict,
            'activeStayConflict', b.active_stay_conflict,
            'source', b.source
          ) order by b.created_at desc, b.id
        )
        from paged b
      ), '[]'::jsonb),
      'totalCount', (select total_count from totals),
      'summary', (select jsonb_build_object(
        'total', s.total,
        'active', s.active,
        'suspended', s.suspended,
        'deactivated', s.deactivated,
        'completed', s.completed,
        'incomplete', s.incomplete,
        'newRecent', s.new_recent,
        'currentlyStaying', s.currently_staying,
        'notCurrentlyStaying', s.not_currently_staying,
        'unclaimedManualStays', s.unclaimed_manual_stays
      ) from summary s),
      'cities', (select coalesce(jsonb_agg(city order by city), '[]'::jsonb)
                 from city_rows)
    )
    into v_result;
  end if;

  return v_result;
end;
$$;

revoke all on function public.admin_list_accounts_v1(text,integer,integer,text,text,text,text,text,text,text,timestamptz,timestamptz) from public, anon;
grant execute on function public.admin_list_accounts_v1(text,integer,integer,text,text,text,text,text,text,text,timestamptz,timestamptz) to authenticated;

create or replace function public.admin_get_owner_details_v1(p_user_id uuid)
returns jsonb
language plpgsql
security definer
stable
set search_path = pg_catalog, public, auth
as $$
declare
  v_admin uuid := auth.uid();
begin
  if p_user_id is null then
    raise exception 'Invalid owner UUID' using errcode = '22023';
  end if;
  if v_admin is null
    or coalesce(auth.jwt() ->> 'aal', '') <> 'aal2'
    or not exists (
      select 1
      from public.user_roles r
      join public.profiles p on p.id = r.user_id
      where r.user_id = v_admin
        and r.role = 'SUPER_ADMIN'
        and p.registration_status = 'COMPLETED'
        and p.account_status = 'ACTIVE'
    ) then
    raise exception 'Active AAL2 Super Admin required' using errcode = '42501';
  end if;

  return (
    select jsonb_build_object(
      'profile', jsonb_build_object(
        'id', p.id,
        'fullName', p.full_name,
        'avatarUrl', p.avatar_url,
        'mobileNumber', p.mobile_number,
        'mobileVerifiedAt', p.mobile_verified_at,
        'email', u.email,
        'emailVerified', u.email_confirmed_at is not null,
        'emailVerifiedAt', u.email_confirmed_at,
        'gender', p.gender,
        'city', p.city,
        'preferredLanguage', p.preferred_language,
        'registrationStatus', p.registration_status,
        'accountStatus', p.account_status,
        'createdAt', p.created_at,
        'updatedAt', p.updated_at
      ),
      'consents', coalesce((
        select jsonb_agg(jsonb_build_object(
          'termsVersion', c.terms_version,
          'privacyVersion', c.privacy_version,
          'acceptedAt', c.accepted_at
        ) order by c.accepted_at desc)
        from public.user_consents c
        where c.user_id = p.id
      ), '[]'::jsonb),
      'referral', coalesce((
        select jsonb_build_object(
          'code', rc.referral_code,
          'isActive', rc.is_active,
          'createdAt', rc.created_at,
          'attributions', (
            select count(*)
            from public.referral_attributions ra
            where ra.referrer_user_id = p.id
          ),
          'referredBy', (
            select referrer.full_name
            from public.referral_attributions ra
            join public.profiles referrer on referrer.id = ra.referrer_user_id
            where ra.referred_user_id = p.id
            limit 1
          )
        )
        from public.user_referral_codes rc
        where rc.user_id = p.id
      ), '{}'::jsonb),
      'properties', coalesce((
        select jsonb_agg(
          jsonb_build_object(
            'id', pr.id,
            'propertyCode', pr.property_code,
            'propertyName', pr.property_name,
            'propertyCategory', pr.property_category,
            'accommodationType', pr.accommodation_type,
            'establishedYear', pr.established_year,
            'managedBy', pr.managed_by,
            'contactPersonName', pr.contact_person_name,
            'primaryMobile', pr.primary_mobile,
            'alternateMobile', pr.alternate_mobile,
            'whatsappContact', pr.whatsapp_contact,
            'description', pr.description,
            'approvalStatus', pr.approval_status,
            'listingStatus', pr.listing_status,
            'publicationStatus', pr.publication_status,
            'submittedAt', pr.submitted_at,
            'approvedAt', pr.approved_at,
            'createdAt', pr.created_at,
            'location', (
              select jsonb_build_object(
                'city', l.city,
                'locality', l.locality,
                'completeAddress', l.complete_address,
                'pinCode', l.pin_code,
                'verificationStatus', l.verification_status
              )
              from public.property_locations l
              where l.property_id = pr.id
            ),
            'inventory', jsonb_build_object(
              'totalFloors', (
                select count(*)
                from public.property_floors f
                where f.property_id = pr.id
                  and f.archived_at is null
              ),
              'totalRooms', (
                select count(*)
                from public.property_rooms rm
                where rm.property_id = pr.id
                  and rm.archived_at is null
              ),
              'totalBeds', (public._inventory_counts(pr.id) -> 'totalBeds'),
              'availableBeds', (public._inventory_counts(pr.id) -> 'availableBeds'),
              'occupiedBeds', (public._inventory_counts(pr.id) -> 'occupiedBeds'),
              'activeStays', (
                select count(*)
                from public.tenant_stays s
                where s.property_id = pr.id
                  and s.status = 'ACTIVE'
              )
            ),
            'photos', coalesce((
              select jsonb_agg(
                jsonb_build_object(
                  'id', ph.id,
                  'isCover', ph.is_cover,
                  'uploadStatus', ph.upload_status,
                  'createdAt', ph.created_at,
                  'verifiedAt', ph.verified_at
                ) order by ph.sort_order, ph.created_at
              )
              from public.property_photos ph
              where ph.property_id = pr.id
                and ph.upload_status in ('VERIFIED', 'PENDING', 'FAILED', 'DELETE_PENDING')
            ), '[]'::jsonb)
          ) order by pr.created_at desc
        )
        from public.properties pr
        where pr.owner_id = p.id
          and pr.deleted_at is null
      ), '[]'::jsonb)
    )
    from public.profiles p
    join public.user_roles r
      on r.user_id = p.id
     and r.role = 'OWNER'
    join auth.users u on u.id = p.id
    where p.id = p_user_id
  );
end;
$$;

revoke all on function public.admin_get_owner_details_v1(uuid) from public, anon;
grant execute on function public.admin_get_owner_details_v1(uuid) to authenticated;

create or replace function public.admin_get_tenant_details_v1(p_user_id uuid)
returns jsonb
language plpgsql
security definer
stable
set search_path = pg_catalog, public, auth
as $$
declare
  v_admin uuid := auth.uid();
begin
  if p_user_id is null then
    raise exception 'Invalid tenant UUID' using errcode = '22023';
  end if;
  if v_admin is null
    or coalesce(auth.jwt() ->> 'aal', '') <> 'aal2'
    or not exists (
      select 1
      from public.user_roles r
      join public.profiles p on p.id = r.user_id
      where r.user_id = v_admin
        and r.role = 'SUPER_ADMIN'
        and p.registration_status = 'COMPLETED'
        and p.account_status = 'ACTIVE'
    ) then
    raise exception 'Active AAL2 Super Admin required' using errcode = '42501';
  end if;

  return (
    select jsonb_build_object(
      'profile', jsonb_build_object(
        'id', p.id,
        'fullName', p.full_name,
        'avatarUrl', p.avatar_url,
        'mobileNumber', p.mobile_number,
        'mobileVerifiedAt', p.mobile_verified_at,
        'email', u.email,
        'emailVerified', u.email_confirmed_at is not null,
        'emailVerifiedAt', u.email_confirmed_at,
        'gender', p.gender,
        'city', p.city,
        'preferredLanguage', p.preferred_language,
        'registrationStatus', p.registration_status,
        'accountStatus', p.account_status,
        'createdAt', p.created_at,
        'updatedAt', p.updated_at
      ),
      'consents', coalesce((
        select jsonb_agg(jsonb_build_object(
          'termsVersion', c.terms_version,
          'privacyVersion', c.privacy_version,
          'acceptedAt', c.accepted_at
        ) order by c.accepted_at desc)
        from public.user_consents c
        where c.user_id = p.id
      ), '[]'::jsonb),
      'referral', coalesce((
        select jsonb_build_object(
          'code', rc.referral_code,
          'isActive', rc.is_active,
          'createdAt', rc.created_at,
          'attributions', (
            select count(*)
            from public.referral_attributions ra
            where ra.referrer_user_id = p.id
          ),
          'referredBy', (
            select referrer.full_name
            from public.referral_attributions ra
            join public.profiles referrer on referrer.id = ra.referrer_user_id
            where ra.referred_user_id = p.id
            limit 1
          )
        )
        from public.user_referral_codes rc
        where rc.user_id = p.id
      ), '{}'::jsonb),
      'onboardings', coalesce((
        select jsonb_agg(
          jsonb_build_object(
            'id', o.id,
            'propertyId', o.property_id,
            'propertyName', pr.property_name,
            'propertyCode', pr.property_code,
            'source', o.source,
            'status', o.status,
            'fullName', o.full_name,
            'email', o.email,
            'mobile', o.mobile,
            'alternateMobile', o.alternate_mobile,
            'joiningDate', o.joining_date,
            'stayType', o.stay_type,
            'days', o.days,
            'acceptedVersion', o.accepted_version,
            'acknowledgedAt', o.acknowledged_at,
            'consentAt', o.consent_at,
            'consentVersion', o.consent_version,
            'submittedAt', o.submitted_at,
            'reviewedAt', o.reviewed_at,
            'rejectionReason', o.rejection_reason
          ) order by o.created_at desc
        )
        from public.tenant_onboardings o
        left join public.properties pr
          on pr.id = o.property_id
         and pr.deleted_at is null
        where o.user_id = p.id
      ), '[]'::jsonb),
      'stays', coalesce((
        select jsonb_agg(
          jsonb_build_object(
            'id', s.id,
            'onboardingId', s.onboarding_id,
            'propertyId', s.property_id,
            'propertyName', pr.property_name,
            'propertyCode', pr.property_code,
            'propertyAddress', l.complete_address,
            'propertyOwnerName', owner_profile.full_name,
            'stayType', s.stay_type,
            'joiningDate', s.joining_date,
            'plannedCheckout', s.planned_checkout,
            'actualCheckoutDate', s.actual_checkout_date,
            'days', s.days,
            'baseRent', s.base_rent,
            'agreedRent', s.agreed_rent,
            'discount', s.discount,
            'securityDeposit', s.security_deposit,
            'pricingSource', s.pricing_source,
            'status', s.status,
            'createdAt', s.created_at,
            'endedAt', s.ended_at,
            'activeStayConflict', (
              select count(*) > 1
              from public.tenant_stays active_stay
              join public.properties active_property
                on active_property.id = active_stay.property_id
               and active_property.deleted_at is null
              where active_stay.user_id = p.id
                and active_stay.status = 'ACTIVE'
            ),
            'activeAssignmentConflict', (
              select count(*) > 1
              from public.tenant_bed_assignments active_assignment
              join public.tenant_stays assigned_stay
                on assigned_stay.id = active_assignment.stay_id
               and assigned_stay.property_id = active_assignment.property_id
              join public.properties active_property
                on active_property.id = assigned_stay.property_id
               and active_property.deleted_at is null
              where assigned_stay.user_id = p.id
                and assigned_stay.status = 'ACTIVE'
                and active_assignment.ended_at is null
            ),
            'accommodation', (
              case
                when s.status = 'ACTIVE'
                  and (
                    select count(*)
                    from public.tenant_stays active_stay
                    join public.properties active_property
                      on active_property.id = active_stay.property_id
                     and active_property.deleted_at is null
                    where active_stay.user_id = p.id
                      and active_stay.status = 'ACTIVE'
                  ) = 1
                  and (
                    select count(*)
                    from public.tenant_bed_assignments active_assignment
                    join public.tenant_stays assigned_stay
                      on assigned_stay.id = active_assignment.stay_id
                     and assigned_stay.property_id = active_assignment.property_id
                    where assigned_stay.id = s.id
                      and assigned_stay.status = 'ACTIVE'
                      and active_assignment.ended_at is null
                  ) = 1
                then (
                  select jsonb_build_object(
                    'floorName', fr.name,
                    'floorNumber', fr.floor_number,
                    'roomNumber', rm.room_number,
                    'roomName', rm.name,
                    'ac', rm.ac,
                    'sharingType', sh.name,
                    'bedLabel', pb.label
                  )
                  from public.tenant_bed_assignments ba
                  join public.property_beds pb
                    on pb.id = ba.bed_id
                   and pb.property_id = s.property_id
                   and pb.archived_at is null
                  join public.property_rooms rm
                    on rm.id = pb.room_id
                   and rm.property_id = s.property_id
                   and rm.archived_at is null
                  join public.property_floors fr
                    on fr.id = rm.floor_id
                   and fr.property_id = s.property_id
                   and fr.archived_at is null
                  left join public.property_sharing_types sh
                    on sh.id = rm.sharing_type_id
                   and sh.property_id = s.property_id
                   and sh.archived_at is null
                  where ba.stay_id = s.id
                    and ba.property_id = s.property_id
                    and ba.ended_at is null
                    and s.status = 'ACTIVE'
                )
                else null
              end
            )
          ) order by s.created_at desc
        )
        from public.tenant_stays s
        left join public.properties pr
          on pr.id = s.property_id
         and pr.deleted_at is null
        left join public.property_locations l on l.property_id = s.property_id
        left join public.profiles owner_profile on owner_profile.id = pr.owner_id
        where s.user_id = p.id
      ), '[]'::jsonb),
      'bedAssignments', coalesce((
        select jsonb_agg(
          jsonb_build_object(
            'id', ba.id,
            'stayId', ba.stay_id,
            'propertyId', ba.property_id,
            'propertyName', pr.property_name,
            'propertyCode', pr.property_code,
            'floorName', fr.name,
            'floorNumber', fr.floor_number,
            'roomNumber', rm.room_number,
            'roomName', rm.name,
            'sharingType', sh.name,
            'bedLabel', pb.label,
            'startedAt', ba.started_at,
            'endedAt', ba.ended_at,
            'status', case
              when ba.ended_at is null and s.status = 'ACTIVE' then 'CURRENT'
              else 'ENDED'
            end
          ) order by ba.started_at desc
        )
        from public.tenant_bed_assignments ba
        join public.tenant_stays s
          on s.id = ba.stay_id
         and s.property_id = ba.property_id
        left join public.properties pr
          on pr.id = ba.property_id
         and pr.deleted_at is null
        left join public.property_beds pb
          on pb.id = ba.bed_id
         and pb.property_id = ba.property_id
        left join public.property_rooms rm
          on rm.id = pb.room_id
         and rm.property_id = ba.property_id
        left join public.property_floors fr
          on fr.id = rm.floor_id
         and fr.property_id = ba.property_id
        left join public.property_sharing_types sh
          on sh.id = rm.sharing_type_id
         and sh.property_id = ba.property_id
        where s.user_id = p.id
      ), '[]'::jsonb),
      'media', coalesce((
        select jsonb_agg(
          jsonb_build_object(
            'id', tm.id,
            'onboardingId', tm.onboarding_id,
            'propertyId', tm.property_id,
            'category', tm.category,
            'documentType', tm.document_type,
            'documentDescription', tm.document_description,
            'captureSource', tm.capture_source,
            'fileName', tm.filename,
            'mime', tm.mime,
            'bytes', tm.bytes,
            'status', tm.status,
            'createdAt', tm.created_at,
            'verifiedAt', tm.verified_at
          ) order by tm.created_at desc
        )
        from public.tenant_media tm
        join public.tenant_onboardings o
          on o.id = tm.onboarding_id
         and o.property_id = tm.property_id
         and o.user_id = p.id
        where tm.status = 'VERIFIED'
          and tm.deleted_at is null
      ), '[]'::jsonb),
      'checkoutRequests', coalesce((
        select jsonb_agg(
          jsonb_build_object(
            'id', cr.id,
            'stayId', cr.stay_id,
            'propertyId', cr.property_id,
            'requestedCheckoutDate', cr.requested_checkout_date,
            'actualCheckoutDate', cr.actual_checkout_date,
            'status', cr.status,
            'checkoutReason', cr.checkout_reason,
            'submittedAt', cr.submitted_at,
            'reviewedAt', cr.reviewed_at,
            'rejectionReason', cr.rejection_reason,
            'ownerRemarks', cr.owner_remarks,
            'adminResolution', cr.admin_resolution,
            'adminResolutionReason', cr.admin_resolution_reason
          ) order by cr.submitted_at desc
        )
        from public.tenant_checkout_requests cr
        where cr.tenant_user_id = p.id
      ), '[]'::jsonb)
    )
    from public.profiles p
    join public.user_roles r
      on r.user_id = p.id
     and r.role = 'TENANT'
    join auth.users u on u.id = p.id
    where p.id = p_user_id
  );
end;
$$;

revoke all on function public.admin_get_tenant_details_v1(uuid) from public, anon;
grant execute on function public.admin_get_tenant_details_v1(uuid) to authenticated;

commit;
