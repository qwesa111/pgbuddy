begin;
-- M27. No hosted execution is implied. Requires reconciled M1-M26.
alter table public.property_beds add constraint property_beds_id_property_unique unique(id,property_id);
create table public.tenant_onboardings (
  id uuid primary key default gen_random_uuid(), property_id uuid not null references public.properties(id),
  created_by uuid not null references public.profiles(id), user_id uuid references public.profiles(id),
  source text not null check(source in ('MANUAL','QR')), request_key uuid not null,
  status text not null default 'DRAFT' check(status in ('DRAFT','PENDING','AWAITING_CONFIRMATION','APPROVED','REJECTED','CANCELLED')),
  full_name text not null default '', email text not null default '', mobile text not null default '', alternate_mobile text,
  joining_date date, stay_type text check(stay_type in ('MONTHLY','DAILY')), days integer check(days between 1 and 3650),
  preferred_bed_id uuid, requested_terms jsonb, proposed_terms jsonb,
  proposal_version integer not null default 0, accepted_version integer, acknowledged_at timestamptz,
  consent_at timestamptz, consent_version text, reviewed_by uuid references public.profiles(id), reviewed_at timestamptz, rejection_reason text,
  claim_hash text, claim_expires_at timestamptz, claimed_at timestamptz,
  created_at timestamptz not null default now(), updated_at timestamptz not null default now(), submitted_at timestamptz,
  unique(created_by,request_key), unique(id,property_id),
  foreign key(preferred_bed_id,property_id) references public.property_beds(id,property_id),
  check(length(full_name)<=160 and length(email)<=254 and length(mobile)<=16 and length(alternate_mobile)<=16),
  check(length(rejection_reason)<=2000), check(source <> 'QR' or user_id is not null)
);
create index tenant_onboardings_owner_page on public.tenant_onboardings(property_id,status,created_at desc,id);
create index tenant_onboardings_user_page on public.tenant_onboardings(user_id,created_at desc,id);
create unique index tenant_onboardings_open_qr on public.tenant_onboardings(user_id,property_id)
  where source='QR' and status in ('DRAFT','PENDING','AWAITING_CONFIRMATION');

create table public.tenant_stays (
  id uuid primary key default gen_random_uuid(), onboarding_id uuid not null unique, property_id uuid not null,
  user_id uuid references public.profiles(id), status text not null default 'ACTIVE' check(status in ('ACTIVE','ENDED')),
  joining_date date not null, planned_checkout date, ended_at timestamptz,
  stay_type text not null check(stay_type in ('MONTHLY','DAILY')), days integer,
  base_rent numeric(12,2) not null check(base_rent>=0), agreed_rent numeric(12,2) not null check(agreed_rent>=0 and agreed_rent<=base_rent),
  discount numeric(12,2) generated always as (base_rent-agreed_rent) stored,
  security_deposit numeric(12,2) check(security_deposit>=0), pricing_source text not null,
  terms jsonb not null, created_by uuid not null references public.profiles(id), created_at timestamptz not null default now(),
  unique(id,property_id), foreign key(onboarding_id,property_id) references public.tenant_onboardings(id,property_id),
  check((stay_type='MONTHLY' and days is null and planned_checkout is null) or (stay_type='DAILY' and days between 1 and 3650 and planned_checkout=joining_date+days))
);
create unique index tenant_one_active_stay on public.tenant_stays(user_id) where status='ACTIVE' and user_id is not null;
create index tenant_stays_property_page on public.tenant_stays(property_id,status,created_at desc,id);
create table public.tenant_bed_assignments (
  id uuid primary key default gen_random_uuid(), stay_id uuid not null, property_id uuid not null, bed_id uuid not null,
  started_at timestamptz not null default now(), ended_at timestamptz, created_by uuid not null references public.profiles(id),
  foreign key(stay_id,property_id) references public.tenant_stays(id,property_id),
  foreign key(bed_id,property_id) references public.property_beds(id,property_id)
);
create unique index tenant_one_active_bed on public.tenant_bed_assignments(bed_id) where ended_at is null;
create unique index tenant_one_assignment_per_stay on public.tenant_bed_assignments(stay_id) where ended_at is null;
create table public.tenant_media (
  id uuid primary key default gen_random_uuid(), onboarding_id uuid not null, property_id uuid not null,
  category text not null check(category in ('DOCUMENT','PHOTO')), document_type text,
  document_description text check(length(document_description)<=200), capture_source text check(capture_source in ('CAMERA','UPLOAD')),
  bucket text not null, upload_key text not null unique, object_key text not null unique,
  filename text not null check(length(filename)<=120), mime text not null check(mime in ('image/jpeg','image/png','image/webp','application/pdf')),
  bytes integer not null check(bytes>0 and bytes<=10485760),
  status text not null default 'PENDING' check(status in ('PENDING','FINALIZING','VERIFIED','REMOVED','DELETING','DELETED','FAILED')),
  upload_expires_at timestamptz not null, finalization_token uuid, finalization_expires_at timestamptz,
  created_by uuid not null references public.profiles(id), created_at timestamptz not null default now(), verified_at timestamptz,
  removed_at timestamptz, delete_after timestamptz, deletion_token uuid, deleted_at timestamptz,
  foreign key(onboarding_id,property_id) references public.tenant_onboardings(id,property_id),
  check(category <> 'PHOTO' or (mime <> 'application/pdf' and capture_source is not null)),
  check(category <> 'DOCUMENT' or document_type in ('AADHAAR','PAN','DRIVING_LICENCE','VOTER_ID','PASSPORT','OTHER')),
  check(document_type is distinct from 'OTHER' or length(btrim(document_description))>0)
);
create index tenant_media_request on public.tenant_media(onboarding_id,status);
create index tenant_media_cleanup on public.tenant_media(delete_after) where status not in ('DELETED');
create table public.tenant_onboarding_events (
  id bigint generated always as identity primary key, onboarding_id uuid not null references public.tenant_onboardings(id),
  actor_id uuid references public.profiles(id), event text not null, detail jsonb not null default '{}', created_at timestamptz not null default now()
);
create index tenant_events_request on public.tenant_onboarding_events(onboarding_id,id desc);

