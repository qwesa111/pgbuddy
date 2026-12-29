begin;
-- Forward-only. Reconcile hosted migration history before manual execution.
-- Historical identities stay in their original relational tables to preserve FKs,
-- receipt authorization and subsequent settlement. Permanent removal is irreversible.
alter table public.properties
  add column marketplace_archived_at timestamptz,
  add column marketplace_archived_by uuid references public.profiles(id),
  add column marketplace_archive_reason text,
  add column archive_publication_state jsonb,
  add column permanently_deleted_at timestamptz;
alter table public.tenant_stays add column administrative_checkout_reason text;
alter table public.property_admin_deletion_jobs
  add column property_name text,
  add column owner_id uuid references public.profiles(id),
  add column backup_status text not null default 'PENDING' check(backup_status in ('PENDING','VERIFIED')),
  add column backup_counts jsonb not null default '{}',
  add column checked_out_tenants integer not null default 0,
  add column database_completed_at timestamptz,
  add column qr_manifest jsonb,
  add column retain_until timestamptz; -- NULL = no configured expiry; no automatic purge.
create index property_deleted_history_page on public.property_admin_deletion_jobs(database_completed_at desc,id)
  where database_completed_at is not null;
create table public.property_deletion_backup_rows (
  id bigint generated always as identity primary key,
  job_id uuid not null references public.property_admin_deletion_jobs(id),
  phase text not null check(phase in ('ORIGINAL','FINAL')),
  table_name text not null,
  row_data jsonb not null
);
create index property_deletion_backup_page on public.property_deletion_backup_rows(job_id,phase,table_name,id);
alter table public.property_deletion_backup_rows enable row level security;
revoke all on public.property_deletion_backup_rows from public,anon,authenticated,service_role;

create function public._property_lifecycle_admin_v1() returns uuid
language plpgsql security definer set search_path=pg_catalog,public as $$
begin
 if auth.uid() is null or coalesce(auth.jwt()->>'aal','')<>'aal2' or not exists(
   select 1 from public.profiles p join public.user_roles r on r.user_id=p.id
   where p.id=auth.uid() and p.account_status='ACTIVE' and p.registration_status='COMPLETED' and r.role='SUPER_ADMIN')
 then raise exception 'Active Super Admin and MFA required' using errcode='42501'; end if;
 return auth.uid();
end $$;
revoke all on function public._property_lifecycle_admin_v1() from public,anon,authenticated;

create or replace function public.admin_archive_property_v1(p_property_id uuid,p_reason text) returns void
language plpgsql security definer set search_path=pg_catalog,public as $$
declare a uuid:=public._property_lifecycle_admin_v1(); p public.properties;
begin
 if p_reason is null or length(btrim(p_reason)) not between 10 and 2000 then raise exception 'Reason must contain 10 to 2000 characters' using errcode='22023'; end if;
 select * into p from public.properties where id=p_property_id for update;
 if not found or p.permanently_deleted_at is not null or p.deleted_at is not null then raise exception 'Property unavailable' using errcode='55000'; end if;
 if p.marketplace_archived_at is not null then return; end if;
 update public.properties set marketplace_archived_at=clock_timestamp(),marketplace_archived_by=a,
   marketplace_archive_reason=btrim(p_reason),archive_publication_state=jsonb_build_object('listing',listing_status,'publication',publication_status,'approvedRevision',approved_revision_id),
   listing_status='NOT_LISTED',publication_status='NOT_PUBLISHED' where id=p.id;
 insert into public.property_status_history(property_id,actor_user_id,action_type,previous_status,new_status,reason)
 values(p.id,a,'ADMIN_ARCHIVED',p.approval_status,'ARCHIVED',btrim(p_reason));
 insert into public.app_notifications(user_id,target_role,title,body,route,category)
 values(p.owner_id,'PG_OWNER','Property archived','Your property '||p.property_name||' was archived. Existing stays, rent collection and checkout remain available.','/owner/properties','PROPERTY');
end $$;

create function public.admin_restore_property_v1(p_property_id uuid,p_reason text) returns void
language plpgsql security definer set search_path=pg_catalog,public as $$
declare a uuid:=public._property_lifecycle_admin_v1(); p public.properties; eligible boolean;
begin
 if p_reason is null or length(btrim(p_reason)) not between 10 and 2000 then raise exception 'Reason must contain 10 to 2000 characters' using errcode='22023'; end if;
 select * into p from public.properties where id=p_property_id for update;
 if not found or p.permanently_deleted_at is not null then raise exception 'Property cannot be restored' using errcode='55000'; end if;
 if p.marketplace_archived_at is null and p.deleted_at is null then return; end if;
 if exists(select 1 from public.property_admin_deletion_jobs where property_id=p.id) then raise exception 'Deletion jobs cannot be restored'; end if;
 perform set_config('app.property_restore_id',p.id::text,true);
 eligible:=p.approval_status='APPROVED' and p.approved_revision_id is not null
   and p.archive_publication_state->>'approvedRevision'=p.approved_revision_id::text
   and p.archive_publication_state->>'listing'='PUBLISHED' and p.archive_publication_state->>'publication'='PUBLISHED'
   and exists(select 1 from public.property_locations where property_id=p.id and verification_status='VERIFIED')
   and exists(select 1 from public.profiles u join public.user_roles r on r.user_id=u.id
     join public.owner_profiles o on o.user_id=u.id where u.id=p.owner_id and u.account_status='ACTIVE'
     and u.registration_status='COMPLETED' and r.role='OWNER');
 update public.properties set deleted_at=null,marketplace_archived_at=null,marketplace_archived_by=null,marketplace_archive_reason=null,
   listing_status=case when eligible then 'PUBLISHED' else 'NOT_LISTED' end,
   publication_status=case when eligible then 'PUBLISHED' else 'NOT_PUBLISHED' end,archive_publication_state=null where id=p.id;
 insert into public.property_status_history(property_id,actor_user_id,action_type,previous_status,new_status,reason)
 values(p.id,a,'ADMIN_RESTORED','ARCHIVED',p.approval_status,btrim(p_reason));
 insert into public.app_notifications(user_id,target_role,title,body,route,category)
 values(p.owner_id,'PG_OWNER','Property restored','Your property '||p.property_name||' was restored. Marketplace visibility remains subject to approval and verification.','/owner/properties','PROPERTY');
end $$;

