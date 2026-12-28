import React, { useEffect, useMemo, useRef, useState } from 'react';
import { useLocation, useNavigate, useParams } from 'react-router-dom';
import {
  ArrowLeft,
  BadgeIndianRupee,
  BedDouble,
  Camera,
  CheckCircle2,
  HeartHandshake,
  ImagePlus,
  MessageSquareText,
  ShieldCheck,
  Sparkles,
  Star,
  Utensils,
  Wifi,
  Wrench,
  X,
} from 'lucide-react';
import { SafeImage } from '../../components/ui/Primitives';
import { getCurrentStay, getStayHistory, type StayHistoryItem } from '../checkout/checkoutApi';
import { PaymentProofCamera } from '../rent/PaymentProofCamera';
import {
  deleteTenantReview,
  deleteTenantReviewMedia,
  getReviewMediaUrl,
  getTenantReviewEligibility,
  listAllTenantReviews,
  REVIEW_CATEGORIES,
  saveTenantReview,
  uploadTenantReviewMedia,
  type ReviewCategoryCode,
  type ReviewEligibility,
  type TenantReview,
} from './reviewApi';

type ReviewDraft = {
  reviewId: string | null;
  requestKey: string;
  propertyId: string;
  expectedRevision: number | null;
  overallRating: number | null;
  title: string;
  reviewText: string;
  categoryRatings: Partial<Record<ReviewCategoryCode, number>>;
  isAnonymous: boolean;
};

type PendingPhoto = {
  id: string;
  file: File;
  progress: number;
  status: 'ready' | 'uploading' | 'failed' | 'uploaded';
};

type StayDetails = Pick<StayHistoryItem, 'room_number' | 'bed_code' | 'property_id'> | null;

const MAX_PHOTO_BYTES = 5 * 1024 * 1024;
const MAX_PHOTOS = 4;
const ratingDescriptions: Record<number, string> = {
  1: 'Very Poor',
  2: 'Poor',
  3: 'Average',
  4: 'Good',
  5: 'Excellent',
};

const categoryIcons: Record<ReviewCategoryCode, React.ComponentType<{ size?: number; className?: string }>> = {
  FOOD_QUALITY: Utensils,
  CLEANLINESS: Sparkles,
  MAINTENANCE: Wrench,
  OWNER_BEHAVIOUR: HeartHandshake,
  ROOM_FACILITIES: BedDouble,
  SAFETY_SECURITY: ShieldCheck,
  VALUE_FOR_MONEY: BadgeIndianRupee,
  WIFI_UTILITIES: Wifi,
};

function createDraft(propertyId: string, initialRating?: number): ReviewDraft {
  return {
    reviewId: null,
    requestKey: crypto.randomUUID(),
    propertyId,
    expectedRevision: null,
    overallRating: initialRating ?? null,
    title: '',
    reviewText: '',
    categoryRatings: {},
    isAnonymous: false,
  };
}

function editDraft(review: TenantReview): ReviewDraft {
  return {
    reviewId: review.id,
    requestKey: crypto.randomUUID(),
    propertyId: review.propertyId,
    expectedRevision: review.revisionNumber,
    overallRating: review.overallRating,
    title: review.title ?? '',
    reviewText: review.reviewText ?? '',
    categoryRatings: { ...review.categoryRatings },
    isAnonymous: review.isAnonymous,
  };
}

function RatingStars({ value, onChange, label, size = 25, clearable = false, disabled = false }: {
  value: number | null;
  onChange: (rating: number) => void;
  label: string;
  size?: number;
  clearable?: boolean;
  disabled?: boolean;
}) {
  return <div className="tenant-review-stars" role="group" aria-label={label}>
    {[1, 2, 3, 4, 5].map((rating) => (
      <button
        key={rating}
        type="button"
        className={`tenant-review-star${value !== null && rating <= value ? ' is-selected' : ''}`}
        aria-label={`${rating} ${rating === 1 ? 'star' : 'stars'}`}
        aria-pressed={value === rating}
        disabled={disabled}
        onClick={() => onChange(clearable && value === rating ? 0 : rating)}
      >
        <Star size={size} fill={value !== null && rating <= value ? 'currentColor' : 'none'} />
      </button>
    ))}
  </div>;
}

