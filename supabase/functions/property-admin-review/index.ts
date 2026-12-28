import { authenticate, isActiveSuperAdmin } from '../_shared/auth.ts';
import { errorResponse, jsonResponse, preflight, readJson } from '../_shared/http.ts';
import {
  approvedMediaUrl,
  copyApprovedObject,
  createR2Clients,
  deleteObject,
  detectImage,
  isMissingObjectError,
  readObject,
  summarizeR2Error,
} from '../_shared/r2.ts';
import { generatePropertyQr } from '../_shared/property-qr.ts';

type ReviewDecision = 'APPROVE' | 'UNDER_REVIEW' | 'CORRECTIONS_REQUIRED' | 'REJECTED' | 'SUSPENDED';

interface PublicationManifestItem {
  photoId: string;
  objectKey: string;
  contentType: string;
  fileSizeBytes: number;
  imageWidth: number;
  imageHeight: number;
  checksum: string;
  isChanged: boolean;
}

function redactDiagnosticText(value: unknown): string | null {
  if (typeof value !== 'string') return null;
  return value
    .replace(/\bBearer\s+[^\s,;]+/gi, 'Bearer [REDACTED]')
    .replace(/\beyJ[A-Za-z0-9_-]*\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\b/g, '[REDACTED_JWT]')
    .replace(/\b(access[\s_-]?token|refresh[\s_-]?token|claim[\s_-]?token|authorization|api[_-]?key|password|secret|signature)\s*[:=]\s*["']?[^"',;\s]+["']?/gi, '$1=[REDACTED]')
    .replace(/([?&](?:token|key|signature|secret)=)[^&\s]+/gi, '$1[REDACTED]')
    .replace(/Failing row contains \([^\r\n]*\)/gi, 'Failing row contains ([REDACTED_ROW])')
    .replace(/(Key\s+\([^)]*\)=)\([^)]*\)/gi, '$1([REDACTED])')
    .replace(/\b[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}\b/gi, '[REDACTED_EMAIL]')
    .replace(/\b[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}\b/gi, '[REDACTED_UUID]')
    .replace(/\+?\d[\d\s().-]{7,}\d/g, '[REDACTED_PHONE]');
}

function logApprovalDiagnostic(
  stage: string,
  propertyId: string | null,
  revisionId: string | null,
  details: Record<string, unknown> = {},
  failed = false,
): void {
  const entry = {
    stage,
    propertyId,
    revisionId,
    ...details,
  };
  if (failed) {
    console.error('PROPERTY_APPROVAL_DEBUG', entry);
  } else {
    console.info('PROPERTY_APPROVAL_DEBUG', entry);
  }
}

function rpcErrorDetails(error: unknown): Record<string, string | null> {
  const fields = error && typeof error === 'object'
    ? error as Record<string, unknown>
    : {};
  return {
    code: redactDiagnosticText(fields.code),
    message: redactDiagnosticText(fields.message ?? (error instanceof Error ? error.message : null)),
    details: redactDiagnosticText(fields.details),
    hint: redactDiagnosticText(fields.hint),
  };
}

function r2ErrorDetails(error: unknown): Record<string, string | number | null> {
  const summary = summarizeR2Error(error);
  const fields = error && typeof error === 'object'
    ? error as Record<string, unknown>
    : {};
  return {
    name: redactDiagnosticText(summary.name),
    message: redactDiagnosticText(fields.message ?? (error instanceof Error ? error.message : null)),
    httpStatus: summary.statusCode,
  };
}

async function requestCorrelationIds(request: Request): Promise<{
  propertyId: string | null;
  revisionId: string | null;
}> {
  try {
    const body = await request.clone().json();
    return {
      propertyId: typeof body?.propertyId === 'string' && /^[0-9a-f-]{36}$/i.test(body.propertyId)
        ? body.propertyId
        : null,
      revisionId: typeof body?.revisionId === 'string' && /^[0-9a-f-]{36}$/i.test(body.revisionId)
        ? body.revisionId
        : null,
    };
  } catch {
    return { propertyId: null, revisionId: null };
  }
}