-- Lock and gate every direct property operation. Existing archive operations remain
-- usable; new admissions/allocations are denied even through privileged RPCs.
create function public._property_lifecycle_write_guard_v1() returns trigger
language plpgsql security definer set search_path=pg_catalog,public as $$
declare p public.properties; v jsonb; pid uuid;
begin
 v:=case when tg_op='DELETE' then to_jsonb(old) else to_jsonb(new) end;
 pid:=nullif(v->>'property_id','')::uuid;
 if pid is null then if tg_op='DELETE' then return old; end if; return new; end if;
 select * into p from public.properties where id=pid for update;
 if p.permanently_deleted_at is not null then
   -- Historical settlement and proof access retain their existing authorization.
   if tg_op='DELETE' or tg_table_name not in ('tenant_rent_payments','tenant_payment_media','tenant_billing_events') then
     raise exception 'Property permanently removed; operational changes are disabled' using errcode='55000';
   end if;
 end if;
 if p.marketplace_archived_at is not null and (
   (tg_table_name='tenant_onboardings' and (tg_op='INSERT' or v->>'status' in ('PENDING','AWAITING_CONFIRMATION')
     or (v->>'status'='APPROVED' and to_jsonb(old)->>'status' is distinct from 'APPROVED')))
   or (tg_table_name='bed_reservations' and v->>'status' in ('RESERVED','ACTIVATED'))
   or (tg_table_name='tenant_stays' and tg_op='INSERT')
   or (tg_table_name='tenant_bed_assignments' and tg_op='INSERT')) then
   raise exception 'Archived properties cannot accept joining requests, reservations or new allocations' using errcode='55000';
 end if;
 if tg_op='DELETE' then return old; end if; return new;
end $$;
revoke all on function public._property_lifecycle_write_guard_v1() from public,anon,authenticated;
do $$ declare t record; begin
 for t in select c.relname from pg_class c join pg_namespace n on n.oid=c.relnamespace
   join pg_attribute a on a.attrelid=c.oid and a.attname='property_id' and not a.attisdropped
   where n.nspname='public' and c.relkind='r' and c.relname not in ('properties','property_admin_deletion_jobs')
 loop execute format('create trigger a_property_lifecycle_guard before insert or update or delete on public.%I for each row execute function public._property_lifecycle_write_guard_v1()',t.relname); end loop;
end $$;

-- Never allow archive publication races or permanent resurrection.
create function public._property_lifecycle_identity_guard_v1() returns trigger
language plpgsql security definer set search_path=pg_catalog,public as $$
begin
 if old.permanently_deleted_at is not null and new is distinct from old then
   raise exception 'Permanently removed property is a historical reference' using errcode='55000'; end if;
 if new.marketplace_archived_at is not null then new.listing_status:='NOT_LISTED'; new.publication_status:='NOT_PUBLISHED'; end if;
 return new;
end $$;
create trigger z_property_lifecycle_identity before update on public.properties
 for each row execute function public._property_lifecycle_identity_guard_v1();
revoke all on function public._property_lifecycle_identity_guard_v1() from public,anon,authenticated;

create function public.admin_property_delete_preview_v2(p_property_id uuid) returns jsonb
language plpgsql security definer set search_path=pg_catalog,public as $$
declare p public.properties; result jsonb;
begin
 perform public._property_lifecycle_admin_v1();
 select * into p from public.properties where id=p_property_id;
 if not found then raise exception 'Property not found' using errcode='P0002'; end if;
 select jsonb_build_object('propertyName',p.property_name,'propertyCode',p.property_code,
   'ownerName',(select full_name from public.profiles where id=p.owner_id),
   'activeTenants',(select count(*) from public.tenant_stays where property_id=p.id and status='ACTIVE'),
   'historicalTenants',(select count(*) from public.tenant_stays where property_id=p.id and status='ENDED'),
   'floors',(select count(*) from public.property_floors where property_id=p.id),
   'rooms',(select count(*) from public.property_rooms where property_id=p.id),
   'beds',(select count(*) from public.property_beds where property_id=p.id),
   'pendingJoiningRequests',(select count(*) from public.tenant_onboardings where property_id=p.id and status in ('DRAFT','PENDING','AWAITING_CONFIRMATION')),
   'futureReservations',(select count(*) from public.bed_reservations where property_id=p.id and status='RESERVED'),
   'financialRecords',(select count(*) from public.tenant_rent_invoices where property_id=p.id)
     +(select count(*) from public.tenant_rent_payments where property_id=p.id)
     +(select count(*) from public.tenant_payment_allocations a join public.tenant_rent_payments pay on pay.id=a.payment_id where pay.property_id=p.id)
     +(select count(*) from public.tenant_billing_agreements where property_id=p.id),
   'outstandingRent',(select coalesce(sum(greatest(0,i.invoice_amount-coalesce((select sum(a.amount)
     from public.tenant_payment_allocations a join public.tenant_rent_payments pay on pay.id=a.payment_id
     where a.invoice_id=i.id and pay.reversed_at is null),0))),0)
     from public.tenant_rent_invoices i where i.property_id=p.id and i.lifecycle_status='ISSUED'),
   'recordedSecurityDeposits',(select coalesce(sum(security_deposit),0) from public.tenant_stays where property_id=p.id),
   'unsettledSecurityDeposits',null,
   'depositNote','Recorded deposits are contractual amounts. This schema has no reconciled deposit settlement ledger; an unsettled balance cannot be inferred.') into result;
 return result;
end $$;

