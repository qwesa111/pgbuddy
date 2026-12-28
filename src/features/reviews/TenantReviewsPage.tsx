import React from 'react';
import { useLocation, useNavigate } from 'react-router-dom';
import { Star } from 'lucide-react';
import { TenantReviewEntryCard, useTenantReviewData } from './TenantReviewEntryCard';

export const TenantReviewsPage: React.FC = () => {
  const { eligibility, reviews, loading, error, refresh } = useTenantReviewData();
  const navigate = useNavigate();
  const location = useLocation();

  const openReview = (propertyId: string, mode: 'view' | 'edit') => {
    navigate(`/tenant/reviews/${encodeURIComponent(propertyId)}`, {
      state: { from: `${location.pathname}${location.search}`, mode },
    });
  };

  return (
    <main className="tenant-stack tenant-page pb-20">
      <header className="tenant-section-heading">
        <div><p className="text-xs font-semibold uppercase tracking-wide text-[#047857]">Verified stays</p><h1>My Reviews</h1></div>
      </header>
      <p className="text-sm text-[#64748B]">Share feedback about PGs where you have a verified stay. Your review and owner responses remain manageable here.</p>
      {error && <p role="alert" className="tenant-panel text-sm text-red-700">{error} <button type="button" className="tenant-text-action ml-2" onClick={refresh}>Retry</button></p>}

      <section className="tenant-panel space-y-3">
        <h2 className="font-semibold">Eligible stays</h2>
        {loading ? <p role="status">Loading eligible stays…</p>
          : eligibility.length === 0
            ? <p className="text-sm text-[#64748B]">No active or recently checked-out eligible stays were found.</p>
            : eligibility.map((stay) => (
              <TenantReviewEntryCard
                key={stay.propertyId}
                propertyId={stay.propertyId}
                propertyName={stay.propertyName}
                eligibility={stay}
                review={reviews.find((item) => item.propertyId === stay.propertyId) ?? null}
                loading={false}
                error={error}
                onRetry={refresh}
                onDeleted={refresh}
              />
            ))}
      </section>

      <section className="space-y-3">
        <h2 className="font-semibold">Your submitted reviews</h2>
        {!loading && reviews.length === 0 && <p className="tenant-panel text-sm text-[#64748B]">You have not submitted a review yet.</p>}
        {reviews.map((review) => <article key={review.id} className="tenant-panel space-y-3">
          <div className="flex flex-wrap items-start justify-between gap-3">
            <div className="min-w-0">
              <h3 className="font-semibold">{review.propertyName}</h3>
              <p className="mt-1 flex items-center gap-1 text-sm font-semibold text-amber-700 dark:text-amber-300"><Star size={16} fill="currentColor" />{review.overallRating} / 5 · {review.status.replaceAll('_', ' ')}</p>
              {review.title && <p className="mt-1 text-sm font-medium">{review.title}</p>}
              <p className="mt-1 text-xs text-[#64748B]">{new Date(review.createdAt).toLocaleDateString('en-IN')}</p>
            </div>
            <div className="flex shrink-0 gap-2">
              <button type="button" onClick={() => openReview(review.propertyId, 'view')} className="min-h-10 rounded-lg border px-3 text-sm font-semibold">View</button>
              <button type="button" onClick={() => openReview(review.propertyId, 'edit')} className="min-h-10 rounded-lg bg-[#047857] px-3 text-sm font-semibold text-white">Edit</button>
            </div>
          </div>
          {review.reviewText && <p className="line-clamp-3 whitespace-pre-wrap text-sm text-[#475569] dark:text-[#CBD5E1]">{review.reviewText}</p>}
        </article>)}
      </section>
    </main>
  );
};
