-- M49: secure live management for Super Admin notification campaigns.
-- Local source only; reconcile hosted migration history before any execution.
begin;

alter table public.admin_notification_recipients
  add column if not exists expansion_processed boolean not null default false;

alter table public.admin_notifications
  add column if not exists idempotency_payload jsonb,
  add column if not exists edit_publish_idempotency_key uuid,
  add column if not exists edit_publish_payload jsonb,
  add column if not exists expansion_recovery_only boolean not null default false;

create unique index if not exists admin_notifications_edit_publish_idempotency
  on public.admin_notifications(admin_id,edit_publish_idempotency_key)
  where edit_publish_idempotency_key is not null;

update public.admin_notification_recipients r
set expansion_processed=exists (
      select 1
      from public.app_notifications n
      where n.event_type='ADMIN_ANNOUNCEMENT'
        and n.reference_type='ADMIN_ANNOUNCEMENT'
        and n.reference_id=c.id
        and n.user_id=r.user_id
    ),
    in_app_created=(
      'IN_APP'=any(c.channels)
      and exists (
        select 1
        from public.app_notifications n
        where n.event_type='ADMIN_ANNOUNCEMENT'
          and n.reference_type='ADMIN_ANNOUNCEMENT'
          and n.reference_id=c.id
          and n.user_id=r.user_id
          and n.in_app_visible
      )
    )
from public.admin_notifications c
where c.id=r.campaign_id;

update public.admin_notifications c
set idempotency_payload=jsonb_build_object(
      'title',btrim(c.title),
      'message',btrim(c.message),
      'category',btrim(c.category),
      'audienceMode',c.audience_mode,
      'audienceIds',to_jsonb(array(
        select selected.id
        from unnest(coalesce(c.audience_ids,'{}'::uuid[])) as selected(id)
        order by selected.id
      )),
      'filterValue',nullif(btrim(coalesce(c.filter_value,'')),''),
      'channels',to_jsonb(array(
        select selected.channel
        from unnest(coalesce(c.channels,'{}'::text[])) as selected(channel)
        order by selected.channel
      )),
      'status',coalesce(
        (
          select case audit.event
            when 'CAMPAIGN_DRAFT' then 'DRAFT'
            when 'CAMPAIGN_SCHEDULED' then 'SCHEDULED'
            when 'CAMPAIGN_PUBLISHED' then 'PUBLISHED'
          end
          from public.notification_audit_events audit
          where audit.campaign_id=c.id
            and audit.event in (
              'CAMPAIGN_DRAFT','CAMPAIGN_SCHEDULED','CAMPAIGN_PUBLISHED'
            )
          order by audit.created_at,audit.id
          limit 1
        ),
        case
          when c.scheduled_at is not null then 'SCHEDULED'
          when c.status='DRAFT' then 'DRAFT'
          else 'PUBLISHED'
        end
      ),
      'scheduledAt',c.scheduled_at at time zone 'UTC'
    )
where c.idempotency_key is not null
  and c.idempotency_payload is null
  and not exists (
    select 1
    from public.notification_audit_events audit
    where audit.campaign_id=c.id and audit.event='CAMPAIGN_DUPLICATED'
  );

update public.admin_notifications c
set status='EXPANDING',
    processing_started_at=coalesce(c.processing_started_at,c.published_at,c.created_at),
    processing_lease_until=null,
    expansion_recovery_only=true,
    updated_at=now()
where c.status='PUBLISHED'
  and coalesce(c.processing_started_at,c.published_at,c.created_at)+interval '30 days'>now()
  and exists (
    select 1
    from public.admin_notification_recipients r
    join public.profiles profile on profile.id=r.user_id
    join public.user_roles role on role.user_id=r.user_id
    where r.campaign_id=c.id and not r.expansion_processed
      and profile.account_status='ACTIVE'
      and profile.registration_status='COMPLETED'
      and role.role in ('OWNER','TENANT')
      and public.notification_audience_eligible_v1(
        c.audience_mode,c.audience_ids,c.filter_value,r.user_id
      )
  );

create or replace function public._admin_notification_aal2_v1()
returns boolean
language sql stable security definer
set search_path=pg_catalog,public,auth
as $$
  select auth.uid() is not null
    and coalesce(auth.jwt()->>'aal','')='aal2'
    and public._tenant_actor('SUPER_ADMIN') is true;
$$;
revoke all on function public._admin_notification_aal2_v1()
  from public,anon,authenticated;

create or replace function public._admin_notification_is_promotional_v1(p_category text)
returns boolean
language sql immutable
set search_path=pg_catalog
as $$
  select upper(btrim(coalesce(p_category,''))) in (
    'PROMO','PROMOTION','PROMOTIONAL','PROMOTIONAL UPDATE'
  );
$$;
revoke all on function public._admin_notification_is_promotional_v1(text)
  from public,anon,authenticated;

create or replace function public._admin_notification_payload_valid_v1(
  p_title text,
  p_message text,
  p_category text,
  p_audience_mode text,
  p_audience_ids uuid[],
  p_filter_value text,
  p_channels text[],
  p_status text,
  p_scheduled_at timestamptz
) returns boolean
language plpgsql stable security definer
set search_path=pg_catalog,public,auth
as $$
declare
  v_ids uuid[]:=coalesce(p_audience_ids,'{}');
  v_channels text[]:=coalesce(p_channels,'{}');
  v_mode text:=coalesce(p_audience_mode,'');
  v_filter text:=nullif(btrim(coalesce(p_filter_value,'')),'');
  v_status text:=upper(coalesce(p_status,''));
  v_distinct_count integer;
begin
  if char_length(btrim(coalesce(p_title,''))) not between 3 and 160
     or char_length(btrim(coalesce(p_message,''))) not between 3 and 4000
     or char_length(btrim(coalesce(p_category,''))) not between 2 and 100
     or char_length(coalesce(v_filter,''))>120
     or v_mode not in (
       'ALL_ELIGIBLE_USERS','ALL_OWNERS','ALL_TENANTS','SELECTED_USERS',
       'SELECTED_OWNERS','SELECTED_TENANTS','PROPERTY_OWNERS','PROPERTY_TENANTS',
       'PROPERTY_OWNERS_AND_TENANTS','SELECTED_PROPERTIES','INDIVIDUAL_USER',
       'SPECIFIC_CITY_USERS'
     )
     or cardinality(v_ids)>100
     or cardinality(v_channels)=0
     or cardinality(v_channels)>2
     or exists(select 1 from unnest(v_channels) ch where ch not in ('IN_APP','PUSH')) then
    return false;
  end if;

  select count(distinct selected.id) into v_distinct_count
  from unnest(v_ids) as selected(id);
  if v_distinct_count<>cardinality(v_ids) then
    return false;
  end if;
  select count(distinct selected.channel) into v_distinct_count
  from unnest(v_channels) as selected(channel);
  if v_distinct_count<>cardinality(v_channels) then
    return false;
  end if;

  if v_mode in (
       'SELECTED_USERS','SELECTED_OWNERS','SELECTED_TENANTS',
       'PROPERTY_OWNERS','PROPERTY_TENANTS',
       'PROPERTY_OWNERS_AND_TENANTS','SELECTED_PROPERTIES'
     ) then
    if cardinality(v_ids)=0 then
      return false;
    end if;
  elsif cardinality(v_ids)<>0 then
    return false;
  end if;

  if v_mode in ('PROPERTY_OWNERS','PROPERTY_TENANTS')
     and cardinality(v_ids)<>1 then
    return false;
  end if;
  if v_mode='SPECIFIC_CITY_USERS' and v_filter is null then
    return false;
  end if;
  if v_mode='INDIVIDUAL_USER' then
    if v_filter is null
       or v_filter !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
      return false;
    end if;
    if public.notification_audience_eligible_v1(
         v_mode,'{}',v_filter,v_filter::uuid
       ) is distinct from true then
      return false;
    end if;
  elsif v_mode not in ('SPECIFIC_CITY_USERS') and v_filter is not null then
    return false;
  end if;

  if v_mode in ('SELECTED_USERS','SELECTED_OWNERS','SELECTED_TENANTS')
     and exists (
       select 1
       from unnest(v_ids) selected(id)
       where not exists (
         select 1
         from public.profiles p
         join public.user_roles r on r.user_id=p.id
         where p.id=selected.id
           and p.account_status='ACTIVE'
           and p.registration_status='COMPLETED'
           and (
             (v_mode='SELECTED_USERS' and r.role in ('OWNER','TENANT'))
             or (v_mode='SELECTED_OWNERS' and r.role='OWNER')
             or (v_mode='SELECTED_TENANTS' and r.role='TENANT')
           )
       )
     ) then
    return false;
  end if;

  if v_mode in (
       'PROPERTY_OWNERS','PROPERTY_TENANTS',
       'PROPERTY_OWNERS_AND_TENANTS','SELECTED_PROPERTIES'
     )
     and exists (
       select 1
       from unnest(v_ids) selected(id)
       where not exists (
         select 1 from public.properties p
         where p.id=selected.id and p.deleted_at is null
           and (
             (v_mode in ('PROPERTY_OWNERS','PROPERTY_OWNERS_AND_TENANTS','SELECTED_PROPERTIES')
              and exists (
                select 1 from public.profiles owner
                join public.user_roles role on role.user_id=owner.id
                where owner.id=p.owner_id and role.role='OWNER'
                  and owner.account_status='ACTIVE'
                  and owner.registration_status='COMPLETED'
              ))
             or (v_mode in ('PROPERTY_TENANTS','PROPERTY_OWNERS_AND_TENANTS','SELECTED_PROPERTIES')
                 and exists (
                   select 1
                   from public.tenant_stays stay
                   join public.profiles tenant on tenant.id=stay.user_id
                   join public.user_roles role on role.user_id=tenant.id
                   where stay.property_id=p.id and stay.status='ACTIVE'
                     and role.role='TENANT'
                     and tenant.account_status='ACTIVE'
                     and tenant.registration_status='COMPLETED'
                 ))
           )
       )
     ) then
    return false;
  end if;

  if p_status is null then
    return p_scheduled_at is null;
  end if;
  if v_status='SCHEDULED' then
    return p_scheduled_at is not null
      and p_scheduled_at>now()+interval '1 minute';
  end if;
  return v_status in ('DRAFT','PUBLISHED') and p_scheduled_at is null;