-- Deny direct writes (including status/identity edits). All transitions are RPC-only.
alter table public.tenant_onboardings enable row level security;
alter table public.tenant_stays enable row level security;
alter table public.tenant_bed_assignments enable row level security;
alter table public.tenant_media enable row level security;
alter table public.tenant_onboarding_events enable row level security;
revoke all on public.tenant_onboardings,public.tenant_stays,public.tenant_bed_assignments,public.tenant_media,public.tenant_onboarding_events from public,anon,authenticated;

create function public._tenant_actor(p_role text default null) returns boolean
language sql stable security definer set search_path=pg_catalog,public,auth as $$
 select exists(select 1 from public.profiles p join public.user_roles r on r.user_id=p.id
 where p.id=auth.uid() and p.account_status='ACTIVE' and p.registration_status='COMPLETED' and (p_role is null or r.role=p_role))
$$;
create function public._tenant_can_read(p_id uuid) returns boolean
language sql stable security definer set search_path=pg_catalog,public,auth as $$
 select public._tenant_actor() and exists(select 1 from public.tenant_onboardings o join public.properties p on p.id=o.property_id
 where o.id=p_id and ((o.user_id=auth.uid() and public._tenant_actor('TENANT')) or (p.owner_id=auth.uid() and public._tenant_actor('OWNER'))))
$$;
create policy tenant_requests_read on public.tenant_onboardings for select to authenticated using(public._tenant_can_read(id));
create policy tenant_stays_read on public.tenant_stays for select to authenticated using(public._tenant_can_read(onboarding_id));
create policy tenant_media_read on public.tenant_media for select to authenticated using(public._tenant_can_read(onboarding_id));
create policy tenant_events_read on public.tenant_onboarding_events for select to authenticated using(public._tenant_can_read(onboarding_id));
create policy tenant_assignments_read on public.tenant_bed_assignments for select to authenticated
 using(exists(select 1 from public.tenant_stays s where s.id=stay_id and public._tenant_can_read(s.onboarding_id)));

create function public._tenant_property(p_id uuid,p_owner boolean default false) returns void
language plpgsql security definer set search_path=pg_catalog,public,auth as $$
begin
 -- QR path (p_owner=false): property must also be published and not suspended.
 -- Manual path (p_owner=true): publication not required; owner controls their property.
 perform 1 from public.properties p where p.id=p_id and p.deleted_at is null and p.approval_status='APPROVED'
 and (p_owner or (p.listing_status='PUBLISHED' and p.publication_status='PUBLISHED'))
 and not exists(select 1 from public.property_admin_deletion_jobs j where j.property_id=p.id)
 and exists(select 1 from public.profiles u join public.user_roles r on r.user_id=u.id where u.id=p.owner_id and u.account_status='ACTIVE' and u.registration_status='COMPLETED' and r.role='OWNER')
 and (not p_owner or (p.owner_id=auth.uid() and public._tenant_actor('OWNER'))) for update;
 if not found then raise exception 'This PG is currently unavailable for joining' using errcode='42501'; end if;
end $$;
create function public.tenant_onboarding_policy_v1() returns jsonb
language sql immutable set search_path=pg_catalog as $$
 select '{"imageBytes":5242880,"pdfBytes":10485760,"documentFiles":3,"photoFiles":1,"uploadSeconds":300,"consentVersion":"tenant-onboarding-v1"}'::jsonb
$$;
create function public.tenant_onboarding_draft_v1(p_request_key uuid,p_property_id uuid default null,p_qr_token text default null) returns jsonb
language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare v_property uuid; v_id uuid; v_source text;
begin
 if p_request_key is null or not public._tenant_actor() then raise exception 'Sign in with an active completed account' using errcode='42501'; end if;
 if p_qr_token is not null then
   if not public._tenant_actor('TENANT') then raise exception 'A tenant account is required' using errcode='42501'; end if;
   if not coalesce((public.resolve_public_property_qr_v1(p_qr_token)->>'available')::boolean,false) then raise exception 'Invalid QR code or PG unavailable'; end if;
   select id into v_property from public.properties where qr_token=p_qr_token and qr_status='READY'; v_source:='QR';
 else v_property:=p_property_id; v_source:='MANUAL'; end if;
 perform public._tenant_property(v_property,v_source='MANUAL');
 select id into v_id from public.tenant_onboardings where created_by=auth.uid() and request_key=p_request_key and property_id=v_property and source=v_source;
 if v_id is null and v_source='QR' then
   select id into v_id from public.tenant_onboardings where user_id=auth.uid() and property_id=v_property and source='QR' and status in ('DRAFT','PENDING','AWAITING_CONFIRMATION');
 end if;
 if v_id is null then
   if (select count(*) from public.tenant_onboardings where created_by=auth.uid() and status='DRAFT')>=20 then raise exception 'Too many unfinished onboarding drafts'; end if;
   insert into public.tenant_onboardings(property_id,created_by,user_id,source,request_key)
   values(v_property,auth.uid(),case when v_source='QR' then auth.uid() end,v_source,p_request_key) returning id into v_id;
 end if;
 return jsonb_build_object('id',v_id,'propertyId',v_property,'propertyName',(select property_name from public.properties where id=v_property),'policy',public.tenant_onboarding_policy_v1());
end $$;

