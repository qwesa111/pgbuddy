import { createClient } from 'npm:@supabase/supabase-js@2';
import { authenticate, isActiveSuperAdmin } from '../_shared/auth.ts';
import { errorResponse, isAllowedOrigin, jsonResponse, preflight } from '../_shared/http.ts';

const bucket = 'pgbuddy-governance-archive';
const checksum = async (bytes: ArrayBuffer) => Array.from(new Uint8Array(await crypto.subtle.digest('SHA-256', bytes)))
  .map(value => value.toString(16).padStart(2, '0')).join('');

Deno.serve(async request => {
  const options = preflight(request);
  if (options) return options;
  if (request.method !== 'POST') return errorResponse(request, 405, 'method', 'POST required.');
  if (!isAllowedOrigin(request.headers.get('origin'))) return errorResponse(request, 403, 'origin', 'Origin not allowed.');
  try {
    // A dedicated server-only scheduler secret, not a frontend service-role credential.
    const secret = Deno.env.get('GOVERNANCE_ARCHIVE_SECRET');
    if (!secret || request.headers.get('x-governance-secret') !== secret) {
      const context = await authenticate(request);
      if (!context || !await isActiveSuperAdmin(context)) return errorResponse(request, 403, 'admin', 'Active AAL2 administrator required.');
      // Exactly one manifest ID, no arbitrary object paths or broad file scans.
      const reader = request.body?.getReader();
      if (!reader) return errorResponse(request, 400, 'body', 'Batch ID required.');
      let text = '';
      const decoder = new TextDecoder();
      while (true) {
        const { value, done } = await reader.read();
        if (done) break;
        text += decoder.decode(value, { stream: true });
        if (text.length > 512) { await reader.cancel(); return errorResponse(request, 413, 'size', 'Request too large.'); }
      }
      const body = JSON.parse(text);
      if (!/^[0-9a-f-]{36}$/i.test(body.id || '') || Object.keys(body).some(key => key !== 'id')) return errorResponse(request, 400, 'id', 'Invalid batch ID.');
      const { data: manifest, error } = await context.serviceClient.from('governance_audit_archive_batches')
        .select('object_path,checksum').eq('id', body.id).eq('status', 'VERIFIED').gt('retention_expiry', new Date().toISOString()).maybeSingle();
      if (error || !manifest) return errorResponse(request, 404, 'archive', 'Archive unavailable.');
      const download = await context.serviceClient.storage.from(bucket).download(manifest.object_path);
      if (download.error || !download.data || download.data.size > 1_048_576) throw new Error('Download failed');
      const bytes = await download.data.arrayBuffer();
      if (await checksum(bytes) !== manifest.checksum) throw new Error('Verification failed');
      const response = jsonResponse(request, null);
      response.headers.set('Content-Type', 'application/gzip');
      response.headers.set('Content-Disposition', `attachment; filename="audit-${body.id}.json.gz"`);
      return new Response(bytes, { headers: response.headers });
    }
    // Source-retention architecture is not approved. No archive job is activated by M54.
    if (Deno.env.get('GOVERNANCE_ARCHIVE_ENABLED') !== 'true') return jsonResponse(request, { disabled: true, archived: 0 });
    const service = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!, { auth: { persistSession: false } });
    // SQL atomically claims deletion, invalidating stale upload/verification tokens.
    const expired = await service.rpc('governance_archive_delete_claim_v1');
    if (expired.error) throw expired.error;
    for (const row of expired.data || []) {
      const removed = await service.storage.from(bucket).remove([row.object_path]);
      if (removed.error) throw removed.error;
      const updated = await service.rpc('governance_archive_delete_finish_v1', { p_id: row.id, p_lease_token: row.lease_token });
      if (updated.error) throw updated.error;
    }
    const { data, error } = await service.rpc('governance_archive_claim_v1');
    if (error) throw error;
    if (!data) return jsonResponse(request, { archived: 0 });
    const bytes = await new Response(new Blob([JSON.stringify(data.records)]).stream().pipeThrough(new CompressionStream('gzip'))).arrayBuffer();
    const digest = await checksum(bytes);
    const guarded = await service.rpc('governance_archive_upload_guard_v1', { p_id: data.batch.id, p_lease_token: data.batch.lease_token });
    if (guarded.error || guarded.data !== data.batch.object_path) throw new Error('Archive lease lost');
    // Immutable object: retries may read an existing object, but NO worker overwrites it.
    // If a previous upload committed despite a network error, readback verifies its exact digest.
    const upload = await service.storage.from(bucket).upload(data.batch.object_path, bytes, { contentType: 'application/gzip', upsert: false });
    if (upload.error) {
      const existing = await service.storage.from(bucket).download(data.batch.object_path);
      if (existing.error || await checksum(await existing.data.arrayBuffer()) !== digest) {
        throw new Error('Archive upload or verification failed');
      }
    } else {
      const verify = await service.storage.from(bucket).download(data.batch.object_path);
      if (verify.error || await checksum(await verify.data.arrayBuffer()) !== digest) {
        throw new Error('Archive verification failed');
      }
    }
    const manifest = await service.rpc('governance_archive_verify_v1', { p_id: data.batch.id, p_lease_token: data.batch.lease_token, p_checksum: digest });
    if (manifest.error) throw manifest.error;
    return jsonResponse(request, { archived: data.records.length });
  } catch { return errorResponse(request, 503, 'archive', 'Archive operation was not completed.'); }
});