-- Snapshot the FK descendant closure, plus property_id relations without an FK.
-- No accounts are traversed: only children of property-owned records are captured.
create function public._property_deletion_snapshot_v1(p_job uuid,p_property uuid,p_phase text) returns jsonb
language plpgsql security definer set search_path=pg_catalog,public as $$
declare t record; fk record; predicate text; added bigint; total_added bigint; result jsonb;
begin
 insert into public.property_deletion_backup_rows(job_id,phase,table_name,row_data)
 select p_job,p_phase,'properties',to_jsonb(p) from public.properties p where p.id=p_property;
 for t in select c.relname from pg_class c join pg_namespace n on n.oid=c.relnamespace
   join pg_attribute a on a.attrelid=c.oid and a.attname='property_id' and not a.attisdropped
   where n.nspname='public' and c.relkind='r' and c.relname not in ('property_admin_deletion_jobs') order by c.oid
 loop
   execute format('lock table public.%I in share row exclusive mode',t.relname);
   execute format('insert into public.property_deletion_backup_rows(job_id,phase,table_name,row_data) select $1,$2,%L,to_jsonb(x) from public.%I x where property_id=$3',t.relname,t.relname) using p_job,p_phase,p_property;
 end loop;
 loop
   total_added:=0;
   for fk in select c.conrelid,c.confrelid,c.conkey,c.confkey,child.relname child_name,parent.relname parent_name
     from pg_constraint c join pg_class child on child.oid=c.conrelid join pg_class parent on parent.oid=c.confrelid
     join pg_namespace n on n.oid=child.relnamespace where c.contype='f' and n.nspname='public'
     and child.relname not in ('property_deletion_backup_rows','property_admin_deletion_jobs')
     and exists(select 1 from public.property_deletion_backup_rows b where b.job_id=p_job and b.phase=p_phase and b.table_name=parent.relname)
     order by c.conrelid,c.oid
   loop
     select string_agg(format('to_jsonb(x)->%L = b.row_data->%L',ca.attname,pa.attname),' and ')
       into predicate from unnest(fk.conkey,fk.confkey) k(child_key,parent_key)
       join pg_attribute ca on ca.attrelid=fk.conrelid and ca.attnum=k.child_key
       join pg_attribute pa on pa.attrelid=fk.confrelid and pa.attnum=k.parent_key;
     execute format('lock table public.%I in share row exclusive mode',fk.child_name);
     execute format('insert into public.property_deletion_backup_rows(job_id,phase,table_name,row_data)
       select $1,$2,%L,to_jsonb(x) from public.%I x where exists(select 1 from public.property_deletion_backup_rows b
       where b.job_id=$1 and b.phase=$2 and b.table_name=%L and %s)
       and not exists(select 1 from public.property_deletion_backup_rows b where b.job_id=$1 and b.phase=$2 and b.table_name=%L and b.row_data=to_jsonb(x))',
       fk.child_name,fk.child_name,fk.parent_name,predicate,fk.child_name) using p_job,p_phase;
     get diagnostics added=row_count; total_added:=total_added+added;
   end loop;
   exit when total_added=0;
 end loop;
 select coalesce(jsonb_object_agg(table_name,n),'{}') into result from
   (select table_name,count(*) n from public.property_deletion_backup_rows where job_id=p_job and phase=p_phase group by table_name) s;
 if coalesce((result->>'properties')::integer,0)<>1 then raise exception 'Backup verification failed'; end if;
 return result;
end $$;
revoke all on function public._property_deletion_snapshot_v1(uuid,uuid,text) from public,anon,authenticated,service_role;

create or replace function public._guard_archived_property_mutation()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
begin

  if old.permanently_deleted_at is null and not exists(select 1 from public.property_admin_deletion_jobs where property_id=old.id and status='PENDING_MEDIA_CLEANUP') then
    if current_setting('app.property_restore_id',true)=old.id::text and new.deleted_at is null
      and (to_jsonb(new)-array['deleted_at','marketplace_archived_at','marketplace_archived_by','marketplace_archive_reason','archive_publication_state','listing_status','publication_status','updated_at'])
        = (to_jsonb(old)-array['deleted_at','marketplace_archived_at','marketplace_archived_by','marketplace_archive_reason','archive_publication_state','listing_status','publication_status','updated_at']) then
      perform public._property_lifecycle_admin_v1(); return new;
    end if;
    if new.permanently_deleted_at is not null and new.deleted_at is not null
      and (to_jsonb(new)-array['deleted_at','permanently_deleted_at','listing_status','publication_status','updated_at'])
        = (to_jsonb(old)-array['deleted_at','permanently_deleted_at','listing_status','publication_status','updated_at'])
      and exists(select 1 from public.property_admin_deletion_jobs j where j.id::text=current_setting('app.property_lifecycle_job',true)
        and j.property_id=old.id and j.requested_by=auth.uid() and j.database_completed_at is null
        and exists(select 1 from public.property_deletion_backup_rows b where b.job_id=j.id and b.phase='ORIGINAL' and b.table_name='properties')) then
      perform public._property_lifecycle_admin_v1(); return new;
    end if;
  end if;
  -- Only the authorized finalizer's transaction may clear revision pointers.
  -- All other fields (apart from the normal touch timestamp) must be unchanged.
  if auth.role() = 'service_role' and old.deleted_at is not null
    and new.approved_revision_id is null
    and new.pending_revision_id is null
    and new.draft_revision_id is null
    and (to_jsonb(new) - array['approved_revision_id','pending_revision_id','draft_revision_id','updated_at'])
      is not distinct from
        (to_jsonb(old) - array['approved_revision_id','pending_revision_id','draft_revision_id','updated_at'])
    and exists (
      select 1 from public.property_admin_deletion_jobs job
      where job.id::text = current_setting('app.property_delete_job', true)
        and job.property_id = old.id and job.status = 'PENDING_MEDIA_CLEANUP'
    ) then
    return new;
  end if;

  if exists (
    select 1 from public.property_admin_deletion_jobs job
    where job.property_id = old.id and job.status = 'PENDING_MEDIA_CLEANUP'
  ) then
    raise exception 'Property deletion is in progress' using errcode = '55000';
  end if;
  if old.deleted_at is not null and (
    new.deleted_at is null
    or (to_jsonb(new) - 'updated_at') is distinct from (to_jsonb(old) - 'updated_at')
  ) then
    raise exception 'Archived properties cannot be modified or republished' using errcode = '55000';
  end if;
  return new;
end;
$$;
create or replace function public._guard_property_dependency_insert()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_property_id uuid;
  v_deleted_at timestamptz;
  v_row jsonb := to_jsonb(new);
begin
  if tg_table_name = 'property_revision_photos' then
    select revision.property_id into v_property_id
    from public.property_revisions revision
    where revision.id = nullif(v_row ->> tg_argv[0], '')::uuid;
  else
    v_property_id := nullif(v_row ->> tg_argv[0], '')::uuid;
  end if;

  if v_property_id is null then
    return new;
  end if;

  select property.deleted_at into v_deleted_at
  from public.properties property
  where property.id = v_property_id
  for update;

  if not found then
    return new;
  end if;

  if exists (
    select 1
    from public.property_admin_deletion_jobs job
    where job.property_id = v_property_id
      and job.status = 'PENDING_MEDIA_CLEANUP'
  ) then
    raise exception 'Property deletion is in progress' using errcode = '55000';
  end if;

  if v_deleted_at is not null
    and not (
      tg_table_name = 'property_status_history'
      and coalesce(v_row ->> 'action_type', '') in ('OWNER_ARCHIVED', 'DRAFT_DELETED', 'ADMIN_ARCHIVED','ADMIN_PERMANENTLY_DELETED')
    ) then
    raise exception 'Archived properties cannot receive new dependent records'
      using errcode = '55000';
  end if;

  return new;
