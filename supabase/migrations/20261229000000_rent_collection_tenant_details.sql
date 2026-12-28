begin;

-- Phase 5 M32: additive rent collection card, summary, tenant detail and history contracts.

create or replace function public._rent_collection_card_rows_v1(
  p_property_id uuid,
  p_period_start date,
  p_period_end date,
  p_include_ended boolean default false
) returns setof jsonb
language plpgsql stable security definer set search_path='' as $$
declare v_today date:=timezone('Asia/Kolkata',now())::date;
begin
  if public._rent_owner_authorized(p_property_id) is distinct from true then
    raise exception 'Owner access required' using errcode='42501';
  end if;
  if p_period_start is null or p_period_end is null or p_period_end<=p_period_start then
    raise exception 'Invalid reporting period';
  end if;
  return query
  with paid_by_invoice as (
    select i.id invoice_id,sum(a.amount) paid
    from public.tenant_rent_invoices i
    join public.tenant_payment_allocations a on a.invoice_id=i.id
    join public.tenant_rent_payments p on p.id=a.payment_id
    where i.property_id=p_property_id
      and p.property_id=i.property_id and p.stay_id=i.stay_id
      and p.reversed_at is null
    group by i.id
  ),
  period_invoice_rows as (
    select i.*,coalesce(pi.paid,0) paid
    from public.tenant_rent_invoices i
    left join paid_by_invoice pi on pi.invoice_id=i.id
    where i.property_id=p_property_id and i.lifecycle_status='ISSUED'
      and i.original_due_date>=p_period_start and i.original_due_date<p_period_end
  ),
  period_invoices as (
    select r.stay_id,
      sum(r.invoice_amount) period_rent,
      sum(r.paid) period_paid,
      sum(greatest(0,r.invoice_amount-r.paid)) period_outstanding,
      array_agg(r.id order by r.original_due_date,r.id)
        filter(where r.invoice_amount>r.paid) unpaid_invoice_ids,
      min(case when r.invoice_amount>r.paid then r.original_due_date end) earliest_unpaid_due,
      min(case when r.invoice_amount>r.paid then r.final_payment_deadline end) earliest_unpaid_deadline
    from period_invoice_rows r
    group by r.stay_id
  ),
  latest_period_invoice as (
    select distinct on (r.stay_id)
      r.stay_id,r.id,r.invoice_number,r.invoice_type,r.period_start,r.period_end,
      r.chargeable_days,r.invoice_amount,r.original_due_date,r.final_payment_deadline,
      r.calculation_snapshot,r.paid
    from period_invoice_rows r
    order by r.stay_id,r.original_due_date desc,r.period_start desc,r.id desc
  ),
  current_invoice as (
    select distinct on (i.stay_id)
      i.*,coalesce(pi.paid,0) paid
    from public.tenant_rent_invoices i
    left join paid_by_invoice pi on pi.invoice_id=i.id
    where i.property_id=p_property_id and i.lifecycle_status='ISSUED'
      and i.period_start<=v_today and i.period_end>v_today
    order by i.stay_id,i.period_start desc,i.id desc
  ),
  arrears as (
    select i.stay_id,
      sum(greatest(0,i.invoice_amount-coalesce(pi.paid,0))) previous_arrears,
      array_agg(i.id order by i.original_due_date,i.id)
        filter(where i.invoice_amount>coalesce(pi.paid,0)) unpaid_invoice_ids,
      min(case when i.invoice_amount>coalesce(pi.paid,0) then i.original_due_date end) oldest_arrear_due,
      min(case when i.invoice_amount>coalesce(pi.paid,0) then i.final_payment_deadline end) oldest_arrear_deadline
    from public.tenant_rent_invoices i
    left join paid_by_invoice pi on pi.invoice_id=i.id
    where i.property_id=p_property_id and i.lifecycle_status='ISSUED'
      and i.original_due_date<p_period_start
      and i.invoice_amount>coalesce(pi.paid,0)
    group by i.stay_id
  ),
  collectible as (
    select i.stay_id,
      sum(greatest(0,i.invoice_amount-coalesce(pi.paid,0))) total_outstanding,
      array_agg(i.id order by i.original_due_date,i.id)
        filter(where i.invoice_amount>coalesce(pi.paid,0)) unpaid_invoice_ids,
      min(case when i.invoice_amount>coalesce(pi.paid,0) then i.original_due_date end) oldest_unpaid_due,
      min(case when i.invoice_amount>coalesce(pi.paid,0) then i.final_payment_deadline end) oldest_unpaid_deadline
    from public.tenant_rent_invoices i
    left join paid_by_invoice pi on pi.invoice_id=i.id
    where i.property_id=p_property_id and i.lifecycle_status='ISSUED'
      and i.original_due_date<p_period_end
      and i.invoice_amount>coalesce(pi.paid,0)
    group by i.stay_id
  ),
  overdue as (
    select i.stay_id,
      sum(greatest(0,i.invoice_amount-coalesce(pi.paid,0))) overdue_outstanding,
      max(v_today-i.final_payment_deadline) max_overdue_days,
      min(i.final_payment_deadline) oldest_overdue_deadline
    from public.tenant_rent_invoices i
    left join paid_by_invoice pi on pi.invoice_id=i.id
    where i.property_id=p_property_id and i.lifecycle_status='ISSUED'
      and i.original_due_date<p_period_end
      and i.final_payment_deadline<v_today
      and i.invoice_amount>coalesce(pi.paid,0)
    group by i.stay_id
  ),
  allocation_inconsistency as (
    select i.stay_id,array_agg(i.id order by i.original_due_date,i.id) overallocated_invoice_ids
    from public.tenant_rent_invoices i
    join paid_by_invoice pi on pi.invoice_id=i.id
    where i.property_id=p_property_id and i.lifecycle_status='ISSUED'
      and pi.paid>i.invoice_amount
    group by i.stay_id
  ),
  base as (
    select
      s.id stay_id,s.onboarding_id,s.property_id,s.status stay_status,s.joining_date,
      s.planned_checkout,s.ended_at,s.stay_type,s.days stay_days,s.base_rent,s.agreed_rent,
      s.discount,s.security_deposit,s.pricing_source,s.terms,
      o.full_name tenant_name,o.mobile,o.alternate_mobile,o.email,
      m.id photo_media_id,
      r.id room_id,r.room_number,r.name room_name,
      b.id bed_id,b.code bed_code,b.label bed_label,
      f.id floor_id,f.name floor_name,f.floor_number,
      sh.id sharing_type_id,sh.name sharing_type_name,sh.capacity sharing_capacity,
      a.id agreement_id,a.billing_model,a.anchor_day,a.billing_start_date,a.effective_date,
      a.grace_days,a.proration_method,a.deadline_policy,a.deadline_date,a.status agreement_status,
      a.terms_snapshot,
      coalesce(pi.period_rent,0) period_rent,
      coalesce(pi.period_paid,0) period_paid,
      coalesce(pi.period_outstanding,0) period_outstanding,
      coalesce(arr.previous_arrears,0) previous_arrears,
      coalesce(coll.total_outstanding,0) total_outstanding,
      coalesce(coll.unpaid_invoice_ids,'{}'::uuid[]) unpaid_invoice_ids,
      coalesce(ov.overdue_outstanding,0) overdue_outstanding,
      coalesce(ai.overallocated_invoice_ids,'{}'::uuid[]) overallocated_invoice_ids,
      coalesce(ov.max_overdue_days,0) max_overdue_days,
      lp.id invoice_id,lp.invoice_number,lp.invoice_type,lp.period_start,lp.period_end,
      lp.chargeable_days,lp.invoice_amount,lp.original_due_date,lp.final_payment_deadline,
      lp.calculation_snapshot,lp.paid invoice_paid_amount,
      least(pi.earliest_unpaid_due,arr.oldest_arrear_due) oldest_unpaid_due,
      least(pi.earliest_unpaid_deadline,arr.oldest_arrear_deadline) oldest_unpaid_deadline,
      lp.id is not null current_invoice_exists,
      case
        when a.id is null then 'BILLING_SETUP_REQUIRED'
        when lp.id is null then 'NOT_INVOICED'
        else null
      end billing_state,
      case
        when a.id is null then 'BILLING_SETUP_REQUIRED'
        when lp.id is null and coalesce(coll.total_outstanding,0)<=0 then 'NOT_INVOICED'
        when coalesce(coll.total_outstanding,0)<=0 then 'PAID'
        when coalesce(pi.period_paid,0)>0 then 'PARTIAL'
        else 'UNPAID'
      end payment_state,
      case
        when lp.id is null then null
        when coalesce(pi.period_outstanding,0)<=0 then 'PAID'
        when coalesce(pi.period_paid,0)>0 then 'PARTIAL'
        else 'UNPAID'
      end current_payment_state,
      case
        when coalesce(coll.total_outstanding,0)<=0 then null
        when coalesce(ov.overdue_outstanding,0)>0 then 'OVERDUE'
        when least(pi.earliest_unpaid_due,arr.oldest_arrear_due)=v_today then 'DUE_TODAY'
        when least(pi.earliest_unpaid_deadline,arr.oldest_arrear_deadline)=v_today then 'DEADLINE_TODAY'
        when least(pi.earliest_unpaid_due,arr.oldest_arrear_due)>v_today
          and least(pi.earliest_unpaid_due,arr.oldest_arrear_due)<=v_today+coalesce(bs.due_soon_days,3)
          then 'DUE_SOON'
        when least(pi.earliest_unpaid_due,arr.oldest_arrear_due)<v_today
          and least(pi.earliest_unpaid_deadline,arr.oldest_arrear_deadline)>=v_today
          then 'WITHIN_GRACE_PERIOD'
        when least(pi.earliest_unpaid_due,arr.oldest_arrear_due)>v_today then 'UPCOMING'
        else null
      end deadline_state,
      lpay.id last_payment_id,lpay.receipt_number last_receipt_number,
      lpay.received_date last_payment_date,lpay.amount last_payment_amount,
      lpaid.period_end rent_covered_until,
      ci.id current_cycle_invoice_id,ci.period_start current_cycle_start,
      ci.period_end current_cycle_end,ci.chargeable_days current_cycle_total_days,
      ci.invoice_amount current_cycle_rent,ci.paid current_cycle_paid,
      ci.original_due_date current_cycle_due_date,
      ci.final_payment_deadline current_cycle_deadline
    from public.tenant_stays s
    join public.tenant_onboardings o
      on o.id=s.onboarding_id and o.property_id=s.property_id
    left join lateral (
      select m.id from public.tenant_media m
      where m.onboarding_id=o.id and m.property_id=s.property_id
        and m.category='PHOTO' and m.status='VERIFIED'
      order by m.verified_at desc,m.id desc limit 1
    ) m on true
    left join lateral (
      select ba.*
      from public.tenant_bed_assignments ba
      where ba.stay_id=s.id and ba.property_id=s.property_id
        and ((s.status='ACTIVE' and ba.ended_at is null) or s.status='ENDED')
      order by ba.started_at desc,ba.id desc limit 1
    ) ba on true
    left join public.property_beds b on b.id=ba.bed_id and b.property_id=s.property_id
    left join public.property_rooms r on r.id=b.room_id and r.property_id=s.property_id
    left join public.property_floors f on f.id=r.floor_id and f.property_id=s.property_id
    left join public.property_sharing_types sh
      on sh.id=r.sharing_type_id and sh.property_id=s.property_id
    left join public.tenant_billing_agreements a
      on a.stay_id=s.id and a.property_id=s.property_id and a.status='ACTIVE'
    left join public.property_billing_settings bs on bs.property_id=s.property_id
    left join period_invoices pi on pi.stay_id=s.id
    left join latest_period_invoice lp on lp.stay_id=s.id
    left join current_invoice ci on ci.stay_id=s.id and s.status='ACTIVE'
    left join arrears arr on arr.stay_id=s.id
    left join collectible coll on coll.stay_id=s.id
    left join overdue ov on ov.stay_id=s.id
    left join allocation_inconsistency ai on ai.stay_id=s.id
    left join lateral (
      select p.id,p.receipt_number,p.received_date,p.amount
      from public.tenant_rent_payments p
      where p.stay_id=s.id and p.property_id=s.property_id and p.reversed_at is null
      order by p.received_date desc,p.recorded_at desc,p.id desc limit 1
    ) lpay on true
    left join lateral (
      with recursive settled as (
        select i.id,i.period_start,i.period_end
        from public.tenant_rent_invoices i
        left join paid_by_invoice pi on pi.invoice_id=i.id
        where i.agreement_id=a.id and i.stay_id=s.id and i.property_id=s.property_id
          and i.lifecycle_status='ISSUED'
          and i.period_start=a.effective_date
          and i.invoice_amount<=coalesce(pi.paid,0)
          and not exists(
            select 1 from public.tenant_rent_invoices j
            where j.agreement_id=a.id and j.lifecycle_status='ISSUED'
              and j.id<>i.id
              and (j.period_start=i.period_start
                or (j.period_start<i.period_start and j.period_end>i.period_start))
          )
        union all
        select i.id,i.period_start,i.period_end
        from public.tenant_rent_invoices i
        join settled x on i.period_start=x.period_end
        left join paid_by_invoice pi on pi.invoice_id=i.id
        where i.agreement_id=a.id and i.stay_id=s.id and i.property_id=s.property_id
          and i.lifecycle_status='ISSUED'
          and i.period_end>i.period_start
          and i.invoice_amount<=coalesce(pi.paid,0)
          and not exists(
            select 1 from public.tenant_rent_invoices j
            where j.agreement_id=a.id and j.lifecycle_status='ISSUED'
              and j.id<>i.id
              and (j.period_start=i.period_start
                or (j.period_start<i.period_start and j.period_end>i.period_start))
          )
      )
      select max(period_end) period_end from settled
    ) lpaid on true
    where s.property_id=p_property_id
      and (s.status='ACTIVE' or (p_include_ended and (
        exists(
          select 1 from public.tenant_rent_invoices i
          where i.stay_id=s.id and i.property_id=s.property_id
            and i.lifecycle_status='ISSUED'
            and i.original_due_date>=p_period_start
            and i.original_due_date<p_period_end
        )
        or exists(
          select 1 from public.tenant_rent_invoices i
          left join paid_by_invoice pi on pi.invoice_id=i.id
          where i.stay_id=s.id and i.property_id=s.property_id
            and i.lifecycle_status='ISSUED'
            and i.original_due_date<p_period_start
            and i.invoice_amount>coalesce(pi.paid,0)
        )
      )))
  )
  select jsonb_build_object(
    'stay_id',b.stay_id,'onboarding_id',b.onboarding_id,'property_id',b.property_id,
    'stay_status',b.stay_status,'tenant_name',b.tenant_name,'mobile',b.mobile,
    'alternate_mobile',b.alternate_mobile,'email',b.email,'photo_media_id',b.photo_media_id,
    'room_id',b.room_id,'room_number',b.room_number,'room_name',b.room_name,
    'bed_id',b.bed_id,'bed_code',b.bed_code,'bed_label',b.bed_label,
    'floor_id',b.floor_id,'floor_name',b.floor_name,'floor_number',b.floor_number,
    'sharing_type_id',b.sharing_type_id,'sharing_type_name',b.sharing_type_name,
    'sharing_capacity',b.sharing_capacity,
    'joining_date',b.joining_date,'planned_checkout',b.planned_checkout,'ended_at',b.ended_at,
    'stay_type',b.stay_type,'stay_days',b.stay_days,'base_rent',b.base_rent,
    'agreed_rent',b.agreed_rent,'discount',b.discount,'security_deposit',b.security_deposit,
    'pricing_source',b.pricing_source,'terms',b.terms,
    'agreement_id',b.agreement_id,'billing_model',b.billing_model,'anchor_day',b.anchor_day,
    'billing_start_date',b.billing_start_date,'effective_date',b.effective_date,
    'grace_days',b.grace_days,'proration_method',b.proration_method,
    'deadline_policy',b.deadline_policy,'deadline_date',b.deadline_date,
    'agreement_status',b.agreement_status,'terms_snapshot',b.terms_snapshot
  )
  || jsonb_build_object(
    'period_rent',b.period_rent,'period_paid',b.period_paid,'period_outstanding',b.period_outstanding,
    'previous_arrears',b.previous_arrears,'total_outstanding',b.total_outstanding,
    'overdue_outstanding',b.overdue_outstanding,'unpaid_invoice_ids',b.unpaid_invoice_ids,
    'allocation_inconsistency',coalesce(cardinality(b.overallocated_invoice_ids)>0,false),
    'overallocated_invoice_ids',b.overallocated_invoice_ids,
    'invoice_id',b.invoice_id,'invoice_number',b.invoice_number,'invoice_type',b.invoice_type,
    'period_start',b.period_start,'period_end',b.period_end,'chargeable_days',b.chargeable_days,
    'invoice_amount',b.invoice_amount,'original_due_date',b.original_due_date,
    'final_payment_deadline',b.final_payment_deadline,'calculation_snapshot',b.calculation_snapshot,
    'invoice_paid_amount',b.invoice_paid_amount
  )
  || jsonb_build_object(
    'current_cycle_invoice_id',b.current_cycle_invoice_id,
    'current_cycle_start',b.current_cycle_start,'current_cycle_end',b.current_cycle_end,
    'current_cycle_total_days',case when b.stay_type='DAILY' or b.current_cycle_invoice_id is null then null
      else b.current_cycle_end-b.current_cycle_start end,
    'current_cycle_completed_days',case when b.stay_type='DAILY' or b.current_cycle_invoice_id is null then null
      else greatest(0,least(b.current_cycle_end-b.current_cycle_start,v_today-b.current_cycle_start)) end,
    'current_cycle_remaining_days',case when b.stay_type='DAILY' or b.current_cycle_invoice_id is null then null
      else greatest(0,b.current_cycle_end-v_today) end,
    'current_cycle_current_day',case when b.stay_type='DAILY' or b.current_cycle_invoice_id is null
      or v_today<b.current_cycle_start or v_today>=b.current_cycle_end then null
      else greatest(1,least(b.current_cycle_end-b.current_cycle_start,v_today-b.current_cycle_start+1)) end,
    'oldest_unpaid_due',b.oldest_unpaid_due,'oldest_unpaid_deadline',b.oldest_unpaid_deadline,
    'max_overdue_days',b.max_overdue_days,'billing_state',b.billing_state,
    'payment_state',b.payment_state,'current_payment_state',b.current_payment_state,
    'deadline_state',b.deadline_state,
    'last_payment_id',b.last_payment_id,'last_receipt_number',b.last_receipt_number,
    'last_payment_date',b.last_payment_date,'last_payment_amount',b.last_payment_amount,
    'rent_covered_until',case when b.total_outstanding<=0 then b.rent_covered_until else null end,
    'as_of_date',v_today,
    'cycle_total_days',case when b.invoice_id is null then null else b.period_end-b.period_start end,
    'cycle_completed_days',case when b.invoice_id is null then null
      else greatest(0,least(b.period_end-b.period_start,v_today-b.period_start)) end,
    'cycle_remaining_days',case when b.invoice_id is null then null
      else greatest(0,(b.period_end-b.period_start)-greatest(0,least(b.period_end-b.period_start,v_today-b.period_start))) end,
    'cycle_current_day',case when b.invoice_id is null or v_today<b.period_start or v_today>=b.period_end then null
      else greatest(1,least(b.period_end-b.period_start,v_today-b.period_start+1)) end,
    'days_until_due',case when b.oldest_unpaid_due is null then null else b.oldest_unpaid_due-v_today end,
    'grace_days_remaining',case
      when b.oldest_unpaid_due is null or b.oldest_unpaid_deadline is null
        or b.oldest_unpaid_due>=v_today or b.oldest_unpaid_deadline<v_today then 0
      else b.oldest_unpaid_deadline-v_today end,
    'overdue_days',case when b.overdue_outstanding<=0 then 0 else b.max_overdue_days end,
    'next_billing_date',case
      when b.stay_status='ENDED' or b.billing_model is null or b.stay_type='DAILY' then null
      when b.effective_date>v_today then b.effective_date
      when b.current_cycle_invoice_id is not null then b.current_cycle_end
      when public._rent_anchor_on_or_after(v_today,b.anchor_day)=v_today
        then public._rent_next_anchor(v_today,b.anchor_day)
      else public._rent_anchor_on_or_after(v_today,b.anchor_day)
    end,
    'days_until_next_billing',case
      when b.stay_status='ENDED' or b.billing_model is null or b.stay_type='DAILY' then null
      when b.effective_date>v_today then b.effective_date-v_today
      when b.current_cycle_invoice_id is not null then b.current_cycle_end-v_today
      when public._rent_anchor_on_or_after(v_today,b.anchor_day)=v_today
        then public._rent_next_anchor(v_today,b.anchor_day)-v_today
      else public._rent_anchor_on_or_after(v_today,b.anchor_day)-v_today
    end,
    'stay_completed_days',case when b.stay_type<>'DAILY' then null
      when b.stay_status='ENDED' then greatest(0,least(b.stay_days,
        coalesce((b.ended_at at time zone 'Asia/Kolkata')::date,b.planned_checkout)-b.joining_date))
      else greatest(0,least(b.stay_days,v_today-b.joining_date)) end,
    'stay_remaining_days',case when b.stay_type<>'DAILY' or b.planned_checkout is null then null
      when b.stay_status='ENDED' then 0
      else greatest(0,b.planned_checkout-v_today) end,
    'checkout_remaining_days',case when b.stay_type<>'DAILY' or b.stay_status='ENDED'
      or b.planned_checkout is null then null
      else greatest(0,b.planned_checkout-v_today) end,
    'checkout_today',case when b.stay_type='DAILY' and b.stay_status='ACTIVE'
      and b.planned_checkout=v_today then true else false end,
    'checkout_overdue_days',case
      when b.stay_type<>'DAILY' or b.planned_checkout is null then 0
      when b.stay_status='ENDED' then greatest(0,
        coalesce((b.ended_at at time zone 'Asia/Kolkata')::date,b.planned_checkout)-b.planned_checkout)
      else greatest(0,v_today-b.planned_checkout) end
  )
  from base b;
