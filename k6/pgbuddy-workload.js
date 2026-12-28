import http from 'k6/http';
import { check, sleep } from 'k6';
import exec from 'k6/execution';

function integer(name, fallback, min, max) {
  const raw = __ENV[name] ?? String(fallback);
  const value = Number(raw);
  if (!/^\d+$/.test(raw) || !Number.isInteger(value) || value < min || value > max) throw new Error(`Invalid ${name}`);
  return value;
}
const url = __ENV.SUPABASE_URL;
const ref = __ENV.K6_PROJECT_REF;
const key = __ENV.SUPABASE_ANON_KEY;
const propertyId = __ENV.K6_PROPERTY_ID;
if (__ENV.K6_ENVIRONMENT !== 'staging' || __ENV.K6_ACK_STAGING !== 'YES') throw new Error('Explicit staging acknowledgement required.');
if (!ref || ref === 'qqohknxtrqgaycwlaqia' || url !== `https://${ref}.supabase.co`) throw new Error('Use a separate authorized staging project; the known production project is blocked.');
if (!key || !/^[0-9a-f-]{36}$/i.test(propertyId || '')) throw new Error('Staging key and synthetic approved property ID required.');
const mode = __ENV.LOAD_MODE || 'sessions';
if (!['sessions', 'requests', 'burst', 'vus'].includes(mode)) throw new Error('LOAD_MODE: sessions, requests, burst, vus');
const maxVUs = integer('MAX_VUS', 100, 1, 10000);
const duration = integer('DURATION_SECONDS', 120, 30, 1800);
const maxRequests = integer('MAX_REQUESTS', 20000, 1, 2000000);
const ownerTokens = JSON.parse(__ENV.K6_OWNER_ACCESS_TOKENS || '[]');
if (!Array.isArray(ownerTokens) || ownerTokens.some((token) => typeof token !== 'string' || !token)) throw new Error('Owner tokens must be a JSON string array.');
const writes = __ENV.K6_ALLOW_SYNTHETIC_WRITES === 'YES';
const writePayloads = JSON.parse(__ENV.K6_WRITE_PAYLOADS || '[]');
if (writes && (!ownerTokens.length || !Array.isArray(writePayloads) || writePayloads.length !== ownerTokens.length || writePayloads.some((payload) => !payload.p_property_id || !payload.p_draft_request_id || !payload.p_data))) throw new Error('Writes require one reviewed owner_save_property_draft_v2 payload for an existing synthetic draft per token.');
if (mode === 'sessions' && maxVUs < 5000) throw new Error('500 arrivals/minute with 600-second sessions needs at least 5,000 VUs. Use requests mode or explicitly budget the session run.');
const scenario = mode === 'sessions'
  ? { executor: 'constant-arrival-rate', exec: 'session', rate: 500, timeUnit: '1m', duration: `${duration}s`, preAllocatedVUs: maxVUs, maxVUs, gracefulStop: '610s' }
  : mode === 'vus'
    ? { executor: 'constant-vus', exec: 'session', vus: maxVUs, duration: `${duration}s`, gracefulStop: '610s' }
    : mode === 'burst'
      ? { executor: 'ramping-arrival-rate', exec: 'request', startRate: 167, timeUnit: '1s', preAllocatedVUs: maxVUs, maxVUs, stages: [{ duration: `${Math.floor(duration / 3)}s`, target: 167 }, { duration: `${Math.floor(duration / 3)}s`, target: 835 }, { duration: `${duration - 2 * Math.floor(duration / 3)}s`, target: 167 }], gracefulStop: '15s' }
      : { executor: 'constant-arrival-rate', exec: 'request', rate: 167, timeUnit: '1s', duration: `${duration}s`, preAllocatedVUs: maxVUs, maxVUs, gracefulStop: '15s' };
export const options = {
  scenarios: { workload: scenario },
  discardResponseBodies: true,
  thresholds: {
    http_req_failed: [{ threshold: 'rate<0.001', abortOnFail: true, delayAbortEval: '30s' }],
    checks: ['rate>0.999'],
    ...(mode === 'vus' ? {} : { dropped_iterations: ['count==0'] }),
    'http_req_duration{kind:search}': ['p(95)<500'],
    'http_req_duration{kind:detail}': ['p(95)<800'],
  },
};
function send(index, sequence) {
  if (sequence >= maxRequests) exec.test.abort('Configured request budget reached.');
  let name = 'get_public_property_listings_v2';
  let body = { p_limit: 12, p_offset: (index % 3) * 12, p_search: null, p_city: null, p_locality: null, p_category: null, p_amenity_code: null, p_food_available: null };
  let token = key;
  let kind = 'search';
  if (index % 5 === 1) { name = 'get_public_property_detail_v2'; body = { p_property_id: propertyId }; kind = 'detail'; }
  if (index % 10 === 2) { name = 'get_public_property_filter_facets'; body = {}; kind = 'facets'; }
  if (ownerTokens.length && index % 10 === 9) {
    const ownerIndex = (__VU - 1) % ownerTokens.length;
    token = ownerTokens[ownerIndex];
    name = 'owner_list_property_summaries'; body = { p_limit: 20, p_offset: 0 }; kind = 'owner-summary';
    if (writes && sequence % 100 === 99) { name = 'owner_save_property_draft_v2'; body = writePayloads[ownerIndex]; kind = 'write'; }
  }
  const response = http.post(`${url}/rest/v1/rpc/${name}`, JSON.stringify(body), {
    headers: { apikey: key, Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' },
    tags: { rpc: name, kind }, timeout: '10s', redirects: 0,
  });
  check(response, { 'RPC succeeded': (result) => result.status >= 200 && result.status < 300 });
}
export function request() { const index = exec.scenario.iterationInTest; send(index, index); }
export function session() {
  const iteration = exec.scenario.iterationInTest;
  for (let index = 0; index < 20; index++) {
    const started = Date.now();
    send(index, iteration * 20 + index);
    sleep(Math.max(0, 30 - (Date.now() - started) / 1000));
  }
}
export default session;
