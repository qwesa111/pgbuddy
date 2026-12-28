import React, { useEffect, useMemo, useRef, useState } from 'react';
import { Link, useNavigate, useParams } from 'react-router-dom';
import { ArrowLeft, Bell, BedDouble, ChevronLeft, ChevronRight, ClipboardList, Grid2X2, MapPin, Moon, ShieldCheck, Star, Sun, Utensils } from 'lucide-react';
import { SafeImage } from '../../components/ui/Primitives';
import { useTheme } from '../../context/ThemeContext';
import { usePGFinder } from '../../context/PGFinderContext';
import { HomeEntranceContext, HomeSection, HomeText } from '../../pages/tenant/tenantHomeMotion';
import { getPublicProperty, listAmenities, type PropertyAmenityOption, type PublicPropertyRecord } from './propertyApi';
import { PropertyQrDialog } from './PropertyQrDialog';
import { getReviewSummary, type ReviewSummary } from '../reviews/reviewApi';
import { PropertyReviewsSection } from '../reviews/PropertyReviewsSection';
import { PublicInventorySummary } from './PublicInventorySummary';
import { PropertyRatingRing } from './PropertyRatingRing';
import { PropertyDirections } from './PropertyDirections';
import { PropertyDetailsInformation } from './PropertyDetailsInformation';
import { PropertyFacilities, PropertyFood } from './PropertyDetailsTabs';
import '../../pages/tenant/tenantHome.css';
import './tenantPgDetails.css';