end;
$$;
-- Revoke the old media-first destructive entry points. Old clients fail closed.
revoke all on function public.admin_prepare_property_permanent_delete_v1(uuid,text) from public,anon,authenticated,service_role;
revoke all on function public.service_complete_property_permanent_delete_v1(uuid,uuid,text) from public,anon,authenticated,service_role;

create function public.admin_delete_property_v2(p_property_id uuid,p_reason text,p_property_code text,p_confirm boolean) returns jsonb
language plpgsql security definer set search_path=pg_catalog,public as $$
declare a uuid:=public._property_lifecycle_admin_v1(); p public.properties; j public.property_admin_deletion_jobs;
 counts jsonb; final_counts jsonb; tenant_count integer; today date:=timezone('Asia/Kolkata',clock_timestamp())::date;
begin
 if p_confirm is distinct from true or p_reason is null or length(btrim(p_reason)) not between 10 and 2000 then
   raise exception 'Explicit confirmation and deletion reason required' using errcode='22023'; end if;
 select * into p from public.properties where id=p_property_id for update;
 if not found then raise exception 'Property not found' using errcode='P0002'; end if;
 if p_property_code is distinct from p.property_code then raise exception 'Exact property code required' using errcode='22023'; end if;
 select * into j from public.property_admin_deletion_jobs where property_id=p.id and database_completed_at is not null order by created_at desc limit 1;
 if found then return jsonb_build_object('jobId',j.id,'propertyId',p.id,'status',j.status,'mediaManifest',j.media_manifest,'qrManifest',j.qr_manifest); end if;
 -- Existing old deletion jobs must be reconciled, not silently repurposed.
 if exists(select 1 from public.property_admin_deletion_jobs where property_id=p.id) then raise exception 'Legacy deletion job requires reconciliation before this operation' using errcode='55000'; end if;
 -- No external uploader may publish an object after the frozen manifest.
 if p.publication_status='PUBLISHING' or (p.qr_status='PENDING' and p.qr_claim_expires_at>clock_timestamp()-interval '60 seconds')
   or exists(select 1 from public.property_revision_publications where property_id=p.id and status in ('PENDING','PUBLISHING'))
   or exists(select 1 from public.property_photos where property_id=p.id and (
      (upload_status='PENDING' and (upload_expires_at is null or upload_expires_at>clock_timestamp()))
      or (finalization_claim_token is not null and (finalization_claimed_at is null or finalization_claimed_at>clock_timestamp()-interval '30 minutes'))
      or (cleanup_claim_token is not null and (cleanup_claimed_at is null or cleanup_claimed_at>clock_timestamp()-interval '30 minutes')))) then
   raise exception 'Property media work is active; finish or recover uploads before deleting' using errcode='55000'; end if;
 -- Snapshot job is inserted after all normal state transitions to preserve the
 -- existing pending-job mutation guards, within this same atomic transaction.
 j.id:=gen_random_uuid();
 insert into public.property_admin_deletion_jobs(id,property_id,property_code,property_name,owner_id,requested_by,reason,status,media_manifest,qr_manifest)
 values(j.id,p.id,p.property_code,p.property_name,p.owner_id,a,btrim(p_reason),'COMPLETED',public._property_delete_media_manifest(p.id),
   case when p.qr_token is not null then jsonb_build_object('token',p.qr_token,'objectKey',p.qr_object_key) end);
 counts:=public._property_deletion_snapshot_v1(j.id,p.id,'ORIGINAL');
 perform set_config('app.property_lifecycle_job',j.id::text,true);
 select count(*) into tenant_count from public.tenant_stays where property_id=p.id and status='ACTIVE';
 -- Cancel reservations explicitly before cancelling their joining requests.
 update public.bed_reservations set status='CANCELLED',cancelled_at=clock_timestamp(),updated_at=clock_timestamp() where property_id=p.id and status='RESERVED';
 insert into public.tenant_onboarding_events(onboarding_id,actor_id,event,detail)
 select id,a,'ADMIN_PROPERTY_DELETION',jsonb_build_object('deletionJobId',j.id,'previousStatus',status)
 from public.tenant_onboardings where property_id=p.id and status in ('DRAFT','PENDING','AWAITING_CONFIRMATION');
 update public.tenant_onboardings set status='CANCELLED',rejection_reason='ADMIN_PROPERTY_DELETION',reviewed_by=a,reviewed_at=clock_timestamp(),updated_at=clock_timestamp()
   where property_id=p.id and status in ('DRAFT','PENDING','AWAITING_CONFIRMATION');
 update public.tenant_transfer_requests set status='CANCELLED',execution_result=execution_result||jsonb_build_object('closureReason','ADMIN_PROPERTY_DELETION','deletionJobId',j.id),updated_at=clock_timestamp()
   where property_id=p.id and status in ('PENDING_TENANT','ACCEPTED','BLOCKED');
 update public.tenant_stay_conversion_requests set status='CANCELLED',execution_details=execution_details||jsonb_build_object('closureReason','ADMIN_PROPERTY_DELETION','deletionJobId',j.id),updated_at=clock_timestamp()
   where property_id=p.id and status in ('PENDING_TENANT','ACCEPTED','BLOCKED');
 insert into public.tenant_checkout_audit_events(checkout_request_id,property_id,stay_id,tenant_user_id,actor_id,event,previous_status,new_status,detail)
 select id,property_id,stay_id,tenant_user_id,a,'CANCELLED',status,'CANCELLED',jsonb_build_object('reason','ADMIN_PROPERTY_DELETION','deletionJobId',j.id)
 from public.tenant_checkout_requests where property_id=p.id and status in ('PENDING','DISPUTED');
 update public.tenant_checkout_requests set status='CANCELLED',cancelled_at=clock_timestamp(),updated_at=clock_timestamp()
   where property_id=p.id and status in ('PENDING','DISPUTED');
 insert into public.app_notifications(user_id,target_role,title,body,route,category,reference_type,reference_id)
 select distinct user_id,'TENANT','Property removed','Your stay at '||p.property_name||' has been closed because the property was removed by the administrator. Your account and payment history remain available.',
   '/tenant/stay-history','PROPERTY','property_deleted',j.id from public.tenant_stays where property_id=p.id and status='ACTIVE' and user_id is not null;
 insert into public.tenant_billing_events(property_id,stay_id,actor_id,event,detail)
 select p.id,id,a,'ADMIN_PROPERTY_DELETION',jsonb_build_object('deletionJobId',j.id,'actualCheckoutDate',today)
 from public.tenant_stays where property_id=p.id and status='ACTIVE';
 update public.tenant_bed_assignments set ended_at=clock_timestamp() where property_id=p.id and ended_at is null;
 update public.tenant_billing_agreements set status='CANCELLED',updated_by=a,updated_at=clock_timestamp() where property_id=p.id and status='ACTIVE';
 update public.tenant_stays set status='ENDED',ended_at=clock_timestamp(),actual_checkout_date=today,administrative_checkout_reason='ADMIN_PROPERTY_DELETION'
   where property_id=p.id and status='ACTIVE';
 insert into public.property_status_history(property_id,actor_user_id,action_type,previous_status,new_status,reason)
 values(p.id,a,'ADMIN_PERMANENTLY_DELETED',p.approval_status,'DELETED',btrim(p_reason));
 -- Historical references retain inventory labels and financial FKs; deleted_at
 -- excludes the property from existing operational selectors and authorization.
 update public.properties set deleted_at=clock_timestamp(),permanently_deleted_at=clock_timestamp(),listing_status='NOT_LISTED',publication_status='NOT_PUBLISHED' where id=p.id;
 final_counts:=public._property_deletion_snapshot_v1(j.id,p.id,'FINAL');
 if exists(select 1 from public.property_deletion_backup_rows original where original.job_id=j.id and original.phase='ORIGINAL'
   and original.table_name in ('tenant_rent_invoices','tenant_rent_payments','tenant_payment_allocations','tenant_payment_media')
   and not exists(select 1 from public.property_deletion_backup_rows final where final.job_id=j.id and final.phase='FINAL'
     and final.table_name=original.table_name and final.row_data=original.row_data)) then
   raise exception 'Financial preservation verification failed'; end if;
 if exists(select 1 from public.tenant_stays where property_id=p.id and status='ACTIVE')
   or exists(select 1 from public.tenant_bed_assignments where property_id=p.id and ended_at is null)
   or exists(select 1 from public.tenant_billing_agreements where property_id=p.id and status='ACTIVE') then raise exception 'Administrative closure verification failed'; end if;
 update public.property_admin_deletion_jobs set backup_status='VERIFIED',backup_counts=jsonb_build_object('original',counts,'final',final_counts),
   checked_out_tenants=tenant_count,database_completed_at=clock_timestamp(),status='PENDING_MEDIA_CLEANUP' where id=j.id returning * into j;
 insert into public.app_notifications(user_id,target_role,title,body,route,category,reference_type,reference_id)
 values(p.owner_id,'PG_OWNER','Property removed','Your property '||p.property_name||' has been permanently removed by the administrator. Active tenant stays have been closed, and historical financial records have been preserved.',
   '/owner/payment-history','PROPERTY','property_deleted',j.id);
 return jsonb_build_object('jobId',j.id,'propertyId',p.id,'status',j.status,'mediaManifest',j.media_manifest,'qrManifest',j.qr_manifest);
