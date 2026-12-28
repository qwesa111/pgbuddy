import React, { useEffect, useRef, useState } from 'react';
import { Link, useNavigate, useParams, useSearchParams } from 'react-router-dom';
import {
  BedDouble,
  Building2,
  ChevronLeft,
  ChevronRight,
  Eye,
  LockKeyhole,
  Pencil,
  QrCode,
  Settings2,
  Shield,
  Trash2,
  Utensils,
} from 'lucide-react';
import { PropertyMap } from './LazyPropertyMap';
import {
  getOwnerPropertyModule,
  getPrivatePhotoUrls,
  listAmenities,
  listNearbyFacilities,
  listOwnerProperties,
  PropertyRecord,
  type PropertyAmenityOption,
} from './propertyApi';
import { PropertyQrDialog } from './PropertyQrDialog';
import { HomeEntranceContext, HomeSection, HomeText } from '../../pages/tenant/tenantHomeMotion';
import { Skeleton } from '../../components/ui/AnimationAndSkeleton';
import { OwnerFacilityGrid, OwnerWeeklyMenu, readablePropertyValue } from './ownerPropertyPresentation';
import '../../pages/tenant/tenantHome.css';
import './ownerPropertyManagement.css';

const detailTabs = [['overview', 'Overview'], ['management', 'Management'], ['facilities', 'Facilities'], ['food', 'Food & Mess'], ['timings', 'Service Timings'], ['rules', 'PG Rules'], ['history', 'Approval History']] as const;

const moduleLinks = [
  { title: 'Manage Beds', description: 'Floors, rooms, sharing types and rent.', section: 'beds', icon: BedDouble },
  { title: 'Food & Mess', description: 'Food availability, timings and weekly menu.', section: 'food', icon: Utensils },
  { title: 'PG Rules', description: 'Entry, visitors and stay policies.', section: 'rules', icon: Shield },
  { title: 'Facility Settings', description: 'Amenities and service timings.', section: 'facilities', icon: Settings2 },
  { title: 'Property Settings', description: 'Basic details, location and photos.', section: 'settings', icon: Building2 },
] as const;

function statusStyle(status: string): string {
  if (status === 'APPROVED') return 'bg-emerald-50 text-emerald-800 dark:bg-emerald-950/40 dark:text-emerald-300';
  if (status === 'PENDING') return 'bg-amber-50 text-amber-800 dark:bg-amber-950/40 dark:text-amber-300';
  if (status === 'REJECTED') return 'bg-red-50 text-red-700 dark:bg-red-950/40 dark:text-red-300';
  if (status === 'CORRECTIONS_REQUIRED') return 'bg-amber-50 text-amber-800 dark:bg-amber-950/40 dark:text-amber-300';
  return 'bg-slate-100 text-slate-700 dark:bg-slate-800 dark:text-slate-200';
}

