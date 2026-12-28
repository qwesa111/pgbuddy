import React from 'react';
import type { PropertyDraftData } from './propertyApi';
import { WEEK_DAYS } from './propertyMenu';
import { NEARBY_FACILITY_DISTANCE_OPTIONS } from './propertyNearbyFacilities';

const label = (value: string) => value.replaceAll('_', ' ').toLowerCase().replace(/^./, (letter) => letter.toUpperCase());
function Fields({ values }: { values: Record<string, unknown> }) {
  return <dl className="grid gap-3 text-sm sm:grid-cols-2">{Object.entries(values).map(([key, value]) => <div key={key} className="min-w-0">
    <dt className="text-xs text-slate-500">{label(key)}</dt>
    <dd className="break-words whitespace-pre-wrap">{value === null || value === '' ? 'Not provided' : typeof value === 'boolean' ? (value ? 'Yes' : 'No') : Array.isArray(value) ? value.join('; ') || 'None' : typeof value === 'object' ? <Fields values={value as Record<string, unknown>} /> : String(value).replaceAll('_', ' ')}</dd>
  </div>)}</dl>;
}
export function PropertySubmissionReview({ data, amenityNames, photos }: {
  data: PropertyDraftData; amenityNames: string[];
  photos: Array<{ id: string; url?: string | null; isCover: boolean }>;
}) {
  const { location, food, food_menu, rules, amenity_codes: _codes, amenity_settings, nearby_facilities, ...basic } = data;
  return <div className="space-y-5">
    <section><h3 className="mb-2 font-semibold">Basic information</h3><Fields values={basic} /></section>
    <section><h3 className="mb-2 font-semibold">Location</h3><Fields values={location} /></section>
    <section><h3 className="mb-2 font-semibold">Nearby facilities</h3><dl className="grid gap-3 text-sm sm:grid-cols-2">
      {nearby_facilities.filter((facility) => facility.distance_code !== 'NOT_SPECIFIED').map((facility) => {
        const distance = NEARBY_FACILITY_DISTANCE_OPTIONS.find((option) => option.code === facility.distance_code)?.label ?? facility.distance_code;
        return <div key={facility.facility_code}>
          <dt className="text-xs text-slate-500">{label(facility.facility_code)}</dt>
          <dd>{distance}</dd>
        </div>;
      })}
      {!nearby_facilities.some((facility) => facility.distance_code !== 'NOT_SPECIFIED') && <p className="text-sm text-slate-500">No nearby facilities specified.</p>}
    </dl></section>
    <section><h3 className="mb-2 font-semibold">Photographs in display order</h3><div className="grid grid-cols-2 gap-3 sm:grid-cols-3">{photos.map((photo, index) => <figure key={photo.id}>
      {photo.url ? <img src={photo.url} alt={`Property photograph ${index + 1}`} className="h-28 w-full rounded-lg object-cover" loading="lazy" decoding="async" /> : <p>Preview unavailable</p>}
      <figcaption className="text-xs">Photograph {index + 1}{photo.isCover ? ' · Cover' : ''}</figcaption>
    </figure>)}</div></section>
    <section><h3 className="mb-2 font-semibold">Amenities</h3><p className="text-sm">{amenityNames.join(', ') || 'None selected'}</p>
      {Object.keys(amenity_settings).length > 0 && <div className="mt-3 space-y-3">{Object.entries(amenity_settings).map(([code, settings]) => <article key={code} className="rounded-lg border p-3">
        <h4 className="text-sm font-semibold">{amenityNames.find((name) => name === code) ?? label(code)}</h4>
        <Fields values={settings} />
      </article>)}</div>}
    </section>
    <section><h3 className="mb-2 font-semibold">Food settings</h3><Fields values={food} /></section>
    {food.food_available && <section><h3 className="mb-2 font-semibold">Weekly menu</h3><div className="grid gap-3 sm:grid-cols-2">{food_menu.map(({ day_of_week, meal_type, ...meal }) => <article key={`${day_of_week}-${meal_type}`} className="rounded-lg border p-3">
      <h4 className="mb-2 text-sm font-semibold">{WEEK_DAYS[day_of_week - 1]} · {label(meal_type)}</h4><Fields values={meal} />
    </article>)}</div></section>}
    <section><h3 className="mb-2 font-semibold">House rules</h3><Fields values={rules} /></section>
  </div>;
}
