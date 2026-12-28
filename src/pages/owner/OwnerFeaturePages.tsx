import React, { useEffect, useState } from 'react';
import { useNavigate } from 'react-router-dom';
import { ArrowDown, ArrowUp, Settings } from 'lucide-react';
import { CustomizeLink, FeatureCard, FeatureSearch, matchesFeature, ownerFeatures, QuickLinks } from './OwnerDashboardShared';
import { operationalDefaults, readSelection, saveSelection, setupDefaults } from './dashboardPreferences';
import { useOwnerDashboard } from './useOwnerDashboard';

export function OwnerAllFeaturesPage() {
  const data = useOwnerDashboard(true); const [search, setSearch] = useState('');
  const filtered = ownerFeatures.filter((feature) => matchesFeature(feature, search));
  return <div className="od-page"><FeatureSearch value={search} onChange={setSearch} />
    {data.error && <p role="alert">Property availability couldn’t be checked. <button onClick={data.retry}>Retry</button></p>}
    {[...new Set(filtered.map((feature) => feature.category))].map((category) => <section className="od-panel" key={category}><h2>{category}</h2><div className="od-catalog-grid">{filtered.filter((feature) => feature.category === category).map((feature) => <FeatureCard key={feature.id} feature={feature} enabled={!feature.requiresApprovedProperty || (!data.loading && !data.error && !!data.selected)} propertyId={data.selected?.id} />)}</div></section>)}
    {!filtered.length && <div className="od-panel">No matching features. Try “rent”, “rooms” or “food”.</div>}
    <div className="od-panel od-customize"><Settings /><CustomizeLink /></div>
  </div>;
}
export function OwnerCustomizeDashboardPage() {
  const data = useOwnerDashboard(true); const navigate = useNavigate();
  const [search, setSearch] = useState(''); const [ids, setIds] = useState<string[]>([]); const [message, setMessage] = useState(''); const [dirty, setDirty] = useState(false);
  useEffect(() => { if (!data.loading && !dirty) setIds(readSelection(data.ownerId, !!data.selected)); }, [data.loading, data.ownerId, data.selected, dirty]);
  const toggle = (id: string) => { setDirty(true); setMessage(''); if (ids.includes(id)) setIds(ids.filter((item) => item !== id)); else if (ids.length < 12) setIds([...ids, id]); else setMessage('You can choose up to 12 shortcuts. Remove one to add another.'); };
  const move = (index: number, offset: number) => { const next = [...ids]; [next[index], next[index + offset]] = [next[index + offset], next[index]]; setDirty(true); setIds(next); };
  return <div className="od-page"><p>Choose the shortcuts you want to show on your home dashboard.</p><strong>{ids.length} of 12 selected</strong><FeatureSearch value={search} onChange={setSearch} />
    {message && <p role="alert" className="od-notice">{message}</p>}
    <div className="od-customization-columns"><section className="od-panel od-selection">{ownerFeatures.filter((feature) => feature.to && matchesFeature(feature, search)).map((feature) => <label key={feature.id} className={ids.includes(feature.id) ? 'od-selected' : ''}><span className={`od-icon owner-service-icon owner-service-${feature.tone || 'more'}`}>{feature.icon}</span><span>{feature.label}</span><input type="checkbox" checked={ids.includes(feature.id)} onChange={() => toggle(feature.id)} /></label>)}{!ownerFeatures.some((feature) => matchesFeature(feature, search)) && <p>No matching features.</p>}</section>
    <section className="od-panel"><h2>Live preview</h2><QuickLinks ids={ids} operational={!!data.selected} preview /><h2 className="mt-4">Shortcut order</h2>{ids.map((id, index) => <div className="od-order" key={id}><span>{index + 1}. {ownerFeatures.find((feature) => feature.id === id)?.label}</span><button aria-label={`Move ${ownerFeatures.find((feature) => feature.id === id)?.label} up`} disabled={index === 0} onClick={() => move(index, -1)}><ArrowUp size={18} /></button><button aria-label={`Move ${ownerFeatures.find((feature) => feature.id === id)?.label} down`} disabled={index === ids.length - 1} onClick={() => move(index, 1)}><ArrowDown size={18} /></button></div>)}<p className="od-muted">More always stays last. Shortcuts requiring an approved PG become available after approval.</p></section></div>
    <div className="od-save-bar"><button className="od-outline" disabled={data.loading || !!data.error} onClick={() => { setDirty(true); setIds(data.selected ? operationalDefaults : setupDefaults); setMessage('Defaults restored. Save Changes to keep them.'); }}>Reset Default</button><button className="od-primary" disabled={data.loading || !data.ownerId} onClick={() => { try { saveSelection(data.ownerId, ids); navigate('/owner/dashboard', { state: { dashboardSaved: true } }); } catch { setMessage('Your shortcuts could not be saved. Check browser storage settings and try again.'); } }}>Save Changes</button></div>
  </div>;
}
