# PG Buddy performance and capacity

## Capacity claim

One million registered users and 500 session arrivals per minute are design targets, not verified capacity. No production or staging load test has been run. The local measurements below are a single browser/build sample, not an SLA or capacity result.

## Current architecture and bottlenecks

- React + TypeScript is a modular monolith; `App.tsx` already route-lazy-loads pages. Authentication uses Supabase Auth/PostgREST. The property feature uses Supabase RPCs, existing Edge Functions, PostgreSQL and R2.
- Most tenant, owner, admin, merchant and advertisement workflows still read from `PGFinderContext` and demo data. Their current UI behavior does not represent a production database workload and cannot substantiate production scalability.
- `PGFinderProvider` eagerly imported the large mock-data store at the app root. This made the provider part of the shared entry chunk even on the sign-in route.
- Property RPCs already use limit/offset and summary/detail endpoints. `propertyApi.ts` previously used a local custom TTL/in-flight map, separate from a shared query-cache policy.
- Private photo URL reads were one Edge Function request per photo, with up to four concurrent requests. This is bounded, but remains an N+1 request/query pattern for a property detail screen.
- Existing migrations define owner/date, approval/submission, city/locality and photo indexes. There are no measured `EXPLAIN (ANALYZE, BUFFERS)` plans available. The location schema has latitude/longitude but no PostGIS geography column or GiST index.
- No production-backed merchant advertising, impression aggregation, invoices, or notification job pipeline was found in the inspected implementation. Those flows remain demo-backed.
- Current asset output includes five JPEG files between 680.83 KB and 1,090.72 KB. Public CDN cache policy and merchant media storage are not configured by this repository.

## Baseline measurements

Captured 2026-12-11 from one local production-preview load of `/#/auth` on the integrated browser:

| Metric | Baseline |
|---|---:|
| Vite build | 2,450 modules, 5.40 s |
| Shared entry JavaScript | 673.69 KB raw / 192.77 KB gzip |
| Initial auth route JavaScript transferred | 202,969 bytes |
| Initial auth route CSS transferred | 31,842 bytes |
| Navigation response start | 195 ms |
| DOMContentLoaded | 1,648 ms |
| Load event | 1,652 ms |
| First Contentful Paint | 1,844 ms |
| Largest Contentful Paint / CLS | Not captured |
| Supabase/API latency and request count | Not measured against staging |
| Database query plans / throughput | Not available |

This is a local single-run baseline. Browser cache state, CPU, network, and dev/staging service conditions affect the values; repeat with a controlled browser profile before making user-facing performance claims.

Final local production build after these cache/media changes:

| Metric | Before | After |
|---|---:|---:|
| Shared entry JavaScript | 673.69 KB raw / 192.77 KB gzip | 698.97 KB raw / 200.05 KB gzip |
| Auth route chunk | 36.28 KB raw / 8.99 KB gzip | 36.28 KB raw / 8.99 KB gzip |
| Property API chunk | 5.14 KB raw / 2.07 KB gzip | 5.60 KB raw / 2.24 KB gzip |
| Bar chart chunk | 415.81 KB raw / 118.13 KB gzip | 415.81 KB raw / 118.12 KB gzip |
| Production build | 5.40 s | 12.94 s |
| Local PostgreSQL port 54322 | Unavailable | Unavailable |

The shared entry grew by approximately 25.28 KB raw / 7.28 KB gzip after adding TanStack Query and shared cache infrastructure. This is a package-weight cost, not server throughput. The provider lazy split was not retained because the provider is statically imported by the existing dashboard layouts/pages, so dynamic import could not move it out of the shared entry chunk.

## Changes implemented

1. Added TanStack Query as the shared cache and request-deduplication primitive for the existing property RPCs and private media URL reads. Queries use stable keys scoped by authenticated user, bounded retries, a short default stale time, and explicit invalidation after property mutations.
2. The auth provider cancels and clears the query cache when the account identity changes or signs out. Auth token refresh for the same user does not discard the cache.
3. Moved `PGFinderProvider` behind route-level lazy loading and only mount it on routes that use the demo-backed data. This removes its large demo-data dependency tree from the sign-in page's eager bundle.
4. `SafeImage` now uses native lazy loading and asynchronous image decoding by default; callers can opt into eager loading for above-the-fold images.
5. The Vite config now resolves its own directory through `import.meta.url`, avoiding the Node/Vite `__dirname` configuration warning.
6. Private photo URL requests now accept up to seven IDs, batch photo and property metadata reads, verify user access once per batch, and sign private URLs with at most four concurrent R2 operations. A new weighted rate-limit RPC charges each image against the existing per-user read budget.

