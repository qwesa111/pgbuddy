begin;

create table if not exists public.tenant_payment_corrections (
  id uuid not null default gen_random_uuid(),
  property_id uuid not null,
  stay_id uuid not null,
  logical_payment_id uuid not null,
  previous_payment_id uuid not null,
  replacement_payment_id uuid not null,
  previous_media_id uuid,
  updated_media_id uuid,
  correction_idempotency_key uuid not null,
  replacement_payment_idempotency_key text not null,
  idempotency_payload jsonb not null,
  previous_values jsonb not null,
  updated_values jsonb not null,
  previous_allocations jsonb not null,
  updated_allocations jsonb not null,
  previous_affected_invoice_outstanding numeric(12,2) not null,
  updated_affected_invoice_outstanding numeric(12,2) not null,
  previous_total_outstanding numeric(12,2) not null,
  updated_total_outstanding numeric(12,2) not null,
  correction_reason text not null,
  explanation text not null,
  edited_by uuid not null,
  edited_at timestamptz not null default now(),
  constraint tenant_payment_corrections_pkey primary key(id),
  constraint tenant_payment_corrections_property_id_fkey foreign key(property_id) references public.properties(id),
  constraint tenant_payment_corrections_logical_payment_id_fkey foreign key(logical_payment_id) references public.tenant_rent_payments(id),
  constraint tenant_payment_corrections_previous_payment_id_key unique(previous_payment_id),
  constraint tenant_payment_corrections_previous_payment_fkey foreign key(previous_payment_id) references public.tenant_rent_payments(id),
  constraint tenant_payment_corrections_replacement_payment_id_key unique(replacement_payment_id),
  constraint tenant_payment_corrections_replacement_payment_fkey foreign key(replacement_payment_id) references public.tenant_rent_payments(id),
  constraint tenant_payment_corrections_previous_media_fkey foreign key(previous_media_id) references public.tenant_payment_media(id),
  constraint tenant_payment_corrections_updated_media_fkey foreign key(updated_media_id) references public.tenant_payment_media(id),
  constraint tenant_payment_corrections_edited_by_fkey foreign key(edited_by) references public.profiles(id),
  constraint tenant_payment_corrections_stay_property_fkey foreign key(stay_id,property_id) references public.tenant_stays(id,property_id),
  constraint tenant_payment_corrections_distinct_payments_check check(previous_payment_id<>replacement_payment_id),
  constraint tenant_payment_corrections_explanation_check check(char_length(btrim(explanation)) between 3 and 500),
  constraint tenant_payment_corrections_stay_correction_key unique(stay_id,correction_idempotency_key),
  constraint tenant_payment_corrections_replacement_key unique(stay_id,replacement_payment_idempotency_key)
);

do $$
declare v_columns integer;
begin
  select count(*) into v_columns
  from pg_catalog.pg_attribute a
  where a.attrelid='public.tenant_payment_corrections'::regclass
    and a.attnum>0 and not a.attisdropped;
  if v_columns<>23 or exists(
    select 1
    from (values
      ('id','uuid',true),('property_id','uuid',true),('stay_id','uuid',true),
      ('logical_payment_id','uuid',true),('previous_payment_id','uuid',true),
      ('replacement_payment_id','uuid',true),('previous_media_id','uuid',false),
      ('updated_media_id','uuid',false),('correction_idempotency_key','uuid',true),
      ('replacement_payment_idempotency_key','text',true),('idempotency_payload','jsonb',true),
      ('previous_values','jsonb',true),('updated_values','jsonb',true),
      ('previous_allocations','jsonb',true),('updated_allocations','jsonb',true),
      ('previous_affected_invoice_outstanding','numeric(12,2)',true),
      ('updated_affected_invoice_outstanding','numeric(12,2)',true),
      ('previous_total_outstanding','numeric(12,2)',true),('updated_total_outstanding','numeric(12,2)',true),
      ('correction_reason','text',true),('explanation','text',true),
      ('edited_by','uuid',true),('edited_at','timestamp with time zone',true)
    ) expected(name,data_type,required)
    left join pg_catalog.pg_attribute a
      on a.attrelid='public.tenant_payment_corrections'::regclass
      and a.attname=expected.name and a.attnum>0 and not a.attisdropped
    where a.attname is null
      or pg_catalog.format_type(a.atttypid,a.atttypmod)<>expected.data_type
      or a.attnotnull is distinct from expected.required
  ) then
    raise exception 'Existing tenant_payment_corrections table has an incompatible schema';
  end if;
  if (select count(*) from pg_catalog.pg_constraint
      where conrelid='public.tenant_payment_corrections'::regclass)<>15
    or not exists(
      select 1 from pg_catalog.pg_attrdef d
      join pg_catalog.pg_attribute a on a.attrelid=d.adrelid and a.attnum=d.adnum
      where d.adrelid='public.tenant_payment_corrections'::regclass
        and a.attname='id' and pg_catalog.pg_get_expr(d.adbin,d.adrelid) ilike '%gen_random_uuid%'
    )
    or not exists(
      select 1 from pg_catalog.pg_attrdef d
      join pg_catalog.pg_attribute a on a.attrelid=d.adrelid and a.attnum=d.adnum
      where d.adrelid='public.tenant_payment_corrections'::regclass
        and a.attname='edited_at' and pg_catalog.pg_get_expr(d.adbin,d.adrelid) ilike '%now()%'
    ) then
    raise exception 'Existing tenant_payment_corrections defaults or constraints are incompatible';
  end if;
  if exists(
    select 1 from (values
      ('tenant_payment_corrections_pkey','p'),
      ('tenant_payment_corrections_property_id_fkey','f'),
      ('tenant_payment_corrections_logical_payment_id_fkey','f'),
      ('tenant_payment_corrections_previous_payment_id_key','u'),
      ('tenant_payment_corrections_previous_payment_fkey','f'),
      ('tenant_payment_corrections_replacement_payment_id_key','u'),
      ('tenant_payment_corrections_replacement_payment_fkey','f'),
      ('tenant_payment_corrections_previous_media_fkey','f'),
      ('tenant_payment_corrections_updated_media_fkey','f'),
      ('tenant_payment_corrections_edited_by_fkey','f'),
      ('tenant_payment_corrections_stay_property_fkey','f'),
      ('tenant_payment_corrections_distinct_payments_check','c'),
      ('tenant_payment_corrections_explanation_check','c'),
      ('tenant_payment_corrections_stay_correction_key','u'),
      ('tenant_payment_corrections_replacement_key','u')
    ) expected(name,kind)
    left join pg_catalog.pg_constraint c
      on c.conrelid='public.tenant_payment_corrections'::regclass
      and c.conname=expected.name and c.contype=expected.kind and c.convalidated
    where c.oid is null
  ) then
    raise exception 'Existing tenant_payment_corrections table has incompatible constraints';
  end if;
  if exists(
    select 1
    from (values
      ('tenant_payment_corrections_property_id_fkey','foreignkey(property_id)referencesproperties(id)'),
      ('tenant_payment_corrections_logical_payment_id_fkey','foreignkey(logical_payment_id)referencestenant_rent_payments(id)'),
      ('tenant_payment_corrections_previous_payment_fkey','foreignkey(previous_payment_id)referencestenant_rent_payments(id)'),
      ('tenant_payment_corrections_replacement_payment_fkey','foreignkey(replacement_payment_id)referencestenant_rent_payments(id)'),
      ('tenant_payment_corrections_previous_media_fkey','foreignkey(previous_media_id)referencestenant_payment_media(id)'),
      ('tenant_payment_corrections_updated_media_fkey','foreignkey(updated_media_id)referencestenant_payment_media(id)'),
      ('tenant_payment_corrections_edited_by_fkey','foreignkey(edited_by)referencesprofiles(id)'),
      ('tenant_payment_corrections_stay_property_fkey','foreignkey(stay_id,property_id)referencestenant_stays(id,property_id)')
    ) expected(name,definition)
    join pg_catalog.pg_constraint c
      on c.conrelid='public.tenant_payment_corrections'::regclass
      and c.conname=expected.name
    where pg_catalog.regexp_replace(
      replace(lower(pg_catalog.pg_get_constraintdef(c.oid)),'public.',''),
      '[[:space:]]','','g'
    )<>expected.definition
  ) then
    raise exception 'Existing tenant_payment_corrections foreign keys are incompatible';
  end if;
  if exists(
    select 1
    from (values
      ('tenant_payment_corrections_pkey','primarykey(id)'),
      ('tenant_payment_corrections_previous_payment_id_key','unique(previous_payment_id)'),
      ('tenant_payment_corrections_replacement_payment_id_key','unique(replacement_payment_id)'),
      ('tenant_payment_corrections_stay_correction_key','unique(stay_id,correction_idempotency_key)'),
      ('tenant_payment_corrections_replacement_key','unique(stay_id,replacement_payment_idempotency_key)')
    ) expected(name,definition)
    join pg_catalog.pg_constraint c
      on c.conrelid='public.tenant_payment_corrections'::regclass
      and c.conname=expected.name
    where pg_catalog.regexp_replace(
      lower(pg_catalog.pg_get_constraintdef(c.oid)),'[[:space:]]','','g'
    )<>expected.definition
  ) or position('previous_payment_id<>replacement_payment_id' in
      pg_catalog.regexp_replace(lower(pg_catalog.pg_get_constraintdef((
        select c.oid from pg_catalog.pg_constraint c
        where c.conrelid='public.tenant_payment_corrections'::regclass
          and c.conname='tenant_payment_corrections_distinct_payments_check'
      ))),'[[:space:]()]','','g'))=0
    or position('char_length(btrim(explanation))' in lower(pg_catalog.pg_get_constraintdef((
      select c.oid from pg_catalog.pg_constraint c
      where c.conrelid='public.tenant_payment_corrections'::regclass
        and c.conname='tenant_payment_corrections_explanation_check'
    ))))=0 then
    raise exception 'Existing tenant_payment_corrections keys or checks are incompatible';
  end if;
