import { useEffect, useState } from 'react';
import { listOwnerPropertySummaries, type PropertyRecord } from '../../features/properties/propertyApi';
import { inventorySummary } from '../../features/properties/inventoryApi';
import { getOwnerReviewSummary } from '../../features/reviews/reviewApi';
import { onboardingRead, type Page, type OnboardingRow, type OnboardingDetail } from '../../features/onboarding/onboardingApi';
import { queryClient } from '../../lib/queryClient';

type SummaryMetric = 'properties' | 'rooms' | 'beds' | 'activeStays' | 'rating' | 'reviews';
type Totals = {
  properties: number | null;
  rooms: number | null;
  beds: number | null;
  activeStays: number | null;
  rating: number | null;
  reviews: number | null;
  errors: Partial<Record<SummaryMetric, string>>;
};

const metricErrors: Record<SummaryMetric, string> = {
  properties: 'Unable to load property count.',
  rooms: 'Unable to load room count.',
  beds: 'Unable to load bed count.',
  activeStays: 'Unable to load active stay count.',
  rating: 'Unable to load overall PG rating.',
  reviews: 'Unable to load review count.',
};

const empty = (): Totals => ({
  properties: null,
  rooms: null,
  beds: null,
  activeStays: null,
  rating: null,
  reviews: null,
  errors: {},
});

function logFailure(operation: string, error: unknown) {
  if (import.meta.env.DEV) console.error(`[owner-profile-summary] ${operation} failed`, error);
}

function markFailure(totals: Totals, metric: SummaryMetric) {
  totals.errors[metric] = metricErrors[metric];
}

async function boundedMap<T, R>(items: T[], task: (item: T) => Promise<R>): Promise<R[]> {
  let next = 0;
  const results: R[] = new Array(items.length);
  await Promise.all(Array.from({ length: Math.min(4, items.length) }, async () => {
    while (next < items.length) {
      const index = next++;
      results[index] = await task(items[index]);
    }
  }));
  return results;
}

