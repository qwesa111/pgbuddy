import assert from 'node:assert/strict';
import test from 'node:test';
import {
  changedPublicationObjectKeys,
  changedPublicationPhotos,
  publicationCanRetry,
} from '../src/features/properties/propertyPublication.ts';

test('text-only approval performs zero R2 copies', () => {
  const manifest = [
    { photoId: 'photo-a', objectKey: 'properties/a/final/photo-a.jpg', isChanged: false },
    { photoId: 'photo-b', objectKey: 'properties/a/final/photo-b.jpg', isChanged: false },
  ];
  assert.deepEqual(changedPublicationPhotos(manifest), []);
  assert.deepEqual(changedPublicationObjectKeys(manifest), []);
});

test('changed-photo approval selects only newly required object keys', () => {
  const manifest = [
    { photoId: 'photo-a', objectKey: 'properties/a/final/photo-a.jpg', isChanged: false },
    { photoId: 'photo-b', objectKey: 'properties/a/final/photo-b.jpg', isChanged: true },
  ];
  assert.deepEqual(changedPublicationObjectKeys(manifest), [
    'properties/a/final/photo-b.jpg',
  ]);
});

test('only failed or pending publication states permit retry', () => {
  assert.equal(publicationCanRetry('FAILED'), true);
  assert.equal(publicationCanRetry('PENDING'), true);
  assert.equal(publicationCanRetry('PUBLISHING'), false);
  assert.equal(publicationCanRetry('PUBLISHED'), false);
});