function PhotoPreview({ file, alt }: { file: File; alt: string }) {
  const [url, setUrl] = useState('');
  useEffect(() => {
    const nextUrl = URL.createObjectURL(file);
    setUrl(nextUrl);
    return () => URL.revokeObjectURL(nextUrl);
  }, [file]);
  return url ? <img src={url} alt={alt} /> : <span className="tenant-review-skeleton" role="status" />;
}

export const TenantReviewComposerPage: React.FC = () => {
  const { propertyId = '' } = useParams();
  const location = useLocation();
  const navigate = useNavigate();
  const state = location.state as { from?: unknown; initialRating?: unknown; mode?: unknown; sharingType?: unknown } | null;
  const from = typeof state?.from === 'string' && state.from.startsWith('/tenant/')
    ? state.from
    : '/tenant/my-pg';
  const initialRating = typeof state?.initialRating === 'number' && state.initialRating >= 1 && state.initialRating <= 5
    ? state.initialRating
    : undefined;
  const requestedMode = state?.mode === 'edit' ? 'edit' : 'view';
  const [eligibility, setEligibility] = useState<ReviewEligibility | null>(null);
  const [review, setReview] = useState<TenantReview | null>(null);
  const [stay, setStay] = useState<StayDetails>(null);
  const [draft, setDraft] = useState<ReviewDraft | null>(null);
  const [pendingPhotos, setPendingPhotos] = useState<PendingPhoto[]>([]);
  const [mediaUrls, setMediaUrls] = useState<Record<string, string>>({});
  const [loading, setLoading] = useState(true);
  const [saving, setSaving] = useState(false);
  const [dirty, setDirty] = useState(false);
  const [error, setError] = useState('');
  const [loadingError, setLoadingError] = useState('');
  const [successful, setSuccessful] = useState(false);
  const [submittedRating, setSubmittedRating] = useState<number | null>(null);
  const [cameraOpen, setCameraOpen] = useState(false);
  const [retry, setRetry] = useState(0);
  const fileInputRef = useRef<HTMLInputElement>(null);
  const ratedCategories = useMemo(() => Object.keys(draft?.categoryRatings ?? {}).length, [draft?.categoryRatings]);

  useEffect(() => {
    if (!propertyId) {
      setLoading(false);
      setLoadingError('A property was not selected for this review.');
      return;
    }
    let active = true;
    setLoading(true);
    setLoadingError('');
    void Promise.all([
      getTenantReviewEligibility(propertyId),
      listAllTenantReviews(),
      getCurrentStay(),
      getStayHistory(0, 50),
    ]).then(([eligibilityResult, reviews, currentStay, history]) => {
      if (!active) return;
      const currentEligibility = eligibilityResult.items.find((item) => item.propertyId === propertyId) ?? null;
      const existingReview = reviews.find((item) => item.propertyId === propertyId) ?? null;
      const activeStay = currentStay && typeof currentStay === 'object'
        ? currentStay as Record<string, unknown>
        : null;
      const historyStay = history.items.find((item) => item.property_id === propertyId) ?? null;
      setEligibility(currentEligibility);
      setReview(existingReview);
      setStay(activeStay?.property_id === propertyId
        ? {
          property_id: propertyId,
          room_number: typeof activeStay.room_number === 'string' ? activeStay.room_number : null,
          bed_code: typeof activeStay.bed_code === 'string' ? activeStay.bed_code : null,
        }
        : historyStay);
      if (existingReview) {
        setDraft(requestedMode === 'edit' ? editDraft(existingReview) : null);
      } else if (currentEligibility?.canSubmit) {
        setDraft(createDraft(propertyId, initialRating));
      } else {
        setDraft(null);
      }
      setDirty(false);
    }).catch((reason: unknown) => {
      if (active) setLoadingError(reason instanceof Error ? reason.message : 'Review information could not be loaded.');
    }).finally(() => {
      if (active) setLoading(false);
    });
    return () => { active = false; };
  }, [propertyId, retry, requestedMode, initialRating]);

  useEffect(() => {
    let active = true;
    const ids = review?.media.map((media) => media.id).filter((id) => !mediaUrls[id]) ?? [];
    if (ids.length) {
      void Promise.all(ids.map(async (id) => [id, await getReviewMediaUrl(id)] as const))
        .then((entries) => {
          if (active) setMediaUrls((current) => ({ ...current, ...Object.fromEntries(entries) }));
        })
        .catch((reason: unknown) => {
          if (active) setError(reason instanceof Error ? reason.message : 'One or more review photos could not be loaded.');
        });
    }
    return () => { active = false; };
  }, [review, mediaUrls]);

  useEffect(() => {
    if (!dirty) return;
    const warn = (event: BeforeUnloadEvent) => {
      event.preventDefault();
      event.returnValue = '';
    };
    window.addEventListener('beforeunload', warn);
    return () => window.removeEventListener('beforeunload', warn);
  }, [dirty]);

  const goBack = () => {
    if (saving) return;
    if (dirty && !window.confirm('Discard your unsaved review changes?')) return;
    navigate(from);
  };

  const updateDraft = (changes: Partial<ReviewDraft>) => {
    setDraft((current) => current ? { ...current, ...changes, requestKey: crypto.randomUUID() } : current);
    setDirty(true);
  };

  const addFiles = (files: File[]) => {
    if (!draft) return;
    const validTypes = new Set(['image/jpeg', 'image/png', 'image/webp']);
    if (files.some((file) => !validTypes.has(file.type))) {
      setError('Choose JPEG, PNG, or WebP images.');
      return;
    }
    if (files.some((file) => file.size < 1 || file.size > MAX_PHOTO_BYTES)) {
      setError('Each photo must be smaller than 5 MB.');
      return;
    }
    const usedSlots = (review?.media.length ?? 0) + pendingPhotos.length;
    if (usedSlots + files.length > MAX_PHOTOS) {
      setError('You can attach up to four photos.');
      return;
    }
    setError('');
    setPendingPhotos((current) => [...current, ...files.map((file) => ({
      id: crypto.randomUUID(),
      file,
      progress: 0,
      status: 'ready' as const,
    }))]);
    setDirty(true);
  };

  const uploadOne = async (photo: PendingPhoto, reviewId: string) => {
    setPendingPhotos((current) => current.map((item) => item.id === photo.id
      ? { ...item, status: 'uploading', progress: 0 }
      : item));
    try {
      await uploadTenantReviewMedia(reviewId, photo.file, (progress) => {
        setPendingPhotos((current) => current.map((item) => item.id === photo.id ? { ...item, progress } : item));
      });
      setPendingPhotos((current) => current.map((item) => item.id === photo.id
        ? { ...item, status: 'uploaded', progress: 100 }
        : item));
      return true;
    } catch (reason) {
      setPendingPhotos((current) => current.map((item) => item.id === photo.id
        ? { ...item, status: 'failed' }
        : item));
      setError(reason instanceof Error ? reason.message : 'A photo could not be uploaded. Retry the photo or remove it.');
      return false;
    }
  };

  const submit = async (event: React.FormEvent) => {
    event.preventDefault();
    if (!draft || draft.overallRating === null || saving) return;
    setSaving(true);
    setError('');
    try {
      const saved = await saveTenantReview({
        ...draft,
        overallRating: draft.overallRating,
        title: draft.title.trim(),
        reviewText: draft.reviewText.trim(),
      });
      setSubmittedRating(draft.overallRating);
      setDraft((current) => current ? {
        ...current,
        reviewId: saved.id,
        expectedRevision: saved.revisionNumber,
      } : current);
      let allUploaded = true;
      for (const photo of pendingPhotos.filter((item) => item.status !== 'uploaded')) {
        const uploaded = await uploadOne(photo, saved.id);
        if (!uploaded) allUploaded = false;
      }
      if (!allUploaded) return;
      setSuccessful(true);
      setDirty(false);
      setDraft(null);
      setPendingPhotos([]);
    } catch (reason) {
      setError(reason instanceof Error ? reason.message : 'Your review could not be saved. Your text remains on this screen.');
    } finally {
      setSaving(false);
    }
  };

  const retryPhoto = async (photo: PendingPhoto) => {
    if (!draft?.reviewId || saving) return;
    setSaving(true);
    setError('');
    try {
      const uploaded = await uploadOne(photo, draft.reviewId);
      if (uploaded && pendingPhotos.every((item) => item.id === photo.id || item.status === 'uploaded')) {
        setSubmittedRating(draft.overallRating);
        setSuccessful(true);
        setDirty(false);
        setDraft(null);
        setPendingPhotos([]);
      }
    } finally {
      setSaving(false);
    }
  };

  const removeSavedMedia = async (mediaId: string) => {
    if (saving || !window.confirm('Remove this photo from your review?')) return;
    setSaving(true);
    setError('');
    try {
      await deleteTenantReviewMedia(mediaId);
      setReview((current) => current ? { ...current, media: current.media.filter((media) => media.id !== mediaId) } : current);
      setDirty(true);
    } catch (reason) {
      setError(reason instanceof Error ? reason.message : 'The photo could not be removed.');
    } finally {
      setSaving(false);
    }
  };

  const removeReview = async () => {
    if (saving || !review || !window.confirm('Delete your review? Its text and ratings will be removed from public view.')) return;
    setSaving(true);
    setError('');
    try {
      await deleteTenantReview(review.id);
      setReview(null);
      setEligibility((current) => current ? { ...current, reviewId: null, canSubmit: current.canSubmit } : current);
      setDraft(eligibility?.canSubmit ? createDraft(propertyId) : null);
      setDirty(false);
    } catch (reason) {
      setError(reason instanceof Error ? reason.message : 'The review could not be deleted.');
    } finally {
      setSaving(false);
    }
  };

  const startEditing = () => {
    if (review) {
      setDraft(editDraft(review));
      setDirty(false);
      setSuccessful(false);
      setError('');
    }
  };

  const propertyName = eligibility?.propertyName || review?.propertyName || 'Your PG';
  const locality = [eligibility?.locality || review?.locality, eligibility?.city || review?.city].filter(Boolean).join(', ');
  const coverImage = eligibility?.imageUrl || review?.imageUrl || undefined;
  const savedMediaCount = review?.media.length ?? 0;
  const pendingCount = pendingPhotos.length;
  const overallRating = draft?.overallRating ?? review?.overallRating ?? null;
  const canSubmit = Boolean(eligibility?.canSubmit || review);
  const categoryContent = draft && <section className="tenant-review-section" aria-labelledby="review-categories-heading">
    <div>
      <h2 id="review-categories-heading">Rate individual categories</h2>
      <p className="tenant-review-muted">Tell us more about your experience. Optional.</p>
    </div>
    <p className="tenant-review-progress" role="status">{ratedCategories} of 8 categories rated</p>
    <div className="tenant-review-category-list">
      {REVIEW_CATEGORIES.map(({ code, label }) => {
        const Icon = categoryIcons[code];
        const value = draft.categoryRatings[code] ?? null;
        return <div className="tenant-review-category" key={code}>
          <div className="tenant-review-category-label"><Icon size={18} /><span>{label}</span></div>
          <div className="tenant-review-category-rating">
            <RatingStars
              value={value}
              onChange={(rating) => {
                const next = { ...draft.categoryRatings };
                if (!rating) delete next[code];
                else next[code] = rating;
                updateDraft({ categoryRatings: next });
              }}
              label={`Rate ${label}`}
              size={22}
              clearable
              disabled={saving}
            />
            {value !== null && <span className="tenant-review-category-value">{value} · {ratingDescriptions[value]}</span>}
          </div>
        </div>;
      })}
    </div>
  </section>;

  if (loading) {
    return <div className="tenant-review-screen" role="status">
      <header className="tenant-review-header"><div className="tenant-review-header-inner"><button type="button" aria-label="Back" onClick={goBack}><ArrowLeft /></button><h1>Rate My PG</h1></div></header>
      <div className="tenant-review-scroll"><div className="tenant-review-page">
        <div className="tenant-review-skeleton h-24" />
        <div className="tenant-review-skeleton h-40" />
        <div className="tenant-review-skeleton h-60" />
      </div></div>
    </div>;
  }

  if (loadingError) {
    return <div className="tenant-review-screen">
      <header className="tenant-review-header"><div className="tenant-review-header-inner"><button type="button" aria-label="Back" onClick={goBack}><ArrowLeft /></button><h1>Rate My PG</h1></div></header>
      <div className="tenant-review-scroll"><div className="tenant-review-page">
        <p role="alert" className="tenant-review-alert">{loadingError}</p>
        <button type="button" className="tenant-review-secondary" onClick={() => setRetry((value) => value + 1)}>Retry</button>
      </div></div>
    </div>;
  }

  if (!canSubmit && !review) {
    return <div className="tenant-review-screen">
      <header className="tenant-review-header"><div className="tenant-review-header-inner"><button type="button" aria-label="Back" onClick={goBack}><ArrowLeft /></button><h1>Rate My PG</h1></div></header>
      <div className="tenant-review-scroll"><div className="tenant-review-page">
        <section className="tenant-review-panel">
          <h2>{eligibility?.propertyName || 'Review not available'}</h2>
          <p className="tenant-review-muted">{eligibility?.eligibilityReason || 'This stay is not currently eligible for a review. Reviews are available after your stay begins or within 30 days of checkout.'}</p>
          <button type="button" className="tenant-review-secondary mt-4" onClick={goBack}>Back to your stay</button>
        </section>
      </div></div>
    </div>;
  }

  return <div className="tenant-review-screen">
    <header className="tenant-review-header">
      <div className="tenant-review-header-inner">
        <button type="button" aria-label="Back" onClick={goBack}><ArrowLeft /></button>
        <h1>{review && !draft ? 'My Review' : 'Rate My PG'}</h1>
      </div>
    </header>

    <div className="tenant-review-scroll">
      <div className="tenant-review-page">
        <section className="tenant-review-property" aria-label="Property and stay information">
          <SafeImage src={coverImage} alt={`${propertyName} cover`} className="tenant-review-property-image" fallbackTitle={propertyName} />
          <div className="tenant-review-property-copy">
            <h2>{propertyName}</h2>
            {locality && <p>{locality}</p>}
            {(stay && (stay.room_number || stay.bed_code) || typeof state?.sharingType === 'string') && <p>
              {stay?.room_number ? `Room ${stay.room_number}` : ''}
              {stay?.room_number && (stay.bed_code || typeof state?.sharingType === 'string') ? ' · ' : ''}
              {typeof state?.sharingType === 'string' ? state.sharingType : ''}
              {typeof state?.sharingType === 'string' && stay?.bed_code ? ' · ' : ''}
              {stay?.bed_code ? `Bed ${stay.bed_code}` : ''}
            </p>}
            <span className="tenant-review-verified"><ShieldCheck size={15} /> Verified Tenant</span>
          </div>
        </section>

        {error && <p role="alert" className="tenant-review-alert">{error}</p>}

        {successful ? <section className="tenant-review-success" role="status">
          <span className="tenant-review-success-icon"><CheckCircle2 size={42} /></span>
          <h2>Thank you for your review!</h2>
          <p>Your feedback helps other tenants make better decisions.</p>
          {submittedRating !== null && <p className="tenant-review-success-rating"><Star size={18} fill="currentColor" /> {submittedRating}.0 / 5</p>}
          <button type="button" className="tenant-review-primary" onClick={() => navigate('/tenant/reviews')}>View My Review</button>
          <button type="button" className="tenant-review-secondary" onClick={() => navigate('/tenant/my-pg')}>Back to My PG</button>
        </section> : review && !draft ? <section className="tenant-review-panel tenant-review-readonly">
          <div className="flex items-start justify-between gap-3">
            <div><p className="tenant-review-eyebrow">Your verified stay</p><h2>{review.overallRating}.0 / 5 · {ratingDescriptions[review.overallRating]}</h2></div>
            <span className="tenant-review-status">{review.status.replaceAll('_', ' ')}</span>
          </div>
          <div className="tenant-review-read-stars" aria-label={`${review.overallRating} out of 5 stars`}>
            {Array.from({ length: 5 }, (_, index) => <Star key={index} size={22} fill={index < review.overallRating ? 'currentColor' : 'none'} />)}
          </div>
          <time className="tenant-review-muted" dateTime={review.createdAt}>{new Date(review.createdAt).toLocaleDateString('en-IN')}</time>
          {review.title && <h3 className="mt-4 text-base font-semibold">{review.title}</h3>}
          {review.reviewText && <p className="mt-2 whitespace-pre-wrap text-sm leading-6">{review.reviewText}</p>}
          {Object.keys(review.categoryRatings).length > 0 && <div className="tenant-review-read-categories">
            {(Object.entries(review.categoryRatings) as Array<[ReviewCategoryCode, number]>).map(([code, value]) => (
              <span key={code}>{REVIEW_CATEGORIES.find((item) => item.code === code)?.label}: {value}/5</span>
            ))}
          </div>}
          {review.isAnonymous && <p className="tenant-review-muted mt-3">Posted anonymously</p>}
          {review.response && <div className="tenant-review-response">
            <strong>PG owner response</strong>
            <p>{review.response.text}</p>
            {!review.response.isCurrentReviewRevision && <p className="tenant-review-response-note">This response was written before your latest review edit.</p>}
          </div>}
          {review.media.length > 0 && <div className="tenant-review-saved-photos">
            {review.media.map((media) => <figure key={media.id}>
              {mediaUrls[media.id] ? <img src={mediaUrls[media.id]} alt="Photo attached to your review" /> : <span className="tenant-review-skeleton" role="status">Loading photo…</span>}
            </figure>)}
          </div>}
          <div className="mt-5 flex flex-wrap gap-2">
            <button type="button" className="tenant-review-primary" disabled={saving} onClick={startEditing}>Edit Review</button>
            <button type="button" className="tenant-review-danger" disabled={saving} onClick={() => void removeReview()}>Delete Review</button>
          </div>
        </section> : draft && <form id="tenant-review-form" className="tenant-review-form" onSubmit={(event) => void submit(event)}>
          <section className="tenant-review-panel tenant-review-overall">
            <h2>How was your overall experience?</h2>
            <RatingStars value={draft.overallRating} onChange={(rating) => updateDraft({ overallRating: rating })} label="Overall rating" size={38} disabled={saving} />
            {draft.overallRating !== null
              ? <p className="tenant-review-rating-caption">{draft.overallRating}.0 / 5 · {ratingDescriptions[draft.overallRating]}</p>
              : <p className="tenant-review-muted">Select a rating to continue.</p>}
          </section>

          <section className="tenant-review-panel">{categoryContent}</section>

          <section className="tenant-review-panel tenant-review-section">
            <div>
              <h2>Share your experience</h2>
              <p className="tenant-review-muted">A few details can help other tenants choose confidently.</p>
            </div>
            <label className="tenant-review-field">
              <span>Review Title <span className="tenant-review-muted">· Optional</span></span>
              <input disabled={saving} maxLength={100} value={draft.title} onChange={(event) => updateDraft({ title: event.target.value })} placeholder="Summarize your experience." />
              <small>{draft.title.length} / 100</small>
            </label>
            <label className="tenant-review-field">
              <span>Written Review <span className="tenant-review-muted">· Optional</span></span>
              <textarea disabled={saving} maxLength={2000} rows={5} value={draft.reviewText} onChange={(event) => updateDraft({ reviewText: event.target.value })} placeholder="Tell us about your stay, food, cleanliness, facilities or overall experience." />
              <small>{draft.reviewText.length} / 2,000</small>
            </label>
          </section>

          <section className="tenant-review-panel tenant-review-section">
            <div>
              <h2>Add photos</h2>
              <p className="tenant-review-muted">Help other tenants see what your PG is really like. JPEG, PNG or WebP, up to 5 MB each.</p>
            </div>
            <div className="tenant-review-photo-grid">
              {review?.media.map((media) => <figure key={media.id} className="tenant-review-photo">
                {mediaUrls[media.id] ? <img src={mediaUrls[media.id]} alt="Attached review photo" /> : <span className="tenant-review-skeleton" role="status" />}
                <button type="button" disabled={saving} aria-label="Remove attached photo" onClick={() => void removeSavedMedia(media.id)}><X size={15} /></button>
              </figure>)}
              {pendingPhotos.map((photo) => {
                return <figure key={photo.id} className="tenant-review-photo">
                  <PhotoPreview file={photo.file} alt="Selected review photo preview" />
                  {photo.status === 'uploading' && <span className="tenant-review-photo-progress" aria-label={`Uploading ${photo.progress}%`}>{photo.progress}%</span>}
                  {photo.status === 'failed' && <button type="button" className="tenant-review-photo-retry" disabled={!draft.reviewId || saving} onClick={() => void retryPhoto(photo)}>Retry</button>}
                  {photo.status !== 'uploading' && <button type="button" disabled={saving} aria-label="Remove selected photo" onClick={() => {
                    setPendingPhotos((current) => current.filter((item) => item.id !== photo.id));
                    setDirty(true);
                  }}><X size={15} /></button>}
                </figure>;
              })}
              {savedMediaCount + pendingCount < MAX_PHOTOS && <>
                <button type="button" disabled={saving} className="tenant-review-photo-add" onClick={() => fileInputRef.current?.click()} aria-label="Choose photos from gallery"><ImagePlus size={22} /><span>Gallery</span></button>
                <button type="button" disabled={saving} className="tenant-review-photo-add" onClick={() => setCameraOpen(true)} aria-label="Take a photo"><Camera size={22} /><span>Camera</span></button>
              </>}
            </div>
            <input ref={fileInputRef} disabled={saving} className="sr-only" type="file" accept="image/jpeg,image/png,image/webp" multiple onChange={(event) => {
              addFiles(Array.from(event.target.files ?? []));
              event.target.value = '';
            }} />
            <p className="tenant-review-muted">{savedMediaCount + pendingCount} of {MAX_PHOTOS} photos selected</p>
          </section>

          <section className="tenant-review-panel tenant-review-anonymous">
            <label className="tenant-review-switch">
              <input type="checkbox" disabled={saving} checked={draft.isAnonymous} onChange={(event) => updateDraft({ isAnonymous: event.target.checked })} />
              <span className="tenant-review-switch-track" aria-hidden="true" />
              <span><strong>Post anonymously</strong><small>Your name will not be displayed publicly.</small></span>
            </label>
          </section>

          <section className="tenant-review-verification">
            <ShieldCheck size={19} />
            <p>Your review is linked to your verified PG stay. The PG owner cannot edit or delete your review.</p>
          </section>
        </form>}
      </div>
    </div>

    {!successful && draft && <footer className="tenant-review-footer">
      <div className="tenant-review-footer-inner">
        <span>{overallRating !== null ? <><Star size={16} fill="currentColor" /> {overallRating}.0 / 5</> : 'Choose a rating'}</span>
        <button type="submit" form="tenant-review-form" disabled={!draft.overallRating || saving} className="tenant-review-primary">
          {saving ? 'Saving review…' : draft.reviewId ? 'Save Changes' : 'Submit Review'}
        </button>
      </div>
    </footer>}

    {cameraOpen && <PaymentProofCamera
      title="Add a review photo"
      fileName="pg-review.jpg"
      instruction="Capture a clear photo of your PG experience."
      previewAlt="Captured review photo preview"
      onCapture={(file) => addFiles([file])}
      onClose={() => setCameraOpen(false)}
    />}
  </div>;
};
