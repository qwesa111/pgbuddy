import { createClient } from 'npm:@supabase/supabase-js@2';
import { deleteObject } from '../_shared/r2.ts';
import { createReviewR2Clients } from '../_shared/review-r2.ts';
import { errorResponse, jsonResponse, preflight } from '../_shared/http.ts';

const REVIEW_BUCKET = 'pgbuddy-review-private';

Deno.serve(async (request) => {
  const options = preflight(request);
  if (options) return options;
  if (request.method !== 'POST') return errorResponse(request, 405, 'method_not_allowed', 'Use POST for review media cleanup.');
  const expectedSecret = Deno.env.get('REVIEW_MEDIA_CLEANUP_SECRET') ?? '';
  if (!expectedSecret || request.headers.get('x-review-cleanup-secret') !== expectedSecret) {
    return errorResponse(request, 401, 'unauthorized_cleanup', 'Review media cleanup authorization is required.');
  }
  const supabaseUrl = Deno.env.get('SUPABASE_URL');
  const serviceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  if (!supabaseUrl || !serviceKey) return errorResponse(request, 503, 'database_unavailable', 'Review media cleanup is unavailable.');

  try {
    const r2 = createReviewR2Clients();
    const reviewBucket = Deno.env.get('R2_REVIEW_BUCKET_NAME') ?? '';
    const serviceClient = createClient(supabaseUrl, serviceKey, {
      auth: { persistSession: false, autoRefreshToken: false },
    });
    const { data: reservations, error } = await serviceClient.rpc('_property_review_media_cleanup_v1', { p_limit: 25 });
    if (error || !Array.isArray(reservations)) {
      return errorResponse(request, 503, 'cleanup_claim_failed', 'Expired review image uploads could not be claimed.');
    }

    let cleaned = 0;
    for (const reservation of reservations as Array<{
      bucket_name: string;
      upload_key: string;
      object_key: string | null;
      media_id: string;
      cleanup_token: string;
    }>) {
      if (reservation.bucket_name !== reviewBucket) {
        return errorResponse(request, 500, 'cleanup_bucket_mismatch', 'A review image references an unexpected storage bucket.');
      }
      await deleteObject(r2.client, reviewBucket, reservation.upload_key);
      if (reservation.object_key) {
        await deleteObject(r2.client, reviewBucket, reservation.object_key);
      }
      const { data: completed, error: completionError } = await serviceClient.rpc(
        '_property_review_media_cleanup_complete_v1',
        {
          p_media_id: reservation.media_id,
          p_cleanup_token: reservation.cleanup_token,
          p_staging_only: reservation.object_key === null,
        },
      );
      if (completionError || completed !== true) {
        return errorResponse(request, 503, 'cleanup_completion_failed', 'An image was removed but its cleanup record could not be completed.');
      }
      cleaned += 1;
    }
    const { data: scrubbed, error: retentionError } = await serviceClient.rpc('_property_review_retention_purge_v1', {
      p_before: new Date(Date.now() - 365 * 24 * 60 * 60 * 1000).toISOString(),
      p_limit: 100,
    });
    if (retentionError) return errorResponse(request, 503, 'retention_scrub_failed', 'Expired review report details could not be scrubbed.');
    return jsonResponse(request, { cleaned, retentionScrubbed: scrubbed ?? 0 });
  } catch (error) {
    console.error('Review media cleanup failed', error instanceof Error ? error.name : 'unknown');
    return errorResponse(request, 502, 'cleanup_unavailable', 'Review media cleanup could not be completed.');
  }
});
