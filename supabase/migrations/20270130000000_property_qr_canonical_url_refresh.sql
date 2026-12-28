begin;

create or replace function public.service_reserve_property_qr_generation_v2(
  p_property_id uuid,
  p_app_base_url text
)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, auth, extensions
as $$
declare
  v_property public.properties;
  v_token text;
  v_claim uuid;
  v_onboarding_url text;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Service role required' using errcode = '42501';
  end if;
  if p_app_base_url is null or p_app_base_url !~ '^https://[^/?#]+/?$' then
    raise exception 'A canonical HTTPS application origin is required' using errcode = '22023';
  end if;

  select p.* into v_property
  from public.properties p
  where p.id = p_property_id
  for update;
  if not found then
    raise exception 'Property not found' using errcode = 'P0002';
  end if;
  if v_property.deleted_at is not null
    or v_property.approval_status <> 'APPROVED'
    or v_property.listing_status <> 'PUBLISHED'
    or v_property.publication_status <> 'PUBLISHED'
    or not exists (
      select 1 from public.user_roles owner_role
      join public.profiles owner_profile on owner_profile.id = owner_role.user_id
      where owner_role.user_id = v_property.owner_id
        and owner_role.role = 'OWNER'
        and owner_profile.registration_status = 'COMPLETED'
        and owner_profile.account_status = 'ACTIVE'
    )
    or not exists (
      select 1 from public.property_locations l
      where l.property_id = p_property_id and l.verification_status = 'VERIFIED'
    )
    or exists (
      select 1 from public.property_admin_deletion_jobs j
      where j.property_id = p_property_id
    ) then
    raise exception 'Only active, approved, verified, published properties can receive a QR code'
      using errcode = '55000';
  end if;

  v_token := coalesce(v_property.qr_token, encode(gen_random_bytes(16), 'hex'));
  v_onboarding_url := rtrim(p_app_base_url, '/') || '/#/join-pg/' || v_token;

  if v_property.qr_status = 'READY'
    and v_property.qr_onboarding_url = v_onboarding_url then
    return jsonb_build_object('status', 'READY', 'propertyId', p_property_id,
      'token', v_property.qr_token, 'objectKey', v_property.qr_object_key,
      'imageUrl', v_property.qr_image_url, 'onboardingUrl', v_property.qr_onboarding_url,
      'generatedAt', v_property.qr_generated_at);
  end if;
  if v_property.qr_status = 'PENDING'
    and v_property.qr_claim_expires_at > clock_timestamp() - interval '60 seconds' then
    return jsonb_build_object('status', 'GENERATING', 'propertyId', p_property_id);
  end if;

  v_claim := gen_random_uuid();
  update public.properties
  set qr_status = 'PENDING',
      qr_token = v_token,
      qr_object_key = 'properties/' || p_property_id::text || '/qr/' || v_token || '.png',
      qr_image_url = null,
      qr_onboarding_url = v_onboarding_url,
      qr_claim_token = v_claim,
      qr_claim_expires_at = clock_timestamp() + interval '10 minutes',
      qr_generated_at = null
  where id = p_property_id;
  return jsonb_build_object('status', 'CLAIMED', 'propertyId', p_property_id,
    'token', v_token, 'objectKey', 'properties/' || p_property_id::text || '/qr/' || v_token || '.png',
    'onboardingUrl', v_onboarding_url, 'claimToken', v_claim);
end;
$$;

revoke all on function public.service_reserve_property_qr_generation_v2(uuid, text)
  from public, anon, authenticated;
grant execute on function public.service_reserve_property_qr_generation_v2(uuid, text)
  to service_role;

commit;
