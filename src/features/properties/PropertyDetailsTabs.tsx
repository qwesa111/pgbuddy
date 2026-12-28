import React, { useState } from 'react';
import { Armchair, Bath, Car, CircleCheck, Clock, Coffee, Grid2X2, Leaf, Moon, ShieldCheck, Sun, Utensils, WashingMachine } from 'lucide-react';
import type { PropertyAmenityOption, PublicPropertyRecord } from './propertyApi';
import { HomeSection } from '../../pages/tenant/tenantHomeMotion';

const groups = {
  COMMON: ['Core Facilities', Grid2X2], ROOM: ['Living & Comfort', Armchair], BATHROOM: ['Bathroom Facilities', Bath],
  LAUNDRY: ['Laundry & Housekeeping', WashingMachine], KITCHEN: ['Kitchen & Dining', Utensils], SAFETY: ['Safety & Security', ShieldCheck], PARKING: ['Parking', Car],
} as const;
export function PropertyFacilities({ property, catalog }: { property: PublicPropertyRecord; catalog: PropertyAmenityOption[] }) {
  const categories = [...Object.keys(groups), 'OTHER'];
  const categoryOf = (code: string) => catalog.find(item => item.amenityCode === code)?.category || 'OTHER';
  return <section><h2>Facilities &amp; Amenities</h2>
    {!property.amenities.length && <p className="pg-muted">No facilities are listed.</p>}
    {categories.map(category => {
      const facilities = property.amenities.filter(item => categoryOf(item.code) === category);
      if (!facilities.length) return null;
      const [label, Icon] = groups[category as keyof typeof groups] || ['Other Facilities', CircleCheck];
      const tiles = (items: typeof facilities) => <div className="pg-facility-grid">{items.map(item => <div key={item.code}><Icon size={22} aria-hidden="true"/><span>{item.name}</span></div>)}</div>;
      return <HomeSection key={category} className="pg-card pg-facility-group"><h3>{label}</h3>{tiles(facilities.slice(0,8))}
        {facilities.length > 8 && <details className="pg-more"><summary>+{facilities.length - 8} more facilities</summary>{tiles(facilities.slice(8))}</details>}
      </HomeSection>;
    })}
    {property.amenitySettings && Object.keys(property.amenitySettings).length > 0 && <details className="pg-card pg-disclosure"><summary>Additional facility settings</summary>{Object.entries(property.amenitySettings).map(([code, settings]) => <p className="pg-muted" key={code}><strong>{catalog.find(item => item.amenityCode === code)?.amenityName || code.replaceAll('_',' ')}</strong>: {Object.entries(settings).map(([key,value]) => `${key.replaceAll('_',' ')}: ${Array.isArray(value) ? value.join(', ') : value}`).join(' · ')}</p>)}</details>}
    {property.nearbyFacilities?.some(item => item.distance_code !== 'NOT_SPECIFIED') && <details className="pg-card pg-disclosure"><summary>Nearby facilities</summary>{property.nearbyFacilities.filter(item => item.distance_code !== 'NOT_SPECIFIED').map(item => <p key={item.facility_code} className="pg-muted">{item.facility_code.replaceAll('_',' ')}: {item.distance_code.replaceAll('_',' ')}</p>)}<p className="pg-muted">Approximate owner-provided distances.</p></details>}
  </section>;
}

const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const mealIcons = { BREAKFAST: Sun, LUNCH: Utensils, SNACKS: Coffee, DINNER: Moon };
export function PropertyFood({ property }: { property: PublicPropertyRecord }) {
  const [day, setDay] = useState(() => {
    const today = new Intl.DateTimeFormat('en-US', { weekday: 'short', timeZone: 'Asia/Kolkata' }).format(new Date());
    return Math.max(0, days.indexOf(today)) + 1;
  });
  const food = property.food;
  const meals = (selected: number) => (property.foodMenu || []).filter(item => item.dayOfWeek === selected && item.isAvailable);
  const renderMeals = (selected: number) => meals(selected).map(meal => {
    const Icon = mealIcons[meal.mealType] || Utensils;
    return <HomeSection key={`${selected}-${meal.mealType}`} className="pg-meal"><Icon size={22} aria-hidden="true"/><div><h3>{meal.mealType.charAt(0) + meal.mealType.slice(1).toLowerCase()}</h3><p>{meal.dishes.join(', ') || 'No dishes listed'}</p>{meal.description && <p className="pg-muted">{meal.description}</p>}</div><div className="pg-meal-time"><Clock size={13}/><span>{meal.startTime && meal.endTime ? `${meal.startTime} – ${meal.endTime}` : 'Timing unavailable'}</span>{meal.isSpecial && <b>Special</b>}</div></HomeSection>;
  });
  return <section className="pg-food"><h2>Food &amp; Menu</h2>
    {!food ? <p className="pg-card pg-muted">Food settings have not been configured.</p> : !food.foodAvailable ? <p className="pg-card pg-muted">Food service is not available at this PG.</p> : <>
      <div className="pg-food-options">{[[food.vegetarianAvailable,'Vegetarian'],[food.nonVegetarianAvailable,'Non-vegetarian'],[food.eggsAvailable,'Eggs'],[food.jainAvailable,'Jain meals'],[food.foodCarriageAvailable,'Food carriage'],[food.selfCookingAvailable,'Self-cooking']].filter(([available]) => available === true).map(([,label]) => <span key={String(label)}><Leaf size={17}/>{String(label)}</span>)}</div>
      <div className="pg-days" aria-label="Menu day">{days.map((label,index) => <button type="button" key={label} aria-pressed={day === index+1} onClick={() => setDay(index+1)}>{label}</button>)}</div>
      <div className="pg-card pg-day-menu" key={day}>{meals(day).length ? renderMeals(day) : <p className="pg-muted">No published meals for this day.</p>}</div>
      {/* <details className="pg-card pg-disclosure"><summary>View Full Weekly Menu</summary>{days.map((label,index) => <div key={label} className="pg-week-day"><h3>{label}</h3>{meals(index+1).length ? renderMeals(index+1) : <p className="pg-muted">No published meals.</p>}</div>)}</details> */}
    </>}
  </section>;
}
