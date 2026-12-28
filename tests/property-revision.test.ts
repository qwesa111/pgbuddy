import assert from 'node:assert/strict';
import test from 'node:test';
import {
  isRevisionReviewable,
  revisionRequestLabel,
} from '../src/features/properties/propertyRevision.ts';

test('only the current pending revision is reviewable', () => {
  assert.equal(isRevisionReviewable('PENDING_APPROVAL', 'revision-a', 'revision-a'), true);
  assert.equal(isRevisionReviewable('APPROVED', 'revision-a', 'revision-a'), false);
  assert.equal(isRevisionReviewable('PENDING_APPROVAL', 'revision-b', 'revision-a'), false);
});

test('revision request labels distinguish registrations and updates', () => {
  assert.equal(revisionRequestLabel('NEW_PROPERTY'), 'New Property Registration');
  assert.equal(revisionRequestLabel('PROPERTY_UPDATE'), 'Existing Property Update');
});
