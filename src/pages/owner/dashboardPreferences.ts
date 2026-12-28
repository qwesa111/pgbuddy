import { getOwnerServiceRegistry } from '../../data/serviceRegistry';

export const operationalDefaults = ['my-properties', 'floors-beds', 'all-tenants', 'tenant-onboarding', 'rent-collection', 'business-expenses', 'food-mess', 'complaints', 'add-pg'];
export const setupDefaults = ['add-pg', 'my-properties', 'subscription-plans', 'startup-events', 'refer-grow', 'owner-help-support'];
const removedQuickLinkIds = new Set([
  'qr-onboarding',
  'rooms-beds',
  'tracking-analytics',
  'location-requests',
  'floors-vacancies',
]);
export const preferenceKey = (ownerId: string) => `pgbuddy:owner-dashboard:quick-links:v1:${ownerId}`;
export function validateSelection(value: unknown): string[] {
  const valid = new Set(getOwnerServiceRegistry({}).filter((feature) => feature.to).map((feature) => feature.id));
  return Array.isArray(value) ? [...new Set(value.filter((id): id is string => typeof id === 'string' && valid.has(id) && !removedQuickLinkIds.has(id)))].slice(0, 12) : [];
}
export function readSelection(ownerId: string, operational: boolean): string[] {
  const defaults = operational ? operationalDefaults : setupDefaults;
  if (!ownerId) return defaults;
  try {
    const stored = JSON.parse(localStorage.getItem(preferenceKey(ownerId)) || 'null');
    if (stored?.version !== 1 || !Array.isArray(stored.selectedFeatureIds)) return defaults;
    const selected = validateSelection(stored.selectedFeatureIds);
    if (stored.selectedFeatureIds.length && !selected.length) return defaults;
    return [...validateSelection(stored.displayOrder).filter((id) => selected.includes(id)), ...selected.filter((id) => !validateSelection(stored.displayOrder).includes(id))];
  } catch { return defaults; }
}
export function saveSelection(ownerId: string, ids: string[]) {
  if (!ownerId) throw new Error('Sign in before saving dashboard preferences.');
  const selected = validateSelection(ids);
  localStorage.setItem(preferenceKey(ownerId), JSON.stringify({ version: 1, selectedFeatureIds: selected, displayOrder: selected }));
  window.dispatchEvent(new Event('owner-dashboard-preferences'));
}
