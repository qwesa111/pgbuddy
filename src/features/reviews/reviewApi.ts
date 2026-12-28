import { supabase } from '../../lib/supabase';
import { queryClient } from '../../lib/queryClient';

export type ReviewCategoryCode =
  | 'FOOD_QUALITY'
  | 'CLEANLINESS'
  | 'MAINTENANCE'
  | 'OWNER_BEHAVIOUR'
  | 'ROOM_FACILITIES'
  | 'SAFETY_SECURITY'
  | 'VALUE_FOR_MONEY'
  | 'WIFI_UTILITIES';

export const REVIEW_CATEGORIES: Array<{ code: ReviewCategoryCode; label: string }> = [
  { code: 'FOOD_QUALITY', label: 'Food Quality' },
  { code: 'CLEANLINESS', label: 'Cleanliness' },
  { code: 'MAINTENANCE', label: 'Maintenance' },
  { code: 'OWNER_BEHAVIOUR', label: 'Owner Behaviour' },
  { code: 'ROOM_FACILITIES', label: 'Room Facilities' },
  { code: 'SAFETY_SECURITY', label: 'Safety & Security' },
  { code: 'VALUE_FOR_MONEY', label: 'Value for Money' },
  { code: 'WIFI_UTILITIES', label: 'Wi-Fi & Utilities' },
];

export interface ReviewSummary {
  overallAverage: number | null;
  totalRatings: number;
  writtenReviews: number;
  positivePercentage: number | null;
  categories: Record<ReviewCategoryCode, { average: number | null; count: number }>;
  distribution: Record<string, number>;
}

export interface ReviewMedia {
  id: string;
  sortOrder: number;
  status?: string;
  url?: string | null;
}

export interface PublicReview {
  id: string;
  displayName: string;
  verifiedTenant: boolean;
  overallRating: number;
  title: string | null;
  reviewText: string | null;
  createdAt: string;
  editedAt: string | null;
  helpfulCount: number;
  categoryRatings: Partial<Record<ReviewCategoryCode, number>>;
  media: ReviewMedia[];
  ownerResponse: {
    text: string;
    createdAt: string;
    updatedAt: string;
    edited: boolean;
    reviewRevisionNumber: number;
    isCurrentReviewRevision: boolean;
  } | null;
}

export interface ReviewPage<T> {
  items: T[];
  totalCount: number;
}

export interface TenantReview {
  id: string;
  propertyId: string;
  propertyName: string;
  city: string | null;
  locality: string | null;
  imageUrl: string | null;
  overallRating: number;
  title: string | null;
  reviewText: string | null;
  isAnonymous: boolean;
  status: string;
  revisionNumber: number;
  createdAt: string;
  editedAt: string | null;
  categoryRatings: Partial<Record<ReviewCategoryCode, number>>;
  media: ReviewMedia[];
  response: {
    text: string;
    createdAt: string;
    updatedAt: string;
    edited: boolean;
    reviewRevisionNumber: number;
    isCurrentReviewRevision: boolean;
  } | null;
}

export interface ReviewEligibility {
  propertyId: string;
  propertyCode: string;
  propertyName: string;
  city: string | null;
  locality: string | null;
  imageUrl: string | null;
  verifiedStay: boolean;
  stayStatus: string;
  canSubmit: boolean;
  eligibilityReason: string | null;
  reviewId: string | null;
  overallRating: number | null;
  title: string | null;
  reviewText: string | null;
  isAnonymous: boolean;
  reviewStatus: string | null;
  revisionNumber: number | null;
  editedAt: string | null;
  ownerResponse: TenantReview['response'];
}

