-- Phase 5 M31: private payment proof media and secure owner RPC contracts.

create table public.tenant_payment_media (
  id uuid primary key default gen_random_uuid(),
  property_id uuid not null,
  stay_id uuid not null,
  -- Explicit request identity: one UUID per upload attempt, MIME-independent
  request_key uuid not null,
  payment_id uuid references public.tenant_rent_payments(id),
  bucket text not null check(bucket='pgbuddy-payment-private'),
  upload_key text not null unique,
  object_key text not null unique,
  filename text not null check(char_length(filename)<=120),
  mime text not null check(mime in ('image/jpeg','image/png','image/webp')),
  bytes integer not null check(bytes>0 and bytes<=5242880),
  sha256 text not null check(sha256 ~ '^[0-9a-f]{64}$'),
  status text not null default 'PENDING'
    check(status in ('PENDING','FINALIZING','VERIFIED','FAILED','DELETING','DELETED')),
  upload_expires_at timestamptz not null,
  finalization_token uuid,
  finalization_expires_at timestamptz,
  cleanup_token uuid,
  cleanup_expires_at timestamptz,
  cleanup_previous_status text,
  cleanup_attempts integer not null default 0 check(cleanup_attempts>=0),
  created_by uuid not null references public.profiles(id),
  created_at timestamptz not null default now(),
  verified_at timestamptz,
  deleted_at timestamptz,
  -- Persistent record of when the staging upload object was deleted
  staging_deleted_at timestamptz,
  foreign key(stay_id,property_id) references public.tenant_stays(id,property_id)
);
-- Unique request identity scoped to stay: one record per (stay, request_key)
create unique index tenant_payment_media_request_key on public.tenant_payment_media(stay_id,request_key);
create index tenant_payment_media_cleanup on public.tenant_payment_media(upload_expires_at,status);
create index tenant_payment_media_payment on public.tenant_payment_media(payment_id) where payment_id is not null;
create unique index tenant_payment_media_one_payment on public.tenant_payment_media(payment_id) where payment_id is not null;

alter table public.tenant_rent_payments
  add constraint tenant_rent_payments_media_fk foreign key(media_id) references public.tenant_payment_media(id);

-- BEFORE trigger: verify proof is VERIFIED, matches property/stay, and has no existing payment link
create function public._rent_payment_media_guard() returns trigger language plpgsql set search_path='' as $$
declare v_m public.tenant_payment_media%rowtype;
begin
  if new.media_id is not null then
    -- Acquire row lock to prevent race with cleanup
    select * into v_m from public.tenant_payment_media where id=new.media_id for update;
    if not found or v_m.status<>'VERIFIED'
      or v_m.property_id<>new.property_id or v_m.stay_id<>new.stay_id
      then raise exception 'Payment proof is not verified for this stay'; end if;
      if v_m.created_by<>auth.uid()
       or not public._rent_owner_authorized_actor(v_m.property_id,auth.uid())
       then raise exception 'Payment proof creator or owner authorization required'; end if;
    -- Reject if already linked to a different payment
    if v_m.payment_id is not null
      then raise exception 'Payment proof is already linked to another payment'; end if;
  end if;
  return new;
end $$;
create trigger tenant_rent_payment_media_guard before insert or update of media_id on public.tenant_rent_payments
  for each row execute function public._rent_payment_media_guard();

-- AFTER trigger: atomically link the media record to the new payment
create function public._rent_payment_media_link() returns trigger language plpgsql set search_path='' as $$
begin
  if new.media_id is not null then
    -- Row already locked by the BEFORE trigger; update only if still unlinked
    update public.tenant_payment_media set payment_id=new.id
      where id=new.media_id and payment_id is null and status='VERIFIED';
    if not found then raise exception 'Payment proof is already linked'; end if;
  end if;
  return new;
end $$;
create trigger tenant_rent_payment_media_link after insert or update of media_id on public.tenant_rent_payments
  for each row execute function public._rent_payment_media_link();

alter table public.tenant_payment_media enable row level security;
revoke all on public.tenant_payment_media from public,anon,authenticated;
create policy rent_media_owner on public.tenant_payment_media for select to authenticated
  using(public._rent_owner_authorized(property_id));