-- Available inventory only. No tenant identifiers, notes, or occupied records are exposed.
create function public.tenant_onboarding_inventory_v1(p_id uuid,p_kind text,p_filters jsonb default '{}',p_offset integer default 0,p_limit integer default 30) returns jsonb
language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare v_property uuid; v_source text; v_result jsonb;
begin
 if not public._tenant_can_read(p_id) then raise exception 'Request not found or access denied' using errcode='42501'; end if;
 select property_id,source into v_property,v_source from public.tenant_onboardings where id=p_id;
 perform public._tenant_property(v_property,v_source='MANUAL');
 if p_kind not in ('sharing','floors','rooms','beds') or p_kind is null or p_limit is null or p_limit not between 1 and 50 or p_offset is null or p_offset<0 or length(p_filters::text)>2000 then raise exception 'Invalid inventory page'; end if;
 with available as (
 select b.* from public._property_bed_pricing b join public.property_rooms r on r.id=b.room_id
 join public.property_sharing_types s on s.id=b.sharing_type_id
 where b.property_id=v_property and b.effective_status='AVAILABLE' and b.archived_at is null and r.status='ACTIVE' and r.archived_at is null and s.active and s.archived_at is null
 and not exists(select 1 from public.tenant_bed_assignments a where a.bed_id=b.id and a.ended_at is null)
 and (nullif(p_filters->>'sharingId','') is null or b.sharing_type_id=(p_filters->>'sharingId')::uuid)
 and (nullif(p_filters->>'floorId','') is null or b.floor_id=(p_filters->>'floorId')::uuid)
 and (nullif(p_filters->>'roomId','') is null or b.room_id=(p_filters->>'roomId')::uuid)
 ), rows as (
 select distinct b.sharing_type_id id,b.sharing_name label,jsonb_build_object('id',b.sharing_type_id,'label',b.sharing_name,'capacity',s.capacity) data from available b join public.property_sharing_types s on s.id=b.sharing_type_id where p_kind='sharing'
 union all select distinct floor_id,floor_name,jsonb_build_object('id',floor_id,'label',floor_name) from available where p_kind='floors'
 union all select room_id,room_number,jsonb_build_object('id',room_id,'label',room_number,'ac',bool_or(ac),'available',count(*)) from available where p_kind='rooms' group by room_id,room_number
 union all select id,label,jsonb_build_object('id',id,'label',label,'monthly',effective_monthly_rent::text,'daily',effective_daily_rent::text,'deposit',effective_security_deposit::text) from available where p_kind='beds'
 ) select jsonb_build_object('total',(select count(*) from rows),'items',coalesce((select jsonb_agg(data order by label,id) from (select * from rows order by label,id limit p_limit offset p_offset) page),'[]'::jsonb)) into v_result;
 return v_result;
end $$;

create function public._tenant_terms(p_property uuid,p_bed uuid,p_terms jsonb,p_discount boolean) returns jsonb
language plpgsql security definer set search_path=pg_catalog,public as $$
declare b public._property_bed_pricing; v_base numeric(12,2); v_final numeric(12,2); v_days integer; v_date date; v_type text;
begin
 select * into b from public._property_bed_pricing where id=p_bed and property_id=p_property and archived_at is null and effective_status='AVAILABLE';
 if not found or exists(select 1 from public.tenant_bed_assignments where bed_id=p_bed and ended_at is null)
 or not exists(select 1 from public.property_rooms r join public.property_sharing_types s on s.id=r.sharing_type_id where r.id=b.room_id and r.status='ACTIVE' and r.archived_at is null and s.active and s.archived_at is null)
 then raise exception 'Selected bed is no longer available. Please select another available bed.'; end if;
 v_type:=p_terms->>'stayType'; v_date:=(p_terms->>'joiningDate')::date;
 if v_type is null or v_type not in ('MONTHLY','DAILY') or v_date is null then raise exception 'Joining date and stay type required'; end if;
 if v_type='DAILY' then v_days:=(p_terms->>'days')::integer; if v_days is null or v_days not between 1 and 3650 then raise exception 'Enter a positive whole number of days'; end if; end if;
 v_base:=case when v_type='DAILY' then b.effective_daily_rent else b.effective_monthly_rent end;
 if v_base is null then raise exception 'Rent not configured for this stay type'; end if;
 if not p_discount and p_terms ? 'agreedRent' and p_terms->>'agreedRent' is not null then raise exception 'Only the owner may grant discounts' using errcode='42501'; end if;
 v_final:=case when p_discount then coalesce(nullif(p_terms->>'agreedRent','')::numeric,v_base) else v_base end;
 if v_final<0 or v_final>v_base or v_final::text='NaN' then raise exception 'After-discount price must be between zero and the original rent'; end if;
 return jsonb_build_object('bedId',b.id,'bedLabel',b.label,'roomId',b.room_id,'roomNumber',b.room_number,'floorId',b.floor_id,'floorName',b.floor_name,'sharingId',b.sharing_type_id,'sharingName',b.sharing_name,
 'joiningDate',v_date,'stayType',v_type,'days',v_days,'plannedCheckout',case when v_type='DAILY' then v_date+v_days end,
 'baseRent',v_base::text,'agreedRent',v_final::text,'discount',(v_base-v_final)::text,'discountPercent',case when v_base>0 then round((v_base-v_final)/v_base*100,2)::text else '0' end,
 'totalRent',case when v_type='DAILY' then (v_final*v_days)::text else v_final::text end,'deposit',b.effective_security_deposit::text,'pricingSource',case when v_type='DAILY' then b.daily_source else b.monthly_source end);
end $$;
create function public.tenant_onboarding_quote_v1(p_id uuid,p_bed uuid,p_terms jsonb) returns jsonb
language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare o public.tenant_onboardings;
begin
 if not public._tenant_can_read(p_id) then raise exception 'Request not found or access denied' using errcode='42501'; end if;
 select * into o from public.tenant_onboardings where id=p_id; perform public._tenant_property(o.property_id,o.source='MANUAL');
 return public._tenant_terms(o.property_id,p_bed,p_terms,public._tenant_actor('OWNER'));
