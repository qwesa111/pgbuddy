import React from 'react';
import { Link } from 'react-router-dom';
import { Building2, CalendarDays, ChevronDown, ChevronRight, LayoutGrid, Search, X } from 'lucide-react';
import { SafeImage } from '../../components/ui/Primitives';
import { getOwnerServiceRegistry, RegisteredService } from '../../data/serviceRegistry';
import { useOwnerDashboard } from './useOwnerDashboard';
import './ownerDashboard.css';
import { HomeSection, HomeText } from '../tenant/tenantHomeMotion';
import { Skeleton } from '../../components/ui/AnimationAndSkeleton';

export const ownerFeatures = getOwnerServiceRegistry({});
export const scopedRoute = (route: string, propertyId?: string) => {
  if (!propertyId) return route;
  let [path, query] = route.split('?'); const params = new URLSearchParams(query);
  if (['/owner/floors-beds', '/owner/vacancies', '/owner/rooms-beds'].includes(path)) path = `/owner/floors-beds/${encodeURIComponent(propertyId)}`;
  params.set('propertyId', propertyId); return `${path}?${params}`;
};
export const currentMonth = () => { const date = new Date(); return `${date.getFullYear()}-${String(date.getMonth() + 1).padStart(2, '0')}`; };
export const monthLabel = (month: string) => new Date(`${month}-01T12:00:00`).toLocaleDateString('en-IN', { month: 'long', year: 'numeric' });
export function FeatureCard({ feature, enabled = true, propertyId, preview = false, animated = false }: { animated?: boolean; feature: RegisteredService; enabled?: boolean; propertyId?: string; preview?: boolean }) {
  const content = <><span className={`owner-service-icon owner-service-${feature.tone || 'more'} od-icon`}>{feature.icon}</span><span>{animated ? <HomeText>{feature.label}</HomeText> : feature.label}</span>{!enabled && <small>Requires approved PG</small>}</>;
  return preview ? <div className="od-feature">{content}</div> : enabled && feature.to ? <Link className="od-feature" to={scopedRoute(feature.to, propertyId)}>{content}</Link> : <div className="od-feature od-disabled" aria-disabled="true">{content}</div>;
}
export function QuickLinks({ ids, operational, propertyId, preview = false, animated = false }: { ids: string[]; operational: boolean; propertyId?: string; preview?: boolean; animated?: boolean }) {
  const tiles = ids.map((id) => {
    const feature = ownerFeatures.find((item) => item.id === id);
    return feature ? <FeatureCard key={id} feature={feature} enabled={!feature.requiresApprovedProperty || operational} propertyId={propertyId} preview={preview} animated={animated} /> : null;
  }).filter(Boolean);
  tiles.push(preview ? <div key="more" className="od-feature"><span className="od-icon od-more"><LayoutGrid /></span><span>More</span></div> : <Link key="more" to="/owner/more" className="od-feature"><span className="od-icon od-more"><LayoutGrid /></span><span>{animated ? <HomeText>More</HomeText> : 'More'}</span></Link>);
  return <div className="od-quick-grid">{animated ? tiles.map((tile, index) => <HomeSection key={tile!.key} delay={1200 + index * 35} className="od-quick-reveal">{tile}</HomeSection>) : tiles}</div>;
}
export function FeatureSearch({ value, onChange }: { value: string; onChange: (value: string) => void }) {
  return <div className="od-search"><Search size={18} /><input aria-label="Search features" placeholder="Search features..." value={value} onChange={(e) => onChange(e.target.value)} />{value && <button type="button" aria-label="Clear search" onClick={() => onChange('')}><X size={18} /></button>}</div>;
}
export const matchesFeature = (feature: RegisteredService, search: string) => `${feature.label} ${feature.keywords.join(' ')}`.toLowerCase().includes(search.trim().toLowerCase());
export interface PropertyPickerInfo {
  propertyId: string;
  city: string | null;
  locality: string | null;
  photoUrl?: string;
  loading?: boolean;
  error?: string;
  onRetry?: () => void;
}

export function PropertyPicker({
  data,
  info,
}: {
  data: ReturnType<typeof useOwnerDashboard>;
  info?: PropertyPickerInfo | null;
}) {
  const selectedInfo = info?.propertyId === data.selected?.id ? info : null;
  return <div className="od-selectors">
    {selectedInfo ? (
      <>
        <label className="od-home-property-picker">
          <span className="od-home-property-photo">
            {selectedInfo.photoUrl
              ? <SafeImage src={selectedInfo.photoUrl} alt={`${data.selected?.name || 'Property'} cover`} fallbackTitle="" className="od-home-property-image" />
              : <Building2 size={22} aria-hidden="true" />}
          </span>
          <span key={data.selected?.id} className="od-home-property-copy">
            <strong><HomeText>{data.selected?.name}</HomeText></strong>
            <small>{selectedInfo.loading ? 'Loading property details…' : [selectedInfo.locality, selectedInfo.city].filter(Boolean).join(' · ') || (selectedInfo.error ? 'Property details unavailable' : 'Location not provided')}</small>
          </span>
          <ChevronDown size={18} aria-hidden="true" />
          <select
            aria-label="Select property"
            className="od-home-property-select"
            value={data.selected?.id || ''}
            onChange={(event) => data.select(event.target.value)}
          >
            {data.approved.map((property) => <option key={property.id} value={property.id}>{property.name}</option>)}
          </select>
        </label>
        {selectedInfo.error && <p role="alert" className="od-property-info-error">{selectedInfo.error}{selectedInfo.onRetry && <> <button type="button" onClick={selectedInfo.onRetry}>Retry</button></>}</p>}
      </>
    ) : (
      <label className="od-selector"><Building2 size={20} /><select aria-label="Property" value={data.selected?.id || ''} onChange={(event) => data.select(event.target.value)}>{!data.selected && <option value="">No approved properties</option>}{data.approved.map((property) => <option key={property.id} value={property.id}>{property.name}</option>)}</select></label>
    )}
    {data.total > 20 && <div className="od-pager"><button disabled={!data.page} onClick={() => data.setPage(data.page - 1)}>Previous properties</button><span>Page {data.page + 1}</span><button disabled={(data.page + 1) * 20 >= data.total} onClick={() => data.setPage(data.page + 1)}>Next properties</button></div>}
  </div>;
}
export function MonthPicker({ value, onChange }: { value: string; onChange: (value: string) => void }) {
  return <label className="od-selector"><CalendarDays size={20} /><input type="month" aria-label="Month" required value={value} onChange={(e) => { if (/^\d{4}-\d{2}$/.test(e.target.value)) onChange(e.target.value); }} /></label>;
}
export function LoadState({ data }: { data: ReturnType<typeof useOwnerDashboard> }) {
  return data.loading ? <div role="status" aria-label="Loading properties" className="od-skeleton" /> : data.error ? <div role="alert" className="od-panel"><p>We couldn’t load your properties. {data.error}</p><button className="od-outline" onClick={data.retry}>Retry</button></div> : null;
}
export function CustomizeLink() { return <Link to="/owner/customize-dashboard" className="od-customize-link"><span><strong>Customize Dashboard</strong><small>Choose what appears on your home screen.</small></span><ChevronRight /></Link>; }
