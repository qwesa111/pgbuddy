import React, { useEffect, useRef, useState } from 'react';
import { Link, useSearchParams } from 'react-router-dom';
import { Building2, MapPin, Search, ShieldCheck, SlidersHorizontal, Star, Utensils, Wifi, Zap, Wind, WashingMachine, CircleCheck } from 'lucide-react';
import { SafeImage } from '../../components/ui/Primitives';
import { useLocation } from '../../context/LocationContext';
import { HomeEntranceContext, HomeSection, HomeText } from '../../pages/tenant/tenantHomeMotion';
import { ExploreHeader, ExploreNavigation } from './ExploreChrome';
import { PropertyQrDialog } from './PropertyQrDialog';
import { ExploreFilterPanel } from './ExploreFilterPanel';
import { emptyExploreFilters, filterCount, type ExploreFilters } from './exploreFilters';
import { listAmenities, listPublicProperties, getPublicPropertyFilterFacets, type PropertyAmenityOption, type PublicPropertyLocationFacet, type PublicPropertyRecord } from './propertyApi';
import { nearbyProperties, type NearbyPropertyResult } from '../location/locationApi';
import { publicInventoryBatch, type PublicInventory } from './inventoryApi';
import { availabilityDate, useAvailabilityRefresh } from './availability';
import '../../pages/tenant/tenantHome.css';
import './tenantExplore.css';

const PAGE_SIZE = 24;
type Listing = PublicPropertyRecord | NearbyPropertyResult;
const facilityIcon = (code: string) => {
  if (/WIFI|INTERNET/i.test(code)) return Wifi;
  if (/POWER|BACKUP/i.test(code)) return Zap;
  if (/LAUNDRY|WASHING/i.test(code)) return WashingMachine;
  if (/AIR_CONDITION|^AC$/i.test(code)) return Wind;
  return CircleCheck;
};

