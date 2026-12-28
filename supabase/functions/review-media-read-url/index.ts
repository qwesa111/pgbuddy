import { createClient } from 'npm:@supabase/supabase-js@2';
import { authenticate } from '../_shared/auth.ts';
import { errorResponse, jsonResponse, preflight, readJson } from '../_shared/http.ts';
import { createReadUrl } from '../_shared/r2.ts';
import { createReviewR2Clients } from '../_shared/review-r2.ts';

Deno.serve(async (request) => {
  const options = preflight(request);
  if (options) return options;
  if (request.method !== 'POST') return errorResponse(request, 405, 'method_not_allowed', 'Use POST to read review images.');
  const body = await readJson(request);
  const mediaId = typeof body?.mediaId === 'string' ? body.mediaId : '';
  if (!/^[0-9a-f-]{36}$/i.test(mediaId)) return errorResponse(request, 400, 'invalid_media', 'The image could not be identified.');
  try {
    const r2 = createReviewR2Clients();
    const context = await authenticate(request);
    let object: { bucketName?: string; objectKey?: string } | null = null;
    if (context) {
      const { data: ownMedia } = await context.userClient.rpc('tenant_review_media_read_v1', { p_media_id: mediaId });
      if (ownMedia && typeof ownMedia === 'object') object = ownMedia as typeof object;
      if (!object) {
        const { data: adminMedia } = await context.userClient.rpc('admin_review_media_read_v1', { p_media_id: mediaId });
        if (adminMedia && typeof adminMedia === 'object') object = adminMedia as typeof object;
      }
    }
    if (!object) {
      const supabaseUrl = Deno.env.get('SUPABASE_URL');
      const serviceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
      if (!supabaseUrl || !serviceKey) return errorResponse(request, 503, 'review_media_unavailable', 'Review image storage is unavailable.');
      const serviceClient = createClient(supabaseUrl, serviceKey, {
        auth: { persistSession: false, autoRefreshToken: false },
      });
      const { data, error } = await serviceClient.rpc('_property_review_media_read_v1', { p_media_id: mediaId });
      if (error) return errorResponse(request, 404, 'media_not_found', 'The image is not available.');
      if (data && typeof data === 'object') object = data as typeof object;
    }
    if (!object || typeof object.bucketName !== 'string' || typeof object.objectKey !== 'string') {
      return errorResponse(request, 404, 'media_not_found', 'The image is not available.');
    }
    const url = await createReadUrl(r2.client, object.bucketName, object.objectKey);
    return jsonResponse(request, { url, expiresInSeconds: 300 });
  } catch {
    return errorResponse(request, 503, 'media_read_unavailable', 'The image could not be loaded.');
  }
});