end $$;

revoke all on function public._rent_collection_card_rows_v1(uuid,date,date,boolean) from public,anon,authenticated;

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
    count(*) filter(where (r->>'allocation_inconsistency')::boolean)
  into v_expected,v_allocated,v_outstanding,v_previous,v_total,v_overdue,
    v_paid_count,v_partial_count,v_due_soon_count,v_overdue_count,v_inconsistency_count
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
    'as_of_date',v_today,'period_start',p_period_start,'period_end',p_period_end
  );
end $$;

revoke all on function public.rent_collection_summary_v2(uuid,date,date,boolean) from public,anon;
grant execute on function public.rent_collection_summary_v2(uuid,date,date,boolean) to authenticated;

create or replace function public.rent_collection_cards_v2(
  p_property_id uuid,
  p_period_start date,
  p_period_end date,
  p_search text default null,
  p_status text default 'ALL',
  p_stay_type text default null,
  p_floor_id uuid default null,
  p_room_id uuid default null,
  p_billing_model text default null,
  p_due_start date default null,
  p_due_end date default null,
  p_limit integer default 50,
  p_offset integer default 0,
  p_include_ended boolean default false
) returns jsonb
language plpgsql stable security definer set search_path='' as $$
begin
  if public._rent_owner_authorized(p_property_id) is distinct from true then
    raise exception 'Owner access required' using errcode='42501';
  end if;
  if p_period_start is null or p_period_end is null or p_period_end<=p_period_start then
    raise exception 'Invalid reporting period';
  end if;
  return (
    with rows as (
      select r from public._rent_collection_card_rows_v1(
        p_property_id,p_period_start,p_period_end,p_include_ended
      ) r
      where (p_search is null or r->>'tenant_name' ilike '%'||p_search||'%'
        or r->>'mobile' ilike '%'||p_search||'%'
        or r->>'room_number' ilike '%'||p_search||'%')
        and (p_stay_type is null or r->>'stay_type'=p_stay_type)
        and (p_floor_id is null or r->>'floor_id'=p_floor_id::text)
        and (p_room_id is null or r->>'room_id'=p_room_id::text)
        and (p_billing_model is null or r->>'billing_model'=p_billing_model)
        and (p_due_start is null or (r->>'oldest_unpaid_due')::date>=p_due_start)
        and (p_due_end is null or (r->>'oldest_unpaid_due')::date<p_due_end)
    ),
    filtered as (
      select r from rows
      where p_status is null or p_status='ALL'
        or (p_status='DUE' and r->>'deadline_state' in (
          'DUE_SOON','DUE_TODAY','WITHIN_GRACE_PERIOD','DEADLINE_TODAY'))
        or (p_status='OVERDUE' and r->>'deadline_state'='OVERDUE')
        or (p_status='PARTIAL' and r->>'payment_state'='PARTIAL')
        or (p_status='PAID' and r->>'payment_state'='PAID')
        or (p_status='OUTSTANDING' and (r->>'total_outstanding')::numeric>0)
        or (p_status='BILLING_SETUP_REQUIRED' and r->>'billing_state'='BILLING_SETUP_REQUIRED')
        or (p_status='NOT_INVOICED' and r->>'billing_state'='NOT_INVOICED')
    )
    select jsonb_build_object(
      'items',coalesce((
        select jsonb_agg(r order by r->>'tenant_name',r->>'stay_id')
        from (select r from filtered order by r->>'tenant_name',r->>'stay_id'
          limit greatest(1,least(coalesce(p_limit,50),100))
          offset greatest(coalesce(p_offset,0),0)) r
      ),'[]'::jsonb),
      'total',(select count(*) from filtered),
      'counts',jsonb_build_object(
        'all',(select count(*) from rows),
        'due',(select count(*) from rows
          where r->>'deadline_state' in ('DUE_SOON','DUE_TODAY','WITHIN_GRACE_PERIOD','DEADLINE_TODAY')),
        'overdue',(select count(*) from rows where r->>'deadline_state'='OVERDUE'),
        'partial',(select count(*) from rows where r->>'payment_state'='PARTIAL'),
        'paid',(select count(*) from rows where r->>'payment_state'='PAID'),
        'outstanding',(select count(*) from rows
          where (r->>'total_outstanding')::numeric>0),
        'setup_required',(select count(*) from rows
          where r->>'billing_state'='BILLING_SETUP_REQUIRED'),
        'not_invoiced',(select count(*) from rows
          where r->>'billing_state'='NOT_INVOICED')
      )
    )
  );
