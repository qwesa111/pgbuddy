import assert from 'node:assert/strict';
import test from 'node:test';
import { build } from 'esbuild';

const mediaId = '11111111-1111-4111-8111-111111111111';
const ownClaim = '22222222-2222-4222-8222-222222222222';
const newerClaim = '33333333-3333-4333-8333-333333333333';
const cleanupClaim = '44444444-4444-4444-8444-444444444444';
const image = new Uint8Array(24);
const digest = [...new Uint8Array(await crypto.subtle.digest('SHA-256', image))]
  .map((value) => value.toString(16).padStart(2, '0')).join('');

const result = await build({
  entryPoints: ['supabase/functions/startup-event-media/index.ts'],
  bundle: true,
  write: false,
  format: 'iife',
  platform: 'node',
  plugins: [{
    name: 'startup-event-media-test-ports',
    setup(build) {
      build.onResolve({ filter: /^npm:/ }, (args) => ({ path: args.path, namespace: 'test-npm' }));
      build.onLoad({ filter: /.*/, namespace: 'test-npm' }, (args) => {
        if (args.path.includes('client-s3')) {
          return { contents: `
            export class DeleteObjectCommand { constructor(input) { this.input = input; this.kind = 'delete'; } }
            export class GetObjectCommand { constructor(input) { this.input = input; this.kind = 'get'; } }
            export class PutObjectCommand { constructor(input) { this.input = input; this.kind = 'put'; } }
          `, loader: 'js' };
        }
        if (args.path.includes('s3-request-presigner')) {
          return { contents: `
            export const getSignedUrl = async (_client, command, options) => {
              testState.signed.push({command, options});
              return 'https://signed.invalid/' + options.expiresIn;
            };
          `, loader: 'js' };
        }
        return { contents: 'export const createClient = () => testState.serviceClient;', loader: 'js' };
      });
      build.onResolve({ filter: /_shared\/(auth|http|r2)\.ts$/ }, (args) => ({ path: args.path, namespace: 'test-shared' }));
      build.onLoad({ filter: /.*/, namespace: 'test-shared' }, (args) => {
        if (args.path.endsWith('auth.ts')) {
          return { contents: `
            export const authenticate = async () => testState.context;
            export const isActiveSuperAdmin = async () => testState.admin;
          `, loader: 'js' };
        }
        if (args.path.endsWith('http.ts')) {
          return { contents: `
            export const preflight = () => null;
            export const isAllowedOrigin = () => true;
            export const jsonResponse = (_request, body, status = 200) =>
              new Response(JSON.stringify(body), {status, headers: {'Content-Type': 'application/json'}});
            export const errorResponse = (_request, status, code, message) =>
              new Response(JSON.stringify({error: {code, message}}), {status, headers: {'Content-Type': 'application/json'}});
            export const readJson = async (request) => {
              try { const body = await request.json(); return body && typeof body === 'object' && !Array.isArray(body) ? body : null; }
              catch { return null; }
            };
          `, loader: 'js' };
        }
        return { contents: `
          export const createR2Clients = (config) => {
            testState.storageConfig = config;
            return {
            client: testState.r2Client,
            config: {stagingBucket: 'event-staging', approvedBucket: 'event-approved'}
            };
          };
          export const detectImage = () => ({contentType: 'image/png', width: 1, height: 1});
          export const isMissingObjectError = (error) => error?.missing === true;
        `, loader: 'js' };
      });
    },
  }],
});