export const TenantExplorePage: React.FC<{ showChrome?: boolean }> = ({ showChrome = true }) => {
  const location = useLocation();
  const availabilityRevision = useAvailabilityRefresh();
  const [availabilityError, setAvailabilityError] = useState(false);
  const [searchParams, setSearchParams] = useSearchParams();
  const [enteredAt] = useState(() => performance.now());
  const [filters, setFilters] = useState<ExploreFilters>(() => ({ ...emptyExploreFilters(), city: searchParams.get('city') || '' }));
  const [panelOpen, setPanelOpen] = useState(false);
  const [searchDraft, setSearchDraft] = useState(searchParams.get('q') || '');
  const [search, setSearch] = useState(searchParams.get('q') || '');
  const [records, setRecords] = useState<Listing[]>([]);
  const [inventory, setInventory] = useState<Record<string, PublicInventory | null>>({});
  const [qrTarget, setQrTarget] = useState<Listing | null>(null);
  const [amenities, setAmenities] = useState<PropertyAmenityOption[]>([]);
  const [facets, setFacets] = useState<PublicPropertyLocationFacet[]>([]);
  const [catalogError, setCatalogError] = useState('');
  const [totalCount, setTotalCount] = useState(0);
  const [page, setPage] = useState(0);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState('');
  const [refresh, setRefresh] = useState(0);
  const locationCallback = useRef<(() => void) | null>(null);
  const count = filterCount(filters, undefined, amenities);
  const pages = Math.max(1, Math.ceil(totalCount / PAGE_SIZE));

  useEffect(() => {
    let active = true;
    setCatalogError('');
    void Promise.all([listAmenities(), getPublicPropertyFilterFacets()]).then(([options, locations]) => {
      if (active) { setAmenities(options); setFacets(locations); }
    }).catch((reason: unknown) => { if (active) setCatalogError(reason instanceof Error ? reason.message : 'Filter options could not be loaded.'); });
    return () => { active = false; };
  }, [refresh]);

  useEffect(() => {
    const timer = setTimeout(() => { setSearch(searchDraft.trim()); setPage(0); }, 350);
    return () => clearTimeout(timer);
  }, [searchDraft]);

  useEffect(() => {
    const next = new URLSearchParams(searchParams);
    if (search) next.set('q', search); else next.delete('q');
    if (filters.city) next.set('city', filters.city); else next.delete('city');
    if (next.toString() !== searchParams.toString()) setSearchParams(next, { replace: true });
  }, [search, filters.city, searchParams, setSearchParams]);

  useEffect(() => {
    let active = true;
    setLoading(true); setError('');
    const shared = { search, city: filters.city, locality: filters.locality, category: filters.category,
      amenityCode: filters.amenityCode, foodAvailable: filters.foodAvailable, foodType: filters.foodType };
    if (filters.nearby && !location.location) { setRecords([]); setTotalCount(0); setLoading(false); return; }
    const request = filters.nearby && location.location
      ? nearbyProperties({ latitude: location.location.latitude, longitude: location.location.longitude, radiusMetres: 5000,
          filters: { ...shared, foodType: filters.foodType || undefined, ...filters.reviews }, offset: page * PAGE_SIZE, limit: PAGE_SIZE })
      : listPublicProperties({ ...shared, reviewFilters: filters.reviews, offset: page * PAGE_SIZE, limit: PAGE_SIZE });
    void request.then(result => {
      if (!active) return;
      setRecords(result.items); setTotalCount(result.totalCount);
    }).catch((reason: unknown) => { if (active) setError(reason instanceof Error ? reason.message : 'PG listings could not be loaded.'); })
      .finally(() => { if (active) setLoading(false); });
    return () => { active = false; };
  }, [filters, search, page, refresh, location.location]);

  useEffect(() => {
    let active = true;
    setInventory({}); setAvailabilityError(false);
    if (records.length) void publicInventoryBatch(records.map(property => property.id))
      .then(result => { if (active) setInventory(result); })
      .catch(() => { if (active) setAvailabilityError(true); });
    return () => { active = false; };
  }, [records, availabilityRevision, refresh]);

  useEffect(() => {
    const manual = () => { setFilters(current => ({ ...current, nearby: false })); setPage(0); };
    window.addEventListener('pgbuddy-search-manual', manual);
    return () => {
      window.removeEventListener('pgbuddy-search-manual', manual);
      if (location.onLocationRequiredEnabled.current === locationCallback.current) location.onLocationRequiredEnabled.current = null;
    };
  }, [location.onLocationRequiredEnabled]);

  const apply = (next: ExploreFilters) => {
    const normalized = { ...next, city: next.city.trim(), locality: next.locality.trim() };
    setPage(0);
    if (next.nearby && !location.location) {
      setFilters({ ...normalized, nearby: false });
      const callback = () => { setFilters({ ...normalized, nearby: true }); setPage(0); location.onLocationRequiredEnabled.current = null; };
      locationCallback.current = callback;
      location.onLocationRequiredEnabled.current = callback;
      location.openLocationRequired();
    } else setFilters(normalized);
  };
  const clear = () => { setFilters(emptyExploreFilters()); setSearch(''); setSearchDraft(''); setPage(0); };
  const renderCard = (property: Listing, index: number) => {
    const propertyName = property.propertyName?.trim() || 'PG name unavailable';
    const nearby = 'distanceMetres' in property;
    const city = nearby ? property.city : property.location.city;
    const locality = nearby ? property.locality : property.location.locality;
    const food = nearby ? property.foodAvailable : property.food?.foodAvailable;
    const rating = property.ratingSummary;
    const sharing = inventory[property.id]?.sharingTypes || [];
    const monthly = sharing.filter(item => item.minRent !== null && item.minRent.trim() !== '' && Number.isFinite(Number(item.minRent)) && Number(item.minRent) >= 0)
      .sort((first, second) => Number(first.minRent) - Number(second.minRent));
    const daily = sharing.filter(item => item.dailyMinRent !== null && item.dailyMinRent.trim() !== '' && Number.isFinite(Number(item.dailyMinRent)) && Number(item.dailyMinRent) >= 0)
      .sort((first, second) => Number(first.dailyMinRent) - Number(second.dailyMinRent));
    const cheapest = monthly[0] || daily[0];
    const rent = cheapest ? new Intl.NumberFormat('en-IN', { style: 'currency', currency: 'INR', maximumFractionDigits: 2 }).format(Number(monthly.length ? cheapest.minRent : cheapest.dailyMinRent)) : null;
    const cover = property.photos.find(photo => photo.isCover && photo.mediaUrl)?.mediaUrl || property.photos.find(photo => photo.mediaUrl)?.mediaUrl;
    return <HomeSection key={property.id} delay={850 + Math.min(index, 5) * 65} className="explore-card-reveal" aria-label={propertyName}>
      <article className="explore-card">
        <div className="explore-card-main">
          <Link to={`/tenant/explore/${property.id}`} className="explore-photo" aria-label={`View ${propertyName}`}>
            <SafeImage src={cover || undefined} alt={`${propertyName} cover`} fallbackTitle={propertyName} className="h-full w-full object-cover" />
          </Link>
          <div className="explore-card-copy">
            <p className="explore-category">{property.propertyCategory || 'PG'}</p>
            <h2><Link to={`/tenant/explore/${property.id}`}><HomeText>{propertyName}</HomeText></Link></h2>
            <p className="explore-location"><MapPin size={13} aria-hidden="true" /><span>{[locality, city].filter(Boolean).join(', ') || 'Location unavailable'}</span></p>
            <div className="explore-card-meta"><span className="explore-verified"><ShieldCheck size={14} aria-hidden="true" />Verified</span>
              {rating?.overallAverage != null ? <span className="explore-rating"><Star size={13} aria-hidden="true" />{rating.overallAverage.toFixed(1)} <span>({rating.totalRatings} ratings / {rating.writtenReviews} reviews)</span></span> : <span className="explore-muted">Not rated yet</span>}
            </div>
            {nearby && <p className="explore-distance">{property.distanceMetres < 1000 ? `${Math.round(property.distanceMetres)} m away` : `${(property.distanceMetres / 1000).toFixed(1)} km away`}</p>}
            <p className="explore-rent">{rent && cheapest ? <><strong>From {rent}</strong> / {monthly.length ? 'month' : 'day'}<span>{cheapest.name} · per bed</span></> : !availabilityError && inventory[property.id] === undefined ? 'Loading rent details…' : 'Rent unavailable · View Details'}</p>
            <p className="explore-muted">{availabilityError ? <><span>Availability unavailable. </span><button type="button" onClick={() => setRefresh(value => value + 1)}>Retry</button></> : inventory[property.id] === undefined ? 'Loading availability...' : inventory[property.id] === null ? 'Availability unavailable' : inventory[property.id]!.availableBeds > 0 ? `${inventory[property.id]!.availableBeds} beds available` : 'No beds available now'}</p>
            {inventory[property.id]?.nextExpectedAvailabilityDate && <p className="explore-muted">Upcoming availability from {availabilityDate(inventory[property.id]!.nextExpectedAvailabilityDate)}. Subject to checkout.</p>}
          </div>
        </div>
        <div className="explore-facilities">
          {property.amenities.slice(0, 5).map(amenity => { const Icon = facilityIcon(amenity.code); return <span key={amenity.code}><Icon size={14} aria-hidden="true" />{amenity.name}</span>; })}
          {food === true && <span><Utensils size={14} aria-hidden="true" />Food</span>}
          {!property.amenities.length && food !== true && <span className="explore-muted">Facility details unavailable</span>}
        </div>
        <div className="explore-card-actions"><Link to={`/tenant/explore/${property.id}`}>View Details</Link><button type="button" className="explore-primary" onClick={() => setQrTarget(property)}>View QR / Share</button></div>
      </article>
    </HomeSection>;
  };

  return <HomeEntranceContext.Provider value={enteredAt}><div className={showChrome ? 'tenant-home-page tenant-explore-page' : 'explore-page-embedded'}>
    {showChrome && <ExploreHeader />}
    <div className={showChrome ? 'explore-content' : 'explore-content-embedded'}>
      {showChrome && <ExploreNavigation activeTab="pgs" />}
      <HomeSection delay={550} className="explore-intro"><p className="explore-eyebrow"><ShieldCheck size={14} aria-hidden="true" />Verified listings</p><h1><HomeText>Explore PGs</HomeText></h1>
        <button type="button" className="explore-nearby" onClick={() => apply({ ...filters, nearby: !filters.nearby })}><MapPin size={15} aria-hidden="true" />{filters.nearby ? 'Nearby within 5 km - Search manually' : 'Find nearby within 5 km'}</button>
        {filters.nearby && location.location && <p className="explore-muted">{location.location.accuracy <= 100 ? 'GPS location ready' : 'Location accuracy may vary'} <button type="button" disabled={location.loading} onClick={() => void location.refreshLocation()}>{location.loading ? 'Refreshing...' : 'Refresh location'}</button></p>}
      </HomeSection>
      <HomeSection delay={700}><form className="explore-search" role="search" onSubmit={event => { event.preventDefault(); setSearch(searchDraft.trim()); setPage(0); }}><label><Search size={18} aria-hidden="true" /><input aria-label="Search PG, locality or area" value={searchDraft} onChange={event => setSearchDraft(event.target.value)} placeholder="Search PG, locality or area" type="search" /></label><button type="button" aria-label={`Filters${count ? `, ${count} applied` : ''}`} onClick={() => setPanelOpen(true)}><SlidersHorizontal size={21} aria-hidden="true" />{count > 0 && <span>{count}</span>}</button></form></HomeSection>
      {(error || catalogError) && <div className="explore-error" role="alert"><p>{error || catalogError}</p><button type="button" onClick={() => setRefresh(value => value + 1)}>Retry</button></div>}
      {location.error && <div className="explore-error" role="alert"><p>{location.error}</p><button type="button" onClick={() => apply({ ...filters, nearby: false })}>Search manually</button></div>}
      {loading ? <HomeSection delay={850}><div className="explore-grid" role="status" aria-label="Loading PG listings">{[0, 1, 2, 3].map(item => <div className="explore-skeleton tenant-home-loading" key={item}><span /><span /><span /></div>)}</div></HomeSection>
        : error ? null : records.length ? <div className="explore-grid" aria-live="polite">{records.map(renderCard)}</div>
        : <HomeSection delay={850} className="explore-empty"><Building2 size={30} aria-hidden="true" /><h2>No PGs match your current filters.</h2><p>{filters.nearby ? 'Try another locality or search outside the 5 km area.' : 'Try a different city, facility or search term.'}</p><button type="button" className="explore-primary" onClick={clear}>Clear Filters</button></HomeSection>}
      {!loading && !error && pages > 1 && <HomeSection><nav className="explore-pagination" aria-label="Explore pagination"><button type="button" disabled={page === 0} onClick={() => setPage(value => Math.max(0, value - 1))}>Previous</button><span>Page {page + 1} of {pages}</span><button type="button" disabled={page + 1 >= pages} onClick={() => setPage(value => Math.min(pages - 1, value + 1))}>Next</button></nav></HomeSection>}
    </div>
    {panelOpen && <ExploreFilterPanel applied={filters} amenities={amenities} facets={facets} onApply={apply} onClose={() => setPanelOpen(false)} />}
    {qrTarget && <PropertyQrDialog propertyId={qrTarget.id} propertyName={qrTarget.propertyName} propertyCode={'propertyCode' in qrTarget ? qrTarget.propertyCode : ''} propertyCategory={qrTarget.propertyCategory} city={'location' in qrTarget ? qrTarget.location.city : qrTarget.city} locality={'location' in qrTarget ? qrTarget.location.locality : qrTarget.locality} role="tenant" canGenerate={false} onClose={() => setQrTarget(null)} />}
  </div></HomeEntranceContext.Provider>;
};
