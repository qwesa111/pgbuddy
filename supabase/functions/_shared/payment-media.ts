import { S3Client, DeleteObjectCommand, GetObjectCommand, HeadObjectCommand, PutObjectCommand } from 'npm:@aws-sdk/client-s3@3.1189.0';
import { getSignedUrl } from 'npm:@aws-sdk/s3-request-presigner@3.1189.0';
import { authenticate, consumeRateLimit, RateLimitRpcError } from './auth.ts';
import { preflight, isAllowedOrigin, readJson, jsonResponse, errorResponse } from './http.ts';
import { detectImage, isMissingObjectError } from './r2.ts';

type Media = {
  id: string; property_id: string; stay_id: string; bucket: string; upload_key: string; object_key: string;
  mime: string; bytes: number; sha256: string; status: string; upload_expires_at: string;
  finalization_token: string; finalization_expires_at: string;
  cleanup_token: string; cleanup_previous_status: string;
  staging_deleted_at: string | null;
};
class PaymentMediaRpcError extends Error {
  constructor(message: string, readonly postgresCode?: string) {
    super(message);
    this.name = 'PaymentMediaRpcError';
  }
}
class PaymentMediaConfigurationError extends Error {
  constructor(readonly issues: string[]) {
    super('Payment proof storage is not configured.');
    this.name = 'PaymentMediaConfigurationError';
  }
}
type PaymentMediaStage =
  | 'authentication'
  | 'request_metadata_validation'
  | 'rate_limit_rpc'
  | 'r2_configuration'
  | 'payment_media_reservation_rpc'
  | 'signed_upload_url_generation'
  | 'payment_media_confirmation_rpc'
  | 'payment_media_read_rpc'
  | 'signed_read_url_generation'
  | 'payment_media_cleanup_rpc'
  | 'media_validation'
  | 'storage_operation';