export const OwnerPropertyDetailsPage: React.FC = () => {
  const { propertyId = '' } = useParams();
  const navigate = useNavigate();
  const [enteredAt] = useState(() => performance.now());
  const [params, setParams] = useSearchParams();
  const selectedTab = detailTabs.some(([id]) => id === params.get('tab')) ? params.get('tab')! : 'overview';
  const [amenityOptions, setAmenityOptions] = useState<PropertyAmenityOption[]>([]);
  const selectTab = (tab: string) => { setParams((current) => { const next = new URLSearchParams(current); next.set('tab', tab); return next; }, { replace: true }); };
  useEffect(() => { document.getElementById(`op-tab-${selectedTab}`)?.scrollIntoView({ behavior: window.matchMedia('(prefers-reduced-motion: reduce)').matches ? 'auto' : 'smooth', block: 'nearest', inline: 'nearest' }); }, [selectedTab]);
  const [property, setProperty] = useState<PropertyRecord | null>(null);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState('');
  const [photoErrors, setPhotoErrors] = useState<Record<string, string>>({});
  const [refreshVersion, setRefreshVersion] = useState(0);
  const [photoRetryVersion, setPhotoRetryVersion] = useState(0);
  const [activePhoto, setActivePhoto] = useState(0);
  const [qrOpen, setQrOpen] = useState(false);
  const touchStartX = useRef<number | null>(null);

  useEffect(() => {
    let active = true;
    setLoading(true);
    setError('');
    void listOwnerProperties(1, 0, propertyId).then(async (result) => {
      const base = result.items[0];
      if (!base) {
        if (active) setError('Property not found or access denied.');
        return;
      }
      let current = base;
      if (base.approvalStatus === 'APPROVED') {
        const [settings, food, rules, facilities, amenityOptions, nearbyOptions] = await Promise.all([
          getOwnerPropertyModule(propertyId, 'PROPERTY_SETTINGS'),
          getOwnerPropertyModule(propertyId, 'FOOD'),
          getOwnerPropertyModule(propertyId, 'RULES'),
          getOwnerPropertyModule(propertyId, 'FACILITIES'),
          listAmenities(),
          listNearbyFacilities(),
        ]);
        if (active) setAmenityOptions(amenityOptions);
        const amenityNames = new Map(amenityOptions.map((option) => [option.amenityCode, option.amenityName]));
        const nearbyNames = new Map(nearbyOptions.map((option) => [option.facilityCode, option.facilityName]));
        current = {
          ...base,
          ...settings.property,
          location: settings.property.location
            ? { ...settings.property.location, verificationStatus: base.location?.verificationStatus }
            : base.location,
          amenities: facilities.property.amenities.map((amenity) => ({
            ...amenity,
            name: amenityNames.get(amenity.code) ?? amenity.name,
          })),
          amenitySettings: facilities.property.amenitySettings,
          serviceTimings: facilities.property.serviceTimings,
          nearbyFacilities: settings.property.nearbyFacilities?.map((facility) => ({
            ...facility,
            facilityName: nearbyNames.get(facility.facilityCode),
          })),
          food: food.property.food,
          foodMenu: food.property.foodMenu,
          rules: rules.property.rules,
        };
      }
      const verifiedPhotos = current.photos.filter((photo) => photo.uploadStatus === 'VERIFIED');
      const missingPhotoIds = verifiedPhotos.filter((photo) => !photo.mediaUrl).map((photo) => photo.id);
      const resolved = await getPrivatePhotoUrls(missingPhotoIds);
      const photos = current.photos.map((photo) => photo.mediaUrl || !resolved[photo.id]?.url
        ? photo
        : { ...photo, mediaUrl: resolved[photo.id].url });
      if (active) {
        setProperty({ ...current, photos });
        setPhotoErrors(Object.fromEntries(Object.entries(resolved)
          .filter(([, result]) => result.error)
          .map(([photoId, result]) => [photoId, result.error ?? 'Private image could not be loaded.'])));
        setActivePhoto(0);
      }
    }).catch((reason: unknown) => {
      if (active) setError(reason instanceof Error ? reason.message : 'Property details could not be loaded.');
    }).finally(() => {
      if (active) setLoading(false);
    });
    return () => { active = false; };
  }, [propertyId, refreshVersion, photoRetryVersion]);

  if (loading) return <div className="op-page op-details" role="status" aria-label="Loading property details"><Skeleton className="h-56 w-full" /><Skeleton className="h-16 w-full" /><Skeleton className="h-12 w-full" /><Skeleton className="h-48 w-full" /></div>;
  if (error || !property) {
    return (
      <section className="rounded-2xl border border-[#E2E8F0] bg-white p-6 text-center dark:border-[#374151] dark:bg-[#111827]">
        <p role="alert" className="text-sm text-red-600">{error || 'Property details are unavailable.'}</p>
        <button type="button" onClick={() => setRefreshVersion((value) => value + 1)} className="mt-4 inline-flex min-h-10 items-center gap-2 rounded-lg bg-[#047857] px-4 text-sm font-semibold text-white">Retry</button>
      </section>
    );
  }

  const location = property.location;
  const review = property.reviewHistory?.[0];
  const approved = property.approvalStatus === 'APPROVED';
  const verifiedPhotos = property.photos.filter((photo) => photo.uploadStatus === 'VERIFIED');
  const currentPhoto = verifiedPhotos[activePhoto];
  const stepPhoto = (direction: -1 | 1) => {
    setActivePhoto((index) => (index + direction + verifiedPhotos.length) % verifiedPhotos.length);
  };
  const openModule = (section: (typeof moduleLinks)[number]['section']) => {
    if (!approved) return;
    if (section === 'beds') {
      navigate(`/owner/floors-beds/${property.id}`);
    } else if (section === 'settings') {
      navigate(`/owner/properties/${property.id}/edit`);
    } else {
      navigate(`/owner/properties/${property.id}/modules/${section}`);
    }
  };

  return (
    <HomeEntranceContext.Provider value={enteredAt}><section className="op-page op-details mx-auto max-w-3xl space-y-4 pb-20">
      <HomeSection delay={350} className="op-identity overflow-hidden rounded-2xl border border-[#E2E8F0] bg-white dark:border-[#374151] dark:bg-[#111827]">
        <div
          className="op-carousel relative aspect-[16/10] touch-pan-y bg-slate-100 dark:bg-slate-800"
          onTouchStart={(event) => { touchStartX.current = event.touches[0]?.clientX ?? null; }}
          onTouchEnd={(event) => {
            const startX = touchStartX.current;
            const endX = event.changedTouches[0]?.clientX;
            touchStartX.current = null;
            if (startX === null || endX === undefined || Math.abs(endX - startX) < 40 || verifiedPhotos.length < 2) return;
            stepPhoto(endX < startX ? 1 : -1);
          }}
        >
          {currentPhoto?.mediaUrl
            ? <img src={currentPhoto.mediaUrl} alt={`${property.propertyName || 'Property'} photo ${activePhoto + 1}`} className="h-full w-full object-cover" />
            : <div className="grid h-full place-items-center gap-2 p-4 text-center text-sm text-[#64748B]">
              <span>{currentPhoto ? photoErrors[currentPhoto.id] || 'Photo preview is unavailable.' : 'No verified property photos yet.'}</span>
              {currentPhoto && photoErrors[currentPhoto.id] && <button type="button" onClick={() => setPhotoRetryVersion((value) => value + 1)} className="min-h-10 rounded-lg border border-[#047857] px-3 font-semibold text-[#047857]">Retry photo</button>}
            </div>}
          {verifiedPhotos.length > 1 && <>
            <button type="button" onClick={() => stepPhoto(-1)} aria-label="Previous photo" className="absolute left-3 top-1/2 grid h-10 w-10 -translate-y-1/2 place-items-center rounded-full bg-black/55 text-white"><ChevronLeft className="h-5 w-5" /></button>
            <button type="button" onClick={() => stepPhoto(1)} aria-label="Next photo" className="absolute right-3 top-1/2 grid h-10 w-10 -translate-y-1/2 place-items-center rounded-full bg-black/55 text-white"><ChevronRight className="h-5 w-5" /></button>
          </>}
          {verifiedPhotos.length > 0 && <span className="absolute bottom-3 right-3 rounded-full bg-black/65 px-3 py-1 text-xs font-medium text-white">{activePhoto + 1} / {verifiedPhotos.length}</span>}
          {verifiedPhotos.length > 1 && <div className="absolute bottom-3 left-1/2 flex -translate-x-1/2 gap-1.5" aria-label="Photo pagination">
            {verifiedPhotos.map((photo, index) => <button key={photo.id} type="button" onClick={() => setActivePhoto(index)} aria-label={`Show photo ${index + 1}`} aria-current={index === activePhoto} className={`h-2 w-2 rounded-full ${index === activePhoto ? 'bg-white' : 'bg-white/55'}`} />)}
          </div>}
        </div>
        <div className="space-y-2 p-4">
          <div className="flex flex-wrap items-start justify-between gap-2">
            <div className="min-w-0">
              <h2 className="text-xl font-bold"><HomeText>{property.propertyName || 'Draft property'}</HomeText></h2>
              <p className="mt-1 text-sm text-[#64748B]">{property.propertyCategory || 'Category not set'} · {[location?.locality, location?.city].filter(Boolean).join(', ') || 'Location not set'}</p>
            </div>
            <span className={`rounded-full px-3 py-1.5 text-xs font-semibold ${statusStyle(property.approvalStatus)}`}><HomeText>{readablePropertyValue(property.approvalStatus)}</HomeText></span>
          </div>
          <p className="text-xs text-[#64748B]">{property.propertyCode}</p>
        </div>
      </HomeSection>

      <HomeSection delay={500} className="op-detail-actions grid grid-cols-4 gap-2">
        <button type="button" onClick={() => { selectTab('overview'); document.getElementById('op-detail-tabs')?.scrollIntoView({ behavior: window.matchMedia('(prefers-reduced-motion: reduce)').matches ? 'auto' : 'smooth', block: 'start' }); }} className="inline-flex min-h-12 items-center justify-center gap-2 rounded-xl border border-emerald-200 bg-emerald-50 text-sm font-semibold text-emerald-800 dark:border-emerald-900 dark:bg-emerald-950/30 dark:text-emerald-300"><Eye className="h-4 w-4" />View</button>
        {(property.qrStatus === 'READY' || approved) && <button type="button" onClick={() => setQrOpen(true)} className="inline-flex min-h-12 items-center justify-center gap-2 rounded-xl border border-emerald-200 bg-emerald-50 text-sm font-semibold text-emerald-800 dark:border-emerald-900 dark:bg-emerald-950/30 dark:text-emerald-300"><QrCode className="h-4 w-4" />View QR</button>}
        <button type="button" disabled={!['DRAFT', 'CORRECTIONS_REQUIRED', 'APPROVED'].includes(property.approvalStatus)} onClick={() => navigate(`/owner/properties/${property.id}/edit`)} className="inline-flex min-h-12 items-center justify-center gap-2 rounded-xl border border-emerald-200 bg-emerald-50 text-sm font-semibold text-emerald-800 disabled:cursor-not-allowed disabled:opacity-45 dark:border-emerald-900 dark:bg-emerald-950/30 dark:text-emerald-300"><Pencil className="h-4 w-4" />Edit</button>
        <button type="button" disabled={!['DRAFT', 'CORRECTIONS_REQUIRED', 'APPROVED'].includes(property.approvalStatus)} onClick={() => navigate(`/owner/properties?delete=${encodeURIComponent(property.id)}`)} className="inline-flex min-h-12 items-center justify-center gap-2 rounded-xl border border-red-200 bg-red-50 text-sm font-semibold text-red-700 disabled:cursor-not-allowed disabled:opacity-45 dark:border-red-900 dark:bg-red-950/30 dark:text-red-300"><Trash2 className="h-4 w-4" />Delete</button>
      </HomeSection>

      <div className="op-tabs" id="op-detail-tabs" role="tablist" aria-label="Property details">
        {detailTabs.map(([id, label], index) => <button key={id} type="button" role="tab" id={`op-tab-${id}`} aria-selected={selectedTab === id} aria-controls={`op-panel-${id}`} tabIndex={selectedTab === id ? 0 : -1} onClick={() => selectTab(id)} onKeyDown={(event) => {
          const nextIndex = event.key === 'ArrowRight' ? (index + 1) % detailTabs.length : event.key === 'ArrowLeft' ? (index + detailTabs.length - 1) % detailTabs.length : event.key === 'Home' ? 0 : event.key === 'End' ? detailTabs.length - 1 : null;
          if (nextIndex == null) return;
          event.preventDefault(); selectTab(detailTabs[nextIndex][0]); document.getElementById(`op-tab-${detailTabs[nextIndex][0]}`)?.focus();
        }}><HomeText>{label}</HomeText></button>)}
      </div>
      {(review?.reviewReason || review?.correctionNotes) && <section className="rounded-xl border border-amber-200 bg-amber-50 p-4 text-sm text-amber-900 dark:border-amber-900 dark:bg-amber-950/30 dark:text-amber-200">
        <h2 className="font-semibold">Review update</h2>
        {review.reviewReason && <p className="mt-1">{review.reviewReason}</p>}
        {review.correctionNotes && <p className="mt-1">{review.correctionNotes}</p>}
      </section>}

      <div role="tabpanel" id="op-panel-management" aria-labelledby="op-tab-management" hidden={selectedTab !== 'management'} className="op-tab-panel">
      <HomeSection aria-label="Property management modules" className="space-y-2">
        <h2 className="px-1 text-sm font-semibold">Property management</h2>
        {moduleLinks.map(({ title, description, section, icon: Icon }) => (
          <button key={section} type="button" disabled={!approved} onClick={() => openModule(section)} className="flex min-h-[76px] w-full items-center gap-3 rounded-2xl border border-[#E2E8F0] bg-white p-3 text-left disabled:cursor-not-allowed disabled:opacity-65 dark:border-[#374151] dark:bg-[#111827]">
            <span className={`grid h-11 w-11 shrink-0 place-items-center rounded-xl ${approved ? 'bg-[#ECFDF5] text-[#047857] dark:bg-emerald-950/50 dark:text-emerald-300' : 'bg-slate-100 text-slate-500 dark:bg-slate-800'}`}><Icon className="h-5 w-5" /></span>
            <span className="min-w-0 flex-1">
              <strong className="block text-sm"><HomeText>{title}</HomeText></strong>
              <span className="mt-0.5 block text-xs text-[#64748B]">{description}</span>
            </span>
            {approved ? <ChevronRight className="h-5 w-5 shrink-0 text-[#64748B]" /> : <LockKeyhole className="h-4 w-4 shrink-0 text-[#64748B]" aria-label="Locked until approval" />}
          </button>
        ))}
        {!approved && <p className="rounded-lg bg-slate-50 p-3 text-xs text-[#64748B] dark:bg-slate-900">These modules become available after property approval.</p>}
      </HomeSection>

      </div>
      <div role="tabpanel" id="op-panel-overview" aria-labelledby="op-tab-overview" hidden={selectedTab !== 'overview'} className="op-tab-panel">
      <HomeSection id="property-information" className="scroll-mt-4 rounded-2xl border border-[#E2E8F0] bg-white p-4 dark:border-[#374151] dark:bg-[#111827]">
        <h2 className="text-base font-semibold"><HomeText>Property Information</HomeText></h2>
        <dl className="mt-3 grid gap-3 text-sm sm:grid-cols-2">
          <div><dt className="text-xs text-[#64748B]">Contact person</dt><dd>{property.contactPersonName || 'Not provided'}</dd></div>
          <div><dt className="text-xs text-[#64748B]">Primary mobile</dt><dd>{property.primaryMobile || 'Not provided'}</dd></div>
          {property.alternateMobile && <div><dt className="text-xs text-[#64748B]">Alternate mobile</dt><dd>{property.alternateMobile}</dd></div>}
          {property.whatsappContact && <div><dt className="text-xs text-[#64748B]">WhatsApp</dt><dd>{property.whatsappContact}</dd></div>}
          <div><dt className="text-xs text-[#64748B]">Accommodation</dt><dd>{readablePropertyValue(property.accommodationType)}</dd></div>
          {property.establishedYear && <div><dt className="text-xs text-[#64748B]">Established</dt><dd>{property.establishedYear}</dd></div>}
          <div><dt className="text-xs text-[#64748B]">Address</dt><dd>{[location?.buildingDoorNumber, location?.completeAddress, location?.locality, location?.city, location?.state, location?.pinCode].filter(Boolean).join(', ') || 'Not provided'}</dd></div>
          {([['Locality', location?.locality], ['City', location?.city], ['State', location?.state], ['PIN code', location?.pinCode]] as const).map(([label, value]) => <div key={label}><dt>{label}</dt><dd>{value || 'Not provided'}</dd></div>)}
          {location?.landmark && <div><dt className="text-xs text-[#64748B]">Landmark</dt><dd>{location.landmark}</dd></div>}
          <div className={`op-verification ${location?.verificationStatus === 'VERIFIED' ? 'is-confirmed' : ''}`}><dt className="text-xs text-[#64748B]">Location review</dt><dd>{location?.verificationStatus ? readablePropertyValue(location.verificationStatus) : 'Not submitted'}</dd></div>
          <div className={`op-verification ${property.listingStatus === 'PUBLISHED' ? 'is-confirmed' : ''}`}><dt className="text-xs text-[#64748B]">Listing</dt><dd>{readablePropertyValue(property.listingStatus)}</dd></div>
          {property.description && <div className="sm:col-span-2"><dt className="text-xs text-[#64748B]">Description</dt><dd className="mt-1 whitespace-pre-wrap">{property.description}</dd></div>}
        </dl>
        {location?.latitude != null && location.longitude != null && <>
          <p className="mt-4 text-xs text-[#64748B]">Location source: {location.locationSource || 'Not captured'}{location.gpsAccuracyMeters != null ? ` · GPS accuracy ±${Math.round(location.gpsAccuracyMeters)} m` : ''}</p>
          <h3 className="mt-3">Submitted Property Location</h3><div className="mt-3"><PropertyMap observeResize latitude={location.latitude} longitude={location.longitude} onPick={() => undefined} editable={false} /></div>
        </>}
      </HomeSection>

      </div>
      <div role="tabpanel" id="op-panel-facilities" aria-labelledby="op-tab-facilities" hidden={selectedTab !== 'facilities'} className="op-tab-panel">
      <HomeSection className="rounded-2xl border border-[#E2E8F0] bg-white p-4 dark:border-[#374151] dark:bg-[#111827]">
        <h2 className="font-semibold"><HomeText>Facilities</HomeText></h2>
        <OwnerFacilityGrid amenities={property.amenities} options={amenityOptions} />
        {property.food?.foodAvailable && <p className="op-food-available"><Utensils size={16} />Food available</p>}
        {!property.amenities.length && <p className="op-muted">No facilities selected.</p>}
        {property.amenitySettings && Object.keys(property.amenitySettings).length > 0 && <details className="mt-4 rounded-lg border border-[#E2E8F0] p-3 dark:border-[#374151]">
          <summary className="cursor-pointer text-sm font-semibold">Facility settings</summary>
          <div className="mt-3 space-y-3">
            {Object.entries(property.amenitySettings).map(([code, settings]) => (
              <div key={code} className="text-sm">
                <strong>{property.amenities.find((amenity) => amenity.code === code)?.name || code}</strong>
                <dl className="mt-1 grid grid-cols-2 gap-2 text-xs text-[#64748B]">
                  {Object.entries(settings).map(([key, value]) => <div key={key}><dt>{readablePropertyValue(key)}</dt><dd>{readablePropertyValue(value)}</dd></div>)}
                </dl>
              </div>
            ))}
          </div>
        </details>}
        {property.nearbyFacilities && property.nearbyFacilities.length > 0 && <details className="mt-3 rounded-lg border border-[#E2E8F0] p-3 dark:border-[#374151]">
          <summary className="cursor-pointer text-sm font-semibold">Nearby facilities</summary>
          <ul className="mt-2 space-y-1 text-sm text-[#64748B]">{property.nearbyFacilities.map((item) => <li key={item.facilityCode}>{item.facilityName || item.facilityCode}: {item.distanceCode.replaceAll('_', ' ').toLowerCase()}</li>)}</ul>
        </details>}
      </HomeSection>

      </div>
      <div role="tabpanel" id="op-panel-food" aria-labelledby="op-tab-food" hidden={selectedTab !== 'food'} className="op-tab-panel">
      {property.food && <HomeSection className="rounded-2xl border border-[#E2E8F0] bg-white p-4 dark:border-[#374151] dark:bg-[#111827]">
        <h2 className="font-semibold"><HomeText>Food &amp; Mess</HomeText></h2>
        <dl className="mt-3 grid gap-2 text-sm sm:grid-cols-2">
          <div><dt className="text-xs text-[#64748B]">Food availability</dt><dd>{property.food.foodAvailable ? 'Available' : 'Not available'}</dd></div>
          {property.food.foodAvailable && <>
            <div><dt className="text-xs text-[#64748B]">Food type</dt><dd>{property.food.foodType === 'BOTH' ? 'Veg & Non-veg' : readablePropertyValue(property.food.foodType)}</dd></div>
            <div><dt className="text-xs text-[#64748B]">Charges</dt><dd>{readablePropertyValue(property.food.foodChargeMode)}</dd></div>
            <div><dt className="text-xs text-[#64748B]">Meals</dt><dd>{[
              property.food.breakfastAvailable && 'Breakfast',
              property.food.lunchAvailable && 'Lunch',
              property.food.eveningSnacksAvailable && 'Evening snacks',
              property.food.dinnerAvailable && 'Dinner',
            ].filter(Boolean).join(', ') || 'Not specified'}</dd></div>
            <div><dt className="text-xs text-[#64748B]">Other food options</dt><dd>{[
              property.food.foodCarriageAvailable && 'Packed/carried food',
              property.food.selfCookingAvailable && 'Self-cooking',
              property.food.packedBreakfast && 'Packed breakfast',
              property.food.packedLunch && 'Packed lunch',
              property.food.specialDietaryRequests && 'Special dietary requests',
            ].filter(Boolean).join(', ') || 'None specified'}</dd></div>
            {Object.entries(property.food.defaultMealTimings ?? {}).map(([meal, timing]) => <div key={meal}><dt className="text-xs text-[#64748B]">{meal.replaceAll('_', ' ')} timings</dt><dd>{timing.start}–{timing.end}</dd></div>)}
          </>}
        </dl>
      </HomeSection>}

      {property.foodMenu?.length ? <HomeSection className="op-surface"><h2><HomeText>Weekly food menu</HomeText></h2><OwnerWeeklyMenu menu={property.foodMenu} /></HomeSection> : property.food?.foodAvailable ? <p className="op-empty">Weekly menu has not been configured.</p> : null}
      {!property.food && <p className="op-empty">Food settings have not been configured.</p>}
      </div>
      <div role="tabpanel" id="op-panel-timings" aria-labelledby="op-tab-timings" hidden={selectedTab !== 'timings'} className="op-tab-panel">
      {Object.keys(property.food?.defaultMealTimings ?? {}).length > 0 && <HomeSection className="op-surface"><h2><HomeText>Meal timings</HomeText></h2><dl>{Object.entries(property.food?.defaultMealTimings ?? {}).map(([meal, timing]) => <div key={meal}><dt>{readablePropertyValue(meal)}</dt><dd>{timing.start || 'Not set'} - {timing.end || 'Not set'}</dd></div>)}</dl></HomeSection>}
      {property.serviceTimings && property.serviceTimings.length > 0 && <HomeSection className="op-surface">
        <h2><HomeText>Service timings</HomeText></h2>
        <dl className="mt-3 grid gap-2 text-sm sm:grid-cols-2">
          {property.serviceTimings.map((timing) => <div key={timing.serviceCode}><dt className="text-xs text-[#64748B]">{readablePropertyValue(timing.serviceCode)}</dt><dd>{timing.timingMode === 'CUSTOM' ? Object.entries(timing.schedule ?? {}).map(([day, value]) => { const entry = value && typeof value === 'object' ? value as { available?: boolean; start?: string; end?: string } : {}; return `${day}: ${entry.available ? `${entry.start || ''}-${entry.end || ''}` : 'Unavailable'}`; }).join(' · ') : `${readablePropertyValue(timing.timingMode)}${timing.startTime && timing.endTime ? ` · ${timing.startTime}–${timing.endTime}` : ''}`}</dd></div>)}
        </dl>
      </HomeSection>}

      {!property.serviceTimings?.length && !Object.keys(property.food?.defaultMealTimings ?? {}).length && <p className="op-empty">Service timings have not been configured.</p>}
      </div>
      <div role="tabpanel" id="op-panel-rules" aria-labelledby="op-tab-rules" hidden={selectedTab !== 'rules'} className="op-tab-panel">
      {property.rules && <HomeSection className="rounded-2xl border border-[#E2E8F0] bg-white p-4 dark:border-[#374151] dark:bg-[#111827]">
        <h2 className="font-semibold"><HomeText>PG Rules</HomeText></h2>
        <dl className="mt-3 grid gap-2 text-sm sm:grid-cols-2">
          <div><dt className="text-xs text-[#64748B]">Access</dt><dd>{property.rules.fullDayAccess ? '24 hours' : `${property.rules.entryTime ?? 'Not set'}–${property.rules.exitTime ?? 'Not set'}`}</dd></div>
          <div><dt className="text-xs text-[#64748B]">Visitors</dt><dd>{property.rules.visitorPolicy.replaceAll('_', ' ').toLowerCase()}</dd></div>
          <div><dt className="text-xs text-[#64748B]">Overnight guests</dt><dd>{property.rules.overnightGuestPolicy.replaceAll('_', ' ').toLowerCase()}</dd></div>
          <div><dt className="text-xs text-[#64748B]">Outside food</dt><dd>{property.rules.outsideFoodPolicy.replaceAll('_', ' ').toLowerCase()}</dd></div>
          <div><dt className="text-xs text-[#64748B]">Notice period</dt><dd>{property.rules.noticePeriodDays} days</dd></div>
        </dl>
        <dl className="op-rule-details">{Object.entries(property.rules).filter(([key, value]) => value != null && !['fullDayAccess', 'entryTime', 'exitTime', 'visitorPolicy', 'overnightGuestPolicy', 'outsideFoodPolicy', 'noticePeriodDays', 'customRules'].includes(key)).map(([key, value]) => <div key={key}><dt><Shield size={14} />{readablePropertyValue(key)}</dt><dd>{readablePropertyValue(value)}</dd></div>)}</dl>
        {property.rules.customRules.length > 0 && <ul className="mt-3 list-disc space-y-1 pl-5 text-sm text-[#64748B]">{property.rules.customRules.map((rule, index) => <li key={`${index}-${rule.title}`}><strong>{rule.title}</strong>: {rule.description}</li>)}</ul>}
      </HomeSection>}

      {!property.rules && <p className="op-empty">PG rules have not been configured.</p>}
      </div>
      <div role="tabpanel" id="op-panel-history" aria-labelledby="op-tab-history" hidden={selectedTab !== 'history'} className="op-tab-panel">
      {property.reviewHistory && property.reviewHistory.length > 0 && <HomeSection className="rounded-2xl border border-[#E2E8F0] bg-white p-4 dark:border-[#374151] dark:bg-[#111827]">
        <h2 className="font-semibold"><HomeText>Approval History</HomeText></h2>
        <ol className="op-timeline mt-3 space-y-3">
          {property.reviewHistory.map((entry) => <li key={`${entry.submissionVersion}-${entry.submittedAt}`} className="border-l-2 border-[#047857] pl-3 text-sm">
            <strong>Version {entry.submissionVersion} · {readablePropertyValue(entry.reviewStatus)}</strong>
            <p className="text-xs text-[#64748B]">Submitted {new Date(entry.submittedAt).toLocaleString()}{entry.reviewedAt ? ` · Reviewed ${new Date(entry.reviewedAt).toLocaleString()}` : ''}</p>
            {entry.reviewReason && <p>{entry.reviewReason}</p>}{entry.correctionNotes && <p>{entry.correctionNotes}</p>}
          </li>)}
        </ol>
      </HomeSection>}
      {!property.reviewHistory?.length && <p className="op-empty">No approval history is available.</p>}
      </div>
      {property.listingStatus === 'PUBLISHED' && <Link to={`/tenant/explore/${property.id}`} className="inline-flex min-h-11 items-center gap-2 text-sm font-semibold text-[#047857]">View public listing <ChevronRight className="h-4 w-4" /></Link>}
      {qrOpen && <PropertyQrDialog
        propertyId={property.id}
        propertyName={property.propertyName}
        propertyCode={property.propertyCode}
        initialStatus={property.qrStatus}
        propertyCategory={property.propertyCategory}
        city={property.location?.city}
        locality={property.location?.locality}
        canGenerate={false}
        role="owner"
        onUpdated={() => setRefreshVersion((value) => value + 1)}
        onClose={() => setQrOpen(false)}
      />}
    </section></HomeEntranceContext.Provider>
  );
};
