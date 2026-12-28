import assert from 'node:assert/strict';
import test from 'node:test';
import {
  createDefaultNearbyFacilities,
  updateNearbyFacilityDistance,
} from '../src/features/properties/propertyNearbyFacilities.ts';

test('nearby facilities default to not specified and preserve existing selections', () => {
  const options = [
    { facilityCode: 'BUS_STOP', facilityName: 'Bus stop', displayOrder: 10 },
    { facilityCode: 'METRO_STATION', facilityName: 'Metro station', displayOrder: 20 },
  ];
  const defaults = createDefaultNearbyFacilities(options);
  assert.deepEqual(defaults, [
    { facilityCode: 'BUS_STOP', distanceCode: 'NOT_SPECIFIED' },
    { facilityCode: 'METRO_STATION', distanceCode: 'NOT_SPECIFIED' },
  ]);

  const preserved = createDefaultNearbyFacilities(options, [
    { facilityCode: 'BUS_STOP', distanceCode: 'WITHIN_500M' },
  ]);
  assert.equal(preserved[0].distanceCode, 'WITHIN_500M');
  assert.equal(preserved[1].distanceCode, 'NOT_SPECIFIED');
});

test('nearby facility updates only change the selected facility', () => {
  const current = createDefaultNearbyFacilities([
    { facilityCode: 'BUS_STOP', facilityName: 'Bus stop', displayOrder: 10 },
    { facilityCode: 'METRO_STATION', facilityName: 'Metro station', displayOrder: 20 },
  ]);
  const updated = updateNearbyFacilityDistance(current, 'METRO_STATION', 'FROM_1KM_TO_3KM');
  assert.equal(updated[0].distanceCode, 'NOT_SPECIFIED');
  assert.equal(updated[1].distanceCode, 'FROM_1KM_TO_3KM');
});
