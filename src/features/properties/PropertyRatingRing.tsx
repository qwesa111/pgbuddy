import React from 'react';
import { Star } from 'lucide-react';

export function PropertyRatingRing({ average, ratings = 0, loading = false, unavailable = false }: { average?: number | null; ratings?: number; loading?: boolean; unavailable?: boolean }) {
  const valid = !loading && !unavailable && ratings > 0 && typeof average === 'number' && Number.isFinite(average) && average >= 0 && average <= 5;
  const circumference = 2 * Math.PI * 39;
  return <span className="pg-rating-ring" aria-label={valid ? `${average.toFixed(1)} out of 5, ${ratings} ratings` : loading ? 'Loading ratings' : unavailable ? 'Ratings unavailable' : 'No ratings'}>
    <svg viewBox="0 0 92 92" aria-hidden="true"><circle className="pg-ring-track" cx="46" cy="46" r="39" />
      <circle key={valid ? average : 'empty'} className="pg-ring-progress" cx="46" cy="46" r="39" strokeDasharray={circumference}
        style={{ '--ring-length': circumference, '--ring-offset': circumference * (1 - (valid ? average / 5 : 0)) } as React.CSSProperties} />
    </svg>
    <span className="pg-ring-value">{valid ? <><strong>{average.toFixed(1)} <Star size={12} /></strong><small>{ratings} {ratings === 1 ? 'Rating' : 'Ratings'}</small></> : <small>{loading ? 'Loading ratings...' : unavailable ? 'Ratings unavailable' : 'No ratings'}</small>}</span>
  </span>;
}