create function public._rent_owner_authorized_actor(p_property_id uuid,p_actor uuid) returns boolean
language sql stable security definer set search_path='' as $$
  select p_actor is not null and exists(
    select 1 from public.properties p join public.owner_profiles op on op.user_id=p.owner_id
    join public.profiles pr on pr.id=p_actor join public.user_roles r on r.user_id=p_actor and r.role='OWNER'
    where p.id=p_property_id and p.owner_id=p_actor and op.user_id=p_actor
      and pr.account_status='ACTIVE' and pr.registration_status='COMPLETED'
  )
$$;
revoke all on function public._rent_owner_authorized_actor(uuid,uuid) from public,anon,authenticated;

create function public.service_rent_payment_media_reserve_v1(
  p_actor uuid,p_stay uuid,p_request_key uuid,p_filename text,p_mime text,p_bytes integer,p_sha256 text,p_bucket text
) returns jsonb language plpgsql security definer set search_path='' as $$
declare v_property uuid; v_id uuid; v_upload text; v_object text; v_existing public.tenant_payment_media%rowtype;
v_pending_count integer;
begin
  -- Explicit bucket validation before any DB work
  if p_bucket is null or p_bucket<>'pgbuddy-payment-private'
    then raise exception 'Invalid or missing bucket'; end if;
  select property_id into v_property from public.tenant_stays where id=p_stay;
  if not found or not public._rent_owner_authorized_actor(v_property,p_actor)
    then raise exception 'Owner access required' using errcode='42501'; end if;
  if p_request_key is null
    or p_mime is null or p_mime not in ('image/jpeg','image/png','image/webp')
    or p_bytes is null or p_bytes not between 1 and 5242880
    or p_sha256 is null or p_sha256 !~ '^[0-9a-f]{64}$'
    or p_filename is null or char_length(btrim(p_filename)) not between 1 and 120
    then raise exception 'Invalid payment proof'; end if;
  -- Keys are MIME-independent: derived from request_key UUID only, not extension
  v_upload:=concat('payment-proofs/',v_property::text,'/',p_stay::text,'/',p_request_key::text,'/uploads/',p_request_key::text);
  v_object:=concat('payment-proofs/',v_property::text,'/',p_stay::text,'/',p_request_key::text,'/verified/',p_request_key::text);
  -- Idempotency: look up by (stay_id, request_key) — MIME-independent
  select * into v_existing from public.tenant_payment_media
    where stay_id=p_stay and request_key=p_request_key for update;
  if found then
    -- Reject mismatched metadata on retry
    if v_existing.created_by<>p_actor or v_existing.bucket<>p_bucket
      or v_existing.filename<>btrim(p_filename) or v_existing.mime<>p_mime
      or v_existing.bytes<>p_bytes or v_existing.sha256<>p_sha256
      then raise exception 'Request key was already used for different payment proof metadata'; end if;
    return to_jsonb(v_existing);
  end if;
  -- Serialize per-owner reservation limits. The profile row is an existing
  -- lockable owner identity, avoiding a new table or a lock-free aggregate.
  perform 1 from public.profiles where id=p_actor for update;
  -- A concurrent identical reservation may have inserted while this transaction
  -- waited for the owner lock. Recover it before applying the pending limit.
  select * into v_existing from public.tenant_payment_media
    where stay_id=p_stay and request_key=p_request_key;
  if found then
    if v_existing.created_by<>p_actor or v_existing.bucket<>p_bucket
      or v_existing.filename<>btrim(p_filename) or v_existing.mime<>p_mime
      or v_existing.bytes<>p_bytes or v_existing.sha256<>p_sha256
      then raise exception 'Request key was already used for different payment proof metadata'; end if;
    return to_jsonb(v_existing);
  end if;
  select count(*) into v_pending_count
  from public.tenant_payment_media
  where created_by=p_actor
    and (
      (status='PENDING' and upload_expires_at>now())
      or (status='FINALIZING'
          and finalization_expires_at is not null
          and finalization_expires_at>now())
    );
  if v_pending_count>=20
    then raise exception 'Too many pending payment proofs'; end if;
  insert into public.tenant_payment_media(
    property_id,stay_id,request_key,bucket,upload_key,object_key,
    filename,mime,bytes,sha256,upload_expires_at,created_by
  ) values(
    v_property,p_stay,p_request_key,p_bucket,v_upload,v_object,
    btrim(p_filename),p_mime,p_bytes,p_sha256,now()+interval '5 minutes',p_actor
  )
  on conflict(stay_id,request_key) do nothing
  returning id into v_id;
  if v_id is null then
    -- Lost concurrent insert race; re-read and validate
    select * into v_existing from public.tenant_payment_media
      where stay_id=p_stay and request_key=p_request_key;
    if v_existing.created_by<>p_actor or v_existing.bucket<>p_bucket
      or v_existing.filename<>btrim(p_filename) or v_existing.mime<>p_mime
      or v_existing.bytes<>p_bytes or v_existing.sha256<>p_sha256
      then raise exception 'Request key was already used for different payment proof metadata'; end if;
    return to_jsonb(v_existing);
  end if;
  return (select to_jsonb(m) from public.tenant_payment_media m where id=v_id);
