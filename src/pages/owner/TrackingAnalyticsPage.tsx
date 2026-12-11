import React, { useEffect, useState } from 'react';
import { ChevronLeft } from 'lucide-react';
import { useNavigate, useSearchParams } from 'react-router-dom';
import { usePGFinder } from '../../context/PGFinderContext';
import { OwnerTrackingPage } from './OwnerTrackingPage';
import { OwnerReportsPage } from './OwnerReportsPage';
import { SplitBlurText } from '../../components/ui/AnimationAndSkeleton';

export const TrackingAnalyticsPage: React.FC = () => {
  const navigate = useNavigate();
  const [searchParams, setSearchParams] = useSearchParams();
  const { ownerSelectedPropertyId, setOwnerSelectedPropertyId, properties, currentUser } = usePGFinder();
  const initialTab = searchParams.get('tab') === 'reports' ? 'reports' : 'tracking';
  const [tab, setTab] = useState<'tracking' | 'reports'>(initialTab);

  useEffect(() => {
    const pid = searchParams.get('propertyId');
    if (pid) setOwnerSelectedPropertyId(pid);
    setTab(searchParams.get('tab') === 'reports' ? 'reports' : 'tracking');
  }, [searchParams, setOwnerSelectedPropertyId]);

  const ownerProps = properties.filter(
    (property) =>
      property.ownerId === (currentUser?.id || 'usr-owner-1') &&
      !property.archived
  );

  const switchTab = (next: 'tracking' | 'reports') => {
    setTab(next);
    setSearchParams({
      tab: next,
      ...(ownerSelectedPropertyId !== 'ALL'
        ? { propertyId: ownerSelectedPropertyId }
        : {}),
    });
  };

  return (
    <div className="space-y-4">
      <div className="flex flex-col gap-3 sm:flex-row sm:items-start sm:justify-between">
        <div className="flex items-start gap-2">
          <button
            type="button"
            onClick={() => navigate(-1)}
            aria-label="Back"
            className="flex h-10 w-10 shrink-0 items-center justify-center rounded-lg border border-[#E2E8F0] dark:border-[#374151]"
          >
            <ChevronLeft className="h-5 w-5" />
          </button>
          <div>
            <SplitBlurText
              text="Tracking & Analytics"
              as="h1"
              className="text-xl font-bold font-display"
            />
            <p className="mt-0.5 text-xs text-[#64748B] dark:text-[#9CA3AF]">
              Monitor operations and analyze financial, occupancy and tenant performance.
            </p>
          </div>
        </div>

        <select
          value={ownerSelectedPropertyId}
          onChange={(event) => setOwnerSelectedPropertyId(event.target.value)}
          aria-label="Filter by property"
          className="h-10 self-start rounded-xl border border-[#E2E8F0] bg-white px-3 text-xs font-medium dark:border-[#374151] dark:bg-[#111827]"
        >
          <option value="ALL">All Properties ({ownerProps.length})</option>
          {ownerProps.map((property) => (
            <option key={property.id} value={property.id}>
              {property.name}
            </option>
          ))}
        </select>
      </div>

      <div className="flex max-w-full overflow-x-auto rounded-xl border border-[#E2E8F0] bg-white p-1 dark:border-[#374151] dark:bg-[#111827]">
        {[
          { id: 'tracking' as const, label: 'Tracking Center' },
          { id: 'reports' as const, label: 'Reports & Analytics' },
        ].map((item) => (
          <button
            key={item.id}
            type="button"
            onClick={() => switchTab(item.id)}
            className={`min-h-10 shrink-0 rounded-lg px-4 text-xs font-semibold ${
              tab === item.id
                ? 'bg-[#047857] text-white dark:bg-[#34D399] dark:text-[#0B1220]'
                : 'text-[#64748B] dark:text-[#9CA3AF]'
            }`}
          >
            {item.label}
          </button>
        ))}
      </div>

      {tab === 'tracking' ? <OwnerTrackingPage /> : <OwnerReportsPage />}
    </div>
  );
};