function harness(overrides = {}) {
  const state = {
    env: {
      R2_ACCOUNT_ID: 'account',
      R2_EVENTS_STAGING_BUCKET: 'event-staging',
      R2_EVENTS_APPROVED_BUCKET: 'event-approved',
      R2_ENDPOINT: 'https://account.r2.cloudflarestorage.com',
      R2_EVENTS_ACCESS_KEY_ID: 'event-key',
      R2_EVENTS_SECRET_ACCESS_KEY: 'event-secret',
      R2_ACCESS_KEY_ID: 'unrelated-property-key',
      R2_SECRET_ACCESS_KEY: 'unrelated-property-secret',
      STARTUP_EVENT_MEDIA_CLEANUP_SECRET: 'startup-cleanup-secret-with-more-than-32-characters',
      SUPABASE_URL: 'https://supabase.invalid',
      SUPABASE_SERVICE_ROLE_KEY: 'service-role-test-key',
    },
    context: null,
    admin: false,
    rpcCalls: [],
    signed: [],
    r2Ops: [],
    media: null,
    reserve: null,
    cleanupRows: [],
    finishMode: 'success',
    failApprovedDeleteOnce: false,
    deleted: new Set(),
    ...overrides,
  };
  state.serviceClient = {
    rpc: async (name, args) => {
      state.rpcCalls.push({name, args});
      const action = args.p_action;
      if (action === 'RESERVE') return {data: state.reserve, error: null};
      if (action === 'BEGIN') return {data: state.media, error: null};
      if (action === 'FINISH') {
        if (state.finishMode === 'ambiguous') {
          state.mediaState = {...state.mediaState, status: 'VERIFIED', claim_token: null, claim_expires_at: null};
          return {data: null, error: {message: 'connection ended after commit'}};
        }
        if (state.finishMode === 'stale') return {data: null, error: {message: 'lease lost'}};
        if (state.finishMode === 'lost-during-finish') {
          state.mediaState = {...state.mediaState, claim_token: newerClaim};
          return {data: null, error: {message: 'lease lost'}};
        }
        state.mediaState = {...state.mediaState, status: 'VERIFIED', claim_token: null, claim_expires_at: null};
        return {data: {status: 'VERIFIED'}, error: null};
      }
      if (action === 'CLEANUP') return {data: state.cleanupRows, error: null};
      if (action === 'CLEANED') return {data: {status: 'DELETED'}, error: null};
      if (action === 'REMOVE') return {data: {status: 'REMOVED'}, error: null};
      return {data: null, error: null};
    },
    from: () => ({
      select: () => ({
        eq: () => ({
          maybeSingle: async () => ({data: state.mediaState, error: null}),
          single: async () => ({data: state.mediaState, error: null}),
        }),
      }),
    }),
  };
  state.r2Client = {
    send: async (command) => {
      state.r2Ops.push(command);
      if (command.kind === 'get') {
        return {
          ContentLength: image.length,
          Body: {transformToWebStream: () => new ReadableStream({
            start(controller) { controller.enqueue(image); controller.close(); },
          })},
        };
      }
      if (command.kind === 'delete') {
        const key = `${command.input.Bucket}/${command.input.Key}`;
        if (state.failApprovedDeleteOnce && command.input.Bucket === 'event-approved') {
          state.failApprovedDeleteOnce = false;
          throw new Error('temporary object-store error');
        }
        if (state.deleted.has(key)) {
          const error = new Error('missing object');
          error.missing = true;
          throw error;
        }
        state.deleted.add(key);
      }
      return {};
    },
  };
  const handlerSlot = {handler: null};
  new Function('testState', 'Deno', result.outputFiles[0].text)(state, {
    env: {get: (name) => state.env[name] ?? null},
    serve: (handler) => { handlerSlot.handler = handler; },
  });
  const send = (body, headers = {}) => handlerSlot.handler(new Request('https://edge.invalid/startup-event-media', {
    method: 'POST',
    headers: {'Content-Type': 'application/json', ...headers},
    body: JSON.stringify(body),
  }));
  return {state, send};
}

function finalizationState(claimToken = ownClaim) {
  const lease = new Date(Date.now() + 120000).toISOString();
  return {
    media: {
      id: mediaId, status: 'FINALIZING', claim_token: ownClaim,
      upload_key: 'events/uploads/media', object_key: 'events/verified/media',
      bytes: image.length, sha256: digest, mime: 'image/png',
    },
    mediaState: {status: 'FINALIZING', claim_token: claimToken, claim_expires_at: lease},
  };
}

function cleanupRecord(status = 'CLEANING', token = cleanupClaim) {
  const lease = new Date(Date.now() + 600000).toISOString();
  return {
    id: mediaId, status, claim_token: token, claim_expires_at: lease,
    upload_key: 'events/uploads/media', object_key: 'events/verified/media',
  };
}

test('rejects invalid scheduler secrets and blocks unauthenticated media actions', async () => {
  const {state, send} = harness();
  const invalid = await send({action: 'cleanup'}, {'x-startup-event-media-cleanup-secret': 'wrong'});
  assert.equal(invalid.status, 403);
  const outOfScope = await send({action: 'upload'}, {'x-startup-event-media-cleanup-secret': state.env.STARTUP_EVENT_MEDIA_CLEANUP_SECRET});
  assert.equal(outOfScope.status, 403);
  assert.deepEqual(state.rpcCalls, []);

  const unauthenticated = await send({action: 'upload'});
  assert.equal(unauthenticated.status, 401);
  state.context = {user: {id: 'admin-user'}, serviceClient: state.serviceClient};
  state.admin = false;
  const unauthorized = await send({action: 'upload'});
  assert.equal(unauthorized.status, 403);
  const unauthorizedManualCleanup = await send({action: 'cleanup', confirm: 'CLEANUP_EVENT_MEDIA'});
  assert.equal(unauthorizedManualCleanup.status, 403);
  assert.deepEqual(state.rpcCalls, []);
});