end $$;

revoke all on function public.rent_collection_cards_v2(uuid,date,date,text,text,text,uuid,uuid,text,date,date,integer,integer,boolean) from public,anon;
grant execute on function public.rent_collection_cards_v2(uuid,date,date,text,text,text,uuid,uuid,text,date,date,integer,integer,boolean) to authenticated;

create or replace function public.rent_tenant_details_v1(
  p_property_id uuid,p_stay_id uuid,p_period_start date default null,p_period_end date default null
)
returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare v_today date:=timezone('Asia/Kolkata',now())::date;
v_period_start date:=coalesce(p_period_start,date_trunc('month',timezone('Asia/Kolkata',now()))::date);
v_period_end date:=coalesce(p_period_end,(date_trunc('month',timezone('Asia/Kolkata',now()))+interval '1 month')::date);
begin
  if public._rent_owner_authorized(p_property_id) is distinct from true then
    raise exception 'Owner access required' using errcode='42501';
  end if;
  if not exists(
    select 1 from public.tenant_stays s
    where s.id=p_stay_id and s.property_id=p_property_id
  ) then
    raise exception 'Tenant stay not found or owner access required' using errcode='42501';
  end if;
  if v_period_end<=v_period_start then
    raise exception 'Invalid reporting period';
  end if;
  return (
    select jsonb_build_object(
      'card',coalesce(
        (select r from public._rent_collection_card_rows_v1(
          p_property_id,v_period_start,v_period_end,true) r
          where r->>'stay_id'=p_stay_id::text),
        (select r from public._rent_collection_card_rows_v1(
          p_property_id,
          date_trunc('month',coalesce(
            (select max(i.original_due_date) from public.tenant_rent_invoices i
              where i.property_id=p_property_id and i.stay_id=p_stay_id
                and i.lifecycle_status='ISSUED'),
            (select s.joining_date from public.tenant_stays s
              where s.id=p_stay_id and s.property_id=p_property_id)))::date,
          (date_trunc('month',coalesce(
            (select max(i.original_due_date) from public.tenant_rent_invoices i
              where i.property_id=p_property_id and i.stay_id=p_stay_id
                and i.lifecycle_status='ISSUED'),
            (select s.joining_date from public.tenant_stays s
              where s.id=p_stay_id and s.property_id=p_property_id)))+interval '1 month')::date,
          true) r
          where r->>'stay_id'=p_stay_id::text)
      ),
      'stay',(select jsonb_build_object(
        'id',s.id,'onboarding_id',s.onboarding_id,'property_id',s.property_id,
        'status',s.status,'joining_date',s.joining_date,'planned_checkout',s.planned_checkout,
        'ended_at',s.ended_at,'stay_type',s.stay_type,'days',s.days,
        'base_rent',s.base_rent,'agreed_rent',s.agreed_rent,'discount',s.discount,
        'security_deposit',s.security_deposit,'pricing_source',s.pricing_source,'terms',s.terms)
        from public.tenant_stays s
        where s.id=p_stay_id and s.property_id=p_property_id),
      'tenant',(select jsonb_build_object(
        'id',o.id,'full_name',o.full_name,'mobile',o.mobile,
        'alternate_mobile',o.alternate_mobile,'email',o.email,
        'joining_date',o.joining_date,'stay_type',o.stay_type,'days',o.days)
        from public.tenant_onboardings o
        join public.tenant_stays s on s.onboarding_id=o.id and s.property_id=o.property_id
        where s.id=p_stay_id and s.property_id=p_property_id),
      'property',(select jsonb_build_object(
        'id',p.id,'property_name',p.property_name,'property_code',p.property_code)
        from public.properties p where p.id=p_property_id),
      'room',(select jsonb_build_object(
        'id',r.id,'room_number',r.room_number,'name',r.name)
        from public.tenant_bed_assignments ba
        join public.property_beds b on b.id=ba.bed_id and b.property_id=ba.property_id
        join public.property_rooms r on r.id=b.room_id and r.property_id=ba.property_id
        where ba.stay_id=p_stay_id and ba.property_id=p_property_id
          and (ba.ended_at is null or exists(
            select 1 from public.tenant_stays s
            where s.id=p_stay_id and s.property_id=p_property_id and s.status='ENDED'))
        order by ba.started_at desc,ba.id desc limit 1),
      'bed',(select jsonb_build_object(
        'id',b.id,'code',b.code,'label',b.label)
        from public.tenant_bed_assignments ba
        join public.property_beds b on b.id=ba.bed_id and b.property_id=ba.property_id
        where ba.stay_id=p_stay_id and ba.property_id=p_property_id
          and (ba.ended_at is null or exists(
            select 1 from public.tenant_stays s
            where s.id=p_stay_id and s.property_id=p_property_id and s.status='ENDED'))
        order by ba.started_at desc,ba.id desc limit 1),
      'floor',(select jsonb_build_object(
        'id',f.id,'name',f.name,'floor_number',f.floor_number)
        from public.tenant_bed_assignments ba
        join public.property_beds b on b.id=ba.bed_id and b.property_id=ba.property_id
        join public.property_rooms r on r.id=b.room_id and r.property_id=ba.property_id
        join public.property_floors f on f.id=r.floor_id and f.property_id=ba.property_id
        where ba.stay_id=p_stay_id and ba.property_id=p_property_id
          and (ba.ended_at is null or exists(
            select 1 from public.tenant_stays s
            where s.id=p_stay_id and s.property_id=p_property_id and s.status='ENDED'))
        order by ba.started_at desc,ba.id desc limit 1),
      'sharing',(select jsonb_build_object(
        'id',sh.id,'name',sh.name,'capacity',sh.capacity)
        from public.tenant_bed_assignments ba
        join public.property_beds b on b.id=ba.bed_id and b.property_id=ba.property_id
        join public.property_rooms r on r.id=b.room_id and r.property_id=ba.property_id
        join public.property_sharing_types sh
          on sh.id=r.sharing_type_id and sh.property_id=ba.property_id
        where ba.stay_id=p_stay_id and ba.property_id=p_property_id
          and (ba.ended_at is null or exists(
            select 1 from public.tenant_stays s
            where s.id=p_stay_id and s.property_id=p_property_id and s.status='ENDED'))
        order by ba.started_at desc,ba.id desc limit 1),
      'agreement',(select jsonb_build_object(
        'id',a.id,'stay_id',a.stay_id,'property_id',a.property_id,
        'billing_model',a.billing_model,'anchor_day',a.anchor_day,
        'agreed_rent',a.agreed_rent,'billing_start_date',a.billing_start_date,
        'grace_days',a.grace_days,'proration_method',a.proration_method,
        'deadline_policy',a.deadline_policy,'deadline_date',a.deadline_date,
        'effective_date',a.effective_date,'status',a.status,'terms_snapshot',a.terms_snapshot)
        from public.tenant_billing_agreements a
        where a.stay_id=p_stay_id and a.property_id=p_property_id and a.status='ACTIVE'),
      'billing_settings',(select jsonb_build_object(
        'property_id',bs.property_id,'monthly_model',bs.monthly_model,
        'fixed_billing_day',bs.fixed_billing_day,'grace_days',bs.grace_days,
        'due_soon_days',bs.due_soon_days,'proration_method',bs.proration_method,
        'daily_deadline_policy',bs.daily_deadline_policy,'daily_deadline_date',bs.daily_deadline_date,
        'partial_payments_enabled',bs.partial_payments_enabled)
        from public.property_billing_settings bs where bs.property_id=p_property_id),
      'partial_payments_enabled',coalesce(
        (select bs.partial_payments_enabled from public.property_billing_settings bs
          where bs.property_id=p_property_id),true),
      'as_of_date',v_today
    )
  );
