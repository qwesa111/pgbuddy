import { S3Client, GetObjectCommand, HeadObjectCommand, PutObjectCommand, DeleteObjectCommand } from 'npm:@aws-sdk/client-s3@3.1189.0';
import { getSignedUrl } from 'npm:@aws-sdk/s3-request-presigner@3.1189.0';
import { authenticate, consumeRateLimit, isActiveSuperAdmin } from './auth.ts';
import { preflight, isAllowedOrigin, readJson, jsonResponse, errorResponse } from './http.ts';
import { detectImage, isMissingObjectError } from './r2.ts';

type Media = { id: string; onboarding_id: string; bucket: string; upload_key: string; object_key: string; filename: string; category: string; mime: string; bytes: number; sha256: string; status: string; finalization_token: string; upload_expires_at: string };
const uuid = (value: unknown): value is string => typeof value === 'string' && /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(value);
const noInternalWs = (s: string) => !/[\s\x00-\x1f\x7f]/.test(s);
function privateR2() {
  const bucket = (Deno.env.get('R2_TENANT_BUCKET_NAME') ?? '').trim();
  const endpoint = (Deno.env.get('R2_ENDPOINT') ?? '').trim();
  const region = (Deno.env.get('R2_REGION') ?? 'auto').trim();
  const accessKeyId = (Deno.env.get('R2_TENANT_ACCESS_KEY_ID') ?? '').trim();
  const secretAccessKey = (Deno.env.get('R2_TENANT_SECRET_ACCESS_KEY') ?? '').trim();
  const stagingBucket = (Deno.env.get('R2_BUCKET_NAME') ?? '').trim();
  const approvedBucket = (Deno.env.get('R2_APPROVED_BUCKET_NAME') ?? '').trim();
  if (!bucket || !accessKeyId || !secretAccessKey || !endpoint)
    throw new Error('Private tenant storage is not configured.');
  if (!noInternalWs(accessKeyId) || !noInternalWs(secretAccessKey))
    throw new Error('Private tenant storage is not configured.');
  if (bucket === stagingBucket || bucket === approvedBucket)
    throw new Error('Private tenant storage is not configured.');
  if (!/^https:\/\/[a-z0-9.-]+\/?$/i.test(endpoint))
    throw new Error('Private tenant storage is not configured.');
  return { bucket, client: new S3Client({ endpoint, region, forcePathStyle: true, credentials: { accessKeyId, secretAccessKey }, requestChecksumCalculation: 'WHEN_REQUIRED', responseChecksumValidation: 'WHEN_REQUIRED' }) };
}
const hash = async (bytes: Uint8Array) => Array.from(new Uint8Array(await crypto.subtle.digest('SHA-256', new Uint8Array(bytes).buffer))).map((b) => b.toString(16).padStart(2, '0')).join('');
const keyValid = (key: string) => /^tenant-onboarding\/[0-9a-f-]{36}\/[0-9a-f-]{36}\/(uploads|photos|documents)\/[0-9a-f-]{36}\.(jpg|png|webp|pdf)$/.test(key);