end $$;
create function public.tenant_onboarding_save_v1(p_id uuid,p_details jsonb,p_bed uuid,p_terms jsonb) returns jsonb
language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare o public.tenant_onboardings; v_terms jsonb; v_mobile text; v_alt text;
begin
 if not public._tenant_can_read(p_id) then raise exception 'Request not found or access denied' using errcode='42501'; end if;
 select * into o from public.tenant_onboardings where id=p_id;
 perform public._tenant_property(o.property_id,o.source='MANUAL');
 select * into o from public.tenant_onboardings where id=p_id for update;
 if o.status<>'DRAFT' or o.created_by<>auth.uid() then raise exception 'Only your editable draft can be changed'; end if;
 v_mobile:=regexp_replace(p_details->>'mobile','[^0-9]','','g');
 if length(v_mobile)=12 and left(v_mobile,2)='91' then v_mobile:=substring(v_mobile from 3); end if;
 v_alt:=nullif(regexp_replace(p_details->>'alternateMobile','[^0-9]','','g'),'');
 if length(v_alt)=12 and left(v_alt,2)='91' then v_alt:=substring(v_alt from 3); end if;
 if length(btrim(coalesce(p_details->>'fullName',''))) not between 2 and 160 or coalesce(p_details->>'email','') !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$'
 or v_mobile is null or v_mobile !~ '^[6-9][0-9]{9}$' or (v_alt is not null and v_alt !~ '^[6-9][0-9]{9}$') then raise exception 'Enter a valid name, email and Indian mobile number'; end if;
 if coalesce((p_details->>'consent')::boolean,false) is not true then raise exception 'Privacy acknowledgment and authority to provide this information are required'; end if;
 v_terms:=public._tenant_terms(o.property_id,p_bed,p_terms,o.source='MANUAL');
 update public.tenant_onboardings set full_name=btrim(p_details->>'fullName'),email=lower(btrim(p_details->>'email')),mobile=v_mobile,alternate_mobile=v_alt,
 joining_date=(v_terms->>'joiningDate')::date,stay_type=v_terms->>'stayType',days=(v_terms->>'days')::integer,preferred_bed_id=p_bed,requested_terms=v_terms,
 consent_at=now(),consent_version='tenant-onboarding-v1',updated_at=now() where id=p_id;
 return v_terms;
end $$;
create function public._tenant_required_media(p_id uuid) returns void
language plpgsql security definer set search_path=pg_catalog,public as $$
begin
 if not exists(select 1 from public.tenant_media where onboarding_id=p_id and category='DOCUMENT' and status='VERIFIED') then raise exception 'A verified-upload government ID is required'; end if;
 if not exists(select 1 from public.tenant_media where onboarding_id=p_id and category='PHOTO' and status='VERIFIED') then raise exception 'A confirmed tenant photograph is required'; end if;
 if exists(select 1 from public.tenant_media where onboarding_id=p_id and status in ('PENDING','FINALIZING')) then raise exception 'Finish or remove incomplete uploads before submitting'; end if;
end $$;
create function public.tenant_onboarding_submit_v1(p_id uuid,p_expected_terms jsonb) returns jsonb
language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare o public.tenant_onboardings; v_terms jsonb;
begin
 if not public._tenant_can_read(p_id) then raise exception 'Request not found or access denied' using errcode='42501'; end if;
 select * into o from public.tenant_onboardings where id=p_id; perform public._tenant_property(o.property_id);
 select * into o from public.tenant_onboardings where id=p_id for update;
 if o.user_id<>auth.uid() or o.source<>'QR' then raise exception 'Only the applicant may submit' using errcode='42501'; end if;
 if o.status<>'DRAFT' then return jsonb_build_object('id',o.id,'status',o.status); end if;
 if o.consent_at is null or o.requested_terms is null then raise exception 'Complete the onboarding details'; end if;
 v_terms:=public._tenant_terms(o.property_id,o.preferred_bed_id,o.requested_terms-'agreedRent',false);
 if v_terms is distinct from p_expected_terms or v_terms is distinct from o.requested_terms then raise exception 'Pricing or availability changed. Review Room & Rent again.'; end if;
 perform public._tenant_required_media(p_id);
 update public.tenant_onboardings set status='PENDING',submitted_at=now(),updated_at=now() where id=p_id;
 insert into public.tenant_onboarding_events(onboarding_id,actor_id,event) values(p_id,auth.uid(),'QR_SUBMITTED');
 return jsonb_build_object('id',p_id,'status','PENDING');
end $$;