end $$;

revoke all on function public.rent_tenant_details_v1(uuid,uuid,date,date) from public,anon;
grant execute on function public.rent_tenant_details_v1(uuid,uuid,date,date) to authenticated;

create or replace function public.rent_tenant_invoice_history_v1(
  p_property_id uuid,p_stay_id uuid,p_limit integer default 50,p_offset integer default 0
) returns jsonb
language plpgsql stable security definer set search_path='' as $$
begin
  if public._rent_owner_authorized(p_property_id) is distinct from true then
    raise exception 'Owner access required' using errcode='42501';
  end if;
  if not exists(
    select 1 from public.tenant_stays s
    where s.id=p_stay_id and s.property_id=p_property_id
  ) then
    raise exception 'Tenant stay not found or owner access required' using errcode='42501';
  end if;
  return (
    with paid_by_invoice as (
      select i.id invoice_id,sum(a.amount) paid
      from public.tenant_rent_invoices i
      join public.tenant_payment_allocations a on a.invoice_id=i.id
      join public.tenant_rent_payments p on p.id=a.payment_id
      where i.property_id=p_property_id and i.stay_id=p_stay_id
        and p.property_id=i.property_id and p.stay_id=i.stay_id
        and p.reversed_at is null
      group by i.id
    ),
    filtered as (
      select i.id,i.invoice_number,i.invoice_type,i.billing_model,i.period_start,i.period_end,
        i.chargeable_days,i.agreed_rent,i.discount_snapshot,i.invoice_amount,
        i.original_due_date,i.final_payment_deadline,i.lifecycle_status,i.created_at,
        coalesce(pi.paid,0) paid_amount,
        greatest(0,i.invoice_amount-coalesce(pi.paid,0)) balance,
        case when i.lifecycle_status='VOID' then 'VOID'
          when i.invoice_amount<=coalesce(pi.paid,0) then 'PAID'
          when pi.paid>0 then 'PARTIAL' else 'UNPAID' end payment_state
      from public.tenant_rent_invoices i
      left join paid_by_invoice pi on pi.invoice_id=i.id
      where i.property_id=p_property_id and i.stay_id=p_stay_id
    )
    select jsonb_build_object(
      'items',coalesce((
        select jsonb_agg(jsonb_build_object(
          'id',f.id,'invoice_number',f.invoice_number,'invoice_type',f.invoice_type,
          'billing_model',f.billing_model,'period_start',f.period_start,'period_end',f.period_end,
          'chargeable_days',f.chargeable_days,'agreed_rent',f.agreed_rent,
          'discount_snapshot',f.discount_snapshot,'invoice_amount',f.invoice_amount,
          'paid_amount',f.paid_amount,'balance',f.balance,
          'original_due_date',f.original_due_date,'final_payment_deadline',f.final_payment_deadline,
          'lifecycle_status',f.lifecycle_status,'payment_state',f.payment_state,'created_at',f.created_at,
          'allocations',coalesce((
            select jsonb_agg(jsonb_build_object(
              'payment_id',p.id,'amount',a.amount,'received_date',p.received_date,
              'receipt_number',p.receipt_number,'reversed_at',p.reversed_at)
              order by p.received_date,p.recorded_at,p.id)
            from public.tenant_payment_allocations a
            join public.tenant_rent_payments p on p.id=a.payment_id
            where a.invoice_id=f.id
              and p.property_id=p_property_id and p.stay_id=p_stay_id
          ),'[]'::jsonb))
          order by f.original_due_date desc,f.period_start desc,f.id desc)
        from (select * from filtered order by original_due_date desc,period_start desc,id desc
          limit greatest(1,least(coalesce(p_limit,50),100))
          offset greatest(coalesce(p_offset,0),0)) f
      ),'[]'::jsonb),
      'total',(select count(*) from filtered)
    )
  );