export function tenantMediaHandler(operation: 'upload' | 'confirm' | 'read' | 'cleanup') {
 return async (request: Request): Promise<Response> => {
  const options = preflight(request); if (options) return options;
  if (!isAllowedOrigin(request.headers.get('origin'))) return errorResponse(request, 403, 'origin_denied', 'Application origin not allowed.');
  if (request.method !== 'POST') return errorResponse(request, 405, 'method_not_allowed', 'Use POST.');
  const context = await authenticate(request); if (!context) return errorResponse(request, 401, 'sign_in_required', 'Sign in to continue.');
  const body = await readJson(request); if (!body) return errorResponse(request, 400, 'invalid_request', 'Invalid request.');
  let claim: Media | null = null;
  const rpc = async <T>(name: string, args: Record<string, unknown>): Promise<T> => { const { data, error } = await context.serviceClient.rpc(name, args); if (error) throw new Error(error.message); return data as T; };
  try {
   const action = operation === 'upload' ? 'upload_url' : operation === 'read' ? 'read_url' : operation === 'cleanup' ? 'delete' : 'confirm';
   if (!await consumeRateLimit(context, action, operation === 'cleanup' ? 5 : 30)) return errorResponse(request, 429, 'rate_limited', 'Too many requests. Wait a minute and retry.');
   const r2 = privateR2();
   if (operation === 'upload') {
    if (!uuid(body.onboardingId) || !uuid(body.requestKey)) throw new Error('Invalid onboarding or upload reference.');
    const m = await rpc<Media>('service_tenant_media_reserve_v1', { p_actor: context.user.id, p_id: body.onboardingId, p_request_key: body.requestKey, p_category: body.category, p_document_type: body.documentType || null, p_description: body.description || null, p_capture_source: body.captureSource || null, p_filename: body.filename, p_mime: body.mime, p_bytes: body.bytes, p_sha256: body.sha256, p_bucket: r2.bucket });
    if (m.bucket !== r2.bucket || !keyValid(m.upload_key)) throw new Error('Invalid private storage reference.');
    if (m.status === 'VERIFIED') return jsonResponse(request, { id: m.id, verified: true });
    const remaining = Math.floor((Date.parse(m.upload_expires_at) - Date.now()) / 1000);
    if (remaining < 10 || m.status !== 'PENDING') throw new Error('Upload expired or in progress. Retry confirmation, or remove the file and upload again.');
    const url = await getSignedUrl(r2.client, new PutObjectCommand({ Bucket: r2.bucket, Key: m.upload_key, ContentType: m.mime }), { expiresIn: Math.min(300, remaining) });
    return jsonResponse(request, { id: m.id, url, expiresAt: m.upload_expires_at });
   }
   if (operation === 'confirm') {
    if (!uuid(body.mediaId)) throw new Error('Invalid upload reference.');
    const m = await rpc<Media>('service_tenant_media_confirm_v1', { p_actor: context.user.id, p_media: body.mediaId, p_action: 'BEGIN' });
    if (m.status === 'VERIFIED') return jsonResponse(request, { id: m.id, verified: true });
    claim = m;
    if (m.bucket !== r2.bucket || !keyValid(m.upload_key) || !keyValid(m.object_key)) throw new Error('Invalid private storage reference.');
    const head = await r2.client.send(new HeadObjectCommand({ Bucket: r2.bucket, Key: m.upload_key }));
    if (head.ContentLength !== m.bytes || head.ContentType !== m.mime || m.bytes > 10485760) throw new Error('Uploaded size or type does not match. Replace the file.');
    // Range bounds memory even if a replay changes the staging object after HEAD.
    const object = await r2.client.send(new GetObjectCommand({ Bucket: r2.bucket, Key: m.upload_key, Range: `bytes=0-${m.bytes - 1}` }));
    const bytes = await object.Body?.transformToByteArray();
    if (!bytes || bytes.length !== m.bytes || await hash(bytes) !== m.sha256) throw new Error('Uploaded content changed. Replace the file.');
    const image = detectImage(bytes);
    const pdf = m.category === 'DOCUMENT' && m.mime === 'application/pdf' && new TextDecoder().decode(bytes.slice(0, 5)) === '%PDF-' && new TextDecoder().decode(bytes.slice(-1024)).includes('%%EOF');
    if (!pdf && (!image || image.contentType !== m.mime || image.width < 1 || image.height < 1 || image.width * image.height > 50000000 || image.width > 12000 || image.height > 12000)) throw new Error('File signature or image dimensions are invalid. Choose a supported image or PDF.');
    // Write the exact bytes validated above, never COPY a mutable upload. Final keys are never presigned for PUT.
    try {
     await r2.client.send(new PutObjectCommand({ Bucket: r2.bucket, Key: m.object_key, Body: bytes, ContentType: m.mime, CacheControl: 'private, no-store', ContentDisposition: m.category === 'DOCUMENT' ? 'attachment' : 'inline', IfNoneMatch: '*' }));
    } catch (error) {
     if ((error as { $metadata?: { httpStatusCode?: number } }).$metadata?.httpStatusCode !== 412) throw error;
     const final = await r2.client.send(new GetObjectCommand({ Bucket: r2.bucket, Key: m.object_key, Range: `bytes=0-${m.bytes}` }));
     const stored = await final.Body?.transformToByteArray();
     if (!stored || stored.length !== m.bytes || await hash(stored) !== m.sha256) throw new Error('Final object integrity check failed.');
    }
    await rpc('service_tenant_media_confirm_v1', { p_actor: context.user.id, p_media: m.id, p_action: 'COMPLETE', p_token: m.finalization_token });
    claim = null;
    // Staging URL remains short-lived; final records reference only immutable private keys.
    return jsonResponse(request, { id: m.id, verified: true });
   }
   if (operation === 'read') {
    if (!uuid(body.mediaId)) throw new Error('Invalid media reference.');
    const m = await rpc<Media>('service_tenant_media_read_v1', { p_actor: context.user.id, p_media: body.mediaId, p_aal: context.aal, p_purpose: typeof body.purpose === 'string' ? body.purpose : null });
    if (m.bucket !== r2.bucket || !keyValid(m.object_key)) throw new Error('Invalid private storage reference.');
    const url = await getSignedUrl(r2.client, new GetObjectCommand({ Bucket: r2.bucket, Key: m.object_key, ResponseCacheControl: 'private, no-store', ResponseContentType: m.mime, ResponseContentDisposition: m.category === 'DOCUMENT' ? 'attachment; filename="identity-document"' : 'inline' }), { expiresIn: 60 });
    return jsonResponse(request, { url, expiresIn: 60, mime: m.mime });
   }
   if (!await isActiveSuperAdmin(context) || body.confirm !== 'DELETE_ELIGIBLE_TENANT_MEDIA') return errorResponse(request, 403, 'admin_required', 'Explicit AAL2 administrator cleanup authorization required.');
   const draftDays = Number((Deno.env.get('TENANT_DRAFT_RETENTION_DAYS') ?? '').trim());
   const rejectedDays = Number((Deno.env.get('TENANT_REJECTED_RETENTION_DAYS') ?? '').trim());
   const staging = await rpc<Array<{id: string; bucket: string; uploadKey: string}>>('service_tenant_media_cleanup_v1', { p_action: 'STAGING', p_draft_days: draftDays, p_rejected_days: rejectedDays });
   for (const m of staging) {
    if (m.bucket !== r2.bucket || !keyValid(m.uploadKey) || !m.uploadKey.includes('/uploads/')) throw new Error('Cleanup refused an unexpected staging reference.');
    try { await r2.client.send(new DeleteObjectCommand({ Bucket: r2.bucket, Key: m.uploadKey })); } catch (error) { if (!isMissingObjectError(error)) throw error; }
    await rpc('service_tenant_media_cleanup_v1', { p_action: 'STAGING_COMPLETE', p_draft_days: draftDays, p_rejected_days: rejectedDays, p_media: m.id });
   }
   const rows = await rpc<Array<{ id: string; bucket: string; uploadKey: string; objectKey: string; token: string }>>('service_tenant_media_cleanup_v1', { p_action: 'CLAIM', p_draft_days: draftDays, p_rejected_days: rejectedDays });
   let deleted = 0;
   for (const m of rows) {
    if (m.bucket !== r2.bucket || !keyValid(m.uploadKey) || !keyValid(m.objectKey)) throw new Error('Cleanup refused an unexpected private storage reference.');
    for (const key of [m.uploadKey, m.objectKey]) { try { await r2.client.send(new DeleteObjectCommand({ Bucket: r2.bucket, Key: key })); } catch (error) { if (!isMissingObjectError(error)) throw error; } }
    await rpc('service_tenant_media_cleanup_v1', { p_action: 'COMPLETE', p_draft_days: draftDays, p_rejected_days: rejectedDays, p_media: m.id, p_token: m.token }); deleted++;
   }
   // Deleted drafts no longer have tenant_media rows. Their exact private keys
   // survive in a durable, service-only outbox until both R2 deletes succeed.
   const draftRows = await rpc<Array<{ id: string; bucket: string; uploadKey: string; objectKey: string; token: string }>>('service_tenant_draft_cleanup_v1', { p_action: 'CLAIM' });
   let draftMediaDeleted = 0;
   for (const m of draftRows) {
    if (m.bucket !== r2.bucket || !keyValid(m.uploadKey) || !keyValid(m.objectKey) || !m.uploadKey.includes('/uploads/')) throw new Error('Cleanup refused an unexpected private storage reference.');
    for (const key of [m.uploadKey, m.objectKey]) {
     try { await r2.client.send(new DeleteObjectCommand({ Bucket: r2.bucket, Key: key })); }
     catch (error) { if (!isMissingObjectError(error)) throw error; }
    }
    await rpc('service_tenant_draft_cleanup_v1', { p_action: 'COMPLETE', p_media: m.id, p_token: m.token });
    draftMediaDeleted++;
   }
   return jsonResponse(request, { deleted, draftMediaDeleted, stagingDeleted: staging.length, moreMayRemain: rows.length === 25 || staging.length === 25 || draftRows.length === 25 });
  } catch (error) {
   if (claim) { try { await rpc('service_tenant_media_confirm_v1', { p_actor: context.user.id, p_media: claim.id, p_action: 'RETRY', p_token: claim.finalization_token }); } catch { /* Durable lease permits recovery after timeout. */ } }
   const message = error instanceof Error ? error.message : '';
   // Do not return SDK errors, object keys, SQL details, or signed URLs in diagnostics.
   const safe = /^(Upload |Uploaded |File signature|Invalid |Private tenant|Only your|Property unavailable|Record not found|Document not available|Too many|Final object|Stale upload|Explicit operational)/.test(message) && !message.includes('tenant-onboarding/') ? message : 'Private media request failed. Check your access and retry.';
   return errorResponse(request, 409, 'tenant_media_failed', safe);
  }
 };
}
