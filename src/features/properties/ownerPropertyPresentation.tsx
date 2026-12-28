import React, { useId, useState } from 'react';
import { CalendarDays, ChevronDown, Utensils, Wifi, Zap, Droplets, BedDouble, Bath, WashingMachine, ShieldCheck, Sparkles, Tv, Car, CookingPot, Fan, Armchair } from 'lucide-react';
import { HomeSection, HomeText } from '../../pages/tenant/tenantHomeMotion';
import type { PropertyAmenity, PropertyAmenityOption, PropertyFoodMenuEntry } from './propertyApi';

export function readablePropertyValue(value: unknown): string {
  if (value == null || value === '') return 'Not specified';
  if (typeof value === 'boolean') return value ? 'Yes' : 'No';
  if (typeof value === 'number') return String(value);
  if (Array.isArray(value)) return value.map(readablePropertyValue).join(', ') || 'None specified';
  if (typeof value === 'object') return Object.entries(value).map(([key, item]) => `${readablePropertyValue(key)}: ${readablePropertyValue(item)}`).join('; ');
  const text = String(value);
  return text.includes('_') || /^[A-Z\s]+$/.test(text) || /[a-z][A-Z]/.test(text)
    ? text.replace(/([a-z])([A-Z])/g, '$1 $2').replaceAll('_', ' ').toLowerCase().replace(/^./, (letter) => letter.toUpperCase())
    : text;
}

const facilityIcons: Record<string, typeof Wifi> = { wifi: Wifi, zap: Zap, droplets: Droplets, 'glass-water': Droplets, bed: BedDouble, 'bed-double': BedDouble, bath: Bath, 'washing-machine': WashingMachine, shield: ShieldCheck, 'shield-check': ShieldCheck, tv: Tv, car: Car, 'cooking-pot': CookingPot, fan: Fan, armchair: Armchair, utensils: Utensils };
export function OwnerFacilityGrid({ amenities, options }: { amenities: PropertyAmenity[]; options: PropertyAmenityOption[] }) {
  const groups = [...new Set(amenities.map((amenity) => options.find((option) => option.amenityCode === amenity.code)?.category || 'Facilities'))];
  return <>{groups.map((category) => <div key={category}><h3 className="op-facility-category">{readablePropertyValue(category)}</h3><div className="op-facilities-grid">{amenities.filter((amenity) => (options.find((option) => option.amenityCode === amenity.code)?.category || 'Facilities') === category).map((amenity, index) => {
    const option = options.find((item) => item.amenityCode === amenity.code);
    const Icon = facilityIcons[option?.iconName.toLowerCase() || ''] || Sparkles;
    return <HomeSection key={amenity.code} delay={index * 35} className="op-facility"><Icon size={22} aria-hidden="true" /><HomeText>{amenity.name}</HomeText></HomeSection>;
  })}</div></div>)}</>;
}

export function OwnerWeeklyMenu({ menu }: { menu: PropertyFoodMenuEntry[] }) {
  const [expanded, setExpanded] = useState<number[]>([]);
  const id = useId();
  return <div className="op-weekly-menu">{['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'].map((day, index) => {
    const open = expanded.includes(index);
    const meals = menu.filter((meal) => meal.dayOfWeek === index + 1);
    return <HomeSection key={day} delay={index * 35} className="op-menu-day">
      <h3><button type="button" aria-expanded={open} aria-controls={`${id}-${index}`} onClick={() => setExpanded((current) => open ? current.filter((item) => item !== index) : [...current, index])}><CalendarDays size={18} /><HomeText>{day}</HomeText><ChevronDown size={18} className={open ? 'is-open' : ''} /></button></h3>
      <div className={`op-accordion-body ${open ? 'is-open' : ''}`} id={`${id}-${index}`} aria-hidden={!open} inert={!open}>
        <div>{meals.length ? meals.map((meal) => <div className="op-meal" key={meal.mealType}><strong><Utensils size={15} />{readablePropertyValue(meal.mealType)}{meal.isSpecial ? ' · Special' : ''}</strong><p>{meal.isAvailable ? meal.dishes.join(', ') || 'No dishes listed' : 'Unavailable'}</p>{meal.description && <p>{meal.description}</p>}{meal.isAvailable && <small>{meal.startTime || 'Time not set'} – {meal.endTime || 'Time not set'}{meal.dietaryType !== 'NOT_SPECIFIED' ? ` · ${readablePropertyValue(meal.dietaryType)}` : ''}</small>}</div>) : <p className="op-muted">No menu configured for this day.</p>}</div>
      </div>
    </HomeSection>;
  })}</div>;
}