export interface OwnerReview {
  id: string;
  propertyId: string;
  propertyName: string;
  displayName: string;
  verifiedTenant: boolean;
  overallRating: number;
  title: string | null;
  reviewText: string | null;
  reviewStatus: string;
  createdAt: string;
  editedAt: string | null;
  revisionNumber: number;
  helpfulCount: number;
  openReportCount: number;
  categoryRatings: Partial<Record<ReviewCategoryCode, number>>;
  media: ReviewMedia[];
  response: {
    id: string;
    text: string;
    status: string;
    createdAt: string;
    updatedAt: string;
    edited: boolean;
    reviewRevisionNumber: number;
    isCurrentReviewRevision: boolean;
  } | null;
  reported: boolean;
}

export interface OwnerReviewSummary extends ReviewSummary {
  awaitingResponse: number;
  openReports: number;
  monthlyTrend: Array<{ month: string; count: number; average: number }>;
  properties: Array<{ id: string; name: string; count: number; average: number | null }>;
}

export interface AdminReviewReport {
  id: string;
  reviewId: string | null;
  responseId: string | null;
  targetType: 'REVIEW' | 'RESPONSE';
  targetId: string;
  targetAvailable: boolean;
  propertyId: string | null;
  propertyName: string | null;
  overallRating: number | null;
  title: string | null;
  reviewText: string | null;
  reviewStatus: string | null;
  reasonCode: string;
  explanation: string | null;
  reporterName: string;
  status: string;
  createdAt: string;
  resolutionReason: string | null;
  responseText: string | null;
  responseStatus: string | null;
  responseRevisionNumber: number | null;
  responseIsCurrentReviewRevision: boolean | null;
  media: ReviewMedia[];
  verifiedStay: {
    linked: boolean;
    status: string | null;
    joiningDate: string | null;
    actualCheckoutDate: string | null;
  };
}

export interface AdminReviewCenterMetrics {
  totalActiveReviews: number;
  publishedReviews: number;
  writtenReviews: number;
  reviewsWithPhotos: number;
  positiveReviews: number;
  neutralReviews: number;
  negativeReviews: number;
  positivePercentage?: number | null;
  neutralPercentage?: number | null;
  negativePercentage?: number | null;
  averageRating: number | null;
  publishedRatingCount: number;
  reportedReviews: number;
  pendingReports: number;
  restrictedReviews: number;
  deletedReviews: number;
  ownerResponses: number;
  reviewsAwaitingResponse: number;
  propertiesWithReviews: number;
  propertiesWithoutReviews: number;
  ratingDistribution: Record<string, number>;
  categoryRatings: Partial<Record<ReviewCategoryCode, { average: number | null; count: number }>>;
}

export interface AdminReviewCenterSummary extends AdminReviewCenterMetrics {
  platformWide?: AdminReviewCenterMetrics;
  filtered?: AdminReviewCenterMetrics;
}

export interface AdminReviewCenterItem {
  id: string;
  propertyId: string;
  propertyCode: string;
  propertyName: string;
  propertyCategory: string | null;
  state: string | null;
  city: string | null;
  locality: string | null;
  ownerName: string | null;
  tenantName: string | null;
  isAnonymous: boolean;
  verifiedTenant: boolean;
  overallRating: number;
  title: string | null;
  reviewText: string | null;
  categoryCount: number;
  photoCount: number;
  helpfulCount: number;
  reportCount: number;
  pendingReportCount: number;
  hasResponse: boolean;
  responseStatus: string | null;
  status: string;
  revisionNumber: number;
  createdAt: string;
  updatedAt: string;
  editedAt: string | null;
}

