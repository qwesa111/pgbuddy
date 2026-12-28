import React, { useCallback, useEffect, useState } from 'react';
import { AlertTriangle, ChevronLeft, ChevronRight, Eye, Image, MessageSquare, Search, Shield, Trash2, ZoomIn, ZoomOut } from 'lucide-react';
import { getPrivatePhotoUrl } from '../properties/propertyApi';
import {
  deleteAdminReview,
  deleteAdminReviewResponse,
  getAdminReviewCenterAnalytics,
  getAdminReviewCenterDetail,
  getAdminReviewFacilityAnalytics,
  getReviewMediaUrl,
  getAdminReviewSummary,
  listAdminPropertyReviewAnalytics,
  listAdminReviewAudit,
  listAdminReviewCenter,
  listAdminReviewReports,
  listAdminReviewResponses,
  moderateReviewContent,
  resolveReviewReport,
  REVIEW_CATEGORIES,
  type AdminOwnerResponse,
  type AdminPropertyReviewAnalytics,
  type AdminReviewAuditEvent,
  type AdminReviewCenterDetail,
  type AdminReviewCenterItem,
  type AdminReviewCenterSummary,
  type AdminReviewReport,
  type AdminReviewFacilityAnalytics,
  type ReviewCategoryCode,
} from './reviewApi';

const PAGE_SIZE = 25;

