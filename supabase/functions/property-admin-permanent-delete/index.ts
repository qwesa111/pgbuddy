import { authenticate, isActiveSuperAdmin } from '../_shared/auth.ts';
import { errorResponse, jsonResponse, preflight, readJson, isAllowedOrigin } from '../_shared/http.ts';
import { createR2Clients, deleteObject, isMissingObjectError, summarizeR2Error } from '../_shared/r2.ts';
import { deletionRpcError, isRecord, PROPERTY_UUID, removeDeletionMedia, validateDeletionManifest } from '../_shared/property-deletion.ts';

Deno.serve(async (request) => {
  const options = preflight(request);
  if (options) return options;
  if (!isAllowedOrigin(request.headers.get('origin'))) return errorResponse(request, 403, 'origin_not_allowed', 'Application origin is not allowed.');
  if (request.method !== 'POST') return errorResponse(request, 405, 'method_not_allowed', 'Use POST to delete a property.');
  const rpcFailure = (error: { code: string; message: string }) => {
    const failure = deletionRpcError(error.code, error.message);
    console.error('property deletion RPC failed', { code: error.code, kind: failure.code });
    return errorResponse(request, failure.status, failure.code, failure.message);
  };
  try {
    const context = await authenticate(request);
    if (!context) return errorResponse(request, 401, 'unauthenticated', 'Your session has expired. Sign in again.');
    if (context.aal !== 'aal2') return errorResponse(request, 403, 'mfa_required', 'Complete MFA verification before deleting a property.');
    if (!await isActiveSuperAdmin(context)) return errorResponse(request, 403, 'admin_required', 'An active Super Admin account is required.');
    const body = await readJson(request);
    const propertyId = typeof body?.propertyId === 'string' ? body.propertyId.toLowerCase() : '';
    const reason = typeof body?.reason === 'string' ? body.reason.trim() : '';
    const propertyCode = typeof body?.propertyCode === 'string' ? body.propertyCode : '';
    const confirmed = body?.confirmed === true;
    if (!PROPERTY_UUID.test(propertyId)) return errorResponse(request, 400, 'invalid_delete_request', 'A valid property UUID is required.');
    if (reason.length < 10 || reason.length > 2000) return errorResponse(request, 400, 'invalid_delete_request', 'The deletion reason must contain 10 to 2000 characters.');
    if (!propertyCode.trim()) return errorResponse(request, 400, 'invalid_delete_request', 'The exact property code confirmation is required.');
    if (!confirmed) return errorResponse(request, 400, 'invalid_delete_request', 'Explicit confirmation is required.');
    let r2: ReturnType<typeof createR2Clients>;
    try { r2 = createR2Clients(); } catch (error) {
      console.error('property deletion R2 configuration failed', summarizeR2Error(error));
      return errorResponse(request, 503, 'media_cleanup_unavailable', 'Media cleanup is not configured. Contact the administrator.');
    }
    // Atomic backup, administrative closure and permanent operational removal.
    // No R2 object is removed until this transaction has committed successfully.
    const { data: prepared, error: prepareError } = await context.userClient.rpc('admin_delete_property_v2', {
      p_property_id: propertyId, p_reason: reason, p_property_code: propertyCode, p_confirm: confirmed,
    });
    if (prepareError) return rpcFailure(prepareError);
    if (!isRecord(prepared) || typeof prepared.jobId !== 'string' || !PROPERTY_UUID.test(prepared.jobId)
      || prepared.propertyId !== propertyId || !Array.isArray(prepared.mediaManifest)) {
      return errorResponse(request, 503, 'delete_manifest_invalid', 'The database operation returned an invalid cleanup manifest. Refresh Deleted Properties History before retrying.');
    }
    if (prepared.status === 'COMPLETED') return jsonResponse(request, { propertyId, status: 'DELETED' });
    let objects: ReturnType<typeof validateDeletionManifest>;
    try { objects = validateDeletionManifest(prepared.mediaManifest, propertyId, r2.config.stagingBucket, r2.config.approvedBucket); }
    catch (error) {
      console.error('property deletion manifest rejected', { jobId: prepared.jobId, message: error instanceof Error ? error.message : 'Invalid manifest' });
      return errorResponse(request, 409, 'delete_manifest_invalid', 'The removed property has an invalid media manifest. No media was removed by this attempt. Ask an administrator to inspect its stored media relationships.');
    }
    const qrEntry = prepared.qrManifest;
    const mediaObjects = [...objects];
    if (qrEntry !== null && qrEntry !== undefined) {
      const expectedKey = isRecord(qrEntry)
        && typeof qrEntry.token === 'string'
        && /^[0-9a-f]{32}$/.test(qrEntry.token)
        ? `properties/${propertyId}/qr/${qrEntry.token}.png`
        : '';
      if (!isRecord(qrEntry) || !expectedKey || qrEntry.objectKey !== expectedKey) {
        return errorResponse(request, 409, 'delete_manifest_invalid', 'The removed property QR object does not match its stored identity. No media was removed by this attempt.');
      }
      mediaObjects.push({ bucket: r2.config.approvedBucket, key: expectedKey });
    }
    try { await removeDeletionMedia(mediaObjects, (bucket, key) => deleteObject(r2.client, bucket, key), isMissingObjectError); }
    catch (error) {
      console.error('property media purge failed', summarizeR2Error(error));
      return errorResponse(request, 503, 'media_cleanup_incomplete', 'The property was removed and its history preserved. Media cleanup is pending; retry from Deleted Properties History.');
    }
    const { error: completeError } = await context.serviceClient.rpc('service_complete_property_cleanup_v2', {
      p_job_id: prepared.jobId,
    });
    if (completeError) return rpcFailure(completeError);
    return jsonResponse(request, { propertyId, status: 'DELETED' });
  } catch (error) {
    console.error('property deletion request failed', { name: error instanceof Error ? error.name : 'UnknownError' });
    return errorResponse(request, 503, 'delete_service_unavailable', 'The deletion service could not finish. Refresh the property list and Deleted Properties History before retrying.');
  }
});
