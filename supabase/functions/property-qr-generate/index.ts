import { authenticate, isActiveSuperAdmin } from '../_shared/auth.ts';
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
  if (!await isActiveSuperAdmin(context)) {
    return errorResponse(request, 403, 'admin_aal2_required', 'An active Super Admin AAL2 session is required.');
  }

  const body = await readJson(request);
  const propertyId = typeof body?.propertyId === 'string' ? body.propertyId.toLowerCase() : '';
  if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/.test(propertyId)) {
    return errorResponse(request, 400, 'invalid_property_id', 'Provide a valid property ID.');
  }

  try {
    const result = await generatePropertyQr(context.serviceClient, propertyId);
    return jsonResponse(request, { propertyId, status: result.status });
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