const AdminReviewReportsPanel: React.FC<{ onUpdated?: () => void }> = ({ onUpdated }) => {
  const [summary, setSummary] = useState<Record<string, number | null>>({});
  const [reports, setReports] = useState<AdminReviewReport[]>([]);
  const [totalCount, setTotalCount] = useState(0);
  const [status, setStatus] = useState<'OPEN' | 'DISMISSED' | 'ACTIONED' | 'ALL'>('OPEN');
  const [search, setSearch] = useState('');
  const [page, setPage] = useState(0);
  const [reasons, setReasons] = useState<Record<string, string>>({});
  const [reasonCodes, setReasonCodes] = useState<Record<string, string>>({});
  const [mediaUrls, setMediaUrls] = useState<Record<string, string>>({});
  const [loading, setLoading] = useState(true);
  const [busyId, setBusyId] = useState('');
  const [error, setError] = useState('');
  const [notice, setNotice] = useState('');

  const refresh = useCallback(async () => {
    setLoading(true);
    setError('');
    try {
      const [nextSummary, result] = await Promise.all([
        getAdminReviewSummary(),
        listAdminReviewReports({ status, search, limit: PAGE_SIZE, offset: page * PAGE_SIZE }),
      ]);
      setSummary(nextSummary);
      setReports(result.items);
      setTotalCount(result.totalCount);
    } catch (reason) {
      setError(reason instanceof Error ? reason.message : 'The review moderation queue could not be loaded.');
    } finally {
      setLoading(false);
    }
  }, [status, search, page]);

  useEffect(() => { void refresh(); }, [refresh]);

  useEffect(() => {
    let active = true;
    const ids = reports.flatMap((report) => report.media.map((media) => media.id)).filter((id) => !mediaUrls[id]);
    if (ids.length) {
      void Promise.all(ids.map(async (id) => [id, await getReviewMediaUrl(id)] as const))
        .then((entries) => { if (active) setMediaUrls((current) => ({ ...current, ...Object.fromEntries(entries) })); })
        .catch((reason: unknown) => { if (active) setError(reason instanceof Error ? reason.message : 'Reported images could not be loaded.'); });
    }
    return () => { active = false; };
  }, [reports, mediaUrls]);

  const resolve = async (report: AdminReviewReport, resolution: 'DISMISSED' | 'ACTIONED') => {
    const explanation = reasons[report.id]?.trim() ?? '';
    const reasonCode = reasonCodes[report.id] ?? '';
    if (explanation.length < 5 || !reasonCode || busyId) return;
    setBusyId(report.id);
    setError('');
    setNotice('');
    try {
      await resolveReviewReport(report.id, resolution, `${reasonCode}: ${explanation}`);
      setNotice(`Report ${resolution.toLowerCase()}.`);
      await refresh();
      onUpdated?.();
    } catch (reasonError) {
      setError(reasonError instanceof Error ? reasonError.message : 'The report could not be resolved.');
    } finally {
      setBusyId('');
    }
  };

  const moderate = async (report: AdminReviewReport, action: 'RESTRICT' | 'RESTORE') => {
    const explanation = reasons[report.id]?.trim() ?? '';
    const reasonCode = reasonCodes[report.id] ?? '';
    if (explanation.length < 5 || !reasonCode || busyId || !report.targetAvailable) return;
    setBusyId(report.id);
    setError('');
    setNotice('');
    try {
      await moderateReviewContent({
        targetType: report.targetType,
        targetId: report.targetId,
        action,
        reason: `${reasonCode}: ${explanation}`,
      });
      setNotice(`Reported ${report.targetType.toLowerCase()} ${action.toLowerCase()}d.`);
      await refresh();
      onUpdated?.();
    } catch (reasonError) {
      setError(reasonError instanceof Error ? reasonError.message : 'The moderation action could not be completed.');
    } finally {
      setBusyId('');
    }
  };

  const moderateMedia = async (report: AdminReviewReport, mediaId: string, action: 'RESTRICT' | 'RESTORE') => {
    const explanation = reasons[report.id]?.trim() ?? '';
    const reasonCode = reasonCodes[report.id] ?? '';
    if (explanation.length < 5 || !reasonCode || busyId) return;
    setBusyId(report.id);
    setError('');
    try {
      await moderateReviewContent({ targetType: 'MEDIA', targetId: mediaId, action, reason: `${reasonCode}: ${explanation}` });
      setNotice(`Review image ${action.toLowerCase()}d.`);
      await refresh();
      onUpdated?.();
    } catch (reasonError) {
      setError(reasonError instanceof Error ? reasonError.message : 'The image moderation action could not be completed.');
    } finally {
      setBusyId('');
    }
  };

  return (
    <main className="space-y-5">
      <header>
        <p className="text-xs font-semibold uppercase tracking-wide text-[#047857]">AAL2 Super Admin</p>
        <h1 className="text-xl font-bold">Reviews &amp; Ratings Moderation</h1>
        <p className="mt-1 text-sm text-[#64748B]">Review reports and moderate content. Database RPCs enforce active Super Admin and AAL2 authorization.</p>
      </header>
      {error && <p role="alert" className="rounded-xl border border-red-200 bg-red-50 p-3 text-sm text-red-700">{error}</p>}
      {notice && <p role="status" className="rounded-xl border border-emerald-200 bg-emerald-50 p-3 text-sm text-emerald-800">{notice}</p>}
      <section className="grid gap-3 sm:grid-cols-3 lg:grid-cols-6">
        {[
          ['Published reviews', summary.publishedReviews],
          ['Reported reviews', summary.reportedReviews],
          ['Open reports', summary.pendingReports],
          ['Restricted reviews', summary.restrictedReviews],
          ['Resolved reports', summary.resolvedReports],
          ['Average rating', summary.averageRating],
        ].map(([label, value]) => <article key={String(label)} className="rounded-xl border border-[#E2E8F0] bg-white p-3 dark:border-[#374151] dark:bg-[#111827]"><p className="text-xs text-[#64748B]">{label}</p><p className="mt-1 text-lg font-semibold">{value ?? '—'}</p></article>)}
      </section>
      <section className="space-y-3 rounded-xl border border-[#E2E8F0] bg-white p-4 dark:border-[#374151] dark:bg-[#111827]">
        <MobileFilterDrawer title="Report queue filters">
        <div className="flex flex-wrap gap-3">
          <label className="text-sm">Queue
            <select value={status} onChange={(event) => { setStatus(event.target.value as typeof status); setPage(0); }} className="ml-2 min-h-10 rounded-lg border bg-white px-2 dark:bg-[#111827]">
              <option value="OPEN">Open reports</option><option value="ACTIONED">Actioned</option><option value="DISMISSED">Dismissed</option><option value="ALL">All reports</option>
            </select>
          </label>
          <form onSubmit={(event) => { event.preventDefault(); setPage(0); void refresh(); }} className="flex flex-1 gap-2">
            <input value={search} onChange={(event) => setSearch(event.target.value)} placeholder="Search reports" className="min-h-10 min-w-0 flex-1 rounded-lg border px-3 text-sm dark:bg-[#111827]" />
            <button type="submit" className="min-h-10 rounded-lg border px-3 text-sm font-semibold">Search</button>
          </form>
        </div>
        </MobileFilterDrawer>
        {loading ? <p role="status" className="text-sm text-[#64748B]">Loading moderation queue…</p>
          : reports.length === 0 ? <p className="text-sm text-[#64748B]">No reports match this queue.</p>
            : reports.map((report) => <article key={report.id} className="space-y-3 border-t border-[#E2E8F0] pt-4 dark:border-[#374151]">
              <div className="flex flex-wrap justify-between gap-2">
                <div><h2 className="font-semibold">{report.propertyName || 'Property'} · {report.reasonCode.replaceAll('_', ' ')}</h2><p className="text-xs text-[#64748B]">Reported by {report.reporterName} · {new Date(report.createdAt).toLocaleString('en-IN')} · {report.status}</p></div>
                <span className="text-xs">{report.targetAvailable ? `Review: ${report.reviewStatus} · ${report.overallRating}/5` : 'Reported target is no longer available'}</span>
              </div>
              {report.title && <h3 className="font-medium">{report.title}</h3>}
              {report.reviewText && <p className="whitespace-pre-wrap text-sm">{report.reviewText}</p>}
              {report.responseText && <div className="rounded-lg bg-slate-50 p-3 text-sm dark:bg-slate-800"><strong>Owner response · {report.responseStatus}</strong><p>{report.responseText}</p>{report.responseIsCurrentReviewRevision === false && <p className="mt-1 text-xs text-amber-700">This response predates the tenant's latest review edit.</p>}</div>}
              {report.media.length > 0 && <div className="flex flex-wrap gap-3">{report.media.map((media) => <figure key={media.id}>
                {mediaUrls[media.id] ? <img src={mediaUrls[media.id]} alt="Reported review image" className="h-24 w-24 rounded-lg object-cover" /> : <span className="grid h-24 w-24 place-items-center rounded-lg bg-slate-100 text-xs">Loading…</span>}
                {report.status === 'OPEN' && <button type="button" disabled={busyId === report.id || (reasons[report.id]?.trim().length ?? 0) < 5 || !reasonCodes[report.id]} onClick={() => void moderateMedia(report, media.id, media.status === 'RESTRICTED' ? 'RESTORE' : 'RESTRICT')} className="mt-1 text-xs text-red-700 underline disabled:opacity-50">{media.status === 'RESTRICTED' ? 'Restore image' : 'Restrict image'}</button>}
              </figure>)}</div>}
              {report.explanation && <p className="rounded-lg bg-amber-50 p-3 text-sm dark:bg-amber-950/30"><strong>Reporter details:</strong> {report.explanation}</p>}
              <p className="text-xs text-[#64748B]">Verified stay linked: {report.verifiedStay.linked ? 'Yes' : 'No'}{report.verifiedStay.status ? ` · ${report.verifiedStay.status}` : ''}{report.verifiedStay.joiningDate ? ` · Joined ${report.verifiedStay.joiningDate}` : ''}{report.verifiedStay.actualCheckoutDate ? ` · Checked out ${report.verifiedStay.actualCheckoutDate}` : ''}</p>
              {report.status === 'OPEN' && <>
                <div className="grid gap-2 sm:grid-cols-2"><label className="block text-xs font-medium">Structured reason
                  <select value={reasonCodes[report.id] ?? ''} onChange={(event) => setReasonCodes((current) => ({ ...current, [report.id]: event.target.value }))} className="mt-1 min-h-10 w-full rounded-lg border bg-white px-2 text-sm dark:bg-[#111827]"><option value="">Select a reason</option>{MODERATION_REASON_CODES.map(([code, label]) => <option key={code} value={code}>{label}</option>)}</select>
                </label><label className="block text-xs font-medium">Explanation (required)
                  <textarea value={reasons[report.id] ?? ''} onChange={(event) => setReasons((current) => ({ ...current, [report.id]: event.target.value }))} maxLength={1000} rows={2} className="mt-1 w-full rounded-lg border bg-white p-2 text-sm dark:bg-[#111827]" />
                </label></div>
                <div className="flex flex-wrap gap-2">
                  <button type="button" disabled={busyId === report.id || (reasons[report.id]?.trim().length ?? 0) < 5 || !reasonCodes[report.id]} onClick={() => void resolve(report, 'DISMISSED')} className="min-h-10 rounded-lg border px-3 text-sm disabled:opacity-50">Dismiss report</button>
                  <button type="button" disabled={busyId === report.id || (reasons[report.id]?.trim().length ?? 0) < 5 || !reasonCodes[report.id]} onClick={() => void resolve(report, 'ACTIONED')} className="min-h-10 rounded-lg border px-3 text-sm disabled:opacity-50">Mark actioned</button>
                  {report.targetAvailable && <button type="button" disabled={busyId === report.id || (reasons[report.id]?.trim().length ?? 0) < 5 || !reasonCodes[report.id]} onClick={() => void moderate(report, (report.targetType === 'RESPONSE' ? report.responseStatus : report.reviewStatus) === 'RESTRICTED' ? 'RESTORE' : 'RESTRICT')} className="min-h-10 rounded-lg bg-[#047857] px-3 text-sm font-semibold text-white disabled:opacity-50">{(report.targetType === 'RESPONSE' ? report.responseStatus : report.reviewStatus) === 'RESTRICTED' ? 'Restore content' : 'Restrict content'}</button>}
                </div>
              </>}
            </article>)}
        {!loading && totalCount > PAGE_SIZE && <nav className="flex items-center justify-between text-sm" aria-label="Moderation pages">
          <button type="button" disabled={page === 0} onClick={() => setPage((value) => value - 1)} className="min-h-10 rounded-lg border px-3 disabled:opacity-50">Previous</button>
          <span>Page {page + 1} of {Math.ceil(totalCount / PAGE_SIZE)}</span>
          <button type="button" disabled={(page + 1) * PAGE_SIZE >= totalCount} onClick={() => setPage((value) => value + 1)} className="min-h-10 rounded-lg border px-3 disabled:opacity-50">Next</button>
        </nav>}
      </section>
    </main>
  );
};

type CenterTab =
  | 'OVERVIEW'
  | 'REVIEWS'
  | 'PROPERTIES'
  | 'REPORTS'
  | 'RESTRICTED'
  | 'DELETED'
  | 'RESPONSES'
  | 'AUDIT';

type ReviewFilters = {
  search: string;
  propertyId: string;
  ownerId: string;
  state: string;
  city: string;
  locality: string;
  category: string;
  rating: string;
  fromDate: string;
  toDate: string;
  anonymous: string;
  photos: string;
  written: string;
  response: string;
  reported: string;
  sort: 'NEWEST' | 'OLDEST' | 'HIGHEST' | 'LOWEST';
};

const EMPTY_FILTERS: ReviewFilters = {
  search: '',
  propertyId: '',
  ownerId: '',
  state: '',
  city: '',
  locality: '',
  category: '',
  rating: '',
  fromDate: '',
  toDate: '',
  anonymous: '',
  photos: '',
  written: '',
  response: '',
  reported: '',
  sort: 'NEWEST',
};

const PAGE_SIZES = [10, 25, 50] as const;
const MODERATION_REASON_CODES = [
  ['SPAM', 'Spam or promotional content'],
  ['ABUSIVE_LANGUAGE', 'Abusive language'],
  ['HARASSMENT', 'Harassment'],
  ['PERSONAL_INFORMATION', 'Personal information disclosure'],
  ['INAPPROPRIATE_PHOTOS', 'Inappropriate photographs'],
  ['SUSPECTED_FRAUD', 'Fraudulent review'],
  ['UNRELATED_CONTENT', 'Unrelated content'],
  ['OTHER', 'Other'],
] as const;

function indiaDateString(date: Date): string {
  const parts = new Intl.DateTimeFormat('en-CA', {
    timeZone: 'Asia/Kolkata',
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
  }).formatToParts(date);
  const part = (type: string) => parts.find((value) => value.type === type)?.value ?? '';
  return `${part('year')}-${part('month')}-${part('day')}`;
}

function filterPayload(filters: ReviewFilters, status = 'ALL') {
  return {
    propertyId: filters.propertyId || null,
    ownerId: filters.ownerId || null,
    state: filters.state || null,
    city: filters.city || null,
    locality: filters.locality || null,
    category: filters.category || null,
    rating: filters.rating ? Number(filters.rating) : null,
    fromDate: filters.fromDate || null,
    toDate: filters.toDate || null,
    status,
  };
}

function nullableBoolean(value: string): boolean | null {
  if (value === 'true') return true;
  if (value === 'false') return false;
  return null;
}

function reviewStatusForTab(tab: CenterTab): 'ALL' | 'PUBLISHED' | 'RESTRICTED' | 'DELETED' {
  if (tab === 'RESTRICTED') return 'RESTRICTED';
  if (tab === 'DELETED') return 'DELETED';
  return 'ALL';
}

function reviewFilterInput(filters: ReviewFilters) {
  return {
    search: filters.search,
    propertyId: filters.propertyId,
    ownerId: filters.ownerId,
    state: filters.state,
    city: filters.city,
    locality: filters.locality,
    category: filters.category,
    rating: filters.rating ? Number(filters.rating) : null,
    fromDate: filters.fromDate,
    toDate: filters.toDate,
    anonymous: nullableBoolean(filters.anonymous),
    hasPhotos: nullableBoolean(filters.photos),
    hasWritten: nullableBoolean(filters.written),
    hasResponse: nullableBoolean(filters.response),
    reported: nullableBoolean(filters.reported),
    sort: filters.sort,
  };
}

function formattedDate(value: string | null | undefined): string {
  if (!value) return '—';
  const date = new Date(value);
  return Number.isNaN(date.getTime()) ? '—' : date.toLocaleString('en-IN');
}

function formatStatus(value: string): string {
  return value.toLowerCase().replaceAll('_', ' ');
}

function CenterTabs({ value, onChange, summary }: {
  value: CenterTab;
  onChange: (tab: CenterTab) => void;
  summary: AdminReviewCenterSummary | null;
}) {
  const tabs: Array<{ id: CenterTab; label: string; count?: number }> = [
    { id: 'OVERVIEW', label: 'Overview' },
    { id: 'REVIEWS', label: 'All Reviews', count: summary?.totalActiveReviews },
    { id: 'PROPERTIES', label: 'PG Rating Analytics', count: summary?.propertiesWithReviews },
    { id: 'REPORTS', label: 'Reported Reviews', count: summary?.pendingReports },
    { id: 'RESTRICTED', label: 'Restricted', count: summary?.restrictedReviews },
    { id: 'DELETED', label: 'Deleted', count: summary?.deletedReviews },
    { id: 'RESPONSES', label: 'Owner Responses', count: summary?.ownerResponses },
    { id: 'AUDIT', label: 'Moderation History' },
  ];
  return (
    <nav className="flex gap-1 overflow-x-auto border-b border-[#E2E8F0] dark:border-[#374151]" aria-label="Reviews and ratings sections">
      {tabs.map((tab) => (
        <button key={tab.id} type="button" onClick={() => onChange(tab.id)}
          aria-current={value === tab.id ? 'page' : undefined}
          className={`min-h-11 shrink-0 border-b-2 px-3 text-sm font-medium ${value === tab.id
            ? 'border-[#047857] text-[#047857] dark:text-emerald-400'
            : 'border-transparent text-[#64748B] hover:text-[#111827] dark:hover:text-white'}`}>
          {tab.label}{tab.count !== undefined ? <span className="ml-1.5 rounded-full bg-slate-100 px-1.5 py-0.5 text-xs dark:bg-slate-800">{tab.count}</span> : null}
        </button>
      ))}
    </nav>
  );
}

function RatingCircle({ label, average, count, onClick }: {
  label: string;
  average: number | null;
  count: number;
  onClick?: () => void;
}) {
  const value = average ?? 0;
  const color = average === null ? '#94A3B8' : value >= 4 ? '#16A34A' : value >= 3 ? '#EAB308' : value >= 2 ? '#F97316' : '#DC2626';
  return (
    <button type="button" onClick={onClick}
      aria-label={`${label}: ${average === null ? 'No ratings' : `${value.toFixed(1)} out of 5`}, ${count} ratings`}
      className="flex flex-col items-center gap-1 text-center motion-safe:transition-transform motion-safe:hover:scale-105 focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-emerald-600">
      <div className="relative h-16 w-16">
        <svg viewBox="0 0 36 36" className="h-full w-full -rotate-90" aria-hidden="true">
          <circle cx="18" cy="18" r="15.5" fill="none" stroke="#E2E8F0" strokeWidth="3" />
          <circle cx="18" cy="18" r="15.5" fill="none" stroke={color} strokeWidth="3"
            strokeLinecap="round" strokeDasharray="97.39"
            strokeDashoffset={97.39 - (value * 97.39) / 5}
            className="motion-safe:transition-[stroke-dashoffset] motion-safe:duration-700" />
        </svg>
        <span className="absolute inset-0 grid place-items-center text-sm font-bold">
          {average === null ? '—' : value.toFixed(1)}
        </span>
      </div>
      <span className="text-xs font-medium">{label}</span>
      <span className="text-[11px] text-[#64748B]">{count} rating{count === 1 ? '' : 's'}</span>
    </button>
  );
}

function MobileFilterDrawer({ title, children }: { title: string; children: React.ReactNode }) {
  const [open, setOpen] = useState(false);
  const titleId = React.useId();
  useEffect(() => {
    if (!open) return;
    const previousOverflow = document.body.style.overflow;
    const closeOnEscape = (event: KeyboardEvent) => {
      if (event.key === 'Escape') setOpen(false);
    };
    document.body.style.overflow = 'hidden';
    window.addEventListener('keydown', closeOnEscape);
    return () => {
      document.body.style.overflow = previousOverflow;
      window.removeEventListener('keydown', closeOnEscape);
    };
  }, [open]);
  return (
    <>
      <button type="button" aria-expanded={open} aria-controls={titleId}
        onClick={() => setOpen(true)} className="mb-3 min-h-10 rounded-lg border px-3 text-sm sm:hidden">
        Filters
      </button>
      {open && <button type="button" aria-label="Close filters" onClick={() => setOpen(false)}
        className="fixed inset-0 z-40 bg-black/50 sm:hidden" />}
      <div id={titleId} role={open ? 'dialog' : undefined} aria-modal={open || undefined}
        aria-labelledby={`${titleId}-heading`}
        className={open
          ? 'fixed inset-0 z-50 overflow-y-auto bg-white p-4 shadow-xl dark:bg-[#111827] sm:static sm:inset-auto sm:z-auto sm:overflow-visible sm:bg-transparent sm:p-0 sm:shadow-none'
          : 'hidden sm:block'}>
        <div className="mb-4 flex items-center justify-between sm:hidden">
          <h2 id={`${titleId}-heading`} className="font-semibold">{title}</h2>
          <button type="button" onClick={() => setOpen(false)} className="min-h-10 rounded-lg border px-3 text-sm">Close</button>
        </div>
        <div onSubmitCapture={() => setOpen(false)}>{children}</div>
      </div>
    </>
  );
}

function RankingList({ title, items }: {
  title: string;
  items: AdminReviewFacilityAnalytics['highestRatedProperties'];
}) {
  return (
    <article className="rounded-xl border p-4 dark:border-[#374151]">
      <h3 className="font-semibold">{title}</h3>
      {items.length === 0 ? <p className="mt-2 text-sm text-[#64748B]">No PG has the minimum sample of ratings.</p>
        : <ol className="mt-2 space-y-2">{items.map((property, index) => <li key={property.propertyId} className="flex items-center justify-between gap-3 border-t py-2 text-sm dark:border-[#374151]"><span>{index + 1}. {property.propertyName}<span className="block text-xs text-[#64748B]">{property.city || 'City unavailable'} · {property.ratingCount} ratings</span></span><strong>{property.average.toFixed(2)} / 5</strong></li>)}</ol>}
    </article>
  );
}

function ReviewLoadingSkeleton({ label, compact = false }: { label: string; compact?: boolean }) {
  return (
    <div role="status" aria-label={label} className={`space-y-3 ${compact ? 'py-3' : 'py-8'}`}>
      <span className="sr-only">{label}</span>
      {Array.from({ length: compact ? 2 : 4 }, (_, index) => (
        <div key={index} className="space-y-2 rounded-lg border p-3 dark:border-[#374151]">
          <div className="h-4 w-2/5 rounded bg-slate-200 motion-safe:animate-pulse motion-reduce:animate-none dark:bg-slate-700" />
          <div className="h-3 w-4/5 rounded bg-slate-100 motion-safe:animate-pulse motion-reduce:animate-none dark:bg-slate-800" />
        </div>
      ))}
    </div>
  );
}

export const AdminReviewModerationPage: React.FC = () => {
  const [tab, setTab] = useState<CenterTab>('OVERVIEW');
  const [summary, setSummary] = useState<AdminReviewCenterSummary | null>(null);
  const [summaryLoading, setSummaryLoading] = useState(true);
  const [filters, setFilters] = useState<ReviewFilters>(EMPTY_FILTERS);
  const [draftFilters, setDraftFilters] = useState<ReviewFilters>(EMPTY_FILTERS);
  const [analyticsStatus, setAnalyticsStatus] = useState<'ALL' | 'PUBLISHED' | 'RESTRICTED' | 'DELETED'>('ALL');
  const [page, setPage] = useState(0);
  const [pageSize, setPageSize] = useState<number>(25);
  const [rows, setRows] = useState<AdminReviewCenterItem[]>([]);
  const [rowCount, setRowCount] = useState(0);
  const [rowsLoading, setRowsLoading] = useState(false);
  const [propertySearch, setPropertySearch] = useState('');
  const [propertyRows, setPropertyRows] = useState<AdminPropertyReviewAnalytics[]>([]);
  const [propertyCount, setPropertyCount] = useState(0);
  const [selectedProperty, setSelectedProperty] = useState<AdminPropertyReviewAnalytics | null>(null);
  const [propertyReviews, setPropertyReviews] = useState<AdminReviewCenterItem[]>([]);
  const [propertyAuditRows, setPropertyAuditRows] = useState<AdminReviewAuditEvent[]>([]);
  const [propertyAuditCount, setPropertyAuditCount] = useState(0);
  const [propertyAuditPage, setPropertyAuditPage] = useState(0);
  const [propertyAnalyticsLoading, setPropertyAnalyticsLoading] = useState(false);
  const [propertyCoverUrl, setPropertyCoverUrl] = useState('');
  const [selectedCategory, setSelectedCategory] = useState<ReviewCategoryCode | null>(null);
  const [categoryAnalytics, setCategoryAnalytics] = useState<AdminReviewFacilityAnalytics | null>(null);
  const [categoryLoading, setCategoryLoading] = useState(false);
  const [categoryPropertyId, setCategoryPropertyId] = useState('');
  const [categoryCity, setCategoryCity] = useState('');
  const [categoryFromDate, setCategoryFromDate] = useState('');
  const [categoryToDate, setCategoryToDate] = useState('');
  const [minimumPropertyRatings, setMinimumPropertyRatings] = useState(5);
  const [categoryPage, setCategoryPage] = useState(0);
  const [responseRows, setResponseRows] = useState<AdminOwnerResponse[]>([]);
  const [responseCount, setResponseCount] = useState(0);
  const [auditRows, setAuditRows] = useState<AdminReviewAuditEvent[]>([]);
  const [auditCount, setAuditCount] = useState(0);
  const [auditFilters, setAuditFilters] = useState({
    actorId: '',
    action: '',
    targetType: '',
    propertyId: '',
    fromDate: '',
    toDate: '',
    reviewId: '',
  });
  const [secondarySearch, setSecondarySearch] = useState('');
  const [secondaryPage, setSecondaryPage] = useState(0);
  const [detail, setDetail] = useState<AdminReviewCenterDetail | null>(null);
  const [detailLoading, setDetailLoading] = useState(false);
  const [mediaUrls, setMediaUrls] = useState<Record<string, string>>({});
  const [mediaErrors, setMediaErrors] = useState<Record<string, string>>({});
  const [previewMediaId, setPreviewMediaId] = useState('');
  const [previewZoomed, setPreviewZoomed] = useState(false);
  const [previewTouchStart, setPreviewTouchStart] = useState<number | null>(null);
  const [moderationReason, setModerationReason] = useState('');
  const [moderationReasonCode, setModerationReasonCode] = useState('');
  const [rowReasons, setRowReasons] = useState<Record<string, string>>({});
  const [rowReasonCodes, setRowReasonCodes] = useState<Record<string, string>>({});
  const [deleteReason, setDeleteReason] = useState('');
  const [deleteExplanation, setDeleteExplanation] = useState('');
  const [deleteTarget, setDeleteTarget] = useState<AdminReviewCenterItem | null>(null);
  const [deleteConfirmed, setDeleteConfirmed] = useState(false);
  const [deleteResponseTarget, setDeleteResponseTarget] = useState<{ id: string; updatedAt: string } | null>(null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const [notice, setNotice] = useState('');
  const [refreshVersion, setRefreshVersion] = useState(0);

  const refreshCenter = useCallback(() => setRefreshVersion((value) => value + 1), []);

  useEffect(() => {
    let active = true;
    setSummaryLoading(true);
    void getAdminReviewCenterAnalytics(filterPayload(filters, analyticsStatus))
      .then((value) => { if (active) setSummary(value); })
      .catch((reason: unknown) => { if (active) setError(reason instanceof Error ? reason.message : 'Review analytics could not be loaded.'); })
      .finally(() => { if (active) setSummaryLoading(false); });
    return () => { active = false; };
  }, [filters, analyticsStatus, refreshVersion]);

  useEffect(() => {
    if (!['REVIEWS', 'RESTRICTED', 'DELETED'].includes(tab)) return;
    let active = true;
    setRowsLoading(true);
    setError('');
    void listAdminReviewCenter({
      ...reviewFilterInput(filters),
      status: reviewStatusForTab(tab),
      limit: pageSize,
      offset: page * pageSize,
    }).then((result) => {
      if (!active) return;
      setRows(result.items);
      setRowCount(result.totalCount);
    }).catch((reason: unknown) => {
      if (active) setError(reason instanceof Error ? reason.message : 'Reviews could not be loaded.');
    }).finally(() => { if (active) setRowsLoading(false); });
    return () => { active = false; };
  }, [tab, filters, page, pageSize, refreshVersion]);

  useEffect(() => {
    if (tab !== 'PROPERTIES') return;
    let active = true;
    setRowsLoading(true);
    void listAdminPropertyReviewAnalytics({
      search: secondarySearch,
      filters: filterPayload(filters, analyticsStatus),
      limit: pageSize,
      offset: secondaryPage * pageSize,
    }).then((result) => {
      if (!active) return;
      setPropertyRows(result.items);
      setPropertyCount(result.totalCount);
      setSelectedProperty((current) => current
        ? result.items.find((property) => property.propertyId === current.propertyId) ?? current
        : null);
    }).catch((reason: unknown) => {
      if (active) setError(reason instanceof Error ? reason.message : 'Property analytics could not be loaded.');
    }).finally(() => { if (active) setRowsLoading(false); });
    return () => { active = false; };
  }, [tab, secondarySearch, secondaryPage, pageSize, filters, analyticsStatus, refreshVersion]);

  useEffect(() => {
    if (!selectedProperty) return;
    let active = true;
    setPropertyAnalyticsLoading(true);
    setPropertyCoverUrl('');
    void Promise.all([
      listAdminReviewCenter({
        status: analyticsStatus,
        propertyId: selectedProperty.propertyId,
        fromDate: filters.fromDate,
        toDate: filters.toDate,
        rating: filters.rating ? Number(filters.rating) : null,
        limit: 10,
        offset: 0,
      }),
      listAdminReviewAudit({
        propertyId: selectedProperty.propertyId,
        limit: 25,
        offset: propertyAuditPage * 25,
      }),
    ]).then(([reviews, audit]) => {
      if (!active) return;
      setPropertyReviews(reviews.items);
      setPropertyAuditRows(audit.items);
      setPropertyAuditCount(audit.totalCount);
    }).catch((reason: unknown) => {
      if (active) setError(reason instanceof Error ? reason.message : 'Property analytics could not be loaded.');
    }).finally(() => {
      if (active) setPropertyAnalyticsLoading(false);
    });
    if (selectedProperty.coverPhotoId) {
      void getPrivatePhotoUrl(selectedProperty.coverPhotoId)
        .then((url) => { if (active) setPropertyCoverUrl(url); })
        .catch((reason: unknown) => {
          if (active) setError(reason instanceof Error ? reason.message : 'Approved property photograph could not be loaded.');
        });
    }
    return () => { active = false; };
  }, [selectedProperty, propertyAuditPage, filters.fromDate, filters.toDate, filters.rating, analyticsStatus]);

  useEffect(() => {
    if (!selectedCategory) return;
    let active = true;
    setCategoryLoading(true);
    const timeout = window.setTimeout(() => {
      void getAdminReviewFacilityAnalytics({
        categoryCode: selectedCategory,
        filters: {
          ...filterPayload(filters, analyticsStatus),
          propertyId: categoryPropertyId || filters.propertyId || null,
          city: categoryCity || filters.city || null,
          fromDate: categoryFromDate || filters.fromDate || null,
          toDate: categoryToDate || filters.toDate || null,
        },
        minimumPropertyRatings,
        limit: pageSize,
        offset: categoryPage * pageSize,
      }).then((result) => {
        if (active) setCategoryAnalytics(result);
      }).catch((reason: unknown) => {
        if (active) setError(reason instanceof Error ? reason.message : 'Facility analytics could not be loaded.');
      }).finally(() => {
        if (active) setCategoryLoading(false);
      });
    }, 250);
    return () => { active = false; window.clearTimeout(timeout); };
  }, [selectedCategory, filters, categoryPropertyId, categoryCity, categoryFromDate, categoryToDate,
    minimumPropertyRatings, categoryPage, pageSize, analyticsStatus, refreshVersion]);

  useEffect(() => {
    if (tab !== 'RESPONSES') return;
    let active = true;
    setRowsLoading(true);
    void listAdminReviewResponses({
      status: 'ALL',
      search: secondarySearch,
      limit: pageSize,
      offset: secondaryPage * pageSize,
    }).then((result) => {
      if (!active) return;
      setResponseRows(result.items);
      setResponseCount(result.totalCount);
    }).catch((reason: unknown) => {
      if (active) setError(reason instanceof Error ? reason.message : 'Owner responses could not be loaded.');
    }).finally(() => { if (active) setRowsLoading(false); });
    return () => { active = false; };
  }, [tab, secondarySearch, secondaryPage, pageSize, refreshVersion]);

  useEffect(() => {
    if (tab !== 'AUDIT') return;
    let active = true;
    setRowsLoading(true);
    void listAdminReviewAudit({
      ...auditFilters,
      search: secondarySearch,
      limit: pageSize,
      offset: secondaryPage * pageSize,
    }).then((result) => {
      if (!active) return;
      setAuditRows(result.items);
      setAuditCount(result.totalCount);
    }).catch((reason: unknown) => {
      if (active) setError(reason instanceof Error ? reason.message : 'Moderation history could not be loaded.');
    }).finally(() => { if (active) setRowsLoading(false); });
    return () => { active = false; };
  }, [tab, secondarySearch, secondaryPage, pageSize, auditFilters, refreshVersion]);

  useEffect(() => {
    if (!detail) return;
    let active = true;
    setMediaUrls({});
    setMediaErrors({});
    void Promise.all(detail.media.map(async (media) => {
      try {
        const url = await getReviewMediaUrl(media.id);
        return [media.id, url, ''] as const;
      } catch (reason) {
        return [media.id, '', reason instanceof Error ? reason.message : 'Image could not be loaded.'] as const;
      }
    })).then((results) => {
      if (!active) return;
      setMediaUrls(Object.fromEntries(results.filter(([, url]) => Boolean(url)).map(([id, url]) => [id, url])));
      setMediaErrors(Object.fromEntries(results.filter(([, , message]) => Boolean(message)).map(([id, , message]) => [id, message])));
    });
    return () => { active = false; };
  }, [detail]);

  useEffect(() => {
    if (!previewMediaId) return;
    const handleKeyDown = (event: KeyboardEvent) => {
      if (event.key === 'Escape') setPreviewMediaId('');
      if (!detail?.media.length) return;
      const currentIndex = detail.media.findIndex((media) => media.id === previewMediaId);
      if (event.key === 'ArrowRight') setPreviewMediaId(detail.media[(currentIndex + 1) % detail.media.length].id);
      if (event.key === 'ArrowLeft') setPreviewMediaId(detail.media[(currentIndex - 1 + detail.media.length) % detail.media.length].id);
    };
    window.addEventListener('keydown', handleKeyDown);
    return () => window.removeEventListener('keydown', handleKeyDown);
  }, [previewMediaId, detail]);

  useEffect(() => {
    setPreviewZoomed(false);
  }, [previewMediaId]);

  const openDetail = async (reviewId: string) => {
    setDetail(null);
    setDetailLoading(true);
    setError('');
    try {
      setDetail(await getAdminReviewCenterDetail(reviewId));
    } catch (reason) {
      setError(reason instanceof Error ? reason.message : 'Review details could not be loaded.');
    } finally {
      setDetailLoading(false);
    }
  };

  const openPropertyAnalytics = (property: AdminPropertyReviewAnalytics) => {
    setPropertyAuditPage(0);
    setSelectedProperty(property);
  };

  const openCategoryAnalytics = (category: ReviewCategoryCode, propertyId = '') => {
    setCategoryPropertyId(propertyId);
    setCategoryPage(0);
    setSelectedCategory(category);
    setCategoryAnalytics(null);
  };

  const setDatePreset = (preset: string) => {
    const today = indiaDateString(new Date());
    const days = preset === '7' ? 6 : preset === '30' ? 29 : preset === '90' ? 89 : 0;
    const start = new Date(`${today}T00:00:00Z`);
    if (preset === 'month') start.setUTCDate(1);
    else if (days) start.setUTCDate(start.getUTCDate() - days);
    const next = preset === 'all'
      ? { ...draftFilters, fromDate: '', toDate: '' }
      : { ...draftFilters, fromDate: start.toISOString().slice(0, 10), toDate: today };
    setDraftFilters(next);
    setFilters(next);
    setPage(0);
    setSecondaryPage(0);
  };

  const applyFilters = (event: React.FormEvent) => {
    event.preventDefault();
    setFilters({ ...draftFilters });
    setPage(0);
  };

  const clearFilters = () => {
    setDraftFilters(EMPTY_FILTERS);
    setFilters(EMPTY_FILTERS);
    setAnalyticsStatus('ALL');
    setPage(0);
  };

  const moderateSelected = async (targetType: 'REVIEW' | 'RESPONSE', targetId: string, action: 'RESTRICT' | 'RESTORE') => {
    const explanation = moderationReason.trim();
    if (explanation.length < 5 || !moderationReasonCode || busy) return;
    setBusy(true);
    setError('');
    setNotice('');
    try {
      await moderateReviewContent({ targetType, targetId, action, reason: `${moderationReasonCode}: ${explanation}` });
      setModerationReason('');
      setModerationReasonCode('');
      setNotice(`${targetType === 'REVIEW' ? 'Review' : 'Owner response'} ${action.toLowerCase()}d.`);
      refreshCenter();
      if (detail) setDetail(await getAdminReviewCenterDetail(detail.id));
    } catch (reasonError) {
      setError(reasonError instanceof Error ? reasonError.message : 'Moderation could not be completed.');
    } finally {
      setBusy(false);
    }
  };

  const moderateRow = async (review: AdminReviewCenterItem) => {
    const explanation = rowReasons[review.id]?.trim() ?? '';
    const reasonCode = rowReasonCodes[review.id] ?? '';
    if (explanation.length < 5 || !reasonCode || busy) return;
    setBusy(true);
    setError('');
    setNotice('');
    try {
      const action = review.status === 'RESTRICTED' ? 'RESTORE' : 'RESTRICT';
      await moderateReviewContent({ targetType: 'REVIEW', targetId: review.id, action, reason: `${reasonCode}: ${explanation}` });
      setRowReasons((current) => ({ ...current, [review.id]: '' }));
      setRowReasonCodes((current) => ({ ...current, [review.id]: '' }));
      setNotice(`Review ${action.toLowerCase()}d.`);
      refreshCenter();
    } catch (reasonError) {
      setError(reasonError instanceof Error ? reasonError.message : 'Moderation could not be completed.');
    } finally {
      setBusy(false);
    }
  };

  const moderateResponseRow = async (response: AdminOwnerResponse) => {
    const explanation = rowReasons[response.id]?.trim() ?? '';
    const reasonCode = rowReasonCodes[response.id] ?? '';
    if (explanation.length < 5 || !reasonCode || busy) return;
    setBusy(true);
    setError('');
    try {
      const action = response.status === 'RESTRICTED' ? 'RESTORE' : 'RESTRICT';
      await moderateReviewContent({
        targetType: 'RESPONSE',
        targetId: response.id,
        action,
        reason: `${reasonCode}: ${explanation}`,
      });
      setRowReasons((current) => ({ ...current, [response.id]: '' }));
      setRowReasonCodes((current) => ({ ...current, [response.id]: '' }));
      setNotice(`Owner response ${action.toLowerCase()}d.`);
      refreshCenter();
    } catch (reasonError) {
      setError(reasonError instanceof Error ? reasonError.message : 'Response moderation failed.');
    } finally {
      setBusy(false);
    }
  };

  const submitDeletion = async () => {
    if (!deleteTarget || !deleteReason || deleteExplanation.trim().length < 5 || !deleteConfirmed || busy) return;
    setBusy(true);
    setError('');
    setNotice('');
    try {
      await deleteAdminReview({
        reviewId: deleteTarget.id,
        expectedRevision: deleteTarget.revisionNumber,
        reasonCode: deleteReason,
        explanation: deleteExplanation,
        confirm: deleteConfirmed,
      });
      setNotice('Review content was irreversibly deleted. Rating aggregates and new media access were removed.');
      setDeleteTarget(null);
      setDeleteReason('');
      setDeleteExplanation('');
      setDeleteConfirmed(false);
      setDetail(null);
      refreshCenter();
    } catch (reason) {
      setError(reason instanceof Error ? reason.message : 'Review deletion could not be completed.');
    } finally {
      setBusy(false);
    }
  };

  const removeOwnerResponse = async (response: AdminOwnerResponse) => {
    if (busy) return;
    setDeleteResponseTarget({ id: response.id, updatedAt: response.updatedAt });
    setDeleteReason('');
    setDeleteExplanation('');
    setDeleteConfirmed(false);
  };

  const submitResponseDeletion = async () => {
    if (!deleteResponseTarget || !deleteReason || deleteExplanation.trim().length < 5 || !deleteConfirmed || busy) return;
    setBusy(true);
    setError('');
    try {
      await deleteAdminReviewResponse({
        responseId: deleteResponseTarget.id,
        expectedUpdatedAt: deleteResponseTarget.updatedAt,
        reasonCode: deleteReason,
        explanation: deleteExplanation,
        confirm: deleteConfirmed,
      });
      setNotice('Owner response deleted and recorded in moderation history.');
      setDeleteResponseTarget(null);
      setDeleteReason('');
      setDeleteExplanation('');
      setDeleteConfirmed(false);
      refreshCenter();
      if (detail) setDetail(await getAdminReviewCenterDetail(detail.id));
    } catch (reasonError) {
      setError(reasonError instanceof Error ? reasonError.message : 'Owner response deletion failed.');
    } finally {
      setBusy(false);
    }
  };

  const changeTab = (next: CenterTab) => {
    setTab(next);
    setPage(0);
    setSecondaryPage(0);
    setError('');
  };

  const isReviewList = ['REVIEWS', 'RESTRICTED', 'DELETED'].includes(tab);
  return (
    <main className="space-y-5">
      <header className="flex flex-wrap items-start justify-between gap-3">
        <div>
          <p className="text-xs font-semibold uppercase tracking-wide text-[#047857]">AAL2 Super Admin</p>
          <h1 className="text-2xl font-bold">Reviews &amp; Ratings Management</h1>
          <p className="mt-1 text-sm text-[#64748B]">Live moderation, rating analytics and immutable review history.</p>
        </div>
        <button type="button" onClick={refreshCenter} className="min-h-10 rounded-lg border px-3 text-sm font-medium">Refresh data</button>
      </header>
      {error && <div role="alert" className="flex items-start justify-between gap-3 rounded-xl border border-red-200 bg-red-50 p-3 text-sm text-red-700"><span>{error}</span><button type="button" onClick={refreshCenter} className="shrink-0 underline">Retry</button></div>}
      {notice && <p role="status" className="rounded-xl border border-emerald-200 bg-emerald-50 p-3 text-sm text-emerald-800">{notice}</p>}
      <CenterTabs value={tab} onChange={changeTab} summary={summary} />

      {tab === 'OVERVIEW' && (
        <div className="space-y-5">
          {summaryLoading && <ReviewLoadingSkeleton label="Loading live review aggregates" compact />}
          <MobileFilterDrawer title="Analytics filters">
          <form onSubmit={applyFilters} className="space-y-3 rounded-xl border border-[#E2E8F0] bg-white p-4 dark:border-[#374151] dark:bg-[#111827]">
            <div className="flex flex-wrap gap-2" aria-label="Indian business date presets">
              {[['today', 'Today'], ['7', 'Last 7 days'], ['30', 'Last 30 days'], ['90', 'Last 90 days'], ['month', 'This month'], ['all', 'All time']].map(([value, label]) =>
                <button key={value} type="button" onClick={() => setDatePreset(value)} className="min-h-9 rounded-lg border px-3 text-xs">{label}</button>)}
            </div>
            <div className="grid gap-2 sm:grid-cols-2 lg:grid-cols-4">
              {([
                ['propertyId', 'Property ID'], ['ownerId', 'Owner ID'], ['state', 'State'],
                ['city', 'City'], ['locality', 'Locality'],
              ] as Array<[keyof ReviewFilters, string]>).map(([field, label]) => (
                <label key={field} className="text-xs">{label}<input value={draftFilters[field]} onChange={(event) => setDraftFilters((value) => ({ ...value, [field]: event.target.value }))} className="mt-1 min-h-10 w-full rounded-lg border bg-white px-2 text-sm dark:bg-[#111827]" /></label>
              ))}
              <label className="text-xs">Property category<select value={draftFilters.category} onChange={(event) => setDraftFilters((value) => ({ ...value, category: event.target.value }))} className="mt-1 min-h-10 w-full rounded-lg border bg-white px-2 text-sm dark:bg-[#111827]"><option value="">All</option><option>Men&apos;s PG</option><option>Women&apos;s PG</option><option>Co-living</option></select></label>
              <label className="text-xs">Overall rating<select value={draftFilters.rating} onChange={(event) => setDraftFilters((value) => ({ ...value, rating: event.target.value }))} className="mt-1 min-h-10 w-full rounded-lg border bg-white px-2 text-sm dark:bg-[#111827]"><option value="">All ratings</option>{[5, 4, 3, 2, 1].map((value) => <option key={value} value={value}>{value} stars</option>)}</select></label>
              <label className="text-xs">Review status<select value={analyticsStatus} onChange={(event) => setAnalyticsStatus(event.target.value as typeof analyticsStatus)} className="mt-1 min-h-10 w-full rounded-lg border bg-white px-2 text-sm dark:bg-[#111827]"><option value="ALL">All statuses</option><option value="PUBLISHED">Published</option><option value="RESTRICTED">Restricted</option><option value="DELETED">Deleted</option></select></label>
              <label className="text-xs">From date<input type="date" value={draftFilters.fromDate} onChange={(event) => setDraftFilters((value) => ({ ...value, fromDate: event.target.value }))} className="mt-1 min-h-10 w-full rounded-lg border bg-white px-2 text-sm dark:bg-[#111827]" /></label>
              <label className="text-xs">To date<input type="date" value={draftFilters.toDate} onChange={(event) => setDraftFilters((value) => ({ ...value, toDate: event.target.value }))} className="mt-1 min-h-10 w-full rounded-lg border bg-white px-2 text-sm dark:bg-[#111827]" /></label>
            </div>
            <div className="flex flex-wrap justify-end gap-2"><button type="button" onClick={clearFilters} className="min-h-9 rounded-lg border px-3 text-xs">Clear filters</button><button type="submit" className="min-h-9 rounded-lg bg-[#047857] px-3 text-xs font-semibold text-white">Apply to analytics</button></div>
            <p className="text-xs text-[#64748B]">Filtered statistics are shown alongside unfiltered platform-wide totals. Date boundaries use Asia/Kolkata.</p>
          </form>
          </MobileFilterDrawer>
          <section className="grid grid-cols-2 gap-3 md:grid-cols-4">
            {[
              ['Published reviews', summary?.publishedReviews, summary?.platformWide?.publishedReviews],
              ['Filtered average', summary?.averageRating === null || summary?.averageRating === undefined ? '—' : `${summary.averageRating.toFixed(2)} / 5`, summary?.platformWide?.averageRating ?? '—'],
              ['Pending reports', summary?.pendingReports, summary?.platformWide?.pendingReports],
              ['Restricted reviews', summary?.restrictedReviews, summary?.platformWide?.restrictedReviews],
              ['Deleted reviews', summary?.deletedReviews, summary?.platformWide?.deletedReviews],
              ['Owner responses', summary?.ownerResponses, summary?.platformWide?.ownerResponses],
              ['Awaiting response', summary?.reviewsAwaitingResponse, summary?.platformWide?.reviewsAwaitingResponse],
              ['Properties with reviews', summary?.propertiesWithReviews, summary?.platformWide?.propertiesWithReviews],
              ['Properties without reviews', summary?.propertiesWithoutReviews, summary?.platformWide?.propertiesWithoutReviews],
              ['Reviews with photos', summary?.reviewsWithPhotos, summary?.platformWide?.reviewsWithPhotos],
              ['Written reviews', summary?.writtenReviews, summary?.platformWide?.writtenReviews],
              ['Open-reported reviews', summary?.reportedReviews, summary?.platformWide?.reportedReviews],
            ].map(([label, value, platformValue]) => (
              <article key={String(label)} className="rounded-xl border border-[#E2E8F0] bg-white p-3 dark:border-[#374151] dark:bg-[#111827]">
                <p className="text-xs text-[#64748B]">{label}</p><p className="mt-1 text-xl font-bold">{value ?? '—'}</p><p className="mt-1 text-[11px] text-[#64748B]">Platform-wide: {platformValue ?? '—'}</p>
              </article>
            ))}
          </section>
          <section className="grid gap-4 lg:grid-cols-2">
            <article className="rounded-xl border border-[#E2E8F0] bg-white p-4 dark:border-[#374151] dark:bg-[#111827]">
              <h2 className="font-semibold">Published overall rating distribution</h2>
              <p className="mt-1 text-xs text-[#64748B]">Only published, non-deleted reviews contribute. Restricted and deleted reviews are excluded.</p>
              <div className="mt-4 space-y-3">
                {[5, 4, 3, 2, 1].map((stars) => {
                  const count = summary?.ratingDistribution[String(stars)] ?? 0;
                  const total = summary?.publishedRatingCount ?? 0;
                  return <div key={stars} className="grid grid-cols-[2.5rem_1fr_3rem] items-center gap-2 text-sm">
                    <span>{stars} ★</span><div className="h-2 overflow-hidden rounded bg-slate-100 dark:bg-slate-800"><div className="h-full bg-amber-400" style={{ width: `${total ? count * 100 / total : 0}%` }} /></div><span className="text-right text-xs">{count}</span>
                  </div>;
                })}
              </div>
              {!summary?.publishedRatingCount && <p className="mt-3 text-sm text-[#64748B]">No Ratings Yet</p>}
              <p className="mt-3 text-xs text-[#64748B]">Positive {summary?.positiveReviews ?? 0} ({summary?.positivePercentage ?? 0}%) · Neutral {summary?.neutralReviews ?? 0} ({summary?.neutralPercentage ?? 0}%) · Negative {summary?.negativeReviews ?? 0} ({summary?.negativePercentage ?? 0}%)</p>
            </article>
            <article className="rounded-xl border border-[#E2E8F0] bg-white p-4 dark:border-[#374151] dark:bg-[#111827]">
              <h2 className="font-semibold">Facility-wise published ratings</h2>
              <div className="mt-4 grid grid-cols-2 gap-4 sm:grid-cols-4">
                {REVIEW_CATEGORIES.map(({ code, label }) => {
                  const category = summary?.categoryRatings[code];
                  return <RatingCircle key={code} label={label} average={category?.average ?? null} count={category?.count ?? 0} onClick={() => openCategoryAnalytics(code)} />;
                })}
              </div>
            </article>
          </section>
        </div>
      )}

      {isReviewList && (
        <section className="space-y-4 rounded-xl border border-[#E2E8F0] bg-white p-4 dark:border-[#374151] dark:bg-[#111827]">
          <MobileFilterDrawer title="Review filters">
          <form onSubmit={applyFilters} className="space-y-3">
            <div className="flex flex-wrap gap-2">
              <label className="flex min-w-[12rem] flex-1 items-center gap-2 rounded-lg border px-3"><Search className="h-4 w-4 text-[#64748B]" /><span className="sr-only">Search reviews</span><input value={draftFilters.search} onChange={(event) => setDraftFilters((value) => ({ ...value, search: event.target.value }))} placeholder="Search reviews, PG, owner or tenant" className="min-h-10 min-w-0 flex-1 bg-transparent text-sm outline-none" /></label>
              <label className="text-xs">Rating <select value={draftFilters.rating} onChange={(event) => setDraftFilters((value) => ({ ...value, rating: event.target.value }))} className="ml-1 min-h-10 rounded-lg border bg-white px-2 text-sm dark:bg-[#111827]"><option value="">All</option>{[5, 4, 3, 2, 1].map((value) => <option key={value} value={value}>{value} stars</option>)}</select></label>
              <label className="text-xs">Sort <select value={draftFilters.sort} onChange={(event) => setDraftFilters((value) => ({ ...value, sort: event.target.value as ReviewFilters['sort'] }))} className="ml-1 min-h-10 rounded-lg border bg-white px-2 text-sm dark:bg-[#111827]"><option value="NEWEST">Newest</option><option value="OLDEST">Oldest</option><option value="HIGHEST">Highest rated</option><option value="LOWEST">Lowest rated</option></select></label>
              <button type="submit" className="min-h-10 rounded-lg bg-[#047857] px-4 text-sm font-semibold text-white">Apply filters</button>
              <button type="button" onClick={clearFilters} className="min-h-10 rounded-lg border px-3 text-sm">Clear</button>
            </div>
            <details>
              <summary className="cursor-pointer text-sm font-medium text-[#047857]">More filters</summary>
              <div className="mt-3 grid gap-2 sm:grid-cols-2 lg:grid-cols-4">
                {([
                  ['propertyId', 'Property ID'], ['ownerId', 'Owner ID'], ['state', 'State'],
                  ['city', 'City'], ['locality', 'Locality'],
                ] as Array<[keyof ReviewFilters, string]>).map(([field, label]) => (
                  <label key={field} className="text-xs">{label}<input value={draftFilters[field]} onChange={(event) => setDraftFilters((value) => ({ ...value, [field]: event.target.value }))} className="mt-1 min-h-10 w-full rounded-lg border bg-white px-2 text-sm dark:bg-[#111827]" /></label>
                ))}
                <label className="text-xs">PG category<select value={draftFilters.category} onChange={(event) => setDraftFilters((value) => ({ ...value, category: event.target.value }))} className="mt-1 min-h-10 w-full rounded-lg border bg-white px-2 text-sm dark:bg-[#111827]"><option value="">All</option><option>Men&apos;s PG</option><option>Women&apos;s PG</option><option>Co-living</option></select></label>
                {([
                  ['anonymous', 'Anonymous'], ['photos', 'Has photos'], ['written', 'Has written feedback'],
                  ['response', 'Has owner response'], ['reported', 'Has open report'],
                ] as Array<[keyof ReviewFilters, string]>).map(([field, label]) => (
                  <label key={field} className="text-xs">{label}<select value={draftFilters[field]} onChange={(event) => setDraftFilters((value) => ({ ...value, [field]: event.target.value }))} className="mt-1 min-h-10 w-full rounded-lg border bg-white px-2 text-sm dark:bg-[#111827]"><option value="">All</option><option value="true">Yes</option><option value="false">No</option></select></label>
                ))}
                <label className="text-xs">From date<input type="date" value={draftFilters.fromDate} onChange={(event) => setDraftFilters((value) => ({ ...value, fromDate: event.target.value }))} className="mt-1 min-h-10 w-full rounded-lg border bg-white px-2 text-sm dark:bg-[#111827]" /></label>
                <label className="text-xs">To date<input type="date" value={draftFilters.toDate} onChange={(event) => setDraftFilters((value) => ({ ...value, toDate: event.target.value }))} className="mt-1 min-h-10 w-full rounded-lg border bg-white px-2 text-sm dark:bg-[#111827]" /></label>
              </div>
            </details>
          </form>
          </MobileFilterDrawer>
          <div className="flex items-center justify-between text-xs text-[#64748B]"><span>{rowCount} matching reviews</span><label>Page size <select value={pageSize} onChange={(event) => { setPageSize(Number(event.target.value)); setPage(0); }} className="ml-1 min-h-8 rounded border bg-white px-1 dark:bg-[#111827]">{PAGE_SIZES.map((size) => <option key={size}>{size}</option>)}</select></label></div>
          {rowsLoading ? <ReviewLoadingSkeleton label="Loading reviews" />
            : rows.length === 0 ? <p className="py-8 text-center text-sm text-[#64748B]">No reviews match these filters.</p>
              : <div className="space-y-3">
                {rows.map((review) => <article key={review.id} className="rounded-lg border border-[#E2E8F0] p-3 dark:border-[#374151]">
                  <div className="flex flex-wrap items-start justify-between gap-3">
                    <div className="min-w-0">
                      <h2 className="font-semibold">{review.propertyName || 'Property'} <span className="text-xs font-normal text-[#64748B]">· {review.propertyCode}</span></h2>
                      <p className="mt-1 text-xs text-[#64748B]">{review.ownerName || 'Unknown owner'} · {review.tenantName || 'Tenant'}{review.isAnonymous ? ' · Anonymous' : ''} · {formattedDate(review.createdAt)}</p>
                      <p className="mt-1 text-sm"><strong>{review.overallRating}/5 ★</strong> · {formatStatus(review.status)} · {review.categoryCount} categories · {review.photoCount} photos · {review.helpfulCount} helpful · {review.reportCount} reports</p>
                      {review.title && <p className="mt-1 font-medium">{review.title}</p>}
                      {review.reviewText && <p className="mt-1 line-clamp-2 whitespace-pre-wrap text-sm text-[#475569] dark:text-slate-300">{review.reviewText}</p>}
                    </div>
                    <div className="flex shrink-0 flex-wrap gap-2">
                      <button type="button" onClick={() => void openDetail(review.id)} className="inline-flex min-h-10 items-center gap-1 rounded-lg border px-3 text-sm"><Eye className="h-4 w-4" />View</button>
                      {review.status !== 'DELETED' && <button type="button" onClick={() => { setDeleteTarget(review); setDeleteReason(''); setDeleteExplanation(''); setDeleteConfirmed(false); }} className="inline-flex min-h-10 items-center gap-1 rounded-lg border border-red-200 px-3 text-sm text-red-700"><Trash2 className="h-4 w-4" />Delete</button>}
                    </div>
                  </div>
                  {review.status !== 'DELETED' && <div className="mt-3 flex flex-wrap items-center gap-2">
                    <label className="min-w-[12rem] flex-1 text-xs">Reason<select aria-label={`Moderation reason code for ${review.id}`} value={rowReasonCodes[review.id] ?? ''} onChange={(event) => setRowReasonCodes((current) => ({ ...current, [review.id]: event.target.value }))} className="mt-1 min-h-9 w-full rounded-lg border px-2 text-sm dark:bg-[#111827]"><option value="">Select a reason</option>{MODERATION_REASON_CODES.map(([code, label]) => <option key={code} value={code}>{label}</option>)}</select></label>
                    <label className="min-w-[12rem] flex-1 text-xs">Explanation<textarea value={rowReasons[review.id] ?? ''} onChange={(event) => setRowReasons((current) => ({ ...current, [review.id]: event.target.value }))} placeholder="Explain the moderation decision" maxLength={1000} rows={1} className="mt-1 min-h-9 w-full rounded-lg border px-2 py-1 text-sm dark:bg-[#111827]" /></label>
                    <button type="button" disabled={busy || (rowReasons[review.id]?.trim().length ?? 0) < 5 || !rowReasonCodes[review.id]} onClick={() => void moderateRow(review)} className="min-h-9 rounded-lg bg-[#047857] px-3 text-xs font-semibold text-white disabled:opacity-50">{review.status === 'RESTRICTED' ? 'Restore' : 'Restrict'}</button>
                  </div>}
                </article>)}
              </div>}
          {!rowsLoading && rowCount > pageSize && <nav className="flex items-center justify-between" aria-label="Review pages"><button type="button" disabled={page === 0} onClick={() => setPage((value) => value - 1)} className="inline-flex min-h-10 items-center gap-1 rounded-lg border px-3 text-sm disabled:opacity-50"><ChevronLeft className="h-4 w-4" />Previous</button><span className="text-sm">Page {page + 1} of {Math.ceil(rowCount / pageSize)}</span><button type="button" disabled={(page + 1) * pageSize >= rowCount} onClick={() => setPage((value) => value + 1)} className="inline-flex min-h-10 items-center gap-1 rounded-lg border px-3 text-sm disabled:opacity-50">Next<ChevronRight className="h-4 w-4" /></button></nav>}
        </section>
      )}

      {tab === 'PROPERTIES' && (
        <section className="space-y-4 rounded-xl border border-[#E2E8F0] bg-white p-4 dark:border-[#374151] dark:bg-[#111827]">
          <div className="flex flex-wrap gap-2"><label className="flex min-w-[12rem] flex-1 items-center gap-2 rounded-lg border px-3"><Search className="h-4 w-4 text-[#64748B]" /><span className="sr-only">Search properties</span><input value={propertySearch} onChange={(event) => { setPropertySearch(event.target.value); setSecondarySearch(event.target.value); setSecondaryPage(0); }} placeholder="Search PG, owner, city or locality" className="min-h-10 min-w-0 flex-1 bg-transparent text-sm outline-none" /></label></div>
          <p className="text-xs text-[#64748B]">Ratings and category averages use published reviews only. Missing category ratings are excluded, not counted as zero.</p>
          {rowsLoading ? <ReviewLoadingSkeleton label="Loading property analytics" />
            : propertyRows.length === 0 ? <p className="py-8 text-center text-sm text-[#64748B]">No properties match this search.</p>
              : <div className="grid gap-3 xl:grid-cols-2">{propertyRows.map((property) => <article key={property.propertyId} className="space-y-3 rounded-lg border border-[#E2E8F0] p-4 dark:border-[#374151]">
                <div className="flex flex-wrap items-start justify-between gap-2"><div><h2 className="font-semibold">{property.propertyName}</h2><p className="text-xs text-[#64748B]">{property.propertyCode} · {property.ownerName || 'Owner'} · {[property.city, property.locality].filter(Boolean).join(', ') || 'Location unavailable'}</p></div><p className="text-right text-sm font-semibold">{property.overallAverage === null ? 'No Ratings Yet' : `${property.overallAverage.toFixed(2)} / 5`}<br /><span className="text-xs font-normal text-[#64748B]">{property.publishedCount} published reviews</span></p></div>
                <div className="grid grid-cols-2 gap-3 sm:grid-cols-4">{REVIEW_CATEGORIES.map(({ code, label }) => { const category = property.categoryAverages[code]; return <RatingCircle key={code} label={label} average={category?.average ?? null} count={category?.count ?? 0} onClick={() => openCategoryAnalytics(code, property.propertyId)} />; })}</div>
                <p className="text-xs text-[#64748B]">Pending reports: {property.pendingReports} · Owner response rate: {property.responseRate === null ? '—' : `${property.responseRate}%`} · Last review: {formattedDate(property.lastReviewAt)}</p>
                <div className="flex flex-wrap gap-2"><button type="button" onClick={() => openPropertyAnalytics(property)} className="min-h-9 rounded-lg bg-[#047857] px-3 text-xs font-semibold text-white">View Analytics</button><button type="button" onClick={() => { const next = { ...filters, propertyId: property.propertyId }; setDraftFilters(next); setFilters(next); setPage(0); setTab('REVIEWS'); }} className="min-h-9 rounded-lg border px-3 text-xs font-semibold">View reviews</button></div>
              </article>)}</div>}
          {!rowsLoading && propertyCount > pageSize && <nav className="flex items-center justify-between"><button type="button" disabled={secondaryPage === 0} onClick={() => setSecondaryPage((value) => value - 1)} className="min-h-10 rounded-lg border px-3 text-sm disabled:opacity-50">Previous</button><span className="text-sm">Page {secondaryPage + 1} of {Math.ceil(propertyCount / pageSize)}</span><button type="button" disabled={(secondaryPage + 1) * pageSize >= propertyCount} onClick={() => setSecondaryPage((value) => value + 1)} className="min-h-10 rounded-lg border px-3 text-sm disabled:opacity-50">Next</button></nav>}
        </section>
      )}

      {tab === 'REPORTS' && <AdminReviewReportsPanel onUpdated={refreshCenter} />}

      {tab === 'RESPONSES' && (
        <section className="space-y-3 rounded-xl border border-[#E2E8F0] bg-white p-4 dark:border-[#374151] dark:bg-[#111827]">
          <label className="flex items-center gap-2 rounded-lg border px-3"><Search className="h-4 w-4 text-[#64748B]" /><span className="sr-only">Search owner responses</span><input value={secondarySearch} onChange={(event) => { setSecondarySearch(event.target.value); setSecondaryPage(0); }} placeholder="Search PG, owner or response" className="min-h-10 min-w-0 flex-1 bg-transparent text-sm outline-none" /></label>
          {rowsLoading ? <ReviewLoadingSkeleton label="Loading owner responses" /> : responseRows.length === 0 ? <p className="py-8 text-center text-sm text-[#64748B]">No owner responses found.</p> : responseRows.map((response) => <article key={response.id} className="space-y-2 border-t border-[#E2E8F0] pt-3 dark:border-[#374151]">
            <div className="flex flex-wrap justify-between gap-2"><div><h2 className="font-semibold">{response.propertyName} · {response.propertyCode}</h2><p className="text-xs text-[#64748B]">{response.ownerName || 'Owner'} · Linked review {response.overallRating}/5 · {formatStatus(response.status)} · {formattedDate(response.updatedAt)}</p></div><span className="text-xs">{response.reportCount} report(s)</span></div>
            <p className="whitespace-pre-wrap text-sm">{response.responseText || '(Response text removed)'}</p>
            {!response.isCurrentReviewRevision && <p className="text-xs text-amber-700">Response refers to review revision {response.reviewRevisionNumber}; current review revision is {response.currentReviewRevision}.</p>}
            <div className="flex flex-wrap gap-2">
              <button type="button" onClick={() => void openDetail(response.reviewId)} className="min-h-9 rounded-lg border px-3 text-xs">View linked review</button>
              {response.status !== 'DELETED' && <>
                <label className="text-xs">Reason<select value={rowReasonCodes[response.id] ?? ''} onChange={(event) => setRowReasonCodes((current) => ({ ...current, [response.id]: event.target.value }))} className="mt-1 min-h-9 rounded-lg border px-2 text-sm dark:bg-[#111827]"><option value="">Select</option>{MODERATION_REASON_CODES.map(([code, label]) => <option key={code} value={code}>{label}</option>)}</select></label>
                <label className="min-w-[12rem] flex-1 text-xs">Explanation<textarea value={rowReasons[response.id] ?? ''} onChange={(event) => setRowReasons((current) => ({ ...current, [response.id]: event.target.value }))} maxLength={1000} rows={1} className="mt-1 min-h-9 w-full rounded-lg border px-2 py-1 text-sm dark:bg-[#111827]" /></label>
                <button type="button" disabled={busy || (rowReasons[response.id]?.trim().length ?? 0) < 5 || !rowReasonCodes[response.id]} onClick={() => void moderateResponseRow(response)} className="min-h-9 rounded-lg border px-3 text-xs disabled:opacity-50">{response.status === 'RESTRICTED' ? 'Restore' : 'Restrict'}</button>
              </>}
              {response.status !== 'DELETED' && <button type="button" disabled={busy} onClick={() => void removeOwnerResponse(response)} className="min-h-9 rounded-lg border border-red-200 px-3 text-xs text-red-700">Delete response</button>}
            </div>
          </article>)}
          {!rowsLoading && responseCount > pageSize && <nav className="flex items-center justify-between"><button type="button" disabled={secondaryPage === 0} onClick={() => setSecondaryPage((value) => value - 1)} className="min-h-10 rounded-lg border px-3 text-sm disabled:opacity-50">Previous</button><span className="text-sm">Page {secondaryPage + 1} of {Math.ceil(responseCount / pageSize)}</span><button type="button" disabled={(secondaryPage + 1) * pageSize >= responseCount} onClick={() => setSecondaryPage((value) => value + 1)} className="min-h-10 rounded-lg border px-3 text-sm disabled:opacity-50">Next</button></nav>}
        </section>
      )}

      {tab === 'AUDIT' && (
        <section className="space-y-3 rounded-xl border border-[#E2E8F0] bg-white p-4 dark:border-[#374151] dark:bg-[#111827]">
          <label className="flex items-center gap-2 rounded-lg border px-3"><Search className="h-4 w-4 text-[#64748B]" /><span className="sr-only">Search moderation history</span><input value={secondarySearch} onChange={(event) => { setSecondarySearch(event.target.value); setSecondaryPage(0); }} placeholder="Search action, admin, PG or review reference" className="min-h-10 min-w-0 flex-1 bg-transparent text-sm outline-none" /></label>
          <MobileFilterDrawer title="Moderation history filters">
          <div className="grid gap-2 sm:grid-cols-2 lg:grid-cols-4">
            <label className="text-xs">Admin actor UUID<input value={auditFilters.actorId} onChange={(event) => { setAuditFilters((current) => ({ ...current, actorId: event.target.value })); setSecondaryPage(0); }} className="mt-1 min-h-9 w-full rounded-lg border px-2 text-sm dark:bg-[#111827]" /></label>
            <label className="text-xs">Action<select value={auditFilters.action} onChange={(event) => { setAuditFilters((current) => ({ ...current, action: event.target.value })); setSecondaryPage(0); }} className="mt-1 min-h-9 w-full rounded-lg border px-2 text-sm dark:bg-[#111827]"><option value="">All actions</option>{['ADMIN_RESTRICT','ADMIN_RESTORE','ADMIN_REVIEW_DELETED','ADMIN_RESPONSE_DELETED','ADMIN_REPORT_ACTIONED','ADMIN_REPORT_DISMISSED'].map((action) => <option key={action} value={action}>{formatStatus(action)}</option>)}</select></label>
            <label className="text-xs">Target type<select value={auditFilters.targetType} onChange={(event) => { setAuditFilters((current) => ({ ...current, targetType: event.target.value })); setSecondaryPage(0); }} className="mt-1 min-h-9 w-full rounded-lg border px-2 text-sm dark:bg-[#111827]"><option value="">All targets</option><option value="REVIEW">Review</option><option value="RESPONSE">Response</option><option value="MEDIA">Media</option><option value="REPORT">Report</option></select></label>
            <label className="text-xs">Property UUID<input value={auditFilters.propertyId} onChange={(event) => { setAuditFilters((current) => ({ ...current, propertyId: event.target.value })); setSecondaryPage(0); }} className="mt-1 min-h-9 w-full rounded-lg border px-2 text-sm dark:bg-[#111827]" /></label>
            <label className="text-xs">Review UUID<input value={auditFilters.reviewId} onChange={(event) => { setAuditFilters((current) => ({ ...current, reviewId: event.target.value })); setSecondaryPage(0); }} className="mt-1 min-h-9 w-full rounded-lg border px-2 text-sm dark:bg-[#111827]" /></label>
            <label className="text-xs">From date<input type="date" value={auditFilters.fromDate} onChange={(event) => { setAuditFilters((current) => ({ ...current, fromDate: event.target.value })); setSecondaryPage(0); }} className="mt-1 min-h-9 w-full rounded-lg border px-2 text-sm dark:bg-[#111827]" /></label>
            <label className="text-xs">To date<input type="date" value={auditFilters.toDate} onChange={(event) => { setAuditFilters((current) => ({ ...current, toDate: event.target.value })); setSecondaryPage(0); }} className="mt-1 min-h-9 w-full rounded-lg border px-2 text-sm dark:bg-[#111827]" /></label>
          </div>
          </MobileFilterDrawer>
          {rowsLoading ? <ReviewLoadingSkeleton label="Loading immutable audit history" /> : auditRows.length === 0 ? <p className="py-8 text-center text-sm text-[#64748B]">No moderation history found.</p> : auditRows.map((event) => <article key={event.id} className="border-t border-[#E2E8F0] py-3 dark:border-[#374151]">
            <div className="flex flex-wrap justify-between gap-2"><div><h2 className="font-semibold">{formatStatus(event.eventType)} · {event.propertyName || 'Property unavailable'}</h2><p className="text-xs text-[#64748B]">{event.actorName} · Review {event.reviewId || 'removed'} · {formattedDate(event.createdAt)}</p></div><span className="text-xs">{formatStatus(String(event.previousValues.status ?? '—'))} → {formatStatus(String(event.updatedValues.status ?? '—'))}</span></div>
            {event.reason && <p className="mt-1 text-sm">{event.reason}</p>}
          </article>)}
          {!rowsLoading && auditCount > pageSize && <nav className="flex items-center justify-between"><button type="button" disabled={secondaryPage === 0} onClick={() => setSecondaryPage((value) => value - 1)} className="min-h-10 rounded-lg border px-3 text-sm disabled:opacity-50">Previous</button><span className="text-sm">Page {secondaryPage + 1} of {Math.ceil(auditCount / pageSize)}</span><button type="button" disabled={(secondaryPage + 1) * pageSize >= auditCount} onClick={() => setSecondaryPage((value) => value + 1)} className="min-h-10 rounded-lg border px-3 text-sm disabled:opacity-50">Next</button></nav>}
        </section>
      )}

      {selectedProperty && (
        <div className="fixed inset-0 z-30 overflow-y-auto bg-white p-4 dark:bg-[#111827] sm:p-8">
          <div className="mx-auto w-full max-w-7xl space-y-6">
            <header className="flex flex-wrap items-start justify-between gap-3">
              <div><p className="text-xs font-semibold uppercase tracking-wide text-[#047857]">Full property analytics</p><h2 className="text-2xl font-bold">{selectedProperty.propertyName}</h2><p className="text-sm text-[#64748B]">{selectedProperty.propertyCode} · {selectedProperty.ownerName || 'Owner'} · {[selectedProperty.locality, selectedProperty.city, selectedProperty.state].filter(Boolean).join(', ') || 'Location unavailable'}</p></div>
              <button type="button" onClick={() => setSelectedProperty(null)} className="min-h-10 rounded-lg border px-4 text-sm">Close analytics</button>
            </header>
            {propertyCoverUrl ? <img src={propertyCoverUrl} alt={`${selectedProperty.propertyName} approved cover photograph`} className="h-56 w-full rounded-2xl object-cover sm:h-80" onError={() => setError('The approved property photograph expired or could not be loaded. Reopen analytics to request a new authorized URL.')} />
              : <div role="status" className="grid h-48 place-items-center rounded-2xl bg-slate-100 text-sm text-[#64748B] dark:bg-slate-800">{selectedProperty.coverPhotoId ? 'Loading approved property photograph…' : 'No approved cover photograph is available.'}</div>}
            <section className="grid grid-cols-2 gap-3 sm:grid-cols-4 lg:grid-cols-6">
              {[
                ['Overall average', selectedProperty.overallAverage === null ? '—' : `${selectedProperty.overallAverage.toFixed(2)} / 5`],
                ['Published reviews', selectedProperty.publishedCount],
                ['Written reviews', selectedProperty.writtenCount],
                ['Owner response rate', selectedProperty.responseRate === null ? '—' : `${selectedProperty.responseRate}%`],
                ['Pending reports', selectedProperty.pendingReports],
                ['Restricted reviews', selectedProperty.restrictedReviewCount],
                ['Deleted reviews', selectedProperty.deletedReviewCount],
                ['Positive', `${selectedProperty.positivePercentage ?? 0}%`],
                ['Neutral', `${selectedProperty.neutralPercentage ?? 0}%`],
                ['Negative', `${selectedProperty.negativePercentage ?? 0}%`],
              ].map(([label, value]) => <article key={String(label)} className="rounded-xl border p-3 dark:border-[#374151]"><p className="text-xs text-[#64748B]">{label}</p><p className="mt-1 text-lg font-bold">{value}</p></article>)}
            </section>
            <section className="space-y-3 rounded-xl border p-4 dark:border-[#374151]">
              <h3 className="font-semibold">Five-star distribution</h3>
              {[5, 4, 3, 2, 1].map((stars) => {
                const count = selectedProperty.ratingDistribution?.[String(stars)] ?? 0;
                const total = Object.values(selectedProperty.ratingDistribution ?? {}).reduce((sum, item) => sum + item, 0);
                return <div key={stars} className="grid grid-cols-[3rem_1fr_3rem] items-center gap-2 text-sm"><span>{stars} ★</span><div className="h-2 overflow-hidden rounded bg-slate-100 dark:bg-slate-800"><div className="h-full bg-amber-400 motion-safe:transition-all" style={{ width: `${total ? count * 100 / total : 0}%` }} /></div><span className="text-right">{count}</span></div>;
              })}
            </section>
            <section className="space-y-3 rounded-xl border p-4 dark:border-[#374151]">
              <h3 className="font-semibold">Facility ratings</h3>
              <div className="grid grid-cols-2 gap-3 sm:grid-cols-4 lg:grid-cols-8">{REVIEW_CATEGORIES.map(({ code, label }) => { const category = selectedProperty.categoryAverages[code]; return <RatingCircle key={code} label={label} average={category?.average ?? null} count={category?.count ?? 0} onClick={() => openCategoryAnalytics(code, selectedProperty.propertyId)} />; })}</div>
            </section>
            <section className="grid gap-6 lg:grid-cols-2">
              <div className="space-y-3 rounded-xl border p-4 dark:border-[#374151]"><h3 className="font-semibold">Recent reviews</h3>{propertyAnalyticsLoading ? <ReviewLoadingSkeleton label="Loading recent reviews" compact /> : propertyReviews.length === 0 ? <p className="text-sm text-[#64748B]">No reviews match these analytics filters.</p> : propertyReviews.map((review) => <article key={review.id} className="border-t py-3 dark:border-[#374151]"><p className="font-medium">{review.overallRating}/5 ★ · {formatStatus(review.status)} · {formattedDate(review.createdAt)}</p>{review.title && <p className="text-sm font-medium">{review.title}</p>}<p className="line-clamp-2 whitespace-pre-wrap text-sm text-[#64748B]">{review.reviewText}</p><button type="button" onClick={() => void openDetail(review.id)} className="mt-2 min-h-9 rounded-lg border px-3 text-xs">View Full Review</button></article>)}</div>
              <div className="space-y-3 rounded-xl border p-4 dark:border-[#374151]"><div className="flex flex-wrap items-center justify-between gap-2"><h3 className="font-semibold">Property moderation history</h3><span className="text-xs text-[#64748B]">{propertyAuditCount} event(s)</span></div>{propertyAnalyticsLoading ? <ReviewLoadingSkeleton label="Loading property history" compact /> : propertyAuditRows.length === 0 ? <p className="text-sm text-[#64748B]">No moderation history recorded.</p> : propertyAuditRows.map((event) => <article key={event.id} className="border-t py-3 dark:border-[#374151]"><p className="text-sm font-medium">{formatStatus(event.eventType)} · {event.actorName}</p><p className="text-xs text-[#64748B]">{formattedDate(event.createdAt)} · Review {event.reviewId || 'removed'}</p>{event.reason && <p className="mt-1 text-sm">{event.reason}</p>}</article>)}{propertyAuditCount > 25 && <nav className="flex items-center justify-between text-sm"><button type="button" disabled={propertyAuditPage === 0} onClick={() => setPropertyAuditPage((value) => value - 1)} className="min-h-9 rounded-lg border px-3 disabled:opacity-50">Previous</button><span>Page {propertyAuditPage + 1} of {Math.ceil(propertyAuditCount / 25)}</span><button type="button" disabled={(propertyAuditPage + 1) * 25 >= propertyAuditCount} onClick={() => setPropertyAuditPage((value) => value + 1)} className="min-h-9 rounded-lg border px-3 disabled:opacity-50">Next</button></nav>}</div>
            </section>
          </div>
        </div>
      )}

      {selectedCategory && (
        <div className="fixed inset-0 z-30 overflow-y-auto bg-white p-4 dark:bg-[#111827] sm:p-8">
          <div className="mx-auto w-full max-w-7xl space-y-5">
            <header className="flex flex-wrap items-start justify-between gap-3"><div><p className="text-xs font-semibold uppercase tracking-wide text-[#047857]">Facility-specific analytics</p><h2 className="text-2xl font-bold">{REVIEW_CATEGORIES.find(({ code }) => code === selectedCategory)?.label}</h2><p className="text-sm text-[#64748B]">Only published reviews are included. Unrated facilities are excluded from averages and rankings.</p></div><button type="button" onClick={() => setSelectedCategory(null)} className="min-h-10 rounded-lg border px-4 text-sm">Close analytics</button></header>
            <MobileFilterDrawer title="Facility analytics filters">
            <div className="grid gap-2 sm:grid-cols-2 lg:grid-cols-5">
              <label className="text-xs">Property ID<input value={categoryPropertyId} onChange={(event) => { setCategoryPropertyId(event.target.value); setCategoryPage(0); }} className="mt-1 min-h-10 w-full rounded-lg border px-2 text-sm dark:bg-[#111827]" /></label>
              <label className="text-xs">City<input value={categoryCity} onChange={(event) => { setCategoryCity(event.target.value); setCategoryPage(0); }} className="mt-1 min-h-10 w-full rounded-lg border px-2 text-sm dark:bg-[#111827]" /></label>
              <label className="text-xs">From date<input type="date" value={categoryFromDate} onChange={(event) => { setCategoryFromDate(event.target.value); setCategoryPage(0); }} className="mt-1 min-h-10 w-full rounded-lg border px-2 text-sm dark:bg-[#111827]" /></label>
              <label className="text-xs">To date<input type="date" value={categoryToDate} onChange={(event) => { setCategoryToDate(event.target.value); setCategoryPage(0); }} className="mt-1 min-h-10 w-full rounded-lg border px-2 text-sm dark:bg-[#111827]" /></label>
              <label className="text-xs">Minimum property ratings<select value={minimumPropertyRatings} onChange={(event) => { setMinimumPropertyRatings(Number(event.target.value)); setCategoryPage(0); }} className="mt-1 min-h-10 w-full rounded-lg border px-2 text-sm dark:bg-[#111827]">{[1, 3, 5, 10, 20, 50].map((count) => <option key={count} value={count}>{count} ratings</option>)}</select></label>
            </div>
            </MobileFilterDrawer>
            {categoryLoading ? <ReviewLoadingSkeleton label="Loading facility analytics" /> : categoryAnalytics && <>
              <section className="grid grid-cols-2 gap-3 sm:grid-cols-4"><article className="rounded-xl border p-4 dark:border-[#374151]"><p className="text-xs text-[#64748B]">Category average</p><p className="mt-1 text-2xl font-bold">{categoryAnalytics.summary.average === null ? 'No Ratings Yet' : `${categoryAnalytics.summary.average.toFixed(2)} / 5`}</p></article><article className="rounded-xl border p-4 dark:border-[#374151]"><p className="text-xs text-[#64748B]">Category ratings</p><p className="mt-1 text-2xl font-bold">{categoryAnalytics.summary.count}</p></article><article className="rounded-xl border p-4 dark:border-[#374151]"><p className="text-xs text-[#64748B]">Highest-rated PGs</p><p className="mt-1 text-2xl font-bold">{categoryAnalytics.highestRatedProperties.length}</p></article><article className="rounded-xl border p-4 dark:border-[#374151]"><p className="text-xs text-[#64748B]">Lowest-rated PGs</p><p className="mt-1 text-2xl font-bold">{categoryAnalytics.lowestRatedProperties.length}</p></article></section>
              <section className="rounded-xl border p-4 dark:border-[#374151]"><h3 className="font-semibold">Rating distribution</h3><div className="mt-3 space-y-2">{[5, 4, 3, 2, 1].map((stars) => <p key={stars} className="text-sm">{stars} ★ <span className="ml-2 font-semibold">{categoryAnalytics.summary.distribution[String(stars)] ?? 0}</span></p>)}</div></section>
              <section className="grid gap-4 lg:grid-cols-2"><RankingList title="Highest-rated PGs" items={categoryAnalytics.highestRatedProperties} /><RankingList title="Lowest-rated PGs" items={categoryAnalytics.lowestRatedProperties} /></section>
              <section className="rounded-xl border p-4 dark:border-[#374151]"><div className="flex flex-wrap items-center justify-between gap-2"><h3 className="font-semibold">All PG rankings meeting the sample threshold</h3><span className="text-xs text-[#64748B]">{categoryAnalytics.rankingTotalCount} PG(s)</span></div>{categoryAnalytics.rankings.length === 0 ? <p className="mt-2 text-sm text-[#64748B]">No PG meets the selected minimum rating count.</p> : <ol className="mt-2 space-y-2">{categoryAnalytics.rankings.map((property) => <li key={property.propertyId} className="flex items-center justify-between gap-3 border-t py-2 text-sm dark:border-[#374151]"><span>#{property.rank} {property.propertyName}<span className="block text-xs text-[#64748B]">{property.city || 'City unavailable'} · {property.ratingCount} ratings</span></span><strong>{property.average.toFixed(2)} / 5</strong></li>)}</ol>}</section>
              <section className="rounded-xl border p-4 dark:border-[#374151]"><h3 className="font-semibold">Rating trend by Indian business month</h3><div className="mt-3 grid gap-2 sm:grid-cols-3 lg:grid-cols-6">{categoryAnalytics.trend.map((month) => <article key={month.month} className="rounded-lg bg-slate-50 p-3 text-sm dark:bg-slate-800"><p>{new Date(month.month).toLocaleDateString('en-IN', { month: 'short', year: 'numeric', timeZone: 'Asia/Kolkata' })}</p><p className="mt-1 font-semibold">{month.average.toFixed(2)} / 5</p><p className="text-xs text-[#64748B]">{month.count} ratings</p></article>)}</div></section>
              <section className="rounded-xl border p-4 dark:border-[#374151]"><h3 className="font-semibold">Recent reviews with this facility rating</h3>{categoryAnalytics.recentReviews.length === 0 ? <p className="mt-2 text-sm text-[#64748B]">No matching reviews.</p> : categoryAnalytics.recentReviews.map((review) => <article key={review.reviewId} className="border-t py-3 dark:border-[#374151]"><p className="font-medium">{review.propertyName} · {review.categoryRating}/5 for this facility · {review.overallRating}/5 overall</p><p className="text-xs text-[#64748B]">{formattedDate(review.createdAt)} · {review.propertyCode}</p><p className="line-clamp-2 text-sm">{review.reviewText}</p><button type="button" onClick={() => void openDetail(review.reviewId)} className="mt-2 min-h-9 rounded-lg border px-3 text-xs">View Full Review</button></article>)}</section>
              {categoryAnalytics.rankingTotalCount > pageSize && <nav className="flex items-center justify-between text-sm"><button type="button" disabled={categoryPage === 0} onClick={() => setCategoryPage((value) => value - 1)} className="min-h-10 rounded-lg border px-3 disabled:opacity-50">Previous</button><span>Ranking page {categoryPage + 1} of {Math.ceil(categoryAnalytics.rankingTotalCount / pageSize)}</span><button type="button" disabled={(categoryPage + 1) * pageSize >= categoryAnalytics.rankingTotalCount} onClick={() => setCategoryPage((value) => value + 1)} className="min-h-10 rounded-lg border px-3 disabled:opacity-50">Next</button></nav>}
            </>}
          </div>
        </div>
      )}

      {detailLoading && <div role="status" className="fixed inset-0 z-40 grid place-items-center bg-black/40 p-4"><div className="rounded-xl bg-white p-6 text-sm dark:bg-[#111827]">Loading full review details…</div></div>}
      {detail && (
        <div className="fixed inset-0 z-40 flex justify-end bg-black/50" role="presentation" onMouseDown={(event) => { if (event.target === event.currentTarget) setDetail(null); }}>
          <aside role="dialog" aria-modal="true" aria-labelledby="admin-review-detail-title" className="h-full w-full max-w-3xl overflow-y-auto bg-white p-4 shadow-xl dark:bg-[#111827] sm:p-6">
            <div className="sticky top-0 z-10 -mx-4 mb-4 flex items-center justify-between border-b bg-white/95 px-4 py-3 backdrop-blur dark:border-[#374151] dark:bg-[#111827]/95 sm:-mx-6 sm:px-6">
              <div><p className="text-xs uppercase tracking-wide text-[#047857]">AAL2 moderation detail</p><h2 id="admin-review-detail-title" className="font-semibold">{detail.property.name} · {detail.overallRating}/5</h2></div>
              <button type="button" onClick={() => setDetail(null)} className="min-h-10 rounded-lg border px-3 text-sm">Close</button>
            </div>
            <div className="space-y-5">
              <section className="grid gap-3 sm:grid-cols-2">
                <article className="rounded-lg border p-3 dark:border-[#374151]"><h3 className="font-semibold">Review information</h3><p className="mt-2 text-sm">Reference: {detail.id}</p><p className="text-sm">Created: {formattedDate(detail.createdAt)}</p><p className="text-sm">Last edited: {formattedDate(detail.editedAt)}</p><p className="text-sm">Revision {detail.revisionNumber} · {formatStatus(detail.status)} · {detail.isAnonymous ? 'Anonymous' : 'Named'}</p><p className="text-sm">Verified tenant stay: {detail.verifiedStayId}</p></article>
                <article className="rounded-lg border p-3 dark:border-[#374151]"><h3 className="font-semibold">Property</h3><p className="mt-2 text-sm">{detail.property.name} · {detail.property.propertyCode}</p><p className="text-sm">{detail.property.ownerName || 'Owner'} · {detail.property.category || 'Category unavailable'}</p><p className="text-sm">{[detail.property.city, detail.property.locality, detail.property.state].filter(Boolean).join(', ') || 'Location unavailable'}</p></article>
                <article className="rounded-lg border p-3 dark:border-[#374151]"><h3 className="font-semibold">Tenant identity (authorized moderation only)</h3><p className="mt-2 text-sm">Public identity: {detail.tenant.publicName}</p><p className="text-sm">Internal tenant reference: {detail.tenant.id}</p><p className="text-sm">Stay: {detail.tenant.stayStatus || 'Unavailable'} · Joined {detail.tenant.joiningDate || '—'} · Checked out {detail.tenant.actualCheckoutDate || '—'}</p></article>
                <article className="rounded-lg border p-3 dark:border-[#374151]"><h3 className="font-semibold">Rating and feedback</h3><p className="mt-2 text-xl font-bold text-amber-600">{detail.overallRating}/5 ★</p>{detail.title && <h4 className="font-medium">{detail.title}</h4>}<p className="mt-2 whitespace-pre-wrap text-sm">{detail.reviewText || 'No written feedback.'}</p></article>
              </section>
              <section><h3 className="font-semibold">Individual facility ratings</h3><div className="mt-2 grid grid-cols-2 gap-2 sm:grid-cols-4">{REVIEW_CATEGORIES.map(({ code, label }) => <div key={code} className="rounded-lg border p-2 text-sm dark:border-[#374151]">{label}<p className="font-semibold">{detail.categories[code] ? `${detail.categories[code]}/5` : 'Not Rated'}</p></div>)}</div></section>
              <section><h3 className="flex items-center gap-2 font-semibold"><Image className="h-4 w-4" />Review photographs</h3>{detail.media.length === 0 ? <p className="mt-2 text-sm text-[#64748B]">No retained photographs.</p> : <div className="mt-2 grid grid-cols-2 gap-2 sm:grid-cols-4">{detail.media.map((media) => <figure key={media.id} className="space-y-1">
                {mediaUrls[media.id] ? <button type="button" onClick={() => setPreviewMediaId(media.id)} className="block w-full"><img src={mediaUrls[media.id]} alt="Authorized review photograph" className="aspect-square w-full rounded-lg object-cover" /></button> : <div className="grid aspect-square place-items-center rounded-lg bg-slate-100 p-2 text-center text-xs dark:bg-slate-800">{mediaErrors[media.id] || 'Loading secure image…'}{mediaErrors[media.id] && <button type="button" onClick={() => void getReviewMediaUrl(media.id).then((url) => setMediaUrls((current) => ({ ...current, [media.id]: url }))).catch((reason) => setMediaErrors((current) => ({ ...current, [media.id]: reason instanceof Error ? reason.message : 'Retry failed.' })))} className="mt-1 underline">Retry</button>}</div>}
                <figcaption className="text-xs text-[#64748B]">{formatStatus(media.status || 'approved')}</figcaption>
              </figure>)}</div>}</section>
              <section className="rounded-lg border p-3 dark:border-[#374151]"><h3 className="flex items-center gap-2 font-semibold"><MessageSquare className="h-4 w-4" />Owner response</h3>{detail.response ? <><p className="mt-2 whitespace-pre-wrap text-sm">{detail.response.text || '(Response text removed)'}</p><p className="mt-1 text-xs text-[#64748B]">{formatStatus(detail.response.status)} · {formattedDate(detail.response.updatedAt)} · revision {detail.response.reviewRevisionNumber}</p>{!detail.response.isCurrentReviewRevision && <p className="mt-1 text-xs text-amber-700">Response predates the tenant’s latest review edit.</p>}{detail.response.status !== 'DELETED' && <div className="mt-2 flex gap-2"><button type="button" disabled={busy || moderationReason.trim().length < 5 || !moderationReasonCode} onClick={() => void moderateSelected('RESPONSE', detail.response!.id, detail.response!.status === 'RESTRICTED' ? 'RESTORE' : 'RESTRICT')} className="min-h-9 rounded-lg border px-3 text-xs">{detail.response.status === 'RESTRICTED' ? 'Restore response' : 'Restrict response'}</button><button type="button" disabled={busy} onClick={() => { setDeleteResponseTarget({ id: detail.response!.id, updatedAt: detail.response!.updatedAt }); setDeleteReason(''); setDeleteExplanation(''); setDeleteConfirmed(false); }} className="min-h-9 rounded-lg border border-red-200 px-3 text-xs text-red-700">Delete response</button></div>}</> : <p className="mt-2 text-sm text-[#64748B]">No active response.</p>}</section>
              <section><h3 className="font-semibold">Helpful votes and reports</h3><p className="mt-1 text-sm">{detail.reportCount} report(s) · {detail.reports.filter((report) => report.status === 'OPEN').length} open in the latest 100 · {detail.reports.filter((report) => report.status !== 'OPEN').length} resolved in the latest 100</p>{detail.reportsTruncated && <p className="text-xs text-[#64748B]">Report detail is capped at 100 entries.</p>}<div className="mt-2 space-y-2">{detail.reports.map((report) => <article key={report.id} className="rounded-lg border p-3 text-sm dark:border-[#374151]"><strong>{report.reasonCode.replaceAll('_', ' ')}</strong> · {formatStatus(report.status)} · {formattedDate(report.createdAt)}<p>{report.explanation || 'No retained explanation.'}</p><p className="text-xs text-[#64748B]">Reporter: {report.reporterName}{report.resolutionReason ? ` · Resolution: ${report.resolutionReason}` : ''}</p></article>)}</div></section>
              <section><h3 className="font-semibold">Moderation history</h3>{detail.auditTruncated && <p className="text-xs text-[#64748B]">This review has more than 100 audit events; use the complete Moderation History tab to page through all entries.</p>}<div className="mt-2 space-y-2">{detail.audit.map((event) => <article key={event.id} className="border-l-2 border-[#047857] pl-3"><p className="text-sm font-medium">{formatStatus(event.eventType)} · {event.actorName}</p><p className="text-xs text-[#64748B]">{formattedDate(event.createdAt)}{event.reason ? ` · ${event.reason}` : ''}</p></article>)}{detail.audit.length === 0 && <p className="text-sm text-[#64748B]">No audit events recorded.</p>}</div></section>
              {detail.status !== 'DELETED' && <section className="sticky bottom-0 -mx-4 border-t bg-white/95 p-3 backdrop-blur dark:border-[#374151] dark:bg-[#111827]/95 sm:-mx-6 sm:px-6">
                <div className="grid gap-2 sm:grid-cols-[minmax(12rem,1fr)_2fr]"><label className="block text-xs font-medium">Structured reason<select value={moderationReasonCode} onChange={(event) => setModerationReasonCode(event.target.value)} className="mt-1 min-h-10 w-full rounded-lg border bg-white px-2 text-sm dark:bg-[#111827]"><option value="">Select a reason</option>{MODERATION_REASON_CODES.map(([code, label]) => <option key={code} value={code}>{label}</option>)}</select></label><label className="block text-xs font-medium">Explanation<textarea value={moderationReason} onChange={(event) => setModerationReason(event.target.value)} rows={2} maxLength={1000} className="mt-1 w-full rounded-lg border p-2 text-sm dark:bg-[#111827]" /></label></div>
                <div className="mt-2 flex flex-wrap gap-2"><button type="button" disabled={busy || moderationReason.trim().length < 5 || !moderationReasonCode} onClick={() => void moderateSelected('REVIEW', detail.id, detail.status === 'RESTRICTED' ? 'RESTORE' : 'RESTRICT')} className="inline-flex min-h-10 items-center gap-1 rounded-lg bg-[#047857] px-3 text-sm font-semibold text-white disabled:opacity-50"><Shield className="h-4 w-4" />{detail.status === 'RESTRICTED' ? 'Restore review' : 'Restrict review'}</button><button type="button" onClick={() => { setDeleteTarget({ id: detail.id, propertyId: detail.propertyId, propertyCode: detail.property.propertyCode, propertyName: detail.property.name, propertyCategory: detail.property.category, state: detail.property.state, city: detail.property.city, locality: detail.property.locality, ownerName: detail.property.ownerName, tenantName: detail.tenant.publicName, isAnonymous: detail.isAnonymous, verifiedTenant: true, overallRating: detail.overallRating, title: detail.title, reviewText: detail.reviewText, categoryCount: Object.keys(detail.categories).length, photoCount: detail.media.length, helpfulCount: 0, reportCount: detail.reports.length, pendingReportCount: detail.reports.filter((report) => report.status === 'OPEN').length, hasResponse: Boolean(detail.response), responseStatus: detail.response?.status ?? null, status: detail.status, revisionNumber: detail.revisionNumber, createdAt: detail.createdAt, updatedAt: detail.updatedAt, editedAt: detail.editedAt }); setDeleteReason(''); setDeleteExplanation(''); setDeleteConfirmed(false); }} className="inline-flex min-h-10 items-center gap-1 rounded-lg border border-red-200 px-3 text-sm text-red-700"><Trash2 className="h-4 w-4" />Delete review</button></div>
              </section>}
            </div>
          </aside>
        </div>
      )}
      {previewMediaId && <div role="dialog" aria-modal="true" aria-label="Review photograph preview" className="fixed inset-0 z-50 flex items-center justify-center bg-black/95 p-3" onClick={() => setPreviewMediaId('')} onTouchStart={(event) => setPreviewTouchStart(event.touches[0]?.clientX ?? null)} onTouchEnd={(event) => { const endX = event.changedTouches[0]?.clientX; if (previewTouchStart === null || endX === undefined || !detail?.media.length) return; const delta = endX - previewTouchStart; if (Math.abs(delta) > 40) { const index = detail.media.findIndex((media) => media.id === previewMediaId); const nextIndex = (index + (delta < 0 ? 1 : -1) + detail.media.length) % detail.media.length; setPreviewMediaId(detail.media[nextIndex].id); } setPreviewTouchStart(null); }}>
        <button type="button" onClick={(event) => { event.stopPropagation(); setPreviewMediaId(''); }} className="absolute right-4 top-4 min-h-10 rounded-lg bg-white px-3 text-sm text-black">Close</button>
        <button type="button" aria-label="Previous photograph" onClick={(event) => { event.stopPropagation(); if (!detail?.media.length) return; const index = detail.media.findIndex((media) => media.id === previewMediaId); setPreviewMediaId(detail.media[(index - 1 + detail.media.length) % detail.media.length].id); }} className="absolute left-3 top-1/2 min-h-10 rounded-full bg-white/90 px-4 text-xl text-black">‹</button>
        {mediaUrls[previewMediaId] ? <img src={mediaUrls[previewMediaId]} alt="Full-size authorized review photograph" className={`max-h-[90vh] max-w-[85vw] object-contain motion-safe:transition-transform ${previewZoomed ? 'scale-150 cursor-zoom-out' : 'cursor-zoom-in'}`} onClick={(event) => { event.stopPropagation(); setPreviewZoomed((value) => !value); }} onError={() => { setMediaUrls((current) => { const next = { ...current }; delete next[previewMediaId]; return next; }); setMediaErrors((current) => ({ ...current, [previewMediaId]: 'The signed image URL expired. Request a fresh secure URL.' })); }} />
          : <div className="rounded-xl bg-white p-5 text-center text-sm text-black">{mediaErrors[previewMediaId] || 'Loading secure image…'}<button type="button" onClick={(event) => { event.stopPropagation(); void getReviewMediaUrl(previewMediaId).then((url) => { setMediaUrls((current) => ({ ...current, [previewMediaId]: url })); setMediaErrors((current) => ({ ...current, [previewMediaId]: '' })); }).catch((reason) => setMediaErrors((current) => ({ ...current, [previewMediaId]: reason instanceof Error ? reason.message : 'Retry failed.' }))); }} className="ml-2 underline">Retry</button></div>}
        <button type="button" aria-label="Next photograph" onClick={(event) => { event.stopPropagation(); if (!detail?.media.length) return; const index = detail.media.findIndex((media) => media.id === previewMediaId); setPreviewMediaId(detail.media[(index + 1) % detail.media.length].id); }} className="absolute right-3 top-1/2 min-h-10 rounded-full bg-white/90 px-4 text-xl text-black">›</button>
        <button type="button" aria-label={previewZoomed ? 'Zoom out' : 'Zoom in'} onClick={(event) => { event.stopPropagation(); setPreviewZoomed((value) => !value); }} className="absolute bottom-4 right-4 grid h-11 w-11 place-items-center rounded-full bg-white text-black">{previewZoomed ? <ZoomOut className="h-5 w-5" /> : <ZoomIn className="h-5 w-5" />}</button>
      </div>}
      {(deleteTarget || deleteResponseTarget) && <div className="fixed inset-0 z-50 grid place-items-center bg-black/60 p-4"><section role="dialog" aria-modal="true" aria-labelledby="delete-review-title" className="max-h-[95vh] w-full max-w-lg space-y-3 overflow-y-auto rounded-xl bg-white p-5 shadow-xl dark:bg-[#111827]">
        <div className="flex items-start gap-3"><AlertTriangle className="mt-1 h-5 w-5 shrink-0 text-red-600" /><div><h2 id="delete-review-title" className="text-lg font-bold">Permanently delete {deleteTarget ? 'this review' : 'this owner response'}?</h2><p className="mt-1 text-sm">{deleteTarget ? `${deleteTarget.propertyName} · ${deleteTarget.id} · ${deleteTarget.overallRating}/5 · ${formatStatus(deleteTarget.status)}` : `Response reference ${deleteResponseTarget?.id}`}</p></div></div>
        <label className="block text-sm">Structured moderation reason<select value={deleteReason} onChange={(event) => setDeleteReason(event.target.value)} className="mt-1 min-h-10 w-full rounded-lg border bg-white px-2 dark:bg-[#111827]"><option value="">Select a reason</option>{MODERATION_REASON_CODES.map(([code, label]) => <option key={code} value={code}>{label}</option>)}</select></label>
        <label className="block text-sm">Required explanation<textarea value={deleteExplanation} onChange={(event) => setDeleteExplanation(event.target.value)} maxLength={1000} rows={3} className="mt-1 w-full rounded-lg border p-2 text-sm dark:bg-[#111827]" /></label>
        <label className="flex items-start gap-2 rounded-lg bg-red-50 p-3 text-xs text-red-800 dark:bg-red-950/30 dark:text-red-200"><input type="checkbox" checked={deleteConfirmed} onChange={(event) => setDeleteConfirmed(event.target.checked)} className="mt-0.5" /><span>This irreversible action removes content from public aggregates and retains only moderation metadata. Media cleanup is asynchronous; existing signed URLs remain valid until they expire.</span></label>
        <div className="flex justify-end gap-2"><button type="button" disabled={busy} onClick={() => { setDeleteTarget(null); setDeleteResponseTarget(null); }} className="min-h-10 rounded-lg border px-4 text-sm">Cancel</button><button type="button" disabled={busy || !deleteReason || deleteExplanation.trim().length < 5 || !deleteConfirmed} onClick={() => deleteTarget ? void submitDeletion() : void submitResponseDeletion()} className="min-h-10 rounded-lg bg-red-700 px-4 text-sm font-semibold text-white disabled:opacity-50">{busy ? 'Deleting…' : 'Confirm deletion'}</button></div>
      </section></div>}
    </main>
  );
};