end $$;

create index if not exists tenant_payment_corrections_root_idx
  on public.tenant_payment_corrections(logical_payment_id,edited_at,id);
create index if not exists tenant_payment_corrections_property_idx
  on public.tenant_payment_corrections(property_id,edited_at desc,id);

do $$
declare v_root_index text; v_property_index text;
begin
  select pg_catalog.pg_get_indexdef(i.indexrelid) into v_root_index
  from pg_catalog.pg_index i
  where i.indexrelid='public.tenant_payment_corrections_root_idx'::regclass
    and i.indrelid='public.tenant_payment_corrections'::regclass
    and i.indisvalid and i.indisready and not i.indisunique and i.indpred is null;
  select pg_catalog.pg_get_indexdef(i.indexrelid) into v_property_index
  from pg_catalog.pg_index i
  where i.indexrelid='public.tenant_payment_corrections_property_idx'::regclass
    and i.indrelid='public.tenant_payment_corrections'::regclass
    and i.indisvalid and i.indisready and not i.indisunique and i.indpred is null;
  if v_root_index is distinct from
      'CREATE INDEX tenant_payment_corrections_root_idx ON public.tenant_payment_corrections USING btree (logical_payment_id, edited_at, id)'
    or v_property_index is distinct from
      'CREATE INDEX tenant_payment_corrections_property_idx ON public.tenant_payment_corrections USING btree (property_id, edited_at DESC, id)' then
    raise exception 'Existing tenant payment correction index has an incompatible definition';
  end if;
end $$;

alter table public.tenant_payment_corrections enable row level security;
revoke all on public.tenant_payment_corrections from public,anon,authenticated;
grant select on public.tenant_payment_corrections to authenticated;

do $$
declare v_policy pg_catalog.pg_policies%rowtype;
begin
  select * into v_policy from pg_catalog.pg_policies
  where schemaname='public' and tablename='tenant_payment_corrections'
    and policyname='tenant_payment_corrections_owner_read';
  if found then
    if v_policy.cmd<>'SELECT' or v_policy.permissive<>'PERMISSIVE'
      or v_policy.roles<>array['authenticated']::name[] or v_policy.with_check is not null
      or pg_catalog.btrim(
        pg_catalog.regexp_replace(lower(coalesce(v_policy.qual,'')),'[[:space:]]','','g'),'()'
      )<>'public._rent_owner_authorized(property_id)istrue' then
      raise exception 'Existing tenant_payment_corrections_owner_read policy is incompatible';
    end if;
  else
    create policy tenant_payment_corrections_owner_read
      on public.tenant_payment_corrections for select to authenticated
      using(public._rent_owner_authorized(property_id) is true);
  end if;
end $$;

create or replace function public._rent_payment_correction_audit_immutable_v1()
returns trigger language plpgsql set search_path='' as $$
begin
  raise exception 'Payment correction audit history is immutable';
end $$;
revoke all on function public._rent_payment_correction_audit_immutable_v1() from public,anon,authenticated;

do $$
declare v_trigger pg_catalog.pg_trigger%rowtype;
begin
  select * into v_trigger from pg_catalog.pg_trigger
  where tgrelid='public.tenant_payment_corrections'::regclass
    and tgname='tenant_payment_corrections_immutable' and not tgisinternal;
  if found then
    if v_trigger.tgtype<>27 or v_trigger.tgenabled<>'O'
      or v_trigger.tgfoid<>'public._rent_payment_correction_audit_immutable_v1()'::regprocedure then
      raise exception 'Existing tenant_payment_corrections_immutable trigger is incompatible';
    end if;
  else
    create trigger tenant_payment_corrections_immutable
      before update or delete on public.tenant_payment_corrections
      for each row execute function public._rent_payment_correction_audit_immutable_v1();
  end if;
end $$;

revoke all on function public.rent_reverse_payment_v1(uuid,text) from public,anon,authenticated;

create or replace function public.rent_payment_correction_preview_v1(p_payment_id uuid,p_new_amount numeric)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare
  v_payment public.tenant_rent_payments%rowtype;
  v_root_payment uuid;
  v_invoice_ids uuid[];
  v_invoice record;
  v_partial boolean;
  v_remaining numeric:=p_new_amount;
  v_capacity numeric;
  v_allocated numeric;
  v_total_available numeric:=0;
  v_previous_outstanding numeric:=0;
  v_updated_outstanding numeric:=0;
  v_previous_total_outstanding numeric:=0;
  v_updated_total_outstanding numeric:=0;
  v_allocations jsonb:='[]'::jsonb;
  v_previous_allocations jsonb;
