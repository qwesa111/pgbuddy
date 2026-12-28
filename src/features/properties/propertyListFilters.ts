import type { PropertyApprovalStatus, PropertyRecord } from './propertyApi';

export type OwnerPropertyListEntry = Pick<PropertyRecord, 'propertyName' | 'approvalStatus'> & {
  location: Pick<NonNullable<PropertyRecord['location']>, 'city' | 'locality'> | null;
};

export type PropertyStatusFilter =
  | 'ALL'
  | 'APPROVED'
  | 'PENDING'
  | 'DRAFT'
  | 'CORRECTIONS_REQUIRED'
  | 'REJECTED';

export const OWNER_PROPERTY_SUMMARY_PAGE_SIZE = 50;

export function getOwnerPropertySummaryPageRequests(totalCount: number): Array<{ limit: number; offset: number }> {
  if (!Number.isSafeInteger(totalCount) || totalCount <= 0) return [];
  return Array.from(
    { length: Math.ceil(totalCount / OWNER_PROPERTY_SUMMARY_PAGE_SIZE) },
    (_, page) => ({ limit: OWNER_PROPERTY_SUMMARY_PAGE_SIZE, offset: page * OWNER_PROPERTY_SUMMARY_PAGE_SIZE }),
  );
}

export function matchesPropertyStatus(
  status: PropertyApprovalStatus,
  filter: PropertyStatusFilter,
): boolean {
  if (filter === 'ALL') return true;
  if (filter === 'PENDING') {
    return ['PENDING_APPROVAL', 'UNDER_REVIEW', 'RESUBMITTED'].includes(status);
  }
  return status === filter;
}

export function filterOwnerProperties<T extends OwnerPropertyListEntry>(
  properties: T[],
  search: string,
  statusFilter: PropertyStatusFilter,
): T[] {
  const term = search.trim().toLocaleLowerCase();
  return properties.filter((property) => {
    if (!matchesPropertyStatus(property.approvalStatus, statusFilter)) return false;
    if (!term) return true;
    return [
      property.propertyName,
      property.location?.city,
      property.location?.locality,
    ].some((value) => value?.toLocaleLowerCase().includes(term));
  });
}

export function countOwnerPropertiesByStatus(
  properties: OwnerPropertyListEntry[],
  statusFilter: PropertyStatusFilter,
): number {
  return properties.filter((property) => matchesPropertyStatus(property.approvalStatus, statusFilter)).length;
}
