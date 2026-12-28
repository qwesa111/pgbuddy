import React, { useEffect, useState } from 'react';
import { ChevronDown, ChevronLeft, RefreshCw } from 'lucide-react';
import { useNavigate, useSearchParams } from 'react-router-dom';
import { listOwnerPropertySummaries, type PropertyRecord } from '../../features/properties/propertyApi';
import { OwnerTrackingPage } from './OwnerTrackingPage';
import { OwnerReportsPage } from './OwnerReportsPage';
import { Skeleton, SplitBlurText } from '../../components/ui/AnimationAndSkeleton';
import { HomeSection } from '../tenant/tenantHomeMotion';

export const TrackingAnalyticsPage: React.FC = () => {
  const navigate = useNavigate();
  const [searchParams, setSearchParams] = useSearchParams();
  const initialTab = searchParams.get('tab') === 'reports' ? 'reports' : 'tracking';
  const [tab, setTab] = useState<'tracking' | 'reports'>(initialTab);
  const [propertyId, setPropertyId] = useState(searchParams.get('propertyId') || 'ALL');
  const [properties, setProperties] = useState<PropertyRecord[]>([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState('');
  const [retry, setRetry] = useState(0);

  useEffect(() => {
    setTab(searchParams.get('tab') === 'reports' ? 'reports' : 'tracking');
    const pid = searchParams.get('propertyId');
    if (pid) setPropertyId(pid);
  }, [searchParams]);

  useEffect(() => {
    let active = true;
    setLoading(true);
    setError('');
    void (async () => {
      try {
        const rows: PropertyRecord[] = [];
        let offset = 0;
        let total = 0;
        do {
          const page = await listOwnerPropertySummaries({ limit: 50, offset, status: 'ALL' });
          rows.push(...page.items);
          total = page.totalCount;
          offset += page.items.length;
          if (!page.items.length) break;
        } while (offset < total);
        if (!active) return;
        setProperties(rows);
        if (propertyId !== 'ALL' && !rows.some((property) => property.id === propertyId)) {
          setPropertyId('ALL');
          setSearchParams({ tab });
        }
      } catch (reason) {
        if (active) setError(reason instanceof Error ? reason.message : 'Properties could not be loaded.');
      } finally {
        if (active) setLoading(false);
      }
    })();
    return () => { active = false; };
  }, [retry]);

  const switchTab = (next: 'tracking' | 'reports') => {
    setTab(next);
    setSearchParams({
      tab: next,
      ...(next === 'tracking' && searchParams.get('tracking') ? { tracking: searchParams.get('tracking')! } : {}),
      ...(propertyId !== 'ALL' ? { propertyId } : {}),
    });
  };

  return (
    <div className="space-y-4 pb-24">
      <HomeSection className="od-quick-reveal">
        <header className="overflow-hidden rounded-b-3xl bg-[#047857] px-4 pb-4 pt-4 text-white shadow-sm">
          <div className="flex items-start gap-3">
            <button type="button" onClick={() => navigate(-1)} aria-label="Back" className="flex h-10 w-10 shrink-0 items-center justify-center rounded-xl bg-white/10">
              <ChevronLeft className="h-5 w-5" />
            </button>
            <div className="min-w-0 flex-1">
              <SplitBlurText text={tab === 'tracking' ? 'Tracking Center' : 'Reports & Analytics'} as="h1" className="text-xl font-black" />
              <p className="mt-1 text-xs text-emerald-100">
                {tab === 'tracking'
                  ? 'Monitor your PG operations and pending activities.'
                  : 'Understand your PG performance.'}
              </p>
            </div>
          </div>
        </header>
      </HomeSection>

      <div className="space-y-4 px-3 sm:px-4">
        <div className="grid grid-cols-2 rounded-xl border border-slate-200 bg-white p-1 shadow-sm dark:border-slate-700 dark:bg-[#111827]">
          {([
            { id: 'tracking' as const, label: 'Tracking Center' },
            { id: 'reports' as const, label: 'Reports & Analytics' },
          ]).map((item) => (
            <button type="button" key={item.id} onClick={() => switchTab(item.id)}
              className={`min-h-10 rounded-lg px-3 text-xs font-semibold ${tab === item.id ? 'bg-[#047857] text-white' : 'text-slate-500 dark:text-slate-300'}`}>
              {item.label}
            </button>
          ))}
        </div>

        {tab === 'tracking' ? (
          <>
            {loading ? <Skeleton className="h-11 w-full" /> : (
              <label className="block text-xs font-semibold text-slate-500">
                Property
                <div className="relative mt-1">
                  <select
                    value={propertyId}
                    onChange={(event) => {
                      setPropertyId(event.target.value);
                      setSearchParams({
                        tab: 'tracking',
                        ...(searchParams.get('tracking') ? { tracking: searchParams.get('tracking')! } : {}),
                        ...(event.target.value !== 'ALL' ? { propertyId: event.target.value } : {}),
                      });
                    }}
                    className="h-11 w-full appearance-none rounded-xl border border-slate-200 bg-white px-3 pr-9 text-sm font-semibold text-slate-900 shadow-sm dark:border-slate-700 dark:bg-[#111827] dark:text-white"
                  >
                    <option value="ALL">All Properties ({properties.length})</option>
                    {properties.map((property) => (
                      <option key={property.id} value={property.id}>
                        {property.propertyName || 'Unnamed Property'} · {property.propertyCode}
                      </option>
                    ))}
                  </select>
                  <ChevronDown className="pointer-events-none absolute right-3 top-1/2 h-4 w-4 -translate-y-1/2 text-slate-500" />
                </div>
              </label>
            )}
            {error && (
              <div role="alert" className="flex items-center justify-between rounded-xl border border-red-200 bg-red-50 p-3 text-sm text-red-700 dark:border-red-900 dark:bg-red-950/30 dark:text-red-300">
                <span>{error}</span>
                <button type="button" onClick={() => setRetry((value) => value + 1)} className="ml-3 inline-flex items-center font-bold underline"><RefreshCw className="mr-1 h-3.5 w-3.5" />Retry</button>
              </div>
            )}
            {!loading && <OwnerTrackingPage properties={properties} propertyId={propertyId} />}
          </>
        ) : (
          <OwnerReportsPage />
        )}
      </div>
    </div>
  );
};
