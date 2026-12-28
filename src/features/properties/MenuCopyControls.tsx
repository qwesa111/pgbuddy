import React, { useState } from 'react';
import type { PropertyFoodMenuEntry, PropertyMealType } from './propertyApi';
import { clearMenu, copyMenu, MEAL_TYPES, WEEK_DAYS } from './propertyMenu';

export function MenuCopyControls({ menu, onChange }: { menu: PropertyFoodMenuEntry[]; onChange: (menu: PropertyFoodMenuEntry[]) => void }) {
  const [source, setSource] = useState(1);
  const [target, setTarget] = useState('week');
  const [meals, setMeals] = useState<PropertyMealType[]>([...MEAL_TYPES]);
  const days = target === 'week' ? [1, 2, 3, 4, 5, 6, 7] : target === 'weekdays' ? [1, 2, 3, 4, 5] : target === 'weekends' ? [6, 7] : [Number(target)];
  return <fieldset className="grid gap-3 rounded-xl border border-slate-200 p-3 sm:grid-cols-2 dark:border-slate-700">
    <legend className="px-1 text-sm font-semibold">Copy or clear selected meals</legend>
    <label className="text-sm">Copy from
      <select className="ml-2 rounded border bg-transparent p-2" value={source} onChange={(event) => setSource(Number(event.target.value))}>
        {WEEK_DAYS.map((day, index) => <option key={day} value={index + 1}>{day}</option>)}
      </select>
    </label>
    <label className="text-sm">Apply to
      <select className="ml-2 rounded border bg-transparent p-2" value={target} onChange={(event) => setTarget(event.target.value)}>
        <option value="week">Entire week</option><option value="weekdays">All weekdays</option><option value="weekends">Weekends</option>
        {WEEK_DAYS.map((day, index) => <option key={day} value={index + 1}>{day}</option>)}
      </select>
    </label>
    <div className="flex flex-wrap gap-3 sm:col-span-2">{MEAL_TYPES.map((meal) => <label key={meal} className="flex gap-1 text-xs">
      <input type="checkbox" checked={meals.includes(meal)} onChange={(event) => setMeals(event.target.checked ? [...meals, meal] : meals.filter((value) => value !== meal))} />{meal}
    </label>)}</div>
    <button type="button" disabled={!meals.length} className="min-h-10 rounded border px-3 text-sm disabled:opacity-50" onClick={() => onChange(copyMenu(menu, source, days, meals))}>Copy selected meals</button>
    <button type="button" disabled={!meals.length} className="min-h-10 rounded border px-3 text-sm disabled:opacity-50" onClick={() => onChange(clearMenu(menu, days, meals))}>Clear selected meals</button>
    <p className="text-xs text-slate-500 sm:col-span-2">These controls switch to an individual seven-day menu so only your selected days change.</p>
  </fieldset>;
}