After-change bundle and browser measurements are recorded below after a fresh production build. They are still local-only and do not indicate server capacity.

## Priority recommendations

1. **Production data boundary:** Keep the existing modular monolith, but replace demo-context data in each released workflow with authenticated, summary-first Supabase RPCs. Do not load entire tenant/owner/admin datasets into the browser.
2. **Measure query plans before index changes:** On staging with representative synthetic data, run the read-only plans below and capture execution time, buffers, rows, and sort method. Add only indexes that improve observed plans without harming writes.
3. **Spatial discovery:** Enable PostGIS only after confirming the hosted extension schema and existing coordinates. Add a `geography(Point,4326)` value and GiST index, then use `ST_DWithin` for radius searches. Preserve city/locality filters as coarse facets. Merchant discovery needs a real merchant schema before adding its spatial index.
4. **Pagination:** Keep page sizes bounded. Convert deep-growing queues to keyset/cursor pagination using stable `(submitted_at, id)` or `(created_at, id)` ordering. Avoid exact whole-table counts on high-volume feeds where a separate count endpoint or `hasMore` is sufficient.
5. **Batch reads:** Batch property media metadata and signed URL generation; retain a strict small input limit and bounded R2 signing concurrency. Keep the existing photo integrity, role checks and private staging bucket.
6. **Background work:** Use existing Supabase capabilities (a durable outbox/queue table or Supabase Queues where available, scheduled via Supabase Cron and invoking existing Edge Functions). Do not use in-memory timers. Jobs must have a unique idempotency key, lease/claim expiry, attempt count, backoff, terminal failure state and audit trail.
7. **Advertisement analytics:** Batch impression events, aggregate hourly/daily by campaign and coarse locality, and serve dashboard aggregates rather than raw impression scans. Retain raw events only for a documented short period; never expose tenant identity, exact browsing history or precise private location to advertisers.
8. **Media delivery:** Keep sensitive documents and pending uploads private in R2. Use separate buckets/domains for approved accommodation media and merchant advertising. Use versioned public object keys, immutable CDN caching for approved media, short-lived private signed URLs, responsive thumbnails and `srcset`. Do not cache private API responses at a shared CDN.
9. **Operations and UX:** Avoid polling and broad Realtime subscriptions. Use bounded concurrency, request timeouts, one controlled retry for safe reads, and explicit recoverable errors. Writes must remain transactional/idempotent.
10. **Performance budgets:** Agree on Core Web Vitals/API SLOs from staging measurements before using them as pass/fail deployment gates. Track route-level bundle gzip, transferred bytes, API p50/p95/p99, DB plans and error rates on every release.

## Query cache policy

- Key shape: `['property', userId | 'anonymous', rpcName, rpcArgs]`; TanStack Query hashes the arguments structurally.
- Default: 15-second stale time, five-minute garbage collection, one retry for queries, no mutation retries.
- Public and private property responses are still scoped by user identity to avoid cross-session reuse.
- Private signed URL keys include the authenticated user and photo ID; cache lifetime is conservatively below the current five-minute signed URL expiry.
- Successful property writes invalidate property RPCs and private media URL entries. Logout/account changes cancel and clear all query/mutation state.
- Do not cache Supabase errors or success-shaped fallback data.

## Index review

Existing property indexes observed in migrations:

- `properties(owner_id, created_at DESC) WHERE deleted_at IS NULL`
- `properties(approval_status, submitted_at DESC) WHERE deleted_at IS NULL`
- `properties(property_category, id) WHERE deleted_at IS NULL`
- `property_locations(city, locality)` and `(verification_status, city)`
- `property_photos(property_id, sort_order)` and `(property_id, upload_status)`

Candidate indexes to evaluate, not apply blindly:

