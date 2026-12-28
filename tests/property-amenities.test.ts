import assert from 'node:assert/strict';
import test from 'node:test';
import {
  removeAmenitySettings,
  updateAmenitySetting,
} from '../src/features/properties/propertyAmenities.ts';

test('amenity settings update only the selected amenity and key', () => {
  const current = {
    WIFI: { charge_mode: 'INCLUDED' },
    PARKING: { charge_mode: 'FREE' },
  };
  const updated = updateAmenitySetting(current, 'WIFI', 'internet_speed', '100 Mbps');
  assert.deepEqual(updated.WIFI, { charge_mode: 'INCLUDED', internet_speed: '100 Mbps' });
  assert.deepEqual(updated.PARKING, { charge_mode: 'FREE' });
});

test('removing an amenity deletes only its settings', () => {
  const current = {
    WIFI: { charge_mode: 'INCLUDED' },
    PARKING: { charge_mode: 'FREE' },
  };
  const removed = removeAmenitySettings(current, 'WIFI');
  assert.deepEqual(removed, { PARKING: { charge_mode: 'FREE' } });
});