end $$;

create function public.service_complete_property_cleanup_v2(p_job_id uuid) returns void
language plpgsql security definer set search_path=pg_catalog,public as $$
begin
 if auth.role() is distinct from 'service_role' then raise exception 'Service authorization required' using errcode='42501'; end if;
 update public.property_admin_deletion_jobs set status='COMPLETED',completed_at=coalesce(completed_at,clock_timestamp())
 where id=p_job_id and database_completed_at is not null and backup_status='VERIFIED';
 if not found then raise exception 'Verified database deletion required' using errcode='55000'; end if;
end $$;

create function public.admin_deleted_properties_v2(p_offset integer default 0,p_limit integer default 20) returns jsonb
language plpgsql security definer set search_path=pg_catalog,public as $$
begin
 perform public._property_lifecycle_admin_v1();
 if p_offset<0 or p_limit not between 1 and 50 then raise exception 'Invalid pagination'; end if;
 return jsonb_build_object('totalCount',(select count(*) from public.property_admin_deletion_jobs where database_completed_at is not null),
 'items',coalesce((select jsonb_agg(to_jsonb(x)) from (select j.id,j.property_id,j.property_code,j.property_name,j.reason,j.database_completed_at,
 j.checked_out_tenants,j.backup_status,j.status,j.retain_until,u.full_name owner_name,a.full_name deleted_by
 from public.property_admin_deletion_jobs j left join public.profiles u on u.id=j.owner_id left join public.profiles a on a.id=j.requested_by
 where j.database_completed_at is not null order by j.database_completed_at desc,j.id desc limit p_limit offset p_offset) x),'[]'));
end $$;
create function public.admin_property_backup_v2(p_job_id uuid,p_offset integer default 0,p_limit integer default 20) returns jsonb
language plpgsql security definer set search_path=pg_catalog,public as $$
begin
 perform public._property_lifecycle_admin_v1();
 if p_offset<0 or p_limit not between 1 and 50 then raise exception 'Invalid pagination'; end if;
 return jsonb_build_object('totalCount',(select count(*) from public.property_deletion_backup_rows where job_id=p_job_id),
 'items',coalesce((select jsonb_agg(to_jsonb(x)) from (select id,phase,table_name,row_data from public.property_deletion_backup_rows
 where job_id=p_job_id order by id limit p_limit offset p_offset) x),'[]'));
end $$;

revoke all on function public.admin_archive_property_v1(uuid,text),public.admin_restore_property_v1(uuid,text),
 public.admin_property_delete_preview_v2(uuid),public.admin_delete_property_v2(uuid,text,text,boolean),
 public.admin_deleted_properties_v2(integer,integer),public.admin_property_backup_v2(uuid,integer,integer) from public,anon;
grant execute on function public.admin_archive_property_v1(uuid,text),public.admin_restore_property_v1(uuid,text),
 public.admin_property_delete_preview_v2(uuid),public.admin_delete_property_v2(uuid,text,text,boolean),
 public.admin_deleted_properties_v2(integer,integer),public.admin_property_backup_v2(uuid,integer,integer) to authenticated;
revoke all on function public.service_complete_property_cleanup_v2(uuid) from public,anon,authenticated;
grant execute on function public.service_complete_property_cleanup_v2(uuid) to service_role;


-- Existing read contracts extended without changing authorization or pagination.
create or replace function public.admin_list_property_revisions_v2(
  p_limit integer default 20,
  p_offset integer default 0,
  p_search text default null,
  p_status text default null,
  p_request_type text default null,
  p_city text default null,
  p_category text default null,
  p_location_status text default null,
  p_submitted_after timestamptz default null,
  p_submitted_before timestamptz default null
)
returns jsonb
language plpgsql
security definer
stable
set search_path = pg_catalog, public, auth
as $$
declare
  v_user_id uuid := auth.uid();
  v_result jsonb;
