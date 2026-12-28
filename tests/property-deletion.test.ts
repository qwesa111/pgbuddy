import assert from 'node:assert/strict';
import test from 'node:test';
import { validateDeletionManifest, removeDeletionMedia, deletionRpcError } from '../supabase/functions/_shared/property-deletion.ts';
import { deletionTransportError } from '../src/features/properties/propertyDeletionErrors.ts';
import { propertyQueryKeyMatches } from '../src/features/properties/propertyCache.ts';

const property = '11111111-1111-4111-8111-111111111111';
const photo = '22222222-2222-4222-8222-222222222222';
const upload = '33333333-3333-4333-8333-333333333333';
const entry = (key: string, storage = 'STAGING') => ({ photoId: photo, objectKey: `properties/${property}/${key}`, storage, bucketName: storage === 'STAGING' ? 'pgbuddy-staging' : null });
const validate = (entries: unknown) => validateDeletionManifest(entries, property, 'pgbuddy-staging', 'pgbuddy');
test('canonical, historical flat, all supported extensions and staging uploads stay scoped', () => {
  for (const ext of ['jpg','jpeg','png','webp']) {
    assert.equal(validate([entry(`final/${photo}.${ext}`), entry(`${photo}.${ext}`, 'APPROVED'), entry(`uploads/${photo}/${upload}.${ext}`)]).length, 3);
  }
  assert.deepEqual(validate([]), []);
});
test('deduplication uses actual bucket and key, preserving public and private copies', () => {
  const e = entry(`final/${photo}.jpg`);
  assert.equal(validate([e,e,{ ...e, storage: 'APPROVED', bucketName: null }]).length, 2);
});
test('reject foreign property/photo, traversal, unknown bucket, malformed and empty keys before any deletion', () => {
  const valid = entry(`final/${photo}.jpg`);
  for (const bad of [null, {}, { ...valid, photoId: upload }, { ...valid, objectKey: '' },
    { ...valid, bucketName: 'other' }, { ...valid, objectKey: valid.objectKey.replace(property, upload) },
    entry(`final/../${photo}.jpg`), entry(`uploads/${photo}/${upload}.jpg`, 'APPROVED')]) {
    assert.throws(() => validate([valid,bad]));
  }
  assert.throws(() => validateDeletionManifest([],property,'same','same'));
});
test('missing objects are idempotent; partial failure stops and retry can complete', async () => {
  const objects = validate([entry(`final/${photo}.jpg`),entry(`final/${photo}.jpg`,'APPROVED')]);
  const deleted = new Set<string>(); let fail = true;
  const remove = async (bucket: string, key: string) => {
    const id = bucket + key;
    if (deleted.has(id)) throw new Error('missing');
    if (bucket === 'pgbuddy' && fail) throw new Error('temporary');
    deleted.add(id);
  };
  await assert.rejects(removeDeletionMedia(objects,remove,(e) => (e as Error).message === 'missing'), /temporary/);
  assert.equal(deleted.size,1); fail = false;
  await removeDeletionMedia(objects,remove,(e) => (e as Error).message === 'missing');
  await removeDeletionMedia(objects,remove,(e) => (e as Error).message === 'missing');
  assert.equal(deleted.size,2);
});
test('RPC and transport failures remain distinguishable', () => {
  assert.equal(deletionRpcError('55000','Invalid media manifest').code,'delete_manifest_invalid');
  assert.equal(deletionRpcError('55000','Active upload operation').code,'property_operation_active');
  assert.equal(deletionRpcError('55000','Dependent financial records exist').code,'protected_dependencies');
  assert.equal(deletionRpcError('42501','denied').status,403);
  assert.equal(deletionRpcError('P0002','missing').status,404);
  assert.equal(deletionTransportError(0,true).code,'network_offline');
  assert.equal(deletionTransportError(0,false).code,'edge_unreachable');
  assert.equal(deletionTransportError(503,false).code,'edge_unavailable');
});
test('archive/delete invalidates public facets and affected details without unrelated details', () => {
  for (const rpc of ['get_public_property_filter_facets','admin_get_property_filter_facets','admin_list_property_revisions_v2']) {
    assert.equal(propertyQueryKeyMatches(['property','u',rpc,{}],property),true);
  }
  assert.equal(propertyQueryKeyMatches(['property','u','get_public_property_detail_v4',{p_property_id: upload}],property),false);
});