end
$$;
revoke all on function public._admin_notification_payload_valid_v1(text,text,text,text,uuid[],text,text[],text,timestamptz)
  from public,anon,authenticated;
revoke all on function public.admin_notification_publish_v1(text,text,text,text,uuid[],text,text[],text,timestamptz,uuid)
  from public,anon,authenticated;

create or replace function public.admin_notification_publish_v1(
  p_title text,
  p_message text,
  p_category text,
  p_audience_mode text,
  p_audience_ids uuid[] default '{}',
  p_filter_value text default null,
  p_channels text[] default array['IN_APP']::text[],
  p_status text default 'PUBLISHED',
  p_scheduled_at timestamptz default null,
  p_idempotency_key uuid default null
) returns jsonb
language plpgsql security definer
set search_path=pg_catalog,public,auth
as $$
declare
  v_admin uuid:=auth.uid();
  v_campaign public.admin_notifications;
  v_status text:=upper(btrim(coalesce(p_status,'')));
  v_ids uuid[]:=coalesce(p_audience_ids,'{}');
  v_channels text[]:=coalesce(p_channels,'{}');
  v_filter text:=nullif(btrim(coalesce(p_filter_value,'')),'');
  v_request_payload jsonb;
begin
  if not public._admin_notification_aal2_v1() then
    raise exception 'Active AAL2 Super Admin required' using errcode='42501';
  end if;

  v_request_payload:=jsonb_build_object(
    'title',btrim(coalesce(p_title,'')),
    'message',btrim(coalesce(p_message,'')),
    'category',btrim(coalesce(p_category,'')),
    'audienceMode',p_audience_mode,
    'audienceIds',to_jsonb(array(
      select selected.id from unnest(v_ids) as selected(id) order by selected.id
    )),
    'filterValue',v_filter,
    'channels',to_jsonb(array(
      select selected.channel
      from unnest(v_channels) as selected(channel)
      order by selected.channel
    )),
    'status',v_status,
    'scheduledAt',p_scheduled_at at time zone 'UTC'
  );

  if p_idempotency_key is not null then
    select * into v_campaign
    from public.admin_notifications c
    where c.admin_id=v_admin and c.idempotency_key=p_idempotency_key::text;
    if v_campaign.id is not null then
      if exists (
        select 1 from public.notification_audit_events audit
        where audit.campaign_id=v_campaign.id
          and audit.event='CAMPAIGN_DUPLICATED'
      ) then
        raise exception 'Idempotency key was already used for a duplicate operation'
          using errcode='40001';
      end if;
      if v_campaign.idempotency_payload is distinct from v_request_payload then
        raise exception 'Idempotency key reused with different campaign content'
          using errcode='40001';
      end if;
      return jsonb_build_object(
        'id',v_campaign.id,'recipientCount',v_campaign.recipient_count,
        'duplicate',true,'status',v_campaign.status
      );
    end if;
  end if;

  if not public._admin_notification_payload_valid_v1(
       p_title,p_message,p_category,p_audience_mode,v_ids,v_filter,
       v_channels,v_status,p_scheduled_at
     ) then
    raise exception 'Invalid campaign content, audience, channel, or schedule'
      using errcode='22023';
  end if;

  insert into public.admin_notifications(
    admin_id,title,message,category,audience_mode,audience_ids,filter_value,
    channels,status,scheduled_at,published_at,idempotency_key,idempotency_payload
  ) values (
    v_admin,btrim(p_title),btrim(p_message),btrim(p_category),p_audience_mode,
    v_ids,v_filter,v_channels,
    case when v_status='PUBLISHED' then 'EXPANDING' else v_status end,
    p_scheduled_at,null,p_idempotency_key::text,
    case when p_idempotency_key is not null then v_request_payload end
  )
  on conflict(admin_id,idempotency_key)
    where idempotency_key is not null
  do nothing
  returning * into v_campaign;

  if v_campaign.id is null and p_idempotency_key is not null then
    select * into v_campaign
    from public.admin_notifications c
    where c.admin_id=v_admin and c.idempotency_key=p_idempotency_key::text;
    if v_campaign.id is null then
      raise exception 'Idempotent campaign insert could not be resolved'
        using errcode='40001';
    end if;
    if exists (
      select 1 from public.notification_audit_events audit
      where audit.campaign_id=v_campaign.id
        and audit.event='CAMPAIGN_DUPLICATED'
    ) then
      raise exception 'Idempotency key was already used for a duplicate operation'
        using errcode='40001';
    end if;
    if v_campaign.idempotency_payload is distinct from v_request_payload then
      raise exception 'Idempotency key reused with different campaign content'
        using errcode='40001';
    end if;
    return jsonb_build_object(
      'id',v_campaign.id,'recipientCount',v_campaign.recipient_count,
      'duplicate',true,'status',v_campaign.status
    );
  end if;

  insert into public.notification_audit_events(campaign_id,actor_id,event,detail)
  values(v_campaign.id,v_admin,'CAMPAIGN_'||v_status,
         jsonb_build_object('audience',p_audience_mode,'request',v_request_payload));
  return jsonb_build_object(
    'id',v_campaign.id,'recipientCount',0,'duplicate',false,
    'status',v_campaign.status
  );
end
$$;

create or replace function public.admin_notification_live_list_v1(
  p_page integer default 1,
  p_page_size integer default 25,
  p_search text default null,
  p_status text default null,
  p_sort_by text default 'created_at',
  p_sort_dir text default 'desc'
) returns jsonb
language plpgsql security definer
set search_path=pg_catalog,public,auth
as $$
declare
  v_page integer:=greatest(1,coalesce(p_page,1));
  v_size integer:=greatest(1,least(coalesce(p_page_size,25),100));
  v_status text := nullif(nullif(upper(btrim(coalesce(p_status, ''))), ''), 'ALL');
  v_sort text:=lower(coalesce(p_sort_by,'created_at'));
  v_dir text:=lower(coalesce(p_sort_dir,'desc'));
  v_search text:=nullif(btrim(coalesce(p_search,'')),'');
  v_total bigint;
  v_items jsonb;
