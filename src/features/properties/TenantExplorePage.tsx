import React, { useEffect, useMemo, useState } from 'react';
import { useNavigate, useSearchParams } from 'react-router-dom';
import { MapPin, Search, ShieldCheck, Star } from 'lucide-react';
import { SafeImage } from '../../components/ui/Primitives';
import { PropertyQrDialog } from './PropertyQrDialog';
import {
  listAmenities,
  listNearbyFacilities,
  listPublicProperties,
  getPublicPropertyFilterFacets,
  PropertyAmenityOption,
  PropertyCategory,
  PropertyNearbyFacilityOption,
  NearbyFacilityDistanceCode,
  PublicPropertyLocationFacet,
  PublicPropertyRecord,
} from './propertyApi';
import { useLocation } from '../../context/LocationContext';
import { nearbyProperties, NearbyPropertyResult } from '../location/locationApi';

const PAGE_SIZE = 24;

export const TenantExplorePage: React.FC = () => {
  const navigate = useNavigate();
  const location = useLocation();
  const [searchParams, setSearchParams] = useSearchParams();
  const [records, setRecords] = useState<PublicPropertyRecord[]>([]);
  const [qrTarget, setQrTarget] = useState<PublicPropertyRecord | null>(null);
  const [totalCount, setTotalCount] = useState(0);
  const [amenities, setAmenities] = useState<PropertyAmenityOption[]>([]);
  const [nearbyFacilities, setNearbyFacilities] = useState<PropertyNearbyFacilityOption[]>([]);
  const [locationFacets, setLocationFacets] = useState<PublicPropertyLocationFacet[]>([]);
  const [searchDraft, setSearchDraft] = useState(searchParams.get('q') ?? '');
  const [search, setSearch] = useState(searchParams.get('q') ?? '');
  const [city, setCity] = useState(searchParams.get('city') ?? '');
  const [cityDraft, setCityDraft] = useState(searchParams.get('city') ?? '');
  const [locality, setLocality] = useState('');
  const [localityDraft, setLocalityDraft] = useState('');
  const [category, setCategory] = useState<PropertyCategory | ''>('');
  const [amenityCode, setAmenityCode] = useState('');
  const [foodAvailable, setFoodAvailable] = useState<boolean | null>(null);
  const [foodType, setFoodType] = useState<'' | 'VEGETARIAN' | 'NON_VEGETARIAN' | 'BOTH'>('');
  const [nearbyFacilityCode, setNearbyFacilityCode] = useState('');
  const [nearbyDistanceCode, setNearbyDistanceCode] = useState<NearbyFacilityDistanceCode | ''>('');
  const [minimumRating, setMinimumRating] = useState('');
  const [page, setPage] = useState(0);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState('');
  const [refreshVersion, setRefreshVersion] = useState(0);
  const [nearbyMode, setNearbyMode] = useState(false);
  const [nearbyItems, setNearbyItems] = useState<NearbyPropertyResult[]>([]);
  const [nearbyTotal, setNearbyTotal] = useState(0);

  const pageCount = Math.max(1, Math.ceil(totalCount / PAGE_SIZE));
  const cities = useMemo(() => Array.from(new Set(locationFacets.map((location) => location.city))).sort(), [locationFacets]);
  const localities = useMemo(() => Array.from(new Set(locationFacets
    .filter((record) => !cityDraft || record.city.toLocaleLowerCase() === cityDraft.toLocaleLowerCase())
    .map((record) => record.locality))).sort(), [locationFacets, cityDraft]);

  useEffect(() => {
    void listAmenities().then(setAmenities).catch((reason: unknown) => {
      setError(reason instanceof Error ? reason.message : 'Property facilities could not be loaded.');
    });
    void listNearbyFacilities().then(setNearbyFacilities).catch((reason: unknown) => {
      setError(reason instanceof Error ? reason.message : 'Nearby facilities could not be loaded.');
    });
    void getPublicPropertyFilterFacets().then(setLocationFacets).catch((reason: unknown) => {
      setError(reason instanceof Error ? reason.message : 'Property location filters could not be loaded.');
    });
  }, []);

  useEffect(() => {
    let active = true;
    if (nearbyMode) {
      if (!location.location) {
        setNearbyItems([]);
        setNearbyTotal(0);
        setLoading(false);
        return;
      }
      setLoading(true);
      setError('');
      void nearbyProperties({
        latitude: location.location.latitude,
        longitude: location.location.longitude,
        radiusMetres: 5000,
        filters: {
          category: category || undefined,
          search: search || undefined,
          city: city || undefined,
          locality: locality || undefined,
          amenityCode: amenityCode || undefined,
          foodAvailable,
          foodType: foodType || undefined,
          nearbyFacilityCode: nearbyFacilityCode || undefined,
          nearbyDistanceCode: nearbyDistanceCode || undefined,
          minimumRating: minimumRating ? Number(minimumRating) : undefined,
        },
        offset: page * PAGE_SIZE,
        limit: PAGE_SIZE,
      }).then((result) => {
        if (!active) return;
        setNearbyItems(result.items);
        setNearbyTotal(result.totalCount);
      }).catch((reason: unknown) => {
        if (active) setError(reason instanceof Error ? reason.message : 'Nearby PGs could not be loaded.');
      }).finally(() => {
        if (active) setLoading(false);
      });
      return () => { active = false; };
    }
    setLoading(true);
    setError('');
    void listPublicProperties({
      limit: PAGE_SIZE,
      offset: page * PAGE_SIZE,
      search,
      city,
      locality,
      category,
      amenityCode,
      foodAvailable,
      foodType,
      nearbyFacilityCode,
      nearbyDistanceCode,
      minimumRating: minimumRating ? Number(minimumRating) : null,
    }).then((result) => {
      if (!active) return;
      setRecords(result.items);
      setTotalCount(result.totalCount);
    }).catch((reason: unknown) => {
      if (active) setError(reason instanceof Error ? reason.message : 'Approved PG listings could not be loaded.');
    }).finally(() => {
      if (active) setLoading(false);
    });
    return () => { active = false; };
  }, [page, search, city, locality, category, amenityCode, foodAvailable, foodType, nearbyFacilityCode, nearbyDistanceCode, minimumRating, refreshVersion, nearbyMode, location.location]);

  useEffect(() => {
    const manual = () => {
      setNearbyMode(false);
    };
    window.addEventListener('pgbuddy-search-manual', manual);
    return () => window.removeEventListener('pgbuddy-search-manual', manual);
  }, []);

  const enableNearby = () => {
    if (location.location) {
      setNearbyMode(true);
      setPage(0);
      return;
    }
    location.onLocationRequiredEnabled.current = () => {
      setNearbyMode(true);
      setPage(0);
    };
    location.openLocationRequired();
  };

  const applyFilters = () => {
    setPage(0);
    setSearch(searchDraft.trim());
    setCity(cityDraft.trim());
    setLocality(localityDraft.trim());
    const next = new URLSearchParams(searchParams);
    if (searchDraft.trim()) next.set('q', searchDraft.trim());
    else next.delete('q');
    if (cityDraft.trim()) next.set('city', cityDraft.trim());
    else next.delete('city');
    setSearchParams(next, { replace: true });
  };

  const applySearch = (event: React.FormEvent) => {
    event.preventDefault();
    applyFilters();
  };

  const clearFilters = () => {
    setSearch('');
    setSearchDraft('');
    setCity('');
    setCityDraft('');
    setLocality('');
    setLocalityDraft('');
    setCategory('');
    setAmenityCode('');
    setFoodAvailable(null);
    setFoodType('');
    setNearbyFacilityCode('');
    setNearbyDistanceCode('');
    setMinimumRating('');
    setPage(0);
    const next = new URLSearchParams(searchParams);
    next.delete('q');
    next.delete('city');
    setSearchParams(next, { replace: true });
  };

  const updateCategory = (value: string) => {
    setCategory(value as PropertyCategory | '');
    setPage(0);
  };

  const coverFor = (property: PublicPropertyRecord) => property.photos.find((photo) => photo.isCover)?.mediaUrl
    || property.photos[0]?.mediaUrl;

  return (
    <div className="tenant-stack tenant-page pb-20">
      {qrTarget && <PropertyQrDialog propertyId={qrTarget.id} propertyName={qrTarget.propertyName} propertyCode={qrTarget.propertyCode} propertyCategory={qrTarget.propertyCategory} city={qrTarget.location.city} locality={qrTarget.location.locality} role="tenant" canGenerate={false} onClose={() => setQrTarget(null)} />}
      <header className="tenant-section-heading">
        <div><p className="text-xs font-semibold uppercase tracking-wide text-[#047857]">Verified listings</p><h2>Explore PGs</h2></div>
        <div className="flex items-center gap-2">
          {nearbyMode ? (
            <button type="button" onClick={() => setNearbyMode(false)} className="min-h-10 rounded-lg border border-[#047857] px-3 text-xs font-semibold text-[#047857]">Search manually</button>
          ) : (
            <button type="button" onClick={enableNearby} className="min-h-10 rounded-lg bg-[#047857] px-3 text-xs font-semibold text-white">Nearby within 5 km</button>
          )}
          <span className="text-xs text-[#64748B]">{nearbyMode ? nearbyTotal : totalCount} {(nearbyMode ? nearbyTotal : totalCount) === 1 ? 'PG' : 'PGs'}</span>
        </div>
      </header>
      {nearbyMode && (
        <div className="flex flex-wrap items-center justify-between gap-2 rounded-xl border border-emerald-200 bg-emerald-50 px-3 py-2 text-xs dark:border-emerald-900 dark:bg-emerald-950/30">
          <span className="font-semibold text-emerald-800 dark:text-emerald-200">
            {location.location ? `Nearby PGs · within 5 km · ${location.location.accuracy <= 100 ? 'GPS location ready' : 'Location accuracy may vary'}` : 'Location required'}
          </span>
          <button type="button" disabled={location.loading} onClick={() => void location.refreshLocation()} className="font-semibold underline disabled:opacity-50">{location.loading ? 'Refreshing location…' : 'Refresh location'}</button>
        </div>
      )}
      {nearbyMode && location.error && <div role="alert" className="flex flex-wrap items-center justify-between gap-2 rounded-xl border border-red-200 bg-red-50 p-3 text-sm text-red-700"><span>{location.error}</span><button type="button" onClick={() => setNearbyMode(false)} className="font-semibold underline">Search manually</button></div>}

      <form onSubmit={applySearch} className="flex flex-col gap-3 sm:flex-row">
        <div className="relative min-w-0 flex-1">
          <Search className="absolute left-3 top-1/2 h-4 w-4 -translate-y-1/2 text-[#64748B]" />
          <input value={searchDraft} onChange={(event) => setSearchDraft(event.target.value)} placeholder="Search PG, city or area" className="h-11 w-full rounded-xl border border-[#E2E8F0] bg-white pl-9 pr-3 text-sm dark:border-[#374151] dark:bg-[#111827]" />
        </div>
        <button type="submit" className="min-h-11 rounded-xl bg-[#047857] px-4 text-sm font-semibold text-white">Search</button>
      </form>

      <div className="grid gap-2 sm:grid-cols-2 lg:grid-cols-4">
        <label className="text-xs font-semibold">City
          <input list="property-cities" value={cityDraft} onChange={(event) => { setCityDraft(event.target.value); setLocalityDraft(''); }} placeholder="All cities" className="mt-1 h-11 w-full rounded-lg border border-[#E2E8F0] bg-white px-3 text-sm font-normal dark:border-[#374151] dark:bg-[#111827]" />
          <datalist id="property-cities">{cities.map((value) => <option key={value} value={value} />)}</datalist>
        </label>
        <label className="text-xs font-semibold">Locality
          <input list="property-localities" value={localityDraft} onChange={(event) => setLocalityDraft(event.target.value)} placeholder="All localities" className="mt-1 h-11 w-full rounded-lg border border-[#E2E8F0] bg-white px-3 text-sm font-normal dark:border-[#374151] dark:bg-[#111827]" />
          <datalist id="property-localities">{localities.map((value) => <option key={value} value={value} />)}</datalist>
        </label>
        <label className="text-xs font-semibold">PG Category
          <select value={category} onChange={(event) => updateCategory(event.target.value)} className="mt-1 h-11 w-full rounded-lg border border-[#E2E8F0] bg-white px-3 text-sm font-normal dark:border-[#374151] dark:bg-[#111827]">
            <option value="">All categories</option><option value="Men's PG">Men&apos;s PG</option><option value="Women's PG">Women&apos;s PG</option><option value="Co-living">Co-living</option>
          </select>
        </label>
        <label className="text-xs font-semibold">Facility
          <select value={amenityCode} onChange={(event) => { setAmenityCode(event.target.value); setPage(0); }} className="mt-1 h-11 w-full rounded-lg border border-[#E2E8F0] bg-white px-3 text-sm font-normal dark:border-[#374151] dark:bg-[#111827]">
            <option value="">Any facility</option>{amenities.map((amenity) => <option key={amenity.amenityCode} value={amenity.amenityCode}>{amenity.amenityName}</option>)}
          </select>
        </label>
        <label className="text-xs font-semibold">Food
          <select value={foodAvailable === null ? '' : foodAvailable ? 'yes' : 'no'} onChange={(event) => { setFoodAvailable(event.target.value === '' ? null : event.target.value === 'yes'); setPage(0); }} className="mt-1 h-11 w-full rounded-lg border border-[#E2E8F0] bg-white px-3 text-sm font-normal dark:border-[#374151] dark:bg-[#111827]">
            <option value="">Any</option><option value="yes">Food available</option><option value="no">No food service</option>
          </select>
        </label>
        <label className="text-xs font-semibold">Food type
          <select value={foodType} onChange={(event) => { setFoodType(event.target.value as typeof foodType); setPage(0); }} className="mt-1 h-11 w-full rounded-lg border border-[#E2E8F0] bg-white px-3 text-sm font-normal dark:border-[#374151] dark:bg-[#111827]">
            <option value="">Any</option><option value="VEGETARIAN">Vegetarian</option><option value="NON_VEGETARIAN">Non-vegetarian</option><option value="BOTH">Both</option>
          </select>
        </label>
        <label className="text-xs font-semibold">Minimum rating
          <select value={minimumRating} onChange={(event) => { setMinimumRating(event.target.value); setPage(0); }} className="mt-1 h-11 w-full rounded-lg border border-[#E2E8F0] bg-white px-3 text-sm font-normal dark:border-[#374151] dark:bg-[#111827]">
            <option value="">Any rating</option><option value="3">3+ stars</option><option value="4">4+ stars</option><option value="5">5 stars</option>
          </select>
        </label>
        <label className="text-xs font-semibold">Nearby facility
          <select value={nearbyFacilityCode} onChange={(event) => { setNearbyFacilityCode(event.target.value); setNearbyDistanceCode(''); setPage(0); }} className="mt-1 h-11 w-full rounded-lg border border-[#E2E8F0] bg-white px-3 text-sm font-normal dark:border-[#374151] dark:bg-[#111827]">
            <option value="">Any nearby facility</option>{nearbyFacilities.map((facility) => <option key={facility.facilityCode} value={facility.facilityCode}>{facility.facilityName}</option>)}
          </select>
        </label>
        {nearbyFacilityCode && <label className="text-xs font-semibold">Approximate distance
          <select value={nearbyDistanceCode} onChange={(event) => { setNearbyDistanceCode(event.target.value as NearbyFacilityDistanceCode | ''); setPage(0); }} className="mt-1 h-11 w-full rounded-lg border border-[#E2E8F0] bg-white px-3 text-sm font-normal dark:border-[#374151] dark:bg-[#111827]">
            <option value="">Any distance</option><option value="WITHIN_500M">Within 500 metres</option><option value="FROM_500M_TO_1KM">500 metres to 1 kilometre</option><option value="FROM_1KM_TO_3KM">1 to 3 kilometres</option><option value="FROM_3KM_TO_5KM">3 to 5 kilometres</option><option value="ABOVE_5KM">Above 5 kilometres</option>
          </select>
        </label>}
        <button type="button" onClick={applyFilters} className="min-h-11 self-end rounded-xl bg-[#047857] px-4 text-sm font-semibold text-white">Apply filters</button>
      </div>

      {error && <div role="alert" className="flex flex-wrap items-center justify-between gap-2 rounded-xl border border-red-200 bg-red-50 p-3 text-sm text-red-700 dark:border-red-900 dark:bg-red-950/30 dark:text-red-300"><span>{error}</span><button type="button" onClick={() => setRefreshVersion((value) => value + 1)} className="font-semibold underline">Retry</button></div>}
      <div className="flex items-center justify-between text-xs text-[#64748B]">
        <span>{loading ? 'Loading approved listings…' : `${nearbyMode ? nearbyTotal : totalCount} approved ${(nearbyMode ? nearbyTotal : totalCount) === 1 ? 'PG' : 'PGs'} found`}</span>
        <span>Only location-verified PGs appear here.</span>
      </div>

      {loading ? (
        <div className="property-grid" role="status">{Array.from({ length: 4 }, (_, index) => <div key={index} className="h-56 animate-pulse rounded-xl bg-slate-200 dark:bg-slate-800" />)}</div>
      ) : nearbyMode ? (
        nearbyItems.length === 0 ? (
          <div className="tenant-empty tenant-panel"><MapPin className="mx-auto h-8 w-8 text-[#047857]" /><h2 className="mt-3">No PGs found within 5 km of your current location.</h2><p>Refresh your location or search another locality.</p><button type="button" onClick={() => setNearbyMode(false)} className="tenant-primary">Search manually</button></div>
        ) : (
          <div className="property-grid">
            {nearbyItems.map((property) => (
              <article key={property.id} className="tenant-explore-card relative flex min-w-0 cursor-pointer rounded-xl border border-[#E2E8F0] bg-white dark:border-[#374151] dark:bg-[#111827]" role="link" tabIndex={0} onClick={() => navigate(`/tenant/explore/${property.id}`)}>
                <div className="tenant-explore-image shrink-0 bg-slate-100 dark:bg-slate-800">
                  <SafeImage src={property.photos.find((photo) => photo.isCover)?.mediaUrl || property.photos[0]?.mediaUrl || undefined} alt={`${property.propertyName} cover`} className="h-full w-full object-cover" fallbackTitle={property.propertyName} />
                </div>
                <div className="tenant-explore-info flex min-w-0 flex-1 flex-col">
                  <div className="tenant-explore-category text-[11px] text-[#64748B]">{property.propertyCategory}</div>
                  <h3 className="tenant-explore-name mt-0.5 text-[15px] font-semibold leading-tight">{property.propertyName}</h3>
                  <div className="tenant-explore-location mt-1 flex items-start gap-1 text-[11px] text-[#64748B]"><MapPin className="mt-0.5 h-3 w-3 shrink-0" /><span>{property.locality}, {property.city}</span></div>
                  <p className="mt-1 text-xs font-bold text-[#047857] dark:text-[#34D399]">
                    {property.distanceMetres < 1000
                      ? `${Math.round(property.distanceMetres)} m away`
                      : `${(property.distanceMetres / 1000).toFixed(1)} km away`}
                  </p>
                  {property.ratingSummary && <p className="mt-1 flex items-center gap-1 text-xs font-semibold text-amber-700 dark:text-amber-300"><Star className="h-3.5 w-3.5 fill-current" />{property.ratingSummary.overallAverage?.toFixed(1) ?? '—'} <span className="font-normal text-[#64748B]">({property.ratingSummary.totalRatings})</span></p>}
                  <div className="mt-auto flex flex-wrap gap-1.5 pt-2">
                    {property.amenities.slice(0, 3).map((amenity) => <span key={amenity.code} className="rounded-full bg-emerald-50 px-2 py-1 text-[10px] text-emerald-900">{amenity.name}</span>)}
                    {property.foodAvailable === true && <span className="rounded-full bg-orange-50 px-2 py-1 text-[10px] text-orange-800">Food available</span>}
                    {property.foodAvailable === false && <span className="rounded-full bg-slate-100 px-2 py-1 text-[10px] text-slate-700">No food service</span>}
                    {property.foodAvailable === null && <span className="rounded-full bg-slate-100 px-2 py-1 text-[10px] text-slate-700">Food settings not configured</span>}
                  </div>
                  <p className="mt-2 text-xs font-medium text-[#047857]">View room, rent and availability details</p>
                </div>
              </article>
            ))}
          </div>
        )
      ) : records.length === 0 ? (
        <div className="tenant-empty tenant-panel"><MapPin className="mx-auto h-8 w-8 text-[#047857]" /><h2 className="mt-3">No verified PGs found</h2><p>Try a different city, locality, facility, or search term.</p><button type="button" onClick={clearFilters} className="tenant-primary">Clear filters</button></div>
      ) : (
        <div className="property-grid">
          {records.map((property) => (
            <article key={property.id} className="tenant-explore-card relative flex min-w-0 cursor-pointer rounded-xl border border-[#E2E8F0] bg-white dark:border-[#374151] dark:bg-[#111827]" role="link" tabIndex={0} onClick={() => navigate(`/tenant/explore/${property.id}`)} onKeyDown={(event) => {
              if (event.target === event.currentTarget && (event.key === 'Enter' || event.key === ' ')) { event.preventDefault(); navigate(`/tenant/explore/${property.id}`); }
            }}>
              <div className="tenant-explore-image shrink-0 bg-slate-100 dark:bg-slate-800">
                <SafeImage src={coverFor(property)} alt={`${property.propertyName} cover`} className="h-full w-full object-cover" fallbackTitle={property.propertyName} />
              </div>
              <div className="tenant-explore-info flex min-w-0 flex-1 flex-col">
                <div className="tenant-explore-category text-[11px] text-[#64748B] dark:text-[#9CA3AF]">{property.propertyCategory}</div>
                <h3 className="tenant-explore-name mt-0.5 text-left text-[15px] font-semibold leading-tight">{property.propertyName}</h3>
                <div className="tenant-explore-location mt-1 flex items-start gap-1 text-[11px] text-[#64748B] dark:text-[#9CA3AF]"><MapPin className="mt-0.5 h-3 w-3 shrink-0" /><span>{property.location.locality}, {property.location.city}</span></div>
                <div className="tenant-explore-status mt-1 flex items-center gap-1 text-[11px] font-medium text-emerald-700 dark:text-emerald-300"><ShieldCheck className="h-3.5 w-3.5" />Verified</div>
                {property.ratingSummary && <div className="mt-1 flex items-center gap-1 text-xs font-semibold text-amber-700 dark:text-amber-300"><Star className="h-3.5 w-3.5 fill-current" />{property.ratingSummary.overallAverage?.toFixed(1) ?? '—'} <span className="font-normal text-[#64748B]">({property.ratingSummary.totalRatings})</span></div>}
                <div className="mt-auto flex flex-wrap gap-1.5 pt-2">
                  {property.amenities.slice(0, 3).map((amenity) => <span key={amenity.code} className="rounded-full bg-emerald-50 px-2 py-1 text-[10px] text-emerald-900 dark:bg-emerald-950/30 dark:text-emerald-200">{amenity.name}</span>)}
                  {property.food?.foodAvailable && <span className="rounded-full bg-orange-50 px-2 py-1 text-[10px] text-orange-800 dark:bg-orange-950/30 dark:text-orange-200">Food</span>}
                </div>
                <p className="mt-2 text-xs font-medium text-[#047857] dark:text-[#34D399]">View room, rent and availability details</p>
                {property.qr?.status === 'READY' && <button type="button" onClick={(event) => { event.stopPropagation(); setQrTarget(property); }} className="mt-2 min-h-11 rounded-lg border border-emerald-200 px-3 text-sm font-semibold text-emerald-700 dark:text-emerald-300">View QR / Share PG</button>}
              </div>
            </article>
          ))}
        </div>
      )}

      {!loading && (nearbyMode ? nearbyTotal : totalCount) > PAGE_SIZE && <nav className="flex items-center justify-between" aria-label="Explore pagination">
        <button type="button" disabled={page === 0} onClick={() => setPage((value) => Math.max(0, value - 1))} className="min-h-10 rounded-lg border px-3 text-sm disabled:opacity-50">Previous</button>
        <span className="text-sm text-[#64748B]">Page {page + 1} of {Math.max(1, Math.ceil((nearbyMode ? nearbyTotal : totalCount) / PAGE_SIZE))}</span>
        <button type="button" disabled={page + 1 >= Math.max(1, Math.ceil((nearbyMode ? nearbyTotal : totalCount) / PAGE_SIZE))} onClick={() => setPage((value) => Math.min(Math.max(1, Math.ceil((nearbyMode ? nearbyTotal : totalCount) / PAGE_SIZE)) - 1, value + 1))} className="min-h-10 rounded-lg border px-3 text-sm disabled:opacity-50">Next</button>
      </nav>}
    </div>
  );
};