begin
  if v_user_id is null or coalesce(auth.jwt() ->> 'aal', '') <> 'aal2'
    or not exists (
      select 1
      from public.user_roles r
      join public.profiles profile on profile.id = r.user_id
      where r.user_id = v_user_id
        and r.role = 'SUPER_ADMIN'
        and profile.registration_status = 'COMPLETED'
        and profile.account_status = 'ACTIVE'
    ) then
    raise exception 'Active AAL2 Super Admin required' using errcode = '42501';
  end if;
  if p_limit is null or p_offset is null or p_limit not between 1 and 50 or p_offset < 0 then
    raise exception 'Invalid pagination' using errcode = '22023';
  end if;
  if p_status is not null and p_status not in (
    'DRAFT', 'PENDING_APPROVAL', 'UNDER_REVIEW', 'CORRECTIONS_REQUIRED',
    'RESUBMITTED', 'APPROVED', 'REJECTED', 'SUSPENDED', 'ARCHIVED'
  ) then
    raise exception 'Invalid property status' using errcode = '22023';
  end if;
  if p_request_type is not null
    and p_request_type not in ('NEW_PROPERTY', 'PROPERTY_UPDATE') then
    raise exception 'Invalid request type' using errcode = '22023';
  end if;
  if p_location_status is not null and p_location_status not in (
    'NOT_SUBMITTED', 'PENDING_VERIFICATION', 'VERIFIED',
    'CORRECTIONS_REQUIRED', 'REJECTED', 'REVERIFICATION_REQUIRED'
  ) then
    raise exception 'Invalid location status' using errcode = '22023';
  end if;
  if p_category is not null and p_category not in (
    'Men''s PG', 'Women''s PG', 'Co-living'
  ) then
    raise exception 'Invalid property category' using errcode = '22023';
  end if;
  if p_submitted_after is not null and p_submitted_before is not null
    and p_submitted_after >= p_submitted_before then
    raise exception 'Invalid submitted date range' using errcode = '22023';
  end if;

  with property_rows as (
    select
      p.id as property_id,
      coalesce(verification_request.submitted_at, revision.submitted_at, p.submitted_at, p.created_at) as sort_at,
      case
        when coalesce(p.marketplace_archived_at,p.deleted_at) is not null then 'ARCHIVED'
        when p.approval_status = 'SUSPENDED' then 'SUSPENDED'
        when revision.request_type = 'PROPERTY_UPDATE'
          and revision.status in (
            'PENDING_APPROVAL', 'UNDER_REVIEW', 'CORRECTIONS_REQUIRED', 'RESUBMITTED'
          ) then revision.status
        else coalesce(revision.status, p.approval_status)
      end as filter_status,
      revision.request_type,
      coalesce(verification_request.submitted_at, revision.submitted_at, p.submitted_at, p.created_at)
        as filter_submitted_at,
      coalesce(revision.snapshot ->> 'property_name', p.property_name) as filter_property_name,
      coalesce(revision.snapshot ->> 'property_category', p.property_category) as filter_category,
      coalesce(location.city, revision.snapshot -> 'location' ->> 'city') as filter_city,
      coalesce(location.locality, revision.snapshot -> 'location' ->> 'locality') as filter_locality,
      owner_profile.full_name as filter_owner_name,
      p.property_code,
      revision.id as revision_id,
      revision.revision_number,
      revision.submitted_at as revision_submitted_at,
      p.current_submission_version,
      coalesce(p.marketplace_archived_at,p.deleted_at) as deleted_at,
      p.submitted_at as property_submitted_at,
      coalesce(location.verification_status, 'NOT_SUBMITTED') as location_verification_status,
      owner_profile.mobile_number as owner_mobile,
      owner_auth.email as owner_email,
      verification_request.id as pending_request_id,
      verification_request.submission_version as pending_request_version,
      verification_request.review_status as pending_request_status,
      verification_request.submitted_at as pending_request_submitted_at,
      verification_request.review_reason as pending_request_review_reason,
      verification_request.correction_notes as pending_request_correction_notes
    from public.properties p
    left join lateral (
      select candidate.*
      from public.property_revisions candidate
      where candidate.property_id = p.id
      order by
        case
          when candidate.id = p.pending_revision_id then 0
          when candidate.request_type = 'PROPERTY_UPDATE'
            and candidate.status in (
              'PENDING_APPROVAL', 'UNDER_REVIEW', 'CORRECTIONS_REQUIRED', 'RESUBMITTED'
            ) then 1
          when candidate.id = p.approved_revision_id then 2
          when candidate.status <> 'DRAFT' then 3
          when candidate.id = p.draft_revision_id then 4
          else 5
        end,
        candidate.revision_number desc,
        candidate.created_at desc,
        candidate.id desc
      limit 1
    ) revision on true
    left join public.property_locations location on location.property_id = p.id
    left join lateral (
      select request.*
      from public.property_verification_requests request
      where request.property_id = p.id
        and request.review_status in (
          'PENDING_APPROVAL', 'UNDER_REVIEW', 'CORRECTIONS_REQUIRED', 'RESUBMITTED'
        )
      order by request.submitted_at desc, request.submission_version desc, request.id desc
      limit 1
    ) verification_request on true
    join public.profiles owner_profile on owner_profile.id = p.owner_id
    join auth.users owner_auth on owner_auth.id = p.owner_id
    where p.permanently_deleted_at is null
  ),
  filtered_rows as (
    select rows.*
    from property_rows rows
    where (p_status is null or rows.filter_status = p_status)
      and (p_request_type is null or rows.request_type = p_request_type)
      and (p_location_status is null or rows.location_verification_status = p_location_status)
      and (p_submitted_after is null or rows.filter_submitted_at >= p_submitted_after)
      and (p_submitted_before is null or rows.filter_submitted_at < p_submitted_before)
      and (p_city is null or rows.filter_city = p_city)
      and (p_category is null or rows.filter_category = p_category)
      and (p_search is null or concat_ws(
        ' ', rows.filter_property_name, rows.filter_category, rows.filter_city,
        rows.filter_locality, rows.filter_owner_name,
        rows.property_code
      ) ilike '%' || left(p_search, 100) || '%')
  ),
  page_rows as (
    select rows.*
    from filtered_rows rows
    order by rows.sort_at desc, rows.property_id
    limit p_limit offset p_offset
  )
  select jsonb_build_object(
    'items', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', rows.property_id,
        'revisionId', rows.revision_id,
        'propertyCode', rows.property_code,
        'propertyName', rows.filter_property_name,
        'propertyCategory', rows.filter_category,
        'requestType', rows.request_type,
        'revisionNumber', coalesce(rows.revision_number, rows.current_submission_version),
        'submissionVersion', coalesce(rows.revision_number, rows.current_submission_version),
        'approvalStatus', rows.filter_status,
        'archivedAt', rows.deleted_at,
        'submittedAt', coalesce(
          rows.pending_request_submitted_at,
          rows.revision_submitted_at,
          rows.property_submitted_at
        ),
        'ownerName', rows.filter_owner_name,
        'ownerMobile', rows.owner_mobile,
        'ownerEmail', rows.owner_email,
        'location', jsonb_build_object(
          'city', rows.filter_city,
          'locality', rows.filter_locality,
          'verificationStatus', rows.location_verification_status
        ),
        'photoCount', (
          select count(*) from public.property_photos photo
          where photo.property_id = rows.property_id and photo.upload_status = 'VERIFIED'
        ),
        'photos', coalesce((
          select jsonb_agg(jsonb_build_object(
            'id', photo.id,
            'mediaUrl', photo.media_url,
            'sortOrder', revision_photo.sort_order,
            'isCover', revision_photo.is_cover,
            'uploadStatus', photo.upload_status
          ) order by revision_photo.sort_order, revision_photo.photo_id)
          from public.property_revision_photos revision_photo
          join public.property_photos photo on photo.id = revision_photo.photo_id
          where revision_photo.revision_id = rows.revision_id
            and revision_photo.is_cover
            and photo.upload_status = 'VERIFIED'
        ), '[]'::jsonb),
        'amenities', '[]'::jsonb,
        'reviewHistory', '[]'::jsonb,
        'revisionHistoryCount', (
          select count(*) from public.property_revisions history
          where history.property_id = rows.property_id
        ),
        'verificationRequestCount', (
          select count(*) from public.property_verification_requests request
          where request.property_id = rows.property_id
        ),
        'pendingVerificationRequest', case when rows.pending_request_id is null then null
          else jsonb_build_object(
            'id', rows.pending_request_id,
            'submissionVersion', rows.pending_request_version,
            'reviewStatus', rows.pending_request_status,
            'submittedAt', rows.pending_request_submitted_at,
            'reviewReason', rows.pending_request_review_reason,
            'correctionNotes', rows.pending_request_correction_notes
          ) end
      ) order by rows.sort_at desc, rows.property_id)
      from page_rows rows
    ), '[]'::jsonb),
    'totalCount', (select count(*) from filtered_rows)
  ) into v_result;

  return coalesce(v_result, jsonb_build_object('items', '[]'::jsonb, 'totalCount', 0));