export interface AdminReviewCenterDetail extends AdminReviewCenterItem {
  tenantReference: string;
  verifiedStayId: string;
  tenant: {
    id: string;
    name: string | null;
    publicName: string;
    anonymous: boolean;
    stayStatus: string | null;
    joiningDate: string | null;
    actualCheckoutDate: string | null;
  };
  property: {
    id: string;
    propertyCode: string;
    name: string;
    category: string | null;
    ownerName: string | null;
    state: string | null;
    city: string | null;
    locality: string | null;
  };
  categories: Partial<Record<ReviewCategoryCode, number>>;
  media: ReviewMedia[];
  response: {
    id: string;
    text: string;
    status: string;
    createdAt: string;
    updatedAt: string;
    reviewRevisionNumber: number;
    isCurrentReviewRevision: boolean;
  } | null;
  reports: Array<{
    id: string;
    targetType: string;
    targetId: string;
    reasonCode: string;
    explanation: string | null;
    status: string;
    createdAt: string;
    reporterName: string;
    resolutionReason: string | null;
    resolvedAt: string | null;
    resolvedBy: string | null;
  }>;
  reportsTruncated?: boolean;
  auditTruncated?: boolean;
  audit: Array<{
    id: number;
    eventType: string;
    actorName: string;
    previousValues: Record<string, unknown>;
    updatedValues: Record<string, unknown>;
    reason: string | null;
    createdAt: string;
  }>;
}

export interface AdminPropertyReviewAnalytics {
  propertyId: string;
  propertyCode: string;
  propertyName: string;
  propertyCategory: string | null;
  state: string | null;
  city: string | null;
  locality: string | null;
  ownerName: string | null;
  publishedCount: number;
  overallAverage: number | null;
  lastReviewAt: string | null;
  positiveCount: number;
  neutralCount: number;
  negativeCount: number;
  positivePercentage: number | null;
  neutralPercentage: number | null;
  negativePercentage: number | null;
  writtenCount: number;
  restrictedReviewCount: number;
  deletedReviewCount: number;
  ratingDistribution: Record<string, number>;
  pendingReports: number;
  responseRate: number | null;
  coverPhotoId: string | null;
  currentResponseCount: number;
  categoryAverages: Partial<Record<ReviewCategoryCode, { average: number; count: number }>>;
}

export interface AdminReviewFacilityAnalytics {
  categoryCode: ReviewCategoryCode;
  minimumPropertyRatings: number;
  summary: {
    average: number | null;
    count: number;
    distribution: Record<string, number>;
  };
  rankings: Array<{
    propertyId: string;
    propertyCode: string;
    propertyName: string;
    city: string | null;
    ratingCount: number;
    average: number;
    rank: number;
  }>;
  highestRatedProperties: Array<{
    propertyId: string;
    propertyCode: string;
    propertyName: string;
    city: string | null;
    ratingCount: number;
    average: number;
  }>;
  lowestRatedProperties: Array<{
    propertyId: string;
    propertyCode: string;
    propertyName: string;
    city: string | null;
    ratingCount: number;
    average: number;
  }>;
  rankingTotalCount: number;
  trend: Array<{ month: string; average: number; count: number }>;
  recentReviews: Array<{
    reviewId: string;
    propertyId: string;
    propertyName: string;
    propertyCode: string;
    categoryRating: number;
    overallRating: number;
    title: string | null;
    reviewText: string | null;
    createdAt: string;
  }>;
}

export interface AdminOwnerResponse {
  id: string;
  reviewId: string;
  ownerUserId: string;
  propertyCode: string;
  propertyName: string;
  ownerName: string | null;
  overallRating: number;
  reviewStatus: string;
  reviewDeleted: boolean;
  responseText: string;
  status: string;
  createdAt: string;
  updatedAt: string;
  reviewRevisionNumber: number;
  currentReviewRevision: number;
  isCurrentReviewRevision: boolean;
  reportCount: number;
}

export interface AdminReviewAuditEvent {
  id: number;
  reviewId: string | null;
  actorId?: string | null;
  targetType?: string | null;
  propertyId: string | null;
  propertyCode: string | null;
  propertyName: string | null;
  eventType: string;
  actorName: string;
  previousValues: Record<string, unknown>;
  updatedValues: Record<string, unknown>;
  reason: string | null;
  createdAt: string;
}

