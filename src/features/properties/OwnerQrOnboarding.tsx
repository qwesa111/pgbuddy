import React, { useEffect, useRef, useState } from 'react';
import { QrCode } from 'lucide-react';
import { listOwnerPropertySummaries } from './propertyApi';
import type { PropertyRecord } from './propertyApi';
import { PropertyQrDialog } from './PropertyQrDialog';
import { PropertyDialog, propertyDialogButton } from './PropertyDialog';
import { SafeImage } from '../../components/ui/Primitives';
import { HomeSection, HomeText } from '../../pages/tenant/tenantHomeMotion';
import { Skeleton } from '../../components/ui/AnimationAndSkeleton';
import { onboardingError } from '../onboarding/onboardingApi';

/** The legacy onboarding tab now reads the same owner-authorized permanent QR records. */
export function OwnerQrOnboarding({ selectionOnly = false, initialPropertyId, onClose }: {
  selectionOnly?: boolean;
  initialPropertyId?: string;
  onClose?: () => void;
} = {}) {
  const [records, setRecords] = useState<PropertyRecord[]>([]);
  const [total, setTotal] = useState(0);
  const [page, setPage] = useState(0);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState('');
  const [refresh, setRefresh] = useState(0);
  const [target, setTarget] = useState<PropertyRecord | null>(null);
  const autoOpenedProperty = useRef<string | null>(null);
  useEffect(() => {
    let active = true;
    setLoading(true); setError('');
    const propertyId = initialPropertyId || undefined;
    void listOwnerPropertySummaries({
      limit: propertyId ? 1 : 20,
      offset: propertyId ? 0 : page * 20,
      status: 'APPROVED',
      propertyId,
    }).then((result) => {
      if (active) {
        setRecords(result.items);
        setTotal(result.totalCount);
        const selected = propertyId && autoOpenedProperty.current !== propertyId
          ? result.items.find((property) => property.id === propertyId)
          : undefined;
        if (selected) {
          autoOpenedProperty.current = propertyId ?? null;
          setTarget(selected);
        }
      }
    }).catch((reason: unknown) => {
      if (active) setError(onboardingError(reason));
    }).finally(() => { if (active) setLoading(false); });
    return () => { active = false; };
  }, [page, refresh, initialPropertyId]);
  const eligible = records.filter((property) => property.onboardingEligible);
  return <>
    {selectionOnly ? (
      !target && <PropertyDialog
        title="Select a property"
        description="Choose a PG with an eligible permanent joining QR."
        onClose={() => onClose?.()}
        footer={<button type="button" onClick={() => onClose?.()} className={propertyDialogButton}>Cancel</button>}
      >
        <div className="space-y-3">
          {loading && <div role="status" aria-label="Loading eligible properties"><Skeleton className="h-24 rounded-xl" /></div>}
          {error && <div role="alert"><p>{error}</p><button type="button" onClick={() => setRefresh((value) => value + 1)} className="min-h-11 px-3 underline">Retry</button></div>}
          {!loading && !error && !eligible.length && (
            <p className="rounded-lg border border-dashed p-4 text-sm text-slate-600 dark:text-slate-300">
              {total > 20
                ? 'No eligible properties are available on this page. Check another page.'
                : 'No property is currently eligible for QR onboarding. The property must be approved, published, location verified, and have a ready permanent QR.'}
            </p>
          )}
          {!loading && !error && eligible.map((property) => (
            <button key={property.id} type="button" onClick={() => setTarget(property)}
              className="flex min-h-16 w-full items-center justify-between gap-3 rounded-xl border border-slate-200 p-4 text-left hover:border-emerald-500 dark:border-slate-700">
              <span className="min-w-0"><strong className="block truncate">{property.propertyName || 'Unnamed property'}</strong><small className="block text-slate-500">{property.propertyCode}</small></span>
              <QrCode className="size-5 shrink-0 text-emerald-700 dark:text-emerald-300" />
            </button>
          ))}
          {total > 20 && <nav aria-label="Eligible property pages" className="flex items-center justify-between">
            <button type="button" disabled={loading || page === 0} onClick={() => setPage((value) => value - 1)} className="min-h-11 px-3 disabled:opacity-50">Previous</button>
            <span>{page + 1} / {Math.ceil(total / 20)}</span>
            <button type="button" disabled={loading || (page + 1) * 20 >= total} onClick={() => setPage((value) => value + 1)} className="min-h-11 px-3 disabled:opacity-50">Next</button>
          </nav>}
        </div>
      </PropertyDialog>
    ) : (
      <section className="space-y-3">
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
      </section>
    )}
    {target && <PropertyQrDialog propertyId={target.id} propertyName={target.propertyName} propertyCode={target.propertyCode} propertyCategory={target.propertyCategory} locality={target.location?.locality || undefined} city={target.location?.city || undefined} initialStatus={target.qrStatus} role="owner" canGenerate={false}
      onBack={selectionOnly ? () => setTarget(null) : undefined}
      onClose={() => selectionOnly ? onClose?.() : setTarget(null)} />}
  </>;
}
