import { authenticate, consumeRateLimit, isActiveOwner } from '../_shared/auth.ts';
import type { AuthContext } from '../_shared/auth.ts';
import { errorResponse, jsonResponse, preflight, readJson } from '../_shared/http.ts';
import {
  createR2Clients,
  detectImage,
  finalizeStagingObject,
  objectExists,
  readObject,
} from '../_shared/r2.ts';

const MAX_FILE_BYTES = 10 * 1024 * 1024;
const MAX_DIMENSION = 12000;
const MAX_PIXEL_COUNT = 50000000;

async function rejectUpload(context: AuthContext, photoId: string, revisionId: string | null): Promise<void> {
  const rpcName = revisionId ? 'service_reject_property_photo_v3' : 'service_reject_property_photo';
  const { error } = await context.serviceClient.rpc(rpcName, {
    p_user_id: context.user.id,
    p_photo_id: photoId,
    ...(revisionId ? { p_revision_id: revisionId } : {}),
  });
  if (error) throw new Error('PROPERTY_PHOTO_REJECTION_RECORD_FAILED');
}

async function cancelFinalization(context: AuthContext, photoId: string, token: string): Promise<void> {
  const { error } = await context.serviceClient.rpc('service_cancel_property_photo_finalization', {
    p_user_id: context.user.id,
    p_photo_id: photoId,
    p_finalization_token: token,
  });
  if (error && !error.message.includes('PHOTO_FINALIZATION_CLAIM_STALE')) {
    throw new Error('PROPERTY_PHOTO_FINALIZATION_RELEASE_FAILED');
  }
}

