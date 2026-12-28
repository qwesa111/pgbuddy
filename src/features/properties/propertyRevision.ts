export type PropertyRevisionStatus =
  | 'DRAFT'
  | 'PENDING_APPROVAL'
  | 'UNDER_REVIEW'
  | 'CORRECTIONS_REQUIRED'
  | 'APPROVED'
  | 'REJECTED';

export function isRevisionReviewable(
  revisionStatus: PropertyRevisionStatus,
  pendingRevisionId: string | null,
  revisionId: string,
): boolean {
  return pendingRevisionId === revisionId
    && ['PENDING_APPROVAL', 'UNDER_REVIEW', 'CORRECTIONS_REQUIRED'].includes(revisionStatus);
}

export function revisionRequestLabel(requestType: 'NEW_PROPERTY' | 'PROPERTY_UPDATE'): string {
  return requestType === 'PROPERTY_UPDATE'
    ? 'Existing Property Update'
    : 'New Property Registration';
}
