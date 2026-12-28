import React, { useEffect, useState } from 'react';
import { listOwnerPropertySummaries } from './propertyApi';
import type { PropertyRecord } from './propertyApi';
import { PropertyQrDialog } from './PropertyQrDialog';
import { SafeImage } from '../../components/ui/Primitives';
import { HomeSection, HomeText } from '../../pages/tenant/tenantHomeMotion';
import { Skeleton } from '../../components/ui/AnimationAndSkeleton';
import { onboardingError } from '../onboarding/onboardingApi';

/** The legacy onboarding tab now reads the same owner-authorized permanent QR records. */
export function OwnerQrOnboarding() {
  const [records, setRecords] = useState<PropertyRecord[]>([]);
  const [total, setTotal] = useState(0);
  const [page, setPage] = useState(0);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState('');
  const [refresh, setRefresh] = useState(0);
  const [target, setTarget] = useState<PropertyRecord | null>(null);
  useEffect(() => {
    let active = true;
    setLoading(true); setError('');
    void listOwnerPropertySummaries({ limit: 20, offset: page * 20, status: 'APPROVED' }).then((result) => {
      if (active) { setRecords(result.items); setTotal(result.totalCount); }
    }).catch((reason: unknown) => {
      if (active) setError(onboardingError(reason));
    }).finally(() => { if (active) setLoading(false); });
    return () => { active = false; };
  }, [page, refresh]);
  return <section className="space-y-3">
    {loading && <div role="status" aria-label="Loading PGs"><Skeleton className="h-32 rounded-xl" /></div>}
    {error && <div role="alert"><p>{error}</p><button type="button" onClick={() => setRefresh((value) => value + 1)} className="min-h-11 px-3 underline">Retry</button></div>}
    {!loading && !error && !records.length && <p>No approved PGs available yet.</p>}
    {!loading && !error && records.map((property, index) => <HomeSection key={property.id} delay={Math.min(index, 7) * 65} className="owner-onboarding-qr-card rounded-xl border border-slate-200 bg-white p-3 dark:border-slate-700 dark:bg-slate-900">
      <SafeImage src={property.photos?.find(photo => photo.isCover && photo.uploadStatus === 'VERIFIED')?.mediaUrl || property.photos?.find(photo => photo.uploadStatus === 'VERIFIED')?.mediaUrl || undefined} alt={property.propertyName || 'Property'} fallbackTitle="PG" className="h-16 w-16 rounded-xl object-cover" />
      <div className="min-w-0"><h3 className="font-semibold"><HomeText>{property.propertyName || 'Unnamed property'}</HomeText></h3><p className="text-sm">{[property.location?.locality, property.location?.city].filter(Boolean).join(', ') || 'Location not provided'}</p><small>{property.qrStatus === 'READY' ? 'QR available' : property.qrStatus === 'PENDING' ? 'Preparing QR' : 'QR unavailable'}</small></div>
      <button type="button" onClick={() => setTarget(property)} className="mt-3 min-h-11 rounded-lg border border-emerald-300 px-4 text-sm font-semibold text-emerald-700 dark:text-emerald-300">{property.qrStatus === 'READY' ? 'View QR' : property.qrStatus === 'PENDING' ? 'QR generating' : property.qrStatus === 'FAILED' ? 'QR temporarily unavailable' : 'QR not generated'}</button>
    </HomeSection>)}
    {total > 20 && <nav aria-label="QR properties pagination" className="flex items-center justify-between">
      <button type="button" disabled={loading || page === 0} onClick={() => setPage((value) => value - 1)} className="min-h-11 px-3 disabled:opacity-50">Previous</button>
      <span>{page + 1} / {Math.ceil(total / 20)}</span>
      <button type="button" disabled={loading || (page + 1) * 20 >= total} onClick={() => setPage((value) => value + 1)} className="min-h-11 px-3 disabled:opacity-50">Next</button>
    </nav>}
    {target && <PropertyQrDialog propertyId={target.id} propertyName={target.propertyName} propertyCode={target.propertyCode} propertyCategory={target.propertyCategory} locality={target.location?.locality || undefined} city={target.location?.city || undefined} initialStatus={target.qrStatus} role="owner" canGenerate={false} onClose={() => setTarget(null)} />}
  </section>;
}