end $$;
revoke all on function public.service_rent_payment_media_reserve_v1(uuid,uuid,uuid,text,text,integer,text,text) from public,anon,authenticated;
grant execute on function public.service_rent_payment_media_reserve_v1(uuid,uuid,uuid,text,text,integer,text,text) to service_role;

create function public.service_rent_payment_media_confirm_v1(
  p_actor uuid,p_media uuid,p_action text,p_token uuid default null
) returns jsonb language plpgsql security definer set search_path='' as $$
declare v_media public.tenant_payment_media%rowtype;
begin
  select * into v_media from public.tenant_payment_media where id=p_media for update;
  if not found or not public._rent_owner_authorized_actor(v_media.property_id,p_actor)
    then raise exception 'Media not found or owner access required' using errcode='42501'; end if;
  if p_action='BEGIN' then
    if v_media.status='VERIFIED' then return to_jsonb(v_media); end if;
    if v_media.status='FINALIZING' and v_media.finalization_expires_at is not null
      and v_media.finalization_expires_at>now() then
      return jsonb_build_object('id',v_media.id,'status','FINALIZING','inProgress',true);
    end if;
    if v_media.status<>'PENDING' or v_media.upload_expires_at<=now()
      then raise exception 'Upload is not eligible for finalization'; end if;
    update public.tenant_payment_media set status='FINALIZING',finalization_token=gen_random_uuid(),
      finalization_expires_at=now()+interval '2 minutes' where id=p_media returning * into v_media;
  elsif p_action='COMPLETE' then
    if p_token is null or v_media.status<>'FINALIZING'
      or v_media.finalization_token is distinct from p_token
      or v_media.finalization_expires_at is null or v_media.finalization_expires_at<=now()
      then raise exception 'Finalization lease expired'; end if;
    update public.tenant_payment_media set status='VERIFIED',verified_at=now(),
      finalization_token=null,finalization_expires_at=null where id=p_media returning * into v_media;
  elsif p_action='RETRY' then
    if p_token is not null and v_media.status='FINALIZING'
      and v_media.finalization_token is not distinct from p_token
      then update public.tenant_payment_media set status='PENDING',
        finalization_token=null,finalization_expires_at=null where id=p_media returning * into v_media;
    end if;
  else raise exception 'Invalid media action'; end if;
  return to_jsonb(v_media);
end $$;
revoke all on function public.service_rent_payment_media_confirm_v1(uuid,uuid,text,uuid) from public,anon,authenticated;
grant execute on function public.service_rent_payment_media_confirm_v1(uuid,uuid,text,uuid) to service_role;