async function rpc<T>(name: string, args: Record<string, unknown> = {}): Promise<T> {
  const { data, error } = await supabase.rpc(name, args);
  if (error) throw new Error(error.message);
  return data as T;
}

export async function getReviewSummary(propertyId: string): Promise<ReviewSummary | null> {
  return rpc<ReviewSummary | null>('public_property_rating_summary_v1', { p_property_id: propertyId });
}

export async function listPublicReviews(input: {
  propertyId: string;
  rating?: number | null;
  categoryCode?: ReviewCategoryCode | null;
  categoryMinRating?: number | null;
  photosOnly?: boolean;
  search?: string;
  sort?: 'NEWEST' | 'OLDEST' | 'HIGHEST' | 'LOWEST' | 'MOST_HELPFUL';
  limit?: number;
  offset?: number;
}): Promise<ReviewPage<PublicReview>> {
  return rpc<ReviewPage<PublicReview>>('public_property_reviews_v1', {
    p_property_id: input.propertyId,
    p_rating: input.rating ?? null,
    p_category_code: input.categoryCode ?? null,
    p_category_min_rating: input.categoryMinRating ?? null,
    p_photos_only: input.photosOnly ?? false,
    p_search: input.search?.trim() || null,
    p_sort: input.sort ?? 'NEWEST',
    p_limit: input.limit ?? 10,
    p_offset: input.offset ?? 0,
  });
}

export async function getTenantReviewEligibility(propertyId?: string): Promise<{
  eligible: boolean;
  canSubmit?: boolean;
  items: ReviewEligibility[];
}> {
  return rpc<{ eligible: boolean; canSubmit?: boolean; items: ReviewEligibility[] }>(
    'tenant_review_eligibility_v1',
    { p_property_id: propertyId ?? null },
  );
}

export async function saveTenantReview(input: {
  reviewId?: string | null;
  requestKey: string;
  propertyId?: string | null;
  expectedRevision?: number | null;
  overallRating: number;
  title: string;
  reviewText: string;
  categoryRatings: Partial<Record<ReviewCategoryCode, number>>;
  isAnonymous: boolean;
}): Promise<{ id: string; revisionNumber: number; status: string }> {
  const result = await rpc<{ id: string; revisionNumber: number; status: string }>(
    input.reviewId ? 'tenant_review_update_v1' : 'tenant_review_create_v1', input.reviewId ? {
    p_review_id: input.reviewId,
    p_expected_revision: input.expectedRevision,
    p_overall_rating: input.overallRating,
    p_title: input.title,
    p_review_text: input.reviewText,
    p_category_ratings: input.categoryRatings,
    p_is_anonymous: input.isAnonymous,
    p_request_key: input.requestKey,
  } : {
    p_property_id: input.propertyId,
    p_overall_rating: input.overallRating,
    p_title: input.title,
    p_review_text: input.reviewText,
    p_category_ratings: input.categoryRatings,
    p_is_anonymous: input.isAnonymous,
    p_request_key: input.requestKey,
  });
  await queryClient.invalidateQueries({ queryKey: ['property'] });
  return result;
}

export async function deleteTenantReview(reviewId: string): Promise<void> {
  await rpc('tenant_review_delete_v1', { p_review_id: reviewId });
  await queryClient.invalidateQueries({ queryKey: ['property'] });
}

export async function listTenantReviews(limit = 20, offset = 0): Promise<ReviewPage<TenantReview>> {
  return rpc<ReviewPage<TenantReview>>('tenant_my_reviews_v1', { p_limit: limit, p_offset: offset });
}

export async function listAllTenantReviews(): Promise<TenantReview[]> {
  const pageSize = 50;
  const firstPage = await listTenantReviews(pageSize, 0);
  const items = [...firstPage.items];
  for (let offset = items.length; offset < firstPage.totalCount;) {
    const page = await listTenantReviews(pageSize, offset);
    if (page.items.length === 0) break;
    items.push(...page.items);
    offset += page.items.length;
  }
  return items;
}

