import React, { useCallback, useEffect, useState } from 'react';
import { useLocation, useNavigate } from 'react-router-dom';
import { MessageSquareText, ShieldCheck, Star, X } from 'lucide-react';
import {
  getReviewMediaUrl,
  getTenantReviewEligibility,
  listAllTenantReviews,
  REVIEW_CATEGORIES,
  deleteTenantReview,
  type ReviewEligibility,
  type ReviewCategoryCode,
  type TenantReview,
} from './reviewApi';

export function useTenantReviewData() {
  const [eligibility, setEligibility] = useState<ReviewEligibility[]>([]);
  const [reviews, setReviews] = useState<TenantReview[]>([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState('');
  const [retry, setRetry] = useState(0);

  const refresh = useCallback(() => setRetry((value) => value + 1), []);

  useEffect(() => {
    let active = true;
    setLoading(true);
    setError('');
    void Promise.all([getTenantReviewEligibility(), listAllTenantReviews()])
      .then(([eligible, tenantReviews]) => {
        if (!active) return;
        setEligibility(eligible.items);
        setReviews(tenantReviews);
      })
      .catch((reason: unknown) => {
        if (active) setError(reason instanceof Error ? reason.message : 'Review information could not be loaded.');
      })
      .finally(() => {
        if (active) setLoading(false);
      });
    return () => { active = false; };
  }, [retry]);

  return { eligibility, reviews, loading, error, refresh };
}

export const TenantReviewEntryCard: React.FC<{
  propertyId: string;
  propertyName?: string;
  sharingType?: string;
  rateLabel?: string;
  eligibility: ReviewEligibility | null;
  review: TenantReview | null;
  loading?: boolean;
  error?: string;
  onRetry?: () => void;
  onDeleted?: () => void;
  detailed?: boolean;
  verifiedStay?: boolean;
}> = ({ propertyId, propertyName, sharingType, rateLabel = 'Rate My PG', eligibility, review, loading = false, error = '', onRetry, onDeleted, detailed = false, verifiedStay }) => {
  const navigate = useNavigate();
  const location = useLocation();
  const [mediaUrls, setMediaUrls] = useState<Record<string, string>>({});
  const [mediaError, setMediaError] = useState('');
  const [mediaRetry, setMediaRetry] = useState(0);
  const [deleteBusy, setDeleteBusy] = useState(false);
  const [deleteError, setDeleteError] = useState('');
  const [deleted, setDeleted] = useState(false);
  const [previewMediaId, setPreviewMediaId] = useState('');

  const verified = verifiedStay ?? !detailed;
  const previewUrl = previewMediaId ? mediaUrls[previewMediaId] : '';

  useEffect(() => {
    setDeleted(false);
    setPreviewMediaId('');
    setMediaError('');
  }, [review?.id]);

  useEffect(() => {
    if (!previewMediaId) return;
    const closeOnEscape = (event: KeyboardEvent) => {
      if (event.key === 'Escape') setPreviewMediaId('');
    };
    document.addEventListener('keydown', closeOnEscape);
    return () => document.removeEventListener('keydown', closeOnEscape);
  }, [previewMediaId]);

  useEffect(() => {
    let active = true;
    const ids = review?.media.map((media) => media.id).filter((id) => !mediaUrls[id]) ?? [];
    if (ids.length) {
      setMediaError('');
      void Promise.all(ids.map(async (id) => [id, await getReviewMediaUrl(id)] as const))
        .then((entries) => {
          if (active) setMediaUrls((current) => ({ ...current, ...Object.fromEntries(entries) }));
        })
        .catch((reason: unknown) => {
          if (active) setMediaError(reason instanceof Error ? reason.message : 'Review photos could not be loaded.');
        });
    }
    return () => { active = false; };
  }, [review, mediaUrls, mediaRetry]);

  const openReview = (options: { rating?: number; mode?: 'view' | 'edit' } = {}) => {
    navigate(`/tenant/reviews/${encodeURIComponent(propertyId)}`, {
      state: {
        from: `${location.pathname}${location.search}`,
        initialRating: options.rating,
        mode: options.mode,
        sharingType,
      },
    });
  };

  const removeReview = async () => {
    if (!review || deleteBusy || !window.confirm('Delete your review? Its text and ratings will be removed from public view.')) return;
    setDeleteBusy(true);
    setDeleteError('');
    try {
      await deleteTenantReview(review.id);
      setDeleted(true);
      onDeleted?.();
    } catch (reason) {
      setDeleteError(reason instanceof Error ? reason.message : 'The review could not be deleted.');
    } finally {
      setDeleteBusy(false);
    }
  };

  if (loading) {
    return <section className={`tenant-panel animate-pulse${detailed ? ' tenant-my-pg-review-loading' : ''}`} role="status" aria-label="Loading review information">
      <div className="h-5 w-48 rounded bg-slate-200 dark:bg-slate-700" />
      <div className="mt-3 h-4 w-64 max-w-full rounded bg-slate-200 dark:bg-slate-700" />
      <div className="mt-4 h-10 w-full rounded bg-slate-200 dark:bg-slate-700" />
    </section>;
  }

  if (error) {
    return <section className={`tenant-panel${detailed ? ' tenant-my-pg-review' : ''}`} role="alert">
      <p className="text-sm text-red-700 dark:text-red-300">Review information could not be loaded. {error}</p>
      {onRetry && <button type="button" className="tenant-text-action mt-2" onClick={onRetry}>Retry</button>}
    </section>;
  }

  if (review && !deleted) {
    if (detailed) {
      const categories = REVIEW_CATEGORIES.flatMap((category) => {
        const rating = review.categoryRatings[category.code];
        return typeof rating === 'number' && Number.isFinite(rating)
          ? [{ ...category, rating }]
          : [];
      });

      return <>
        <section className="tenant-panel tenant-review-entry tenant-my-pg-review" aria-label={`Your review of ${review.propertyName || propertyName || 'this PG'}`}>
          <div className="tenant-my-pg-review-heading">
            <span className="tenant-my-pg-review-icon"><MessageSquareText size={21} aria-hidden="true" /></span>
            <div className="tenant-my-pg-review-title">
              <h2>My Review</h2>
              <p>{review.status.replaceAll('_', ' ')}</p>
            </div>
            {verified ? <span className="tenant-my-pg-verified"><ShieldCheck size={16} aria-hidden="true" />Verified stay</span> : null}
          </div>
          <div className="tenant-my-pg-overall-rating">
            <TenantReviewRatingStars rating={review.overallRating} />
            <strong>{review.overallRating.toFixed(1)}<span> / 5</span></strong>
          </div>
          {review.title ? <h3 className="tenant-my-pg-review-title-text">{review.title}</h3> : null}
          {review.reviewText ? <p className="tenant-my-pg-review-text">{review.reviewText}</p> : null}
          <p className="tenant-my-pg-review-date">Submitted {new Date(review.createdAt).toLocaleDateString('en-IN', { timeZone: 'Asia/Kolkata', day: 'numeric', month: 'long', year: 'numeric' })}</p>
          {categories.length
            ? <div className="tenant-my-pg-rating-breakdown" aria-label="Category ratings">
                {categories.map((category) => (
                  <div key={category.code} className="tenant-my-pg-rating-row">
                    <span>{category.label}</span>
                    <div className="tenant-my-pg-rating-track" aria-hidden="true">
                      <span style={{ width: `${Math.min(5, Math.max(0, category.rating)) * 20}%` }} />
                    </div>
                    <strong>{category.rating}/5</strong>
                  </div>
                ))}
              </div>
            : null}
          {review.media.length
            ? <div className="tenant-my-pg-review-photos" aria-label="Review photos">
                {review.media.map((media, index) => mediaUrls[media.id]
                  ? <button
                      key={media.id}
                      type="button"
                      aria-label={`View review photo ${index + 1} full size`}
                      onClick={() => setPreviewMediaId(media.id)}
                    ><img src={mediaUrls[media.id]} alt={`Photo ${index + 1} attached to your review`} /></button>
                  : <span key={media.id} className="tenant-my-pg-review-photo-placeholder" role="status">Loading photo</span>)}
              </div>
            : null}
          {mediaError
            ? <div className="tenant-my-pg-media-error" role="alert">
                <p>{mediaError}</p>
                <button type="button" onClick={() => setMediaRetry((value) => value + 1)}>Retry review photos</button>
              </div>
            : null}
          {review.response
            ? <div className="tenant-my-pg-owner-response">
                <h3>PG owner response</h3>
                <p>{review.response.text}</p>
                <small>{new Date(review.response.createdAt).toLocaleDateString('en-IN', { timeZone: 'Asia/Kolkata', day: 'numeric', month: 'short', year: 'numeric' })}</small>
                {!review.response.isCurrentReviewRevision
                  ? <p className="tenant-my-pg-response-note">This response predates your latest review edit.</p>
                  : null}
              </div>
            : null}
          {deleteError ? <p role="alert" className="tenant-my-pg-media-error">{deleteError}</p> : null}
          <div className="tenant-my-pg-review-actions">
            <button type="button" disabled={deleteBusy} onClick={() => openReview({ mode: 'view' })}>View My Review</button>
            <div>
              <button type="button" disabled={deleteBusy} onClick={() => openReview({ mode: 'edit' })}>Edit Review</button>
              <button type="button" disabled={deleteBusy} onClick={() => void removeReview()}>{deleteBusy ? 'Deleting…' : 'Delete Review'}</button>
            </div>
          </div>
        </section>
        {previewUrl
          ? <div
              className="tenant-my-pg-photo-viewer"
              role="dialog"
              aria-modal="true"
              aria-label="Review photo"
              onClick={(event) => {
                if (event.target === event.currentTarget) setPreviewMediaId('');
              }}
            >
              <button type="button" className="tenant-my-pg-photo-close" aria-label="Close photo" onClick={() => setPreviewMediaId('')}><X size={22} /></button>
              <img src={previewUrl} alt="Full-size photo attached to your review" />
            </div>
          : null}
      </>;
    }

    return <section className="tenant-panel tenant-review-entry" aria-label={`Your review of ${review.propertyName || propertyName || 'this PG'}`}>
      <div className="flex items-start gap-3">
        <span className="grid h-10 w-10 shrink-0 place-items-center rounded-full bg-amber-50 text-amber-600 dark:bg-amber-950/40 dark:text-amber-300"><MessageSquareText size={20} /></span>
        <div className="min-w-0 flex-1">
          <div className="flex flex-wrap items-center justify-between gap-2">
            <h2 className="text-base font-semibold">My Review</h2>
            {verified ? <span className="inline-flex items-center gap-1 text-xs text-emerald-700 dark:text-emerald-300"><ShieldCheck size={15} />Verified stay</span> : null}
          </div>
          <p className="mt-1 flex items-center gap-1 text-sm font-semibold text-amber-700 dark:text-amber-300">
            <Star size={16} fill="currentColor" /> {review.overallRating} / 5
          </p>
          {review.title && <p className="mt-1 truncate text-sm font-medium">{review.title}</p>}
          {review.reviewText && <p className="mt-2 line-clamp-3 whitespace-pre-wrap text-sm text-[var(--tenant-muted)]">{review.reviewText}</p>}
          <p className="mt-2 text-xs text-[var(--tenant-muted)]">{new Date(review.createdAt).toLocaleDateString('en-IN')} · {review.status.replaceAll('_', ' ')}</p>
          {Object.keys(review.categoryRatings).length > 0 && <div className="mt-2 flex flex-wrap gap-1.5">
            {(Object.entries(review.categoryRatings) as Array<[ReviewCategoryCode, number]>).map(([code, value]) => (
              <span key={code} className="rounded-full bg-slate-100 px-2 py-1 text-[11px] dark:bg-slate-800">
                {REVIEW_CATEGORIES.find((category) => category.code === code)?.label || code}: {value}/5
              </span>
            ))}
          </div>}
          {review.media.length > 0 && <div className="mt-2 flex flex-wrap gap-2">
            {review.media.map((media) => mediaUrls[media.id]
              ? <img key={media.id} src={mediaUrls[media.id]} alt="Photo attached to your review" className="h-16 w-16 rounded-lg object-cover" />
              : <span key={media.id} className="grid h-16 w-16 place-items-center rounded-lg bg-slate-100 text-[10px] dark:bg-slate-800">Loading photo</span>)}
          </div>}
          {mediaError && <p role="alert" className="mt-2 text-xs text-red-700 dark:text-red-300">{mediaError}</p>}
          {review.response && <div className="mt-2 text-sm text-[var(--tenant-muted)]">
            <p className="line-clamp-2">Owner response: {review.response.text}</p>
            {!review.response.isCurrentReviewRevision && <p className="mt-1 text-xs text-amber-700 dark:text-amber-300">Response predates your latest review edit.</p>}
          </div>}
          {deleteError && <p role="alert" className="mt-2 text-xs text-red-700 dark:text-red-300">{deleteError}</p>}
        </div>
      </div>
      <div className="mt-3 flex flex-wrap gap-2">
        <button type="button" disabled={deleteBusy} onClick={() => openReview({ mode: 'view' })} className="min-h-11 rounded-lg border border-[var(--tenant-border)] px-4 text-sm font-semibold">View My Review</button>
        <button type="button" disabled={deleteBusy} onClick={() => openReview({ mode: 'edit' })} className="min-h-11 rounded-lg bg-[var(--tenant-action)] px-4 text-sm font-semibold text-white">Edit Review</button>
        <button type="button" disabled={deleteBusy} onClick={() => void removeReview()} className="min-h-11 rounded-lg border border-red-200 px-4 text-sm font-semibold text-red-700 dark:text-red-300">{deleteBusy ? 'Deleting…' : 'Delete Review'}</button>
      </div>
    </section>;
  }

  return <section className={`tenant-panel tenant-review-entry${detailed ? ' tenant-my-pg-review' : ''}`} aria-label={`Rate ${propertyName || 'your PG'}`}>
    <div className="flex items-start gap-3">
      <span className="grid h-10 w-10 shrink-0 place-items-center rounded-full bg-amber-50 text-amber-600 dark:bg-amber-950/40 dark:text-amber-300"><MessageSquareText size={20} /></span>
      <div className="min-w-0 flex-1">
        <h2 className="text-base font-semibold">How is your PG experience?</h2>
        <p className="mt-1 text-sm text-[var(--tenant-muted)]">Your feedback helps other tenants find the right PG.</p>
      </div>
    </div>
    {eligibility?.canSubmit ? <>
      <div className="mt-3 flex items-center gap-1" role="group" aria-label="Choose a rating to start your review">
        {[1, 2, 3, 4, 5].map((rating) => <button key={rating} type="button" className="tenant-entry-star" aria-label={`Start a ${rating} star review`} onClick={() => openReview({ rating })}>
          <Star size={28} fill="currentColor" />
        </button>)}
      </div>
      <button type="button" onClick={() => openReview()} className="mt-3 min-h-11 w-full rounded-lg bg-[var(--tenant-action)] px-4 text-sm font-semibold text-white">{rateLabel}</button>
    </> : <p className="mt-3 rounded-lg bg-slate-50 p-3 text-sm text-[var(--tenant-muted)] dark:bg-slate-800/60">
      {eligibility?.eligibilityReason || 'You can review after your stay begins or within 30 days of checkout.'}
    </p>}
  </section>;
};

function TenantReviewRatingStars({ rating }: { rating: number }) {
  return <span className="tenant-my-pg-stars" role="img" aria-label={`${rating} out of 5 stars`}>
    {[1, 2, 3, 4, 5].map((star) => {
      const fill = Math.min(1, Math.max(0, rating - (star - 1)));
      return <span key={star} className="tenant-my-pg-star" style={{ '--star-fill': `${fill * 100}%` } as React.CSSProperties}>
        <Star className="tenant-my-pg-star-outline" aria-hidden="true" />
        <Star className="tenant-my-pg-star-fill" aria-hidden="true" />
      </span>;
    })}
  </span>;
}
