import React, { useEffect, useRef, useState } from 'react';
import { createPortal } from 'react-dom';
import { MapPin, Building2, BedDouble, IndianRupee, Utensils, Star, Armchair, Grid2X2, ShieldCheck, Wallet, ClipboardList, X } from 'lucide-react';
import type { PropertyAmenityOption, PublicPropertyLocationFacet } from './propertyApi';
import { emptyExploreFilters, facilityCategory, filterCategories, filterCount, reviewDimensions, type ExploreFilters, type FilterCategory } from './exploreFilters';
import { HomeText } from '../../pages/tenant/tenantHomeMotion';

const icons = [MapPin, Building2, BedDouble, IndianRupee, Utensils, Star, Armchair, Grid2X2, ShieldCheck, Wallet, ClipboardList];
const unavailable: Partial<Record<FilterCategory, string>> = {
  'Sharing Type': 'Sharing filters are not available yet. View Details shows the published room and sharing options for each PG.',
  'Price Range': 'Price filters are not available yet. Check sharing-specific rent and billing periods in View Details.',
  'Rent & Deposit': 'Deposit and included-charge filters are not available yet. Check each PG’s rent details before joining.',
  'PG Rules': 'Rule filters are not available yet. View the published rules on each PG’s details page.',
};

export function ExploreFilterPanel({ applied, amenities, facets, onApply, onClose }: {
  applied: ExploreFilters; amenities: PropertyAmenityOption[]; facets: PublicPropertyLocationFacet[];
  onApply: (filters: ExploreFilters) => void; onClose: () => void;
}) {
  const [draft, setDraft] = useState<ExploreFilters>(() => ({ ...applied, reviews: { ...applied.reviews } }));
  const [category, setCategory] = useState<FilterCategory>('Location');
  const [query, setQuery] = useState('');
  const [closing, setClosing] = useState(false);
  const dialog = useRef<HTMLDialogElement>(null);
  const options = useRef<HTMLDivElement>(null);
  const timer = useRef<ReturnType<typeof setTimeout> | null>(null);
  useEffect(() => {
    const trigger = document.activeElement instanceof HTMLElement ? document.activeElement : null;
    const element = dialog.current;
    element?.showModal();
    return () => { if (timer.current) clearTimeout(timer.current); element?.close(); if (trigger?.isConnected) trigger.focus(); };
  }, []);
  const close = (apply = false) => {
    if (closing) return;
    setClosing(true);
    timer.current = setTimeout(() => { if (apply) onApply(draft); onClose(); }, window.matchMedia('(prefers-reduced-motion: reduce)').matches ? 0 : 240);
  };
  const update = <K extends keyof ExploreFilters>(key: K, value: ExploreFilters[K]) => setDraft(current => ({ ...current, [key]: value }));
  const radios = (legend: string, value: string, choices: readonly (readonly [string, string])[], change: (value: string) => void) => <fieldset>
    <legend>{legend}</legend>{choices.map(([id, label]) => <label className="explore-option" key={id}>
      <input type="radio" name={legend} disabled={legend === 'Food availability' && id === 'false'} checked={value === id} onChange={() => change(id)} /><span>{label}</span>
    </label>)}
  </fieldset>;
  const renderOptions = () => {
    if (unavailable[category]) return <p className="explore-note">{unavailable[category]}</p>;
    if (category === 'Location') {
      const cities = [...new Set(facets.map(item => item.city))].sort();
      const localities = [...new Set(facets.filter(item => !draft.city || item.city.toLowerCase() === draft.city.toLowerCase()).map(item => item.locality))].sort();
      return <>
        {radios('Discovery area', draft.nearby ? 'nearby' : 'manual', [['manual', 'Search any city'], ['nearby', 'Nearby within 5 km']], value => update('nearby', value === 'nearby'))}
        <label className="explore-field">City<input list="explore-cities" value={draft.city} placeholder="All cities" onChange={event => setDraft(current => ({ ...current, city: event.target.value, locality: '' }))} /></label>
        <datalist id="explore-cities">{cities.map(city => <option key={city} value={city} />)}</datalist>
        <label className="explore-field">Locality<input list="explore-localities" value={draft.locality} placeholder="All localities" onChange={event => update('locality', event.target.value)} /></label>
        <datalist id="explore-localities">{localities.map(locality => <option key={locality} value={locality} />)}</datalist>
        <p className="explore-note">{draft.nearby ? 'City and locality narrow results within 5 km. Choose Search any city to search outside this area.' : 'City and locality searches are not limited to your GPS location.'}</p>
      </>;
    }
    if (category === 'PG Category') return radios('PG category', draft.category, [['', 'All categories'], ["Men's PG", "Men's PG"], ["Women's PG", "Women's PG"], ['Co-living', 'Co-living']], value => update('category', value as ExploreFilters['category']));
    if (category === 'Food & Mess') return <>
      {radios('Food availability', draft.foodAvailable === null ? '' : String(draft.foodAvailable), [['', 'Any'], ['true', 'Food available'], ['false', 'No food service']], value => setDraft(current => ({ ...current, foodAvailable: value === '' ? null : value === 'true', foodType: value === 'false' ? '' : current.foodType })))}
      {draft.foodAvailable !== false && radios('Food type', draft.foodType, [['', 'Any'], ['VEGETARIAN', 'Vegetarian'], ['NON_VEGETARIAN', 'Non-vegetarian'], ['BOTH', 'Both']], value => update('foodType', value as ExploreFilters['foodType']))}
      <p className="explore-note">No-food-only search is unavailable: PGs without food settings must remain separate from PGs with no food service. Meal, carriage and serving-time filters are also unavailable. See each PG’s published food details.</p>
    </>;
    if (category === 'Ratings & Reviews') return <>{reviewDimensions.map(([key, label]) => <label className="explore-field" key={key}>{label}
      <select value={draft.reviews[key] || ''} onChange={event => {
        const reviews = { ...draft.reviews };
        if (event.target.value) reviews[key] = Number(event.target.value); else delete reviews[key];
        update('reviews', reviews);
      }}><option value="">Any rating</option>{[3, 3.5, 4, 4.5, 5].map(value => <option key={value} value={value}>{value === 5 ? '5 stars' : `${value} stars and above`}</option>)}</select>
    </label>)}<p className="explore-note">Uses published ratings for each selected dimension. Taste and menu variety are not rated separately.</p></>;
    const matching = amenities.filter(item => facilityCategory(item) === category && item.amenityName.toLowerCase().includes(query.toLowerCase()));
    const groups = [...new Set(matching.map(item => item.category))];
    return <>
      <label className="explore-field">Find a facility<input type="search" value={query} onChange={event => setQuery(event.target.value)} placeholder="Search facilities" /></label>
      <p className="explore-note">Choose one facility across Room Facilities, Amenities and Safety. Selecting another replaces the current choice.</p>
      {draft.amenityCode && <p className="explore-note">Selected: {amenities.find(item => item.amenityCode === draft.amenityCode)?.amenityName || 'Facility'} <button type="button" onClick={() => update('amenityCode', '')}>Clear</button></p>}
      {radios('Facility', draft.amenityCode, [['', 'Any facility']], value => update('amenityCode', value))}
      {groups.map(group => <fieldset key={group}><legend>{group.toLowerCase().replace(/^./, letter => letter.toUpperCase())}</legend>
        {matching.filter(item => item.category === group).map(item => <label className="explore-option" key={item.amenityCode}><input type="radio" name="Facility" checked={draft.amenityCode === item.amenityCode} onChange={() => update('amenityCode', item.amenityCode)} /><span>{item.amenityName}</span></label>)}
      </fieldset>)}
      {!matching.length && <p className="explore-note">No matching facilities available.</p>}
    </>;
  };
  const count = filterCount(draft, undefined, amenities);
  return createPortal(<dialog ref={dialog} aria-labelledby="explore-filter-title" className={`explore-filter-panel ${closing ? 'is-closing' : ''}`}
    onCancel={event => { event.preventDefault(); close(); }}>
    <header><h2 id="explore-filter-title">Filters</h2><button autoFocus type="button" aria-label="Close filters" onClick={() => close()}><X size={22} /></button></header>
    <div className="explore-filter-body">
      <nav aria-label="Filter categories">{filterCategories.map((name, index) => {
        const Icon = icons[index]; const count = filterCount(draft, name, amenities);
        return <button key={name} type="button" aria-current={category === name ? 'true' : undefined} onClick={() => { setCategory(name); setQuery(''); options.current?.scrollTo(0, 0); }}><Icon size={17} aria-hidden="true" /><span>{name}</span>{count > 0 && <b>{count}</b>}</button>;
      })}</nav>
      <div className="explore-filter-options" ref={options}><div key={category} className="explore-option-reveal"><h3><HomeText>{category}</HomeText></h3>{renderOptions()}</div></div>
    </div>
    <footer><button type="button" disabled={closing} onClick={() => setDraft(emptyExploreFilters())}>Clear All</button><button type="button" disabled={closing} className="explore-primary" onClick={() => close(true)}>Apply Filters{count ? ` (${count})` : ''}</button></footer>
  </dialog>, document.body);
}