begin
  if not public._admin_notification_aal2_v1() then
    raise exception 'Active AAL2 Super Admin required' using errcode='42501';
  end if;
  if v_status is not null and v_status not in (
    'DRAFT','SCHEDULED','EXPANDING','PUBLISHED','CANCELLED','WITHDRAWN','FAILED'
  ) then
    raise exception 'Invalid campaign status filter' using errcode='22023';
  end if;
  if v_sort not in ('title','status','recipient_count','published_at','created_at')
     or v_dir not in ('asc','desc')
     or length(v_search)>120 then
    raise exception 'Invalid campaign listing parameters' using errcode='22023';
  end if;

  select count(*) into v_total
  from public.admin_notifications c
  where (v_status is null or c.status=v_status
         or (v_status='CANCELLED' and c.status='WITHDRAWN'))
    and (v_search is null or lower(concat_ws(' ',c.title,c.message,c.category,
                                             c.audience_mode,c.filter_value,c.audience_ids::text))
         like '%'||lower(v_search)||'%');

  select coalesce(jsonb_agg(to_jsonb(page_rows)),'[]'::jsonb) into v_items
  from (
    select
      c.id,c.title,c.message,c.category,c.audience_mode,c.audience_ids,c.filter_value,
      c.channels,c.status,c.scheduled_at,c.published_at,c.created_at,c.updated_at,
      c.recipient_count,c.devices_expanded,c.processing_started_at,c.processing_lease_until,
      coalesce(r.push_queued_recipients,0) as push_queued_recipients,
      coalesce(n.visible_in_app_count,0) as visible_in_app_count,
      coalesce(n.in_app_read_count,0) as in_app_read_count,
      coalesce(q.pending_devices,0) as pending_devices,
      coalesce(q.processing_devices,0) as processing_devices,
      coalesce(q.accepted_devices,0) as accepted_devices,
      coalesce(q.invalid_devices,0) as invalid_devices,
      coalesce(q.failed_devices,0) as failed_devices,
      coalesce(q.suppressed_devices,0) as suppressed_devices,
      coalesce(q.cancelled_devices,0) as cancelled_devices,
      q.last_queue_update
    from public.admin_notifications c
    left join lateral (
      select count(*) filter (where ar.push_enqueued) as push_queued_recipients
      from public.admin_notification_recipients ar
      where ar.campaign_id=c.id
    ) r on true
    left join lateral (
      select
        count(*) filter (where n.in_app_visible) as visible_in_app_count,
        count(*) filter (where n.in_app_visible and n.read_at is not null) as in_app_read_count
      from public.app_notifications n
      where n.event_type='ADMIN_ANNOUNCEMENT'
        and n.reference_id=c.id
    ) n on true
    left join lateral (
      select
        count(*) filter (where q.state='PENDING') as pending_devices,
        count(*) filter (where q.state='PROCESSING') as processing_devices,
        count(*) filter (where q.state='FCM_ACCEPTED') as accepted_devices,
        count(*) filter (where q.state='INVALID_TOKEN') as invalid_devices,
        count(*) filter (where q.state='FAILED') as failed_devices,
        count(*) filter (where q.state='SUPPRESSED') as suppressed_devices,
        count(*) filter (where q.state='CANCELLED') as cancelled_devices,
        max(q.updated_at) as last_queue_update
      from public.notification_push_queue q
      where q.campaign_id=c.id
    ) q on true
    where (v_status is null or c.status=v_status
           or (v_status='CANCELLED' and c.status='WITHDRAWN'))
      and (v_search is null or lower(concat_ws(' ',c.title,c.message,c.category,
                                               c.audience_mode,c.filter_value,c.audience_ids::text))
           like '%'||lower(v_search)||'%')
    order by
      case when v_sort='title' and v_dir='asc' then c.title end asc,
      case when v_sort='title' and v_dir='desc' then c.title end desc,
      case when v_sort='status' and v_dir='asc' then c.status end asc,
      case when v_sort='status' and v_dir='desc' then c.status end desc,
      case when v_sort='recipient_count' and v_dir='asc' then c.recipient_count end asc,
      case when v_sort='recipient_count' and v_dir='desc' then c.recipient_count end desc,
      case when v_sort='published_at' and v_dir='asc' then c.published_at end asc nulls last,
      case when v_sort='published_at' and v_dir='desc' then c.published_at end desc nulls last,
      case when v_sort='created_at' and v_dir='asc' then c.created_at end asc,
      case when v_sort='created_at' and v_dir='desc' then c.created_at end desc,
      c.id desc
    limit v_size offset (v_page-1)*v_size
  ) page_rows;

  return jsonb_build_object(
    'items',v_items,'total',v_total,'page',v_page,'pageSize',v_size
  );
end
$$;

create or replace function public.admin_notification_live_stats_v1()
returns jsonb
language plpgsql security definer
set search_path=pg_catalog,public,auth
as $$
declare v_result jsonb;
begin
  if not public._admin_notification_aal2_v1() then
    raise exception 'Active AAL2 Super Admin required' using errcode='42501';
  end if;
  select jsonb_build_object(
    'totalCampaigns',count(*),
    'publishedCampaigns',count(*) filter (where c.status='PUBLISHED'),
    'expandingCampaigns',count(*) filter (where c.status='EXPANDING'),
    'scheduledCampaigns',count(*) filter (where c.status='SCHEDULED'),
    'draftCampaigns',count(*) filter (where c.status='DRAFT'),
    'cancelledCampaigns',count(*) filter (where c.status in ('CANCELLED','WITHDRAWN')),
    'failedCampaigns',count(*) filter (where c.status='FAILED'),
    'failedPushDevices',(
      select count(*)
      from public.notification_push_queue q
      join public.admin_notifications campaign on campaign.id=q.campaign_id
      where q.state='FAILED'
    ),
    'invalidPushDevices',(
      select count(*)
      from public.notification_push_queue q
      join public.admin_notifications campaign on campaign.id=q.campaign_id
      where q.state='INVALID_TOKEN'
    ),
    'pendingPushDevices',(
      select count(*)
      from public.notification_push_queue q
      join public.admin_notifications campaign on campaign.id=q.campaign_id
      where q.state='PENDING'
    ),
    'processingPushDevices',(
      select count(*)
      from public.notification_push_queue q
      join public.admin_notifications campaign on campaign.id=q.campaign_id
      where q.state='PROCESSING'
    ),
    'inAppReads',(
      select count(*) from public.app_notifications n
      join public.admin_notifications c
        on n.event_type='ADMIN_ANNOUNCEMENT' and n.reference_id=c.id
      where n.in_app_visible and n.read_at is not null
    )
  ) into v_result
  from public.admin_notifications c;
  return v_result;
end
$$;

create or replace function public.admin_notification_audience_search_v1(
  p_kind text,
  p_search text default null,
  p_limit integer default 25
) returns jsonb
language plpgsql security definer
set search_path=pg_catalog,public,auth
as $$
declare
  v_kind text:=upper(btrim(coalesce(p_kind,'')));
  v_search text:=nullif(btrim(coalesce(p_search,'')),'');
  v_limit integer:=greatest(1,least(coalesce(p_limit,25),50));
  v_result jsonb;
begin
  if not public._admin_notification_aal2_v1() then
    raise exception 'Active AAL2 Super Admin required' using errcode='42501';
  end if;
  if v_kind not in ('USERS','PROPERTY_OWNERS','PROPERTY_TENANTS','SELECTED_PROPERTIES')
     or length(v_search)>100 then
    raise exception 'Invalid audience search parameters' using errcode='22023';
  end if;

  if v_kind='USERS' then
    select coalesce(jsonb_agg(to_jsonb(matches)),'[]'::jsonb) into v_result
    from (
      select p.id,p.full_name as name,r.role,p.city
      from public.profiles p
      join public.user_roles r on r.user_id=p.id
      where p.account_status='ACTIVE' and p.registration_status='COMPLETED'
        and r.role in ('OWNER','TENANT')
        and (v_search is null or lower(concat_ws(' ',p.full_name,p.city))
             like '%'||lower(v_search)||'%'
             or p.id::text=lower(v_search))
      order by p.full_name,p.id
      limit v_limit
    ) matches;
  else
    select coalesce(jsonb_agg(to_jsonb(matches)),'[]'::jsonb) into v_result
    from (
      select p.id,p.property_name as name,l.city
      from public.properties p
      left join public.property_locations l on l.property_id=p.id
      where p.deleted_at is null
        and (v_search is null or lower(concat_ws(' ',p.property_name,l.city))
             like '%'||lower(v_search)||'%'
             or p.id::text=lower(v_search))
        and (
          (v_kind in ('PROPERTY_OWNERS','SELECTED_PROPERTIES') and exists (
            select 1 from public.profiles owner
            join public.user_roles role on role.user_id=owner.id
            where owner.id=p.owner_id and role.role='OWNER'
              and owner.account_status='ACTIVE' and owner.registration_status='COMPLETED'
          ))
          or (v_kind in ('PROPERTY_TENANTS','SELECTED_PROPERTIES') and exists (
            select 1 from public.tenant_stays s
            join public.profiles tenant on tenant.id=s.user_id
            join public.user_roles role on role.user_id=tenant.id
            where s.property_id=p.id and s.status='ACTIVE' and role.role='TENANT'
              and tenant.account_status='ACTIVE' and tenant.registration_status='COMPLETED'
          ))
        )
      order by p.property_name,p.id
      limit v_limit
    ) matches;
  end if;
  return v_result;
