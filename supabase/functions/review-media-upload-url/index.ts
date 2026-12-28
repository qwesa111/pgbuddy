import { authenticate } from '../_shared/auth.ts';
import { errorResponse, jsonResponse, preflight, readJson } from '../_shared/http.ts';
import { createUploadUrl } from '../_shared/r2.ts';
import { createReviewR2Clients } from '../_shared/review-r2.ts';

const REVIEW_BUCKET = 'pgbuddy-review-private';
const IMAGE_TYPES = new Set(['image/jpeg', 'image/png', 'image/webp']);

Deno.serve(async (request) => {
  const options = preflight(request);
  if (options) return options;
  if (request.method !== 'POST') return errorResponse(request, 405, 'method_not_allowed', 'Use POST to upload review images.');

  const context = await authenticate(request);
  if (!context) return errorResponse(request, 401, 'unauthenticated', 'Sign in to upload review images.');
  const [profile, role] = await Promise.all([
    context.serviceClient.from('profiles').select('registration_status,account_status').eq('id', context.user.id).maybeSingle(),
    context.serviceClient.from('user_roles').select('role').eq('user_id', context.user.id).maybeSingle(),
  ]);
  if (profile.error || role.error) return errorResponse(request, 503, 'account_check_failed', 'Your account could not be verified.');
  if (profile.data?.registration_status !== 'COMPLETED' || profile.data.account_status !== 'ACTIVE' || role.data?.role !== 'TENANT') {
    return errorResponse(request, 403, 'tenant_required', 'An active Tenant account is required.');
  }

  const body = await readJson(request);
  const reviewId = typeof body?.reviewId === 'string' ? body.reviewId : '';
  const contentType = typeof body?.contentType === 'string' ? body.contentType : '';
  const fileSizeBytes = typeof body?.fileSizeBytes === 'number' ? body.fileSizeBytes : 0;
  if (!/^[0-9a-f-]{36}$/i.test(reviewId) || !IMAGE_TYPES.has(contentType)
    || !Number.isInteger(fileSizeBytes) || fileSizeBytes < 1 || fileSizeBytes > 5 * 1024 * 1024) {
    return errorResponse(request, 400, 'invalid_upload', 'Choose a JPEG, PNG, or WebP image up to 5 MB.');
  }

  try {
    const r2 = createReviewR2Clients();
    const bucketName = REVIEW_BUCKET;
    const { data: reservation, error } = await context.serviceClient.rpc('_property_review_media_reserve_v1', {
      p_review_id: reviewId,
      p_user_id: context.user.id,
      p_bucket_name: bucketName,
      p_content_type: contentType,
      p_file_size_bytes: fileSizeBytes,
    });
    if (error || !reservation || typeof reservation.uploadKey !== 'string') {
      return errorResponse(request, 409, 'review_upload_not_reserved', 'The image could not be reserved for this review.');
    }
    const uploadUrl = await createUploadUrl(r2.client, bucketName, reservation.uploadKey, contentType);
    return jsonResponse(request, {
      mediaId: reservation.id,
      uploadUrl,
      expiresAt: reservation.expiresAt,
      requiredHeaders: { 'Content-Type': contentType },
    });
  } catch {
    return errorResponse(request, 503, 'review_upload_unavailable', 'A secure upload URL could not be created.');
  }
});