export async function deleteTenantReviewMedia(mediaId: string): Promise<void> {
  await rpc('tenant_review_media_delete_v1', { p_media_id: mediaId });
}

export async function uploadTenantReviewMedia(
  reviewId: string,
  file: File,
  onProgress?: (progress: number) => void,
): Promise<void> {
  const { data: reservation, error: reserveError } = await supabase.functions.invoke<{
    mediaId: string;
    uploadUrl: string;
    requiredHeaders: Record<string, string>;
  }>('review-media-upload-url', {
    body: { reviewId, contentType: file.type, fileSizeBytes: file.size },
  });
  if (reserveError || !reservation) throw new Error(reserveError?.message || 'Image upload could not be reserved.');
  await new Promise<void>((resolve, reject) => {
    const request = new XMLHttpRequest();
    request.open('PUT', reservation.uploadUrl);
    Object.entries(reservation.requiredHeaders).forEach(([name, value]) => request.setRequestHeader(name, value));
    request.upload.onprogress = (event) => {
      if (event.lengthComputable) onProgress?.(Math.round((event.loaded / event.total) * 100));
    };
    request.onerror = () => reject(new Error('Image upload failed because the network connection was interrupted.'));
    request.onload = () => {
      if (request.status >= 200 && request.status < 300) resolve();
      else reject(new Error(`Image upload failed with status ${request.status}.`));
    };
    request.send(file);
  });
  const { error: confirmError } = await supabase.functions.invoke('review-media-confirm', {
    body: { mediaId: reservation.mediaId },
  });
  if (confirmError) throw new Error(confirmError.message);
}

export async function getReviewMediaUrl(mediaId: string): Promise<string> {
  const { data, error } = await supabase.functions.invoke<{ url: string }>('review-media-read-url', {
    body: { mediaId },
  });
  if (error || !data?.url) throw new Error(error?.message || 'Review image is unavailable.');
  return data.url;
}

export async function toggleReviewHelpful(reviewId: string): Promise<{ voted: boolean; helpfulCount: number }> {
  return rpc('tenant_review_helpful_toggle_v1', { p_review_id: reviewId });
}

export async function reportReview(input: {
  reviewId: string;
  responseId?: string | null;
  reasonCode: string;
  explanation?: string;
}): Promise<{ id: string; status: string }> {
  return rpc('property_review_report_v1', {
    p_review_id: input.reviewId,
    p_response_id: input.responseId ?? null,
    p_reason_code: input.reasonCode,
    p_explanation: input.explanation?.trim() || null,
  });
}

export async function getOwnerReviewSummary(propertyId?: string): Promise<OwnerReviewSummary> {
  return rpc('owner_review_summary_v1', { p_property_id: propertyId ?? null });
}

export async function listOwnerReviews(input: {
  propertyId?: string | null;
  rating?: number | null;
  hasResponse?: boolean | null;
  awaitingResponse?: boolean | null;
  search?: string;
  sort?: 'NEWEST' | 'OLDEST' | 'HIGHEST' | 'LOWEST' | 'MOST_HELPFUL';
  limit?: number;
  offset?: number;
}): Promise<ReviewPage<OwnerReview>> {
  return rpc<ReviewPage<OwnerReview>>('owner_reviews_list_v1', {
    p_property_id: input.propertyId ?? null,
    p_rating: input.rating ?? null,
    p_category_code: null,
    p_category_min_rating: null,
    p_from_date: null,
    p_to_date: null,
    p_has_photos: null,
    p_has_response: input.hasResponse ?? null,
    p_awaiting_response: input.awaitingResponse ?? null,
    p_search: input.search?.trim() || null,
    p_sort: input.sort ?? 'NEWEST',
    p_limit: input.limit ?? 20,
    p_offset: input.offset ?? 0,
  });
}

