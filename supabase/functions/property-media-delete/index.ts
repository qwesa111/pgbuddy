import { createClient } from 'npm:@supabase/supabase-js@2';
import { authenticate, consumeRateLimit, isActiveOwner } from '../_shared/auth.ts';
import { errorResponse, jsonResponse, preflight, readJson } from '../_shared/http.ts';
import { createR2Clients, deleteObject, isMissingObjectError, summarizeR2Error } from '../_shared/r2.ts';

function matchesSecret(candidate: string, expected: string): boolean {
  const encoder = new TextEncoder();
  const candidateBytes = encoder.encode(candidate);
  const expectedBytes = encoder.encode(expected);
  if (candidateBytes.length !== expectedBytes.length) return false;
  let difference = 0;
  for (let index = 0; index < candidateBytes.length; index += 1) {
    difference |= candidateBytes[index] ^ expectedBytes[index];
  }
  return difference === 0;
}

async function releaseCleanupClaim(
  serviceClient: ReturnType<typeof createClient>,
  photoId: string,
  claimToken: string,
): Promise<void> {
  const { error } = await serviceClient.rpc('service_release_property_photo_cleanup', {
    p_photo_id: photoId,
    p_claim_token: claimToken,
  });
  if (error) console.error('photo cleanup claim release failed', { code: error.code });
}

async function runCleanup(request: Request): Promise<Response> {
  const expectedSecret = Deno.env.get('PHOTO_CLEANUP_SECRET');
  const providedSecret = request.headers.get('x-photo-cleanup-secret');
  if (!expectedSecret || !providedSecret || !matchesSecret(providedSecret, expectedSecret)) {
    return errorResponse(request, expectedSecret ? 401 : 503, 'cleanup_unauthorized', 'Scheduled storage cleanup is not authorized.');
  }

  const supabaseUrl = Deno.env.get('SUPABASE_URL');
  const serviceRoleKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  if (!supabaseUrl || !serviceRoleKey) {
    return errorResponse(request, 503, 'cleanup_configuration_missing', 'Storage cleanup is not configured.');
  }

  try {
    const serviceClient = createClient(supabaseUrl, serviceRoleKey, {
      auth: { persistSession: false, autoRefreshToken: false },
    });
    const r2 = createR2Clients();
    const { data: claimed, error: claimError } = await serviceClient.rpc(
      'service_claim_property_photo_cleanup',
      { p_limit: 25 },
    );
    if (claimError || !claimed) {
      return errorResponse(request, 503, 'cleanup_claim_failed', 'Eligible storage cleanup could not be claimed.');
    }

    let cleaned = 0;
    let failed = 0;
    for (const item of claimed) {
      if (item.bucket_name !== r2.config.stagingBucket) {
        failed += 1;
        await releaseCleanupClaim(serviceClient, item.photo_id, item.claim_token);
        continue;
      }

      try {
        const objectKeys = item.upload_only
          ? [item.upload_object_key]
          : [item.object_key, item.upload_object_key];
        for (const objectKey of new Set(objectKeys.filter((key): key is string => typeof key === 'string' && key.length > 0))) {
          try {
            await deleteObject(r2.client, item.bucket_name, objectKey);
          } catch (error) {
            if (!isMissingObjectError(error)) throw error;
          }
        }
      } catch (error) {
        failed += 1;
        await releaseCleanupClaim(serviceClient, item.photo_id, item.claim_token);
        continue;
      }

      const { error: completeError } = await serviceClient.rpc(
        'service_complete_property_photo_cleanup',
        { p_photo_id: item.photo_id, p_claim_token: item.claim_token },
      );
      if (completeError) {
        failed += 1;
        await releaseCleanupClaim(serviceClient, item.photo_id, item.claim_token);
        continue;
      }
      cleaned += 1;
    }
    return jsonResponse(request, { claimed: claimed.length, cleaned, failed }, failed ? 503 : 200);
  } catch (error) {
    if (error instanceof Error && error.message.startsWith('R2_CONFIGURATION_')) {
      return errorResponse(request, 503, 'r2_configuration_missing', 'Property media storage is not configured.');
    }
    if (error instanceof Error && error.message === 'R2_BUCKETS_MUST_BE_SEPARATE') {
      return errorResponse(request, 503, 'r2_bucket_configuration_invalid', 'Private staging and approved media buckets must be separate.');
    }
    console.error('property media cleanup failed', summarizeR2Error(error));
    return errorResponse(request, 503, 'cleanup_failed', 'Scheduled storage cleanup must be retried.');
  }
}