create function public.service_rent_payment_media_read_v1(p_actor uuid,p_media uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare v_media public.tenant_payment_media%rowtype;
begin
  select * into v_media from public.tenant_payment_media where id=p_media;
  if not found or v_media.status<>'VERIFIED'
    or not public._rent_owner_authorized_actor(v_media.property_id,p_actor)
    then raise exception 'Payment proof unavailable or owner access required' using errcode='42501'; end if;
  return to_jsonb(v_media);
end $$;
revoke all on function public.service_rent_payment_media_read_v1(uuid,uuid) from public,anon,authenticated;
grant execute on function public.service_rent_payment_media_read_v1(uuid,uuid) to service_role;

create function public.service_rent_payment_media_cleanup_v1(
  p_actor uuid,p_media uuid,p_action text,p_token uuid default null
) returns jsonb language plpgsql security definer set search_path='' as $$
declare v_media public.tenant_payment_media%rowtype;
begin
  select * into v_media from public.tenant_payment_media where id=p_media for update;
  if not found or not public._rent_owner_authorized_actor(v_media.property_id,p_actor)
    then raise exception 'Media not found or owner access required' using errcode='42501'; end if;
  if p_action='CLAIM' then
    -- Block if a full-delete lease is still active
    if v_media.status='DELETING' and v_media.cleanup_expires_at is not null
      and v_media.cleanup_expires_at>now()
      then raise exception 'Cleanup already in progress'; end if;
    if v_media.status='VERIFIED' and v_media.cleanup_token is not null
      and (v_media.cleanup_expires_at is null or v_media.cleanup_expires_at>now())
      then raise exception 'Staging cleanup already in progress'; end if;
    -- Full cleanup cannot begin until the original signed upload URL has
    -- expired, plus a safety margin for browser/CDN/R2 clock differences.
    if v_media.upload_expires_at>now()-interval '30 seconds'
      then raise exception 'Upload URL has not yet expired; retry after expiry'; end if;
    -- Never delete a verified proof that is linked to a recorded or reversed payment
    if v_media.status='VERIFIED' and v_media.payment_id is not null
      then raise exception 'Media is not eligible for cleanup'; end if;
    if not (
      (v_media.status='PENDING' and v_media.upload_expires_at<=now())
      or (v_media.status='FINALIZING'
          and v_media.finalization_expires_at is not null
          and v_media.finalization_expires_at<=now())
      or v_media.status='FAILED'
      or (v_media.status='VERIFIED' and v_media.payment_id is null
          and v_media.verified_at is not null
          and v_media.verified_at<now()-interval '30 days')
      or (v_media.status='DELETING'
          and (v_media.cleanup_expires_at is null or v_media.cleanup_expires_at<=now()))
    ) then raise exception 'Media is not eligible for cleanup'; end if;
    update public.tenant_payment_media set status='DELETING',
      cleanup_previous_status=case when v_media.status='DELETING'
        then v_media.cleanup_previous_status else v_media.status end,
      cleanup_token=gen_random_uuid(),
      cleanup_expires_at=now()+interval '2 minutes',
      cleanup_attempts=cleanup_attempts+1
      where id=p_media returning * into v_media;
  elsif p_action='COMPLETE' then
    if p_token is null or v_media.status<>'DELETING'
      or v_media.cleanup_token is distinct from p_token
      or v_media.cleanup_expires_at is null or v_media.cleanup_expires_at<=now()
      then raise exception 'Cleanup lease expired'; end if;
    update public.tenant_payment_media set status='DELETED',deleted_at=now(),
      cleanup_token=null,cleanup_expires_at=null,cleanup_previous_status=null
      where id=p_media returning * into v_media;
  elsif p_action='RETRY' then
    if p_token is null or v_media.status<>'DELETING'
      or v_media.cleanup_token is distinct from p_token
      then raise exception 'Cleanup lease does not match'; end if;
    -- Do not restore to a usable state after potentially destructive partial cleanup
    update public.tenant_payment_media set status='FAILED',
      cleanup_token=null,cleanup_expires_at=null,cleanup_previous_status=null
      where id=p_media returning * into v_media;
  elsif p_action='STAGING_CLAIM' then
    -- Only allowed after the original upload URL has expired (plus 30s safety margin)
    -- and only when no full-delete lease is active
    if v_media.status<>'VERIFIED'
      then raise exception 'Staging cleanup not available'; end if;
    if v_media.upload_expires_at>now()-interval '30 seconds'
      then raise exception 'Upload URL has not yet expired; retry after expiry'; end if;
    if v_media.staging_deleted_at is not null
      then raise exception 'Staging object already deleted'; end if;
    if v_media.cleanup_token is not null
      and (v_media.cleanup_expires_at is null or v_media.cleanup_expires_at>now())
      then raise exception 'Cleanup already in progress'; end if;
    update public.tenant_payment_media set
      cleanup_token=gen_random_uuid(),
      cleanup_expires_at=now()+interval '2 minutes',
      cleanup_attempts=cleanup_attempts+1
      where id=p_media returning * into v_media;
  elsif p_action='STAGING_COMPLETE' then
    if p_token is null or v_media.status<>'VERIFIED'
      or v_media.cleanup_token is distinct from p_token
      or v_media.cleanup_expires_at is null or v_media.cleanup_expires_at<=now()
      then raise exception 'Staging cleanup lease expired'; end if;
    update public.tenant_payment_media set
      cleanup_token=null,cleanup_expires_at=null,
      staging_deleted_at=now()
      where id=p_media returning * into v_media;
  elsif p_action='STAGING_RETRY' then
    if p_token is null or v_media.status<>'VERIFIED'
      or v_media.cleanup_token is distinct from p_token
      then raise exception 'Staging cleanup lease does not match'; end if;
    update public.tenant_payment_media set cleanup_token=null,cleanup_expires_at=null
      where id=p_media returning * into v_media;
  else raise exception 'Invalid cleanup action'; end if;
  return to_jsonb(v_media);
end $$;
revoke all on function public.service_rent_payment_media_cleanup_v1(uuid,uuid,text,uuid) from public,anon,authenticated;
grant execute on function public.service_rent_payment_media_cleanup_v1(uuid,uuid,text,uuid) to service_role;

-- Service-only bounded discovery of eligible abandoned payment media.
-- Returns up to p_limit rows eligible for cleanup without performing any deletion.
-- Covers: expired pending uploads, expired finalization, failed uploads,
--         abandoned verified proofs after 30-day retention, interrupted deletion attempts.
-- Never returns verified proofs linked to recorded or reversed payments.
create function public.service_rent_payment_media_discover_cleanup_v1(
  p_property_id uuid, p_limit integer default 50
) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare v_today timestamptz:=now();
begin
  if auth.role() IS DISTINCT FROM 'service_role'
    then raise exception 'Service role required' using errcode='42501'; end if;
  if p_limit is null or p_limit not between 1 and 200
    then raise exception 'Invalid limit'; end if;
  return (
    select coalesce(jsonb_agg(jsonb_build_object(
      'id',m.id,'stay_id',m.stay_id,'property_id',m.property_id,
      'status',m.status,'upload_key',m.upload_key,'object_key',m.object_key,
      'cleanup_action',case
        when m.status='VERIFIED' and m.staging_deleted_at is null
          and m.upload_expires_at<=v_today-interval '30 seconds'
          then 'STAGING_ONLY' else 'FULL' end,
      'cleanup_previous_status',m.cleanup_previous_status,
      'upload_expires_at',m.upload_expires_at,'verified_at',m.verified_at,
      'cleanup_attempts',m.cleanup_attempts,
      'staging_deleted_at',m.staging_deleted_at
    )),'[]'::jsonb)
    from (
      select m.* from public.tenant_payment_media m
      where (p_property_id is null or m.property_id=p_property_id)
        and (
            -- Staging-only cleanup: verified media, including linked payment proofs.
            (m.status='VERIFIED' and m.staging_deleted_at is null
              and m.upload_expires_at<=v_today-interval '30 seconds')
            -- Expired pending upload
            or (m.status='PENDING'
              and m.upload_expires_at<=v_today-interval '30 seconds')
          -- Expired finalization attempt
          or (m.status='FINALIZING'
              and m.finalization_expires_at is not null
                and m.finalization_expires_at<=v_today
                and m.upload_expires_at<=v_today-interval '30 seconds')
          -- Explicitly failed
            or (m.status='FAILED'
                and m.upload_expires_at<=v_today-interval '30 seconds')
          -- Abandoned verified proof past 30-day retention, not linked to any payment
          or (m.status='VERIFIED' and m.payment_id is null
              and m.verified_at is not null
                and m.verified_at<v_today-interval '30 days'
                and m.staging_deleted_at is not null
                and m.upload_expires_at<=v_today-interval '30 seconds')
          -- Interrupted deletion (lease expired)
          or (m.status='DELETING'
                and (m.cleanup_expires_at is null or m.cleanup_expires_at<=v_today)
                and m.upload_expires_at<=v_today-interval '30 seconds')
        )
          -- Linked verified proofs are returned only for staging-only cleanup.
          and not (m.status='VERIFIED' and m.payment_id is not null
            and (m.staging_deleted_at is not null
              or m.upload_expires_at>v_today-interval '30 seconds'))
      order by m.upload_expires_at, m.id
      limit p_limit
    ) m
  );
end $$;
revoke all on function public.service_rent_payment_media_discover_cleanup_v1(uuid,integer) from public,anon,authenticated;
grant execute on function public.service_rent_payment_media_discover_cleanup_v1(uuid,integer) to service_role;