create function public.tenant_onboarding_allocate_v1(p_id uuid,p_bed uuid,p_terms jsonb,p_expected_terms jsonb) returns jsonb
language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare o public.tenant_onboardings; v_terms jsonb; v_stay uuid; v_changed boolean;
begin
 select * into o from public.tenant_onboardings where id=p_id;
 perform public._tenant_property(o.property_id,true); -- Common lock order: property, request, identity, room, bed.
 select * into o from public.tenant_onboardings where id=p_id for update;
 if o.status='APPROVED' then return jsonb_build_object('status','APPROVED','stayId',(select id from public.tenant_stays where onboarding_id=p_id)); end if;
 if (o.source='MANUAL' and o.status<>'DRAFT') or (o.source='QR' and o.status not in ('PENDING','AWAITING_CONFIRMATION')) then raise exception 'Request already reviewed'; end if;
 if o.source='QR' then perform public._tenant_property(o.property_id,false); end if;
 if o.user_id is not null then
   perform 1 from public.profiles where id=o.user_id for update;
   if not exists(select 1 from public.profiles u join public.user_roles r on r.user_id=u.id where u.id=o.user_id and u.account_status='ACTIVE' and u.registration_status='COMPLETED' and r.role='TENANT') then raise exception 'The tenant account is not eligible for an active stay'; end if;
   if exists(select 1 from public.tenant_stays where user_id=o.user_id and status='ACTIVE') then raise exception 'This tenant already has an active stay. Complete the existing stay before allocating another bed.'; end if;
 else
   if exists(select 1 from public.tenant_stays s join public.tenant_onboardings r on r.id=s.onboarding_id where s.property_id=o.property_id and s.status='ACTIVE' and (r.mobile=o.mobile or r.email=o.email)) then raise exception 'A potentially duplicate active tenant exists at this property. Review the existing tenant record first.'; end if;
 end if;
 perform 1 from public.property_rooms where id=(select room_id from public.property_beds where id=p_bed and property_id=o.property_id) for update;
 perform 1 from public.property_beds where id=p_bed and property_id=o.property_id for update;
 v_terms:=public._tenant_terms(o.property_id,p_bed,p_terms,true);
 if v_terms is distinct from p_expected_terms then raise exception 'Pricing changed. Refresh and confirm the final agreed price.'; end if;
 if o.consent_at is null or o.requested_terms is null then raise exception 'Complete the onboarding details'; end if;
 perform public._tenant_required_media(p_id);
 -- Discounts alone can reduce the price without new consent; all other changed material terms require it.
 v_changed := (v_terms-array['discount','discountPercent','agreedRent','totalRent']) is distinct from (o.requested_terms-array['discount','discountPercent','agreedRent','totalRent'])
   or (v_terms->>'agreedRent')::numeric > (o.requested_terms->>'agreedRent')::numeric;
 if o.source='QR' and v_changed and not (o.proposed_terms is not distinct from v_terms and coalesce(o.accepted_version=o.proposal_version,false)) then
   update public.tenant_onboardings set status='AWAITING_CONFIRMATION',proposed_terms=v_terms,proposal_version=proposal_version+1,accepted_version=null,acknowledged_at=null,updated_at=now() where id=p_id;
   insert into public.tenant_onboarding_events(onboarding_id,actor_id,event,detail) values(p_id,auth.uid(),'TERMS_PROPOSED',v_terms);
   return jsonb_build_object('status','AWAITING_CONFIRMATION');
 end if;
 insert into public.tenant_stays(onboarding_id,property_id,user_id,joining_date,planned_checkout,stay_type,days,base_rent,agreed_rent,security_deposit,pricing_source,terms,created_by)
 values(p_id,o.property_id,o.user_id,(v_terms->>'joiningDate')::date,(v_terms->>'plannedCheckout')::date,v_terms->>'stayType',(v_terms->>'days')::integer,
 (v_terms->>'baseRent')::numeric,(v_terms->>'agreedRent')::numeric,(v_terms->>'deposit')::numeric,v_terms->>'pricingSource',v_terms,auth.uid()) returning id into v_stay;
 insert into public.tenant_bed_assignments(stay_id,property_id,bed_id,created_by) values(v_stay,o.property_id,p_bed,auth.uid());
 perform set_config('app.tenant_allocation',v_stay::text,true);
 update public.property_beds set status='OCCUPIED' where id=p_bed;
 perform set_config('app.tenant_allocation','',true);
 update public.tenant_onboardings set status='APPROVED',reviewed_by=auth.uid(),reviewed_at=now(),updated_at=now(),submitted_at=coalesce(submitted_at,now()) where id=p_id;
 insert into public.tenant_onboarding_events(onboarding_id,actor_id,event,detail) values(p_id,auth.uid(),case when o.source='MANUAL' then 'MANUAL_ONBOARDED' else 'REQUEST_APPROVED' end,jsonb_build_object('stayId',v_stay));
 insert into public.tenant_onboarding_events(onboarding_id,actor_id,event,detail) values(p_id,auth.uid(),'BED_ALLOCATED',v_terms);
 return jsonb_build_object('status','APPROVED','stayId',v_stay);
end $$;
create function public.tenant_onboarding_review_v1(p_id uuid,p_action text,p_version integer default null,p_reason text default null) returns jsonb
language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare o public.tenant_onboardings;
begin
 if not public._tenant_can_read(p_id) then raise exception 'Request not found or access denied' using errcode='42501'; end if;
 select * into o from public.tenant_onboardings where id=p_id;
 perform 1 from public.properties where id=o.property_id for update;
 select * into o from public.tenant_onboardings where id=p_id for update;
 if p_action='ACCEPT' then
   if not public._tenant_actor('TENANT') or o.user_id is distinct from auth.uid() or o.status<>'AWAITING_CONFIRMATION' or p_version is distinct from o.proposal_version then raise exception 'Terms changed or cannot be confirmed'; end if;
   update public.tenant_onboardings set accepted_version=proposal_version,acknowledged_at=now(),updated_at=now() where id=p_id;
 elsif p_action='REJECT' then
   if not public._tenant_actor('OWNER') or not exists(select 1 from public.properties where id=o.property_id and owner_id=auth.uid()) then raise exception 'Owner access required' using errcode='42501'; end if;
   if o.status='REJECTED' then return jsonb_build_object('status','REJECTED'); end if;
   if o.status not in ('PENDING','AWAITING_CONFIRMATION') then raise exception 'Request already reviewed'; end if;
   update public.tenant_onboardings set status='REJECTED',rejection_reason=nullif(btrim(p_reason),''),reviewed_by=auth.uid(),reviewed_at=now(),updated_at=now() where id=p_id;
 elsif p_action='CANCEL' then
   -- Tenant may cancel their own DRAFT/PENDING/AWAITING_CONFIRMATION.
   -- Owner may cancel a MANUAL DRAFT they created (e.g. data-entry error).
   if o.user_id is not distinct from auth.uid() and o.status in ('DRAFT','PENDING','AWAITING_CONFIRMATION') then
     null; -- tenant path: allowed
   elsif o.source='MANUAL' and o.status='DRAFT' and public._tenant_actor('OWNER')
     and exists(select 1 from public.properties where id=o.property_id and owner_id=auth.uid()) then
     null; -- owner cancels their own manual draft: allowed
   else raise exception 'Only your pending request can be cancelled'; end if;
   update public.tenant_onboardings set status='CANCELLED',updated_at=now() where id=p_id;
 else raise exception 'Invalid review action'; end if;
 insert into public.tenant_onboarding_events(onboarding_id,actor_id,event) values(p_id,auth.uid(),p_action);
 return jsonb_build_object('status',(select status from public.tenant_onboardings where id=p_id));
end $$;

-- Claim requires a secret invitation plus verified control of the supplied email. Never matches an account for the owner.
create function public.tenant_issue_claim_v1(p_id uuid) returns text
language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare v_token text:=gen_random_uuid()::text;
begin
 if not public._tenant_can_read(p_id) or not public._tenant_actor('OWNER') then raise exception 'Access denied' using errcode='42501'; end if;
 update public.tenant_onboardings set claim_hash=encode(sha256(convert_to(v_token,'UTF8')),'hex'),claim_expires_at=now()+interval '48 hours'
 where id=p_id and source='MANUAL' and user_id is null and status='APPROVED';
 if not found then raise exception 'This tenant does not need an account invitation'; end if;
 insert into public.tenant_onboarding_events(onboarding_id,actor_id,event) values(p_id,auth.uid(),'CLAIM_ISSUED');
 return v_token;