begin
  select * into v_payment from public.tenant_rent_payments where id=p_payment_id;
  if not found or public._rent_owner_authorized(v_payment.property_id) is distinct from true then
    raise exception 'Payment not found or owner access required' using errcode='42501';
  end if;
  if p_new_amount is null or p_new_amount<=0 or p_new_amount<>round(p_new_amount,2) then
    raise exception 'Corrected payment amount must be greater than zero and have no more than two decimal places';
  end if;
  if v_payment.reversed_at is not null or exists(
    select 1 from public.tenant_payment_corrections c where c.previous_payment_id=p_payment_id
  ) then
    raise exception 'This payment is no longer the current payment and cannot be corrected';
  end if;

  select coalesce(
    (select c.logical_payment_id from public.tenant_payment_corrections c
      where c.replacement_payment_id=p_payment_id order by c.edited_at,c.id limit 1),
    (select c.logical_payment_id from public.tenant_payment_corrections c
      where c.previous_payment_id=p_payment_id order by c.edited_at,c.id limit 1),
    p_payment_id
  ) into v_root_payment;
  if not exists(
    select 1 from public.tenant_rent_payments root_payment
    where root_payment.id=v_root_payment
      and root_payment.property_id=v_payment.property_id
      and root_payment.stay_id=v_payment.stay_id
  ) then
    raise exception 'Logical root payment does not belong to this property and stay';
  end if;

  select array_agg(i.id order by i.period_start,i.id)
  into v_invoice_ids
  from public.tenant_payment_allocations a
  join public.tenant_rent_invoices i on i.id=a.invoice_id
  where a.payment_id=v_root_payment and i.stay_id=v_payment.stay_id
    and i.property_id=v_payment.property_id and i.lifecycle_status='ISSUED';
  if v_invoice_ids is null or cardinality(v_invoice_ids)=0 then
    raise exception 'The payment has no eligible issued invoices to reallocate';
  end if;
  if cardinality(v_invoice_ids)<>(
    select count(*) from public.tenant_payment_allocations a
    where a.payment_id=v_root_payment
  ) then
    raise exception 'A root payment invoice is no longer issued or does not belong to this stay';
  end if;
  if exists(
    select 1
    from public.tenant_payment_allocations a
    left join public.tenant_rent_invoices i on i.id=a.invoice_id
    where a.payment_id=p_payment_id
      and (i.id is null or i.stay_id<>v_payment.stay_id
        or i.property_id<>v_payment.property_id or i.lifecycle_status<>'ISSUED'
        or not exists(
          select 1 from public.tenant_payment_allocations root_allocation
          where root_allocation.payment_id=v_root_payment
            and root_allocation.invoice_id=a.invoice_id
        ))
  ) then
    raise exception 'Current payment allocations fall outside the logical root invoice scope';
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'invoiceId',i.id,'invoiceNumber',i.invoice_number,
    'periodStart',i.period_start,'periodEnd',i.period_end,'amount',a.amount
  ) order by i.period_start,i.id),'[]'::jsonb)
  into v_previous_allocations
  from public.tenant_payment_allocations a
  join public.tenant_rent_invoices i on i.id=a.invoice_id
  where a.payment_id=p_payment_id;

  select coalesce((select s.partial_payments_enabled
    from public.property_billing_settings s where s.property_id=v_payment.property_id),true)
  into v_partial;

  for v_invoice in
    select i.id,i.invoice_number,i.period_start,i.period_end,i.invoice_amount,
      coalesce((
        select sum(a.amount)
        from public.tenant_payment_allocations a
        join public.tenant_rent_payments p on p.id=a.payment_id
        where a.invoice_id=i.id and p.reversed_at is null and p.id<>p_payment_id
          and p.property_id=i.property_id and p.stay_id=i.stay_id
      ),0) paid_without_payment,
      coalesce((
        select sum(a.amount)
        from public.tenant_payment_allocations a
        join public.tenant_rent_payments p on p.id=a.payment_id
        where a.invoice_id=i.id and p.reversed_at is null
          and p.property_id=i.property_id and p.stay_id=i.stay_id
      ),0) paid_before_correction
    from public.tenant_rent_invoices i
    where i.id=any(v_invoice_ids) and i.stay_id=v_payment.stay_id
      and i.property_id=v_payment.property_id and i.lifecycle_status='ISSUED'
    order by i.period_start,i.id
  loop
    v_capacity:=greatest(0,v_invoice.invoice_amount-v_invoice.paid_without_payment);
    v_total_available:=v_total_available+v_capacity;
    v_previous_outstanding:=v_previous_outstanding+
      greatest(0,v_invoice.invoice_amount-v_invoice.paid_before_correction);
    v_allocated:=least(v_remaining,v_capacity);
    if v_allocated>0 then
      v_allocations:=v_allocations||jsonb_build_array(jsonb_build_object(
        'invoiceId',v_invoice.id,
        'invoiceNumber',v_invoice.invoice_number,
        'periodStart',v_invoice.period_start,
        'periodEnd',v_invoice.period_end,
        'amount',v_allocated
      ));
      v_remaining:=v_remaining-v_allocated;
    end if;
    v_updated_outstanding:=v_updated_outstanding+v_capacity-v_allocated;
  end loop;

  if not v_partial and p_new_amount<>v_total_available then
    raise exception 'Partial payments are disabled for this property';
  end if;
  if v_remaining>0 then
    raise exception 'Corrected amount exceeds the available balance on the payment invoices';
  end if;

  select
    coalesce(sum(greatest(0,i.invoice_amount-coalesce(current_paid.total_paid,0))),0),
    coalesce(sum(greatest(0,i.invoice_amount-coalesce(other_paid.total_paid,0)
      -coalesce(replacement_allocated.total_allocated,0))),0)
  into v_previous_total_outstanding,v_updated_total_outstanding
  from public.tenant_rent_invoices i
  left join lateral (
    select sum(a.amount) total_paid
    from public.tenant_payment_allocations a
    join public.tenant_rent_payments p on p.id=a.payment_id
    where a.invoice_id=i.id and p.reversed_at is null
      and p.property_id=i.property_id and p.stay_id=i.stay_id
  ) current_paid on true
  left join lateral (
    select sum(a.amount) total_paid
    from public.tenant_payment_allocations a
    join public.tenant_rent_payments p on p.id=a.payment_id
    where a.invoice_id=i.id and p.reversed_at is null and p.id<>p_payment_id
      and p.property_id=i.property_id and p.stay_id=i.stay_id
  ) other_paid on true
  left join lateral (
    select sum((x.allocation->>'amount')::numeric) total_allocated
    from jsonb_array_elements(v_allocations) as x(allocation)
    where x.allocation->>'invoiceId'=i.id::text
  ) replacement_allocated on true
  where i.property_id=v_payment.property_id and i.stay_id=v_payment.stay_id
    and i.lifecycle_status='ISSUED';

  return jsonb_build_object(
    'originalAmount',v_payment.amount,
    'correctedAmount',p_new_amount,
    'difference',p_new_amount-v_payment.amount,
    'previousAffectedInvoiceOutstanding',v_previous_outstanding,
    'updatedAffectedInvoiceOutstanding',v_updated_outstanding,
    'previousTotalOutstanding',v_previous_total_outstanding,
    'updatedTotalOutstanding',v_updated_total_outstanding,
    'availableAfterCorrection',v_total_available,
    'previousAllocations',v_previous_allocations,
    'allocations',v_allocations
  );
end $$;
revoke all on function public.rent_payment_correction_preview_v1(uuid,numeric) from public,anon;
grant execute on function public.rent_payment_correction_preview_v1(uuid,numeric) to authenticated;

