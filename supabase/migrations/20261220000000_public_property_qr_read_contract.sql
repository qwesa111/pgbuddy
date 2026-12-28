-- M23: bounded public-safe QR distribution. No changes to M1-M22 or QR writes.
begin;

create or replace function public.get_public_property_qr_metadata_v1(p_property_ids uuid[])
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
begin
  if coalesce(cardinality(p_property_ids), 0) > 100 then
    raise exception 'At most 100 property IDs are allowed' using errcode = '22023';
  end if;
  return (
    select coalesce(jsonb_agg(jsonb_build_object(
      'propertyId', p.id,
      'propertyCode', p.property_code,
      'propertyName', p.property_name,
      'status', p.qr_status,
      'imageUrl', p.qr_image_url,
      'onboardingUrl', p.qr_onboarding_url,
      'generatedAt', p.qr_generated_at,
      'onboardingEligible', true
    ) order by p.id), '[]'::jsonb)
    from public.properties p
    where p.id = any(p_property_ids)
      and p.qr_status = 'READY'
      and p.deleted_at is null
      and p.approval_status = 'APPROVED'
      and p.listing_status = 'PUBLISHED'
      and p.publication_status = 'PUBLISHED'
      and exists (
        select 1 from public.property_locations l
        where l.property_id = p.id and l.verification_status = 'VERIFIED'
      )
      and exists (
        select 1 from public.user_roles r
        join public.profiles profile on profile.id = r.user_id
        where r.user_id = p.owner_id and r.role = 'OWNER'
          and profile.registration_status = 'COMPLETED'
          and profile.account_status = 'ACTIVE'
      )
  );
end;
$$;

revoke all on function public.get_public_property_qr_metadata_v1(uuid[]) from public, anon, authenticated;
grant execute on function public.get_public_property_qr_metadata_v1(uuid[]) to anon, authenticated;

commit;
