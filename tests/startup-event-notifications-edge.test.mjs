import assert from 'node:assert/strict';
import test from 'node:test';
import { build } from 'esbuild';

const result = await build({
  entryPoints: ['supabase/functions/startup-event-notifications/index.ts'],
  bundle: true,
  write: false,
  format: 'iife',
  platform: 'node',
  plugins: [{
    name: 'startup-event-notifications-test-ports',
    setup(build) {
      build.onResolve({ filter: /^npm:/ }, (args) => ({ path: args.path, namespace: 'test-npm' }));
      build.onLoad({ filter: /.*/, namespace: 'test-npm' }, () => ({
        contents: 'export const createClient = () => testState.serviceClient;',
        loader: 'js',
      }));
      build.onResolve({ filter: /_shared\/(auth|http)\.ts$/ }, (args) => ({ path: args.path, namespace: 'test-shared' }));
      build.onLoad({ filter: /.*/, namespace: 'test-shared' }, (args) => {
        if (args.path.endsWith('auth.ts')) {
          return { contents: `
            export const authenticate = async () => testState.context;
            export const isActiveSuperAdmin = async () => testState.admin;
          `, loader: 'js' };
        }
        return { contents: `
          export const preflight = () => null;
          export const isAllowedOrigin = () => true;
          export const jsonResponse = (_request, body, status = 200) =>
            new Response(JSON.stringify(body), {status, headers: {'Content-Type': 'application/json'}});
          export const errorResponse = (_request, status, code, message) =>
            new Response(JSON.stringify({error: {code, message}}), {status, headers: {'Content-Type': 'application/json'}});
        `, loader: 'js' };
      });
    },
  }],
});

function harness() {
  const state = {
    env: {
      SUPABASE_URL: 'https://supabase.invalid',
      SUPABASE_SERVICE_ROLE_KEY: 'service-role-test-key',
      STARTUP_EVENT_JOB_SECRET: 'notification-secret-for-tests',
      STARTUP_EVENT_EMAIL_ENABLED: 'false',
    },
    context: null,
    admin: false,
    rpcCalls: [],
  };
  state.serviceClient = {
    rpc: async (name) => {
      state.rpcCalls.push(name);
      return {data: [], error: null};
    },
  };
  const handlerSlot = {handler: null};
  new Function('testState', 'Deno', result.outputFiles[0].text)(state, {
    env: {get: (name) => state.env[name] ?? null},
    serve: (handler) => { handlerSlot.handler = handler; },
  });
  const send = (headers = {}) => handlerSlot.handler(new Request('https://edge.invalid/startup-event-notifications', {
    method: 'POST',
    headers,
    body: '{}',
  }));
  return {state, send};
}

test('rejects invalid scheduler secrets and does not send email when disabled', async () => {
  const {state, send} = harness();
  state.context = {user: {id: 'admin-user'}};
  state.admin = true;
  const invalid = await send({'x-event-job-secret': 'incorrect'});
  assert.equal(invalid.status, 403);
  assert.deepEqual(state.rpcCalls, []);

  const originalFetch = globalThis.fetch;
  let fetchCalls = 0;
  globalThis.fetch = async () => {
    fetchCalls++;
    throw new Error('Email must remain disabled in this test');
  };
  try {
    const scheduled = await send({'x-event-job-secret': state.env.STARTUP_EVENT_JOB_SECRET});
    assert.equal(scheduled.status, 200);
    assert.deepEqual(state.rpcCalls, ['_startup_notifications_prepare_v1']);
    assert.equal(fetchCalls, 0);
  } finally {
    globalThis.fetch = originalFetch;
  }
});
