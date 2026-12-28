import assert from 'node:assert/strict';
import test from 'node:test';
import { clearSessionQueryCache, getSessionCacheGeneration, queryClient } from '../src/lib/queryClient.ts';

test('logout cancels reads and clears private entries synchronously', async () => {
  const generation = getSessionCacheGeneration();
  let aborted = false;
  queryClient.setQueryData(['property-private-media', 'owner-a', 'photo'], { url: 'private' });
  const request = queryClient.fetchQuery({ queryKey: ['property', 'owner-a', 'slow'], retry: false, queryFn: ({ signal }) => new Promise((resolve) => {
    signal.addEventListener('abort', () => { aborted = true; resolve('late response'); });
  }) }).catch(() => undefined);
  const cleared = clearSessionQueryCache();
  assert.equal(getSessionCacheGeneration(), generation + 1);
  assert.equal(queryClient.getQueryCache().getAll().length, 0);
  await cleared;
  await request;
  assert.equal(aborted, true);
  assert.equal(queryClient.getQueryCache().getAll().length, 0);
});
