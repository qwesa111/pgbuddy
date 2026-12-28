import { authenticate } from '../_shared/auth.ts';
import { errorResponse, jsonResponse, preflight, readJson } from '../_shared/http.ts';
import {
  deleteObject,
  detectImage,
  finalizeStagingObject,
  objectExists,
  readObject,
} from '../_shared/r2.ts';
import { createReviewR2Clients } from '../_shared/review-r2.ts';

const REVIEW_BUCKET = 'pgbuddy-review-private';
const MAX_DIMENSION = 12000;
const MAX_PIXELS = 50000000;

Deno.serve(async (request) => {
  const options = preflight(request);
  if (options) return options;
  if (request.method !== 'POST') return errorResponse(request, 405, 'method_not_allowed', 'Use POST to confirm review images.');

  const context = await authenticate(request);
  if (!context) return errorResponse(request, 401, 'unauthenticated', 'Sign in to confirm review images.');
  const body = await readJson(request);
  const mediaId = typeof body?.mediaId === 'string' ? body.mediaId : '';
  if (!/^[0-9a-f-]{36}$/i.test(mediaId)) return errorResponse(request, 400, 'invalid_media', 'The image reservation is invalid.');
  const { data: finalization, error: beginError } = await context.serviceClient.rpc(
    '_property_review_media_begin_finalize_v1',
    { p_media_id: mediaId, p_user_id: context.user.id },
  );
  if (beginError || !finalization || typeof finalization !== 'object') {
    return errorResponse(request, 409, 'upload_not_finalizable', 'The image reservation expired or is already being finalized.');
  }
  if (finalization.status === 'VERIFIED') return jsonResponse(request, { mediaId, status: 'VERIFIED' });
  if (finalization.status !== 'FINALIZING'
    || finalization.bucketName !== REVIEW_BUCKET
    || typeof finalization.uploadKey !== 'string'
    || typeof finalization.objectKey !== 'string'
    || typeof finalization.contentType !== 'string'
    || typeof finalization.fileSizeBytes !== 'number'
    || typeof finalization.finalizationToken !== 'string') {
    return errorResponse(request, 409, 'invalid_finalization_claim', 'The image finalization claim is invalid.');
  }

  try {
    const r2 = createReviewR2Clients();
    const head = await objectExists(r2.client, REVIEW_BUCKET, finalization.uploadKey);
    if (head.size !== finalization.fileSizeBytes || head.size < 1 || head.size > 5 * 1024 * 1024) {
      return errorResponse(request, 422, 'invalid_image_size', 'The uploaded image did not match its reserved size.');
    }
    const bytes = await readObject(r2.client, REVIEW_BUCKET, finalization.uploadKey);
    const image = detectImage(bytes);
    if (!image || image.contentType !== finalization.contentType || (head.contentType && head.contentType !== image.contentType)
      || image.width > MAX_DIMENSION || image.height > MAX_DIMENSION || image.width * image.height > MAX_PIXELS) {
      return errorResponse(request, 422, 'invalid_image_content', 'The uploaded file is not a supported image.');
    }
    const checksumBytes = new Uint8Array(await crypto.subtle.digest('SHA-256', bytes));
    const checksum = Array.from(checksumBytes, (byte) => byte.toString(16).padStart(2, '0')).join('');
    await finalizeStagingObject(r2.client, REVIEW_BUCKET, finalization.uploadKey, finalization.objectKey, image.contentType);
    const finalHead = await objectExists(r2.client, REVIEW_BUCKET, finalization.objectKey);
    const finalBytes = await readObject(r2.client, REVIEW_BUCKET, finalization.objectKey);
    const finalImage = detectImage(finalBytes);
    const finalDigest = new Uint8Array(await crypto.subtle.digest('SHA-256', finalBytes));
    const finalChecksum = Array.from(finalDigest, (byte) => byte.toString(16).padStart(2, '0')).join('');
    if (finalHead.size !== bytes.length || finalHead.contentType !== image.contentType
      || !finalImage || finalImage.width !== image.width || finalImage.height !== image.height || finalChecksum !== checksum) {
      return errorResponse(request, 502, 'final_image_verification_failed', 'The finalized image did not match the uploaded image.');
    }

    const { data: finalized, error: finalizeError } = await context.serviceClient.rpc('_property_review_media_finalize_v1', {
      p_media_id: mediaId,
      p_user_id: context.user.id,
      p_finalization_token: finalization.finalizationToken,
      p_checksum: checksum,
      p_final_size: bytes.length,
      p_final_content_type: image.contentType,
    });
    if (finalizeError || finalized?.status !== 'VERIFIED') {
      return errorResponse(request, 409, 'media_confirmation_failed', 'The image could not be marked as verified.');
    }
    let cleanupPending = false;
    try {
      await deleteObject(r2.client, REVIEW_BUCKET, finalization.uploadKey);
      const { error: cleanupMarkError } = await context.serviceClient.rpc(
        '_property_review_media_staging_cleanup_complete_v1',
        { p_media_id: mediaId },
      );
      cleanupPending = Boolean(cleanupMarkError);
    } catch (cleanupError) {
      cleanupPending = true;
      console.error('Review media staging cleanup deferred', cleanupError instanceof Error ? cleanupError.name : 'unknown');
    }
    return jsonResponse(request, { mediaId, status: 'VERIFIED', cleanupPending });
  } catch (error) {
    console.error('Review media confirmation failed', error instanceof Error ? error.name : 'unknown');
    return errorResponse(request, 502, 'media_confirmation_unavailable', 'The uploaded image could not be verified.');
  }
});
