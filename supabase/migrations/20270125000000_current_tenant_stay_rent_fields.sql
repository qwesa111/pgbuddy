begin;

create or replace function public.tenant_onboarding_list_v1(
  p_mode text default 'REQUESTS',
  p_filters jsonb default '{}',
  p_offset integer default 0,
  p_limit integer default 20
) returns jsonb
language plpgsql stable security definer
set search_path=pg_catalog,public,auth
as $$
declare v_result jsonb;
begin
 if not public._tenant_actor() then
   raise exception 'Sign in required' using errcode='42501';
 end if;
 if p_mode is null
   or p_mode not in ('REQUESTS','STAYS','DOCUMENTS')
   or p_limit is null
   or p_limit not between 1 and 50
   or p_offset is null
   or p_offset<0
   or length(p_filters::text)>3000
 then
   raise exception 'Invalid list request';
 end if;
 with scoped as (
   select o.*,p.property_name,s.id stay_id,s.status stay_status,s.terms agreed_terms,
     s.base_rent stay_base_rent,s.agreed_rent stay_agreed_rent,s.discount stay_discount,
     s.stay_type current_stay_type,s.updated_at stay_updated_at
   from public.tenant_onboardings o
   join public.properties p on p.id=o.property_id
   left join public.tenant_stays s on s.onboarding_id=o.id
   where public._tenant_can_read(o.id)
     and (o.status<>'DRAFT' or o.created_by=auth.uid())
     and (p_mode='REQUESTS' or s.id is not null)
     and (nullif(p_filters->>'propertyId','') is null or o.property_id=(p_filters->>'propertyId')::uuid)
     and (nullif(p_filters->>'source','') is null or o.source=p_filters->>'source')
     and (nullif(p_filters->>'stayType','') is null or coalesce(s.stay_type,o.stay_type)=p_filters->>'stayType')
     and (nullif(p_filters->>'date','') is null or o.joining_date=(p_filters->>'date')::date)
     and (nullif(p_filters->>'floorId','') is null
       or (s.id is not null and s.terms->>'floorId'=p_filters->>'floorId')
       or (s.id is null and coalesce(o.proposed_terms,o.requested_terms)->>'floorId'=p_filters->>'floorId'))
     and (nullif(p_filters->>'roomId','') is null
       or (s.id is not null and s.terms->>'roomId'=p_filters->>'roomId')
       or (s.id is null and coalesce(o.proposed_terms,o.requested_terms)->>'roomId'=p_filters->>'roomId'))
     and (nullif(p_filters->>'sharingId','') is null
       or (s.id is not null and s.terms->>'sharingId'=p_filters->>'sharingId')
       or (s.id is null and coalesce(o.proposed_terms,o.requested_terms)->>'sharingId'=p_filters->>'sharingId'))
     and (nullif(p_filters->>'documentType','') is null
       or exists(select 1 from public.tenant_media m
         where m.onboarding_id=o.id
           and m.status='VERIFIED'
           and m.document_type=p_filters->>'documentType'))
     and (nullif(p_filters->>'search','') is null
       or position(lower(p_filters->>'search') in lower(o.full_name||' '||o.mobile))>0)
 ), filtered as (
   select * from scoped
   where nullif(p_filters->>'status','') is null
     or (p_mode<>'REQUESTS' and stay_status=p_filters->>'status')
     or (p_mode='REQUESTS'
       and (status=p_filters->>'status'
         or (p_filters->>'status'='PENDING' and status='AWAITING_CONFIRMATION')))
 )
 select jsonb_build_object(
   'total',(select count(*) from filtered),
   'counts',jsonb_build_object(
     'pending',(select count(*) from scoped where status in ('PENDING','AWAITING_CONFIRMATION')),
     'approved',(select count(*) from scoped where status='APPROVED'),
     'rejected',(select count(*) from scoped where status='REJECTED'),
     'all',(select count(*) from scoped)
   ),
   'items',coalesce((
     select jsonb_agg(jsonb_build_object(
       'id',id,'stayId',stay_id,'fullName',full_name,'mobile',mobile,
       'propertyName',property_name,'propertyId',property_id,'status',status,
       'source',source,'joiningDate',joining_date,'stayType',stay_type,
       'currentStayType',current_stay_type,
       'baseRent',stay_base_rent,'agreedRent',stay_agreed_rent,'discount',stay_discount,
       'stayUpdatedAt',stay_updated_at,
       'submittedAt',submitted_at,'createdAt',created_at,
       'terms',coalesce(agreed_terms,requested_terms),
       'stayStatus',stay_status,
       'accountStatus',case when user_id is null then 'Unclaimed' else 'Associated' end
     ) order by created_at desc,id)
     from (
       select * from filtered
       order by created_at desc,id
       limit p_limit offset p_offset
     ) page
   ),'[]'::jsonb)
 ) into v_result;
 return v_result;