test('does not sign expired reservations and caps signed PUT URLs at remaining reservation lifetime', async () => {
  const {state, send} = harness();
  state.context = {user: {id: 'admin-user'}, serviceClient: state.serviceClient};
  state.admin = true;
  state.reserve = {id: mediaId, status: 'PENDING', upload_expires_at: new Date(Date.now() - 1000).toISOString(), upload_key: 'events/uploads/media', mime: 'image/png'};
  const expired = await send({action: 'upload'});
  assert.equal(expired.status, 410);
  assert.equal(state.signed.length, 0);

  state.reserve.upload_expires_at = new Date(Date.now() + 90000).toISOString();
  const signed = await send({action: 'upload'});
  assert.equal(signed.status, 200);
  assert.ok(state.signed[0].options.expiresIn <= 90);
  assert.equal(state.storageConfig.accessKeyId, 'event-key');
  assert.equal(state.storageConfig.secretAccessKey, 'event-secret');
});

test('reconciles an ambiguous successful FINISH without deleting the verified object', async () => {
  const {state, send} = harness(finalizationState());
  state.context = {user: {id: 'admin-user'}, serviceClient: state.serviceClient};
  state.admin = true;
  state.finishMode = 'ambiguous';
  const response = await send({action: 'confirm', id: mediaId});
  assert.equal(response.status, 200);
  assert.equal(state.mediaState.status, 'VERIFIED');
  assert.equal(state.r2Ops.some((op) => op.kind === 'delete'), false);
});

test('stale finalization claims do not write or delete approved objects', async () => {
  const {state, send} = harness(finalizationState(newerClaim));
  state.context = {user: {id: 'admin-user'}, serviceClient: state.serviceClient};
  state.admin = true;
  state.finishMode = 'stale';
  const response = await send({action: 'confirm', id: mediaId});
  assert.equal(response.status, 409);
  assert.equal(state.r2Ops.some((op) => op.kind === 'put'), false);
  assert.equal(state.r2Ops.some((op) => op.kind === 'delete'), false);
});

test('does not delete approved media after a newer claim appears during FINISH', async () => {
  const {state, send} = harness(finalizationState());
  state.context = {user: {id: 'admin-user'}, serviceClient: state.serviceClient};
  state.admin = true;
  state.finishMode = 'lost-during-finish';
  const response = await send({action: 'confirm', id: mediaId});
  assert.equal(response.status, 409);
  assert.equal(state.r2Ops.some((op) => op.kind === 'put'), true);
  assert.equal(state.r2Ops.some((op) => op.kind === 'delete'), false);
});

test('cleanup retries partial R2 deletion safely and keeps verified approved objects', async () => {
  const {state, send} = harness();
  state.cleanupRows = [cleanupRecord()];
  state.mediaState = {status: 'CLEANING', claim_token: cleanupClaim, claim_expires_at: state.cleanupRows[0].claim_expires_at};
  state.failApprovedDeleteOnce = true;
  const scheduler = {'x-startup-event-media-cleanup-secret': state.env.STARTUP_EVENT_MEDIA_CLEANUP_SECRET};
  const originalError = console.error;
  console.error = () => {};
  let partial;
  try { partial = await send({action: 'cleanup'}, scheduler); }
  finally { console.error = originalError; }
  assert.equal(partial.status, 503);
  assert.equal(state.rpcCalls.some(({args}) => args.p_action === 'CLEANED'), false);

  const retryClaim = '55555555-5555-4555-8555-555555555555';
  state.cleanupRows = [cleanupRecord('CLEANING', retryClaim)];
  state.mediaState = {status: 'CLEANING', claim_token: retryClaim, claim_expires_at: state.cleanupRows[0].claim_expires_at};
  const retried = await send({action: 'cleanup'}, scheduler);
  assert.equal(retried.status, 200);
  assert.equal(state.rpcCalls.filter(({args}) => args.p_action === 'CLEANED').length, 1);

  const verified = cleanupRecord('VERIFIED', '66666666-6666-4666-8666-666666666666');
  state.cleanupRows = [verified];
  state.mediaState = {status: 'VERIFIED', claim_token: verified.claim_token, claim_expires_at: verified.claim_expires_at};
  state.r2Ops = [];
  const verifiedCleanup = await send({action: 'cleanup'}, scheduler);
  assert.equal(verifiedCleanup.status, 200);
  assert.equal(state.r2Ops.some((op) => op.kind === 'delete' && op.input.Bucket === 'event-approved'), false);
});
