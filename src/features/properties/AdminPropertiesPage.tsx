import { DeletedPropertiesHistory } from './DeletedPropertiesHistory';
import { PropertyInventoryPanel } from './PropertyInventoryPanel';
import React, { useCallback, useEffect, useRef, useState } from 'react';
import { Loader2, MapPin, QrCode, RefreshCw, Search, ShieldCheck } from 'lucide-react';
import { PropertyMap } from './LazyPropertyMap';
import {
  adminPermanentlyDeleteProperty,
  adminArchiveProperty,
  adminRestoreProperty,
  getAdminProperties,
  getAdminPropertyDetails,
  getAdminPropertyFilterFacets,
  getPrivatePhotoUrls,
  PropertyRecord,
  reviewProperty,
} from './propertyApi';
import { PropertyDialog, propertyDialogButton } from './PropertyDialog';
import { PropertyActionDialog, PropertySummary, type PropertyAction } from './PropertyActionDialog';
import { PropertyQrDialog } from './PropertyQrDialog';
import { revisionRequestLabel } from './propertyRevision';

// Statuses the admin list RPC can filter on (includes ARCHIVED for soft-deleted properties).
const ADMIN_STATUS_OPTIONS = [
  'DRAFT',
  'PENDING_APPROVAL',
  'UNDER_REVIEW',
  'CORRECTIONS_REQUIRED',
  'RESUBMITTED',
  'APPROVED',
  'REJECTED',
  'SUSPENDED',
  'ARCHIVED',
] as const;

function formatStatus(value: string): string {
  return value.replaceAll('_', ' ');
}

