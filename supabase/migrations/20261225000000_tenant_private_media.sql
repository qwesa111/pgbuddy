begin;
-- M28. Dedicated private tenant media. No public property bucket or publication integration.
alter table public.tenant_media add column sha256 text not null check(sha256 ~ '^[0-9a-f]{64}$');
alter table public.tenant_media add column request_key uuid not null;
alter table public.tenant_media add column staging_deleted_at timestamptz;
alter table public.tenant_media add constraint tenant_media_idempotency unique(onboarding_id,request_key);
alter table public.tenant_media add constraint tenant_media_document_kind_required check(category<>'DOCUMENT' or document_type is not null);
alter table public.tenant_media add constraint tenant_media_other_description_required check(document_type is distinct from 'OTHER' or document_description is not null);

create function public._tenant_media_access(p_id uuid,p_actor uuid,p_aal text default null,p_purpose text default null) returns void
language plpgsql security definer set search_path=pg_catalog,public as $$
begin
 if not exists(select 1 from public.tenant_onboardings o join public.properties p on p.id=o.property_id
 join public.profiles u on u.id=p_actor join public.user_roles r on r.user_id=u.id
 where o.id=p_id and u.account_status='ACTIVE' and u.registration_status='COMPLETED'
 and ((r.role='TENANT' and o.user_id=u.id) or (r.role='OWNER' and p.owner_id=u.id)
 or (r.role='SUPER_ADMIN' and p_aal='aal2' and length(btrim(p_purpose)) between 10 and 500)))
 then raise exception 'Record not found or access denied' using errcode='42501'; end if;
end $$;
create function public._tenant_media_edit_lock(p_id uuid,p_actor uuid) returns public.tenant_onboardings
language plpgsql security definer set search_path=pg_catalog,public as $$
declare o public.tenant_onboardings;
begin
 perform public._tenant_media_access(p_id,p_actor);
 select * into o from public.tenant_onboardings where id=p_id;
 perform 1 from public.properties where id=o.property_id and deleted_at is null and approval_status='APPROVED' for update;
 if not found or exists(select 1 from public.property_admin_deletion_jobs where property_id=o.property_id) then raise exception 'Property unavailable'; end if;
 select * into o from public.tenant_onboardings where id=p_id for update;
 if o.status<>'DRAFT' or o.created_by<>p_actor then raise exception 'Only your editable draft accepts media changes'; end if;
 return o;
end $$;
create function public.service_tenant_media_reserve_v1(p_actor uuid,p_id uuid,p_request_key uuid,p_category text,p_document_type text,p_description text,p_capture_source text,p_filename text,p_mime text,p_bytes integer,p_sha256 text,p_bucket text) returns jsonb
language plpgsql security definer set search_path=pg_catalog,public as $$
declare o public.tenant_onboardings; v_id uuid:=gen_random_uuid(); v_ext text; m public.tenant_media; v_max integer; v_max_bytes integer;
begin
 o:=public._tenant_media_edit_lock(p_id,p_actor);
 select * into m from public.tenant_media where onboarding_id=p_id and request_key=p_request_key;
 if found then
   if m.sha256 is distinct from p_sha256 or m.category is distinct from p_category then raise exception 'Upload retry metadata changed'; end if;
   return to_jsonb(m);
 end if;
 -- Parenthesized CASE avoids PL/pgSQL IF-expression parsing ambiguity.
 v_max_bytes := (case when p_mime='application/pdf' then (public.tenant_onboarding_policy_v1()->>'pdfBytes')::integer else (public.tenant_onboarding_policy_v1()->>'imageBytes')::integer end);
 if p_category is null or p_category not in ('DOCUMENT','PHOTO') or p_mime is null or p_mime not in ('image/jpeg','image/png','image/webp','application/pdf')
 or p_bytes is null or p_bytes<1 or p_bytes>v_max_bytes
 or p_sha256 is null or p_sha256 !~ '^[0-9a-f]{64}$' or p_bucket is null or p_bucket !~ '^[a-z0-9][a-z0-9-]{2,62}$'
 then raise exception 'Invalid media type, size or upload metadata'; end if;
 v_max:=case when p_category='PHOTO' then 1 else (public.tenant_onboarding_policy_v1()->>'documentFiles')::integer end;
 if (select count(*) from public.tenant_media where onboarding_id=p_id and category=p_category and status in ('PENDING','FINALIZING','VERIFIED'))>=v_max then raise exception 'Upload limit reached. Remove or replace an existing file first.'; end if;
 v_ext:=case p_mime when 'image/jpeg' then 'jpg' when 'image/png' then 'png' when 'image/webp' then 'webp' else 'pdf' end;
 insert into public.tenant_media(id,onboarding_id,property_id,request_key,category,document_type,document_description,capture_source,bucket,upload_key,object_key,filename,mime,bytes,sha256,created_by,upload_expires_at)
 values(v_id,p_id,o.property_id,p_request_key,p_category,p_document_type,p_description,p_capture_source,p_bucket,
 'tenant-onboarding/'||o.property_id||'/'||p_id||'/uploads/'||v_id||'.'||v_ext,
 'tenant-onboarding/'||o.property_id||'/'||p_id||case when p_category='PHOTO' then '/photos/' else '/documents/' end||v_id||'.'||v_ext,
 left(regexp_replace(coalesce(p_filename,'file'),'[^a-zA-Z0-9._ -]','_','g'),120),p_mime,p_bytes,p_sha256,p_actor,now()+interval '5 minutes') returning * into m;
 return to_jsonb(m);
