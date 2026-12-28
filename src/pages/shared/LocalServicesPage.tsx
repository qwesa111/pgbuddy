import { useSearchParams } from 'react-router-dom';
import React, { useEffect, useState } from 'react';
import { MapPin, Phone } from 'lucide-react';
import { usePGFinder } from '../../context/PGFinderContext';
import { INDIAN_CITIES } from '../../data/demoData';
import { useLocation } from '../../context/LocationContext';
import { listLocalServices, nearbyLocalServices, LocalServiceRecord, NearbyLocalServiceResult } from '../../features/location/locationApi';

const LOCAL_CATEGORIES = [
  'ALL',
  'Restaurants',
  'Tiffin Centers',
  'Grocery Stores',
  'Laundry',
  'Gyms',
  'Transportation',
  'Stationery',
  'Mobile Repair',
  'Essential Services',
];

export const LocalServicesPage: React.FC = () => {
  const { selectedCity, setSelectedCity } = usePGFinder();
  const location = useLocation();
  const [params] = useSearchParams();
  const [category, setCategory] = useState(params.get('category') || 'ALL');
  const [locality, setLocality] = useState('');
  const [nearbyMode, setNearbyMode] = useState(false);
  const [nearbyItems, setNearbyItems] = useState<NearbyLocalServiceResult[]>([]);
  const [nearbyLoading, setNearbyLoading] = useState(false);
  const [nearbyError, setNearbyError] = useState('');
  const [manualItems, setManualItems] = useState<LocalServiceRecord[]>([]);
  const [manualLoading, setManualLoading] = useState(true);
  const [manualError, setManualError] = useState('');
  const [retry, setRetry] = useState(0);
  const [total, setTotal] = useState(0);

  useEffect(() => {
    const manual = () => setNearbyMode(false);
    window.addEventListener('pgbuddy-search-manual', manual);
    return () => window.removeEventListener('pgbuddy-search-manual', manual);
  }, []);

  useEffect(() => {
    if (!nearbyMode || !location.location) return;
    let active = true;
    setNearbyLoading(true);
    setNearbyError('');
    void nearbyLocalServices({
      latitude: location.location.latitude,
      longitude: location.location.longitude,
      radiusMetres: 5000,
      category: category === 'ALL' ? undefined : category,
      limit: 24,
      offset: 0,
    }).then((result) => {
      if (active) { setNearbyItems(result.items); setTotal(result.totalCount); }
    }).catch((reason: unknown) => {
      if (active) setNearbyError(reason instanceof Error ? reason.message : 'Nearby local services could not be loaded.');
    }).finally(() => {
      if (active) setNearbyLoading(false);
    });
    return () => { active = false; };
  }, [nearbyMode, location.location, category, retry]);

  useEffect(() => {
    if (nearbyMode) return;
    let active = true;
    setManualLoading(true);
    setManualError('');
    void listLocalServices({
      city: selectedCity,
      locality,
      category: category === 'ALL' ? undefined : category,
      limit: 24,
    }).then((result) => {
      if (active) { setManualItems(result.items); setTotal(result.totalCount); }
    }).catch((reason: unknown) => {
      if (active) setManualError(reason instanceof Error ? reason.message : 'Local services could not be loaded.');
    }).finally(() => {
      if (active) setManualLoading(false);
    });
    return () => { active = false; };
  }, [nearbyMode, selectedCity, locality, category, retry]);

  const enableNearby = () => {
    if (location.location) {
      setNearbyMode(true);
      return;
    }
    location.onLocationRequiredEnabled.current = () => setNearbyMode(true);
    location.openLocationRequired();
  };

  return (
    <div className="space-y-5">
      <div>
        <h1 className="text-xl font-bold font-display">PG Finder Local</h1>
        <p className="text-xs text-[#64748B] dark:text-[#9CA3AF] mt-0.5">
          Discover neighborhood tiffins, laundries, gyms, and essential services by selected city &amp; locality (precise tenant GPS is never shared with advertisers).
        </p>
      </div>
      <div className="flex flex-wrap items-center justify-between gap-2">
        {nearbyMode ? (
          <button type="button" onClick={() => setNearbyMode(false)} className="min-h-10 rounded-lg border border-[#047857] px-3 text-xs font-semibold text-[#047857]">Search manually</button>
        ) : (
          <button type="button" onClick={enableNearby} className="min-h-10 rounded-lg bg-[#047857] px-3 text-xs font-semibold text-white">Nearby within 5 km</button>
        )}
        {nearbyMode && <button type="button" disabled={location.loading} onClick={() => { void location.refreshLocation(); }} className="text-xs font-semibold underline disabled:opacity-50">{location.loading ? 'Refreshing location…' : 'Refresh location'}</button>}
      </div>

      <div className="rounded-2xl border border-[#E2E8F0] dark:border-[#374151] bg-white dark:bg-[#111827] p-4 grid grid-cols-1 sm:grid-cols-3 gap-3 text-xs">
        <select
          value={selectedCity}
          onChange={(e) => setSelectedCity(e.target.value)}
          className="h-10 px-3 rounded-xl border border-[#E2E8F0] dark:border-[#374151] bg-[#F8FAFC] dark:bg-[#1F2937]"
        >
          {INDIAN_CITIES.map((c) => (
            <option key={c} value={c}>
              {c}
            </option>
          ))}
        </select>
        <input
          type="text"
          value={locality}
          onChange={(e) => setLocality(e.target.value)}
          placeholder="Filter by locality (e.g., Koramangala)..."
          className="h-10 px-3 rounded-xl border border-[#E2E8F0] dark:border-[#374151] bg-[#F8FAFC] dark:bg-[#1F2937]"
        />
        <select
          value={category}
          onChange={(e) => setCategory(e.target.value)}
          className="h-10 px-3 rounded-xl border border-[#E2E8F0] dark:border-[#374151] bg-[#F8FAFC] dark:bg-[#1F2937]"
        >
          {LOCAL_CATEGORIES.map((c) => (
            <option key={c} value={c}>
              {c === 'ALL' ? 'All Categories' : c}
            </option>
          ))}
        </select>
      </div>

      {nearbyMode ? (
        location.error ? (
          <div role="alert" className="rounded-2xl border border-red-200 p-4 text-sm text-red-700">{location.error} <button type="button" onClick={() => setNearbyMode(false)}>Search manually</button></div>
        ) : nearbyLoading ? (
          <div className="rounded-2xl border p-8 text-center text-xs">Searching verified local services within 5 km…</div>
        ) : nearbyError ? (
          <div role="alert" className="rounded-2xl border border-red-200 p-4 text-sm text-red-700">{nearbyError} <button type="button" onClick={() => setRetry(value => value + 1)}>Retry</button></div>
        ) : nearbyItems.length === 0 ? (
          <div className="rounded-2xl border border-[#E2E8F0] dark:border-[#374151] bg-white dark:bg-[#111827] p-8 text-center text-xs text-[#64748B]">
            No verified local services found within 5 km of your current location.
          </div>
        ) : (
          <div className="grid grid-cols-1 md:grid-cols-2 gap-4">
            {nearbyItems.map((biz) => (
              <div key={biz.id} className="rounded-2xl border border-[#E2E8F0] dark:border-[#374151] bg-white dark:bg-[#111827] p-4 space-y-2 text-xs">
                <div className="flex items-center justify-between gap-2"><span className="text-[#64748B]">{biz.category}</span><span className="font-semibold text-[#047857]">{biz.distanceMetres < 1000 ? `${Math.round(biz.distanceMetres)} m away` : `${(biz.distanceMetres / 1000).toFixed(1)} km away`}</span></div>
                <h2 className="text-base font-semibold">{biz.name}</h2>
                <div className="pt-2 border-t border-[#E2E8F0] flex flex-wrap gap-4 text-[#64748B]"><span className="inline-flex items-center gap-1"><MapPin className="w-3.5 h-3.5" /> {biz.address}{biz.locality ? `, ${biz.locality}` : ''}</span>{biz.phone && <span className="inline-flex items-center gap-1"><Phone className="w-3.5 h-3.5" /> {biz.phone}</span>}</div>
                {biz.website && <a href={`https://www.google.com/maps/search/?api=1&query=${encodeURIComponent(`${biz.name} ${biz.address}`)}`} target="_blank" rel="noreferrer" className="inline-flex min-h-10 items-center font-semibold text-[#047857]">Get directions</a>}
              </div>
            ))}
          </div>
        )
      ) : manualLoading ? (
        <div className="rounded-2xl border p-8 text-center text-xs" role="status">Loading verified local services...</div>
      ) : manualError ? (
        <div role="alert" className="rounded-2xl border border-red-200 p-4 text-sm text-red-700">{manualError} <button type="button" onClick={() => setRetry(value => value + 1)}>Retry</button></div>
      ) : manualItems.length === 0 ? (
        <div className="rounded-2xl border border-[#E2E8F0] dark:border-[#374151] bg-white dark:bg-[#111827] p-8 text-center text-xs text-[#64748B]">
          No verified local services are listed in {selectedCity} for this filter yet.
        </div>
      ) : (
        <div className="grid grid-cols-1 md:grid-cols-2 gap-4">
          {manualItems.map((biz) => (
            <div
              key={biz.id}
              className="rounded-2xl border border-[#E2E8F0] dark:border-[#374151] bg-white dark:bg-[#111827] p-4 space-y-2 text-xs"
            >
              <div className="flex items-center justify-between gap-2">
                <span className="text-[#64748B] dark:text-[#9CA3AF]">{biz.category}</span>
              </div>
              <h2 className="text-base font-semibold">{biz.name}</h2>
              <div className="pt-2 border-t border-[#E2E8F0] dark:border-[#374151] flex flex-wrap gap-4 text-[#64748B] dark:text-[#9CA3AF]">
                <span className="inline-flex items-center gap-1"><MapPin className="w-3.5 h-3.5" /> {biz.address}{biz.locality ? `, ${biz.locality}` : ''}, {biz.city}</span>
                {biz.phone && <span className="inline-flex items-center gap-1 font-mono-num"><Phone className="w-3.5 h-3.5" /> {biz.phone}</span>}
              </div>
              {biz.website && <a href={biz.website} target="_blank" rel="noreferrer" className="inline-flex min-h-10 items-center font-semibold text-[#047857]">Visit website</a>}
            </div>
          ))}
        </div>
      )}
      {!nearbyMode && total > 24 && <p className="text-xs text-[#64748B]">{total} verified services found. Refine the city, locality, or category to narrow results.</p>}
    </div>
  );
};