create or replace function public.rent_payment_correct_v1(
  p_payment_id uuid,
  p_expected_amount numeric,
  p_expected_method text,
  p_expected_received_date date,
  p_expected_reference text,
  p_expected_notes text,
  p_expected_recorded_at timestamptz,
  p_expected_media_id uuid,
  p_new_amount numeric,
  p_new_method text,
  p_new_received_date date,
  p_new_reference text,
  p_new_notes text,
  p_replacement_media_id uuid,
  p_reason text,
  p_explanation text,
  p_correction_idempotency_key uuid,
  p_replacement_payment_idempotency_key uuid
)
returns jsonb language plpgsql security definer set search_path='' as $$
declare
  v_payment public.tenant_rent_payments%rowtype;
  v_replacement_record public.tenant_rent_payments%rowtype;
  v_existing public.tenant_payment_corrections%rowtype;
  v_property uuid;
  v_stay uuid;
  v_root_payment uuid;
  v_invoice_ids uuid[];
  v_lock record;
  v_payload jsonb;
  v_preview jsonb;
  v_recording jsonb;
  v_reversal jsonb;
  v_replacement_payment uuid;
  v_replacement_receipt text;
  v_payment_idempotency_key text;
  v_previous_effective_media uuid;
  v_updated_media uuid;
  v_previous_allocations jsonb;
  v_updated_allocations jsonb;
  v_actual_total_outstanding numeric;
  v_reason text;
