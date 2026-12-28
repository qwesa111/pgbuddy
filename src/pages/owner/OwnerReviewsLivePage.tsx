import React, { useCallback, useEffect, useState } from 'react';
import { Flag, MessageSquareReply, Star } from 'lucide-react';
import {
  getOwnerReviewSummary,
  deleteOwnerResponse,
  listOwnerReviews,
  reportReview,
  REVIEW_CATEGORIES,
  saveOwnerResponse,
  type OwnerReview,
  type OwnerReviewSummary,
} from '../../features/reviews/reviewApi';

const PAGE_SIZE = 20;

export const OwnerReviewsLivePage: React.FC = () => {
  const [summary, setSummary] = useState<OwnerReviewSummary | null>(null);
  const [items, setItems] = useState<OwnerReview[]>([]);
  const [totalCount, setTotalCount] = useState(0);
  const [propertyId, setPropertyId] = useState('');
  const [rating, setRating] = useState('');
  const [responseFilter, setResponseFilter] = useState<'ALL' | 'UNANSWERED' | 'ANSWERED'>('ALL');
  const [search, setSearch] = useState('');
  const [page, setPage] = useState(0);
  const [responseTarget, setResponseTarget] = useState<OwnerReview | null>(null);
  const [responseText, setResponseText] = useState('');
  const [reportTarget, setReportTarget] = useState<OwnerReview | null>(null);
  const [reportReason, setReportReason] = useState('');
  const [loading, setLoading] = useState(true);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const [notice, setNotice] = useState('');

  const refresh = useCallback(async () => {
    setLoading(true);
    setError('');
    try {
      const [nextSummary, result] = await Promise.all([
        getOwnerReviewSummary(propertyId || undefined),
        listOwnerReviews({
          propertyId: propertyId || null,
          rating: rating ? Number(rating) : null,
          hasResponse: responseFilter === 'ALL' ? null : responseFilter === 'ANSWERED',
          awaitingResponse: responseFilter === 'UNANSWERED' ? true : null,
          search,
          limit: PAGE_SIZE,
          offset: page * PAGE_SIZE,
        }),
      ]);
      setSummary(nextSummary);
      setItems(result.items);
      setTotalCount(result.totalCount);
    } catch (reason) {
      setError(reason instanceof Error ? reason.message : 'Owner reviews could not be loaded.');
    } finally {
      setLoading(false);
    }
  }, [propertyId, rating, responseFilter, search, page]);

  useEffect(() => { void refresh(); }, [refresh]);

  const submitResponse = async (event: React.FormEvent) => {
    event.preventDefault();
    if (!responseTarget || responseText.trim().length < 1 || busy) return;
    setBusy(true);
    setError('');
    try {
      await saveOwnerResponse(responseTarget.id, responseText.trim());
      setResponseTarget(null);
      setResponseText('');
      setNotice('Your response was published.');
      await refresh();
    } catch (reason) {
      setError(reason instanceof Error ? reason.message : 'Your response could not be published.');
    } finally {
      setBusy(false);
    }
  };

  const submitReport = async (event: React.FormEvent) => {
    event.preventDefault();
    if (!reportTarget || !reportReason.trim() || busy) return;
    setBusy(true);
    setError('');
    try {
      await reportReview({ reviewId: reportTarget.id, reasonCode: 'OTHER', explanation: reportReason });
      setReportTarget(null);
      setReportReason('');
      setNotice('The review was reported to Super Admin.');
      await refresh();
    } catch (reason) {
      setError(reason instanceof Error ? reason.message : 'The review report could not be submitted.');
    } finally {
      setBusy(false);
    }
  };

  const removeResponse = async (reviewId: string) => {
    if (!window.confirm('Delete your public response?')) return;
    setBusy(true);
    setError('');
    try {
      await deleteOwnerResponse(reviewId);
      setNotice('Your response was deleted.');
      await refresh();
    } catch (reason) {
      setError(reason instanceof Error ? reason.message : 'Your response could not be deleted.');
    } finally {
      setBusy(false);
    }
  };

  return (
    <main className="space-y-5">
      <header className="flex flex-wrap items-start justify-between gap-3">
        <div><p className="text-xs font-semibold uppercase tracking-wide text-[#047857]">Verified stay feedback</p><h1 className="text-xl font-bold">Reviews &amp; Ratings</h1><p className="mt-1 text-sm text-[#64748B]">Reply to tenants and report policy concerns. Reviews cannot be edited or deleted by Owners.</p></div>
        <label className="text-sm">Property
          <select value={propertyId} onChange={(event) => { setPropertyId(event.target.value); setPage(0); }} className="ml-2 min-h-10 rounded-lg border bg-white px-2 dark:bg-[#111827]">
            <option value="">All properties</option>{summary?.properties.map((property) => <option key={property.id} value={property.id}>{property.name || property.id}</option>)}
          </select>
        </label>
      </header>
      {error && <p role="alert" className="rounded-xl border border-red-200 bg-red-50 p-3 text-sm text-red-700">{error}</p>}
      {notice && <p role="status" className="rounded-xl border border-emerald-200 bg-emerald-50 p-3 text-sm text-emerald-800">{notice}</p>}
      {summary && <section className="grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
        <article className="rounded-xl border bg-white p-4 dark:border-[#374151] dark:bg-[#111827]"><p className="text-xs text-[#64748B]">Average rating</p><p className="mt-1 flex items-center gap-1 text-xl font-bold"><Star className="h-5 w-5 fill-amber-400 text-amber-500" />{summary.overallAverage?.toFixed(1) ?? '—'} / 5</p></article>
        <article className="rounded-xl border bg-white p-4 dark:border-[#374151] dark:bg-[#111827]"><p className="text-xs text-[#64748B]">Published reviews</p><p className="mt-1 text-xl font-bold">{summary.totalRatings}</p></article>
        <article className="rounded-xl border bg-white p-4 dark:border-[#374151] dark:bg-[#111827]"><p className="text-xs text-[#64748B]">Awaiting response</p><p className="mt-1 text-xl font-bold">{summary.awaitingResponse}</p></article>
        <article className="rounded-xl border bg-white p-4 dark:border-[#374151] dark:bg-[#111827]"><p className="text-xs text-[#64748B]">Open reports</p><p className="mt-1 text-xl font-bold">{summary.openReports}</p></article>
      </section>}
      {summary && <section className="grid gap-4 lg:grid-cols-2">
        <div className="rounded-xl border border-[#E2E8F0] bg-white p-4 dark:border-[#374151] dark:bg-[#111827]">
          <h2 className="font-semibold">Category averages</h2>
          <div className="mt-3 grid gap-2 sm:grid-cols-2">{REVIEW_CATEGORIES.map(({ code, label }) => {
            const category = summary.categories[code];
            return <div key={code} className="flex items-center justify-between gap-2 text-sm"><span>{label}</span><span className="font-semibold">{category?.average?.toFixed(1) ?? '—'} <small className="font-normal text-[#64748B]">({category?.count ?? 0})</small></span></div>;
          })}</div>
        </div>
        <div className="rounded-xl border border-[#E2E8F0] bg-white p-4 dark:border-[#374151] dark:bg-[#111827]">
          <h2 className="font-semibold">Six-month review trend</h2>
          <div className="mt-3 space-y-2">{summary.monthlyTrend.map((month) => <div key={month.month} className="grid grid-cols-[5rem_1fr_3rem] items-center gap-2 text-xs">
            <span>{month.month}</span><div className="h-2 overflow-hidden rounded bg-slate-100 dark:bg-slate-800"><div className="h-full bg-[#047857]" style={{ width: `${Math.min(100, month.count * 10)}%` }} /></div><span className="text-right">{month.count}</span>
          </div>)}</div>
        </div>
      </section>}
      <section className="space-y-3 rounded-xl border border-[#E2E8F0] bg-white p-4 dark:border-[#374151] dark:bg-[#111827]">
        <div className="flex flex-wrap gap-3">
          <label className="text-sm">Rating
            <select value={rating} onChange={(event) => { setRating(event.target.value); setPage(0); }} className="ml-2 min-h-10 rounded-lg border bg-white px-2 dark:bg-[#111827]"><option value="">All</option>{[5, 4, 3, 2, 1].map((value) => <option key={value} value={value}>{value} stars</option>)}</select>
          </label>
          <label className="text-sm">Response
            <select value={responseFilter} onChange={(event) => { setResponseFilter(event.target.value as typeof responseFilter); setPage(0); }} className="ml-2 min-h-10 rounded-lg border bg-white px-2 dark:bg-[#111827]"><option value="ALL">All</option><option value="UNANSWERED">Awaiting response</option><option value="ANSWERED">Responded</option></select>
          </label>
          <input value={search} onChange={(event) => { setSearch(event.target.value); setPage(0); }} placeholder="Search reviews" className="min-h-10 flex-1 rounded-lg border px-3 text-sm dark:bg-[#111827]" />
        </div>
        {loading ? <p role="status" className="text-sm text-[#64748B]">Loading reviews…</p>
          : items.length === 0 ? <p className="text-sm text-[#64748B]">No reviews match these filters.</p>
            : items.map((review) => <article key={review.id} className="space-y-3 border-t border-[#E2E8F0] pt-4 dark:border-[#374151]">
              <div className="flex flex-wrap items-start justify-between gap-2">
                <div><h2 className="font-semibold">{review.propertyName || 'Your property'}</h2><p className="text-xs text-[#64748B]">{review.displayName} · {new Date(review.createdAt).toLocaleDateString('en-IN')} · {review.overallRating}/5 ★{review.reviewStatus === 'RESTRICTED' ? ' · Review restricted' : ''}</p></div>
                <span className="text-xs text-[#64748B]">{review.openReportCount ? `${review.openReportCount} open report(s)` : ''}</span>
              </div>
              {review.title && <h3 className="font-medium">{review.title}</h3>}
              {review.reviewText && <p className="whitespace-pre-wrap text-sm">{review.reviewText}</p>}
              {Object.keys(review.categoryRatings).length > 0 && <p className="text-xs text-[#64748B]">{Object.entries(review.categoryRatings).map(([code, value]) => `${code.replaceAll('_', ' ')} ${value}/5`).join(' · ')}</p>}
              {review.response && <div className="rounded-lg bg-emerald-50 p-3 text-sm dark:bg-emerald-950/30"><strong>Your response · {review.response.status}</strong><p>{review.response.text}</p>{!review.response.isCurrentReviewRevision && <p className="mt-1 text-xs text-amber-700">This response predates the tenant's latest review edit.</p>}</div>}
              <div className="flex flex-wrap gap-2">
                {review.reviewStatus === 'PUBLISHED' && <button type="button" onClick={() => { setResponseTarget(review); setResponseText(review.response?.text ?? ''); }} className="inline-flex min-h-10 items-center gap-1 rounded-lg border px-3 text-sm font-semibold text-[#047857]"><MessageSquareReply className="h-4 w-4" />{review.response ? 'Edit response' : 'Respond'}</button>}
                {review.response && <button type="button" disabled={busy} onClick={() => void removeResponse(review.id)} className="min-h-10 rounded-lg border px-3 text-sm text-red-700 disabled:opacity-50">Delete response</button>}
                {!review.reported && <button type="button" onClick={() => { setReportTarget(review); setReportReason(''); }} className="inline-flex min-h-10 items-center gap-1 rounded-lg border px-3 text-sm text-red-700"><Flag className="h-4 w-4" />Report</button>}
              </div>
            </article>)}
        {!loading && totalCount > PAGE_SIZE && <nav className="flex items-center justify-between text-sm" aria-label="Owner review pages">
          <button type="button" disabled={page === 0} onClick={() => setPage((value) => value - 1)} className="min-h-10 rounded-lg border px-3 disabled:opacity-50">Previous</button><span>Page {page + 1} of {Math.ceil(totalCount / PAGE_SIZE)}</span><button type="button" disabled={(page + 1) * PAGE_SIZE >= totalCount} onClick={() => setPage((value) => value + 1)} className="min-h-10 rounded-lg border px-3 disabled:opacity-50">Next</button>
        </nav>}
      </section>
      {responseTarget && <form onSubmit={submitResponse} className="rounded-xl border border-[#E2E8F0] bg-white p-4 dark:border-[#374151] dark:bg-[#111827]">
        <div className="flex justify-between"><h2 className="font-semibold">Response to {responseTarget.displayName}</h2><button type="button" onClick={() => setResponseTarget(null)} className="text-sm underline">Close</button></div>
        <textarea required minLength={1} maxLength={1000} value={responseText} onChange={(event) => setResponseText(event.target.value)} rows={4} className="mt-3 w-full rounded-lg border bg-white p-3 text-sm dark:bg-[#111827]" placeholder="Write a helpful public response" />
        <button type="submit" disabled={busy || responseText.trim().length === 0} className="mt-2 min-h-10 rounded-lg bg-[#047857] px-4 text-sm font-semibold text-white disabled:opacity-50">{busy ? 'Publishing…' : 'Publish response'}</button>
      </form>}
      {reportTarget && <form onSubmit={submitReport} className="rounded-xl border border-red-200 bg-white p-4 dark:bg-[#111827]">
        <div className="flex justify-between"><h2 className="font-semibold">Report this review</h2><button type="button" onClick={() => setReportTarget(null)} className="text-sm underline">Close</button></div>
        <p className="mt-1 text-sm text-[#64748B]">Only report content that may violate the review policy.</p>
        <textarea required minLength={3} maxLength={500} value={reportReason} onChange={(event) => setReportReason(event.target.value)} rows={3} className="mt-3 w-full rounded-lg border bg-white p-3 text-sm dark:bg-[#111827]" placeholder="Explain the concern" />
        <button type="submit" disabled={busy || reportReason.trim().length < 3} className="mt-2 min-h-10 rounded-lg bg-red-700 px-4 text-sm font-semibold text-white disabled:opacity-50">{busy ? 'Submitting…' : 'Submit report'}</button>
      </form>}
    </main>
  );
};
