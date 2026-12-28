import React, { useState } from 'react';
import { ArrowRight, CalendarDays, Check, ChefHat, ChevronRight, CirclePlus, Clock3, Coffee, CookingPot, Moon, Salad, Settings, Soup, Sunrise, UtensilsCrossed, Wallet }  from 'lucide-react';
import { HomeSection, HomeText } from '../../pages/tenant/tenantHomeMotion';
import type { PropertyFoodMenuEntry, PropertyMealType } from './propertyApi';
import { createDefaultFoodMenu, WEEK_DAYS } from './propertyMenu';

export function FoodMealIcon({ meal }: { meal: PropertyMealType }) {
  const Icon = meal === 'BREAKFAST' ? Sunrise : meal === 'LUNCH' ? UtensilsCrossed : meal === 'SNACKS' ? Coffee : Moon;
  return <span className={`food-meal-symbol food-meal-symbol-${meal.toLowerCase()}`}><Icon size={21} aria-hidden="true" /></span>;
}

/** Presentation only: reads the same unsaved menu used by the editor. */
export function FoodWeeklyPreview({ menu, expanded = false }: { menu: PropertyFoodMenuEntry[]; expanded?: boolean }) {
  const entries = createDefaultFoodMenu(menu);
  return <details className="owner-food-draft-preview" open={expanded || undefined}>
    <summary><CalendarDays size={20} aria-hidden="true" />Weekly Preview</summary>
    <div className="owner-food-preview-rail" tabIndex={0} role="region" aria-label="Seven-day draft menu preview">
      {WEEK_DAYS.map((day, index) => <article key={day}>
        <h3>{day}</h3>
        {entries.filter(entry => entry.dayOfWeek === index + 1).map(entry => <div className="owner-food-preview-meal" key={entry.mealType}>
          <FoodMealIcon meal={entry.mealType} />
          <div><h4>{entry.mealType.charAt(0) + entry.mealType.slice(1).toLowerCase()}</h4>
            <p>{entry.isAvailable ? entry.dishes.filter(Boolean).join(', ') || 'No dishes configured' : 'Unavailable'}</p>
            {entry.isAvailable && <small>{entry.startTime || 'Not set'} â€“ {entry.endTime || 'Not set'}</small>}
          </div>
        </div>)}
      </article>)}
    </div>
  </details>;
}

const facilityHeadings: Record<string, string> = {
  packed_breakfast: 'Packed Meals',
  special_dietary_requests: 'Special Facilities',
  vegetarian_available: 'Dietary Options',
  breakfast_available: 'Meal Facilities',
  food_carriage_available: 'Additional Facilities',
};

export function FoodFacilityHeading({ field }: { field: string }) {
  return facilityHeadings[field] ? <h3 className="owner-food-facility-heading">{facilityHeadings[field]}</h3> : null;
}


export function FoodCardTitle({ kind, title }: { kind: string; title: string }) {
  const Icon = { availability: UtensilsCrossed, type: Salad, preparation: ChefHat, serving: CookingPot, additional: CirclePlus, charges: Wallet, timings: CalendarDays }[kind] || UtensilsCrossed;
  return <span className="food-reference-card-title"><Icon size={21} aria-hidden="true" /><span>{title}</span></span>;
}

export function FoodSectionHeading({ tab }: { tab: 'settings' | 'timings' | 'menu' | 'facilities' }) {
  const [title, description, Icon] = {
    settings: ['Food facilities and weekly menu', 'Configure basic food settings for this property.', UtensilsCrossed],
    timings: ['Meal timings', 'Set the timing for each meal.', Clock3],
    menu: ['Weekly menu setup', 'Plan the meals for the week.', CalendarDays],
    facilities: ['Food facilities', 'Manage packed meals, dietary options and services.', ChefHat],
  }[tab] as [string, string, typeof UtensilsCrossed];
  return <header className="food-reference-section-heading"><Icon size={27} aria-hidden="true" /><div><h2><HomeText>{title}</HomeText></h2><p><HomeText>{description}</HomeText></p></div></header>;
}

export function FoodEmptyState({ onConfigure }: { onConfigure: () => void }) {
  return <div className="food-reference-empty">
    <HomeSection className="food-reference-empty-intro">
      <div className="food-reference-bowl" aria-hidden="true"><Soup size={105} strokeWidth={1.2} /><span /><i /></div>
      <h2><HomeText>Food and mess settings are not configured for this property.</HomeText></h2>
      <p>Set up food availability, timings, weekly menu and facilities to give tenants a better experience.</p>
      <button type="button" onClick={onConfigure}><Settings size={21} />Configure Food &amp; Mess<ArrowRight size={20} /></button>
    </HomeSection>
    <HomeSection delay={100} className="food-reference-setup-card"><h3>What you can set up</h3>
      {['Food availability & type', 'Meal timings (Breakfast, Lunch, Snacks, Dinner)', 'Weekly menu (Daily / Custom)', 'Additional food facilities'].map(text => <p key={text}><Check size={19} /><span>{text}</span></p>)}
    </HomeSection>
  </div>;
}

/** A disclosure around the existing controlled meal fields, with no data conversion. */
export function FoodMealEditorFrame({ enhanced, entry, className, children }: {
  enhanced: boolean; entry: PropertyFoodMenuEntry; className: string; children: React.ReactNode;
}) {
  const [expanded, setExpanded] = useState(false);
  if (!enhanced) return <fieldset className={className}>{children}</fieldset>;
  const [legend, availability, ...fields] = React.Children.toArray(children);
  const name = entry.mealType.charAt(0) + entry.mealType.slice(1).toLowerCase();
  return <article className="food-reference-meal-row">
    <div className="food-reference-meal-summary">
      <FoodMealIcon meal={entry.mealType} />
      <button type="button" className="food-reference-meal-open" aria-expanded={expanded} aria-label={`Edit ${name}`} onClick={() => setExpanded(!expanded)}>
        <strong>{name}</strong><span>{!entry.isAvailable ? 'Unavailable' : entry.dishes.filter(Boolean).join(', ') || `Set dishes for ${name.toLowerCase()}`}</span>
      </button>
      <div className="food-reference-availability" aria-label={`${name} availability`}>{availability}</div>
      <button type="button" className="food-reference-meal-chevron" aria-label={`${expanded ? 'Close' : 'Open'} ${name} editor`} aria-expanded={expanded} onClick={() => setExpanded(!expanded)}><ChevronRight size={18} /></button>
    </div>
    <fieldset hidden={!expanded} className="food-reference-meal-fields">{legend}{fields}</fieldset>
  </article>;
}