export async function saveOwnerResponse(reviewId: string, responseText: string) {
  return rpc('owner_review_response_save_v1', { p_review_id: reviewId, p_response_text: responseText });
}

export async function deleteOwnerResponse(reviewId: string) {
  return rpc('owner_review_response_delete_v1', { p_review_id: reviewId });
}

export async function getAdminReviewSummary() {
  return rpc<Record<string, number | null>>('admin_review_summary_v1');
}

export async function getAdminReviewCenterSummary(): Promise<AdminReviewCenterSummary> {
  return getAdminReviewCenterAnalytics({});
}

export async function getAdminReviewCenterAnalytics(
  filters: Record<string, string | number | null>,
): Promise<AdminReviewCenterSummary> {
  return rpc<AdminReviewCenterSummary>('admin_review_center_summary_v2', { p_filters: filters });
}

export async function listAdminReviewCenter(input: {
  status?: 'ALL' | 'PUBLISHED' | 'RESTRICTED' | 'DELETED';
  search?: string;
  propertyId?: string;
  ownerId?: string;
  state?: string;
  city?: string;
  locality?: string;
  category?: string;
  rating?: number | null;
  fromDate?: string;
  toDate?: string;
  anonymous?: boolean | null;
  hasPhotos?: boolean | null;
  hasWritten?: boolean | null;
  hasResponse?: boolean | null;
  reported?: boolean | null;
  sort?: 'NEWEST' | 'OLDEST' | 'HIGHEST' | 'LOWEST';
  limit?: number;
  offset?: number;
}): Promise<ReviewPage<AdminReviewCenterItem>> {
  return rpc<ReviewPage<AdminReviewCenterItem>>('admin_review_center_list_v1', {
    p_status: input.status ?? 'ALL',
    p_search: input.search?.trim() || null,
    p_property_id: input.propertyId || null,
    p_owner_id: input.ownerId || null,
    p_state: input.state?.trim() || null,
    p_city: input.city?.trim() || null,
    p_locality: input.locality?.trim() || null,
    p_category: input.category || null,
    p_rating: input.rating ?? null,
    p_from_date: input.fromDate || null,
    p_to_date: input.toDate || null,
    p_anonymous: input.anonymous ?? null,
    p_has_photos: input.hasPhotos ?? null,
    p_has_written: input.hasWritten ?? null,
    p_has_response: input.hasResponse ?? null,
    p_reported: input.reported ?? null,
    p_sort: input.sort ?? 'NEWEST',
    p_limit: input.limit ?? 25,
    p_offset: input.offset ?? 0,
  });
}

export async function getAdminReviewCenterDetail(reviewId: string): Promise<AdminReviewCenterDetail> {
  return rpc<AdminReviewCenterDetail>('admin_review_center_detail_v1', { p_review_id: reviewId });
}

export async function listAdminPropertyReviewAnalytics(input: {
  search?: string;
  filters?: Record<string, string | number | null>;
  limit?: number;
  offset?: number;
}): Promise<ReviewPage<AdminPropertyReviewAnalytics>> {
  return rpc<ReviewPage<AdminPropertyReviewAnalytics>>('admin_review_property_analytics_v2', {
    p_filters: input.filters ?? {},
    p_search: input.search?.trim() || null,
    p_limit: input.limit ?? 25,
    p_offset: input.offset ?? 0,
  });
}

export async function getAdminReviewFacilityAnalytics(input: {
  categoryCode: ReviewCategoryCode;
  filters?: Record<string, string | number | null>;
  minimumPropertyRatings?: number;
  limit?: number;
  offset?: number;
}): Promise<AdminReviewFacilityAnalytics> {
  return rpc<AdminReviewFacilityAnalytics>('admin_review_facility_analytics_v1', {
    p_category_code: input.categoryCode,
    p_filters: input.filters ?? {},
    p_minimum_property_ratings: input.minimumPropertyRatings ?? 5,
    p_limit: input.limit ?? 25,
    p_offset: input.offset ?? 0,
  });
}

