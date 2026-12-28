import assert from 'node:assert/strict';
import test from 'node:test';
import { build } from 'esbuild';

// Execute the actual handler with mocked Auth/RPC/R2. No network or credentials.
const property = '11111111-1111-4111-8111-111111111111';
const photo = '22222222-2222-4222-8222-222222222222';
const job = '33333333-3333-4333-8333-333333333333';
const result = await build({ entryPoints: ['supabase/functions/property-admin-permanent-delete/index.ts'], bundle: true, write: false, format: 'iife', platform: 'node', plugins: [{ name: 'test-ports', setup(build) {
  build.onResolve({ filter: /_shared\/(auth|r2)\.ts$/ }, args => ({ path: args.path, namespace: 'ports' }));
  build.onLoad({ filter: /.*/, namespace: 'ports' }, args => ({ contents: args.path.endsWith('auth.ts')
    ? 'export const authenticate = async () => testState.context; export const isActiveSuperAdmin = async () => testState.admin;'
    : `export const createR2Clients = () => ({ client: {}, config: {stagingBucket:'pgbuddy-staging',approvedBucket:'pgbuddy'} });
       export const deleteObject = async (_, bucket, key) => { testState.calls.push('media'); if (testState.mediaError) throw Error('R2 temporary'); };
       export const isMissingObjectError = () => false; export const summarizeR2Error = () => ({});` }));
} }] });

test('Edge request path: auth, MFA, CORS, validation, archive, media and finalization', async () => {
  let handler;
  const state = { admin: true, calls: [], mediaError: false, rpcError: null, manifest: [], context: null };
  const rpc = async (name) => {
    state.calls.push(name);
    if (state.rpcError) return { data: null, error: state.rpcError };
    return { data: { jobId: job, propertyId: property, mediaManifest: state.manifest }, error: null };
  };
  const context = { user: {id:photo}, aal:'aal2', userClient:{rpc}, serviceClient:{rpc} };
  new Function('testState','Deno',result.outputFiles[0].text)(state,{ env:{get:() => 'http://localhost:3000'}, serve:(fn) => {handler=fn;} });
  const request = (body = {propertyId:property,reason:'Test deletion reason'}, method = 'POST', origin='http://localhost:3000') => new Request('http://local/function',{ method, headers:{origin,'Content-Type':'application/json'}, ...(method === 'POST' ? {body:JSON.stringify(body)} : {}) });
  assert.equal((await handler(request())).status,401);
  state.context = {...context,aal:'aal1'};
  assert.equal((await handler(request())).status,403);
  state.context=context; state.admin=false;
  assert.equal((await handler(request())).status,403);
  state.admin=true;
  assert.equal((await handler(request({},'OPTIONS'))).status,204);
  assert.equal((await handler(request({},'OPTIONS','https://untrusted.example'))).status,403);
  assert.equal((await handler(request({},'POST','https://untrusted.example'))).status,403);
  assert.equal((await handler(request({}))).status,400);
  assert.deepEqual(state.calls,[]);
  state.rpcError={code:'55000',message:'Protected financial records'};
  assert.equal((await handler(request())).status,409);
  assert.deepEqual(state.calls,['admin_archive_property_v1']);
  state.rpcError=null; state.calls=[];
  state.manifest=[{storage:'APPROVED',bucketName:null,photoId:photo,objectKey:`properties/${property}/final/${photo}.jpg`}];
  state.mediaError=true;
  assert.equal((await handler(request())).status,503);
  assert.equal(state.calls.includes('service_complete_property_permanent_delete_v1'),false);
  state.mediaError=false; state.calls=[];
  assert.equal((await handler(request())).status,200);
  assert.deepEqual(state.calls,['admin_archive_property_v1','admin_prepare_property_permanent_delete_v1','media','service_complete_property_permanent_delete_v1']);
  state.manifest=[{storage:'APPROVED',bucketName:null,photoId:photo,objectKey:'another-property.jpg'}]; state.calls=[];
  assert.equal((await handler(request())).status,409);
  assert.equal(state.calls.includes('media'),false);
});