- A public-listing partial index on the actual equality filters/order columns for approved, published, non-deleted properties.
- A matching location index for verified city/locality filters, potentially on normalized values if plans show case-insensitive comparisons prevent index use.
- Keyset-pagination indexes including the stable tie-breaker `id`.
- GiST on PostGIS geography for radius discovery.
- Merchant campaign status/date/location indexes only after the merchant schema and query are implemented.

Before any index migration, compare representative query plans with and without the candidate index on staging. No index migration was generated without hosted schema access and `EXPLAIN` evidence.

Read-only query-plan template (run with representative synthetic IDs/filters in staging):

```sql
explain (analyze, buffers, verbose, format json)
select p.id, p.property_name, p.property_category, p.submitted_at
from public.properties p
where p.deleted_at is null
  and p.approval_status = 'PENDING_APPROVAL'
order by p.submitted_at desc nulls last, p.id
limit 50;
```

## Background job design

Use an outbox/queue row written in the same transaction as the business state change. Suggested fields: `id`, `job_type`, `idempotency_key UNIQUE`, `payload`, `status`, `attempts`, `available_at`, `lease_until`, `last_error_code`, `created_at`, `updated_at`, `completed_at`. A scheduled worker claims bounded batches with `FOR UPDATE SKIP LOCKED`, performs one idempotent operation, then records success or a retry with exponential backoff and jitter. Expired leases are recoverable; terminal failures are visible to admins. Keep payloads free of secrets and unnecessary tenant data.

Candidate jobs: property/merchant publication, image thumbnails, bulk invoices, notifications, analytics aggregation, expired promotions, media cleanup and large reports. Most are not yet production-backed, so no workers or cron schedules are enabled by this change.

## k6 staging workload

`k6/pgbuddy-workload.js` is read-only and refuses to run unless staging is explicitly acknowledged and the URL matches the supplied Supabase project ref. It models three public discovery RPCs per session, optionally adds an owner summary read using synthetic owner tokens, supports 500 sessions/minute, and supports progressive concurrent-VU stages up to 10,000.

Set environment variables in a staging-only shell; do not commit keys or tokens:

```powershell
$env:K6_ENVIRONMENT = 'staging'
$env:K6_ACK_STAGING = 'YES'
$env:K6_PROJECT_REF = '<staging-project-ref>'
$env:SUPABASE_URL = 'https://<staging-project-ref>.supabase.co'
$env:SUPABASE_ANON_KEY = '<staging-anon-key>'
$env:K6_PROPERTY_ID = '<synthetic-approved-property-id>'
$env:MAX_VUS = '100'
$env:LOAD_MODE = 'sessions'
k6 run k6/pgbuddy-workload.js
```

Then test concurrency progressively, only after staging capacity and budget approval:

```powershell
$env:LOAD_MODE = 'vus'
$env:MAX_VUS = '100'
k6 run k6/pgbuddy-workload.js
```

Increase `MAX_VUS` in separate runs through 500, 1,000, 2,500, 5,000 and 10,000. Capture k6 summary/output, Supabase database CPU/connections, Edge Function metrics, query plans, errors and latency. Stop on elevated error rate, saturation or budget limits. The script's default 2-second p95 threshold is a provisional guard, not an agreed SLO.

No k6 run was executed because no authorized staging target, synthetic account set, or load-test budget was supplied. Do not point it at production.

## Remaining risks and required staging work

- Hosted schema inspection was previously denied (HTTP 403); local PostgreSQL was unavailable. PostGIS extension location, existing row counts, table grants/RLS and SQL query plans remain unverified.
- No actual 500 sessions/minute or concurrent-VU test has run. The one-million-user goal and any concurrent-user claim remain unproven.
- LCP/CLS, API p50/p95/p99, database throughput/plans, CDN cache-hit ratio, thumbnail transfer size and mobile Core Web Vitals still need staging/device measurement.
- Owner/tenant/admin business modules, merchant advertising and analytics are still demo-backed; their production data/API/index/job design remains future work.
- Public-bucket/CDN policy, merchant media bucket, retention policy and background worker schedules require explicit staging configuration and security review.
- Do not deploy hosted changes automatically. Validate migration changes against a staging clone and run the progressive k6 plan within an authorized budget first.