end $$;
create function public.tenant_claim_stay_v1(p_token text) returns uuid
language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare o public.tenant_onboardings; v_email text; v_id uuid;
begin
 if not public._tenant_actor('TENANT') then raise exception 'An active tenant account is required' using errcode='42501'; end if;
 select lower(email) into v_email from auth.users where id=auth.uid() and email_confirmed_at is not null;
 select * into o from public.tenant_onboardings where claim_hash=encode(sha256(convert_to(p_token,'UTF8')),'hex') and claim_expires_at>now();
 if not found or v_email is null or o.email<>v_email then raise exception 'Invitation invalid, expired, or email ownership not verified' using errcode='42501'; end if;
 perform 1 from public.properties where id=o.property_id for update;
 select * into o from public.tenant_onboardings where id=o.id for update;
 perform 1 from public.profiles where id=auth.uid() for update;
 if o.user_id is not null or o.claim_hash is distinct from encode(sha256(convert_to(p_token,'UTF8')),'hex') or o.claim_expires_at<=now() then raise exception 'Invitation already used or expired'; end if;
 if exists(select 1 from public.tenant_stays where user_id=auth.uid() and status='ACTIVE') then raise exception 'This tenant already has an active stay. Complete the existing stay before claiming another.'; end if;
 update public.tenant_stays set user_id=auth.uid() where onboarding_id=o.id and status='ACTIVE' returning id into v_id;
 if v_id is null then raise exception 'Active stay not found'; end if;
 update public.tenant_onboardings set user_id=auth.uid(),claimed_at=now(),claim_hash=null,claim_expires_at=null where id=o.id;
 insert into public.tenant_onboarding_events(onboarding_id,actor_id,event) values(o.id,auth.uid(),'ACCOUNT_ASSOCIATED');
 return v_id;
end $$;

-- Data responses omit object keys, claim hashes and other security metadata.
create function public.tenant_onboarding_detail_v1(p_id uuid) returns jsonb
language plpgsql stable security definer set search_path=pg_catalog,public,auth as $$
declare v_result jsonb;
begin
 if not public._tenant_can_read(p_id) then raise exception 'Request not found or access denied' using errcode='42501'; end if;
 select (to_jsonb(o)-array['claim_hash','claim_expires_at','request_key']) || jsonb_build_object('propertyName',p.property_name,
 'stay',(select to_jsonb(s) from public.tenant_stays s where s.onboarding_id=o.id),
 'media',coalesce((select jsonb_agg(jsonb_build_object('id',m.id,'category',m.category,'documentType',m.document_type,'description',m.document_description,'status',m.status,'filename',m.filename,'mime',m.mime)) from public.tenant_media m where m.onboarding_id=o.id and m.status not in ('REMOVED','DELETING','DELETED','FAILED')),'[]'::jsonb),
 'history',coalesce((select jsonb_agg(to_jsonb(e) order by e.id) from (select event,detail,created_at,id from public.tenant_onboarding_events where onboarding_id=o.id order by id desc limit 100) e),'[]'::jsonb))
 into v_result from public.tenant_onboardings o join public.properties p on p.id=o.property_id where o.id=p_id;
 return v_result;
end $$;
create function public.tenant_onboarding_list_v1(p_mode text default 'REQUESTS',p_filters jsonb default '{}',p_offset integer default 0,p_limit integer default 20) returns jsonb
language plpgsql stable security definer set search_path=pg_catalog,public,auth as $$
declare v_result jsonb;
begin
 if not public._tenant_actor() then raise exception 'Sign in required' using errcode='42501'; end if;
 if p_mode is null or p_mode not in ('REQUESTS','STAYS','DOCUMENTS') or p_limit is null or p_limit not between 1 and 50 or p_offset is null or p_offset<0 or length(p_filters::text)>3000 then raise exception 'Invalid list request'; end if;
 with scoped as (
 select o.*,p.property_name,s.id stay_id,s.status stay_status,s.terms agreed_terms from public.tenant_onboardings o join public.properties p on p.id=o.property_id
 left join public.tenant_stays s on s.onboarding_id=o.id
 where public._tenant_can_read(o.id) and (o.status<>'DRAFT' or o.created_by=auth.uid())
 and (p_mode='REQUESTS' or s.id is not null)
 and (nullif(p_filters->>'propertyId','') is null or o.property_id=(p_filters->>'propertyId')::uuid)
 and (nullif(p_filters->>'source','') is null or o.source=p_filters->>'source')
 and (nullif(p_filters->>'stayType','') is null or coalesce(s.stay_type,o.stay_type)=p_filters->>'stayType')
 and (nullif(p_filters->>'date','') is null or o.joining_date=(p_filters->>'date')::date)
 and (nullif(p_filters->>'floorId','') is null or
   (s.id is not null and s.terms->>'floorId'=p_filters->>'floorId') or
   (s.id is null and coalesce(o.proposed_terms,o.requested_terms)->>'floorId'=p_filters->>'floorId'))
 and (nullif(p_filters->>'roomId','') is null or
   (s.id is not null and s.terms->>'roomId'=p_filters->>'roomId') or
   (s.id is null and coalesce(o.proposed_terms,o.requested_terms)->>'roomId'=p_filters->>'roomId'))
 and (nullif(p_filters->>'sharingId','') is null or
   (s.id is not null and s.terms->>'sharingId'=p_filters->>'sharingId') or
   (s.id is null and coalesce(o.proposed_terms,o.requested_terms)->>'sharingId'=p_filters->>'sharingId'))
 and (nullif(p_filters->>'documentType','') is null or exists(select 1 from public.tenant_media m where m.onboarding_id=o.id and m.status='VERIFIED' and m.document_type=p_filters->>'documentType'))
 and (nullif(p_filters->>'search','') is null or position(lower(p_filters->>'search') in lower(o.full_name||' '||o.mobile))>0)
 ), filtered as (
 select * from scoped where nullif(p_filters->>'status','') is null or (p_mode<>'REQUESTS' and stay_status=p_filters->>'status') or (p_mode='REQUESTS' and (status=p_filters->>'status' or (p_filters->>'status'='PENDING' and status='AWAITING_CONFIRMATION')))
 ) select jsonb_build_object('total',(select count(*) from filtered),'counts',jsonb_build_object('pending',(select count(*) from scoped where status in ('PENDING','AWAITING_CONFIRMATION')),'approved',(select count(*) from scoped where status='APPROVED'),'rejected',(select count(*) from scoped where status='REJECTED'),'all',(select count(*) from scoped)),
 'items',coalesce((select jsonb_agg(jsonb_build_object('id',id,'fullName',full_name,'mobile',mobile,'propertyName',property_name,'propertyId',property_id,'status',status,'source',source,'joiningDate',joining_date,'stayType',stay_type,'submittedAt',submitted_at,'createdAt',created_at,'terms',coalesce(agreed_terms,requested_terms),'stayStatus',stay_status,'accountStatus',case when user_id is null then 'Unclaimed' else 'Associated' end) order by created_at desc,id) from (select * from filtered order by created_at desc,id limit p_limit offset p_offset) page),'[]'::jsonb)) into v_result;
 return v_result;