end $$;
create function public.service_tenant_media_confirm_v1(p_actor uuid,p_media uuid,p_action text,p_token uuid default null) returns jsonb
language plpgsql security definer set search_path=pg_catalog,public as $$
declare m public.tenant_media;
begin
 select * into m from public.tenant_media where id=p_media;
 if not found then raise exception 'Upload not found'; end if;
 perform public._tenant_media_edit_lock(m.onboarding_id,p_actor);
 select * into m from public.tenant_media where id=p_media for update;
 if m.status='VERIFIED' then return to_jsonb(m); end if;
 if p_action='BEGIN' then
   if m.status not in ('PENDING','FINALIZING') or m.upload_expires_at<now() then raise exception 'Upload expired or removed. Remove it and upload again.'; end if;
   if m.status='FINALIZING' and m.finalization_expires_at>now() then raise exception 'Upload confirmation in progress. Retry shortly.'; end if;
   update public.tenant_media set status='FINALIZING',finalization_token=gen_random_uuid(),finalization_expires_at=now()+interval '2 minutes' where id=p_media returning * into m;
 elsif p_action='COMPLETE' then
   if m.status<>'FINALIZING' or m.finalization_token is distinct from p_token or m.finalization_expires_at<now() then raise exception 'Stale upload confirmation. Retry.'; end if;
   update public.tenant_media set status='VERIFIED',verified_at=now(),finalization_token=null,finalization_expires_at=null where id=p_media returning * into m;
 elsif p_action='RETRY' then
   if m.status='FINALIZING' and m.finalization_token=p_token then update public.tenant_media set status='PENDING',finalization_token=null,finalization_expires_at=null where id=p_media returning * into m; end if;
 else raise exception 'Invalid confirmation operation'; end if;
 return to_jsonb(m);
end $$;
create function public.tenant_media_remove_v1(p_media uuid) returns void
language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare m public.tenant_media;
begin
 select * into m from public.tenant_media where id=p_media;
 if not found then raise exception 'Upload not found'; end if;
 perform public._tenant_media_edit_lock(m.onboarding_id,auth.uid());
 select * into m from public.tenant_media where id=p_media for update;
 if m.status='FINALIZING' and m.finalization_expires_at>now() then raise exception 'Wait for upload confirmation before removing this file'; end if;
 update public.tenant_media set status='REMOVED',removed_at=now(),delete_after=greatest(now()+interval '1 day',upload_expires_at+interval '1 day') where id=p_media and status in ('PENDING','FINALIZING','VERIFIED','FAILED');
end $$;
create function public.service_tenant_media_read_v1(p_actor uuid,p_media uuid,p_aal text default null,p_purpose text default null) returns jsonb
language plpgsql security definer set search_path=pg_catalog,public as $$
declare m public.tenant_media;
begin
 select * into m from public.tenant_media where id=p_media and status='VERIFIED';
 if not found then raise exception 'Document not available'; end if;
 perform public._tenant_media_access(m.onboarding_id,p_actor,p_aal,p_purpose);
 insert into public.tenant_onboarding_events(onboarding_id,actor_id,event,detail) values(m.onboarding_id,p_actor,'PRIVATE_MEDIA_ACCESSED',jsonb_build_object('mediaId',m.id,'purpose',left(p_purpose,500)));
 return jsonb_build_object('bucket',m.bucket,'object_key',m.object_key,'mime',m.mime,'filename',m.filename,'category',m.category);
end $$;