end;
$$;
create or replace function public._tenant_property(p_id uuid,p_owner boolean default false) returns void
language plpgsql security definer set search_path=pg_catalog,public,auth as $$
begin
 -- QR path (p_owner=false): property must also be published and not suspended.
 -- Manual path (p_owner=true): publication not required; owner controls their property.
 perform 1 from public.properties p where p.id=p_id and p.deleted_at is null and p.marketplace_archived_at is null and p.approval_status='APPROVED'
 and (p_owner or (p.listing_status='PUBLISHED' and p.publication_status='PUBLISHED'))
 and not exists(select 1 from public.property_admin_deletion_jobs j where j.property_id=p.id)
 and exists(select 1 from public.profiles u join public.user_roles r on r.user_id=u.id where u.id=p.owner_id and u.account_status='ACTIVE' and u.registration_status='COMPLETED' and r.role='OWNER')
 and (not p_owner or (p.owner_id=auth.uid() and public._tenant_actor('OWNER'))) for update;
 if not found then raise exception 'This PG is currently unavailable for joining' using errcode='42501'; end if;
end $$;
create or replace function public.tenant_current_stay_v1()
returns jsonb
language plpgsql
stable
security definer
set search_path=pg_catalog,public,auth
as $$
begin
  if auth.uid() is null or public._tenant_actor('TENANT') is distinct from true then raise exception 'Active tenant account required' using errcode='42501'; end if;
  return coalesce((
    select to_jsonb(q) from (
      select s.*,p.property_name,p.property_category,
        l.complete_address,l.city,l.locality,
        ba.bed_id,b.code bed_code,r.room_number,r.floor_id,f.name floor_name
      from public.tenant_stays s
      join public.properties p on p.id=s.property_id
      left join public.property_locations l on l.property_id=p.id
      left join public.tenant_bed_assignments ba on ba.stay_id=s.id and ba.ended_at is null
      left join public.property_beds b on b.id=ba.bed_id
      left join public.property_rooms r on r.id=b.room_id
      left join public.property_floors f on f.id=r.floor_id
      where s.user_id=auth.uid() and s.status='ACTIVE' and p.permanently_deleted_at is null
      limit 1
    ) q
  ),'null'::jsonb);
end
$$;
create or replace function public.tenant_stay_history_v1(p_offset integer default 0,p_limit integer default 20)
returns jsonb
language plpgsql
stable
security definer
set search_path=pg_catalog,public,auth
as $$
begin
  if auth.uid() is null or public._tenant_actor('TENANT') is distinct from true then raise exception 'Active tenant account required' using errcode='42501'; end if;
  if p_offset is null or p_limit is null or p_offset<0 or p_limit<1 or p_limit>50 then raise exception 'Invalid pagination'; end if;
  return (
    with scoped as (
      select s.*,p.property_name,p.property_code,p.permanently_deleted_at as property_removed_at,p.property_category,l.complete_address,l.city,l.locality,
        ba.bed_id,b.code bed_code,r.room_number,r.floor_id,f.name floor_name,
        c.requested_checkout_date,c.status checkout_status,c.rejection_reason
      from public.tenant_stays s
      join public.properties p on p.id=s.property_id
      left join public.property_locations l on l.property_id=p.id
      left join lateral (
        select assignment.id,assignment.bed_id
        from public.tenant_bed_assignments assignment
        where assignment.stay_id=s.id and assignment.property_id=s.property_id
        order by assignment.started_at desc,assignment.id desc
        limit 1
      ) ba on true
      left join public.property_beds b on b.id=ba.bed_id
      left join public.property_rooms r on r.id=b.room_id
      left join public.property_floors f on f.id=r.floor_id
      left join lateral (
        select * from public.tenant_checkout_requests c
        where c.stay_id=s.id and c.property_id=s.property_id
        order by c.submitted_at desc,c.id desc limit 1
      ) c on true
      where s.user_id=auth.uid()
    )
    select jsonb_build_object(
      'totalCount',(select count(*) from scoped),
      'items',coalesce((select jsonb_agg(row_to_json(q) order by joining_date desc,id)
        from (select * from scoped order by joining_date desc,id desc limit p_limit offset p_offset) q),'[]'::jsonb)
    )
  );