type FailureResponse = { status: number; code: string; message: string };
function sanitizedDiagnosticMessage(value: unknown): string {
  const message = value instanceof Error ? value.message : String(value ?? 'Unknown error');
  return message
    .replace(/Bearer\s+\S+/gi, 'Bearer [redacted]')
    .replace(/\beyJ[a-zA-Z0-9_-]+\.[a-zA-Z0-9_-]+\.[a-zA-Z0-9_-]+\b/g, '[redacted token]')
    .replace(/\b(?:AKIA|ASIA)[A-Z0-9]{16}\b/g, '[redacted access key]')
    .replace(/\b(?:authorization|x-amz-security-token|x-amz-credential)\s*[:=]\s*[^\s,;]+/gi, '[redacted credential]')
    .replace(/\b(?:secret|access)[_-]?key\s*[:=]\s*[^\s,;]+/gi, '[redacted credential]')
    .replace(/https?:\/\/[^\s"'<>]+/gi, '[redacted URL]')
    .replace(/[\r\n\t]+/g, ' ')
    .slice(0, 400);
}
function postgresErrorCode(error: unknown): string | null {
  const code = error instanceof PaymentMediaRpcError || error instanceof RateLimitRpcError
    ? error.postgresCode
    : null;
  return code && /^[0-9A-Z]{5}$/.test(code) ? code : null;
}
function reportFailure(
  request: Request,
  correlationId: string,
  operation: 'upload' | 'confirm' | 'read' | 'cleanup',
  stage: PaymentMediaStage,
  failure: FailureResponse,
  error?: unknown,
): Response {
  const details = error instanceof PaymentMediaConfigurationError
    ? error.issues.join('; ')
    : error instanceof RateLimitRpcError
      ? error.diagnosticMessage
    : error;
  console.error('payment_media_request_failed', {
    correlationId,
    operation,
    stage,
    status: failure.status,
    code: failure.code,
    postgresCode: postgresErrorCode(error),
    message: sanitizedDiagnosticMessage(details ?? failure.message),
  });
  return jsonResponse(request, {
    error: {
      code: failure.code,
      message: failure.message,
      correlationId,
    },
  }, failure.status);
}
const uuid = (value: unknown): value is string => typeof value === 'string'
  && /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(value);
const noInternalWs = (value: string) => !/[\s\x00-\x1f\x7f]/.test(value);
function validateUploadRequest(body: Record<string, unknown>): FailureResponse | null {
  if (!uuid(body.stayId)) return { status: 400, code: 'invalid_stay_id', message: 'The tenant stay reference is invalid.' };
  if (!uuid(body.requestKey)) return { status: 400, code: 'invalid_request_key', message: 'The upload request reference is invalid.' };
  if (typeof body.filename !== 'string' || [...body.filename.trim()].length < 1 || [...body.filename.trim()].length > 120) {
    return { status: 400, code: 'invalid_filename', message: 'The image filename is invalid.' };
  }
  if (!['image/jpeg', 'image/png', 'image/webp'].includes(String(body.mime))) {
    return { status: 400, code: 'invalid_mime_type', message: 'Choose a JPEG, PNG or WebP image.' };
  }
  if (typeof body.bytes !== 'number' || !Number.isInteger(body.bytes) || body.bytes < 1 || body.bytes > 5242880) {
    return { status: 400, code: 'invalid_image_size', message: 'The image must be no larger than 5 MB.' };
  }
  if (typeof body.sha256 !== 'string' || !/^[0-9a-f]{64}$/.test(body.sha256)) {
    return { status: 400, code: 'invalid_image_digest', message: 'The image could not be verified. Choose it again.' };
  }
  return null;
}
function classifyFailure(stage: PaymentMediaStage, error: unknown): FailureResponse {
  const message = error instanceof Error ? error.message : '';
  const pgCode = postgresErrorCode(error);
  if (stage === 'request_metadata_validation') {
    return { status: 400, code: 'payment_media_invalid_request', message: 'The payment proof request is invalid.' };
  }
  if (stage === 'r2_configuration' || error instanceof PaymentMediaConfigurationError
    || message === 'Payment proof storage is not configured.' || message === 'Invalid or missing bucket') {
    return { status: 503, code: 'payment_media_storage_unavailable', message: 'Payment proof storage is temporarily unavailable. Try again later.' };
  }
  if (stage === 'rate_limit_rpc') {
    return { status: 503, code: 'payment_media_rate_limit_unavailable', message: 'Payment proof service is temporarily unavailable. Try again later.' };
  }
  if (pgCode === '42501' || /Owner access required|owner authorization required/i.test(message)) {
    return { status: 403, code: 'payment_media_access_denied', message: 'You are not authorized to upload proof for this stay.' };
  }
  if (message === 'Too many pending payment proofs') {
    return { status: 429, code: 'payment_media_rate_limited', message: 'Too many proof uploads are pending. Wait and try again.' };
  }
  if (pgCode === '23505' || /Request key was already used|already in progress|no longer active|Upload expired|finalization expired|not eligible|lease expired|lease does not match|already linked|Upload URL has not yet expired|Staging cleanup not available|Staging object already deleted/i.test(message)) {
    const userMessage = /already in progress/i.test(message)
      ? 'This proof is already being processed. Retry shortly.'
      : /expired|no longer active|not eligible/i.test(message)
        ? 'This proof upload is no longer active. Choose the image again.'
        : 'This proof upload conflicts with an existing request. Choose the image again.';
    return { status: 409, code: 'payment_media_conflict', message: userMessage };
  }
  if (pgCode === '22023' || /^Invalid (payment proof|proof reference|payment reference|cleanup action|media action)/i.test(message)) {
    return { status: 400, code: 'payment_media_invalid_request', message: 'The payment proof request is invalid. Check the image and try again.' };
  }
  if (/Uploaded size or type does not match|Uploaded content changed|Payment proof signature is invalid/i.test(message)) {
    return { status: 400, code: 'payment_media_invalid_upload', message: 'The uploaded image could not be verified. Choose the image again.' };
  }
  if (stage === 'signed_upload_url_generation' || stage === 'signed_read_url_generation') {
    return { status: 503, code: 'payment_media_storage_unavailable', message: 'A secure upload link could not be created. Try again later.' };
  }
  return {
    status: 500,
    code: 'payment_media_request_failed',
    message: 'Payment proof request failed. Contact support with the reference shown.',
  };
}
function privateR2() {
  const bucket = (Deno.env.get('R2_PAYMENT_BUCKET_NAME') ?? '').trim();
  const endpoint = (Deno.env.get('R2_ENDPOINT') ?? '').trim();
  const region = (Deno.env.get('R2_REGION') ?? '').trim() || 'auto';
  const accessKeyId = (Deno.env.get('R2_PAYMENT_ACCESS_KEY_ID') ?? '').trim();
  const secretAccessKey = (Deno.env.get('R2_PAYMENT_SECRET_ACCESS_KEY') ?? '').trim();
  const propertyBucket = (Deno.env.get('R2_BUCKET_NAME') ?? '').trim();
  const approvedBucket = (Deno.env.get('R2_APPROVED_BUCKET_NAME') ?? '').trim();
  const tenantBucket = (Deno.env.get('R2_TENANT_BUCKET_NAME') ?? '').trim();
  const issues: string[] = [];
  if (bucket !== 'pgbuddy-payment-private') issues.push('R2_PAYMENT_BUCKET_NAME is missing or does not match the required private bucket');
  if (!/^https:\/\/[a-z0-9.-]+\/?$/i.test(endpoint)) issues.push('R2_ENDPOINT is missing or invalid');
  if (!accessKeyId) issues.push('R2_PAYMENT_ACCESS_KEY_ID is missing');
  else if (!noInternalWs(accessKeyId)) issues.push('R2_PAYMENT_ACCESS_KEY_ID contains invalid whitespace');
  if (!secretAccessKey) issues.push('R2_PAYMENT_SECRET_ACCESS_KEY is missing');
  else if (!noInternalWs(secretAccessKey)) issues.push('R2_PAYMENT_SECRET_ACCESS_KEY contains invalid whitespace');
  if (bucket && [propertyBucket, approvedBucket, tenantBucket].filter(Boolean).includes(bucket)) {
    issues.push('R2_PAYMENT_BUCKET_NAME must be separate from the property, approved, and tenant buckets');
  }
  if (issues.length) throw new PaymentMediaConfigurationError(issues);
  return {
    bucket,
    client: new S3Client({
      endpoint, region, forcePathStyle: true,
      credentials: { accessKeyId, secretAccessKey },
      requestChecksumCalculation: 'WHEN_REQUIRED',
      responseChecksumValidation: 'WHEN_REQUIRED',
    }),
  };
}
const hash = async (bytes: Uint8Array) =>
  Array.from(new Uint8Array(await crypto.subtle.digest('SHA-256', bytes))).map((b) => b.toString(16).padStart(2, '0')).join('');
const keyValid = (key: string, propertyId: string, stayId: string, requestId: string, kind: 'uploads' | 'verified') =>
  key === `payment-proofs/${propertyId}/${stayId}/${requestId}/${kind}/${requestId}`;

export function paymentMediaHandler(operation: 'upload' | 'confirm' | 'read' | 'cleanup') {
  return async (request: Request): Promise<Response> => {
    const correlationId = crypto.randomUUID();
    let stage: PaymentMediaStage = 'authentication';
    const fail = (failure: FailureResponse, error?: unknown) =>
      reportFailure(request, correlationId, operation, stage, failure, error);
    const options = preflight(request);
    if (options) return options;
    if (!isAllowedOrigin(request.headers.get('origin'))) return errorResponse(request, 403, 'origin_denied', 'Application origin not allowed.');
    if (request.method !== 'POST') return errorResponse(request, 405, 'method_not_allowed', 'Use POST.');
    let context: Awaited<ReturnType<typeof authenticate>>;
    try {
      context = await authenticate(request);
    } catch (error) {
      return fail({ status: 503, code: 'payment_media_auth_unavailable', message: 'Sign-in could not be verified. Try again shortly.' }, error);
    }
    if (!context) return fail({ status: 401, code: 'sign_in_required', message: 'Sign in to continue.' });
    const body = await readJson(request);
    if (!body) {
      stage = 'request_metadata_validation';
      return fail({ status: 400, code: 'invalid_request', message: 'The request body is invalid.' });
    }
    if (operation === 'upload') {
      stage = 'request_metadata_validation';
      const validationFailure = validateUploadRequest(body);
      if (validationFailure) return fail(validationFailure);
    }
    const rpc = async <T>(name: string, args: Record<string, unknown>): Promise<T> => {
      const { data, error } = await context.serviceClient.rpc(name, args);
      if (error) throw new PaymentMediaRpcError(error.message, error.code);
      return data as T;
    };
    let claim: Media | null = null;
    try {
      stage = 'rate_limit_rpc';
      const rateAction = { upload: 'upload_url', confirm: 'confirm', read: 'read_url', cleanup: 'delete' } as const;
      if (!await consumeRateLimit(context, rateAction[operation], 30)) {
        return fail({ status: 429, code: 'payment_media_rate_limited', message: 'Too many requests. Wait and retry.' });
      }
      stage = 'r2_configuration';
      const r2 = privateR2();
      if (operation === 'upload') {
        stage = 'payment_media_reservation_rpc';
        const media = await rpc<Media>('service_rent_payment_media_reserve_v1', {
          p_actor: context.user.id, p_stay: body.stayId, p_request_key: body.requestKey,
          p_filename: body.filename, p_mime: body.mime, p_bytes: body.bytes, p_sha256: body.sha256, p_bucket: r2.bucket,
        });
        stage = 'media_validation';
        const requestId = body.requestKey as string;
        if (media.bucket !== r2.bucket || !keyValid(media.upload_key, media.property_id, media.stay_id, requestId, 'uploads')) {
          throw new Error('Invalid private storage reference.');
        }
        if (media.status === 'VERIFIED') {
          return jsonResponse(request, { id: media.id, verified: true });
        }
        if (media.status === 'FINALIZING') {
          if (!media.finalization_expires_at || Date.parse(media.finalization_expires_at) <= Date.now()) {
            throw new Error('Payment proof finalization expired. Remove the proof and select the image again.');
          }
          throw new Error('Payment proof finalization is already in progress. Retry shortly.');
        }
        if (media.status !== 'PENDING') {
          throw new Error('This payment proof upload is no longer active. Remove it and select the image again.');
        }
        const remaining = Math.floor((Date.parse(media.upload_expires_at) - Date.now()) / 1000);
        if (remaining < 10) throw new Error('Upload expired. Remove the proof and select the image again.');
        stage = 'signed_upload_url_generation';
        const url = await getSignedUrl(r2.client, new PutObjectCommand({
          Bucket: r2.bucket, Key: media.upload_key, ContentType: media.mime,
        }), { expiresIn: Math.min(300, remaining) });
        return jsonResponse(request, { id: media.id, url, expiresAt: media.upload_expires_at });
      }
      if (operation === 'confirm') {
        stage = 'request_metadata_validation';
        if (!uuid(body.mediaId)) throw new Error('Invalid proof reference.');
        stage = 'payment_media_confirmation_rpc';
        const media = await rpc<Media>('service_rent_payment_media_confirm_v1', {
          p_actor: context.user.id, p_media: body.mediaId, p_action: 'BEGIN',
        });
        stage = 'media_validation';
        if (media.status === 'VERIFIED') {
          if (media.staging_deleted_at || Date.parse(media.upload_expires_at)>Date.now()-30000) {
            return jsonResponse(request, { id: media.id, verified: true });
          }
          stage = 'payment_media_cleanup_rpc';
          const stagingClaim = await rpc<Media & { cleanup_token: string }>('service_rent_payment_media_cleanup_v1', {
            p_actor: context.user.id, p_media: media.id, p_action: 'STAGING_CLAIM',
          });
          try {
            stage = 'storage_operation';
            try {
              await r2.client.send(new DeleteObjectCommand({ Bucket: r2.bucket, Key: media.upload_key }));
            } catch (cleanupError) {
              if (!isMissingObjectError(cleanupError)) throw cleanupError;
            }
            stage = 'payment_media_cleanup_rpc';
            await rpc('service_rent_payment_media_cleanup_v1', {
              p_actor: context.user.id, p_media: media.id, p_action: 'STAGING_COMPLETE',
              p_token: stagingClaim.cleanup_token,
            });
          } catch (cleanupError) {
            const failedStage = stage;
            try {
              stage = 'payment_media_cleanup_rpc';
              await rpc('service_rent_payment_media_cleanup_v1', {
                p_actor: context.user.id, p_media: media.id, p_action: 'STAGING_RETRY',
                p_token: stagingClaim.cleanup_token,
              });
            } catch {
              // The cleanup lease remains retryable if its recovery RPC fails.
            } finally {
              stage = failedStage;
            }
            throw cleanupError;
          }
          return jsonResponse(request, { id: media.id, verified: true });
        }
        if ((media as Media & { inProgress?: boolean }).inProgress) {
          throw new Error('Payment proof finalization is already in progress. Retry shortly.');
        }
        claim = media;
        const requestId = media.upload_key.split('/')[3];
        if (media.bucket !== r2.bucket || !keyValid(media.upload_key, media.property_id, media.stay_id, requestId, 'uploads')
          || !keyValid(media.object_key, media.property_id, media.stay_id, requestId, 'verified')) {
          throw new Error('Invalid private storage reference.');
        }
        stage = 'storage_operation';
        const head = await r2.client.send(new HeadObjectCommand({ Bucket: r2.bucket, Key: media.upload_key }));
        if (head.ContentLength !== media.bytes || head.ContentType !== media.mime) throw new Error('Uploaded size or type does not match.');
        const object = await r2.client.send(new GetObjectCommand({ Bucket: r2.bucket, Key: media.upload_key }));
        const bytes = await object.Body?.transformToByteArray();
        if (!bytes || bytes.length !== media.bytes || await hash(bytes) !== media.sha256) throw new Error('Uploaded content changed. Replace the proof.');
        const image = detectImage(bytes);
        if (!image || image.contentType !== media.mime || image.width < 1 || image.height < 1 || image.width > 12000 || image.height > 12000) {
          throw new Error('Payment proof signature is invalid.');
        }
        stage = 'storage_operation';
        await r2.client.send(new PutObjectCommand({
          Bucket: r2.bucket, Key: media.object_key, Body: bytes, ContentType: media.mime,
          CacheControl: 'private, no-store', IfNoneMatch: '*',
        }));
        stage = 'payment_media_confirmation_rpc';
        await rpc('service_rent_payment_media_confirm_v1', {
          p_actor: context.user.id, p_media: media.id, p_action: 'COMPLETE', p_token: media.finalization_token,
        });
        if (Date.parse(media.upload_expires_at)<=Date.now()-30000) {
          stage = 'payment_media_cleanup_rpc';
          const stagingClaim = await rpc<Media & { cleanup_token: string }>('service_rent_payment_media_cleanup_v1', {
            p_actor: context.user.id, p_media: media.id, p_action: 'STAGING_CLAIM',
          });
          try {
            stage = 'storage_operation';
            try {
              await r2.client.send(new DeleteObjectCommand({ Bucket: r2.bucket, Key: media.upload_key }));
            } catch (cleanupError) {
              if (!isMissingObjectError(cleanupError)) throw cleanupError;
            }
            stage = 'payment_media_cleanup_rpc';
            await rpc('service_rent_payment_media_cleanup_v1', {
              p_actor: context.user.id, p_media: media.id, p_action: 'STAGING_COMPLETE',
              p_token: stagingClaim.cleanup_token,
            });
          } catch (cleanupError) {
            const failedStage = stage;
            try {
              stage = 'payment_media_cleanup_rpc';
              await rpc('service_rent_payment_media_cleanup_v1', {
                p_actor: context.user.id, p_media: media.id, p_action: 'STAGING_RETRY',
                p_token: stagingClaim.cleanup_token,
              });
            } catch {
              // The cleanup lease remains retryable if its recovery RPC fails.
            } finally {
              stage = failedStage;
            }
            throw cleanupError;
          }
        }
        claim = null;
        return jsonResponse(request, { id: media.id, verified: true });
      }
      if (operation === 'read') {
        stage = 'request_metadata_validation';
        if (!uuid(body.mediaId)) throw new Error('Invalid proof reference.');
        if (body.paymentId !== undefined && !uuid(body.paymentId)) throw new Error('Invalid payment reference.');
        stage = 'payment_media_read_rpc';
        const media = body.paymentId
          ? await rpc<Media>('service_tenant_payment_media_read_v1', { p_actor: context.user.id, p_media: body.mediaId, p_payment: body.paymentId })
          : await rpc<Media>('service_rent_payment_media_read_v1', { p_actor: context.user.id, p_media: body.mediaId });
        stage = 'media_validation';
        const requestId = media.object_key.split('/')[3];
        if (media.bucket !== r2.bucket || !keyValid(media.object_key, media.property_id, media.stay_id, requestId, 'verified')) {
          throw new Error('Invalid private storage reference.');
        }
        stage = 'signed_read_url_generation';
        const url = await getSignedUrl(r2.client, new GetObjectCommand({
          Bucket: r2.bucket, Key: media.object_key,
          ResponseCacheControl: 'private, no-store', ResponseContentType: media.mime,
          ResponseContentDisposition: 'inline',
        }), { expiresIn: 60 });
        return jsonResponse(request, { url, expiresIn: 60, mime: media.mime });
      }
      stage = 'request_metadata_validation';
      if (!uuid(body.mediaId)) throw new Error('Invalid proof reference.');
      if (body.cleanupAction !== 'STAGING_ONLY' && body.cleanupAction !== 'FULL') {
        throw new Error('Invalid cleanup action.');
      }
      const stagingOnly = body.cleanupAction === 'STAGING_ONLY';
      stage = 'payment_media_cleanup_rpc';
      const media = await rpc<Media & { cleanup_token: string }>('service_rent_payment_media_cleanup_v1', {
        p_actor: context.user.id,
        p_media: body.mediaId,
        p_action: stagingOnly ? 'STAGING_CLAIM' : 'CLAIM',
      });
      stage = 'media_validation';
      const requestId = media.upload_key.split('/')[3];
      if (media.bucket !== r2.bucket || !keyValid(media.upload_key, media.property_id, media.stay_id, requestId, 'uploads')) {
        throw new Error('Invalid private storage reference.');
      }
      try {
        stage = 'storage_operation';
        await r2.client.send(new DeleteObjectCommand({ Bucket: r2.bucket, Key: media.upload_key }));
      } catch (cleanupError) {
        if (!isMissingObjectError(cleanupError)) throw cleanupError;
      }
      if (!stagingOnly && media.cleanup_previous_status === 'VERIFIED' && media.object_key) {
        if (!keyValid(media.object_key, media.property_id, media.stay_id, requestId, 'verified')) {
          throw new Error('Invalid private storage reference.');
        }
        try {
          stage = 'storage_operation';
          await r2.client.send(new DeleteObjectCommand({ Bucket: r2.bucket, Key: media.object_key }));
        } catch (cleanupError) {
          if (!isMissingObjectError(cleanupError)) throw cleanupError;
        }
      }
      stage = 'payment_media_cleanup_rpc';
      await rpc('service_rent_payment_media_cleanup_v1', {
        p_actor: context.user.id,
        p_media: body.mediaId,
        p_action: stagingOnly ? 'STAGING_COMPLETE' : 'COMPLETE',
        p_token: media.cleanup_token,
      });
      return jsonResponse(request, { deleted: true });
    } catch (error) {
      if (claim) {
        try {
          await rpc('service_rent_payment_media_confirm_v1', {
            p_actor: context.user.id, p_media: claim.id, p_action: 'RETRY', p_token: claim.finalization_token,
          });
        } catch { /* Durable lease permits safe retry. */ }
      }
      return fail(classifyFailure(stage, error), error);
    }
  };
}