-- Explicit service-only cleanup. No scheduler, prefix deletion, or implicit statutory retention.
-- REMOVED/FAILED replacement media is eligible even when an active stay exists.
-- VERIFIED documents and photographs are preserved for onboardings with an active stay.
create function public.service_tenant_media_cleanup_v1(p_action text,p_draft_days integer,p_rejected_days integer,p_media uuid default null,p_token uuid default null) returns jsonb
language plpgsql security definer set search_path=pg_catalog,public as $$
declare m public.tenant_media; o public.tenant_onboardings; v_result jsonb:='[]'; v_has_active_stay boolean;
begin
 if p_draft_days is null or p_rejected_days is null or p_draft_days not between 1 and 3650 or p_rejected_days not between 1 and 3650 then raise exception 'Explicit operational retention settings required'; end if;
 if p_action='STAGING' then
   return coalesce((select jsonb_agg(jsonb_build_object('id',id,'bucket',bucket,'uploadKey',upload_key)) from (
     select id,bucket,upload_key from public.tenant_media where status='VERIFIED' and staging_deleted_at is null and upload_expires_at<now()-interval '1 day' order by created_at limit 25
   ) rows),'[]'::jsonb);
 elsif p_action='STAGING_COMPLETE' then
   update public.tenant_media set staging_deleted_at=now() where id=p_media and upload_expires_at<now()-interval '1 day';
   return '{}'::jsonb;
 end if;
 if p_action='COMPLETE' then
   update public.tenant_media set status='DELETED',deleted_at=now() where id=p_media and status='DELETING' and deletion_token=p_token;
   if not found then raise exception 'Cleanup claim stale'; end if; return '{}'::jsonb;
 end if;
 if p_action<>'CLAIM' then raise exception 'Invalid cleanup operation'; end if;
 for o in select * from public.tenant_onboardings o where exists(
   select 1 from public.tenant_media m where m.onboarding_id=o.id and m.status<>'DELETED'
   and m.upload_expires_at<now()-interval '1 day'
   and (m.finalization_expires_at is null or m.finalization_expires_at<now()-interval '1 day')
   and (
     (m.status in ('REMOVED','FAILED') and m.delete_after<now())
     or m.status='DELETING'
     or (not exists(select 1 from public.tenant_stays s where s.onboarding_id=o.id) and (
       (o.status='DRAFT' and o.updated_at<now()-make_interval(days=>p_draft_days))
       or (o.status in ('REJECTED','CANCELLED') and o.updated_at<now()-make_interval(days=>p_rejected_days))))
     or (exists(select 1 from public.tenant_stays s where s.onboarding_id=o.id) and m.status<>'VERIFIED' and (
       (o.status='DRAFT' and o.updated_at<now()-make_interval(days=>p_draft_days))
       or (o.status in ('REJECTED','CANCELLED') and o.updated_at<now()-make_interval(days=>p_rejected_days))))
   )
 )
 order by id limit 50 for update skip locked loop
   select exists(select 1 from public.tenant_stays where onboarding_id=o.id) into v_has_active_stay;
   for m in select * from public.tenant_media where onboarding_id=o.id and status<>'DELETED'
    and upload_expires_at<now()-interval '1 day' and (finalization_expires_at is null or finalization_expires_at<now()-interval '1 day')
    and (
      -- REMOVED/FAILED: deletable even with an active stay; VERIFIED rows are never matched here.
      (status in ('REMOVED','FAILED') and delete_after<now())
      or status='DELETING'
      -- Expired draft or rejected/cancelled: skip VERIFIED rows when a stay exists.
      or (not v_has_active_stay and (
        (o.status='DRAFT' and o.updated_at<now()-make_interval(days=>p_draft_days))
        or (o.status in ('REJECTED','CANCELLED') and o.updated_at<now()-make_interval(days=>p_rejected_days))))
      or (v_has_active_stay and status<>'VERIFIED' and (
        (o.status='DRAFT' and o.updated_at<now()-make_interval(days=>p_draft_days))
        or (o.status in ('REJECTED','CANCELLED') and o.updated_at<now()-make_interval(days=>p_rejected_days))))
    )
    order by id limit 10 for update skip locked loop
     if o.status='DRAFT' and m.status not in ('REMOVED','FAILED','DELETING') then update public.tenant_onboardings set status='CANCELLED',updated_at=now() where id=o.id; end if;
     update public.tenant_media set status='DELETING',deletion_token=coalesce(deletion_token,gen_random_uuid()) where id=m.id returning * into m;
     v_result:=v_result||jsonb_build_array(jsonb_build_object('id',m.id,'bucket',m.bucket,'uploadKey',m.upload_key,'objectKey',m.object_key,'token',m.deletion_token));
     if jsonb_array_length(v_result)>=25 then return v_result; end if;
   end loop;
 end loop;
 return v_result;
end $$;
do $permissions$ declare f record; begin
 for f in select oid::regprocedure signature,proname from pg_proc where pronamespace='public'::regnamespace and proname=any(array[
 '_tenant_media_access','_tenant_media_edit_lock','service_tenant_media_reserve_v1','service_tenant_media_confirm_v1','tenant_media_remove_v1','service_tenant_media_read_v1','service_tenant_media_cleanup_v1']) loop
 execute format('revoke all on function %s from public,anon,authenticated',f.signature);
 if f.proname like 'service_%' then execute format('grant execute on function %s to service_role',f.signature); end if;
 if f.proname='tenant_media_remove_v1' then execute format('grant execute on function %s to authenticated',f.signature); end if;
 end loop;
end $permissions$;
notify pgrst,'reload schema';
commit;