end;
$$;

revoke all on function public.tenant_onboarding_list_v1(text,jsonb,integer,integer) from public,anon,authenticated;
grant execute on function public.tenant_onboarding_list_v1(text,jsonb,integer,integer) to authenticated;

create or replace function public.rent_collection_summary_v2(
  p_property_id uuid,
  p_period_start date,
  p_period_end date,
  p_include_ended boolean default false
) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare v_today date:=timezone('Asia/Kolkata',now())::date;
v_expected numeric:=0; v_allocated numeric:=0; v_outstanding numeric:=0;
v_previous numeric:=0; v_total numeric:=0; v_overdue numeric:=0;
v_cash numeric:=0; v_paid_count integer:=0; v_partial_count integer:=0;
v_due_soon_count integer:=0; v_overdue_count integer:=0;
v_inconsistency_count integer:=0;
v_monthly_agreed_rent numeric:=0; v_daily_agreed_rent numeric:=0;
begin
  if public._rent_owner_authorized(p_property_id) is distinct from true then
    raise exception 'Owner access required' using errcode='42501';
  end if;
  if p_period_start is null or p_period_end is null or p_period_end<=p_period_start then
    raise exception 'Invalid reporting period';
  end if;
  select
    coalesce(sum((r->>'period_rent')::numeric),0),
    coalesce(sum((r->>'period_paid')::numeric),0),
    coalesce(sum((r->>'period_outstanding')::numeric),0),
    coalesce(sum((r->>'previous_arrears')::numeric),0),
    coalesce(sum((r->>'total_outstanding')::numeric),0),
    coalesce(sum((r->>'overdue_outstanding')::numeric),0),
    count(*) filter(where r->>'payment_state'='PAID'),
    count(*) filter(where r->>'payment_state'='PARTIAL'),
    count(*) filter(where r->>'deadline_state'='DUE_SOON'),
    count(*) filter(where r->>'deadline_state'='OVERDUE'),
    count(*) filter(where (r->>'allocation_inconsistency')::boolean),
    coalesce(sum(case when r->>'stay_status'='ACTIVE' and r->>'stay_type'='MONTHLY'
      then nullif(r->>'agreed_rent','')::numeric else 0 end),0),
    coalesce(sum(case when r->>'stay_status'='ACTIVE' and r->>'stay_type'='DAILY'
      then nullif(r->>'agreed_rent','')::numeric else 0 end),0)
  into v_expected,v_allocated,v_outstanding,v_previous,v_total,v_overdue,
    v_paid_count,v_partial_count,v_due_soon_count,v_overdue_count,v_inconsistency_count,
    v_monthly_agreed_rent,v_daily_agreed_rent
  from public._rent_collection_card_rows_v1(p_property_id,p_period_start,p_period_end,p_include_ended) r;
  select coalesce(sum(p.amount),0) into v_cash
  from public.tenant_rent_payments p
  where p.property_id=p_property_id and p.reversed_at is null
    and p.received_date>=p_period_start and p.received_date<p_period_end;
  return jsonb_build_object(
    'expected_rent',v_expected,'allocated_rent',v_allocated,
    'outstanding_rent',v_outstanding,'previous_arrears',v_previous,
    'total_outstanding',v_total,'overdue_outstanding',v_overdue,
    'cash_received',v_cash,'collection_percentage',
      case when v_expected>0 then round(v_allocated/v_expected*100,2) else 0 end,
    'paid_tenant_count',v_paid_count,'partial_tenant_count',v_partial_count,
    'due_soon_tenant_count',v_due_soon_count,'overdue_tenant_count',v_overdue_count,
    'allocation_inconsistency_count',v_inconsistency_count,
    'current_monthly_agreed_rent',v_monthly_agreed_rent,
    'current_daily_agreed_rent',v_daily_agreed_rent,
    'as_of_date',v_today,'period_start',p_period_start,'period_end',p_period_end
  );
end $$;

notify pgrst,'reload schema';
commit;