async function removePublishedCopies(
  client: ReturnType<typeof createR2Clients>['client'],
  bucket: string,
  keys: string[],
  propertyId: string,
  revisionId: string,
): Promise<boolean> {
  const outcomes = await Promise.allSettled(keys.map((key) => deleteObject(client, bucket, key)));
  for (const outcome of outcomes) {
    if (outcome.status === 'rejected' && !isMissingObjectError(outcome.reason)) {
      logApprovalDiagnostic(
        'publication_failure_cleanup_r2_failed',
        propertyId,
        revisionId,
        r2ErrorDetails(outcome.reason),
        true,
      );
    }
  }
  return outcomes.every((outcome) => outcome.status === 'fulfilled'
    || isMissingObjectError(outcome.reason));
}

async function attemptPropertyQr(
  serviceClient: Parameters<typeof generatePropertyQr>[0],
  propertyId: string,
  revisionId: string,
): Promise<{ qrStatus: string | null; qrError?: string }> {
  logApprovalDiagnostic('qr_generation_started', propertyId, revisionId);
  try {
    const result = await generatePropertyQr(serviceClient, propertyId);
    logApprovalDiagnostic('qr_generation_succeeded', propertyId, revisionId);
    return { qrStatus: result.status === 'GENERATING' ? 'PENDING' : result.status };
  } catch (error) {
    logApprovalDiagnostic(
      'qr_generation_failed_after_publication',
      propertyId,
      revisionId,
      { error: rpcErrorDetails(error), r2Error: r2ErrorDetails(error) },
      true,
    );
    return { qrStatus: null, qrError: error instanceof Error && /^QR_APP_BASE_URL_(MISSING|INVALID)$/.test(error.message)
      ? 'Configure APP_BASE_URL in Edge secrets, then retry QR generation. Property approval succeeded.'
      : 'Property approval succeeded. QR generation needs attention; refresh QR status and retry.' };
  }
}

