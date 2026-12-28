import { authenticate, isActiveOwner, isActiveSuperAdmin } from '../_shared/auth.ts';
import { errorResponse, jsonResponse, preflight, readJson } from '../_shared/http.ts';
import { generatePropertyQr } from '../_shared/property-qr.ts';

Deno.serve(async (request) => {
  const options = preflight(request);
  if (options) return options;
  if (request.method !== 'POST') {
    return errorResponse(request, 405, 'method_not_allowed', 'Use POST to generate a property QR code.');
  }

  const context = await authenticate(request);
  if (!context) return errorResponse(request, 401, 'unauthenticated', 'Sign in to generate a property QR code.');
  const [ownerAllowed, adminAllowed] = await Promise.all([
    isActiveOwner(context),
    isActiveSuperAdmin(context),
  ]);
  if (!ownerAllowed && !adminAllowed) {
    return errorResponse(request, 403, 'owner_or_admin_required', 'An active property owner or Super Admin AAL2 session is required.');
  }

  const body = await readJson(request);
  const propertyId = typeof body?.propertyId === 'string' ? body.propertyId.toLowerCase() : '';
  if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/.test(propertyId)) {
    return errorResponse(request, 400, 'invalid_property_id', 'Provide a valid property ID.');
  }

  try {
    if (ownerAllowed && !adminAllowed) {
      const { data: property, error: propertyError } = await context.serviceClient
        .from('properties')
        .select('owner_id,deleted_at')
        .eq('id', propertyId)
        .maybeSingle();
      if (propertyError) {
        return errorResponse(request, 503, 'property_lookup_failed', 'Property ownership could not be verified.');
      }
      if (!property || property.owner_id !== context.user.id || property.deleted_at) {
        return errorResponse(request, 404, 'property_not_found', 'Property was not found.');
      }
    }
    const result = await generatePropertyQr(context.serviceClient, propertyId);
    const { data: metadata, error: metadataError } = await context.userClient.rpc(
      'get_property_qr_metadata_v1',
      { p_property_id: propertyId },
    );
    if (metadataError || !metadata) {
      console.error('property QR metadata refresh failed', {
        propertyId,
        code: metadataError?.code ?? 'empty_response',
      });
      return errorResponse(request, 503, 'qr_metadata_refresh_failed', 'The QR refresh finished, but the latest QR details could not be loaded. Refresh and retry.');
    }
    return jsonResponse(request, { propertyId, status: result.status, metadata });
  } catch (error) {
    if (error instanceof Error && /^QR_APP_BASE_URL_(MISSING|INVALID)$/.test(error.message)) {
      return errorResponse(request, 503, 'qr_configuration_error', 'Property approval is preserved. Configure APP_BASE_URL as the real HTTPS application origin in Supabase Edge secrets, then retry QR generation.');
    }
    console.error('property QR generation failed', {
      propertyId,
      message: error instanceof Error ? error.message : 'Unknown error',
    });
    return errorResponse(request, 503, 'qr_generation_failed', 'The QR code could not be generated. Retry after checking the property status.');
  }
});