end
$$;

create or replace function public.admin_notification_live_preview_v1(
  p_title text,
  p_message text,
  p_audience_mode text,
  p_audience_ids uuid[] default '{}',
  p_filter_value text default null,
  p_category text default null,
  p_channels text[] default array['IN_APP','PUSH']::text[]
) returns jsonb
language plpgsql security definer
set search_path=pg_catalog,public,auth
as $$
declare
  v_recipients bigint;
  v_push_recipients bigint:=0;
  v_push_devices bigint:=0;
  v_without_devices bigint:=0;
  v_channels text[]:=coalesce(p_channels,'{}');
begin
  if not public._admin_notification_aal2_v1() then
    raise exception 'Active AAL2 Super Admin required' using errcode='42501';
  end if;
  if not public._admin_notification_payload_valid_v1(
       p_title,p_message,p_category,p_audience_mode,
       p_audience_ids,p_filter_value,v_channels,null,null
     ) then
    raise exception 'Invalid audience preview parameters' using errcode='22023';
  end if;

  with eligible as (
    select distinct p.id as user_id
    from public.profiles p
    where public.notification_audience_eligible_v1(
      p_audience_mode,coalesce(p_audience_ids,'{}'),p_filter_value,p.id
    )
  )
  select count(*) into v_recipients from eligible;

  if 'PUSH'=any(v_channels) then
    with eligible as (
      select distinct p.id as user_id
      from public.profiles p
      where public.notification_audience_eligible_v1(
        p_audience_mode,coalesce(p_audience_ids,'{}'),p_filter_value,p.id
      )
    ),
    devices as (
      select e.user_id,d.id as device_id
      from eligible e
      join public.profiles p on p.id=e.user_id
      join public.notification_preferences pref on pref.user_id=e.user_id
      join public.notification_device_tokens d on d.user_id=e.user_id
      where p.account_status='ACTIVE' and p.registration_status='COMPLETED'
        and pref.push_enabled and pref.announcements_enabled
        and (not public._admin_notification_is_promotional_v1(p_category)
             or pref.promotional_enabled)
        and d.is_active and d.permission_status='GRANTED'
    )
    select count(distinct user_id),count(*) into v_push_recipients,v_push_devices
    from devices;
    v_without_devices:=greatest(0,v_recipients-v_push_recipients);
  end if;

  return jsonb_build_object(
    'eligibleRecipients',v_recipients,
    'eligiblePushRecipients',v_push_recipients,
    'eligiblePushDevices',v_push_devices,
    'recipientsWithoutEligiblePushDevice',v_without_devices,
    'pushSelected',('PUSH'=any(v_channels)),
    'previewIsEstimate',true
  );
end
$$;

create or replace function public.admin_notification_live_detail_v1(p_campaign_id uuid)
returns jsonb
language plpgsql security definer
set search_path=pg_catalog,public,auth
as $$
declare
  v_campaign public.admin_notifications;
  v_result jsonb;
begin
  if not public._admin_notification_aal2_v1() then
    raise exception 'Active AAL2 Super Admin required' using errcode='42501';
  end if;
  select * into v_campaign from public.admin_notifications c where c.id=p_campaign_id;
  if v_campaign.id is null then
    raise exception 'Campaign not found' using errcode='P0002';
  end if;

  select jsonb_build_object(
    'id',v_campaign.id,
    'title',v_campaign.title,
    'message',v_campaign.message,
    'category',v_campaign.category,
    'audienceMode',v_campaign.audience_mode,
    'audienceIds',v_campaign.audience_ids,
    'filterValue',v_campaign.filter_value,
    'channels',v_campaign.channels,
    'status',v_campaign.status,
    'scheduledAt',v_campaign.scheduled_at,
    'publishedAt',v_campaign.published_at,
    'createdAt',v_campaign.created_at,
    'updatedAt',v_campaign.updated_at,
    'recipientCount',v_campaign.recipient_count,
    'visibleInAppNotifications',(
      select count(*) from public.app_notifications n
      where n.event_type='ADMIN_ANNOUNCEMENT' and n.reference_id=v_campaign.id
        and n.in_app_visible
    ),
    'inAppReads',(
      select count(*) from public.app_notifications n
      where n.event_type='ADMIN_ANNOUNCEMENT' and n.reference_id=v_campaign.id
        and n.in_app_visible and n.read_at is not null
    ),
    'inAppUnread',(
      select count(*) from public.app_notifications n
      where n.event_type='ADMIN_ANNOUNCEMENT' and n.reference_id=v_campaign.id
        and n.in_app_visible and n.read_at is null
    ),
    'pushQueuedRecipients',(
      select count(*) from public.admin_notification_recipients r
      where r.campaign_id=v_campaign.id and r.push_enqueued
    ),
    'deviceQueueRows',(
      select count(*) from public.notification_push_queue q where q.campaign_id=v_campaign.id
    ),
    'pendingDevices',(
      select count(*) from public.notification_push_queue q
      where q.campaign_id=v_campaign.id and q.state='PENDING'
    ),
    'processingDevices',(
      select count(*) from public.notification_push_queue q
      where q.campaign_id=v_campaign.id and q.state='PROCESSING'
    ),
    'fcmAccepted',(
      select count(*) from public.notification_push_queue q
      where q.campaign_id=v_campaign.id and q.state='FCM_ACCEPTED'
    ),
    'invalidTokens',(
      select count(*) from public.notification_push_queue q
      where q.campaign_id=v_campaign.id and q.state='INVALID_TOKEN'
    ),
    'failedDevices',(
      select count(*) from public.notification_push_queue q
      where q.campaign_id=v_campaign.id and q.state='FAILED'
    ),
    'suppressedDevices',(
      select count(*) from public.notification_push_queue q
      where q.campaign_id=v_campaign.id and q.state='SUPPRESSED'
    ),
    'cancelledDevices',(
      select count(*) from public.notification_push_queue q
      where q.campaign_id=v_campaign.id and q.state='CANCELLED'
    ),
    'handsetReceipt','UNCONFIRMED'
  ) into v_result;
  return v_result;
end
$$;

create or replace function public.admin_notification_draft_update_v1(
  p_campaign_id uuid,
  p_expected_updated_at timestamptz,
  p_title text,
  p_message text,
  p_category text,
  p_audience_mode text,
  p_audience_ids uuid[],
  p_filter_value text,
  p_channels text[],
  p_status text,
  p_scheduled_at timestamptz,
  p_idempotency_key uuid default null
) returns jsonb
language plpgsql security definer
set search_path=pg_catalog,public,auth
as $$
declare
  v_campaign public.admin_notifications;
  v_ids uuid[]:=coalesce(p_audience_ids,'{}');
  v_channels text[]:=coalesce(p_channels,'{}');
  v_status text:=upper(coalesce(p_status,''));
  v_filter text:=nullif(btrim(coalesce(p_filter_value,'')),'');
  v_publish_payload jsonb;