export const AdminPropertiesPage: React.FC<{ forcedTab?: 'property' | 'location' }> = ({ forcedTab = 'property' }) => {
  const [records, setRecords] = useState<PropertyRecord[]>([]);
  const [cities, setCities] = useState<string[]>([]);
  const [totalCount, setTotalCount] = useState(0);
  const [page, setPage] = useState(0);
  const [status, setStatus] = useState('');
  const [requestType, setRequestType] = useState('');
  const [locationStatus, setLocationStatus] = useState(forcedTab === 'location' ? 'PENDING_VERIFICATION' : '');
  const [city, setCity] = useState('');
  const [category, setCategory] = useState('');
  const [searchText, setSearchText] = useState('');
  const [search, setSearch] = useState('');
  const [afterDate, setAfterDate] = useState('');
  const [beforeDate, setBeforeDate] = useState('');
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState('');
  const [refreshVersion, setRefreshVersion] = useState(0);
  const [selected, setSelected] = useState<PropertyRecord | null>(null);
  const [detailPhotos, setDetailPhotos] = useState<Record<string, string>>({});
  const [detailPhotoErrors, setDetailPhotoErrors] = useState<Record<string, string>>({});
  const [detailLoading, setDetailLoading] = useState(false);
  const [detailLoadedId, setDetailLoadedId] = useState<string | null>(null);
  const [photoRetryVersion, setPhotoRetryVersion] = useState(0);
  const [actionBusy, setActionBusy] = useState(false);
  const [showChangedOnly, setShowChangedOnly] = useState(false);
  const [actionTarget, setActionTarget] = useState<{ property: PropertyRecord; action: PropertyAction } | null>(null);
  const [previewPhoto, setPreviewPhoto] = useState<string | null>(null);
  const [qrTarget, setQrTarget] = useState<PropertyRecord | null>(null);
  const [qrNotice, setQrNotice] = useState('');
  const [inventoryTarget, setInventoryTarget] = useState<string | null>(null);
  const selectionRequest = useRef(0);
  const listRequest = useRef(0);
  const selectedIdRef = useRef<string | null>(null);
  const pageCount = Math.max(1, Math.ceil(totalCount / 20));

  const loadProperties = useCallback(async () => {
    const requestId = ++listRequest.current;
    setLoading(true);
    setError('');
    try {
      const result = await getAdminProperties({
        limit: 20,
        offset: page * 20,
        search,
        status: status || undefined,
        locationStatus: locationStatus || undefined,
        city: city || undefined,
        category: category || undefined,
        requestType: requestType as 'NEW_PROPERTY' | 'PROPERTY_UPDATE' | undefined,
        submittedAfter: afterDate ? new Date(`${afterDate}T00:00:00.000Z`).toISOString() : undefined,
        submittedBefore: beforeDate ? new Date(new Date(`${beforeDate}T00:00:00.000Z`).getTime() + 86400000).toISOString() : undefined,
      });
      if (requestId !== listRequest.current) return;
      setRecords(result.items);
      setActionTarget((current) => {
        if (!current) return current;
        const updated = result.items.find((item) => item.id === current.property.id);
        return updated ? { ...current, property: updated } : current;
      });
      setTotalCount(result.totalCount);
      if (selectedIdRef.current && !result.items.some((property) => property.id === selectedIdRef.current)) {
        selectionRequest.current += 1;
        selectedIdRef.current = null;
        setSelected(null);
        setDetailLoadedId(null);
        setDetailLoading(false);
      }
    } catch (reasonValue) {
      if (requestId === listRequest.current) setError(reasonValue instanceof Error ? reasonValue.message : 'Property approvals could not be loaded.');
    } finally {
      if (requestId === listRequest.current) setLoading(false);
    }
  }, [page, search, status, locationStatus, city, category, requestType, afterDate, beforeDate, refreshVersion]);

  useEffect(() => { void loadProperties(); return () => { listRequest.current += 1; }; }, [loadProperties]);

  useEffect(() => {
    void getAdminPropertyFilterFacets().then((result) => setCities(result.cities)).catch((reasonValue: unknown) => {
      setError(reasonValue instanceof Error ? reasonValue.message : 'Property filter options could not be loaded.');
    });
  }, []);

  useEffect(() => {
    if (!selected) {
      setDetailPhotos({});
      setDetailPhotoErrors({});
      return;
    }
    let active = true;
    setDetailPhotos({});
    setDetailPhotoErrors({});
    const photos = selected.photos.filter((photo) => photo.uploadStatus === 'VERIFIED');
    const photoIds = photos.filter((photo) => !photo.mediaUrl).map((photo) => photo.id);
    void getPrivatePhotoUrls(photoIds).then((resolved) => {
        if (active) {
          setDetailPhotos(Object.fromEntries(photos
            .map((photo) => [photo.id, photo.mediaUrl || resolved[photo.id]?.url])
            .filter((entry): entry is [string, string] => typeof entry[1] === 'string')));
          setDetailPhotoErrors(Object.fromEntries(Object.entries(resolved)
            .filter(([, result]) => result.error)
            .map(([photoId, result]) => [photoId, result.error ?? 'Private image could not be loaded.'])));
        }
      });
    return () => { active = false; };
  }, [selected, photoRetryVersion]);

  const openProperty = async (property: PropertyRecord) => {
    const requestId = ++selectionRequest.current;
    selectedIdRef.current = property.id;
    setSelected(property);
    setDetailLoadedId(null);
    setShowChangedOnly(false);
    setDetailLoading(true);
    setError('');
    try {
      const details = property.revisionId ? await getAdminPropertyDetails(property.id, property.revisionId) : property;
      if (requestId === selectionRequest.current) {
        if (!details) throw new Error('Property details are no longer available.');
        setSelected({ ...details, approvalStatus: property.approvalStatus, archivedAt: property.archivedAt,
          listingStatus: property.listingStatus, publicationStatus: property.publicationStatus,
          qrStatus: property.qrStatus, onboardingEligible: property.onboardingEligible,
          ownerName: property.ownerName, ownerMobile: property.ownerMobile,
          ownerEmail: property.ownerEmail, location: details.location ? { ...details.location,
            verificationStatus: property.location?.verificationStatus ?? details.location.verificationStatus } : property.location });
        setDetailLoadedId(property.id);
      }
    } catch (reasonValue) {
      if (requestId === selectionRequest.current) {
        setError(reasonValue instanceof Error ? reasonValue.message : 'Property details could not be loaded.');
      }
    } finally {
      if (requestId === selectionRequest.current) setDetailLoading(false);
    }
  };

  const closeDetails = () => {
    selectionRequest.current += 1;
    selectedIdRef.current = null;
    setSelected(null);
    setDetailLoadedId(null);
    setDetailLoading(false);
  };

  const applyFilters = (event: React.FormEvent) => {
    event.preventDefault();
    setPage(0);
    setSearch(searchText.trim());
  };

  const performAction = async (notes: string, code: string, confirmed: boolean) => {
    if (!actionTarget) return;
    const { property, action } = actionTarget;
    setActionBusy(true);
    setQrNotice('');
    try {
      if (action === 'DELETE') await adminPermanentlyDeleteProperty(property.id, notes, code, confirmed);
      else if (action === 'RESTORE') await adminRestoreProperty(property.id, notes);
      else if (action === 'ARCHIVE') await adminArchiveProperty(property.id, notes);
      else {
        const result = await reviewProperty(property.id, property.revisionId ?? '', property.submissionVersion, action, notes);
        if (result.qrError) setQrNotice(result.qrError);
      }
      closeDetails();
      setRefreshVersion((value) => value + 1);
    } catch (failure) {
      // Refresh committed database removal even if external cleanup failed.
      if (action === 'DELETE') {
        await loadProperties();
        setRefreshVersion((value) => value + 1);
      }
      throw failure;
    } finally { setActionBusy(false); }
  };

  return (
    <section className="space-y-5 pb-20">
      {qrNotice && <p role="status" className="rounded-xl bg-amber-50 p-3 text-sm text-amber-900 dark:bg-amber-950/30 dark:text-amber-200">{qrNotice}</p>}
      <header className="flex flex-wrap items-start justify-between gap-3">
        <div><p className="text-xs font-semibold uppercase tracking-wide text-[#047857]">Super Admin · AAL2 protected</p><h1 className="mt-1 text-2xl font-bold">All Properties</h1><p className="mt-1 text-sm text-[#64748B]">Review the submitted version and verify its location before publishing.</p></div>
        <button type="button" disabled={loading} onClick={() => setRefreshVersion((value) => value + 1)} className="inline-flex min-h-10 items-center gap-2 rounded-lg border border-[#D1D5DB] px-3 text-sm font-semibold disabled:opacity-50 dark:border-[#4B5563]"><RefreshCw className="h-4 w-4" />Refresh</button>
      </header>

      <DeletedPropertiesHistory refreshVersion={refreshVersion} />

      <form onSubmit={applyFilters} className="grid gap-3 rounded-2xl border border-[#E2E8F0] bg-white p-4 sm:grid-cols-2 lg:grid-cols-4 dark:border-[#374151] dark:bg-[#111827]">
        <label className="text-xs font-semibold">Search
          <span className="mt-1 flex h-10 items-center gap-2 rounded-lg border border-[#D1D5DB] px-2 dark:border-[#4B5563]"><Search className="h-4 w-4 text-slate-400" /><input value={searchText} onChange={(event) => setSearchText(event.target.value)} placeholder="Code, PG, owner, city" className="min-w-0 flex-1 bg-transparent text-sm outline-none" /></span>
        </label>
        <label className="text-xs font-semibold">Property status
          <select value={status} onChange={(event) => { setStatus(event.target.value); setPage(0); }} className="mt-1 h-10 w-full rounded-lg border border-[#D1D5DB] bg-white px-2 text-sm dark:border-[#4B5563] dark:bg-[#1F2937]">
            <option value="">All statuses</option>
            {ADMIN_STATUS_OPTIONS.map((value) => <option key={value} value={value}>{formatStatus(value)}</option>)}
          </select>
        </label>
        <label className="text-xs font-semibold">Request type
          <select value={requestType} onChange={(event) => { setRequestType(event.target.value); setPage(0); }} className="mt-1 h-10 w-full rounded-lg border border-[#D1D5DB] bg-white px-2 text-sm dark:border-[#4B5563] dark:bg-[#1F2937]">
            <option value="">All requests</option>
            <option value="NEW_PROPERTY">New Property Registration</option>
            <option value="PROPERTY_UPDATE">Existing Property Update</option>
          </select>
        </label>
        <label className="text-xs font-semibold">Location status
          <select value={locationStatus} onChange={(event) => { setLocationStatus(event.target.value); setPage(0); }} className="mt-1 h-10 w-full rounded-lg border border-[#D1D5DB] bg-white px-2 text-sm dark:border-[#4B5563] dark:bg-[#1F2937]">
            <option value="">All location statuses</option>
            {['PENDING_VERIFICATION', 'VERIFIED', 'CORRECTIONS_REQUIRED', 'REJECTED', 'REVERIFICATION_REQUIRED'].map((value) => <option key={value} value={value}>{formatStatus(value)}</option>)}
          </select>
        </label>
        <label className="text-xs font-semibold">City
          <select value={city} onChange={(event) => { setCity(event.target.value); setPage(0); }} className="mt-1 h-10 w-full rounded-lg border border-[#D1D5DB] bg-white px-2 text-sm dark:border-[#4B5563] dark:bg-[#1F2937]">
            <option value="">All cities</option>{cities.map((value) => <option key={value}>{value}</option>)}
          </select>
        </label>
        <label className="text-xs font-semibold">Category
          <select value={category} onChange={(event) => { setCategory(event.target.value); setPage(0); }} className="mt-1 h-10 w-full rounded-lg border border-[#D1D5DB] bg-white px-2 text-sm dark:border-[#4B5563] dark:bg-[#1F2937]">
            <option value="">All categories</option><option>Men&apos;s PG</option><option>Women&apos;s PG</option><option>Co-living</option>
          </select>
        </label>
        <label className="text-xs font-semibold">Submitted after
          <input type="date" value={afterDate} onChange={(event) => setAfterDate(event.target.value)} className="mt-1 h-10 w-full rounded-lg border border-[#D1D5DB] bg-white px-2 text-sm dark:border-[#4B5563] dark:bg-[#1F2937]" />
        </label>
        <label className="text-xs font-semibold">Submitted before
          <input type="date" value={beforeDate} onChange={(event) => setBeforeDate(event.target.value)} className="mt-1 h-10 w-full rounded-lg border border-[#D1D5DB] bg-white px-2 text-sm dark:border-[#4B5563] dark:bg-[#1F2937]" />
        </label>
        <button type="submit" className="min-h-10 self-end rounded-lg bg-[#047857] px-4 text-sm font-semibold text-white">Apply filters</button>
      </form>

      {error && <p role="alert" className="rounded-xl border border-red-200 bg-red-50 p-3 text-sm text-red-700 dark:border-red-900 dark:bg-red-950/30 dark:text-red-300">{error}</p>}

      {loading ? (
        <div className="space-y-3" role="status"><div className="h-16 animate-pulse rounded-xl bg-slate-200 dark:bg-slate-800" /><div className="h-16 animate-pulse rounded-xl bg-slate-200 dark:bg-slate-800" /></div>
      ) : records.length === 0 ? (
        <div className="rounded-2xl border border-dashed border-[#CBD5E1] bg-white p-8 text-center dark:border-[#374151] dark:bg-[#111827]"><ShieldCheck className="mx-auto h-8 w-8 text-[#047857]" /><h2 className="mt-3 font-semibold">No properties match</h2><p className="mt-1 text-sm text-[#64748B]">Try different filters or refresh the queue.</p></div>
      ) : (
        <div className="overflow-x-auto rounded-2xl border border-[#E2E8F0] bg-white dark:border-[#374151] dark:bg-[#111827]">
          <table className="w-full min-w-[980px] text-left text-sm">
            <thead className="bg-slate-50 text-xs uppercase text-[#64748B] dark:bg-[#1F2937]"><tr>
              <th className="p-3">Property code / PG</th><th className="p-3">Owner</th><th className="p-3">Request</th><th className="p-3">Category</th><th className="p-3">City / Locality</th><th className="p-3">Photos</th><th className="p-3">Property / Location</th><th className="p-3">Submitted</th><th className="p-3">Actions</th>
            </tr></thead>
            <tbody className="divide-y divide-[#E2E8F0] dark:divide-[#374151]">
              {records.map((property) => <tr key={property.id}>
                <td className="p-3"><strong>{property.propertyCode}</strong><span className="mt-1 block">{property.propertyName}</span></td>
                <td className="p-3"><strong>{property.ownerName}</strong><span className="mt-1 block text-xs text-[#64748B]">{property.ownerMobile}</span></td>
                <td className="p-3"><span className="block">{property.requestType ? revisionRequestLabel(property.requestType) : 'No submission'}</span><span className="mt-1 block text-xs text-[#64748B]">{property.revisionId ? `Revision ${property.submissionVersion}` : 'No submitted revision'}</span></td>
                <td className="p-3">{property.propertyCategory}</td>
                <td className="p-3">{property.location?.city}<span className="mt-1 block text-xs text-[#64748B]">{property.location?.locality}</span></td>
                <td className="p-3">{property.photoCount ?? property.photos.filter((photo) => photo.uploadStatus === 'VERIFIED').length}</td>
                <td className="p-3"><span className="block">{formatStatus(property.approvalStatus)}</span><span className="mt-1 block text-xs text-[#64748B]">{formatStatus(property.location?.verificationStatus ?? 'NOT_SUBMITTED')}</span><span className="mt-1 block text-xs text-[#64748B]">QR: {property.qrStatus === 'PENDING' ? 'Generating' : formatStatus(property.qrStatus ?? 'NOT_GENERATED')}</span></td>
                <td className="p-3 whitespace-nowrap">{property.submittedAt ? new Date(property.submittedAt).toLocaleDateString() : '—'}</td>
                <td className="p-3">
                  <div className="flex flex-wrap gap-2">
                    <button type="button" onClick={() => void openProperty(property)} className="min-h-11 rounded-lg border border-[#047857] px-3 text-xs font-semibold text-[#047857] dark:text-emerald-400">View Property</button>
                    <button type="button" onClick={() => setQrTarget(property)} className="inline-flex min-h-11 items-center gap-1 rounded-lg border px-3 text-xs font-semibold"><QrCode className="h-4 w-4" />{property.qrStatus === 'READY' ? 'View QR' : property.qrStatus === 'FAILED' ? 'Retry QR' : property.qrStatus === 'PENDING' ? 'Generating QR' : property.approvalStatus === 'APPROVED' && property.listingStatus === 'PUBLISHED' && property.publicationStatus === 'PUBLISHED' && !property.archivedAt ? 'Generate QR' : 'QR code'}</button>
                    {property.approvalStatus === 'ARCHIVED' && <button type="button" onClick={() => setActionTarget({ property, action: 'RESTORE' })} className="min-h-11 rounded-lg border px-3 text-xs font-semibold">Restore</button>}
                    {property.approvalStatus !== 'ARCHIVED' && <button type="button" onClick={() => setActionTarget({ property, action: 'ARCHIVE' })} className="min-h-11 rounded-lg border px-3 text-xs font-semibold">Archive</button>}
                    <button type="button" onClick={() => setActionTarget({ property, action: 'DELETE' })} className="min-h-11 rounded-lg border border-red-300 px-3 text-xs font-semibold text-red-700 dark:text-red-400">Permanently delete</button>
                  </div>
                </td>
              </tr>)}
            </tbody>
          </table>
        </div>
      )}

      {!loading && totalCount > 20 && <nav className="flex items-center justify-between" aria-label="Approval pagination">
        <button type="button" disabled={page === 0} onClick={() => setPage((value) => Math.max(0, value - 1))} className="min-h-10 rounded-lg border px-3 text-sm disabled:opacity-50">Previous</button>
        <span className="text-sm text-[#64748B]">Page {page + 1} of {pageCount} · {totalCount} properties</span>
        <button type="button" disabled={page + 1 >= pageCount} onClick={() => setPage((value) => Math.min(pageCount - 1, value + 1))} className="min-h-10 rounded-lg border px-3 text-sm disabled:opacity-50">Next</button>
      </nav>}

      {selected && <PropertyDialog wide title={selected.propertyName || 'Property details'}
        description={selected.propertyCode + ' · ' + formatStatus(selected.approvalStatus) + ' · ' + formatStatus(selected.listingStatus || 'NOT_LISTED')}
        onClose={closeDetails} busy={actionBusy} footer={<button type="button" disabled={actionBusy} onClick={closeDetails} className={propertyDialogButton}>Close</button>}>
          <PropertySummary property={selected} />
          {error && <p role="alert" className="mt-3 rounded-lg bg-red-50 p-3 text-sm text-red-700 dark:bg-red-950/30 dark:text-red-300">{error}</p>}
          {!selected.revisionId && <p className="mt-3 text-sm text-slate-500">No submitted revision. This view shows the available property summary.</p>}
          <div className="mt-5 grid gap-4 lg:grid-cols-2">
            <section className="rounded-xl border border-[#E2E8F0] p-4 dark:border-[#374151]"><h3 className="font-semibold">Owner Information</h3><p className="mt-2 text-sm">{selected.ownerName}</p><p className="text-sm">{selected.ownerMobile}</p><p className="text-sm">{selected.ownerEmail}</p></section>
            <section className="rounded-xl border border-[#E2E8F0] p-4 dark:border-[#374151]"><h3 className="font-semibold">Property Settings</h3><dl className="mt-2 grid gap-2 text-sm sm:grid-cols-2">
              <div><dt className="text-xs text-[#64748B]">Category / accommodation</dt><dd>{selected.propertyCategory || 'Not set'} · {selected.accommodationType || 'Not set'}</dd></div>
              <div><dt className="text-xs text-[#64748B]">Established / managed by</dt><dd>{selected.establishedYear || 'Not set'} · {selected.managedBy || 'Not set'}</dd></div>
              <div><dt className="text-xs text-[#64748B]">Contact person</dt><dd>{selected.contactPersonName || 'Not set'}</dd></div>
              <div><dt className="text-xs text-[#64748B]">Primary mobile</dt><dd>{selected.primaryMobile || 'Not set'}</dd></div>
              <div><dt className="text-xs text-[#64748B]">Alternate mobile</dt><dd>{selected.alternateMobile || 'Not set'}</dd></div>
              <div><dt className="text-xs text-[#64748B]">WhatsApp</dt><dd>{selected.whatsappContact || 'Not set'}</dd></div>
              <div><dt className="text-xs text-[#64748B]">Preferred contact hours</dt><dd>{selected.preferredContactHours || 'Not set'}</dd></div>
              <div><dt className="text-xs text-[#64748B]">Visiting hours</dt><dd>{selected.propertyVisitingHours || 'Not set'}</dd></div>
            </dl><p className="mt-3 whitespace-pre-wrap text-sm">{selected.description || 'No description supplied.'}</p></section>
          </div>
          {selected.revisionComparison && (
            <section className="mt-4 rounded-xl border border-[#E2E8F0] p-4 dark:border-[#374151]">
              <div className="flex flex-wrap items-center justify-between gap-2">
                <h3 className="font-semibold">Revision comparison</h3>
                <label className="flex items-center gap-2 text-xs">
                  <input type="checkbox" checked={showChangedOnly} onChange={(event) => setShowChangedOnly(event.target.checked)} />
                  Show changed sections only
                </label>
              </div>
              <p className="mt-2 text-sm text-[#64748B]">
                {selected.revisionComparison.changedPaths.length
                  ? `Changed sections: ${selected.revisionComparison.changedPaths.join(', ')}`
                  : 'No top-level fields changed.'}
              </p>
              {showChangedOnly && (
                <pre className="mt-3 whitespace-pre-wrap break-all rounded-lg bg-slate-50 p-3 text-xs dark:bg-[#1F2937]">
                  {JSON.stringify(
                    Object.fromEntries(selected.revisionComparison.changedPaths.map((key) => [
                      key,
                      { before: selected.revisionComparison?.baseRevision?.[key] ?? 'Not configured', after: selected.revisionComparison?.submittedRevision[key] ?? 'Not configured' },
                    ])),
                    null,
                    2,
                  )}
                </pre>
              )}
            </section>
          )}
          {detailLoading && <p role="status" className="mt-4 rounded-lg bg-emerald-50 p-3 text-sm text-emerald-800 dark:bg-emerald-950/30 dark:text-emerald-200">Loading submitted property details…</p>}
          <section className="mt-4 rounded-xl border border-[#E2E8F0] p-4 dark:border-[#374151]">
            <h3 className="font-semibold">Address and submitted coordinates</h3>
            <p className="mt-2 text-sm">{selected.location?.completeAddress}, {selected.location?.locality}, {selected.location?.city}, {selected.location?.state} {selected.location?.pinCode}</p>
            <p className="mt-1 text-sm">Door: {selected.location?.buildingDoorNumber || 'Not provided'} · Road access: {formatStatus(selected.location?.roadAccessType || 'NOT_SPECIFIED')}</p>
            <p className="mt-1 text-xs text-[#64748B]">Landmark: {selected.location?.landmark || 'Not provided'} · Source: {selected.location?.locationSource || 'Not set'} · Accuracy: {selected.location?.gpsAccuracyMeters != null ? `±${Math.round(selected.location.gpsAccuracyMeters)} m` : 'Not available'}</p>
            {selected.location?.latitude != null && selected.location.longitude != null && <div className="mt-3">
              <PropertyMap latitude={selected.location.latitude} longitude={selected.location.longitude} onPick={() => undefined} editable={false} />
              <a className="mt-2 inline-flex items-center gap-1 text-sm font-semibold text-[#047857] underline" href={`https://www.google.com/maps/search/?api=1&query=${selected.location.latitude},${selected.location.longitude}`} target="_blank" rel="noreferrer"><MapPin className="h-4 w-4" />Open coordinates in Maps</a>
            </div>}
          </section>
          <section className="mt-4 rounded-xl border border-[#E2E8F0] p-4 dark:border-[#374151]">
            <h3 className="font-semibold">Photographs · {selected.photoCount ?? selected.photos.length}</h3>
            <div className="mt-3 grid grid-cols-2 gap-3 sm:grid-cols-3 lg:grid-cols-4">
              {selected.photos.filter((photo) => photo.uploadStatus === 'VERIFIED').map((photo) => <figure key={photo.id} className="overflow-hidden rounded-lg border border-[#E2E8F0] dark:border-[#374151]">
                {detailPhotos[photo.id] ? <button type="button" aria-label="Preview property photograph" className="block w-full" onClick={() => setPreviewPhoto(detailPhotos[photo.id])}><img src={detailPhotos[photo.id]} alt={`${selected.propertyName} ${photo.isCover ? 'cover photograph' : 'photograph'}`} loading="lazy" onClick={() => setPreviewPhoto(detailPhotos[photo.id])} className="aspect-[4/3] w-full cursor-zoom-in object-cover" /></button> : <div className="grid h-36 place-items-center gap-1 text-center text-xs text-[#64748B]">{detailPhotoErrors[photo.id] || 'Loading private image…'}{detailPhotoErrors[photo.id] && <button type="button" onClick={() => setPhotoRetryVersion((value) => value + 1)} className="font-semibold text-[#047857] underline">Retry image</button>}</div>}
                <figcaption className="p-2 text-xs">{photo.isCover ? 'Cover photograph' : `Photo ${photo.sortOrder + 1}`}</figcaption>
              </figure>)}
            </div>
          </section>
          <div className="mt-4 grid gap-4 lg:grid-cols-2">
            <section className="rounded-xl border border-[#E2E8F0] p-4 dark:border-[#374151]"><h3 className="font-semibold">General and Safety Facilities</h3><div className="mt-2 flex flex-wrap gap-2">{selected.amenities.map((amenity) => <span key={amenity.code} className="rounded-full bg-emerald-50 px-3 py-1 text-xs dark:bg-emerald-950/30">{amenity.name}</span>)}</div></section>
            <section className="rounded-xl border border-[#E2E8F0] p-4 dark:border-[#374151]"><h3 className="font-semibold">Food Facilities</h3><p className="mt-2 text-sm">{selected.food === null ? 'Food settings not configured' : selected.food?.foodAvailable ? 'Food available' : 'Food not available'}</p>{selected.food?.foodAvailable && <p className="mt-1 text-xs text-[#64748B]">{[selected.food.vegetarianAvailable && 'Vegetarian', selected.food.nonVegetarianAvailable && 'Non-vegetarian', selected.food.foodCarriageAvailable && 'Food carriage', selected.food.selfCookingAvailable && 'Self-cooking'].filter(Boolean).join(' · ') || 'No options selected'}</p>}</section>
          </div>
          {selected.nearbyFacilities?.some((facility) => facility.distanceCode !== 'NOT_SPECIFIED') && (
            <section className="mt-4 rounded-xl border border-[#E2E8F0] p-4 dark:border-[#374151]">
              <h3 className="font-semibold">Nearby Facilities</h3>
              <div className="mt-2 grid gap-2 text-sm sm:grid-cols-2">
                {selected.nearbyFacilities.filter((facility) => facility.distanceCode !== 'NOT_SPECIFIED').map((facility) => (
                  <p key={facility.facilityCode}>
                    <strong>{facility.facilityName ?? formatStatus(facility.facilityCode)}</strong>: {formatStatus(facility.distanceCode)}
                  </p>
                ))}
              </div>
            </section>
          )}
          {selected.amenitySettings && Object.keys(selected.amenitySettings).length > 0 && (
            <section className="mt-4 rounded-xl border border-[#E2E8F0] p-4 dark:border-[#374151]">
              <h3 className="font-semibold">Conditional Amenity Settings</h3>
              <div className="mt-2 space-y-2 text-sm">
                {Object.entries(selected.amenitySettings).map(([code, settings]) => (
                  <p key={code}><strong>{formatStatus(code)}</strong>: {Object.entries(settings).map(([key, value]) => `${formatStatus(key)} ${Array.isArray(value) ? value.join(', ') : value}`).join(' · ')}</p>
                ))}
              </div>
            </section>
          )}
          {selected.serviceTimings && selected.serviceTimings.length > 0 && (
            <section className="mt-4 rounded-xl border border-[#E2E8F0] p-4 dark:border-[#374151]">
              <h3 className="font-semibold">Property and Facility Timings</h3>
              <div className="mt-2 grid gap-2 text-sm sm:grid-cols-2">
                {selected.serviceTimings.filter((timing) => timing.timingMode !== 'NOT_APPLICABLE').map((timing) => (
                  <p key={timing.serviceCode}><strong>{formatStatus(timing.serviceCode)}</strong>: {timing.timingMode === 'FIXED_HOURS' ? `${timing.startTime ?? ''}–${timing.endTime ?? ''}` : timing.timingMode === 'CUSTOM' ? Object.entries(timing.schedule ?? {}).map(([day, value]) => { const entry = value && typeof value === 'object' ? value as { available?: boolean; start?: string; end?: string } : {}; return `${day}: ${entry.available ? `${entry.start || ''}-${entry.end || ''}` : 'Unavailable'}`; }).join(' · ') : formatStatus(timing.timingMode)}</p>
                ))}
              </div>
            </section>
          )}
          {selected.foodMenu?.length || selected.rules ? <div className="mt-4 grid gap-4 lg:grid-cols-2">
            <section className="rounded-xl border border-[#E2E8F0] p-4 dark:border-[#374151]">
              <h3 className="font-semibold">Weekly Food Menu</h3>
              {selected.foodMenu?.some((entry) => entry.isAvailable) ? <ul className="mt-2 space-y-2 text-sm">{selected.foodMenu.filter((entry) => entry.isAvailable).map((entry) => <li key={`${entry.dayOfWeek}-${entry.mealType}`}><strong>{['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'][entry.dayOfWeek - 1]} · {entry.mealType}</strong><p className="text-xs text-[#64748B]">{entry.dishes.join(', ') || 'No dish names supplied'}{entry.startTime && entry.endTime ? ` · ${entry.startTime}–${entry.endTime}` : ''}{entry.dietaryType ? ` · ${formatStatus(entry.dietaryType)}` : ''}{entry.description ? ` · ${entry.description}` : ''}{entry.isSpecial ? ' · Special' : ''}</p></li>)}</ul> : <p className="mt-2 text-sm text-[#64748B]">No weekly menu configured.</p>}
            </section>
            <section className="rounded-xl border border-[#E2E8F0] p-4 dark:border-[#374151]">
              <h3 className="font-semibold">House Rules</h3>
              {selected.rules && <div className="mt-2 space-y-1 text-sm">
                <p>Access: {selected.rules.fullDayAccess ? '24 hours' : `${selected.rules.entryTime ?? 'Not set'}–${selected.rules.exitTime ?? 'Not set'}`}</p>
                <p>Visitors: {formatStatus(selected.rules.visitorPolicy)}</p>
                <p>Overnight guests: {formatStatus(selected.rules.overnightGuestPolicy)}</p>
                <p>Outside food: {formatStatus(selected.rules.outsideFoodPolicy)}</p>
                <p>Notice: {selected.rules.noticePeriodDays} days</p>
                <dl className="mt-2 grid gap-2 sm:grid-cols-2">{Object.entries(selected.rules).filter(([key, value]) => !['customRules', 'fullDayAccess', 'entryTime', 'exitTime', 'visitorPolicy', 'overnightGuestPolicy', 'outsideFoodPolicy', 'noticePeriodDays'].includes(key) && value !== null && value !== undefined).map(([key, value]) => <div key={key}><dt className="text-xs text-[#64748B]">{formatStatus(key)}</dt><dd>{typeof value === 'boolean' ? value ? 'Yes' : 'No' : String(value).replaceAll('_', ' ')}</dd></div>)}</dl>
                {selected.rules.customRules.map((rule, index) => <p key={`${index}-${rule.title}`} className="text-xs text-[#64748B]">• <strong>{rule.title}</strong>: {rule.description}</p>)}
              </div>}
            </section>
          </div> : null}
          <section className="my-4 rounded-xl border p-3"><button type="button" onClick={() => setInventoryTarget(inventoryTarget === selected.id ? null : selected.id)} className={propertyDialogButton}>Inspect inventory</button>{inventoryTarget === selected.id && <PropertyInventoryPanel key={selected.id} propertyId={selected.id} readOnly />}</section>
          {selected.reviewHistory?.length ? <section className="mt-4 rounded-xl border border-[#E2E8F0] p-4 dark:border-[#374151]"><h3 className="font-semibold">Submission and Admin Review History</h3><ol className="mt-2 space-y-3">{selected.reviewHistory.map((entry) => <li key={`${entry.submissionVersion}-${entry.submittedAt}`} className="border-l-2 border-[#047857] pl-3 text-sm"><strong>Version {entry.submissionVersion} · {formatStatus(entry.reviewStatus)}</strong><p className="text-xs text-[#64748B]">Submitted {new Date(entry.submittedAt).toLocaleString()}{entry.reviewedAt ? ` · Reviewed ${new Date(entry.reviewedAt).toLocaleString()}` : ''}</p>{entry.reviewReason && <p className="text-xs">Reason: {entry.reviewReason}</p>}{entry.correctionNotes && <p className="text-xs">Corrections: {entry.correctionNotes}</p>}</li>)}</ol></section> : null}
          {selected.statusHistory?.length ? <section className="mt-4 rounded-xl border border-[#E2E8F0] p-4 dark:border-[#374151]"><h3 className="font-semibold">Status Audit</h3><ol className="mt-2 space-y-2">{selected.statusHistory.map((entry, index) => <li key={`${entry.createdAt}-${index}`} className="text-xs">{formatStatus(entry.actionType)} · {new Date(entry.createdAt).toLocaleString()} · {entry.reason || 'No reason supplied'}</li>)}</ol></section> : null}

          <section className="mt-5 border-t border-slate-200 pt-4 dark:border-slate-700">
            <h3 className="font-semibold">Property actions</h3>
            <div className="mt-3 flex flex-wrap gap-2">
              <button type="button" disabled={actionBusy} onClick={() => { setQrTarget(selected); closeDetails(); }} className={propertyDialogButton}><QrCode className="mr-2 inline h-4 w-4" />QR code</button>
              {(['PENDING_APPROVAL','RESUBMITTED','UNDER_REVIEW'].includes(selected.approvalStatus)
                ? ['APPROVE','UNDER_REVIEW','CORRECTIONS_REQUIRED','REJECTED'] as const
                : selected.approvalStatus === 'APPROVED' ? ['SUSPENDED'] as const : []).map((action) =>
                <button key={action} type="button" disabled={detailLoading || actionBusy || !selected.revisionId || detailLoadedId !== selected.id}
                  onClick={() => setActionTarget({ property: selected, action })} className={propertyDialogButton}>{formatStatus(action)}</button>)}
              {selected.approvalStatus === 'ARCHIVED' && <button type="button" disabled={actionBusy} onClick={() => setActionTarget({ property: selected, action: 'RESTORE' })} className={propertyDialogButton}>Restore</button>}
              {selected.approvalStatus !== 'ARCHIVED' && <button type="button" disabled={actionBusy} onClick={() => setActionTarget({ property: selected, action: 'ARCHIVE' })} className={propertyDialogButton}>Archive</button>}
              <button type="button" disabled={actionBusy} onClick={() => setActionTarget({ property: selected, action: 'DELETE' })} className={propertyDialogButton + ' text-red-700 dark:text-red-400'}>Permanently delete</button>
            </div>
          </section>
      </PropertyDialog>}

      {previewPhoto && <PropertyDialog wide title="Property photograph" description={selected?.propertyName || 'Photo preview'} onClose={() => setPreviewPhoto(null)}
        footer={<button type="button" onClick={() => setPreviewPhoto(null)} className={propertyDialogButton}>Close</button>}>
        <img src={previewPhoto} alt="Selected property photograph" className="mx-auto max-h-[65dvh] max-w-full rounded-lg object-contain" />
      </PropertyDialog>}
      {actionTarget && <PropertyActionDialog key={actionTarget.property.id + actionTarget.action} property={actionTarget.property} action={actionTarget.action}
        onClose={() => setActionTarget(null)} onSubmit={performAction} />}
      {qrTarget && <PropertyQrDialog
        propertyId={qrTarget.id}
        propertyName={qrTarget.propertyName}
        propertyCode={qrTarget.propertyCode}
        initialStatus={qrTarget.qrStatus}
        propertyCategory={qrTarget.propertyCategory}
        city={qrTarget.location?.city ?? undefined}
        locality={qrTarget.location?.locality ?? undefined}
        canGenerate={qrTarget.approvalStatus === 'APPROVED'
          && qrTarget.listingStatus === 'PUBLISHED'
          && qrTarget.publicationStatus === 'PUBLISHED'
          && qrTarget.location?.verificationStatus === 'VERIFIED'
          && !qrTarget.archivedAt}
        role="admin"
        onUpdated={() => setRefreshVersion((value) => value + 1)}
        onClose={() => setQrTarget(null)}
      />}
    </section>
  );
};

export const AdminApprovalsPage = AdminPropertiesPage;