end $$;

-- Retained records must be reviewed/purged through a dedicated future retention workflow before property deletion.
create function public._guard_tenant_property_retention() returns trigger
language plpgsql security definer set search_path=pg_catalog,public as $$
begin
 if exists(select 1 from public.tenant_onboardings where property_id=old.id) then
   if TG_OP='DELETE' then raise exception 'Property has retained tenant records; permanent deletion is blocked'; end if;
   if new.deleted_at is distinct from old.deleted_at and new.deleted_at is not null and exists(select 1 from public.tenant_stays where property_id=old.id and status='ACTIVE') then raise exception 'Property has active tenant stays; complete authorized checkout before archiving'; end if;
 end if;
 if TG_OP='DELETE' then return old; end if; return new;
end $$;
create trigger guard_tenant_property_retention before delete or update of deleted_at on public.properties for each row execute function public._guard_tenant_property_retention();

-- Commit-time invariant: an active stay and its occupied assignment must exist together.
create function public._tenant_assignment_consistency() returns trigger
language plpgsql security definer set search_path=pg_catalog,public as $$
declare v_id uuid;
begin
 if TG_TABLE_NAME='tenant_stays' then
   if TG_OP='DELETE' then v_id:=old.id; else v_id:=new.id; end if;
 else
   if TG_OP='DELETE' then v_id:=old.stay_id; else v_id:=new.stay_id; end if;
 end if;
 if exists(select 1 from public.tenant_stays where id=v_id and status='ACTIVE') and not exists(
 select 1 from public.tenant_bed_assignments a join public.property_beds b on b.id=a.bed_id where a.stay_id=v_id and a.ended_at is null and b.status='OCCUPIED' and b.archived_at is null) then raise exception 'Active stay requires an occupied bed assignment'; end if;
 return null;
end $$;
create constraint trigger tenant_stay_consistency after insert or update on public.tenant_stays deferrable initially deferred for each row execute function public._tenant_assignment_consistency();
create constraint trigger tenant_assignment_consistency after insert or update or delete on public.tenant_bed_assignments deferrable initially deferred for each row execute function public._tenant_assignment_consistency();

-- Inventory guard extension is appended below, retaining M26 validations.

create or replace function public._guard_property_inventory()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_property_id uuid;
  v_room public.property_rooms;
  v_count integer;
  v_capacity integer;
