import assert from 'node:assert/strict';
import test from 'node:test';
import {
  countOwnerPropertiesByStatus,
  filterOwnerProperties,
  getOwnerPropertySummaryPageRequests,
} from '../src/features/properties/propertyListFilters.ts';
import type { OwnerPropertyListEntry } from '../src/features/properties/propertyListFilters.ts';

const properties: OwnerPropertyListEntry[] = [
  { propertyName: 'Maple House', approvalStatus: 'APPROVED', location: { city: 'Pune', locality: 'Koregaon Park' } },
  { propertyName: 'Green Nest', approvalStatus: 'PENDING_APPROVAL', location: { city: 'Pune', locality: 'Baner' } },
  { propertyName: 'City Stay', approvalStatus: 'UNDER_REVIEW', location: { city: 'Mumbai', locality: 'Andheri' } },
  { propertyName: 'Draft PG', approvalStatus: 'DRAFT', location: null },
  { propertyName: 'Maple Annex', approvalStatus: 'CORRECTIONS_REQUIRED', location: { city: 'Pune', locality: 'Koregaon Park' } },
  { propertyName: 'Lake View', approvalStatus: 'REJECTED', location: { city: 'Mumbai', locality: 'Powai' } },
];

test('status filter counts include the correct pending lifecycle states', () => {
  assert.equal(countOwnerPropertiesByStatus(properties, 'ALL'), 6);
  assert.equal(countOwnerPropertiesByStatus(properties, 'PENDING'), 2);
  assert.equal(countOwnerPropertiesByStatus(properties, 'APPROVED'), 1);
  assert.equal(countOwnerPropertiesByStatus(properties, 'CORRECTIONS_REQUIRED'), 1);
});

test('property search matches names, city and locality without case sensitivity', () => {
  assert.deepEqual(filterOwnerProperties(properties, '  MAPLE ', 'ALL').map((property) => property.propertyName), [
    'Maple House',
    'Maple Annex',
  ]);
  assert.equal(filterOwnerProperties(properties, 'mUmBaI', 'ALL').length, 2);
  assert.equal(filterOwnerProperties(properties, 'koregaon', 'ALL').length, 2);
  assert.equal(filterOwnerProperties(properties, 'Pune', 'APPROVED').length, 1);
});

test('owner summary requests stay within the RPC limit and cover each offset once', () => {
  assert.deepEqual(getOwnerPropertySummaryPageRequests(0), []);
  assert.deepEqual(getOwnerPropertySummaryPageRequests(120), [
    { limit: 50, offset: 0 },
    { limit: 50, offset: 50 },
    { limit: 50, offset: 100 },
  ]);
  assert.deepEqual(getOwnerPropertySummaryPageRequests(Number.NaN), []);
});
