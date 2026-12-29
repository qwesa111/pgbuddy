import assert from 'node:assert/strict';
import test from 'node:test';
import { propertyQueryKeyMatches } from '../src/features/properties/propertyCache.ts';

test('targeted property invalidation matches only affected RPC query keys', () => {
  assert.equal(propertyQueryKeyMatches(
    ['property', 'user-a', 'get_public_property_detail_v4', { p_property_id: 'property-a' }],
    'property-a',
  ), true);
  assert.equal(propertyQueryKeyMatches(
    ['property', 'user-a', 'get_public_property_detail_v4', { p_property_id: 'property-b' }],
    'property-a',
  ), false);
  assert.equal(propertyQueryKeyMatches(
    ['property', 'user-a', 'admin_get_property_revision_details_v2', {
      p_property_id: 'property-a',
      p_revision_id: 'revision-a',
    }],
    'property-a',
    'revision-a',
  ), true);
  assert.equal(propertyQueryKeyMatches(
    ['property', 'user-a', 'admin_get_property_revision_details_v2', {
      p_property_id: 'property-a',
      p_revision_id: 'revision-b',
    }],
    'property-a',
    'revision-a',
  ), false);
});

test('public and summary queries are invalidated for the affected property', () => {
  assert.equal(propertyQueryKeyMatches(
    ['property', 'anonymous', 'get_public_property_listings_v4', { p_limit: 24 }],
    'property-a',
  ), true);
  assert.equal(propertyQueryKeyMatches(
    ['property', 'anonymous', 'get_public_property_listings_reviews_v1', { p_limit: 24 }],
    'property-a',
  ), true);
  assert.equal(propertyQueryKeyMatches(
    ['property', 'owner-a', 'owner_list_property_summaries', { p_limit: 20 }],
    'property-a',
  ), true);
  assert.equal(propertyQueryKeyMatches(
    ['property', 'owner-a', 'owner_list_property_summaries_v2', { p_limit: 20 }],
    'property-a',
  ), true);
  assert.equal(propertyQueryKeyMatches(
    ['property', 'owner-a', 'owner_get_property_module_v1', {
      p_property_id: 'property-a',
      p_module: 'FOOD',
    }],
    'property-a',
  ), true);
  assert.equal(propertyQueryKeyMatches(
    ['property', 'owner-a', 'owner_get_property_module_v1', {
      p_property_id: 'property-b',
      p_module: 'FOOD',
    }],
    'property-a',
  ), false);
});