Deno.serve(async (request) => {
  const options = preflight(request);
  if (options) return options;
  if (request.method !== 'POST') return errorResponse(request, 405, 'method_not_allowed', 'Use POST for property review actions.');

  const authCorrelation = await requestCorrelationIds(request);
  const context = await authenticate(request);
  if (!context) {
    logApprovalDiagnostic(
      'admin_authorization_failed',
      authCorrelation.propertyId,
      authCorrelation.revisionId,
      { reason: 'unauthenticated' },
      true,
    );
    return errorResponse(request, 401, 'unauthenticated', 'Sign in to review properties.');
  }
  if (!await isActiveSuperAdmin(context)) {
    logApprovalDiagnostic(
      'admin_authorization_failed',
      authCorrelation.propertyId,
      authCorrelation.revisionId,
      { reason: 'active_super_admin_aal2_required' },
      true,
    );
    return errorResponse(request, 403, 'admin_aal2_required', 'An active Super Admin AAL2 session is required.');
  }
  logApprovalDiagnostic(
    'admin_authorization_succeeded',
    authCorrelation.propertyId,
    authCorrelation.revisionId,
    { aal2: context.aal === 'aal2' },
  );

  const body = await readJson(request);
  const propertyId = typeof body?.propertyId === 'string' ? body.propertyId : '';
  const revisionId = typeof body?.revisionId === 'string' ? body.revisionId : '';
  const submissionVersion = typeof body?.submissionVersion === 'number' ? body.submissionVersion : 0;
  const decision = typeof body?.decision === 'string' ? body.decision as ReviewDecision : null;
  const reason = typeof body?.reason === 'string' ? body.reason.trim() : '';
  if (!/^[0-9a-f-]{36}$/i.test(propertyId)
    || !/^[0-9a-f-]{36}$/i.test(revisionId)
    || !Number.isInteger(submissionVersion)
    || submissionVersion < 1
    || !decision
    || !['APPROVE', 'UNDER_REVIEW', 'CORRECTIONS_REQUIRED', 'REJECTED', 'SUSPENDED'].includes(decision)
    || ['CORRECTIONS_REQUIRED', 'REJECTED', 'SUSPENDED'].includes(decision)
      && (reason.length < 1 || reason.length > 2000)) {
    return errorResponse(request, 400, 'invalid_review', 'Provide a valid property revision decision.');
  }

  if (decision === 'APPROVE') {
    let claimToken = '';
    let changedKeys: string[] = [];
    try {
      const r2 = createR2Clients();
      logApprovalDiagnostic('publication_reservation_started', propertyId, revisionId);
      const { data: claim, error: beginError } = await context.serviceClient.rpc(
        'service_begin_property_revision_publication',
        {
          p_admin_user_id: context.user.id,
          p_admin_aal: context.aal,
          p_property_id: propertyId,
          p_revision_id: revisionId,
        },
      );
      if (beginError) {
        logApprovalDiagnostic(
          'publication_reservation_rpc_failed',
          propertyId,
          revisionId,
          { rpc: 'service_begin_property_revision_publication', error: rpcErrorDetails(beginError) },
          true,
        );
        return errorResponse(request, 409, 'approval_not_ready', 'The submitted revision is no longer ready for approval.');
      }
      if (!claim) {
        logApprovalDiagnostic(
          'publication_reservation_unexpected_response',
          propertyId,
          revisionId,
          { returnedStatus: null, expectedStatuses: ['CLAIMED', 'PUBLISHED'] },
          true,
        );
        return errorResponse(request, 409, 'approval_not_ready', 'The submitted revision is no longer ready for approval.');
      }
      if (claim.status === 'PUBLISHED') {
        logApprovalDiagnostic('publication_reservation_already_published', propertyId, revisionId, {
          returnedStatus: claim.status,
          expectedStatus: 'PUBLISHED',
        });
        const qrResult = await attemptPropertyQr(context.serviceClient, propertyId, revisionId);
        return jsonResponse(request, {
          propertyId,
          revisionId,
          status: 'APPROVED',
          listingStatus: 'PUBLISHED',
          ...qrResult,
        });
      }
      if (claim.status !== 'CLAIMED'
        || typeof claim.claimToken !== 'string'
        || !Array.isArray(claim.manifest)) {
        logApprovalDiagnostic(
          'publication_reservation_unexpected_response',
          propertyId,
          revisionId,
          {
            returnedStatus: typeof claim.status === 'string' ? claim.status : null,
            expectedStatus: 'CLAIMED with claim token and media manifest, or PUBLISHED',
          },
          true,
        );
        return errorResponse(request, 503, 'publication_claim_invalid', 'The publication claim could not be read.');
      }
      logApprovalDiagnostic('publication_reservation_succeeded', propertyId, revisionId, {
        returnedStatus: claim.status,
        expectedStatus: 'CLAIMED',
        manifestCount: claim.manifest.length,
      });
      claimToken = claim.claimToken;
      const manifest = claim.manifest as PublicationManifestItem[];
      const changed = manifest.filter((item) => item.isChanged);
      changedKeys = changed.map((item) => item.objectKey);

      const mediaUrls = new Array<{ photo_id: string; public_object_key: string; media_url: string }>(changed.length);
      let nextIndex = 0;
      logApprovalDiagnostic('r2_media_copy_started', propertyId, revisionId, {
        mediaCount: changed.length,
        concurrency: Math.min(4, changed.length),
      });
      const publishWorker = async () => {
        while (nextIndex < changed.length) {
          const index = nextIndex++;
          const photo = changed[index];
          const bytes = await readObject(r2.client, r2.config.stagingBucket, photo.objectKey);
          const image = detectImage(bytes);
          const digest = await crypto.subtle.digest('SHA-256', bytes);
          const checksum = Array.from(new Uint8Array(digest), (byte) => byte.toString(16).padStart(2, '0')).join('');
          if (!image
            || bytes.length !== photo.fileSizeBytes
            || image.contentType !== photo.contentType
            || image.width !== photo.imageWidth
            || image.height !== photo.imageHeight
            || checksum !== photo.checksum) {
            throw new Error('PHOTO_MANIFEST_MISMATCH');
          }
          await copyApprovedObject(
            r2.client,
            r2.config.stagingBucket,
            r2.config.approvedBucket,
            photo.objectKey,
            photo.contentType,
          );
          const publishedBytes = await readObject(r2.client, r2.config.approvedBucket, photo.objectKey);
          const publishedImage = detectImage(publishedBytes);
          const publishedDigest = await crypto.subtle.digest('SHA-256', publishedBytes);
          const publishedChecksum = Array.from(
            new Uint8Array(publishedDigest),
            (byte) => byte.toString(16).padStart(2, '0'),
          ).join('');
          if (!publishedImage
            || publishedBytes.length !== photo.fileSizeBytes
            || publishedImage.contentType !== photo.contentType
            || publishedImage.width !== photo.imageWidth
            || publishedImage.height !== photo.imageHeight
            || publishedChecksum !== photo.checksum) {
            throw new Error('APPROVED_MEDIA_COPY_VERIFICATION_FAILED');
          }
          mediaUrls[index] = {
            photo_id: photo.photoId,
            public_object_key: photo.objectKey,
            media_url: approvedMediaUrl(r2.config.publicBaseUrl, photo.objectKey),
          };
        }
      };
      try {
        await Promise.all(Array.from({ length: Math.min(4, changed.length) }, publishWorker));
      } catch (error) {
        logApprovalDiagnostic(
          'r2_media_copy_failed',
          propertyId,
          revisionId,
          r2ErrorDetails(error),
          true,
        );
        throw error;
      }
      logApprovalDiagnostic('r2_media_copy_succeeded', propertyId, revisionId, {
        mediaCount: changed.length,
      });

      logApprovalDiagnostic('publication_completion_started', propertyId, revisionId);
      const { data: completed, error: completeError } = await context.serviceClient.rpc(
        'service_complete_property_revision_publication',
        {
          p_admin_user_id: context.user.id,
          p_admin_aal: context.aal,
          p_property_id: propertyId,
          p_revision_id: revisionId,
          p_claim_token: claimToken,
          p_media_urls: mediaUrls,
        },
      );
      if (completeError) {
        logApprovalDiagnostic(
          'publication_completion_rpc_failed',
          propertyId,
          revisionId,
          { rpc: 'service_complete_property_revision_publication', error: rpcErrorDetails(completeError) },
          true,
        );
      } else if (completed?.status !== 'APPROVED') {
        logApprovalDiagnostic(
          'publication_completion_unexpected_response',
          propertyId,
          revisionId,
          {
            returnedStatus: typeof completed?.status === 'string' ? completed.status : null,
            expectedStatus: 'APPROVED',
          },
          true,
        );
      } else {
        logApprovalDiagnostic('publication_completion_succeeded', propertyId, revisionId, {
          returnedStatus: completed.status,
          expectedStatus: 'APPROVED',
        });
      }
      if (completeError || completed?.status !== 'APPROVED') {
        const { data: publicationState, error: publicationStateError } = await context.serviceClient.rpc(
          'service_get_property_revision_publication',
          { p_property_id: propertyId, p_revision_id: revisionId },
        );
        if (publicationStateError) {
          logApprovalDiagnostic(
            'publication_state_recovery_rpc_failed',
            propertyId,
            revisionId,
            {
              rpc: 'service_get_property_revision_publication',
              error: rpcErrorDetails(publicationStateError),
            },
            true,
          );
        } else if (publicationState?.status !== 'PUBLISHED') {
          logApprovalDiagnostic(
            'publication_state_not_published',
            propertyId,
            revisionId,
            {
              returnedStatus: typeof publicationState?.status === 'string' ? publicationState.status : null,
              expectedStatus: 'PUBLISHED',
            },
            true,
          );
        } else {
          logApprovalDiagnostic('publication_state_confirmed_published', propertyId, revisionId, {
            returnedStatus: publicationState.status,
            expectedStatus: 'PUBLISHED',
          });
        }
        if (publicationState?.status === 'PUBLISHED') {
          const qrResult = await attemptPropertyQr(context.serviceClient, propertyId, revisionId);
          return jsonResponse(request, {
            propertyId,
            revisionId,
            status: 'APPROVED',
            listingStatus: 'PUBLISHED',
            ...qrResult,
          });
        }
        logApprovalDiagnostic('publication_failure_cleanup_started', propertyId, revisionId, {
          approvedMediaCount: changedKeys.length,
        });
        const copiesRemoved = await removePublishedCopies(
          r2.client,
          r2.config.approvedBucket,
          changedKeys,
          propertyId,
          revisionId,
        );
        const { error: failError } = await context.serviceClient.rpc('service_fail_property_revision_publication', {
          p_property_id: propertyId,
          p_revision_id: revisionId,
          p_claim_token: claimToken,
          p_error_code: 'publication_activation_failed',
          p_error_message: 'Database revision activation failed. Retry after checking publication state.',
        });
        if (failError) {
          logApprovalDiagnostic(
            'publication_failure_cleanup_rpc_failed',
            propertyId,
            revisionId,
            {
              rpc: 'service_fail_property_revision_publication',
              error: rpcErrorDetails(failError),
              approvedCopiesRemoved: copiesRemoved,
            },
            true,
          );
        } else {
          logApprovalDiagnostic('publication_failure_cleanup_completed', propertyId, revisionId, {
            approvedCopiesRemoved: copiesRemoved,
          });
        }
        if (failError) {
          return errorResponse(request, 503, 'publication_recovery_pending', 'Publication recovery is pending; retry after checking the property state.');
        }
        if (!copiesRemoved) {
          return errorResponse(request, 503, 'publication_cleanup_pending', 'The property revision was not activated, but approved media cleanup remains pending.');
        }
        return errorResponse(request, 503, 'publication_activation_failed', 'The revision could not be activated. Retry after checking publication state.');
      }
      const qrResult = await attemptPropertyQr(context.serviceClient, propertyId, revisionId);
      return jsonResponse(request, {
        propertyId,
        revisionId,
        status: 'APPROVED',
        listingStatus: 'PUBLISHED',
        ...qrResult,
      });
    } catch (error) {
      logApprovalDiagnostic(
        'approval_pipeline_failed',
        propertyId,
        revisionId,
        { error: rpcErrorDetails(error), r2Error: r2ErrorDetails(error) },
        true,
      );
      if (claimToken) {
        const r2 = createR2Clients();
        logApprovalDiagnostic('publication_failure_cleanup_started', propertyId, revisionId, {
          approvedMediaCount: changedKeys.length,
        });
        const copiesRemoved = await removePublishedCopies(
          r2.client,
          r2.config.approvedBucket,
          changedKeys,
          propertyId,
          revisionId,
        );
        logApprovalDiagnostic('publication_failure_cleanup_r2_completed', propertyId, revisionId, {
          approvedCopiesRemoved: copiesRemoved,
        }, !copiesRemoved);
        const { error: failError } = await context.serviceClient.rpc('service_fail_property_revision_publication', {
          p_property_id: propertyId,
          p_revision_id: revisionId,
          p_claim_token: claimToken,
          p_error_code: error instanceof Error ? error.message : 'publication_failed',
          p_error_message: 'Revision media publication failed. The previous approved revision remains active.',
        });
        if (failError) {
          logApprovalDiagnostic(
            'publication_failure_cleanup_rpc_failed',
            propertyId,
            revisionId,
            {
              rpc: 'service_fail_property_revision_publication',
              error: rpcErrorDetails(failError),
              approvedCopiesRemoved: copiesRemoved,
            },
            true,
          );
        } else {
          logApprovalDiagnostic('publication_failure_cleanup_completed', propertyId, revisionId, {
            approvedCopiesRemoved: copiesRemoved,
          });
        }
      }
      if (error instanceof Error && error.message.startsWith('R2_CONFIGURATION_')) {
        return errorResponse(request, 503, 'r2_configuration_missing', 'Property media storage is not configured.');
      }
      if (error instanceof Error && error.message === 'R2_BUCKETS_MUST_BE_SEPARATE') {
        return errorResponse(request, 503, 'r2_bucket_configuration_invalid', 'Private staging and approved media buckets must be separate.');
      }
      return errorResponse(request, 502, 'publication_failed', 'Revision media publication failed. The previous approved revision remains active.');
    }
  }

  if (decision === 'SUSPENDED') {
    try {
      const r2 = createR2Clients();
      const { data: property, error: propertyError } = await context.serviceClient
        .from('properties')
        .select('id,approval_status,publication_status,current_submission_version')
        .eq('id', propertyId)
        .is('deleted_at', null)
        .maybeSingle();
      if (propertyError || !property) return errorResponse(request, 404, 'property_not_found', 'Property was not found.');
      if (property.approval_status === 'SUSPENDED' && property.publication_status === 'NOT_PUBLISHED') {
        return jsonResponse(request, { propertyId, status: 'SUSPENDED', listingStatus: 'SUSPENDED' });
      }
      if (!(property.approval_status === 'SUSPENDED' && property.publication_status === 'UNPUBLISHING')) {
        const { error: reviewError } = await context.userClient.rpc('admin_review_property', {
          p_property_id: propertyId,
          p_submission_version: submissionVersion,
          p_decision: 'SUSPENDED',
          p_reason: reason,
        });
        if (reviewError) return errorResponse(request, 409, 'suspension_not_applied', 'The property could not be suspended.');
      }
      const { data: photos, error: photoError } = await context.serviceClient
        .from('property_photos')
        .select('public_object_key')
        .eq('property_id', propertyId)
        .not('public_object_key', 'is', null);
      if (photoError || !photos) return errorResponse(request, 503, 'media_lookup_failed', 'Suspended property media cleanup could not be checked.');
      const cleaned = await removePublishedCopies(
        r2.client,
        r2.config.approvedBucket,
        photos.map((photo) => photo.public_object_key).filter((key): key is string => Boolean(key)),
        propertyId,
        revisionId,
      );
      if (!cleaned) return errorResponse(request, 503, 'media_cleanup_pending', 'The property is suspended and hidden, but public media cleanup must be retried.');
      const { error: finishError } = await context.userClient.rpc('admin_finish_property_unpublish', {
        p_property_id: propertyId,
      });
      if (finishError) return errorResponse(request, 503, 'media_cleanup_pending', 'The property is suspended. Retry to finalize media cleanup.');
      return jsonResponse(request, { propertyId, status: 'SUSPENDED', listingStatus: 'SUSPENDED' });
    } catch (error) {
      if (error instanceof Error && error.message.startsWith('R2_CONFIGURATION_')) {
        return errorResponse(request, 503, 'r2_configuration_missing', 'Property media storage is not configured.');
      }
      if (error instanceof Error && error.message === 'R2_BUCKETS_MUST_BE_SEPARATE') {
        return errorResponse(request, 503, 'r2_bucket_configuration_invalid', 'Private staging and approved media buckets must be separate.');
      }
      return errorResponse(request, 503, 'media_cleanup_pending', 'The property is hidden but media cleanup could not be confirmed.');
    }
  }

  const { error } = await context.userClient.rpc('admin_review_property_revision_v1', {
    p_property_id: propertyId,
    p_revision_id: revisionId,
    p_decision: decision,
    p_reason: reason || null,
  });
  if (error) return errorResponse(request, 409, 'review_not_applied', 'The revision review action was rejected.');
  return jsonResponse(request, { propertyId, revisionId, status: decision });
});