begin
  if not public._admin_notification_aal2_v1() then
    raise exception 'Active AAL2 Super Admin required' using errcode='42501';
  end if;
  if p_expected_updated_at is null
     or not public._admin_notification_payload_valid_v1(
       p_title,p_message,p_category,p_audience_mode,v_ids,v_filter,
       v_channels,v_status,p_scheduled_at
     ) then
    raise exception 'Invalid campaign payload or missing expected version'
      using errcode='22023';
  end if;
  if v_status='PUBLISHED' and p_idempotency_key is null then
    raise exception 'An idempotency key is required to publish an edited campaign'
      using errcode='22023';
  end if;
  if v_status<>'PUBLISHED' and p_idempotency_key is not null then
    raise exception 'Idempotency key is only valid for an atomic publish'
      using errcode='22023';
  end if;

  select * into v_campaign
  from public.admin_notifications c
  where c.id=p_campaign_id
  for update;
  if v_campaign.id is null then
    raise exception 'Campaign not found' using errcode='P0002';
  end if;
  v_publish_payload:=jsonb_build_object(
    'campaignId',v_campaign.id,
    'expectedUpdatedAt',p_expected_updated_at,
    'title',btrim(p_title),
    'message',btrim(p_message),
    'category',btrim(p_category),
    'audienceMode',p_audience_mode,
    'audienceIds',to_jsonb(v_ids),
    'filterValue',v_filter,
    'channels',to_jsonb(v_channels),
    'status',v_status,
    'scheduledAt',p_scheduled_at
  );
  if v_status='PUBLISHED'
     and v_campaign.edit_publish_idempotency_key=p_idempotency_key then
    if v_campaign.edit_publish_payload is distinct from v_publish_payload then
      raise exception 'Idempotency key reused with different campaign content'
        using errcode='40001';
    end if;
    if v_campaign.status in ('EXPANDING','PUBLISHED') then
      return jsonb_build_object(
        'id',v_campaign.id,'status',v_campaign.status,
        'updatedAt',v_campaign.updated_at,'duplicate',true
      );
    end if;
  end if;
  if v_campaign.status not in ('DRAFT','SCHEDULED')
     or v_campaign.processing_started_at is not null
     or v_campaign.recipient_count<>0
     or exists(select 1 from public.admin_notification_recipients r
               where r.campaign_id=p_campaign_id) then
    raise exception 'Only unexpanded drafts and scheduled campaigns can be edited'
      using errcode='55000';
  end if;
  if v_campaign.updated_at is distinct from p_expected_updated_at then
    raise exception 'Campaign was changed by another administrator; reload before saving'
      using errcode='40001';
  end if;
  if v_status='PUBLISHED' and exists (
    select 1
    from public.admin_notifications other_campaign
    where other_campaign.admin_id=v_campaign.admin_id
      and other_campaign.edit_publish_idempotency_key=p_idempotency_key
      and other_campaign.id<>v_campaign.id
  ) then
    raise exception 'Idempotency key already belongs to another campaign'
      using errcode='40001';
  end if;

  update public.admin_notifications
  set title=btrim(p_title),
      message=btrim(p_message),
      category=btrim(p_category),
      audience_mode=p_audience_mode,
      audience_ids=v_ids,
      filter_value=v_filter,
      channels=v_channels,
      status=case when v_status='PUBLISHED' then 'EXPANDING' else v_status end,
      scheduled_at=case when v_status='SCHEDULED' then p_scheduled_at else null end,
      processing_started_at=case when v_status='PUBLISHED' then clock_timestamp() else null end,
      processing_lease_until=case
        when v_status='PUBLISHED' then clock_timestamp()+interval '2 minutes' else null end,
      expansion_recovery_only=false,
      processing_error=null,
      progress_cursor=null,
      published_at=null,
      edit_publish_idempotency_key=case
        when v_status='PUBLISHED' then p_idempotency_key else edit_publish_idempotency_key end,
      edit_publish_payload=case
        when v_status='PUBLISHED' then v_publish_payload else edit_publish_payload end,
      updated_at=clock_timestamp()
  where id=p_campaign_id
  returning * into v_campaign;

  insert into public.notification_audit_events(campaign_id,actor_id,event,detail)
  values(
    p_campaign_id,auth.uid(),
    case when v_status='PUBLISHED' then 'CAMPAIGN_EDITED_AND_PUBLISHED' else 'CAMPAIGN_EDITED' end,
    jsonb_build_object(
      'status',v_status,'channels',v_channels,
      'scheduledAt',v_campaign.scheduled_at,
      'idempotencyKey',case when v_status='PUBLISHED' then p_idempotency_key end
    )
  );
  return jsonb_build_object(
    'id',v_campaign.id,'status',v_campaign.status,
    'updatedAt',v_campaign.updated_at,'duplicate',false
  );
end
$$;

create or replace function public.admin_notification_duplicate_v1(
  p_campaign_id uuid,
  p_idempotency_key uuid
) returns jsonb
language plpgsql security definer
set search_path=pg_catalog,public,auth
as $$
declare
  v_source public.admin_notifications;
  v_existing public.admin_notifications;
  v_copy public.admin_notifications;
  v_title text;
begin
  if not public._admin_notification_aal2_v1() then
    raise exception 'Active AAL2 Super Admin required' using errcode='42501';
  end if;
  if p_idempotency_key is null then
    raise exception 'Idempotency key required' using errcode='22023';
  end if;
  select * into v_source
  from public.admin_notifications c
  where c.id=p_campaign_id;
  if v_source.id is null then
    raise exception 'Campaign not found' using errcode='P0002';
  end if;

  select * into v_existing
  from public.admin_notifications c
  where c.admin_id=auth.uid() and c.idempotency_key=p_idempotency_key::text;
  if v_existing.id is not null then
    if not exists (
      select 1 from public.notification_audit_events audit
      where audit.campaign_id=v_existing.id
        and audit.event='CAMPAIGN_DUPLICATED'
        and audit.detail->>'sourceCampaignId'=p_campaign_id::text
    ) then
      raise exception 'Idempotency key already belongs to a different campaign operation'
        using errcode='40001';
    end if;
    return jsonb_build_object(
      'id',v_existing.id,'status',v_existing.status,'duplicate',true
    );
  end if;

  v_title:=left(v_source.title||' (Copy)',160);
  if not public._admin_notification_payload_valid_v1(
       v_title,v_source.message,v_source.category,v_source.audience_mode,
       v_source.audience_ids,v_source.filter_value,v_source.channels,'DRAFT',null
     ) then
    raise exception 'Source campaign no longer has a valid audience or channel configuration'
      using errcode='22023';
  end if;

  insert into public.admin_notifications(
    admin_id,title,message,category,audience_mode,audience_ids,filter_value,
    channels,status,idempotency_key
  ) values (
    auth.uid(),v_title,v_source.message,v_source.category,
    v_source.audience_mode,v_source.audience_ids,v_source.filter_value,
    v_source.channels,'DRAFT',p_idempotency_key::text
  )
  on conflict(admin_id,idempotency_key)
    where idempotency_key is not null
  do nothing
  returning * into v_copy;

  if v_copy.id is null then
    select * into v_existing
    from public.admin_notifications c
    where c.admin_id=auth.uid() and c.idempotency_key=p_idempotency_key::text;
    if v_existing.id is null or not exists (
      select 1 from public.notification_audit_events audit
      where audit.campaign_id=v_existing.id
        and audit.event='CAMPAIGN_DUPLICATED'
        and audit.detail->>'sourceCampaignId'=p_campaign_id::text
    ) then
      raise exception 'Idempotency key already belongs to a different campaign operation'
        using errcode='40001';
    end if;
    return jsonb_build_object(
      'id',v_existing.id,'status',v_existing.status,'duplicate',true
    );
  end if;

  insert into public.notification_audit_events(campaign_id,actor_id,event,detail)
  values(v_copy.id,auth.uid(),'CAMPAIGN_DUPLICATED',
         jsonb_build_object('sourceCampaignId',v_source.id));
  return jsonb_build_object('id',v_copy.id,'status',v_copy.status,'duplicate',false);
end
$$;

create or replace function public.admin_notification_cancel_v2(p_campaign_id uuid)
returns jsonb
language plpgsql security definer
set search_path=pg_catalog,public,auth
as $$
declare
  v_campaign public.admin_notifications;
  v_cancelled_devices integer;
begin
  if not public._admin_notification_aal2_v1() then
    raise exception 'Active AAL2 Super Admin required' using errcode='42501';
  end if;
  select * into v_campaign
  from public.admin_notifications c
  where c.id=p_campaign_id
  for update;
  if v_campaign.id is null then
    raise exception 'Campaign not found' using errcode='P0002';
  end if;
  if v_campaign.status in ('CANCELLED','WITHDRAWN') then
    return jsonb_build_object('id',p_campaign_id,'status',v_campaign.status,'duplicate',true);
  end if;
  update public.admin_notifications
  set status='CANCELLED',updated_at=now()
  where id=p_campaign_id;
  update public.notification_push_queue
  set state='CANCELLED',claim_token=null,claim_until=null,updated_at=now()
  where campaign_id=p_campaign_id and state in ('PENDING','PROCESSING');
  get diagnostics v_cancelled_devices=row_count;
  insert into public.notification_audit_events(campaign_id,actor_id,event,detail)
  values(p_campaign_id,auth.uid(),'CAMPAIGN_CANCELLED',
         jsonb_build_object('queueRowsCancelled',v_cancelled_devices,
                            'acceptedMessagesRecallable',false));
  return jsonb_build_object('id',p_campaign_id,'status','CANCELLED',
                            'cancelledDevices',v_cancelled_devices);
end
$$;

create or replace function public.admin_notification_export_v1(
  p_search text default null,
  p_status text default null,
  p_limit integer default 5000
) returns jsonb
language plpgsql security definer
set search_path=pg_catalog,public,auth
as $$
declare
  v_search text:=nullif(btrim(coalesce(p_search,'')),'');
  v_status text := nullif(nullif(upper(btrim(coalesce(p_status, ''))), ''), 'ALL');
  v_limit integer:=greatest(1,least(coalesce(p_limit,5000),5000));
  v_total bigint;
  v_rows jsonb;
