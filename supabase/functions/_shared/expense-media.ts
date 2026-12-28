import {
  CopyObjectCommand,
  DeleteObjectCommand,
  GetObjectCommand,
  HeadObjectCommand,
  PutObjectCommand,
  S3Client,
} from 'npm:@aws-sdk/client-s3@3.1189.0';
import { getSignedUrl } from 'npm:@aws-sdk/s3-request-presigner@3.1189.0';
import { authenticate, consumeRateLimit } from './auth.ts';
import { errorResponse, isAllowedOrigin, jsonResponse, preflight, readJson } from './http.ts';
import { detectImage, isMissingObjectError } from './r2.ts';

type Media = {
  id: string;
  request_key: string;
  scope: 'TENANT_PERSONAL' | 'OWNER_BUSINESS';
  account_id: string;
  property_id: string | null;
  bucket: string;
  upload_key: string;
  object_key: string;
  filename: string;
  mime: string;
  bytes: number;
  sha256: string;
  status: string;
  upload_expires_at: string;
  finalization_token: string | null;
  finalization_expires_at: string | null;
  cleanup_token: string | null;
  cleanup_previous_status: string | null;
  staging_deleted_at: string | null;
};

const EXPENSE_BUCKET = 'pgbuddy-expense-private';
const MAX_FILE_BYTES = 5 * 1024 * 1024;
const uuid = (value: unknown): value is string => typeof value === 'string'
  && /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(value);

class RequestError extends Error {
  constructor(message: string, readonly status: number, readonly code: string) {
    super(message);
  }
}

function privateExpenseR2() {
  const bucket = (Deno.env.get('R2_EXPENSE_BUCKET_NAME') ?? '').trim();
  const endpoint = (Deno.env.get('R2_ENDPOINT') ?? '').trim();
  const region = (Deno.env.get('R2_REGION') ?? 'auto').trim();
  const accessKeyId = (Deno.env.get('R2_EXPENSE_ACCESS_KEY_ID') ?? '').trim();
  const secretAccessKey = (Deno.env.get('R2_EXPENSE_SECRET_ACCESS_KEY') ?? '').trim();
  const otherBuckets = [
    Deno.env.get('R2_BUCKET_NAME'),
    Deno.env.get('R2_APPROVED_BUCKET_NAME'),
    Deno.env.get('R2_PAYMENT_BUCKET_NAME'),
    Deno.env.get('R2_TENANT_BUCKET_NAME'),
  ].map((value) => value?.trim());
  if (bucket !== EXPENSE_BUCKET || !endpoint || !accessKeyId || !secretAccessKey
    || [accessKeyId, secretAccessKey].some((value) => /[\s\x00-\x1f\x7f]/.test(value))
    || otherBuckets.includes(bucket) || !/^https:\/\/[a-z0-9.-]+\/?$/i.test(endpoint)) {
    throw new Error('Expense bill storage is not configured.');
  }
  return {
    bucket,
    client: new S3Client({
      endpoint,
      region,
      forcePathStyle: true,
      credentials: { accessKeyId, secretAccessKey },
      requestChecksumCalculation: 'WHEN_REQUIRED',
      responseChecksumValidation: 'WHEN_REQUIRED',
    }),
  };
}

const hash = async (bytes: Uint8Array) =>
  Array.from(new Uint8Array(await crypto.subtle.digest('SHA-256', bytes)))
    .map((byte) => byte.toString(16).padStart(2, '0')).join('');

function validKey(media: Media, kind: 'uploads' | 'verified') {
  const scope = media.scope.toLowerCase();
  const property = media.property_id ?? 'personal';
  const expected = `expense-bills/${scope}/${media.account_id}/${property}/${media.request_key}/${kind}/${media.request_key}`;
  const requestId = media.upload_key.split('/')[4];
  const key = `expense-bills/${scope}/${media.account_id}/${property}/${requestId}/${kind}/${requestId}`;
  return uuid(requestId) && key === expected && (kind === 'uploads' ? media.upload_key : media.object_key) === key;
}

async function removeObject(client: S3Client, bucket: string, key: string) {
  try {
    await client.send(new DeleteObjectCommand({ Bucket: bucket, Key: key }));
  } catch (error) {
    if (!isMissingObjectError(error)) throw error;
  }
}

