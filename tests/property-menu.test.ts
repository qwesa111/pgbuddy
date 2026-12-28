import assert from 'node:assert/strict';
import test from 'node:test';
import { clearMenu, copyMenu, createDefaultFoodMenu, normalizeMenu, updateFoodMenuEntry } from '../src/features/properties/propertyMenu.ts';

test('weekly modes preserve 28 unique meal slots and normalize weekday/weekend groups', () => {
  let week = createDefaultFoodMenu();
  week = updateFoodMenuEntry(week, week[0], 'CUSTOM_SEVEN_DAY', { dishes: ['Test dish'], isAvailable: true });
  const daily = normalizeMenu(week, 'SAME_DAILY');
  assert.equal(daily.length, 28);
  assert.equal(new Set(daily.map((meal) => `${meal.dayOfWeek}:${meal.mealType}`)).size, 28);
  assert.equal(daily.filter((meal) => meal.mealType === 'BREAKFAST' && meal.dishes[0] === 'Test dish').length, 7);
  const grouped = normalizeMenu(week, 'WEEKDAY_WEEKEND');
  assert.equal(grouped.filter((meal) => meal.dishes[0] === 'Test dish').length, 5);
  assert.deepEqual(normalizeMenu(week, 'NOT_CONFIGURED'), []);
});

test('copy and clear only affect selected days and meals without sharing dish arrays', () => {
  const week = createDefaultFoodMenu();
  week[0] = { ...week[0], dishes: ['Synthetic dish'], description: 'Fixture', dietaryType: 'JAIN', startTime: '08:00', endTime: '09:00', isAvailable: true, isSpecial: true };
  const copied = copyMenu(week, 1, [6, 7], ['BREAKFAST']);
  assert.deepEqual(copied[20], { ...week[0], dayOfWeek: 6 });
  assert.equal(copied[4].isAvailable, false);
  copied[20].dishes.push('Another dish');
  assert.equal(week[0].dishes.length, 1);
  assert.equal(copied[24].dishes.length, 1);
  const cleared = clearMenu(copied, [6], ['BREAKFAST']);
  assert.equal(cleared[20].isAvailable, false);
  assert.deepEqual(cleared[20].dishes, []);
  assert.equal(cleared[24].isAvailable, true);
});

test('editing a weekend in grouped mode cannot change weekdays', () => {
  const week = createDefaultFoodMenu();
  const changed = updateFoodMenuEntry(week, week[20], 'WEEKDAY_WEEKEND', { isSpecial: true });
  assert.deepEqual(changed.filter((meal) => meal.isSpecial).map((meal) => meal.dayOfWeek), [6, 7]);
});