begin
  if not public._admin_notification_aal2_v1() then
    raise exception 'Active AAL2 Super Admin required' using errcode='42501';
  end if;
  if (v_status is not null and v_status not in (
       'DRAFT','SCHEDULED','EXPANDING','PUBLISHED','CANCELLED','WITHDRAWN','FAILED'
     )) or length(v_search)>120 then
    raise exception 'Invalid export filters' using errcode='22023';
  end if;
  select count(*) into v_total
  from public.admin_notifications c
  where (v_status is null or c.status=v_status
         or (v_status='CANCELLED' and c.status='WITHDRAWN'))
    and (v_search is null or lower(concat_ws(' ',c.title,c.message,c.category,
                                             c.audience_mode,c.filter_value,c.audience_ids::text))
         like '%'||lower(v_search)||'%');
  if v_total>v_limit then
    return jsonb_build_object('rows','[]'::jsonb,'total',v_total,'truncated',true,
                              'maximumRows',v_limit);
  end if;
  select coalesce(jsonb_agg(to_jsonb(rows)),'[]'::jsonb) into v_rows
  from (
    select c.id,c.title,c.category,c.audience_mode,c.audience_ids,c.filter_value,
           c.channels,c.status,c.recipient_count,c.devices_expanded,
           c.created_at,c.scheduled_at,c.published_at
    from public.admin_notifications c
    where (v_status is null or c.status=v_status
           or (v_status='CANCELLED' and c.status='WITHDRAWN'))
      and (v_search is null or lower(concat_ws(' ',c.title,c.message,c.category,
                                               c.audience_mode,c.filter_value,c.audience_ids::text))
           like '%'||lower(v_search)||'%')
    order by c.created_at desc,c.id
    limit v_limit
  ) rows;
  return jsonb_build_object('rows',v_rows,'total',v_total,'truncated',false);
end
$$;

create or replace function public.notification_campaign_expand_v1(p_batch_size integer default 100)
returns jsonb
language plpgsql security definer
set search_path=pg_catalog,public
as $$
declare
  v_campaign public.admin_notifications;
  v_count integer:=0;
  v_done boolean:=false;
begin
  if auth.role() is distinct from 'service_role' then
    raise exception 'Service role required' using errcode='42501';
  end if;

  update public.admin_notifications
  set status='EXPANDING',
      processing_started_at=coalesce(processing_started_at,now()),
      processing_lease_until=now()+interval '2 minutes',
      updated_at=now()
  where id in (
    select c.id from public.admin_notifications c
    where c.status='EXPANDING'
      and (c.processing_lease_until is null or c.processing_lease_until<now())
    order by c.updated_at,c.id
    limit 1
  );

  select c.* into v_campaign
  from public.admin_notifications c
  where (
    (c.status='SCHEDULED' and c.scheduled_at<=now())
    or c.status='EXPANDING'
  )
    and c.status<>'CANCELLED'
  order by c.scheduled_at nulls last,c.created_at,c.id
  limit 1
  for update skip locked;

  if v_campaign.id is null then
    return jsonb_build_object('expanded',0,'complete',true);
  end if;

  if v_campaign.status='SCHEDULED' then
    update public.admin_notifications
    set status='EXPANDING',processing_started_at=now(),
        processing_lease_until=now()+interval '2 minutes',updated_at=now()
    where id=v_campaign.id;
  end if;

  if not v_campaign.expansion_recovery_only then
    insert into public.admin_notification_recipients(campaign_id,user_id)
    select v_campaign.id,p.id
    from public.profiles p
    join public.user_roles r on r.user_id=p.id
    where p.account_status='ACTIVE' and p.registration_status='COMPLETED'
      and r.role in ('OWNER','TENANT')
      and (v_campaign.progress_cursor is null or p.id>v_campaign.progress_cursor)
      and public.notification_audience_eligible_v1(
        v_campaign.audience_mode,v_campaign.audience_ids,v_campaign.filter_value,p.id
      )
    group by p.id
    order by p.id
    limit greatest(1,least(coalesce(p_batch_size,100),500))
    on conflict(campaign_id,user_id) do nothing;
    get diagnostics v_count=row_count;
  end if;

  select r.user_id into v_campaign.progress_cursor
  from public.admin_notification_recipients r
  where r.campaign_id=v_campaign.id
  order by r.user_id desc
  limit 1;

  update public.admin_notifications c
  set progress_cursor=v_campaign.progress_cursor,
      recipient_count=(
        select count(*) from public.admin_notification_recipients r
        where r.campaign_id=c.id
      ),
      processing_lease_until=now()+interval '2 minutes',
      updated_at=now()
  where c.id=v_campaign.id;

  if exists (
    select 1
    from public.admin_notification_recipients r
    where r.campaign_id=v_campaign.id and not r.expansion_processed
  ) then
    insert into public.app_notifications(
      user_id,target_role,title,body,route,category,priority,event_type,
      reference_type,reference_id,expires_at,in_app_visible
    )
    select r.user_id,
      case role.role when 'OWNER' then 'PG_OWNER' when 'TENANT' then 'TENANT' else 'ALL' end,
      v_campaign.title,left(v_campaign.message,1000),
      case role.role
        when 'TENANT' then '/tenant/notifications'
        when 'OWNER' then '/owner/dashboard'
        else '/admin/notifications'
      end,
      'ANNOUNCEMENT','NORMAL','ADMIN_ANNOUNCEMENT',
      'ADMIN_ANNOUNCEMENT',v_campaign.id,
      case
        when v_campaign.expansion_recovery_only
          then coalesce(v_campaign.processing_started_at,v_campaign.published_at,v_campaign.created_at)
               +interval '30 days'
        else now()+interval '30 days'
      end,
      'IN_APP'=any(v_campaign.channels)
    from public.admin_notification_recipients r
    join public.user_roles role on role.user_id=r.user_id
    join public.profiles profile on profile.id=r.user_id
    where r.campaign_id=v_campaign.id
      and not r.expansion_processed
      and profile.account_status='ACTIVE'
      and profile.registration_status='COMPLETED'
      and role.role in ('OWNER','TENANT')
      and public.notification_audience_eligible_v1(
        v_campaign.audience_mode,v_campaign.audience_ids,
        v_campaign.filter_value,r.user_id
      )
      and (
        not v_campaign.expansion_recovery_only
        or coalesce(v_campaign.processing_started_at,v_campaign.published_at,v_campaign.created_at)
             +interval '30 days'>now()
      )
      and r.user_id>'00000000-0000-0000-0000-000000000000'
    on conflict(user_id,target_role,title,reference_type,reference_id)
      where reference_type is not null and reference_id is not null
    do nothing;

    update public.admin_notification_recipients r
    set expansion_processed=exists(
          select 1 from public.app_notifications n
          where n.event_type='ADMIN_ANNOUNCEMENT'
            and n.reference_type='ADMIN_ANNOUNCEMENT'
            and n.reference_id=v_campaign.id
            and n.user_id=r.user_id
        ) or public.notification_audience_eligible_v1(
          v_campaign.audience_mode,v_campaign.audience_ids,
          v_campaign.filter_value,r.user_id
        ) is distinct from true
          or (
            v_campaign.expansion_recovery_only
            and coalesce(v_campaign.processing_started_at,v_campaign.published_at,v_campaign.created_at)
                  +interval '30 days'<=now()
          ),
        in_app_created=(
          'IN_APP'=any(v_campaign.channels)
          and exists(
            select 1 from public.app_notifications n
            where n.event_type='ADMIN_ANNOUNCEMENT'
              and n.reference_type='ADMIN_ANNOUNCEMENT'
              and n.reference_id=v_campaign.id
              and n.user_id=r.user_id
              and n.in_app_visible
          )
        )
    where r.campaign_id=v_campaign.id and not r.expansion_processed;
  end if;

  select
    (
      v_campaign.expansion_recovery_only
      or not exists (
        select 1
        from public.profiles p
        join public.user_roles r on r.user_id=p.id
        where p.account_status='ACTIVE' and p.registration_status='COMPLETED'
          and r.role in ('OWNER','TENANT')
          and p.id>coalesce(v_campaign.progress_cursor,'00000000-0000-0000-0000-000000000000')
          and public.notification_audience_eligible_v1(
            v_campaign.audience_mode,v_campaign.audience_ids,v_campaign.filter_value,p.id
          )
        )
    )
    and not exists (
      select 1 from public.admin_notification_recipients r
      where r.campaign_id=v_campaign.id and not r.expansion_processed
    )
  into v_done;

  if v_done then
    update public.admin_notifications
    set status='PUBLISHED',published_at=coalesce(published_at,now()),
        expansion_recovery_only=false,
        processing_lease_until=null,updated_at=now()
    where id=v_campaign.id;
  end if;
  return jsonb_build_object(
    'campaignId',v_campaign.id,'expanded',v_count,'complete',v_done
  );
