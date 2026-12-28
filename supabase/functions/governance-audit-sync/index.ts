import { authenticate } from '../_shared/auth.ts';
import { errorResponse, isAllowedOrigin, jsonResponse, preflight } from '../_shared/http.ts';

Deno.serve(async request => {
  const options = preflight(request);
  if (options) return options;
  if (!isAllowedOrigin(request.headers.get('origin'))) return errorResponse(request, 403, 'origin', 'Origin not allowed.');
  if (request.method !== 'POST') return errorResponse(request, 405, 'method', 'POST required.');
  try {
    const context = await authenticate(request);
    if (!context) return errorResponse(request, 401, 'auth', 'Sign in to synchronize.');
    // Bound the actual stream, not just the untrusted Content-Length header.
    const reader = request.body?.getReader();
    if (!reader) return errorResponse(request, 400, 'body', 'JSON required.');
    const chunks: Uint8Array[] = [];
    let size = 0;
    while (true) {
      const { value, done } = await reader.read();
      if (done) break;
      size += value.byteLength;
      if (size > 16_384) { await reader.cancel(); return errorResponse(request, 413, 'size', 'Batch too large.'); }
      chunks.push(value);
    }
    const bytes = new Uint8Array(size);
    let offset = 0;
    for (const chunk of chunks) { bytes.set(chunk, offset); offset += chunk.length; }
    let body;
    try { body = JSON.parse(new TextDecoder().decode(bytes)); } catch { return errorResponse(request, 400, 'json', 'Invalid JSON.'); }
    if (!body || Object.keys(body).some(key => key !== 'records') || !Array.isArray(body.records)
      || body.records.length < 1 || body.records.length > 20) return errorResponse(request, 400, 'batch', 'Expected 1–20 records.');
    // User-scoped RPC also validates all constraints, so direct RPC calls cannot bypass them.
    const { data, error } = await context.userClient.rpc('governance_login_location_sync_v1', { p_records: body.records });
    if (error) return errorResponse(request, error.code === '42501' ? 403 : error.code === '22023' ? 400 : 503,
      'sync', 'Location synchronization was not accepted.');
    if (data?.rateLimited) {
      const response = errorResponse(request, 429, 'rate_limit', 'Retry later.');
      response.headers.set('Retry-After', '60');
      response.headers.set('Access-Control-Expose-Headers', 'Retry-After');
      return response;
    }
    return jsonResponse(request, data);
  } catch { return errorResponse(request, 503, 'temporary', 'Synchronization temporarily unavailable.'); }
});