const tabs = [['Sharing', BedDouble], ['Facilities', Grid2X2], ['Food', Utensils], ['Reviews', Star], ['Rules', ClipboardList]] as const;
type Tab = typeof tabs[number][0];
export const TenantPgDetailsPage: React.FC = () => {
  const { propertyId = '' } = useParams();
  const navigate = useNavigate();
  const context = usePGFinder();
  const { resolvedTheme, setPreference } = useTheme();
  const [enteredAt] = useState(() => performance.now());
  const [property, setProperty] = useState<PublicPropertyRecord | null>(null);
  const [loading, setLoading] = useState(true);
  const [summary, setSummary] = useState<ReviewSummary | null>(null);
  const [summaryLoading, setSummaryLoading] = useState(true);
  const [summaryError, setSummaryError] = useState('');
  const [summaryRevision, setSummaryRevision] = useState(0);
  const [qrOpen, setQrOpen] = useState(false);
  const [error, setError] = useState('');
  const [imageIndex, setImageIndex] = useState(0);
  const [refreshVersion, setRefreshVersion] = useState(0);
  const [catalog, setCatalog] = useState<PropertyAmenityOption[]>([]);
  const [catalogError, setCatalogError] = useState(false);
  const [tab, setTab] = useState<Tab>('Sharing');
  const [visited, setVisited] = useState<Tab[]>(['Sharing']);
  const [leaving, setLeaving] = useState(false);
  const tabTimer = useRef<ReturnType<typeof setTimeout> | null>(null);
  const tabNav = useRef<HTMLElement>(null);
  const touch = useRef<{ x: number; y: number } | null>(null);
  const back = () => window.history.length > 1 ? navigate(-1) : navigate('/tenant/explore');
  const unread = context.notifications.filter(item => (item.targetRole === 'TENANT' || item.targetRole === 'ALL') && !item.read).length;
  useEffect(() => {
    let active = true;
    void listAmenities().then(value => { if (active) { setCatalog(value); setCatalogError(false); } }).catch(() => { if (active) setCatalogError(true); });
    return () => { active = false; };
  }, [refreshVersion]);
  useEffect(() => () => { if (tabTimer.current) clearTimeout(tabTimer.current); }, []);
  const selectTab = (next: Tab) => {
    if (next === tab && !leaving) return;
    if (tabTimer.current) clearTimeout(tabTimer.current);
    setLeaving(true);
    tabTimer.current = setTimeout(() => {
      setVisited(current => current.includes(next) ? current : [...current, next]);
      setTab(next); setLeaving(false);
    }, window.matchMedia('(prefers-reduced-motion: reduce)').matches ? 0 : 120);
  };
  useEffect(() => {
    let active = true;
    setLoading(true);
    setError('');
    void getPublicProperty(propertyId).then((result) => {
      if (active) {
        setProperty(result);
        setImageIndex(0);
      }
    }).catch((reason: unknown) => {
      if (active) setError(reason instanceof Error ? reason.message : 'PG details could not be loaded.');
    }).finally(() => {
      if (active) setLoading(false);
    });
    return () => { active = false; };
  }, [propertyId, refreshVersion]);


  useEffect(() => {
    let active = true;
    setSummary(null); setSummaryError(''); setSummaryLoading(true);
    void getReviewSummary(propertyId).then(value => { if (active) setSummary(value); })
      .catch((reason: unknown) => { if (active) setSummaryError(reason instanceof Error ? reason.message : 'Ratings unavailable.'); })
      .finally(() => { if (active) setSummaryLoading(false); });
    return () => { active = false; };
  }, [propertyId, summaryRevision]);

  const photos = useMemo(() => [...(property?.photos ?? [])].sort((a,b) => a.sortOrder-b.sortOrder), [property]);
  const currentPhoto = photos[imageIndex] || photos[0];
  const propertyName = property?.propertyName?.trim() || 'PG name unavailable';
  const movePhoto = (direction: number) => { if (photos.length) setImageIndex(current => (current + direction + photos.length) % photos.length); };
  return <HomeEntranceContext.Provider value={enteredAt}><div className="tenant-home-page pg-details-page">
    <header className="tenant-home-header pg-details-header"><div className="tenant-home-header-top">
      <button type="button" className="tenant-home-brand" aria-label="Back" onClick={back}><ArrowLeft size={22}/></button><h1><HomeText>PG Details</HomeText></h1>
      <div className="tenant-home-header-actions"><button type="button" className="tenant-home-theme" aria-label={`Switch to ${resolvedTheme === 'dark' ? 'light' : 'dark'} mode`} onClick={() => setPreference(resolvedTheme === 'dark' ? 'light' : 'dark')}><Sun size={22} aria-hidden="true" className={resolvedTheme === 'dark' ? 'is-active' : ''}/><Moon size={22} aria-hidden="true" className={resolvedTheme === 'light' ? 'is-active' : ''}/></button><Link className="tenant-home-notifications" to="/tenant/notifications" aria-label={`Notifications${unread ? `, ${unread} unread` : ''}`}><Bell size={22}/>{!context.notificationsLoading && !context.notificationsError && unread > 0 && <span>{unread > 9 ? '9+' : unread}</span>}</Link></div>
    </div></header>
    <div className="pg-details-content">
      {loading ? <div role="status" aria-label="Loading PG details" className="pg-card tenant-home-loading pg-loading"><span/><span/><span/></div> : error || !property ? <section className="pg-card"><h2>PG not found</h2><p role="alert">{error || 'This listing is not available.'}</p><button type="button" className="pg-primary" onClick={() => setRefreshVersion(value => value+1)}>Retry</button></section> : <>
        <HomeSection delay={500} className="pg-gallery">
          <div className="pg-main-photo" onTouchStart={event => { const point=event.touches[0]; touch.current={x:point.clientX,y:point.clientY}; }} onTouchCancel={() => { touch.current=null; }} onTouchEnd={event => {
            const start=touch.current; touch.current=null; if (!start) return;
            const point=event.changedTouches[0]; const dx=point.clientX-start.x; const dy=point.clientY-start.y;
            if (Math.abs(dx)>45 && Math.abs(dx)>Math.abs(dy)*1.4) movePhoto(dx<0 ? 1 : -1);
          }}>
            {currentPhoto?.mediaUrl ? <SafeImage src={currentPhoto.mediaUrl} alt={`${propertyName} photograph ${imageIndex+1}`} fallbackTitle={propertyName} className="pg-gallery-image"/> : <div className="pg-photo-empty">No public photographs available</div>}
            {photos.length>1 && <><button type="button" className="pg-photo-prev" aria-label="Previous photograph" onClick={() => movePhoto(-1)}><ChevronLeft size={22}/></button><button type="button" className="pg-photo-next" aria-label="Next photograph" onClick={() => movePhoto(1)}><ChevronRight size={22}/></button></>}
            {photos.length>0 && <span className="pg-photo-count" aria-live="polite">{imageIndex+1} / {photos.length}</span>}
          </div>
          {photos.length>1 && <div className="pg-thumbnails">{photos.map((photo,index) => <button type="button" key={photo.id} aria-label={`Show photograph ${index+1}`} aria-pressed={imageIndex===index} onClick={() => setImageIndex(index)} style={{ animationDelay: `${Math.min(index,8)*35}ms` }}><SafeImage src={photo.mediaUrl} alt={`${propertyName} thumbnail ${index+1}`} className="pg-gallery-image"/></button>)}</div>}
        </HomeSection>
        <HomeSection delay={650} className="pg-overview pg-card"><div className="pg-overview-main"><div><div className="pg-category"><span>{property.propertyCategory || 'PG'}</span><span><ShieldCheck size={14}/>Verified</span></div><h2><HomeText>{propertyName}</HomeText></h2><p className="pg-inline pg-muted"><MapPin size={15}/><HomeText>{[property.location.locality,property.location.city,property.location.state].filter(Boolean).join(', ') || 'Location unavailable'}</HomeText></p></div><button type="button" aria-label="Read tenant reviews" onClick={() => { selectTab('Reviews'); tabNav.current?.scrollIntoView({block:'nearest',behavior:window.matchMedia('(prefers-reduced-motion: reduce)').matches?'auto':'smooth'}); }}><PropertyRatingRing average={summary?.overallAverage} ratings={summary?.totalRatings} loading={summaryLoading} unavailable={Boolean(summaryError)}/></button></div>{property.description?.trim() && <p className="pg-description">{property.description}</p>}</HomeSection>
        <nav className="pg-tabs" ref={tabNav} role="tablist" aria-label="Property details">{tabs.map(([label,Icon],index) => <button type="button" key={label} id={`pg-tab-${label}`} role="tab" aria-selected={tab===label} aria-controls={`pg-panel-${label}`} tabIndex={tab===label ? 0 : -1} onClick={() => selectTab(label)} onKeyDown={event => {
          const next=event.key==='ArrowRight' ? (index+1)%tabs.length : event.key==='ArrowLeft' ? (index+tabs.length-1)%tabs.length : event.key==='Home' ? 0 : event.key==='End' ? tabs.length-1 : -1;
          if(next>=0){event.preventDefault();selectTab(tabs[next][0]);document.getElementById(`pg-tab-${tabs[next][0]}`)?.focus();}
        }}><Icon size={22}/><span>{label}</span></button>)}</nav>
        <HomeSection delay={850} className="pg-tab-content">{tabs.map(([label]) => <div key={label} role="tabpanel" id={`pg-panel-${label}`} aria-labelledby={`pg-tab-${label}`} tabIndex={0} hidden={tab!==label} className={tab===label ? leaving ? 'pg-tab-leaving' : 'pg-tab-enter' : ''}>
          {visited.includes(label) && (label==='Sharing' ? <PublicInventorySummary propertyId={property.id}/> : label==='Facilities' ? <>{catalogError && <p className="pg-muted">Facility categories are unavailable. All listed facilities are shown below. <button type="button" onClick={() => setRefreshVersion(value => value+1)}>Retry</button></p>}<PropertyFacilities property={property} catalog={catalog}/></> : label==='Food' ? <PropertyFood property={property}/> : label==='Reviews' ? <PropertyReviewsSection propertyId={property.id} summary={summary} summaryLoading={summaryLoading} summaryError={summaryError} retrySummary={() => setSummaryRevision(value => value+1)}/> : <PropertyDetailsInformation property={property}/>)}
        </div>)}</HomeSection>
        <PropertyDirections property={property}/>
      </>}
    </div>
    <footer className="pg-bottom-actions"><button type="button" onClick={back}><ArrowLeft size={18}/>Back</button><button type="button" className="pg-primary" disabled={!property || loading || Boolean(error)} onClick={() => setQrOpen(true)}>View QR / Share</button></footer>
    {qrOpen && property && <PropertyQrDialog propertyId={property.id} propertyName={property.propertyName} propertyCode={property.propertyCode} propertyCategory={property.propertyCategory} city={property.location.city} locality={property.location.locality} role="tenant" canGenerate={false} onClose={() => setQrOpen(false)}/>}
  </div></HomeEntranceContext.Provider>;
};
