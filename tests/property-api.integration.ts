import assert from 'node:assert/strict';
import { getPrivatePhotoUrls, listAmenities, deletePhoto } from '../src/features/properties/propertyApi';
import { supabase } from '../src/lib/supabase';
import { clearSessionQueryCache, queryClient } from '../src/lib/queryClient';

const id = (index: number) => `00000000-0000-4000-8000-${String(index).padStart(12, '0')}`;
let currentUser = 'owner-a';
let calls: string[][] = [];
let ttl = 300;
let failBatch = false;
let afterRead: (() => Promise<void>) | undefined;
Object.assign(supabase.auth, { getSession: async () => ({ data: { session: currentUser ? { user: { id: currentUser } } : null }, error: null }) });
Object.defineProperty(supabase, 'functions', { value: { invoke: async (name: string, { body }: { body: { photoIds: string[] } }) => {
  if (name === 'property-media-delete') return { data: { status: 'DELETE_PENDING' }, error: null };
  calls.push(body.photoIds);
  if (afterRead) await afterRead();
  if (failBatch && body.photoIds.includes(id(1))) return { data: null, error: new Error('Synthetic failure') };
  return { data: { items: body.photoIds.map((photoId) => ({ photoId, url: `https://private.invalid/${photoId}/${calls.length}`, expiresInSeconds: ttl })) }, error: null };
} } });

try {
  const ids = Array.from({ length: 20 }, (_, index) => id(index + 1));
  const result = await getPrivatePhotoUrls([...ids, ids[0], ids[3]]);
  assert.deepEqual(calls.map((batch) => batch.length), [7, 7, 6]);
  assert.equal(Object.keys(result).length, 20);
  await getPrivatePhotoUrls(ids);
  assert.equal(calls.length, 3, 'fresh per-photo cache avoids refetch');
  await deletePhoto(ids[0]);
  await getPrivatePhotoUrls([ids[0]]);
  assert.equal(calls.length, 4, 'mutation invalidates both batch and per-photo caches');

  await clearSessionQueryCache(); calls = []; failBatch = true;
  const partial = await getPrivatePhotoUrls(ids);
  assert.equal(calls.length, 3, 'failed batches are not automatically retried');
  assert.ok(partial[ids[0]].error);
  assert.ok(partial[ids[7]].url, 'later safe batches still resolve');

  await clearSessionQueryCache(); calls = []; failBatch = false; ttl = 1;
  await getPrivatePhotoUrls([id(1)]);
  await getPrivatePhotoUrls([id(1)]);
  assert.equal(calls.length, 2, 'short-lived links are not renewed by cached batch results');

  await clearSessionQueryCache(); calls = []; ttl = 300;
  await Promise.all([getPrivatePhotoUrls([id(1), id(2)]), getPrivatePhotoUrls([id(2), id(1)])]);
  assert.equal(calls.length, 1, 'equal batches deduplicate in flight');

  await clearSessionQueryCache(); calls = [];
  afterRead = async () => { currentUser = 'owner-b'; await clearSessionQueryCache(); };
  const switched = await getPrivatePhotoUrls(ids);
  assert.deepEqual(switched, {});
  assert.equal(calls.length, 1, 'account switch stops remaining batches');
  assert.equal(queryClient.getQueryCache().getAll().length, 0, 'late responses cannot refill cleared cache');
  afterRead = undefined;
  currentUser = '';
  const anonymous = await getPrivatePhotoUrls([id(1)]);
  assert.ok(anonymous[id(1)].error);
  assert.equal(calls.length, 1, 'anonymous caller never requests private URLs');

  Object.assign(supabase, { rpc: () => ({ abortSignal: async () => ({ data: [{ amenity_code: 'WIFI', amenity_name: 'Wi-Fi', category: 'GENERAL', icon_name: 'wifi', display_order: 10 }], error: null }) }) });
  const amenities = await listAmenities();
  assert.equal(amenities[0].amenityCode, 'WIFI');
  assert.equal(amenities[0].amenityName, 'Wi-Fi');
  console.log('PASS: 8 property API regression groups (mock transport; no hosted requests)');
} finally {
  await clearSessionQueryCache();
  supabase.auth.stopAutoRefresh();
}