Deno.serve(async (request) => {
  const options = preflight(request);
  if (options) return options;
  if (request.method !== 'POST') return errorResponse(request, 405, 'method_not_allowed', 'Use POST for property media requests.');
  if (request.headers.has('x-photo-cleanup-secret')) return runCleanup(request);

  const context = await authenticate(request);
  if (!context) return errorResponse(request, 401, 'unauthenticated', 'Sign in to remove property photographs.');
  if (!await isActiveOwner(context)) return errorResponse(request, 403, 'owner_required', 'An active Owner account is required.');

  const body = await readJson(request);
  const photoId = typeof body?.photoId === 'string' ? body.photoId : '';
  const revisionId = typeof body?.revisionId === 'string' ? body.revisionId : '';
  if (!/^[0-9a-f-]{36}$/i.test(photoId)
    || revisionId && !/^[0-9a-f-]{36}$/i.test(revisionId)) {
    return errorResponse(request, 400, 'invalid_photo', 'The photograph could not be identified.');
  }

  try {
    if (!await consumeRateLimit(context, 'delete', 30)) {
      return errorResponse(request, 429, 'rate_limited', 'Too many photo removal requests. Wait one minute and retry.');
    }
    const { data: photo, error: photoError } = await context.serviceClient
      .from('property_photos')
      .select('id,property_id,object_key,bucket_name,upload_status,created_by')
      .eq('id', photoId)
      .maybeSingle();
    if (photoError) return errorResponse(request, 503, 'photo_lookup_failed', 'The photograph could not be checked.');
    if (!photo || photo.created_by !== context.user.id) {
      return errorResponse(request, 404, 'photo_not_found', 'The photograph was not found.');
    }
    const r2 = createR2Clients();
    if (photo.bucket_name !== r2.config.stagingBucket) {
      return errorResponse(request, 404, 'photo_not_found', 'The photograph was not found.');
    }
    if (photo.upload_status === 'DELETED') {
      return jsonResponse(request, { photoId, status: 'DELETED', idempotent: true });
    }

    const { data: property, error: propertyError } = await context.serviceClient
      .from('properties')
      .select('id,owner_id,approval_status,deleted_at')
      .eq('id', photo.property_id)
      .maybeSingle();
    if (propertyError) return errorResponse(request, 503, 'property_lookup_failed', 'The property could not be checked.');
    if (!property || property.owner_id !== context.user.id || property.deleted_at) {
      return errorResponse(request, 404, 'property_not_found', 'Property was not found.');
    }
    if (!['DRAFT', 'CORRECTIONS_REQUIRED'].includes(property.approval_status)
      && !(revisionId && property.approval_status === 'APPROVED')) {
      return errorResponse(request, 409, 'property_locked', 'Photographs can only be removed from a draft or correction request.');
    }

    const { data: deleteResult, error: deleteRecordError } = await context.serviceClient.rpc(
      revisionId ? 'service_delete_property_photo_v3' : 'service_delete_property_photo',
      revisionId
        ? { p_user_id: context.user.id, p_photo_id: photoId, p_revision_id: revisionId }
        : { p_user_id: context.user.id, p_photo_id: photoId },
    );
    if (deleteRecordError) {
      if (deleteRecordError.message.includes('PROPERTY_NOT_EDITABLE')) {
        return errorResponse(request, 409, 'property_locked', 'Photographs can only be removed from a draft or correction request.');
      }
      return errorResponse(request, 503, 'photo_metadata_update_failed', 'The photograph could not be removed from its property.');
    }
    return jsonResponse(request, {
      photoId,
      status: deleteResult?.status ?? 'DELETE_PENDING',
      cleanupPending: deleteResult?.status !== 'DELETED',
    }, deleteResult?.status === 'DELETED' ? 200 : 202);
  } catch (error) {
    if (error instanceof Error && error.message.startsWith('R2_CONFIGURATION_')) {
      return errorResponse(request, 503, 'r2_configuration_missing', 'Property media storage is not configured. Contact support.');
    }
    if (error instanceof Error && error.message === 'R2_BUCKETS_MUST_BE_SEPARATE') {
      return errorResponse(request, 503, 'r2_bucket_configuration_invalid', 'Private staging and approved media buckets must be separate.');
    }
    if (error instanceof Error && error.message === 'PROPERTY_RATE_LIMIT_UNAVAILABLE') {
      return errorResponse(request, 503, 'rate_limiter_unavailable', 'Photo removal protection is temporarily unavailable.');
    }
    console.error('property-media-delete failed', summarizeR2Error(error));
    return errorResponse(request, 502, 'photo_delete_failed', 'The photograph could not be removed from storage.');
  }
});