end
$$;

create or replace function public._app_notification_enqueue_push_trigger_v1()
returns trigger
language plpgsql security definer
set search_path=pg_catalog,public
as $$
begin
  insert into public.notification_push_queue(
    app_notification_id,campaign_id,recipient_id,user_id,device_token_id,
    token_generation,channel_id,priority,logical_notification_id,expires_at
  )
  select new.id,
    case when coalesce(new.event_type,'')='ADMIN_ANNOUNCEMENT' then new.reference_id end,
    new.user_id,new.user_id,d.id,d.token_generation,
    case when coalesce(new.category,'') in
      ('ANNOUNCEMENT','STARTUP_EVENTS','STARTUP_EVENT','EVENT')
      then 'pgbuddy_announcements_v1' else 'pgbuddy_transactional_v1' end,
    case new.priority when 'URGENT' then 90 when 'HIGH' then 75 else 50 end,
    new.id,new.expires_at
  from public.notification_device_tokens d
  join public.notification_preferences pref on pref.user_id=d.user_id
  join public.profiles profile on profile.id=d.user_id
  where d.user_id=new.user_id and d.is_active
    and d.permission_status='GRANTED'
    and profile.account_status='ACTIVE'
    and profile.registration_status='COMPLETED'
    and pref.push_enabled
    and case
      when coalesce(new.event_type,'') in ('ADMIN_ANNOUNCEMENT','OWNER_NOTICE')
        or coalesce(new.category,'') in
          ('ANNOUNCEMENT','STARTUP_EVENTS','STARTUP_EVENT','EVENT')
      then pref.announcements_enabled
      else pref.transactional_enabled
    end
    and not (coalesce(new.category,'')='RENT_REMINDER' and not pref.rent_reminders_enabled)
    and not (coalesce(new.category,'') in
      ('STARTUP_EVENTS','STARTUP_EVENT','EVENT') and not pref.startup_events_enabled)
    and not (
      coalesce(new.category,'') in
        ('ANNOUNCEMENT','STARTUP_EVENTS','STARTUP_EVENT','EVENT')
      and not pref.announcements_enabled
    )
    and not (
      coalesce(new.event_type,'')='ADMIN_PROMO' and not pref.promotional_enabled
    )
    and not (
      coalesce(new.event_type,'')='ADMIN_ANNOUNCEMENT'
      and exists(
        select 1 from public.admin_notifications c
        where c.id=new.reference_id
          and public._admin_notification_is_promotional_v1(c.category)
      )
      and not pref.promotional_enabled
    )
    and (
      coalesce(new.event_type,'')<>'ADMIN_ANNOUNCEMENT'
      or exists(
        select 1 from public.admin_notifications c
        where c.id=new.reference_id and 'PUSH'=any(c.channels)
          and c.status not in ('CANCELLED','WITHDRAWN')
      )
    )
    and (
      coalesce(new.event_type,'')<>'OWNER_NOTICE'
      or exists(
        select 1
        from public.owner_notices notice
        join public.owner_notice_recipients recipient
          on recipient.notice_id=notice.id
        join public.properties property on property.id=notice.property_id
        join public.tenant_stays stay
          on stay.property_id=notice.property_id and stay.user_id=recipient.user_id
        where notice.id=new.reference_id and recipient.user_id=new.user_id
          and notice.status='PUBLISHED' and stay.status='ACTIVE'
          and property.owner_id=notice.owner_id and property.deleted_at is null
          and property.approval_status='APPROVED'
      )
    )
  on conflict(app_notification_id,device_token_id) do nothing;
  return new;
end
$$;

create or replace function public.notification_push_enqueue_existing_v1(p_notification_id uuid)
returns integer
language plpgsql security definer
set search_path=pg_catalog,public
as $$
declare
  v_notification public.app_notifications;
  v_campaign public.admin_notifications;
  v_count integer:=0;
begin
  if auth.role() is distinct from 'service_role' then
    raise exception 'Service role required' using errcode='42501';
  end if;
  select * into v_notification
  from public.app_notifications n
  where n.id=p_notification_id;
  if v_notification.id is null
     or v_notification.dismissed_at is not null
     or (v_notification.expires_at is not null and v_notification.expires_at<=now()) then
    return 0;
  end if;
  if coalesce(v_notification.event_type,'')='ADMIN_ANNOUNCEMENT'
  then
    select * into v_campaign
    from public.admin_notifications c
    where c.id=v_notification.reference_id
    for update;
    if v_campaign.id is null
       or not ('PUSH'=any(v_campaign.channels))
       or v_campaign.status in ('CANCELLED','WITHDRAWN') then
      return 0;
    end if;
  end if;
  if coalesce(v_notification.event_type,'')='OWNER_NOTICE'
     and not exists(
       select 1
       from public.owner_notices notice
       join public.owner_notice_recipients recipient
         on recipient.notice_id=notice.id
       join public.properties property on property.id=notice.property_id
       join public.tenant_stays stay
         on stay.property_id=notice.property_id and stay.user_id=recipient.user_id
       where notice.id=v_notification.reference_id
         and recipient.user_id=v_notification.user_id
         and notice.status='PUBLISHED' and stay.status='ACTIVE'
         and property.owner_id=notice.owner_id
         and property.deleted_at is null
         and property.approval_status='APPROVED'
     ) then
    return 0;
  end if;

  insert into public.notification_preferences(user_id)
  values(v_notification.user_id)
  on conflict(user_id) do nothing;
  insert into public.notification_push_queue(
    app_notification_id,campaign_id,recipient_id,user_id,device_token_id,
    token_generation,channel_id,priority,logical_notification_id,expires_at
  )
  select v_notification.id,
    case when coalesce(v_notification.event_type,'')='ADMIN_ANNOUNCEMENT'
      then v_notification.reference_id end,
    v_notification.user_id,v_notification.user_id,d.id,d.token_generation,
    case when coalesce(v_notification.category,'') in
      ('ANNOUNCEMENT','STARTUP_EVENTS','STARTUP_EVENT','EVENT')
      then 'pgbuddy_announcements_v1' else 'pgbuddy_transactional_v1' end,
    case v_notification.priority
      when 'URGENT' then 90 when 'HIGH' then 75 else 50 end,
    v_notification.id,v_notification.expires_at
  from public.notification_device_tokens d
  join public.notification_preferences pref on pref.user_id=d.user_id
  join public.profiles profile on profile.id=d.user_id
  where d.user_id=v_notification.user_id and d.is_active
    and d.permission_status='GRANTED'
    and profile.account_status='ACTIVE'
    and profile.registration_status='COMPLETED'
    and pref.push_enabled
    and case
      when coalesce(v_notification.event_type,'') in ('ADMIN_ANNOUNCEMENT','OWNER_NOTICE')
        or coalesce(v_notification.category,'') in
          ('ANNOUNCEMENT','STARTUP_EVENTS','STARTUP_EVENT','EVENT')
      then pref.announcements_enabled
      else pref.transactional_enabled
    end
    and not (coalesce(v_notification.category,'')='RENT_REMINDER'
             and not pref.rent_reminders_enabled)
    and not (coalesce(v_notification.category,'') in
      ('STARTUP_EVENTS','STARTUP_EVENT','EVENT') and not pref.startup_events_enabled)
    and not (
      coalesce(v_notification.category,'') in
        ('ANNOUNCEMENT','STARTUP_EVENTS','STARTUP_EVENT','EVENT')
      and not pref.announcements_enabled
    )
    and not (
      coalesce(v_notification.event_type,'')='ADMIN_PROMO'
      and not pref.promotional_enabled
    )
    and not (
      coalesce(v_notification.event_type,'')='ADMIN_ANNOUNCEMENT'
      and exists(
        select 1 from public.admin_notifications c
        where c.id=v_notification.reference_id
          and public._admin_notification_is_promotional_v1(c.category)
      )
      and not pref.promotional_enabled
    )
  on conflict(app_notification_id,device_token_id) do nothing;
  get diagnostics v_count=row_count;
  return v_count;
end
$$;

create or replace function public.notification_push_revalidate_v2(
  p_queue_id bigint,p_claim_token uuid
) returns jsonb
language plpgsql stable security definer
set search_path=pg_catalog,public,auth
as $$
declare
  v_queue public.notification_push_queue;
  v_notification public.app_notifications;
  v_device public.notification_device_tokens;
  v_profile public.profiles;
  v_preferences public.notification_preferences;
  v_campaign public.admin_notifications;
  v_notice public.owner_notices;
  v_role text;
  v_uses_announcement_preference boolean:=false;
  v_is_promotional boolean:=false;