begin
  v_payment_idempotency_key:='correction-payment:'||p_replacement_payment_idempotency_key::text;
  select p.property_id,p.stay_id into v_property,v_stay
  from public.tenant_rent_payments p where p.id=p_payment_id;
  if not found or public._rent_owner_authorized(v_property) is distinct from true then
    raise exception 'Payment not found or owner access required' using errcode='42501';
  end if;

  perform 1 from public.tenant_stays s where s.id=v_stay and s.property_id=v_property for update;
  if not found then raise exception 'Payment stay was not found'; end if;
  select * into v_payment from public.tenant_rent_payments p where p.id=p_payment_id for update;
  if not found then raise exception 'Payment was not found'; end if;
  select coalesce(v_payment.media_id,(
    select c.updated_media_id from public.tenant_payment_corrections c
    where c.replacement_payment_id=p_payment_id
    order by c.edited_at desc,c.id desc limit 1
  )) into v_previous_effective_media;

  v_payload:=jsonb_build_object(
    'paymentId',p_payment_id,
    'expectedAmount',p_expected_amount,
    'expectedMethod',p_expected_method,
    'expectedReceivedDate',p_expected_received_date,
    'expectedReference',p_expected_reference,
    'expectedNotes',p_expected_notes,
    'expectedRecordedAt',p_expected_recorded_at,
    'expectedMediaId',p_expected_media_id,
    'newAmount',p_new_amount,
    'newMethod',p_new_method,
    'newReceivedDate',p_new_received_date,
    'newReference',p_new_reference,
    'newNotes',p_new_notes,
    'replacementMediaId',p_replacement_media_id,
    'reason',p_reason,
    'explanation',p_explanation,
    'replacementPaymentIdempotencyKey',p_replacement_payment_idempotency_key
  );

  select * into v_existing
  from public.tenant_payment_corrections c
  where c.stay_id=v_stay and c.correction_idempotency_key=p_correction_idempotency_key;
  if found then
    if v_existing.idempotency_payload<>v_payload then
      raise exception 'Correction idempotency key was reused with different correction data';
    end if;
    return jsonb_build_object(
      'correctionId',v_existing.id,
      'previousPaymentId',v_existing.previous_payment_id,
      'paymentId',v_existing.replacement_payment_id,
      'receiptNumber',(select p.receipt_number from public.tenant_rent_payments p where p.id=v_existing.replacement_payment_id),
      'amount',(select p.amount from public.tenant_rent_payments p where p.id=v_existing.replacement_payment_id),
      'previousAffectedInvoiceOutstanding',v_existing.previous_affected_invoice_outstanding,
      'updatedAffectedInvoiceOutstanding',v_existing.updated_affected_invoice_outstanding,
      'previousTotalOutstanding',v_existing.previous_total_outstanding,
      'updatedTotalOutstanding',v_existing.updated_total_outstanding,
      'status','RECOVERED'
    );
  end if;

  if p_correction_idempotency_key is null
    or p_replacement_payment_idempotency_key is null
    or p_expected_amount is null or p_expected_method is null
    or p_expected_received_date is null or p_expected_recorded_at is null
    or p_new_amount is null or p_new_method is null
    or p_new_method not in ('UPI','CASH','BANK_TRANSFER','CARD','OTHER')
    or p_new_received_date is null
    or p_reason is null
    or p_reason not in ('AMOUNT_ERROR','PAYMENT_METHOD_ERROR','RECEIVED_DATE_ERROR','REFERENCE_OR_NOTES_ERROR','PAYMENT_PROOF_REPLACEMENT','OTHER')
    or char_length(btrim(coalesce(p_explanation,''))) not between 3 and 500
    or char_length(coalesce(p_new_reference,''))>120
    or char_length(coalesce(p_new_notes,''))>500 then
    raise exception 'Invalid payment correction request';
  end if;
  if v_payment.amount is distinct from p_expected_amount
    or v_payment.method is distinct from p_expected_method
    or v_payment.received_date is distinct from p_expected_received_date
    or v_payment.reference is distinct from p_expected_reference
    or v_payment.notes is distinct from p_expected_notes
    or v_payment.recorded_at is distinct from p_expected_recorded_at
    or v_payment.media_id is distinct from p_expected_media_id then
    raise exception 'Payment data has changed. Refresh the history and review the current payment before correcting it';
  end if;
  if v_payment.reversed_at is not null or exists(
    select 1 from public.tenant_payment_corrections c where c.previous_payment_id=p_payment_id
  ) then
    raise exception 'This payment is no longer current. Refresh the history before making another correction';
  end if;
  if p_new_method not in ('UPI','CASH','BANK_TRANSFER','CARD','OTHER')
    or p_new_received_date>timezone('Asia/Kolkata',now())::date then
    raise exception 'Select a supported payment method and a received date that is not in the future';
  end if;
  if p_new_amount<=0 or p_new_amount<>round(p_new_amount,2) then
    raise exception 'Corrected payment amount must be greater than zero and have no more than two decimal places';
  end if;
  if exists(
    select 1 from public.tenant_rent_payments p
    where p.stay_id=v_stay and p.idempotency_key=v_payment_idempotency_key
  ) then
    raise exception 'Correction payment key is already in use; refresh and retry with a new correction';
  end if;

  select coalesce(
    (select c.logical_payment_id from public.tenant_payment_corrections c
      where c.replacement_payment_id=p_payment_id order by c.edited_at,c.id limit 1),
    (select c.logical_payment_id from public.tenant_payment_corrections c
      where c.previous_payment_id=p_payment_id order by c.edited_at,c.id limit 1),
    p_payment_id
  ) into v_root_payment;
  if not exists(
    select 1 from public.tenant_rent_payments root_payment
    where root_payment.id=v_root_payment
      and root_payment.property_id=v_property
      and root_payment.stay_id=v_stay
  ) then
    raise exception 'Logical root payment does not belong to this property and stay';
  end if;

  select array_agg(a.invoice_id order by i.period_start,i.id)
  into v_invoice_ids
  from public.tenant_payment_allocations a
  join public.tenant_rent_invoices i on i.id=a.invoice_id
  where a.payment_id=v_root_payment and i.stay_id=v_stay
    and i.property_id=v_property and i.lifecycle_status='ISSUED';
  if v_invoice_ids is null or cardinality(v_invoice_ids)=0 then
    raise exception 'The payment has no invoice allocations and cannot be corrected safely';
  end if;
  if cardinality(v_invoice_ids)<>(
    select count(*) from public.tenant_payment_allocations a
    where a.payment_id=v_root_payment
  ) then
    raise exception 'A root payment invoice is no longer issued or does not belong to this stay';
  end if;
  if exists(
    select 1
    from public.tenant_payment_allocations a
    left join public.tenant_rent_invoices i on i.id=a.invoice_id
    where a.payment_id=p_payment_id
      and (i.id is null or i.stay_id<>v_stay
        or i.property_id<>v_property or i.lifecycle_status<>'ISSUED'
        or not exists(
          select 1 from public.tenant_payment_allocations root_allocation
          where root_allocation.payment_id=v_root_payment
            and root_allocation.invoice_id=a.invoice_id
        ))
  ) then
    raise exception 'Current payment allocations fall outside the logical root invoice scope';
  end if;

  for v_lock in
    select a.id from public.tenant_payment_allocations a
    where a.payment_id=p_payment_id order by a.invoice_id,a.id for update
  loop
    null;
  end loop;
  for v_lock in
    select i.id from public.tenant_rent_invoices i
    where i.property_id=v_property and i.stay_id=v_stay
      and i.lifecycle_status='ISSUED'
    order by i.period_start,i.id for update
  loop
    null;
  end loop;

  v_preview:=public.rent_payment_correction_preview_v1(p_payment_id,p_new_amount);
  select coalesce(jsonb_agg(jsonb_build_object(
    'invoiceId',i.id,'invoiceNumber',i.invoice_number,'periodStart',i.period_start,
    'periodEnd',i.period_end,'amount',a.amount
  ) order by i.period_start,i.id),'[]'::jsonb)
  into v_previous_allocations
  from public.tenant_payment_allocations a
  join public.tenant_rent_invoices i on i.id=a.invoice_id
  where a.payment_id=p_payment_id;

  v_reason:=left('Payment corrected: '||p_reason,500);
  v_reversal:=public.rent_reverse_payment_v1(p_payment_id,v_reason);
  if v_reversal->>'status' is distinct from 'REVERSED' then
    raise exception 'Original payment was not reversed; no correction was recorded';
  end if;
  v_recording:=public.rent_record_payment_v1(
    v_stay,v_invoice_ids,p_new_amount,p_new_method,p_new_received_date,
    p_new_reference,p_new_notes,v_payment_idempotency_key,
    p_replacement_media_id
  );
  if v_recording->>'status' is distinct from 'RECORDED' then
    raise exception 'Replacement payment did not create a new ledger entry';
  end if;
  v_replacement_payment:=(v_recording->>'paymentId')::uuid;
  if v_replacement_payment is null or v_replacement_payment=p_payment_id then
    raise exception 'Replacement payment was not created as a new active ledger entry';
  end if;
  select * into v_replacement_record
  from public.tenant_rent_payments p
  where p.id=v_replacement_payment
  for update;
  if not found or v_replacement_record.reversed_at is not null
    or v_replacement_record.stay_id<>v_stay
    or v_replacement_record.property_id<>v_property
    or v_replacement_record.amount<>p_new_amount then
    raise exception 'Replacement payment does not match the requested active payment';
  end if;
  select p.receipt_number into v_replacement_receipt
  from public.tenant_rent_payments p where p.id=v_replacement_payment;
  v_updated_media:=coalesce(p_replacement_media_id,v_previous_effective_media);

  select coalesce(jsonb_agg(jsonb_build_object(
    'invoiceId',i.id,'invoiceNumber',i.invoice_number,'periodStart',i.period_start,
    'periodEnd',i.period_end,'amount',a.amount
  ) order by i.period_start,i.id),'[]'::jsonb)
  into v_updated_allocations
  from public.tenant_payment_allocations a
  join public.tenant_rent_invoices i on i.id=a.invoice_id
  where a.payment_id=v_replacement_payment;
  if v_updated_allocations is distinct from v_preview->'allocations' then
    raise exception 'Replacement allocations differ from the correction preview; no correction was recorded';
  end if;
  select coalesce(sum(greatest(0,i.invoice_amount-coalesce(paid.total_paid,0))),0)
  into v_actual_total_outstanding
  from public.tenant_rent_invoices i
  left join lateral (
    select sum(a.amount) total_paid
    from public.tenant_payment_allocations a
    join public.tenant_rent_payments p on p.id=a.payment_id
    where a.invoice_id=i.id and p.reversed_at is null
      and p.property_id=i.property_id and p.stay_id=i.stay_id
  ) paid on true
  where i.property_id=v_property and i.stay_id=v_stay
    and i.lifecycle_status='ISSUED';
  if v_actual_total_outstanding is distinct from
      (v_preview->>'updatedTotalOutstanding')::numeric then
    raise exception 'Updated tenant outstanding differs from the correction preview; no correction was recorded';
  end if;

  insert into public.tenant_payment_corrections(
    property_id,stay_id,logical_payment_id,previous_payment_id,replacement_payment_id,
    previous_media_id,updated_media_id,correction_idempotency_key,replacement_payment_idempotency_key,idempotency_payload,
    previous_values,updated_values,previous_allocations,updated_allocations,
    previous_affected_invoice_outstanding,updated_affected_invoice_outstanding,
    previous_total_outstanding,updated_total_outstanding,
    correction_reason,explanation,edited_by
  ) values(
    v_property,v_stay,v_root_payment,p_payment_id,v_replacement_payment,
    v_previous_effective_media,v_updated_media,p_correction_idempotency_key,v_payment_idempotency_key,v_payload,
    jsonb_build_object(
      'amount',v_payment.amount,'method',v_payment.method,'receivedDate',v_payment.received_date,
      'reference',v_payment.reference,'notes',v_payment.notes,'receiptNumber',v_payment.receipt_number,
      'recordedAt',v_payment.recorded_at,'recordedBy',v_payment.recorded_by,'mediaId',v_previous_effective_media
    ),
    jsonb_build_object(
      'amount',p_new_amount,'method',p_new_method,'receivedDate',p_new_received_date,
      'reference',p_new_reference,'notes',p_new_notes,'receiptNumber',v_replacement_receipt,
      'recordedAt',v_replacement_record.recorded_at,
      'recordedBy',v_replacement_record.recorded_by,'mediaId',v_updated_media
    ),
    v_previous_allocations,v_updated_allocations,
    (v_preview->>'previousAffectedInvoiceOutstanding')::numeric,
    (v_preview->>'updatedAffectedInvoiceOutstanding')::numeric,
    (v_preview->>'previousTotalOutstanding')::numeric,
    (v_preview->>'updatedTotalOutstanding')::numeric,
    p_reason,btrim(p_explanation),auth.uid()
  );

  insert into public.tenant_billing_events(property_id,stay_id,actor_id,event,detail)
  values(v_property,v_stay,auth.uid(),'PAYMENT_CORRECTED',jsonb_build_object(
    'correctionIdempotencyKey',p_correction_idempotency_key,
    'previousPaymentId',p_payment_id,
    'replacementPaymentId',v_replacement_payment,
    'previousReceiptNumber',v_payment.receipt_number,
    'replacementReceiptNumber',v_replacement_receipt,
    'reason',p_reason
  ));

  return jsonb_build_object(
    'correctionId',(
      select c.id from public.tenant_payment_corrections c
      where c.replacement_payment_id=v_replacement_payment
    ),
    'previousPaymentId',p_payment_id,
    'paymentId',v_replacement_payment,
    'receiptNumber',v_replacement_receipt,
    'amount',p_new_amount,
    'status','CORRECTED',
    'previousAffectedInvoiceOutstanding',v_preview->'previousAffectedInvoiceOutstanding',
    'updatedAffectedInvoiceOutstanding',v_preview->'updatedAffectedInvoiceOutstanding',
    'previousTotalOutstanding',v_preview->'previousTotalOutstanding',
    'updatedTotalOutstanding',v_preview->'updatedTotalOutstanding'
  );