export function useOwnerProfileSummary(ownerId?: string) {
  const [version, setVersion] = useState(0);
  const [state, setState] = useState<{ ownerId?: string; loading: boolean; totals: Totals }>({
    loading: true,
    totals: empty(),
  });

  useEffect(() => {
    let timer: ReturnType<typeof setTimeout>;
    const refresh = () => {
      clearTimeout(timer);
      timer = setTimeout(() => setVersion((value) => value + 1), 100);
    };
    const unsubscribe = queryClient.getQueryCache().subscribe((event) => {
      if (event.type === 'updated' && event.action.type === 'invalidate' && ['property', 'onboarding'].includes(String(event.query.queryKey[0]))) {
        refresh();
      }
    });
    window.addEventListener('tenant-allocation-updated', refresh);
    window.addEventListener('focus', refresh);
    return () => {
      clearTimeout(timer);
      unsubscribe();
      window.removeEventListener('tenant-allocation-updated', refresh);
      window.removeEventListener('focus', refresh);
    };
  }, []);

  useEffect(() => {
    let active = true;
    setState({ ownerId, loading: true, totals: empty() });
    if (!ownerId) {
      const totals = empty();
      (Object.keys(metricErrors) as SummaryMetric[]).forEach((metric) => markFailure(totals, metric));
      setState({ ownerId, loading: false, totals });
      return;
    }

    const totals = empty();
    void (async () => {

      const loadProperties = async () => {
        const properties = new Map<string, PropertyRecord>();
        try {
          for (let offset = 0; ; offset += 50) {
            const page = await listOwnerPropertySummaries({ limit: 50, offset, status: 'ALL' });
            if (!active) return;
            page.items.forEach((property) => properties.set(property.id, property));
            if (offset + page.items.length >= page.totalCount) break;
            if (!page.items.length) throw new Error('The property list changed while loading.');
          }
        } catch (error) {
          logFailure('owner property listing', error);
          markFailure(totals, 'properties');
          markFailure(totals, 'rooms');
          markFailure(totals, 'beds');
          markFailure(totals, 'rating');
          markFailure(totals, 'reviews');
          return;
        }

        const records = [...properties.values()];
        totals.properties = records.length;
        await Promise.all([loadInventory(records), loadReviews(records)]);
      };

      const loadInventory = async (properties: PropertyRecord[]) => {
        try {
          const summaries = await boundedMap(properties, (property) => inventorySummary(property.id));
          const validRooms = summaries.every((item) => Number.isFinite(item.totalRooms) && item.totalRooms >= 0);
          const validBeds = summaries.every((item) => Number.isFinite(item.totalBeds) && item.totalBeds >= 0);

          if (validRooms) totals.rooms = summaries.reduce((sum, item) => sum + item.totalRooms, 0);
          else {
            logFailure('room totals from inventory summaries', new Error('Inventory response did not contain valid room totals.'));
            markFailure(totals, 'rooms');
          }

          if (validBeds) totals.beds = summaries.reduce((sum, item) => sum + item.totalBeds, 0);
          else {
            logFailure('bed totals from inventory summaries', new Error('Inventory response did not contain valid bed totals.'));
            markFailure(totals, 'beds');
          }
        } catch (error) {
          logFailure('inventory summaries', error);
          markFailure(totals, 'rooms');
          markFailure(totals, 'beds');
        }
      };

      const loadReviews = async (properties: PropertyRecord[]) => {
        try {
          const summaries = await boundedMap(
            properties.filter((property) => property.approvalStatus === 'APPROVED'),
            (property) => getOwnerReviewSummary(property.id),
          );
          const validCounts = summaries.every((item) => Number.isFinite(item.totalRatings) && item.totalRatings >= 0);
          if (!validCounts) {
            logFailure('review counts', new Error('Review response did not contain valid counts.'));
            markFailure(totals, 'reviews');
            markFailure(totals, 'rating');
            return;
          }

          totals.reviews = summaries.reduce((sum, item) => sum + item.totalRatings, 0);
          const validAverages = summaries.every((item) =>
            item.totalRatings === 0 || (typeof item.overallAverage === 'number' && Number.isFinite(item.overallAverage)),
          );
          if (!validAverages) {
            logFailure('overall PG rating', new Error('Review response did not contain valid averages.'));
            markFailure(totals, 'rating');
            return;
          }

          totals.rating = totals.reviews
            ? summaries.reduce((sum, item) => sum + (item.overallAverage ?? 0) * item.totalRatings, 0) / totals.reviews
            : null;
        } catch (error) {
          logFailure('owner review summaries', error);
          markFailure(totals, 'reviews');
          markFailure(totals, 'rating');
        }
      };

      const loadActiveStays = async () => {
        try {
          const activeRows = new Map<string, OnboardingRow>();
          for (let offset = 0; ; offset += 50) {
            const page = await onboardingRead<Page<OnboardingRow>>('tenant_onboarding_list_v1', {
              p_mode: 'STAYS',
              p_filters: { status: 'ACTIVE' },
              p_limit: 50,
              p_offset: offset,
            });
            if (!active) return;
            page.items
              .filter((row) => row.stayStatus === 'ACTIVE')
              .forEach((row) => activeRows.set(row.id, row));
            if (offset + page.items.length >= page.total) break;
            if (!page.items.length) throw new Error('The active stay list changed while loading.');
          }

          // The authorized RPC scopes rows to the signed-in owner. Count stable stay IDs,
          // not user IDs: claiming an account updates the existing stay record in place.
          const details = await boundedMap(
            [...activeRows.keys()],
            (id) => onboardingRead<OnboardingDetail>('tenant_onboarding_detail_v1', { p_id: id }),
          );
          const activeStayIds = new Set(
            details.flatMap((detail) => detail.stay?.status === 'ACTIVE' ? [detail.stay.id] : []),
          );
          totals.activeStays = activeStayIds.size;
        } catch (error) {
          logFailure('active stay count', error);
          markFailure(totals, 'activeStays');
        }
      };

      await Promise.all([loadProperties(), loadActiveStays()]);
      if (active) setState({ ownerId, loading: false, totals });
    })().catch((error: unknown) => {
      if (!active) return;
      logFailure('summary aggregation', error);
      (Object.keys(metricErrors) as SummaryMetric[]).forEach((metric) => {
        if (metric === 'rating' && totals.reviews === 0) return;
        if (totals[metric] === null && !totals.errors[metric]) markFailure(totals, metric);
      });
      setState({ ownerId, loading: false, totals });
    });

    return () => { active = false; };
  }, [ownerId, version]);

  return {
    ...(state.ownerId === ownerId ? state : { loading: true, totals: empty() }),
    refresh: () => setVersion((value) => value + 1),
  };
}