export function expenseMediaHandler(operation: 'upload' | 'confirm' | 'read' | 'cleanup') {
  return async (request: Request): Promise<Response> => {
    const options = preflight(request);
    if (options) return options;
    if (!isAllowedOrigin(request.headers.get('origin'))) {
      return errorResponse(request, 403, 'origin_denied', 'Application origin not allowed.');
    }
    if (request.method !== 'POST') return errorResponse(request, 405, 'method_not_allowed', 'Use POST.');
    const context = await authenticate(request);
    if (!context) return errorResponse(request, 401, 'sign_in_required', 'Sign in to continue.');
    const body = await readJson(request);
    if (!body) return errorResponse(request, 400, 'invalid_request', 'Invalid request.');
    const rpc = async <T>(name: string, args: Record<string, unknown>): Promise<T> => {
      const { data, error } = await context.serviceClient.rpc(name, args);
      if (error) throw new RequestError(error.message, error.code === '42501' ? 403 : 400, 'expense_media_rejected');
      return data as T;
    };
    let claim: Media | null = null;
    try {
      const rateAction = operation === 'upload' ? 'upload_url'
        : operation === 'read' ? 'read_url'
          : operation === 'cleanup' ? 'delete' : 'confirm';
      if (!await consumeRateLimit(context, rateAction, 30)) {
        return errorResponse(request, 429, 'rate_limited', 'Too many requests. Wait and retry.');
      }
      const r2 = privateExpenseR2();
      const cleanStagingObject = async (media: Media) => {
        if (media.staging_deleted_at) return;
        if (media.bucket !== r2.bucket || !validKey(media, 'uploads')) {
          throw new RequestError('Invalid private bill staging reference.', 500, 'invalid_storage_reference');
        }
        await removeObject(r2.client, r2.bucket, media.upload_key);
        await rpc('service_expense_media_confirm_v1', {
          p_actor: context.user.id,
          p_media: media.id,
          p_action: 'STAGING_CLEANED',
        });
      };

      if (operation === 'upload') {
        if (!uuid(body.requestKey) || (body.scope !== 'TENANT_PERSONAL' && body.scope !== 'OWNER_BUSINESS')
          || (body.propertyId !== null && body.propertyId !== undefined && !uuid(body.propertyId))
          || typeof body.filename !== 'string'
          || !['image/jpeg', 'image/png', 'image/webp'].includes(String(body.mime))
          || typeof body.bytes !== 'number' || body.bytes < 1 || body.bytes > MAX_FILE_BYTES
          || typeof body.sha256 !== 'string' || !/^[0-9a-f]{64}$/.test(body.sha256)) {
          throw new RequestError('Choose a JPEG, PNG or WebP image up to 5 MB.', 400, 'invalid_bill');
        }
        const media = await rpc<Media>('service_expense_media_reserve_v1', {
          p_actor: context.user.id,
          p_scope: body.scope,
          p_property_id: body.propertyId ?? null,
          p_request_key: body.requestKey,
          p_filename: body.filename,
          p_mime: body.mime,
          p_bytes: body.bytes,
          p_sha256: body.sha256,
          p_bucket: r2.bucket,
        });
        if (media.bucket !== r2.bucket || !validKey(media, 'uploads')) {
          throw new RequestError('Invalid private bill storage reference.', 500, 'invalid_storage_reference');
        }
        if (media.status === 'VERIFIED') {
          await cleanStagingObject(media);
          return jsonResponse(request, { id: media.id, verified: true });
        }
        if (media.status === 'FINALIZING') {
          throw new RequestError('This bill is already being verified. Retry shortly.', 409, 'upload_in_progress');
        }
        if (media.status !== 'PENDING') {
          throw new RequestError('This upload has expired. Select the bill image again.', 409, 'upload_expired');
        }
        const remaining = Math.floor((Date.parse(media.upload_expires_at) - Date.now()) / 1000);
        if (remaining < 10) throw new RequestError('Upload expired. Select the bill image again.', 409, 'upload_expired');
        const url = await getSignedUrl(r2.client, new PutObjectCommand({
          Bucket: r2.bucket,
          Key: media.upload_key,
          ContentType: media.mime,
        }), { expiresIn: Math.min(300, remaining) });
        return jsonResponse(request, { id: media.id, url, expiresAt: media.upload_expires_at });
      }

      if (operation === 'confirm') {
        if (!uuid(body.mediaId)) throw new RequestError('Invalid bill reference.', 400, 'invalid_bill_reference');
        const media = await rpc<Media & { inProgress?: boolean }>('service_expense_media_confirm_v1', {
          p_actor: context.user.id, p_media: body.mediaId, p_action: 'BEGIN',
        });
        if (media.status === 'VERIFIED') {
          await cleanStagingObject(media);
          return jsonResponse(request, { id: media.id, verified: true });
        }
        if (media.inProgress) {
          throw new RequestError('This bill is already being verified. Retry shortly.', 409, 'upload_in_progress');
        }
        claim = media;
        if (media.bucket !== r2.bucket || !validKey(media, 'uploads') || !validKey(media, 'verified')) {
          throw new RequestError('Invalid private bill storage reference.', 500, 'invalid_storage_reference');
        }
        const head = await r2.client.send(new HeadObjectCommand({ Bucket: r2.bucket, Key: media.upload_key }));
        if (head.ContentLength !== media.bytes || head.ContentType !== media.mime) {
          throw new RequestError('Uploaded bill size or type does not match.', 400, 'bill_metadata_mismatch');
        }
        const object = await r2.client.send(new GetObjectCommand({ Bucket: r2.bucket, Key: media.upload_key }));
        const bytes = await object.Body?.transformToByteArray();
        if (!bytes || bytes.length !== media.bytes || await hash(bytes) !== media.sha256) {
          throw new RequestError('Uploaded bill changed. Select the image again.', 400, 'bill_integrity_failed');
        }
        const image = detectImage(bytes);
        if (!image || image.contentType !== media.mime || image.width < 1 || image.height < 1
          || image.width > 12000 || image.height > 12000) {
          throw new RequestError('The selected file is not a valid supported image.', 400, 'invalid_image');
        }
        await r2.client.send(new PutObjectCommand({
          Bucket: r2.bucket,
          Key: media.object_key,
          Body: bytes,
          ContentType: media.mime,
          CacheControl: 'private, no-store',
          IfNoneMatch: '*',
        }));
        const completed = await rpc<Media>('service_expense_media_confirm_v1', {
          p_actor: context.user.id,
          p_media: media.id,
          p_action: 'COMPLETE',
          p_token: media.finalization_token,
        });
        claim = null;
        await cleanStagingObject(completed);
        return jsonResponse(request, { id: media.id, verified: true });
      }

      if (operation === 'read') {
        if (!uuid(body.mediaId)) throw new RequestError('Invalid bill reference.', 400, 'invalid_bill_reference');
        const media = await rpc<Media>('service_expense_media_read_v1', {
          p_actor: context.user.id, p_media: body.mediaId,
        });
        if (media.bucket !== r2.bucket || !validKey(media, 'verified')) {
          throw new RequestError('Invalid private bill storage reference.', 500, 'invalid_storage_reference');
        }
        const disposition = body.download === true
          ? `attachment; filename="${media.filename.replace(/["\\\r\n]/g, '_')}"`
          : 'inline';
        const url = await getSignedUrl(r2.client, new GetObjectCommand({
          Bucket: r2.bucket,
          Key: media.object_key,
          ResponseCacheControl: 'private, no-store',
          ResponseContentType: media.mime,
          ResponseContentDisposition: disposition,
        }), { expiresIn: 60 });
        return jsonResponse(request, { url, expiresIn: 60, mime: media.mime, filename: media.filename });
      }

      if (!uuid(body.mediaId)) throw new RequestError('Invalid bill reference.', 400, 'invalid_bill_reference');
      const media = await rpc<Media & { cleanup_token: string }>('service_expense_media_cleanup_v1', {
        p_actor: context.user.id,
        p_media: body.mediaId,
        p_action: 'CLAIM',
      });
      if (media.bucket !== r2.bucket || !validKey(media, 'uploads') || !validKey(media, 'verified')) {
        throw new RequestError('Invalid private bill storage reference.', 500, 'invalid_storage_reference');
      }
      try {
        await removeObject(r2.client, r2.bucket, media.upload_key);
        if (media.cleanup_previous_status === 'VERIFIED') {
          await removeObject(r2.client, r2.bucket, media.object_key);
        }
        await rpc('service_expense_media_cleanup_v1', {
          p_actor: context.user.id,
          p_media: media.id,
          p_action: 'COMPLETE',
          p_token: media.cleanup_token,
        });
      } catch (cleanupError) {
        try {
          await rpc('service_expense_media_cleanup_v1', {
            p_actor: context.user.id,
            p_media: media.id,
            p_action: 'RETRY',
            p_token: media.cleanup_token,
          });
        } catch { /* The lease expires and remains retryable. */ }
        throw cleanupError;
      }
      return jsonResponse(request, { deleted: true });
    } catch (error) {
      if (claim) {
        try {
          await rpc('service_expense_media_confirm_v1', {
            p_actor: context.user.id,
            p_media: claim.id,
            p_action: 'RETRY',
            p_token: claim.finalization_token,
          });
        } catch { /* The finalization lease expires and remains retryable. */ }
      }
      if (error instanceof RequestError) return errorResponse(request, error.status, error.code, error.message);
      console.error('expense_media_operation_failed', { operation, error });
      return errorResponse(request, 500, 'expense_media_failed', 'The bill could not be processed. Check your connection and retry.');
    }
  };
}
