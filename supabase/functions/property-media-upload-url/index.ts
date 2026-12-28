import { authenticate, consumeRateLimit, isActiveOwner } from '../_shared/auth.ts';
import { errorResponse, jsonResponse, preflight, readJson } from '../_shared/http.ts';
import { createR2Clients, createUploadUrl } from '../_shared/r2.ts';

const MAX_FILE_BYTES = 10 * 1024 * 1024;
const MAX_PROPERTY_PHOTOS = 7;
const MIME_EXTENSIONS: Record<string, string> = {
  'image/jpeg': 'jpg',
  'image/png': 'png',
  'image/webp': 'webp',
};

Deno.serve(async (request) => {
  const options = preflight(request);
  if (options) return options;
  if (request.method !== 'POST') return errorResponse(request, 405, 'method_not_allowed', 'Use POST for property media requests.');

  const context = await authenticate(request);
  if (!context) return errorResponse(request, 401, 'unauthenticated', 'Sign in to upload property photographs.');
  if (!await isActiveOwner(context)) return errorResponse(request, 403, 'owner_required', 'An active Owner account is required.');

  const body = await readJson(request);
  const propertyId = typeof body?.propertyId === 'string' ? body.propertyId : '';
  const requestedPhotoId = typeof body?.photoId === 'string' ? body.photoId : '';
  const revisionId = typeof body?.revisionId === 'string' ? body.revisionId : '';
  const replacesPhotoId = typeof body?.replacesPhotoId === 'string' ? body.replacesPhotoId : '';
  const contentType = typeof body?.contentType === 'string' ? body.contentType : '';
  const fileSizeBytes = typeof body?.fileSizeBytes === 'number' ? body.fileSizeBytes : 0;
  if (!/^[0-9a-f-]{36}$/i.test(propertyId)
    || requestedPhotoId && !/^[0-9a-f-]{36}$/i.test(requestedPhotoId)
    || revisionId && !/^[0-9a-f-]{36}$/i.test(revisionId)
    || replacesPhotoId && !/^[0-9a-f-]{36}$/i.test(replacesPhotoId)
    || !MIME_EXTENSIONS[contentType]
    || !Number.isInteger(fileSizeBytes)
    || fileSizeBytes < 1
    || fileSizeBytes > MAX_FILE_BYTES) {
    return errorResponse(request, 400, 'invalid_upload', 'Choose a JPEG, PNG, or WebP image up to 10 MB.');
  }

  try {
    const r2 = createR2Clients();
    if (!await consumeRateLimit(context, 'upload_url', 30)) {
      return errorResponse(request, 429, 'rate_limited', 'Too many upload requests. Wait one minute and retry.');
    }

    const photoId = requestedPhotoId || crypto.randomUUID();
    const objectKey = `properties/${propertyId}/final/${photoId}.${MIME_EXTENSIONS[contentType]}`;
    let uploadObjectKey = `properties/${propertyId}/uploads/${photoId}/${crypto.randomUUID()}.${MIME_EXTENSIONS[contentType]}`;
    if (requestedPhotoId) {
      const { data: existingPhoto, error: existingPhotoError } = await context.serviceClient
        .from('property_photos')
        .select('property_id,created_by,bucket_name,upload_status,upload_object_key,revision_id')
        .eq('id', photoId)
        .maybeSingle();
      if (existingPhotoError) {
        return errorResponse(request, 503, 'upload_record_lookup_failed', 'The existing upload reservation could not be checked.');
      }
      if (existingPhoto
        && existingPhoto.property_id === propertyId
        && existingPhoto.created_by === context.user.id
        && existingPhoto.bucket_name === r2.config.stagingBucket
        && existingPhoto.upload_status === 'PENDING'
        && (revisionId ? existingPhoto.revision_id === revisionId : existingPhoto.revision_id === null)
        && typeof existingPhoto.upload_object_key === 'string') {
        uploadObjectKey = existingPhoto.upload_object_key;
      }
    }
    const { data: reservation, error: reservationError } = await context.serviceClient.rpc(
      'service_reserve_property_photo_v3',
      {
        p_user_id: context.user.id,
        p_property_id: propertyId,
        p_photo_id: photoId,
        p_bucket_name: r2.config.stagingBucket,
        p_object_key: objectKey,
        p_upload_object_key: uploadObjectKey,
        p_content_type: contentType,
        p_file_size_bytes: fileSizeBytes,
        p_replaces_photo_id: replacesPhotoId || null,
        p_revision_id: revisionId || null,
      },
    );
    if (reservationError) {
      if (reservationError.message.includes('PHOTO_LIMIT_REACHED')) {
        return errorResponse(request, 409, 'photo_limit_reached', `A property can have no more than ${MAX_PROPERTY_PHOTOS} photographs.`);
      }
      if (reservationError.message.includes('PROPERTY_NOT_EDITABLE')) {
        return errorResponse(request, 409, 'property_locked', 'Photographs can only be changed on a draft or correction request.');
      }
      if (reservationError.message.includes('UPLOAD_NOT_RETRYABLE')) {
        return errorResponse(request, 409, 'upload_not_retryable', 'This photograph is no longer awaiting upload.');
      }
      if (reservationError.message.includes('UPLOAD_FINALIZATION_IN_PROGRESS')) {
        return errorResponse(request, 409, 'upload_finalization_in_progress', 'This photograph is already being finalized. Retry shortly.');
      }
      if (reservationError.message.includes('PHOTO_TO_REPLACE_NOT_FOUND')) {
        return errorResponse(request, 409, 'photo_to_replace_not_found', 'The photograph selected for replacement is no longer available.');
      }
      if (reservationError.message.includes('REPLACEMENT_ALREADY_RESERVED')) {
        return errorResponse(request, 409, 'replacement_already_reserved', 'A replacement upload for this photograph is already in progress.');
      }
      if (reservationError.message.includes('PHOTO_OBJECT_KEY_CONFLICT')) {
        return errorResponse(request, 409, 'photo_object_key_conflict', 'This storage key is already associated with another photograph.');
      }
      if (reservationError.message.includes('PHOTO_UPLOAD_KEY_CONFLICT')) {
        return errorResponse(request, 409, 'photo_upload_key_conflict', 'A temporary upload key conflict prevented the upload.');
      }
      if (reservationError.message.includes('PHOTO_NOT_FOUND')) {
        return errorResponse(request, 404, 'property_not_found', 'Property was not found.');
      }
      return errorResponse(request, 503, 'upload_record_failed', 'The pending upload could not be reserved.');
    }
    if (reservation?.status !== 'PENDING') {
      return errorResponse(request, 409, 'upload_reservation_expired', 'This upload reservation expired. Start a new upload to continue.');
    }
    const reservedUploadObjectKey = typeof reservation?.uploadObjectKey === 'string'
      ? reservation.uploadObjectKey
      : '';
    if (!reservedUploadObjectKey) {
      return errorResponse(request, 503, 'upload_reservation_invalid', 'The upload reservation did not include a temporary storage key.');
    }

    let uploadUrl: string;
    try {
      uploadUrl = await createUploadUrl(r2.client, r2.config.stagingBucket, reservedUploadObjectKey, contentType);
    } catch (error) {
      const { error: releaseError } = await context.serviceClient.rpc(
        revisionId ? 'service_reject_property_photo_v3' : 'service_reject_property_photo',
        revisionId
          ? { p_user_id: context.user.id, p_photo_id: photoId, p_revision_id: revisionId }
          : { p_user_id: context.user.id, p_photo_id: photoId },
      );
      if (releaseError) {
        return errorResponse(request, 503, 'upload_reservation_cleanup_pending', 'The upload URL could not be created and the reservation needs cleanup.');
      }
      throw error;
    }
    return jsonResponse(request, {
      photoId,
      uploadUrl,
      expiresInSeconds: 300,
      expiresAt: reservation?.expiresAt ?? null,
      requiredHeaders: { 'Content-Type': contentType },
    });
  } catch (error) {
    if (error instanceof Error && error.message.startsWith('R2_CONFIGURATION_')) {
      return errorResponse(request, 503, 'r2_configuration_missing', 'Property media storage is not configured. Contact support.');
    }
    if (error instanceof Error && error.message === 'R2_BUCKETS_MUST_BE_SEPARATE') {
      return errorResponse(request, 503, 'r2_bucket_configuration_invalid', 'Private staging and approved media buckets must be separate.');
    }
    if (error instanceof Error && error.message === 'PROPERTY_RATE_LIMIT_UNAVAILABLE') {
      return errorResponse(request, 503, 'rate_limiter_unavailable', 'Upload protection is temporarily unavailable.');
    }
    return errorResponse(request, 502, 'upload_url_unavailable', 'A secure upload URL could not be created. Retry shortly.');
  }
});