Deno.serve(async (request) => {
  const options = preflight(request);
  if (options) return options;
  if (request.method !== 'POST') return errorResponse(request, 405, 'method_not_allowed', 'Use POST for property media requests.');

  const context = await authenticate(request);
  if (!context) return errorResponse(request, 401, 'unauthenticated', 'Sign in to confirm property photographs.');
  if (!await isActiveOwner(context)) return errorResponse(request, 403, 'owner_required', 'An active Owner account is required.');

  const body = await readJson(request);
  const photoId = typeof body?.photoId === 'string' ? body.photoId : '';
  const revisionId = typeof body?.revisionId === 'string' ? body.revisionId : '';
  if (!/^[0-9a-f-]{36}$/i.test(photoId)
    || revisionId && !/^[0-9a-f-]{36}$/i.test(revisionId)) {
    return errorResponse(request, 400, 'invalid_photo', 'The uploaded photograph could not be identified.');
  }

  let finalizationClaim: { photoId: string; token: string } | null = null;
  try {
    if (!await consumeRateLimit(context, 'confirm', 60)) {
      return errorResponse(request, 429, 'rate_limited', 'Too many confirmation requests. Wait one minute and retry.');
    }
    const r2 = createR2Clients();
    const { data: foundPhoto, error: photoError } = await context.serviceClient
      .from('property_photos')
      .select('id,property_id,bucket_name,object_key,upload_object_key,upload_expires_at,content_type,file_size_bytes,upload_status,created_by,checksum,image_width,image_height')
      .eq('id', photoId)
      .maybeSingle();
    if (photoError) return errorResponse(request, 503, 'photo_lookup_failed', 'The uploaded photograph could not be verified.');
    let photo = foundPhoto;
    if (!photo || photo.created_by !== context.user.id || photo.bucket_name !== r2.config.stagingBucket) {
      return errorResponse(request, 404, 'photo_not_found', 'The uploaded photograph was not found.');
    }
    const { data: property, error: propertyError } = await context.serviceClient
      .from('properties')
      .select('id,owner_id,approval_status,publication_status,deleted_at')
      .eq('id', photo.property_id)
      .maybeSingle();
    if (propertyError) return errorResponse(request, 503, 'property_lookup_failed', 'Property ownership could not be verified.');
    if (!property || property.owner_id !== context.user.id || property.deleted_at) {
      return errorResponse(request, 404, 'property_not_found', 'Property was not found.');
    }
    if (photo.upload_status === 'PENDING'
      && !['DRAFT', 'CORRECTIONS_REQUIRED'].includes(property.approval_status)
      && !(revisionId && property.approval_status === 'APPROVED')) {
      return errorResponse(request, 409, 'property_locked', 'Photographs can only be confirmed for a draft or correction request.');
    }
    if (photo.upload_status === 'PENDING') {
      const { data: claim, error: claimError } = await context.serviceClient.rpc(
        revisionId ? 'service_begin_property_photo_finalization_v3' : 'service_begin_property_photo_finalization',
        revisionId
          ? { p_user_id: context.user.id, p_photo_id: photo.id, p_revision_id: revisionId }
          : { p_user_id: context.user.id, p_photo_id: photo.id },
      );
      if (claimError) {
        if (claimError.message.includes('UPLOAD_EXPIRED')) {
          return errorResponse(request, 409, 'upload_expired', 'This upload reservation expired. Start a new upload to continue.');
        }
        if (claimError.message.includes('UPLOAD_CLEANUP_CLAIMED')) {
          return errorResponse(request, 409, 'upload_cleanup_started', 'This expired upload is already queued for cleanup. Start a new upload to continue.');
        }
        if (claimError.message.includes('UPLOAD_FINALIZATION_IN_PROGRESS')) {
          return errorResponse(request, 409, 'upload_finalization_in_progress', 'This photograph is already being finalized. Retry shortly.');
        }
        if (claimError.message.includes('PROPERTY_NOT_EDITABLE')) {
          return errorResponse(request, 409, 'property_locked', 'Photographs can only be confirmed for a draft or correction request.');
        }
        return errorResponse(request, 409, 'upload_not_pending', 'This photograph is no longer awaiting verification.');
      }
      if (claim?.status === 'FINALIZING' && typeof claim.finalizationToken === 'string') {
        finalizationClaim = { photoId: photo.id, token: claim.finalizationToken };
      } else if (claim?.status === 'VERIFIED') {
        const { data: refreshedPhoto, error: refreshError } = await context.serviceClient
          .from('property_photos')
          .select('id,property_id,bucket_name,object_key,upload_object_key,upload_expires_at,content_type,file_size_bytes,upload_status,created_by,checksum,image_width,image_height')
          .eq('id', photo.id)
          .maybeSingle();
        if (refreshError || !refreshedPhoto) {
          return errorResponse(request, 503, 'photo_lookup_failed', 'The uploaded photograph could not be verified.');
        }
        photo = refreshedPhoto;
      } else {
        return errorResponse(request, 409, 'upload_not_pending', 'This photograph is no longer awaiting verification.');
      }
    }
    if (photo.upload_status !== 'PENDING' && photo.upload_status !== 'VERIFIED') {
      return errorResponse(request, 409, 'upload_not_pending', 'This photograph is not awaiting verification.');
    }
    if (photo.upload_status === 'PENDING'
      && (!photo.upload_expires_at || Date.parse(photo.upload_expires_at) <= Date.now())) {
      if (finalizationClaim) {
        await cancelFinalization(context, finalizationClaim.photoId, finalizationClaim.token);
        finalizationClaim = null;
      }
      return errorResponse(request, 409, 'upload_expired', 'This upload reservation expired. Start a new upload to continue.');
    }

    const sourceObjectKey = photo.upload_status === 'VERIFIED' ? photo.object_key : photo.upload_object_key;
    if (!sourceObjectKey) {
      if (finalizationClaim) {
        await cancelFinalization(context, finalizationClaim.photoId, finalizationClaim.token);
        finalizationClaim = null;
      }
      return errorResponse(request, 409, 'upload_not_pending', 'This photograph has no active temporary upload.');
    }

    let head: { size: number; contentType: string | null };
    try {
      head = await objectExists(r2.client, r2.config.stagingBucket, sourceObjectKey);
    } catch {
      if (photo.upload_status === 'VERIFIED') {
        return errorResponse(request, 409, 'verified_object_missing', 'The verified photograph is no longer present in private storage.');
      }
      if (finalizationClaim) {
        await cancelFinalization(context, finalizationClaim.photoId, finalizationClaim.token);
        finalizationClaim = null;
      }
      return errorResponse(request, 422, 'object_missing', 'The image upload was not found in storage. Upload it again.');
    }
    if (head.size !== photo.file_size_bytes || head.size < 1 || head.size > MAX_FILE_BYTES) {
      if (photo.upload_status === 'VERIFIED') {
        return errorResponse(request, 409, 'verified_media_changed', 'The stored photograph no longer matches its verified metadata.');
      }
      await rejectUpload(context, photo.id, revisionId || null);
      return errorResponse(request, 422, 'invalid_image_size', 'The uploaded image did not match its declared size and was queued for storage cleanup.');
    }

    let bytes: Uint8Array;
    try {
      bytes = await readObject(r2.client, r2.config.stagingBucket, sourceObjectKey);
    } catch {
      if (photo.upload_status === 'VERIFIED') {
        return errorResponse(request, 409, 'verified_object_unreadable', 'The verified photograph could not be read from private storage.');
      }
      if (finalizationClaim) {
        await cancelFinalization(context, finalizationClaim.photoId, finalizationClaim.token);
        finalizationClaim = null;
      }
      return errorResponse(request, 422, 'object_unreadable', 'The uploaded image could not be read. Upload it again.');
    }
    const image = detectImage(bytes);
    const digest = await crypto.subtle.digest('SHA-256', bytes);
    const checksum = Array.from(new Uint8Array(digest), (byte) => byte.toString(16).padStart(2, '0')).join('');
    if (!image
      || image.contentType !== photo.content_type
      || (head.contentType && head.contentType !== image.contentType)
      || image.width < 1 || image.height < 1
      || image.width > MAX_DIMENSION || image.height > MAX_DIMENSION
      || image.width * image.height > MAX_PIXEL_COUNT) {
      if (photo.upload_status === 'VERIFIED') {
        return errorResponse(request, 409, 'verified_media_changed', 'The stored photograph no longer matches its verified metadata.');
      }
      await rejectUpload(context, photo.id, revisionId || null);
      return errorResponse(request, 422, 'invalid_image_content', 'The uploaded file is not a supported image and was queued for storage cleanup.');
    }

    if (photo.upload_status === 'VERIFIED'
      && (photo.checksum !== checksum
        || photo.image_width !== image.width
        || photo.image_height !== image.height)) {
      return errorResponse(request, 409, 'verified_media_changed', 'The stored photograph no longer matches its verified metadata.');
    }

    if (photo.upload_status === 'PENDING') {
      if (!photo.upload_object_key || !finalizationClaim) {
        return errorResponse(request, 409, 'upload_not_pending', 'This photograph has no active temporary upload.');
      }
      await finalizeStagingObject(
        r2.client,
        r2.config.stagingBucket,
        photo.upload_object_key,
        photo.object_key,
        image.contentType,
      );
      const finalizedHead = await objectExists(r2.client, r2.config.stagingBucket, photo.object_key);
      if (finalizedHead.size !== head.size || finalizedHead.contentType !== image.contentType) {
        await cancelFinalization(context, finalizationClaim.photoId, finalizationClaim.token);
        finalizationClaim = null;
        return errorResponse(request, 502, 'finalized_media_verification_failed', 'The finalized private photograph did not match the verified upload.');
      }
      const finalizedBytes = await readObject(r2.client, r2.config.stagingBucket, photo.object_key);
      const finalizedImage = detectImage(finalizedBytes);
      const finalizedDigest = await crypto.subtle.digest('SHA-256', finalizedBytes);
      const finalizedChecksum = Array.from(
        new Uint8Array(finalizedDigest),
        (byte) => byte.toString(16).padStart(2, '0'),
      ).join('');
      if (!finalizedImage
        || finalizedBytes.length !== head.size
        || finalizedImage.contentType !== image.contentType
        || finalizedImage.width !== image.width
        || finalizedImage.height !== image.height
        || finalizedChecksum !== checksum) {
        await cancelFinalization(context, finalizationClaim.photoId, finalizationClaim.token);
        finalizationClaim = null;
        return errorResponse(request, 502, 'finalized_media_verification_failed', 'The finalized private photograph did not match the verified upload.');
      }
    }

    const { data: confirmation, error: confirmError } = await context.serviceClient.rpc(
      revisionId ? 'service_confirm_property_photo_v3' : 'service_confirm_property_photo_v2',
      {
        p_user_id: context.user.id,
        p_photo_id: photo.id,
        ...(revisionId ? { p_revision_id: revisionId } : {}),
        p_upload_object_key: photo.upload_object_key,
        p_finalization_token: finalizationClaim?.token ?? null,
        p_checksum: checksum,
        p_image_width: image.width,
        p_image_height: image.height,
      },
    );
    if (confirmError) {
      if (finalizationClaim) {
        await cancelFinalization(context, finalizationClaim.photoId, finalizationClaim.token);
        finalizationClaim = null;
      }
      if (confirmError.message.includes('DUPLICATE_IMAGE')) {
        await rejectUpload(context, photo.id, revisionId || null);
        return errorResponse(request, 409, 'duplicate_image', 'This photograph is already uploaded to the property. Choose a different image; the duplicate upload is queued for cleanup.');
      }
      if (confirmError.message.includes('PHOTO_LIMIT_REACHED')) {
        await rejectUpload(context, photo.id, revisionId || null);
        return errorResponse(request, 409, 'photo_limit_reached', 'A property can have no more than seven photographs. This upload is queued for cleanup.');
      }
      if (confirmError.message.includes('PROPERTY_NOT_EDITABLE')) {
        return errorResponse(request, 409, 'property_locked', 'Photographs can only be confirmed for a draft or correction request.');
      }
      if (confirmError.message.includes('PHOTO_CONFIRMATION_CONFLICT')) {
        return errorResponse(request, 409, 'verified_media_changed', 'The verified photograph no longer matches its stored metadata.');
      }
      if (confirmError.message.includes('UPLOAD_NOT_PENDING')) {
        return errorResponse(request, 409, 'upload_not_pending', 'This photograph is no longer awaiting verification.');
      }
      if (confirmError.message.includes('UPLOAD_EXPIRED')) {
        return errorResponse(request, 409, 'upload_expired', 'This upload reservation expired. Start a new upload to continue.');
      }
      if (confirmError.message.includes('UPLOAD_CLEANUP_CLAIMED')) {
        return errorResponse(request, 409, 'upload_cleanup_started', 'This expired upload is already queued for cleanup. Start a new upload to continue.');
      }
      if (confirmError.message.includes('PHOTO_FINALIZATION_CLAIM_STALE')) {
        return errorResponse(request, 409, 'upload_finalization_expired', 'The photograph finalization claim expired. Retry the upload confirmation.');
      }
      if (confirmError.message.includes('REPLACEMENT_ALREADY_RESERVED')) {
        return errorResponse(request, 409, 'replacement_already_reserved', 'A replacement upload for this photograph is already in progress.');
      }
      if (confirmError.message.includes('PHOTO_OBJECT_KEY_CONFLICT')) {
        return errorResponse(request, 409, 'photo_object_key_conflict', 'This storage key is already associated with another photograph.');
      }
      if (confirmError.message.includes('PHOTO_COVER_CONFLICT')) {
        return errorResponse(request, 409, 'photo_cover_conflict', 'The cover photograph changed concurrently. Refresh the draft and retry.');
      }
      if (confirmError.message.includes('PHOTO_DATABASE_CONFLICT')) {
        return errorResponse(request, 409, 'photo_database_conflict', 'A photograph conflict prevented confirmation. Refresh the draft and retry.');
      }
      return errorResponse(request, 503, 'photo_verification_failed', 'The verified image metadata could not be saved.');
    }
    finalizationClaim = null;

    let replacedPhotoId: string | null = null;
    if (confirmation && typeof confirmation.replacedPhotoId === 'string') {
      replacedPhotoId = confirmation.replacedPhotoId;
    }
    const cleanupPending = photo.upload_object_key !== null || replacedPhotoId !== null;

    return jsonResponse(request, {
      photoId,
      status: 'VERIFIED',
      idempotent: confirmation?.idempotent === true,
      replacedPhotoId,
      cleanupPending,
      fileSizeBytes: head.size,
      contentType: image.contentType,
      width: image.width,
      height: image.height,
      checksum,
    });
  } catch (error) {
    if (finalizationClaim) {
      try {
        await cancelFinalization(context, finalizationClaim.photoId, finalizationClaim.token);
      } catch {
        return errorResponse(request, 503, 'finalization_release_failed', 'The upload finalization claim could not be released. Retry shortly.');
      }
      finalizationClaim = null;
    }
    if (error instanceof Error && error.message.startsWith('R2_CONFIGURATION_')) {
      return errorResponse(request, 503, 'r2_configuration_missing', 'Property media storage is not configured. Contact support.');
    }
    if (error instanceof Error && error.message === 'R2_BUCKETS_MUST_BE_SEPARATE') {
      return errorResponse(request, 503, 'r2_bucket_configuration_invalid', 'Private staging and approved media buckets must be separate.');
    }
    if (error instanceof Error && error.message === 'PROPERTY_RATE_LIMIT_UNAVAILABLE') {
      return errorResponse(request, 503, 'rate_limiter_unavailable', 'Upload protection is temporarily unavailable.');
    }
    return errorResponse(request, 502, 'photo_confirmation_failed', 'The uploaded photograph could not be verified. Retry shortly.');
  }
});