export async function listAdminReviewResponses(input: {
  status?: 'ALL' | 'PUBLISHED' | 'RESTRICTED' | 'DELETED';
  search?: string;
  limit?: number;
  offset?: number;
}): Promise<ReviewPage<AdminOwnerResponse>> {
  return rpc<ReviewPage<AdminOwnerResponse>>('admin_review_responses_list_v1', {
    p_status: input.status ?? 'ALL',
    p_search: input.search?.trim() || null,
    p_limit: input.limit ?? 25,
    p_offset: input.offset ?? 0,
  });
}

export async function listAdminReviewAudit(input: {
  actorId?: string;
  action?: string;
  targetType?: string;
  propertyId?: string;
  fromDate?: string;
  toDate?: string;
  reviewId?: string;
  search?: string;
  limit?: number;
  offset?: number;
}): Promise<ReviewPage<AdminReviewAuditEvent>> {
  return rpc<ReviewPage<AdminReviewAuditEvent>>('admin_review_audit_list_v2', {
    p_actor_id: input.actorId || null,
    p_action: input.action || null,
    p_target_type: input.targetType || null,
    p_property_id: input.propertyId || null,
    p_from_date: input.fromDate || null,
    p_to_date: input.toDate || null,
    p_review_id: input.reviewId || null,
    p_search: input.search?.trim() || null,
    p_limit: input.limit ?? 50,
    p_offset: input.offset ?? 0,
  });
}

export async function deleteAdminReview(input: {
  reviewId: string;
  expectedRevision: number;
  reasonCode: string;
  explanation: string;
  confirm: boolean;
}): Promise<void> {
  await rpc('admin_review_delete_v1', {
    p_review_id: input.reviewId,
    p_expected_revision: input.expectedRevision,
    p_reason_code: input.reasonCode,
    p_explanation: input.explanation.trim(),
    p_confirm: input.confirm,
  });
  await queryClient.invalidateQueries({ queryKey: ['property'] });
}

export async function deleteAdminReviewResponse(input: {
  responseId: string;
  expectedUpdatedAt: string;
  reasonCode: string;
  explanation: string;
  confirm: boolean;
}): Promise<void> {
  await rpc('admin_review_response_delete_v1', {
    p_response_id: input.responseId,
    p_expected_updated_at: input.expectedUpdatedAt,
    p_reason_code: input.reasonCode,
    p_explanation: input.explanation.trim(),
    p_confirm: input.confirm,
  });
  await queryClient.invalidateQueries({ queryKey: ['property'] });
}

export async function listAdminReviewReports(input: {
  status?: 'OPEN' | 'DISMISSED' | 'ACTIONED' | 'ALL';
  search?: string;
  limit?: number;
  offset?: number;
}): Promise<ReviewPage<AdminReviewReport>> {
  return rpc<ReviewPage<AdminReviewReport>>('admin_review_reports_list_v1', {
    p_status: input.status ?? 'OPEN',
    p_search: input.search?.trim() || null,
    p_limit: input.limit ?? 25,
    p_offset: input.offset ?? 0,
  });
}

export async function moderateReviewContent(input: {
  targetType: 'REVIEW' | 'RESPONSE' | 'MEDIA';
  targetId: string;
  action: 'RESTRICT' | 'RESTORE';
  reason: string;
}) {
  const result = await rpc('admin_review_moderate_v1', {
    p_target_type: input.targetType,
    p_target_id: input.targetId,
    p_action: input.action,
    p_reason: input.reason,
  });
  await queryClient.invalidateQueries({ queryKey: ['property'] });
  return result;
}

export async function resolveReviewReport(reportId: string, resolution: 'DISMISSED' | 'ACTIONED', reason: string) {
  return rpc('admin_review_report_resolve_v1', {
    p_report_id: reportId,
    p_resolution: resolution,
    p_reason: reason,
  });
}