end $$;

revoke all on function public.rent_tenant_invoice_history_v1(uuid,uuid,integer,integer) from public,anon;
grant execute on function public.rent_tenant_invoice_history_v1(uuid,uuid,integer,integer) to authenticated;

create or replace function public.rent_tenant_payment_history_v1(
  p_property_id uuid,p_stay_id uuid,p_limit integer default 50,p_offset integer default 0
) returns jsonb
language plpgsql stable security definer set search_path='' as $$
begin
  if public._rent_owner_authorized(p_property_id) is distinct from true then
    raise exception 'Owner access required' using errcode='42501';
  end if;
  if not exists(
    select 1 from public.tenant_stays s
    where s.id=p_stay_id and s.property_id=p_property_id
  ) then
    raise exception 'Tenant stay not found or owner access required' using errcode='42501';
  end if;
  return (
    with filtered as (
      select p.id,p.property_id,p.stay_id,p.amount,p.method,p.received_date,p.reference,p.notes,
        p.receipt_number,p.media_id,p.recorded_at,p.reversed_at,p.reversed_by,p.reversal_reason
      from public.tenant_rent_payments p
      where p.property_id=p_property_id and p.stay_id=p_stay_id
    )
    select jsonb_build_object(
      'items',coalesce((
        select jsonb_agg(jsonb_build_object(
          'id',f.id,'property_id',f.property_id,'stay_id',f.stay_id,'amount',f.amount,
          'method',f.method,'received_date',f.received_date,'reference',f.reference,'notes',f.notes,
          'receipt_number',f.receipt_number,'media_id',f.media_id,'recorded_at',f.recorded_at,
          'reversed_at',f.reversed_at,'reversed_by',f.reversed_by,'reversal_reason',f.reversal_reason,
          'allocations',coalesce((
            select jsonb_agg(jsonb_build_object(
              'invoice_id',i.id,'invoice_number',i.invoice_number,'period_start',i.period_start,
              'period_end',i.period_end,'amount',a.amount)
              order by i.original_due_date,i.id)
            from public.tenant_payment_allocations a
            join public.tenant_rent_invoices i on i.id=a.invoice_id
            join public.tenant_rent_payments p on p.id=a.payment_id
            where a.payment_id=f.id
              and i.property_id=p_property_id and i.stay_id=p_stay_id
              and p.property_id=i.property_id and p.stay_id=i.stay_id
          ),'[]'::jsonb))
          order by f.received_date desc,f.recorded_at desc,f.id desc)
        from (select * from filtered order by received_date desc,recorded_at desc,id desc
          limit greatest(1,least(coalesce(p_limit,50),100))
          offset greatest(coalesce(p_offset,0),0)) f
      ),'[]'::jsonb),
      'total',(select count(*) from filtered)
    )
  );
end $$;

revoke all on function public.rent_tenant_payment_history_v1(uuid,uuid,integer,integer) from public,anon;
grant execute on function public.rent_tenant_payment_history_v1(uuid,uuid,integer,integer) to authenticated;

commit;
