import React, { useEffect, useState } from 'react';
import { Link, useParams } from 'react-router-dom';
import {
  ArrowLeft,
  Camera,
  ChevronRight,
  MapPin,
  Settings2,
  Shield,
  Sparkles,
  Utensils,
} from 'lucide-react';
import {
  getOwnerPropertyRevisionStatus,
  listOwnerPropertySummaries,
  PropertyRecord,
  submitProperty,
} from './propertyApi';

const editSections = [
  { title: 'Basic Information', description: 'Name, category, contacts and property details.', section: 'basic', icon: Sparkles },
  { title: 'Location & Address', description: 'Address, map pin and nearby facilities.', section: 'location', icon: MapPin },
  { title: 'Property Photos', description: 'Upload, reorder or update property photographs.', section: 'photos', icon: Camera },
  { title: 'Facilities', description: 'Amenities and their available settings.', section: 'facilities', icon: Settings2 },
  { title: 'Food & Mess', description: 'Food options, timings and weekly menu.', section: 'food', icon: Utensils },
  { title: 'PG Rules', description: 'Access, visitors and house rules.', section: 'rules', icon: Shield },
] as const;

export const OwnerPropertyEditPage: React.FC = () => {
  const { propertyId = '' } = useParams();
  const [property, setProperty] = useState<PropertyRecord | null>(null);
  const [draftRevisionId, setDraftRevisionId] = useState<string | null>(null);
  const [pendingRevisionId, setPendingRevisionId] = useState<string | null>(null);
  const [submitting, setSubmitting] = useState(false);
  const [notice, setNotice] = useState('');
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState('');

  useEffect(() => {
    let active = true;
    setLoading(true);
    setError('');
    void listOwnerPropertySummaries({ limit: 1, offset: 0, propertyId }).then(async (result) => {
      if (!active) return;
      const current = result.items[0];
      if (!current) setError('Property not found or access denied.');
      else {
        setProperty(current);
        const status = await getOwnerPropertyRevisionStatus(propertyId);
        if (active) {
          setDraftRevisionId(status?.draftRevisionId ?? null);
          setPendingRevisionId(status?.pendingRevisionId ?? null);
        }
      }
    }).catch((reason: unknown) => {
      if (active) setError(reason instanceof Error ? reason.message : 'Property could not be loaded.');
    }).finally(() => {
      if (active) setLoading(false);
    });
    return () => { active = false; };
  }, [propertyId]);

  if (loading) return <div className="h-52 animate-pulse rounded-2xl bg-slate-200 dark:bg-slate-800" role="status">Loading property…</div>;
  if (error || !property) return <section className="rounded-2xl border border-red-200 bg-red-50 p-5 text-sm text-red-700 dark:bg-red-950/30"><p role="alert">{error || 'Property details are unavailable.'}</p><Link className="mt-3 inline-flex min-h-10 items-center text-sm font-semibold" to="/owner/properties">Back to My Properties</Link></section>;

  const canEdit = ['DRAFT', 'CORRECTIONS_REQUIRED', 'APPROVED'].includes(property.approvalStatus)
    && !pendingRevisionId;
  const isApproved = property.approvalStatus === 'APPROVED';
  const availableSections = isApproved ? editSections : editSections.slice(0, 3);

  const handleSubmitChanges = async () => {
    setSubmitting(true);
    setError('');
    setNotice('');
    try {
      await submitProperty(property.id);
      setDraftRevisionId(null);
      setPendingRevisionId('submitted');
      setNotice('Changes submitted for admin approval. The approved public version remains unchanged until review completes.');
    } catch (reason) {
      setError(reason instanceof Error ? reason.message : 'Property changes could not be submitted.');
    } finally {
      setSubmitting(false);
    }
  };

  return (
    <section className="mx-auto max-w-3xl space-y-4 pb-20">
      <Link to={`/owner/properties/${property.id}`} className="inline-flex min-h-11 items-center gap-2 text-sm font-semibold text-[#047857]"><ArrowLeft className="h-4 w-4" />Property Details</Link>
      <header className="rounded-2xl border border-[#E2E8F0] bg-white p-4 dark:border-[#374151] dark:bg-[#111827]">
        <p className="text-xs font-semibold uppercase tracking-wide text-[#047857]">Edit property</p>
        <h1 className="mt-1 text-xl font-bold">{property.propertyName || 'Draft property'}</h1>
        <p className="mt-1 text-sm text-[#64748B]">Choose a section to update.</p>
      </header>
      {isApproved && <p className="rounded-xl border border-emerald-200 bg-emerald-50 p-3 text-sm text-emerald-900 dark:border-emerald-900 dark:bg-emerald-950/30 dark:text-emerald-200">Changes will be submitted for admin approval and will not affect your current public listing until approved.</p>}
      {!canEdit && <p role="status" className="rounded-xl border border-amber-200 bg-amber-50 p-3 text-sm text-amber-900 dark:border-amber-900 dark:bg-amber-950/30 dark:text-amber-200">Editing is unavailable while this property is {property.approvalStatus.replaceAll('_', ' ').toLowerCase()}. Pending submissions are frozen until review is complete.</p>}
      {error && <p role="alert" className="rounded-xl border border-red-200 bg-red-50 p-3 text-sm text-red-700">{error}</p>}
      {notice && <p role="status" className="rounded-xl border border-emerald-200 bg-emerald-50 p-3 text-sm text-emerald-900">{notice}</p>}
      {isApproved && draftRevisionId && <button type="button" disabled={submitting} onClick={() => void handleSubmitChanges()} className="min-h-11 rounded-lg bg-[#047857] px-4 text-sm font-semibold text-white disabled:opacity-50">{submitting ? 'Submitting…' : 'Submit Changes for Approval'}</button>}
      {isApproved && <Link to={`/owner/floors-beds/${property.id}`} className="inline-flex min-h-11 items-center rounded-lg border px-4 font-semibold text-emerald-700">Manage Beds (independent of revision review)</Link>}
      <nav aria-label="Property edit sections" className="space-y-2">
        {availableSections.map(({ title, description, section, icon: Icon }) => (
          <Link
            key={section}
            aria-disabled={!canEdit}
            tabIndex={canEdit ? undefined : -1}
            onClick={(event) => { if (!canEdit) event.preventDefault(); }}
            to={isApproved ? `/owner/properties/${property.id}/modules/${section}` : `/owner/properties?edit=${encodeURIComponent(property.id)}&section=${section}`}
            className={`flex min-h-[76px] items-center gap-3 rounded-2xl border border-[#E2E8F0] bg-white p-3 dark:border-[#374151] dark:bg-[#111827] ${canEdit ? 'hover:border-emerald-300' : 'cursor-not-allowed opacity-55'}`}
          >
            <span className="grid h-11 w-11 shrink-0 place-items-center rounded-xl bg-[#ECFDF5] text-[#047857] dark:bg-emerald-950/50 dark:text-emerald-300"><Icon className="h-5 w-5" /></span>
            <span className="min-w-0 flex-1"><strong className="block text-sm">{title}</strong><span className="mt-0.5 block text-xs text-[#64748B]">{description}</span></span>
            <ChevronRight className="h-5 w-5 shrink-0 text-[#64748B]" aria-hidden="true" />
          </Link>
        ))}
      </nav>
    </section>
  );
};