begin
  if auth.role() is distinct from 'service_role' then
    raise exception 'Service role required' using errcode='42501';
  end if;
  select * into v_queue from public.notification_push_queue q where q.id=p_queue_id;
  if v_queue.id is null then
    return jsonb_build_object('status','EXPIRED_CLAIM');
  end if;
  if v_queue.state='CANCELLED' then
    return jsonb_build_object('status','QUEUE_CANCELLED');
  end if;
  if v_queue.state<>'PROCESSING' or v_queue.claim_token is distinct from p_claim_token
     or v_queue.claim_until is null or v_queue.claim_until<=now() then
    return jsonb_build_object('status','EXPIRED_CLAIM');
  end if;

  select * into v_notification
  from public.app_notifications n where n.id=v_queue.app_notification_id;
  select * into v_device
  from public.notification_device_tokens d where d.id=v_queue.device_token_id;
  select * into v_profile
  from public.profiles p where p.id=v_queue.user_id;
  select * into v_preferences
  from public.notification_preferences p where p.user_id=v_queue.user_id;
  if v_notification.id is null or v_device.id is null or v_profile.id is null
     or v_preferences.user_id is null then
    return jsonb_build_object('status','INELIGIBLE');
  end if;

  v_uses_announcement_preference:=
    v_notification.event_type in ('ADMIN_ANNOUNCEMENT','OWNER_NOTICE')
    or v_notification.category in ('ANNOUNCEMENT','STARTUP_EVENTS','STARTUP_EVENT','EVENT');
  if v_notification.event_type='ADMIN_ANNOUNCEMENT' then
    select * into v_campaign
    from public.admin_notifications c where c.id=v_notification.reference_id;
    if v_campaign.id is null
       or v_campaign.status in ('CANCELLED','WITHDRAWN','FAILED') then
      return jsonb_build_object('status','CANCELLED');
    end if;
    v_is_promotional:=
      public._admin_notification_is_promotional_v1(v_campaign.category);
    if v_campaign.status not in ('PUBLISHED','EXPANDING')
       or not ('PUSH'=any(v_campaign.channels)) then
      return jsonb_build_object('status','INELIGIBLE');
    end if;
    if public.notification_audience_eligible_v1(
      v_campaign.audience_mode,v_campaign.audience_ids,
      v_campaign.filter_value,v_queue.user_id
    ) is distinct from true then
      return jsonb_build_object('status','INELIGIBLE');
    end if;
  end if;
  if v_notification.event_type='OWNER_NOTICE' then
    select * into v_notice
    from public.owner_notices n where n.id=v_notification.reference_id;
    if v_notice.id is null or v_notice.status<>'PUBLISHED' then
      return jsonb_build_object('status','CANCELLED');
    end if;
    if not exists(
      select 1 from public.properties p
      where p.id=v_notice.property_id and p.owner_id=v_notice.owner_id
        and p.deleted_at is null and p.approval_status='APPROVED'
    ) or not exists(
      select 1 from public.tenant_stays s
      where s.property_id=v_notice.property_id
        and s.user_id=v_queue.user_id and s.status='ACTIVE'
    ) then
      return jsonb_build_object('status','INELIGIBLE');
    end if;
  end if;
  if v_notification.category='RENT_REMINDER'
     and not public._notification_rent_reminder_is_current_v1(
       v_notification.user_id,v_notification.property_id,v_notification.reference_id
     ) then
    return jsonb_build_object('status','INELIGIBLE');
  end if;

  select r.role into v_role
  from public.user_roles r
  where r.user_id=v_queue.user_id
    and (v_notification.target_role='ALL'
      or (v_notification.target_role='PG_OWNER' and r.role='OWNER')
      or (v_notification.target_role='TENANT' and r.role='TENANT')
      or (v_notification.target_role='SUPER_ADMIN' and r.role='SUPER_ADMIN'));
  if v_role is null
     or v_profile.account_status is distinct from 'ACTIVE'
     or v_profile.registration_status is distinct from 'COMPLETED'
     or not v_device.is_active
     or v_device.user_id is distinct from v_queue.user_id
     or v_device.permission_status is distinct from 'GRANTED'
     or v_device.token_generation is distinct from v_queue.token_generation
     or not v_preferences.push_enabled
     or (case when v_uses_announcement_preference
           then not v_preferences.announcements_enabled
           else not v_preferences.transactional_enabled end)
     or (v_notification.category='RENT_REMINDER'
         and not v_preferences.rent_reminders_enabled)
     or (v_notification.category in ('STARTUP_EVENTS','STARTUP_EVENT','EVENT')
         and not v_preferences.startup_events_enabled)
     or (v_is_promotional and not v_preferences.promotional_enabled)
     or (v_notification.event_type='ADMIN_PROMO'
         and not v_preferences.promotional_enabled)
     or v_notification.dismissed_at is not null
     or (v_notification.expires_at is not null and v_notification.expires_at<=now())
     or (v_queue.expires_at is not null and v_queue.expires_at<=now()) then
    return jsonb_build_object('status','INELIGIBLE');
  end if;
  return jsonb_build_object('status','ELIGIBLE');
end
$$;

create or replace function public.notification_push_revalidate_v1(
  p_queue_id bigint,p_claim_token uuid
) returns boolean
language sql security definer stable
set search_path=pg_catalog,public,auth
as $$
  select coalesce(
    (public.notification_push_revalidate_v2(p_queue_id,p_claim_token)->>'status')='ELIGIBLE',
    false
  );
$$;

revoke all on function public.admin_notification_live_list_v1(integer,integer,text,text,text,text)
  from public,anon,authenticated;
revoke all on function public.admin_notification_live_stats_v1()
  from public,anon,authenticated;
revoke all on function public.admin_notification_audience_search_v1(text,text,integer)
  from public,anon,authenticated;
revoke all on function public.admin_notification_live_preview_v1(text,text,text,uuid[],text,text,text[])
  from public,anon,authenticated;
revoke all on function public.admin_notification_live_detail_v1(uuid)
  from public,anon,authenticated;
revoke all on function public.admin_notification_draft_update_v1(uuid,timestamptz,text,text,text,text,uuid[],text,text[],text,timestamptz,uuid)
  from public,anon,authenticated;
revoke all on function public.admin_notification_duplicate_v1(uuid,uuid)
  from public,anon,authenticated;
revoke all on function public.admin_notification_cancel_v2(uuid)
  from public,anon,authenticated;
revoke all on function public.admin_notification_export_v1(text,text,integer)
  from public,anon,authenticated;
revoke all on function public._app_notification_enqueue_push_trigger_v1()
  from public,anon,authenticated;
revoke all on function public.notification_push_enqueue_existing_v1(uuid)
  from public,anon,authenticated;
revoke all on function public.notification_push_revalidate_v1(bigint,uuid)
  from public,anon,authenticated;
revoke all on function public.notification_push_revalidate_v2(bigint,uuid)
  from public,anon,authenticated;

grant execute on function public.admin_notification_publish_v1(text,text,text,text,uuid[],text,text[],text,timestamptz,uuid)
  to authenticated;
grant execute on function public.admin_notification_live_list_v1(integer,integer,text,text,text,text)
  to authenticated;
grant execute on function public.admin_notification_live_stats_v1()
  to authenticated;
grant execute on function public.admin_notification_audience_search_v1(text,text,integer)
  to authenticated;
grant execute on function public.admin_notification_live_preview_v1(text,text,text,uuid[],text,text,text[])
  to authenticated;
grant execute on function public.admin_notification_live_detail_v1(uuid)
  to authenticated;
grant execute on function public.admin_notification_draft_update_v1(uuid,timestamptz,text,text,text,text,uuid[],text,text[],text,timestamptz,uuid)
  to authenticated;
grant execute on function public.admin_notification_duplicate_v1(uuid,uuid)
  to authenticated;
grant execute on function public.admin_notification_cancel_v2(uuid)
  to authenticated;
grant execute on function public.admin_notification_export_v1(text,text,integer)
  to authenticated;
grant execute on function public.notification_campaign_expand_v1(integer)
  to service_role;
grant execute on function public.notification_push_enqueue_existing_v1(uuid)
  to service_role;
grant execute on function public.notification_push_revalidate_v1(bigint,uuid)
  to service_role;
grant execute on function public.notification_push_revalidate_v2(bigint,uuid)
  to service_role;

notify pgrst,'reload schema';
commit;
