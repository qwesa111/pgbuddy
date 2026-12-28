import { authenticate, consumeRateLimit, isActiveOwner, isActiveSuperAdmin } from '../_shared/auth.ts';
import { errorResponse, jsonResponse, preflight, readJson } from '../_shared/http.ts';
import { createR2Clients, createReadUrl } from '../_shared/r2.ts';

Deno.serve(async (request) => {
  const options = preflight(request);
  if (options) return options;
  if (request.method !== 'POST') return errorResponse(request, 405, 'method_not_allowed', 'Use POST for property media requests.');

  const context = await authenticate(request);
  if (!context) return errorResponse(request, 401, 'unauthenticated', 'Sign in to view property photographs.');

  const body = await readJson(request);
  const isBatchRequest = Array.isArray(body?.photoIds);
  const requestedIds: unknown[] = isBatchRequest ? body.photoIds : [body?.photoId];
  const validRequestedIds = requestedIds.filter((id): id is string => typeof id === 'string');
  const photoIds = Array.from(new Set(validRequestedIds));
  if (photoIds.length === 0
    || photoIds.length > 7
    || requestedIds.length > 7
    || validRequestedIds.length !== requestedIds.length
    || photoIds.some((id) => !/^[0-9a-f-]{36}$/i.test(id))) {
    return errorResponse(request, 400, 'invalid_photo', 'Provide one to seven valid photograph IDs.');
  }

  try {
    if (!await consumeRateLimit(context, 'read_url', 120, photoIds.length)) {
      return errorResponse(request, 429, 'rate_limited', 'Too many image requests. Wait one minute and retry.');
    }
    const { data: photos, error: photoError } = await context.serviceClient
      .from('property_photos')
      .select('id,property_id,object_key,public_object_key,media_url,upload_status')
      .in('id', photoIds);
    if (photoError) return errorResponse(request, 503, 'photo_lookup_failed', 'Photograph access could not be checked.');
    if (!photos || photos.length !== photoIds.length
      || photos.some((photo) => photo.upload_status !== 'VERIFIED')) {
      return errorResponse(request, 404, 'photo_not_found', 'The verified photograph was not found.');
    }

    const propertyIds = Array.from(new Set(photos.map((photo) => photo.property_id)));
    const { data: properties, error: propertyError } = await context.serviceClient
      .from('properties')
      .select('id,owner_id,approval_status,listing_status,deleted_at')
      .in('id', propertyIds);
    if (propertyError) return errorResponse(request, 503, 'property_lookup_failed', 'Photograph access could not be checked.');
    if (!properties || properties.length !== propertyIds.length
      || properties.some((property) => property.deleted_at)) {
      return errorResponse(request, 404, 'property_not_found', 'Property was not found.');
    }

    const [ownerAllowed, adminAllowed] = await Promise.all([
      isActiveOwner(context),
      isActiveSuperAdmin(context),
    ]);
    const propertyById = new Map(properties.map((property) => [property.id, property]));
    if (photos.some((photo) => {
      const property = propertyById.get(photo.property_id);
      return !property || (!adminAllowed && !(ownerAllowed && property.owner_id === context.user.id));
    })) {
      return errorResponse(request, 403, 'not_authorized', 'You are not authorized to view this photograph.');
    }

    const r2 = photos.some((photo) => {
      const property = propertyById.get(photo.property_id);
      return !(property?.approval_status === 'APPROVED'
        && property.listing_status === 'PUBLISHED'
        && photo.media_url
        && photo.public_object_key === photo.object_key);
    }) ? createR2Clients() : null;

    const result = new Array<{
      photoId: string;
      url: string;
      isPublic: boolean;
      expiresInSeconds?: number;
    }>(photos.length);
    let nextIndex = 0;
    const signWorker = async () => {
      while (nextIndex < photos.length) {
        const index = nextIndex++;
        const photo = photos[index];
        const property = propertyById.get(photo.property_id)!;
        if (property.approval_status === 'APPROVED'
          && property.listing_status === 'PUBLISHED'
          && photo.media_url
          && photo.public_object_key === photo.object_key) {
          result[index] = { photoId: photo.id, url: photo.media_url, isPublic: true };
        } else {
          if (!r2) throw new Error('R2_CONFIGURATION_MISSING');
          result[index] = {
            photoId: photo.id,
            url: await createReadUrl(r2.client, r2.config.stagingBucket, photo.object_key),
            isPublic: false,
            expiresInSeconds: 300,
          };
        }
      }
    };
    await Promise.all(Array.from({ length: Math.min(4, photos.length) }, signWorker));

    return isBatchRequest
      ? jsonResponse(request, { items: result })
      : jsonResponse(request, result[0]);
  } catch (error) {
    if (error instanceof Error && error.message.startsWith('R2_CONFIGURATION_')) {
      return errorResponse(request, 503, 'r2_configuration_missing', 'Property media storage is not configured. Contact support.');
    }
    if (error instanceof Error && error.message === 'R2_BUCKETS_MUST_BE_SEPARATE') {
      return errorResponse(request, 503, 'r2_bucket_configuration_invalid', 'Private staging and approved media buckets must be separate.');
    }
    if (error instanceof Error && error.message === 'PROPERTY_RATE_LIMIT_UNAVAILABLE') {
      return errorResponse(request, 503, 'rate_limiter_unavailable', 'Image access protection is temporarily unavailable.');
    }
    return errorResponse(request, 502, 'read_url_unavailable', 'A secure image URL could not be created.');
  }
});
