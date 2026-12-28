import type { PropertyDraftData, PropertyFoodMenuEntry, PropertyMealType } from './propertyApi';

export const MEAL_TYPES: PropertyMealType[] = ['BREAKFAST', 'LUNCH', 'SNACKS', 'DINNER'];
export const WEEK_DAYS = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
export type MenuMode = PropertyDraftData['food']['menu_configuration_mode'];

export function createDefaultFoodMenu(existing: PropertyFoodMenuEntry[] = []): PropertyFoodMenuEntry[] {
  return WEEK_DAYS.flatMap((_, index) => MEAL_TYPES.map((mealType) => {
    const entry = existing.find((item) => item.dayOfWeek === index + 1 && item.mealType === mealType);
    return entry ? { ...entry, dishes: [...entry.dishes] } : {
      dayOfWeek: index + 1, mealType, isAvailable: false, dishes: [], description: null,
      dietaryType: 'NOT_SPECIFIED', startTime: null, endTime: null, isSpecial: false,
    };
  }));
}

export function applyDefaultMealTimings(
  existing: PropertyFoodMenuEntry[],
  timings: PropertyDraftData['food']['default_meal_timings'],
): PropertyFoodMenuEntry[] {
  return existing.map((entry) => {
    const timing = timings[entry.mealType];
    return {
      ...entry,
      startTime: timing?.start || null,
      endTime: timing?.end || null,
    };
  });
}

export function normalizeMenu(existing: PropertyFoodMenuEntry[], mode: MenuMode): PropertyFoodMenuEntry[] {
  if (mode === 'NOT_CONFIGURED') return [];
  const week = createDefaultFoodMenu(existing);
  return week.map((entry) => {
    const sourceDay = mode === 'SAME_DAILY' ? 1 : mode === 'WEEKDAY_WEEKEND' ? (entry.dayOfWeek <= 5 ? 1 : 6) : entry.dayOfWeek;
    const source = week.find((item) => item.dayOfWeek === sourceDay && item.mealType === entry.mealType)!;
    return { ...source, dayOfWeek: entry.dayOfWeek, dishes: [...source.dishes] };
  });
}

export function updateFoodMenuEntry(existing: PropertyFoodMenuEntry[], entry: PropertyFoodMenuEntry, mode: MenuMode, changes: Partial<PropertyFoodMenuEntry>): PropertyFoodMenuEntry[] {
  return createDefaultFoodMenu(existing).map((item) => {
    const sameGroup = mode === 'SAME_DAILY' || (mode === 'WEEKDAY_WEEKEND'
      ? (item.dayOfWeek <= 5) === (entry.dayOfWeek <= 5) : item.dayOfWeek === entry.dayOfWeek);
    return item.mealType === entry.mealType && sameGroup
      ? { ...item, ...changes, dayOfWeek: item.dayOfWeek, mealType: item.mealType } : item;
  });
}

export function copyMenu(existing: PropertyFoodMenuEntry[], sourceDay: number, targetDays: number[], meals: PropertyMealType[]): PropertyFoodMenuEntry[] {
  const week = createDefaultFoodMenu(existing);
  return week.map((entry) => {
    if (!targetDays.includes(entry.dayOfWeek) || !meals.includes(entry.mealType)) return entry;
    const source = week.find((item) => item.dayOfWeek === sourceDay && item.mealType === entry.mealType)!;
    return { ...source, dayOfWeek: entry.dayOfWeek, dishes: [...source.dishes] };
  });
}

export function clearMenu(existing: PropertyFoodMenuEntry[], targetDays: number[], meals: PropertyMealType[]): PropertyFoodMenuEntry[] {
  const empty = createDefaultFoodMenu();
  return createDefaultFoodMenu(existing).map((entry, index) => targetDays.includes(entry.dayOfWeek) && meals.includes(entry.mealType) ? empty[index] : entry);
}
