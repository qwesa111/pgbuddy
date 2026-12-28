import React, { useEffect, useRef, useState } from 'react';
import { Flag, Star, ThumbsUp, CircleCheck } from 'lucide-react';
import { useAuth } from '../../auth/AuthContext';
import {
  getReviewMediaUrl,
  listPublicReviews,
  REVIEW_CATEGORIES,
  reportReview,
  toggleReviewHelpful,
  type PublicReview,
  type ReviewCategoryCode,
  type ReviewSummary,
} from './reviewApi';

import { PropertyRatingRing } from '../properties/PropertyRatingRing';
import { HomeSection } from '../../pages/tenant/tenantHomeMotion';

const PAGE_SIZE = 5;

export const PropertyReviewsSection: React.FC<{ propertyId: string; summary: ReviewSummary | null; summaryLoading: boolean; summaryError: string; retrySummary: () => void }> = ({ propertyId, summary, summaryLoading, summaryError, retrySummary }) => {
  const auth = useAuth();
  const [items, setItems] = useState<PublicReview[]>([]);
  const [totalCount, setTotalCount] = useState<number | null>(null);
  const [hasMore, setHasMore] = useState(false);
  const cursor = useRef<{ offset: number; total: number; buffer: PublicReview[]; written: number }>({ offset: 0, total: Infinity, buffer: [], written: 0 });
  const [rating, setRating] = useState('');
  const [categoryCode, setCategoryCode] = useState<ReviewCategoryCode | ''>('');
  const [categoryMinRating, setCategoryMinRating] = useState('');
  const [photosOnly, setPhotosOnly] = useState(false);
  const [sort, setSort] = useState<'NEWEST' | 'OLDEST' | 'HIGHEST' | 'LOWEST' | 'MOST_HELPFUL'>('NEWEST');
  const [page, setPage] = useState(0);
  const [retry, setRetry] = useState(0);
  const requestPending = useRef(false);
  const [newIds, setNewIds] = useState<string[]>([]);
  const [mediaUrls, setMediaUrls] = useState<Record<string, string>>({});
  const [votedIds, setVotedIds] = useState<Set<string>>(new Set());
  const [reportId, setReportId] = useState('');
  const [reasonCode, setReasonCode] = useState('SPAM');
  const [explanation, setExplanation] = useState('');
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState('');
  const [busy, setBusy] = useState(false);

  useEffect(() => {
    let active = true;
    requestPending.current = true;
    setLoading(true); setError('');
    if (page === 0) { setItems([]); setTotalCount(null); setHasMore(false); }
    const load = async () => {
      // The RPC also returns rating-only entries. Scan authorized bounded pages,
      // retaining extra written reviews so each click reveals five, without losing any.
      const next = page === 0 ? { offset: 0, total: Infinity, buffer: [] as PublicReview[], written: 0 }
        : { ...cursor.current, buffer: [...cursor.current.buffer] };
      while (active && next.buffer.length <= PAGE_SIZE && next.offset < next.total) {
        const result = await listPublicReviews({
          propertyId, rating: rating ? Number(rating) : null,
          categoryCode: categoryCode || null, categoryMinRating: categoryMinRating ? Number(categoryMinRating) : null,
          photosOnly, sort, limit: PAGE_SIZE, offset: next.offset,
        });
        if (!active) return;
        next.total = result.totalCount;
        next.offset += result.items.length;
        const written = result.items.filter(item => Boolean(item.title?.trim() || item.reviewText?.trim()));
        next.buffer.push(...written); next.written += written.length;
        if (!result.items.length) next.offset = next.total;
      }
      if (!active) return;
      const additions = next.buffer.splice(0, PAGE_SIZE);
      cursor.current = next;
      setNewIds(additions.map(item => item.id));
      setItems(current => {
        const previous = page === 0 ? [] : current;
        const seen = new Set(previous.map(item => item.id));
        return [...previous, ...additions.filter(item => !seen.has(item.id) && Boolean(seen.add(item.id)))];
      });
      // A filtered written total is reliable only after scanning all matching rows.
      setTotalCount(next.offset >= next.total ? next.written : null);
      setHasMore(next.buffer.length > 0 || next.offset < next.total);
    };
    void load().catch((reason: unknown) => {
      if (active) setError(reason instanceof Error ? reason.message : 'Reviews could not be loaded.');
    }).finally(() => {
      if (active) { setLoading(false); requestPending.current = false; }
    });
    return () => { active = false; };
  }, [propertyId, rating, categoryCode, categoryMinRating, photosOnly, sort, page, retry]);

  useEffect(() => {
    let active = true;
    const ids = items.flatMap((review) => review.media.map((media) => media.id))
      .filter((id) => !mediaUrls[id]);
    if (ids.length) {
      void Promise.all(ids.map(async (id) => [id, await getReviewMediaUrl(id)] as const))
        .then((entries) => { if (active) setMediaUrls((current) => ({ ...current, ...Object.fromEntries(entries) })); })
        .catch((reason: unknown) => { if (active) setError(reason instanceof Error ? reason.message : 'Review images could not be loaded.'); });
    }
    return () => { active = false; };
  }, [items, mediaUrls]);

  const displayedTotal = totalCount ?? (!rating && !categoryCode && !photosOnly ? summary?.writtenReviews ?? null : null);

  const vote = async (reviewId: string) => {
    setBusy(true);
    setError('');
    try {
      const result = await toggleReviewHelpful(reviewId);
      setItems((current) => current.map((item) => item.id === reviewId ? { ...item, helpfulCount: result.helpfulCount } : item));
      setVotedIds((current) => {
        const next = new Set(current);
        if (result.voted) next.add(reviewId);
        else next.delete(reviewId);
        return next;
      });
    } catch (reason) {
      setError(reason instanceof Error ? reason.message : 'Your vote could not be saved.');
    } finally {
      setBusy(false);
    }
  };

  const submitReport = async (event: React.FormEvent) => {
    event.preventDefault();
    if (!reportId || busy) return;
    setBusy(true);
    setError('');
    try {
      await reportReview({ reviewId: reportId, reasonCode, explanation });
      setReportId('');
      setExplanation('');
    } catch (reason) {
      setError(reason instanceof Error ? reason.message : 'The report could not be submitted.');
    } finally {
      setBusy(false);
    }
  };

  return (
    <section className="pg-reviews space-y-4" aria-labelledby="property-reviews-title">
      <h2 id="property-reviews-title">Tenant Reviews</h2>
      <p className="pg-muted">Reviews from verified stays</p>
      {summaryLoading && <p className="pg-muted" role="status">Loading rating summary...</p>}
      {summaryError && <p role="alert" className="pg-muted">Ratings unavailable. <button type="button" onClick={retrySummary}>Retry ratings</button></p>}
      {summary && <>
        <div className="pg-review-summary pg-card"><div><PropertyRatingRing average={summary.overallAverage} ratings={summary.totalRatings}/><p className="pg-muted">Overall Rating</p></div><div className="pg-distribution">{[5,4,3,2,1].map(stars => <div key={stars}><span>{stars} <Star size={11}/></span><progress max={summary.totalRatings || 1} value={summary.distribution[String(stars)] ?? 0} aria-label={`${stars} stars`}/><span>{summary.distribution[String(stars)] ?? 0}</span></div>)}</div></div>
        <div className="pg-review-categories">{REVIEW_CATEGORIES.map(category => <div key={category.code}><CircleCheck size={17}/><span>{category.label}</span><strong>{summary.categories?.[category.code]?.average != null ? `${summary.categories[category.code].average?.toFixed(1)}/5` : 'Unavailable'}</strong></div>)}</div>
        <p className="pg-muted">{summary.writtenReviews} written reviews / {summary.positivePercentage == null ? 'Positive percentage unavailable' : `${summary.positivePercentage}% positive`}</p>
      </>}
      <details className="pg-card pg-review-filters"><summary>Filter &amp; Sort Reviews</summary><div className="pg-review-filter-options">

        <label className="text-xs">Rating
          <select value={rating} onChange={(event) => { setRating(event.target.value); setPage(0); }} className="ml-2 min-h-9 rounded-lg border bg-white px-2 dark:bg-[#111827]">
            <option value="">All</option>{[5, 4, 3, 2, 1].map((value) => <option key={value} value={value}>{value} stars</option>)}
          </select>
        </label>
        <label className="text-xs">Sort
          <select value={sort} onChange={(event) => { setSort(event.target.value as typeof sort); setPage(0); }} className="ml-2 min-h-9 rounded-lg border bg-white px-2 dark:bg-[#111827]">
            <option value="NEWEST">Newest</option><option value="OLDEST">Oldest</option><option value="HIGHEST">Highest rated</option><option value="LOWEST">Lowest rated</option><option value="MOST_HELPFUL">Most helpful</option>
          </select>
        </label>
        <label className="text-xs">Category
          <select value={categoryCode} onChange={(event) => { setCategoryCode(event.target.value as ReviewCategoryCode | ''); setPage(0); }} className="ml-2 min-h-9 rounded-lg border bg-white px-2 dark:bg-[#111827]">
            <option value="">All categories</option>{REVIEW_CATEGORIES.map((category) => <option key={category.code} value={category.code}>{category.label}</option>)}
          </select>
        </label>
        {categoryCode && <label className="text-xs">Minimum category rating
          <select value={categoryMinRating} onChange={(event) => { setCategoryMinRating(event.target.value); setPage(0); }} className="ml-2 min-h-9 rounded-lg border bg-white px-2 dark:bg-[#111827]">
            <option value="">Any</option>{[5, 4, 3, 2, 1].map((value) => <option key={value} value={value}>{value}+</option>)}
          </select>
        </label>}
        <label className="flex items-center gap-1 text-xs"><input type="checkbox" checked={photosOnly} onChange={(event) => { setPhotosOnly(event.target.checked); setPage(0); }} />Photos only</label>
      </div></details>
      {error && <p role="alert" className="rounded-lg bg-red-50 p-3 text-sm text-red-700">{error} <button type="button" disabled={loading} onClick={() => setRetry(value => value + 1)}>Retry</button></p>}
      {loading && page === 0 ? <p role="status" className="text-sm text-[#64748B]">Loading reviews…</p>
        : items.length === 0 ? <p className="text-sm text-[#64748B]">No reviews match these filters.</p>
          : items.map((review) => <HomeSection key={review.id} className={`pg-card pg-review-card space-y-2 ${newIds.includes(review.id) ? 'pg-review-new' : ''}`} style={{ '--review-delay': `${Math.max(0,newIds.indexOf(review.id))*45}ms` } as React.CSSProperties}>
            <div className="flex flex-wrap items-center justify-between gap-2">
              <div className="pg-review-person"><span className="pg-review-initials" aria-hidden="true">{(review.displayName || 'Tenant').trim().split(/\s+/).slice(0,2).map(word => word[0]).join('').toUpperCase()}</span><div><strong>{review.displayName || 'Tenant'}</strong>{review.verifiedTenant && <p className="pg-muted">Verified tenant</p>}</div></div>
              <time className="text-xs text-[#64748B]" dateTime={review.createdAt}>{new Date(review.createdAt).toLocaleDateString('en-IN')}</time>
            </div>
            <p className="font-semibold text-amber-700 dark:text-amber-300">{review.overallRating} / 5 ★</p>
            {review.title && <h3 className="font-medium">{review.title}</h3>}
            {review.reviewText && <p className="whitespace-pre-wrap text-sm">{review.reviewText}</p>}
            {Object.keys(review.categoryRatings).length > 0 && <details className="pg-more"><summary>Category scores</summary><div className="pg-chips">
              {(Object.entries(review.categoryRatings) as Array<[ReviewCategoryCode, number]>).map(([code, value]) => <span key={code} className="rounded-full bg-slate-100 px-2 py-1 text-[11px] dark:bg-slate-800">{code.replaceAll('_', ' ')}: {value}/5</span>)}
            </div></details>}
            {review.media.length > 0 && <div className="pg-review-photos">{review.media.map((media) => mediaUrls[media.id]
              ? <img key={media.id} src={mediaUrls[media.id]} alt="Tenant review photograph" className="h-24 w-24 rounded-lg object-cover" />
              : <span key={media.id} className="grid h-24 w-24 place-items-center rounded-lg bg-slate-100 text-xs">Loading…</span>)}</div>}
            {review.ownerResponse && <div className="rounded-lg bg-emerald-50 p-3 text-sm dark:bg-emerald-950/30"><strong>Owner Response</strong><p>{review.ownerResponse.text}</p><time className="pg-muted" dateTime={review.ownerResponse.updatedAt}>{new Date(review.ownerResponse.updatedAt).toLocaleDateString('en-IN')}{review.ownerResponse.edited ? ' (edited)' : ''}</time></div>}
            <div className="flex gap-3 text-xs">
              {auth.role === 'TENANT' && <button type="button" disabled={busy} aria-pressed={votedIds.has(review.id)} onClick={() => void vote(review.id)} className="inline-flex min-h-9 items-center gap-1 text-[#047857]"><ThumbsUp className="h-4 w-4" />{votedIds.has(review.id) ? 'Marked helpful' : 'Helpful'} ({review.helpfulCount})</button>}
              {auth.user && <button type="button" onClick={() => setReportId(review.id)} className="inline-flex min-h-9 items-center gap-1 text-red-700"><Flag className="h-4 w-4" />Report</button>}
            </div>
          </HomeSection>)}
      {items.length > 0 && <div className="pg-review-more"><p className="pg-muted">Showing {items.length}{displayedTotal === null ? '' : ` of ${displayedTotal}`}  reviews</p>
        {!error && hasMore && <button type="button" className="pg-primary" disabled={loading} onClick={() => {
          if (requestPending.current) return;
          requestPending.current = true; setPage(value => value+1);
        }}>{loading ? 'Loading reviews...' : 'View More Reviews'}</button>}
      </div>}
      {reportId && <form onSubmit={submitReport} className="space-y-3 rounded-xl border border-red-200 p-3">
        <div className="flex justify-between"><strong className="text-sm">Report content</strong><button type="button" onClick={() => setReportId('')} className="text-sm underline">Cancel</button></div>
        <label className="block text-sm">Reason
          <select value={reasonCode} onChange={(event) => setReasonCode(event.target.value)} className="mt-1 min-h-10 w-full rounded-lg border bg-white px-3 dark:bg-[#111827]">
            <option value="SPAM">Spam</option><option value="ABUSIVE_LANGUAGE">Abusive language</option><option value="HARASSMENT">Harassment</option><option value="PERSONAL_INFORMATION">Personal information</option><option value="INAPPROPRIATE_PHOTOS">Inappropriate photos</option><option value="SUSPECTED_FRAUD">Suspected fraud</option><option value="UNRELATED_CONTENT">Unrelated content</option><option value="OTHER">Other</option>
          </select>
        </label>
        <textarea maxLength={500} value={explanation} onChange={(event) => setExplanation(event.target.value)} placeholder="Optional details" className="w-full rounded-lg border bg-white p-3 text-sm dark:bg-[#111827]" />
        <button type="submit" disabled={busy} className="min-h-10 rounded-lg bg-red-700 px-3 text-sm font-semibold text-white disabled:opacity-50">{busy ? 'Submitting…' : 'Submit report'}</button>
      </form>}
    </section>
  );
};