end $$;
create or replace view public._bed_availability_v1 as
with state as (
 select b.*, timezone('Asia/Kolkata',now())::date as availability_as_of,
   a.id as current_assignment_id,s.id as current_stay_id,o.full_name as occupant_name,
   s.stay_type as occupant_stay_type,s.joining_date as occupant_joining_date,
   s.planned_checkout,s.days as occupant_days,s.stay_type_effective_date,
   a.id is not null as has_assignment,
   a.id is not null and s.id is null as assignment_conflict,
   rs.next_date as next_reservation_date,coalesce(rs.reservations,0) as reservation_count,
   coalesce(rs.reserved_today,false) as reservation_active_today,
   b.archived_at is null and r.archived_at is null and f.archived_at is null and f.active
     and sh.archived_at is null and sh.active and r.status='ACTIVE'
     and b.status not in ('INACTIVE','MAINTENANCE') as operational,
   case when a.id is not null or b.status='OCCUPIED' then 'OCCUPIED'
     when b.archived_at is not null or r.archived_at is not null or f.archived_at is not null or not f.active
       or sh.archived_at is not null or not sh.active or r.status='INACTIVE' or b.status='INACTIVE' then 'INACTIVE'
     when r.status='MAINTENANCE' or b.status='MAINTENANCE' then 'MAINTENANCE'
     when coalesce(rs.reserved_today,false) or b.status='RESERVED' then 'RESERVED'
     else 'AVAILABLE' end as occupancy_status
 from public._property_bed_pricing b
 join public.properties lifecycle_property on lifecycle_property.id=b.property_id and lifecycle_property.permanently_deleted_at is null
 join public.property_rooms r on r.id=b.room_id and r.property_id=b.property_id
 join public.property_floors f on f.id=b.floor_id and f.property_id=b.property_id
 join public.property_sharing_types sh on sh.id=b.sharing_type_id and sh.property_id=b.property_id
 left join lateral (select ba.* from public.tenant_bed_assignments ba
   where ba.bed_id=b.id and ba.property_id=b.property_id and ba.ended_at is null
   order by ba.started_at desc,ba.id limit 1) a on true
 left join public.tenant_stays s on s.id=a.stay_id and s.property_id=b.property_id and s.status='ACTIVE'
 left join public.tenant_onboardings o on o.id=s.onboarding_id and o.property_id=s.property_id
 left join lateral (select min(br.joining_date) filter(where br.joining_date>=timezone('Asia/Kolkata',now())::date) next_date,
   count(*) reservations,bool_or(daterange(br.joining_date,br.checkout_date,'[)') @> timezone('Asia/Kolkata',now())::date) reserved_today
   from public.bed_reservations br where br.bed_id=b.id and br.property_id=b.property_id and br.status='RESERVED') rs on true
), derived as (
 select state.*,
   operational and not has_assignment and status='AVAILABLE' and not reservation_active_today as available_now,
   operational and not has_assignment and status='AVAILABLE' and effective_daily_rent is not null
     and not public._bed_reservation_overlaps_v1(id,availability_as_of,availability_as_of+1,null) as daily_available_now,
   operational and not has_assignment and status='AVAILABLE' and effective_monthly_rent is not null
     and not public._bed_reservation_overlaps_v1(id,availability_as_of,null,null) as monthly_available_now,
   case
     when operational and has_assignment and occupant_stay_type='DAILY' and planned_checkout>=availability_as_of
       then public._bed_next_available_date_v1(id,planned_checkout)
     when operational and not has_assignment and status='AVAILABLE' and reservation_active_today
       then public._bed_next_available_date_v1(id,availability_as_of)
   end as expected_availability_date,
   case when occupant_stay_type='DAILY' then greatest(0,availability_as_of-planned_checkout) else 0 end as checkout_overdue_days,
   occupant_stay_type='DAILY' and planned_checkout=availability_as_of as checkout_due_today,
   case when occupant_stay_type='DAILY' then greatest(0,least(planned_checkout-coalesce(stay_type_effective_date,occupant_joining_date),availability_as_of-coalesce(stay_type_effective_date,occupant_joining_date))) end as completed_days,
   case when occupant_stay_type='DAILY' then greatest(0,planned_checkout-availability_as_of) end as remaining_days,
   assignment_conflict
     or (has_assignment and public._bed_reservation_overlaps_v1(id,coalesce(stay_type_effective_date,occupant_joining_date),
       case when occupant_stay_type='DAILY' then planned_checkout end,null))
     or (has_assignment and occupant_stay_type='DAILY' and planned_checkout<availability_as_of
       and public._bed_reservation_overlaps_v1(id,availability_as_of,null,null))
     or (reservation_count>0 and not operational) as reservation_conflict
 from state
)
select derived.* from derived;


-- Dedicated financial selector: removed references never enter operational menus.
create function public.owner_financial_properties_v2(p_offset integer default 0,p_limit integer default 20,p_property_id uuid default null) returns jsonb
language plpgsql stable security definer set search_path=pg_catalog,public as $$
begin
 if not public._tenant_actor('OWNER') then raise exception 'Active owner required' using errcode='42501'; end if;
 if p_offset<0 or p_limit not between 1 and 50 then raise exception 'Invalid pagination'; end if;
 return (with scoped as (select p.id,p.property_name,p.property_code,p.permanently_deleted_at from public.properties p
   where p.owner_id=auth.uid() and (p_property_id is null or p.id=p_property_id)
   and (p.approval_status='APPROVED' and p.deleted_at is null or exists(select 1 from public.tenant_stays s where s.property_id=p.id)))
   select jsonb_build_object('totalCount',(select count(*) from scoped),'items',coalesce((select jsonb_agg(to_jsonb(x))
   from (select id,property_name||case when permanently_deleted_at is not null then ' (Property Removed)' else '' end as "propertyName",
   property_code as "propertyCode",'APPROVED'::text as "approvalStatus" from scoped order by property_name,id limit p_limit offset p_offset) x),'[]')));
end $$;
revoke all on function public.owner_financial_properties_v2(integer,integer,uuid) from public,anon;
grant execute on function public.owner_financial_properties_v2(integer,integer,uuid) to authenticated;

notify pgrst,'reload schema';
commit;