begin
  v_property_id := case when TG_OP = 'DELETE' then old.property_id else new.property_id end;
  if TG_OP = 'DELETE' then
    if auth.role() = 'service_role'
      and exists (
        select 1
        from public.property_admin_deletion_jobs j
        join public.properties p on p.id = j.property_id
        where j.id::text = current_setting('app.property_delete_job', true)
          and j.property_id = v_property_id
          and j.status = 'PENDING_MEDIA_CLEANUP'
          and p.deleted_at is not null
      ) then
      return old;
    end if;
    raise exception 'Archive inventory; physical deletion requires the property finalizer'
      using errcode = '42501';
  end if;

  perform public._inventory_authorize(v_property_id, true);
  if TG_OP = 'UPDATE' then
    if new.property_id <> old.property_id
      or (to_jsonb(new)->>'id') is distinct from (to_jsonb(old)->>'id') then
      raise exception 'Inventory identity cannot change' using errcode = '22023';
    end if;
    if to_jsonb(old)->>'archived_at' is not null then
      raise exception 'Archived inventory is read only';
    end if;
  end if;
  new.updated_at := clock_timestamp();

  if TG_TABLE_NAME = 'property_beds' then
    select * into v_room
    from public.property_rooms
    where id = new.room_id and property_id = v_property_id
    for update;
    if not found or v_room.archived_at is not null then
      raise exception 'Room unavailable';
    end if;
    if new.status = 'OCCUPIED' or (TG_OP = 'UPDATE' and old.status = 'OCCUPIED') then
      if TG_OP <> 'UPDATE' then raise exception 'Occupied beds require validated allocation'; end if;
      if old.status <> 'AVAILABLE' or new.status <> 'OCCUPIED'
        or (to_jsonb(new)-array['status','updated_at']) is distinct from (to_jsonb(old)-array['status','updated_at'])
        or not exists (
          select 1 from public.tenant_bed_assignments a join public.tenant_stays s on s.id=a.stay_id
          where a.bed_id=new.id and a.property_id=new.property_id and a.ended_at is null
          and s.status='ACTIVE' and s.created_by=auth.uid()
          and s.id::text=current_setting('app.tenant_allocation',true)
        ) then raise exception 'Occupied status requires validated tenant allocation; checkout and transfer are not available'; end if;
    end if;
    if TG_OP = 'UPDATE' and (new.room_id <> old.room_id or new.code <> old.code) then
      raise exception 'Bed room and code are permanent; edit the label instead';
    end if;
    if TG_OP = 'INSERT'
      and (v_room.status <> 'ACTIVE'
        or not exists (
          select 1
          from public.property_floors
          where id = v_room.floor_id and active and archived_at is null
        )) then
      raise exception 'New beds require an active room and floor';
    end if;
    -- Block reactivating a bed (clearing archived_at or setting AVAILABLE/MAINTENANCE)
    -- when its room is inactive or archived.
    if TG_OP = 'UPDATE'
      and new.archived_at is null
      and (v_room.status <> 'ACTIVE' or v_room.archived_at is not null
        or not exists (
          select 1 from public.property_floors
          where id = v_room.floor_id and active and archived_at is null
        ))
      and (old.archived_at is not null or old.status = 'INACTIVE') then
      raise exception 'Cannot reactivate a bed while its room or floor is inactive or archived';
    end if;
    select count(*) into v_count
    from public.property_beds
    where room_id = new.room_id
      and archived_at is null
      and id <> new.id;
    if new.archived_at is null and v_count >= v_room.capacity then
      raise exception 'Room capacity exceeded';
    end if;
    if TG_OP = 'UPDATE'
      and new.archived_at is not null
      and old.status in ('OCCUPIED', 'RESERVED') then
      raise exception 'Occupied or reserved beds cannot be archived';
    end if;

  elsif TG_TABLE_NAME = 'property_rooms' then
    if TG_OP='UPDATE' and (new.sharing_type_id<>old.sharing_type_id or new.status<>'ACTIVE' or new.archived_at is not null)
      and exists(select 1 from public.tenant_bed_assignments a join public.property_beds b on b.id=a.bed_id where b.room_id=new.id and a.ended_at is null)
      then raise exception 'Active tenant assignments protect this room'; end if;

    select capacity into v_capacity
    from public.property_sharing_types
    where id = new.sharing_type_id
      and property_id = v_property_id
      and archived_at is null
      and active;
    if not found
      or not exists (
        select 1
        from public.property_floors
        where id = new.floor_id
          and property_id = v_property_id
          and archived_at is null
          and active
      ) then
      raise exception 'Floor/sharing configuration does not belong to this active property inventory';
    end if;
    if new.capacity > v_capacity then
      raise exception 'Room capacity cannot exceed sharing capacity';
    end if;
    if TG_OP = 'UPDATE' then
      if new.floor_id <> old.floor_id then
        raise exception 'Room floor cannot change; transfers require a dedicated contract';
      end if;
      select count(*) into v_count
      from public.property_beds
      where room_id = new.id and archived_at is null;
      if new.capacity < v_count then
        raise exception 'Capacity is below the existing bed count';
      end if;
      if new.status = 'INACTIVE'
        and exists (
          select 1
          from public.property_beds
          where room_id = new.id
            and archived_at is null
            and status not in ('INACTIVE', 'MAINTENANCE')
        ) then
        raise exception 'Inactive rooms cannot retain available or occupied beds';
      end if;
      if new.archived_at is not null
        and exists (
          select 1
          from public.property_beds
          where room_id = new.id
            and archived_at is null
        ) then
        raise exception 'Archive all beds in this room before archiving the room';
      end if;
    end if;

  elsif TG_TABLE_NAME = 'property_floors' then
    if TG_OP = 'UPDATE'
      and (new.archived_at is not null or not new.active)
      and exists (
        select 1
        from public.property_rooms r
        where r.floor_id = new.id
          and r.archived_at is null
          and r.status = 'ACTIVE'
      ) then
      raise exception 'Inactive or archived floors cannot retain active rooms';
    end if;
    if TG_OP = 'UPDATE'
      and new.archived_at is not null
      and exists (
        select 1
        from public.property_rooms r
        where r.floor_id = new.id
          and r.archived_at is null
      ) then
      raise exception 'Archive all rooms on this floor before archiving the floor';
    end if;
    if TG_OP = 'UPDATE'
      and (new.archived_at is not null or not new.active)
      and exists (
        select 1
        from public.property_beds b
        join public.property_rooms r on r.id = b.room_id
        where r.floor_id = new.id
          and b.archived_at is null
          and b.status <> 'INACTIVE'
      ) then
      raise exception 'Inactive or archived floors cannot retain active beds';
    end if;

  elsif TG_TABLE_NAME = 'property_sharing_types' then
    if TG_OP = 'UPDATE'
      and new.capacity < (
        select coalesce(max(r.capacity), 0)
        from public.property_rooms r
        where r.sharing_type_id = new.id
          and r.archived_at is null
      ) then
      raise exception 'Sharing capacity cannot be below existing room capacity';
    end if;
    if TG_OP = 'UPDATE'
      and (new.archived_at is not null or not new.active)
      and exists (
        select 1
        from public.property_rooms
        where sharing_type_id = new.id and archived_at is null
      ) then
      raise exception 'Sharing type is used by existing rooms';
    end if;
  end if;

  return new;
end;
$$;

do $permissions$ declare f record; begin
 for f in select oid::regprocedure signature,proname from pg_proc where pronamespace='public'::regnamespace and proname=any(array['_tenant_actor','_tenant_can_read','_tenant_property','tenant_onboarding_policy_v1','tenant_onboarding_draft_v1','tenant_onboarding_inventory_v1','_tenant_terms','tenant_onboarding_quote_v1','tenant_onboarding_save_v1','_tenant_required_media','tenant_onboarding_submit_v1','tenant_onboarding_allocate_v1','tenant_onboarding_review_v1','tenant_issue_claim_v1','tenant_claim_stay_v1','tenant_onboarding_detail_v1','tenant_onboarding_list_v1','_guard_tenant_property_retention','_tenant_assignment_consistency','_guard_property_inventory']) loop
 execute format('revoke all on function %s from public, anon, authenticated', f.signature);
 if f.proname like 'tenant_%' then execute format('grant execute on function %s to authenticated', f.signature); end if;
 end loop;
end $permissions$;
notify pgrst,'reload schema';
commit;