end $$;
revoke all on function public.rent_payment_correct_v1(uuid,numeric,text,date,text,text,timestamptz,uuid,numeric,text,date,text,text,uuid,text,text,uuid,uuid) from public,anon;
grant execute on function public.rent_payment_correct_v1(uuid,numeric,text,date,text,text,timestamptz,uuid,numeric,text,date,text,text,uuid,text,text,uuid,uuid) to authenticated;

create or replace function public.rent_payment_correction_history_v1(p_payment_id uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare
  v_payment public.tenant_rent_payments%rowtype;
  v_root uuid;
begin
  select * into v_payment from public.tenant_rent_payments where id=p_payment_id;
  if not found or public._rent_owner_authorized(v_payment.property_id) is distinct from true then
    raise exception 'Payment not found or owner access required' using errcode='42501';
  end if;
  select coalesce(
    (select c.logical_payment_id from public.tenant_payment_corrections c where c.replacement_payment_id=p_payment_id order by c.edited_at,c.id limit 1),
    (select c.logical_payment_id from public.tenant_payment_corrections c where c.previous_payment_id=p_payment_id order by c.edited_at,c.id limit 1),
    p_payment_id
  ) into v_root;

  return jsonb_build_object(
    'rootPaymentId',v_root,
    'items',coalesce((
      select jsonb_agg(jsonb_build_object(
        'id',c.id,'previous_payment_id',c.previous_payment_id,'replacement_payment_id',c.replacement_payment_id,
        'previous_values',c.previous_values,'updated_values',c.updated_values,
        'previous_allocations',c.previous_allocations,'updated_allocations',c.updated_allocations,
        'previous_affected_invoice_outstanding',c.previous_affected_invoice_outstanding,
        'updated_affected_invoice_outstanding',c.updated_affected_invoice_outstanding,
        'previous_total_outstanding',c.previous_total_outstanding,
        'updated_total_outstanding',c.updated_total_outstanding,
        'previous_media_id',c.previous_media_id,'updated_media_id',c.updated_media_id,
        'reason',c.correction_reason,'explanation',c.explanation,'edited_by',c.edited_by,
        'edited_by_name',editor.full_name,'edited_at',c.edited_at,
        'previous_receipt_number',old_payment.receipt_number,
        'replacement_receipt_number',new_payment.receipt_number
      ) order by c.edited_at,c.id)
      from public.tenant_payment_corrections c
      join public.tenant_rent_payments old_payment on old_payment.id=c.previous_payment_id
      join public.tenant_rent_payments new_payment on new_payment.id=c.replacement_payment_id
      left join public.profiles editor on editor.id=c.edited_by
      where c.logical_payment_id=v_root
    ),'[]'::jsonb)
  );
end $$;
revoke all on function public.rent_payment_correction_history_v1(uuid) from public,anon;
grant execute on function public.rent_payment_correction_history_v1(uuid) to authenticated;

create or replace function public.rent_payment_history_v2(
  p_property_id uuid,p_from date,p_through date,p_search text,p_method text,
  p_status text,p_correction text,p_stay_id uuid,p_floor_id uuid,p_room_id uuid,
  p_limit integer,p_offset integer
)
returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
  if public._rent_owner_authorized(p_property_id) is distinct from true then
    raise exception 'Owner access required' using errcode='42501';
  end if;
  if p_from is not null and p_through is not null and p_through<p_from then
    raise exception 'Invalid payment history date range';
  end if;
  if p_method is not null and p_method not in ('UPI','CASH','BANK_TRANSFER','CARD','OTHER') then
    raise exception 'Unsupported payment method filter';
  end if;
  if coalesce(p_status,'ALL') not in ('ALL','CURRENT','HISTORICAL')
    or coalesce(p_correction,'ALL') not in ('ALL','ORIGINAL','CORRECTED') then
    raise exception 'Unsupported payment history filter';
  end if;

  return (
    with base as (
      select p.id,p.property_id,p.stay_id,o.full_name tenant_name,o.mobile,
        prop.property_name,p.amount,p.method,p.received_date,p.reference,p.notes,p.receipt_number,
        p.recorded_at,p.recorded_by,recorder.full_name recorded_by_name,p.reversed_at,p.reversed_by,
        p.reversal_reason,p.media_id,
        f.id floor_id,f.name floor_name,r.id room_id,r.room_number,r.name room_name,b.label bed_label,
        coalesce((select sum(a.amount) from public.tenant_payment_allocations a where a.payment_id=p.id),0) allocated_amount,
        coalesce(p.media_id,(
          select c.updated_media_id from public.tenant_payment_corrections c
          where c.replacement_payment_id=p.id order by c.edited_at desc,c.id desc limit 1
        )) effective_media_id,
        case
          when exists(select 1 from public.tenant_payment_corrections c where c.previous_payment_id=p.id) then 'SUPERSEDED'
          when exists(select 1 from public.tenant_payment_corrections c where c.replacement_payment_id=p.id) then 'CORRECTED'
          when p.reversed_at is not null then 'REVERSED'
          else 'RECORDED'
        end correction_status,
        coalesce(
          (select c.logical_payment_id from public.tenant_payment_corrections c where c.replacement_payment_id=p.id order by c.edited_at,c.id limit 1),
          (select c.logical_payment_id from public.tenant_payment_corrections c where c.previous_payment_id=p.id order by c.edited_at,c.id limit 1),
          p.id
        ) logical_payment_id,
        edit.edited_at last_edited_at,editor.id last_edited_by,editor.full_name last_edited_by_name
      from public.tenant_rent_payments p
      join public.tenant_stays s on s.id=p.stay_id and s.property_id=p.property_id
      join public.tenant_onboardings o on o.id=s.onboarding_id
      join public.properties prop on prop.id=p.property_id
      left join public.profiles recorder on recorder.id=p.recorded_by
      left join lateral (
        select ba.bed_id
        from public.tenant_bed_assignments ba
        where ba.stay_id=p.stay_id
          and ba.started_at<((p.received_date+1)::timestamp at time zone 'Asia/Kolkata')
          and (ba.ended_at is null or ba.ended_at>=(p.received_date::timestamp at time zone 'Asia/Kolkata'))
        order by ba.started_at desc,ba.id desc
        limit 1
      ) assigned on true
      left join public.property_beds b on b.id=assigned.bed_id
      left join public.property_rooms r on r.id=b.room_id
      left join public.property_floors f on f.id=r.floor_id
      left join lateral (
        select c.edited_at,c.edited_by
        from public.tenant_payment_corrections c
        where c.previous_payment_id=p.id or c.replacement_payment_id=p.id
        order by c.edited_at desc,c.id desc limit 1
      ) edit on true
      left join public.profiles editor on editor.id=edit.edited_by
      where p.property_id=p_property_id
        and (p_from is null or p.received_date>=p_from)
        and (p_through is null or p.received_date<=p_through)
        and (p_search is null or concat_ws(' ',o.full_name,o.mobile,p.receipt_number,p.reference,
          prop.property_name,r.room_number,r.name,b.label) ilike '%'||left(p_search,120)||'%')
        and (p_method is null or p.method=p_method)
        and (p_stay_id is null or p.stay_id=p_stay_id)
        and (coalesce(p_status,'ALL')='ALL'
          or (p_status='CURRENT' and p.reversed_at is null)
          or (p_status='HISTORICAL' and p.reversed_at is not null))
        and (coalesce(p_correction,'ALL')='ALL'
          or (p_correction='ORIGINAL' and not exists(
            select 1 from public.tenant_payment_corrections c where c.replacement_payment_id=p.id
          ))
          or (p_correction='CORRECTED' and exists(
            select 1 from public.tenant_payment_corrections c where c.replacement_payment_id=p.id
          )))
    ),
    filtered as (
      select * from base
      where (p_floor_id is null or floor_id=p_floor_id)
        and (p_room_id is null or room_id=p_room_id)
    ),
    page as (
      select * from filtered
      order by received_date desc,recorded_at desc,id desc
      limit greatest(1,least(coalesce(p_limit,50),100))
      offset greatest(coalesce(p_offset,0),0)
    )
    select jsonb_build_object(
      'items',coalesce((select jsonb_agg(to_jsonb(x) order by x.received_date desc,x.recorded_at desc,x.id desc) from page x),'[]'::jsonb),
      'total',(select count(*) from filtered),
      'summary',(select jsonb_build_object(
        'received',coalesce(sum(amount) filter(where reversed_at is null),0),
        'allocated',coalesce(sum(allocated_amount) filter(where reversed_at is null),0),
        'cash',coalesce(sum(amount) filter(where reversed_at is null and method='CASH'),0),
        'upi',coalesce(sum(amount) filter(where reversed_at is null and method='UPI'),0),
        'bankTransfer',coalesce(sum(amount) filter(where reversed_at is null and method='BANK_TRANSFER'),0),
        'card',coalesce(sum(amount) filter(where reversed_at is null and method='CARD'),0),
        'other',coalesce(sum(amount) filter(where reversed_at is null and method='OTHER'),0),
        'digital',coalesce(sum(amount) filter(where reversed_at is null and method<>'CASH'),0),
        'paymentCount',count(*) filter(where reversed_at is null),
        'correctedCount',count(*) filter(where reversed_at is null and correction_status='CORRECTED')
      ) from filtered),
      'facets',jsonb_build_object(
        'floors',coalesce((select jsonb_agg(jsonb_build_object('id',x.floor_id,'name',x.floor_name) order by x.floor_name)
          from (select distinct floor_id,floor_name from base where floor_id is not null) x),'[]'::jsonb),
        'rooms',coalesce((select jsonb_agg(jsonb_build_object('id',x.room_id,'name',coalesce(x.room_number,x.room_name)) order by x.room_number,x.room_id)
          from (select distinct room_id,room_number,room_name from base where room_id is not null
            and (p_floor_id is null or floor_id=p_floor_id)) x),'[]'::jsonb)
      )
    )
  );
end $$;
revoke all on function public.rent_payment_history_v2(uuid,date,date,text,text,text,text,uuid,uuid,uuid,integer,integer) from public,anon;
grant execute on function public.rent_payment_history_v2(uuid,date,date,text,text,text,text,uuid,uuid,uuid,integer,integer) to authenticated;

create or replace function public.rent_tenant_payment_history_v2(
  p_property_id uuid,p_stay_id uuid,p_limit integer default 50,p_offset integer default 0
)
returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
  if public._rent_owner_authorized(p_property_id) is distinct from true then
    raise exception 'Owner access required' using errcode='42501';
  end if;
  if not exists(select 1 from public.tenant_stays s where s.id=p_stay_id and s.property_id=p_property_id) then
    raise exception 'Tenant stay not found or owner access required' using errcode='42501';
  end if;
  return public.rent_payment_history_v2(
    p_property_id,null,null,null,null,'ALL','ALL',p_stay_id,null,null,p_limit,p_offset
  );
end $$;
revoke all on function public.rent_tenant_payment_history_v2(uuid,uuid,integer,integer) from public,anon;
grant execute on function public.rent_tenant_payment_history_v2(uuid,uuid,integer,integer) to authenticated;

create or replace function public.rent_payment_receipt_v2(p_payment_id uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare
  v_payment public.tenant_rent_payments%rowtype;
  v_root uuid;
  v_effective_media uuid;
  v_last_edited_at timestamptz;
  v_last_edited_by uuid;
  v_last_edited_by_name text;
  v_tenant text;
  v_mobile text;
  v_property_name text;
  v_floor_id uuid;
  v_floor text;
  v_room_id uuid;
  v_room text;
  v_room_name text;
  v_bed text;
  v_recorded_by text;
  v_status text;
  v_allocated numeric;
begin
  select * into v_payment from public.tenant_rent_payments where id=p_payment_id;
  if not found or public._rent_owner_authorized(v_payment.property_id) is distinct from true then
    raise exception 'Payment not found or owner access required' using errcode='42501';
  end if;
  select coalesce(
    (select c.logical_payment_id from public.tenant_payment_corrections c where c.replacement_payment_id=p_payment_id order by c.edited_at,c.id limit 1),
    (select c.logical_payment_id from public.tenant_payment_corrections c where c.previous_payment_id=p_payment_id order by c.edited_at,c.id limit 1),
    p_payment_id
  ) into v_root;
  v_effective_media:=coalesce(v_payment.media_id,(
    select c.updated_media_id from public.tenant_payment_corrections c
    where c.replacement_payment_id=p_payment_id order by c.edited_at desc,c.id desc limit 1
  ));
  select o.full_name,o.mobile,prop.property_name,f.id,f.name,r.id,r.room_number,r.name,b.label,recorder.full_name
  into v_tenant,v_mobile,v_property_name,v_floor_id,v_floor,v_room_id,v_room,v_room_name,v_bed,v_recorded_by
  from public.tenant_stays s
  join public.tenant_onboardings o on o.id=s.onboarding_id
  join public.properties prop on prop.id=s.property_id
  left join public.profiles recorder on recorder.id=v_payment.recorded_by
  left join lateral (
    select ba.bed_id from public.tenant_bed_assignments ba
    where ba.stay_id=s.id
      and ba.started_at<((v_payment.received_date+1)::timestamp at time zone 'Asia/Kolkata')
      and (ba.ended_at is null or ba.ended_at>=(v_payment.received_date::timestamp at time zone 'Asia/Kolkata'))
    order by ba.started_at desc,ba.id desc limit 1
  ) assigned on true
  left join public.property_beds b on b.id=assigned.bed_id
  left join public.property_rooms r on r.id=b.room_id
  left join public.property_floors f on f.id=r.floor_id
  where s.id=v_payment.stay_id;
  select coalesce(sum(a.amount),0) into v_allocated
  from public.tenant_payment_allocations a where a.payment_id=p_payment_id;
  select c.edited_at,c.edited_by,p.full_name into v_last_edited_at,v_last_edited_by,v_last_edited_by_name
  from public.tenant_payment_corrections c
  left join public.profiles p on p.id=c.edited_by
  where c.previous_payment_id=p_payment_id or c.replacement_payment_id=p_payment_id
  order by c.edited_at desc,c.id desc limit 1;
  if exists(select 1 from public.tenant_payment_corrections c where c.previous_payment_id=p_payment_id) then
    v_status:='SUPERSEDED';
  elsif exists(select 1 from public.tenant_payment_corrections c where c.replacement_payment_id=p_payment_id) then
    v_status:='CORRECTED';
  elsif v_payment.reversed_at is not null then
    v_status:='REVERSED';
  else
    v_status:='RECORDED';
  end if;

  return jsonb_build_object(
    'payment',jsonb_build_object(
      'id',v_payment.id,'property_id',v_payment.property_id,'property_name',v_property_name,
      'stay_id',v_payment.stay_id,'tenant_name',v_tenant,'mobile',v_mobile,
      'floor_id',v_floor_id,'floor_name',v_floor,'room_id',v_room_id,
      'room_number',v_room,'room_name',v_room_name,'bed_label',v_bed,
      'amount',v_payment.amount,'method',v_payment.method,'received_date',v_payment.received_date,
      'reference',v_payment.reference,'notes',v_payment.notes,'receipt_number',v_payment.receipt_number,
      'recorded_at',v_payment.recorded_at,'recorded_by',v_payment.recorded_by,
      'recorded_by_name',v_recorded_by,'reversed_at',v_payment.reversed_at,
      'reversed_by',v_payment.reversed_by,'reversal_reason',v_payment.reversal_reason,
      'media_id',v_payment.media_id,'effective_media_id',v_effective_media,
      'allocated_amount',v_allocated,
      'correction_status',v_status,'logical_payment_id',v_root,
      'last_edited_at',v_last_edited_at,'last_edited_by',v_last_edited_by,
      'last_edited_by_name',v_last_edited_by_name
    ),
    'allocations',(select coalesce(jsonb_agg(jsonb_build_object(
      'invoice_id',a.invoice_id,'amount',a.amount,'invoice_number',i.invoice_number,
      'period_start',i.period_start,'period_end',i.period_end
    ) order by i.period_start,i.id),'[]'::jsonb)
      from public.tenant_payment_allocations a
      join public.tenant_rent_invoices i on i.id=a.invoice_id
      where a.payment_id=p_payment_id),
    'correctionHistory',public.rent_payment_correction_history_v1(p_payment_id)
  );
end $$;
revoke all on function public.rent_payment_receipt_v2(uuid) from public,anon;
grant execute on function public.rent_payment_receipt_v2(uuid) to authenticated;

do $$
declare
  v_owner name;
  v_correction_owner name;
  v_receipt_owner name;
  v_tenant_history_owner name;
begin
  for v_owner in
    select distinct owner_role.rolname
    from pg_catalog.pg_proc f
    join pg_catalog.pg_roles owner_role on owner_role.oid=f.proowner
    where f.oid in (
      'public.rent_payment_correction_preview_v1(uuid,numeric)'::regprocedure,
      'public.rent_payment_correct_v1(uuid,numeric,text,date,text,text,timestamptz,uuid,numeric,text,date,text,text,uuid,text,text,uuid,uuid)'::regprocedure,
      'public.rent_payment_correction_history_v1(uuid)'::regprocedure,
      'public.rent_payment_history_v2(uuid,date,date,text,text,text,text,uuid,uuid,uuid,integer,integer)'::regprocedure,
      'public.rent_tenant_payment_history_v2(uuid,uuid,integer,integer)'::regprocedure,
      'public.rent_payment_receipt_v2(uuid)'::regprocedure
    )
  loop
    if v_owner in ('anon','authenticated','service_role','authenticator') then
      raise exception 'Payment correction SECURITY DEFINER functions have an unsafe owner role: %',v_owner;
    end if;
    execute pg_catalog.format('grant execute on function public._rent_owner_authorized(uuid) to %I',v_owner);
  end loop;

  select owner_role.rolname into v_correction_owner
  from pg_catalog.pg_proc f join pg_catalog.pg_roles owner_role on owner_role.oid=f.proowner
  where f.oid='public.rent_payment_correct_v1(uuid,numeric,text,date,text,text,timestamptz,uuid,numeric,text,date,text,text,uuid,text,text,uuid,uuid)'::regprocedure;
  execute pg_catalog.format('grant execute on function public.rent_reverse_payment_v1(uuid,text) to %I',v_correction_owner);
  execute pg_catalog.format('grant execute on function public.rent_record_payment_v1(uuid,uuid[],numeric,text,date,text,text,text,uuid) to %I',v_correction_owner);
  execute pg_catalog.format('grant execute on function public.rent_payment_correction_preview_v1(uuid,numeric) to %I',v_correction_owner);

  select owner_role.rolname into v_receipt_owner
  from pg_catalog.pg_proc f join pg_catalog.pg_roles owner_role on owner_role.oid=f.proowner
  where f.oid='public.rent_payment_receipt_v2(uuid)'::regprocedure;
  execute pg_catalog.format('grant execute on function public.rent_payment_correction_history_v1(uuid) to %I',v_receipt_owner);

  select owner_role.rolname into v_tenant_history_owner
  from pg_catalog.pg_proc f join pg_catalog.pg_roles owner_role on owner_role.oid=f.proowner
  where f.oid='public.rent_tenant_payment_history_v2(uuid,uuid,integer,integer)'::regprocedure;
  execute pg_catalog.format('grant execute on function public.rent_payment_history_v2(uuid,date,date,text,text,text,text,uuid,uuid,uuid,integer,integer) to %I',v_tenant_history_owner);
end $$;

  do $$
  declare v_incompatible text;
  begin
    select p.proname into v_incompatible
    from pg_catalog.pg_proc p
    join pg_catalog.pg_namespace n on n.oid=p.pronamespace
    where n.nspname='public'
      and p.proname in (
        '_rent_payment_correction_audit_immutable_v1',
        'rent_payment_correction_preview_v1',
        'rent_payment_correct_v1',
        'rent_payment_correction_history_v1',
        'rent_payment_history_v2',
        'rent_tenant_payment_history_v2',
        'rent_payment_receipt_v2'
      )
      and p.oid not in (
        'public._rent_payment_correction_audit_immutable_v1()'::regprocedure,
        'public.rent_payment_correction_preview_v1(uuid,numeric)'::regprocedure,
        'public.rent_payment_correct_v1(uuid,numeric,text,date,text,text,timestamptz,uuid,numeric,text,date,text,text,uuid,text,text,uuid,uuid)'::regprocedure,
        'public.rent_payment_correction_history_v1(uuid)'::regprocedure,
        'public.rent_payment_history_v2(uuid,date,date,text,text,text,text,uuid,uuid,uuid,integer,integer)'::regprocedure,
        'public.rent_tenant_payment_history_v2(uuid,uuid,integer,integer)'::regprocedure,
        'public.rent_payment_receipt_v2(uuid)'::regprocedure
      )
    limit 1;
    if found then
      raise exception 'Existing M34 function % has an incompatible overload',v_incompatible;
    end if;
  end $$;

commit;
