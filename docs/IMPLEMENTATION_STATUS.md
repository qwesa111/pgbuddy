# Property implementation status

## Unified bed availability and reservations — source-only

`supabase/migrations/20270131000000_unified_bed_availability_and_reservations.sql` adds the shared bed-availability contract, owner inventory/reservation RPCs, public aggregate availability, and reservation lifecycle safeguards. The Owner QR approval UI checks inventory against joining terms and creates a reservation for future joining dates; it does not start occupancy or billing. Manual onboarding remains unchanged. Public availability remains aggregate-only, while occupant details are owner-only.

Reservations on one bed may have multiple open date ranges when they do not overlap. A new reservation may start behind an active daily stay only on or after its planned checkout; that date does not release the bed, and activation still requires actual checkout. Database date-range guards protect concurrent reservations, assignments and transfer destinations. An active stay extension or stay-type change that overlaps a reservation is blocked with instructions to use Transfer Tenant or explicitly cancel the conflicting reservation; no automatic transfer or cancellation occurs. A joining request with an open reservation must be explicitly cancelled after the reservation is cancelled. Sharing, owner inventory and public availability use the same date-range rules. Monthly stays still have no scheduled checkout. No Edge Function code changed.

This is a source-only migration and frontend update. No hosted SQL, migration-history reconciliation, deployment, or staging validation was performed. Reconcile the hosted migration ledger and obtain explicit staging approval before applying; publish the matching frontend only after the new RPCs are available and staging checks pass.

## Phase 4 targeted corrections — M27/M28 source complete

The three requested corrections are consolidated directly into M27 (`20261224000000_tenant_onboarding_and_allocation.sql`) and M28 (`20261225000000_tenant_private_media.sql`). No M29 migration exists. The user-confirmed hosted baseline is M1–M26 manually applied, 32 public tables, 32 RLS-enabled tables, 7 Edge Functions and 2 R2 buckets. Migration ledger reconciliation remains pending.

### Corrections confirmed in source

1. **M27 onboarding source authorization** — `tenant_onboarding_inventory_v1` and `tenant_onboarding_quote_v1` now determine `source` and call `_tenant_property` with `p_owner=(source='MANUAL')`. MANUAL owners retain authorization for approved properties without publication; QR remains approved, published and eligible. Existing account, deletion-job and approval checks remain unchanged.

2. **M27 QR allocation revalidation** — `tenant_onboarding_allocate_v1` retains mandatory owner authorization and existing property/request/identity/room/bed locking. QR requests additionally revalidate public property eligibility before active-stay creation or bed allocation. The already-approved idempotent response remains unchanged.

3. **M28 cleanup starvation** — `service_tenant_media_cleanup_v1` outer onboarding selection now requires at least one genuinely eligible media row. The outer `EXISTS` matches the inner selection’s media status, upload/finalization expiration, retention and stay-preservation conditions. Expired drafts without eligible media no longer consume the batch limit. REMOVED/FAILED replacement media remains deletable with a stay, VERIFIED media remains protected for retained stays, and DELETING operations remain retryable.

Existing protections preserved: atomic allocation, one-active-stay, inventory/pricing, consent, media verification, account eligibility, RLS, service-role permissions, private media access, exact object keys and bounded cleanup. No public-bucket or prefix-wide deletion is introduced.

### Tenant media R2 credential fix (Edge Function source)

**Root cause confirmed:** `R2_TENANT_ACCESS_KEY_ID` (and potentially other env vars) contained trailing newline characters from secret storage, producing `%0A%0A` in the `X-Amz-Credential` query parameter of presigned PUT URLs, causing HTTP 400 from Cloudflare R2 and a CORS error in the browser.

**Fix applied in `supabase/functions/_shared/tenant-media.ts`:**

- All env vars read in `privateR2()` now use `.trim()`: `R2_TENANT_BUCKET_NAME`, `R2_TENANT_ACCESS_KEY_ID`, `R2_TENANT_SECRET_ACCESS_KEY`, `R2_ENDPOINT`, `R2_REGION`.
- `TENANT_DRAFT_RETENTION_DAYS` and `TENANT_REJECTED_RETENTION_DAYS` are trimmed before `Number()` conversion.
- The property credential fallback (`|| Deno.env.get('R2_ACCESS_KEY_ID')` / `|| Deno.env.get('R2_SECRET_ACCESS_KEY')`) is removed. Only dedicated `R2_TENANT_ACCESS_KEY_ID` and `R2_TENANT_SECRET_ACCESS_KEY` are accepted.
- Credentials are validated for internal whitespace/control characters via `noInternalWs()` before the S3 client is constructed. Malformed credentials fail with a safe configuration error, not a signed URL.
- Bucket isolation check trims `R2_BUCKET_NAME` and `R2_APPROVED_BUCKET_NAME` before comparison.
- No credentials are logged or returned in error responses.

**CORS:** Existing `preflight`/`isAllowedOrigin`/`corsHeaders` in `_shared/http.ts` are unchanged and correct. OPTIONS is handled before auth and business logic. Origin allowlist is driven by `PROPERTY_APP_ORIGINS`. No wildcard policy introduced.

**Edge Functions requiring redeployment:** All four tenant media functions share `_shared/tenant-media.ts` and must be redeployed together:

```powershell
supabase functions deploy tenant-media-upload-url --project-ref qqohknxtrqgaycwlaqia
supabase functions deploy tenant-media-confirm --project-ref qqohknxtrqgaycwlaqia
supabase functions deploy tenant-media-read-url --project-ref qqohknxtrqgaycwlaqia
supabase functions deploy tenant-media-cleanup --project-ref qqohknxtrqgaycwlaqia
```

**External configuration required:** Re-set `R2_TENANT_ACCESS_KEY_ID` and `R2_TENANT_SECRET_ACCESS_KEY` in Supabase secrets without trailing newlines. Verify all other tenant secrets are clean. Cloudflare bucket-level CORS must allow PUT/GET/HEAD/DELETE from the frontend origin — this is externally configured and unchanged by this fix.

See [AI_DEVELOPMENT_HANDOFF.md](./AI_DEVELOPMENT_HANDOFF.md) for the manual migration sequence, required secrets, and deployment commands.

---

## Phase 3 — M24–M26 source complete

M24, M25 and M26 are all present in the working tree. Hosted application status is unknown; migration history is unreconciled. No SQL was executed.

### All task-scope items confirmed complete in source

1. **Obsolete 4-param overload** — M26 drops `owner_save_property_module_v1(uuid,text,uuid,jsonb)`. Only the 5-param signature remains public.
2. **Mandatory revision timestamp** — M24 and M26 reject null `p_expected_revision_updated_at`. `propertyApi.ts` passes it on every module save and refreshes it from the module read after each save.
3. **Explicit null/false/empty preservation** — M24 snapshot compat uses `? key` existence checks throughout; no `NULLIF` fallbacks that would erase explicit false or null.
4. **Numeric floor ordering** — M25 `display_order integer` column; `list_property_inventory_v1` orders floors by `display_order::numeric, name, id`.
5. **FOOD validation and M22 compatibility** — M26 `owner_save_property_food_module_v1` has a clean validation path. The public wrapper routes FOOD to it. M26 wraps `owner_save_property_draft_v5` with a narrow unavailable-food adapter before the M19/M22 normalizer. `propertyApi.ts` calls `owner_save_property_food_module_v1` for FOOD saves.
6. **Inventory protections** — M26 `_guard_property_inventory` blocks: inactive/archived floors retaining active rooms or beds; inactive/archived rooms retaining active beds; sharing capacity below existing room capacity; room capacity above sharing capacity. `_inventory_authorize` locks the property row and checks owner, approval, deletion jobs and account status.
7. **Module UI wiring** — Manage Beds via `OwnerManageBedsPage` + `PropertyInventoryPanel`. Food/Rules/Facilities/Settings via `OwnerPropertyEditPage` + `OwnerPropertyModulePage`. `inventoryApi.ts` calls `get_public_property_inventory_v2`. `PublicInventorySummary` renders daily rent ranges. RESERVED not selectable; `NOT VALID` constraint rejects new RESERVED values.

### Additional defects corrected in M26 (targeted corrections)

- **Bed label duplicates** — `owner_create_inventory_beds_v1` advances the sequence suffix until a label is free among non-archived beds in the room (case-insensitive, trimmed). `owner_save_inventory_bed_v1` enforces the same uniqueness on manual edits (`23505` on conflict). Bed UUIDs and codes remain immutable.
- **Room archival lifecycle** — `_guard_property_inventory` requires all beds archived before a room can be archived. Inactive rooms block available/occupied beds but allow INACTIVE/MAINTENANCE. `owner_archive_inventory_v1` pre-checks child cleanup order with clear messages: floors require all rooms archived, rooms require all beds archived, sharing types require no non-archived rooms.
- **Floor archival lifecycle** — `_guard_property_inventory` requires all rooms archived before a floor can be archived. Deactivating a floor still only blocks active rooms.
- **Bed reactivation under inactive parent** — `_guard_property_inventory` blocks clearing `archived_at` or setting a non-INACTIVE status on a bed whose room or floor is inactive or archived.
- **`nearbyFacilities` alias precedence** — `get_public_property_detail_v4` now checks `nearby_facilities` (snake_case) before `nearbyFacilities` (camelCase legacy alias). Explicit empty arrays remain empty.

See [AI_DEVELOPMENT_HANDOFF.md](./AI_DEVELOPMENT_HANDOFF.md) for the manual migration sequence and remaining limitations.

## Phase 3A — permanent property QR identity (M20 prepared)

- Implemented, not hosted: `supabase/migrations/20261217000000_property_qr_code_generation.sql`. It adds QR status/token/object metadata to `properties`; it creates no table and changes no M1–M19 migration.
- M20 introduces seven RPCs for reservation, completion/failure, bounded owner/admin status, authorized metadata, public token resolution, and permanent-delete QR key retrieval; two triggers protect QR metadata and prevent archive/deletion races during an active QR claim.
- QR tokens are exactly 32 lowercase hex characters derived from 16 cryptographically random bytes. Retries reuse the reserved token and deterministic object key. PNGs are 1024×1024, error correction Q, four-module quiet zone, black on white, and stored immutably in the approved `pgbuddy` bucket at `properties/{property_uuid}/qr/{token}.png`.
- M20 persists the canonical HTTPS onboarding URL at reservation. Admin and owner copy/share actions use this same stored absolute URL; a later `APP_BASE_URL` change cannot alter an existing QR. QR identities have no expiration, rotation, renewal, or subscription validity. Claim expiry is internal recovery only.
- First publication automatically attempts QR generation after the property publication is committed. A QR error is logged and does not roll back approval. Active AAL2 Super Admins can generate/retry eligible already-published properties; retry reuses the same token/key.
- Owner/admin paginated lists add status through one batch request (maximum 50 IDs); image/link details are lazy-loaded in the QR dialog. Owners may view, download, print, copy, and share, but cannot create or retry QR generation.
- Public `/join-pg/:token` resolves only a ready, verified, approved, published, non-archived property and displays a “coming soon” landing page. It does not implement tenant onboarding or joining requests. Existing `/join/:propertyId` behavior is unchanged.
- Permanent deletion uses a separate exact token/key RPC and validates ownership/path before deleting only that QR object from the approved bucket. M19's photo manifest and SQL are unchanged; missing objects are retry-safe. An upload-authorization RPC validates active claims and deletion jobs; R2 PUTs are bounded to 30 seconds and archive/deletion waits through the claim recovery window.
- Configure canonical HTTPS `APP_BASE_URL` for Edge Functions. Required affected Edge deployments: `property-admin-review`, new `property-qr-generate`, and `property-admin-permanent-delete`.
- User-reported hosted state: M1–M19 applied; M19 deletion manually verified. M20 remains unapplied. Prior documented count 27 tables/115 functions suggests 27 tables and 125 functions after M20, but this is expected arithmetic, not hosted-verified.
- No hosted SQL, deployment, secret change, R2 operation, tests, lint, build, browser tests, or Docker validation was performed. Manual staging validation remains required for Deno imports/PNG output, R2, SQL/permissions/locks, QR links, print/download/share and deletion retries.

## Current correction: M19 property deletion and admin dialogs

User-reported hosted state: M1–M18 applied, 27 public tables (all with RLS), 115 public functions. This supersedes older snapshots below and was not independently checked. M1–M18 were not edited or rerun. No hosted SQL, deployment, production data changes or R2 deletion occurred.

### Findings and evidence limits

- The reported 409 message comes from M18's SQL manifest validator. It requires JSON photo IDs, handles only selected camelCase/snake_case fields, and accepts only final/upload jpg/png/webp paths. The exact offending hosted row was not supplied, so the exact cause for that property remains unverified. Do not present compatibility cases as observed hosted data.
- Current upload code generates `properties/{propertyId}/final/{photoId}.{jpg|png|webp}` and `properties/{propertyId}/uploads/{photoId}/{uploadUuid}.{extension}`. Publication copies final keys into the configured approved bucket. M19 resolves absent historical JSON IDs only through unique exact stored photo/revision keys, validates explicit IDs against property ownership, includes historical publication/revision media, and rejects malformed entries. Flat property/photo paths and jpeg are supported only with exact authoritative stored relationships; they are not claimed as observed legacy formats. Edge validation uses the same key envelope and configured buckets only, deduplicated by actual bucket/key.
- Approved deletion had a confirmed workflow gap: M18 requires archive before prepare but supplies no admin archive operation. This would produce a structured 409, not establish the separate browser “Failed to send” cause. That transport failure still requires OPTIONS/POST responses, deployed version/startup logs, exact allowed origin, gateway JWT and environment evidence. Authentication, MFA, RLS and gateway JWT checks remain enabled.
- Two further confirmed finalizer defects were corrected: M18 deletes revisions before photos referencing them, and deletes append-only history without an authorized exception. M19 corrects the dependency order and allows history removal only inside the service-role finalizer transaction for its persistent job.

### Behavior and protection

The deletion Edge Function checks authenticated active AAL2 Super Admin access and request/configuration, commits `admin_archive_property_v1`, prepares the durable deletion job, validates the entire manifest, removes exact owned keys, then calls the service-only finalizer. There is no prefix or bucket-wide deletion. Missing objects are idempotent. Later failure leaves the property archived and its manifest/job retryable. Completed requests return success without another purge. The finalizer rechecks admin access/dependencies. Unknown dependencies on the child graph, cross-property references and protected tenant/financial records fail closed. Active signed uploads, cleanup, finalization and publication block purge; child updates lock the parent against archive/prepare races. No database deletion occurs after a media failure.

Owner Delete remains the existing archive-only confirmation/RPC, retaining database records, verified photos, revisions and history. Existing owner/public readers hide archived properties; the paginated admin list still includes one row per property, all statuses. Registration, authentication and food null/false behavior were not changed.

Frontend deletion refreshes an expired session once, passes the access token, preserves structured errors and distinguishes offline, unreachable and unavailable-service failures. It never automatically retries permanent deletion. Targeted property lists, public facets and affected details are invalidated. A failed archive-first request refetches actual list state without optimistically removing the property.

### Admin dialogs

Property details/location/verification, revision comparison, photo preview, review/history sections and approval, under-review, rejection, correction, suspension, archive and deletion actions have consistent layouts. Existing ModalSheet lacked focus trapping; a property-scoped native dialog supplies modal/inert behavior plus explicit Tab wrapping, Escape and focus restoration without changing unrelated pages or adding dependencies. Headers/footers stay visible; long bodies scroll; mobile buttons stack; text wraps; dark mode and 44px controls are supported.

Deletion requires a 10–2000-character reason and exact unprefilled property code, prevents duplicate submissions/closing while busy, and retains inputs on failure. Loading is indeterminate, since no backend progress stream exists. All statuses expose deletion with server-authorized archive-first handling. Details remain lazy; draft-only rows explicitly show the available summary when no submitted revision exists. Comparison shows changed before/after values; photos have keyboard-operable previews.

### Migration and deployment (prepared only)

Single M19: `supabase/migrations/20261216000000_fix_property_permanent_delete_media_manifest.sql`.

Added functions: `_property_delete_media_manifest(uuid)`, `admin_archive_property_v1(uuid,text)`, `_guard_property_permanent_delete()`. Replaced: `admin_prepare_property_permanent_delete_v1`, `service_complete_property_permanent_delete_v1`, `_property_permanent_delete_blocker`, `_guard_property_dependency_insert`, `_guard_property_dependency_update`, `prevent_property_history_mutation`. One BEFORE DELETE guard trigger added on properties. No tables, columns or RLS policies changed. `owner_archive_property` and `admin_list_property_revisions_v2` remain unchanged.

Targeted read-only diagnostic: `supabase/manual/diagnose_property_delete_manifest.sql`. Replace its zero UUID with the failed property's ID and run manually. Return those rows to identify the actual hosted 409 cause; do not repair data speculatively.

After migration-history reconciliation and explicit staging approval, apply only M19, deploy the deletion function, then the frontend. Commands from the project root, provided but not executed:

```powershell
Get-Content -Raw .\supabase\migrations\20261216000000_fix_property_permanent_delete_media_manifest.sql | Set-Clipboard
supabase functions deploy property-admin-permanent-delete --project-ref qqohknxtrqgaycwlaqia
```

Confirm `PROPERTY_APP_ORIGINS` contains the exact frontend origin, the existing Supabase auth/service environment is present, and private `pgbuddy-staging` and approved `pgbuddy` are distinct. Only the deletion Edge Function needs redeployment for this correction. Its explicit `verify_jwt=true` retains gateway checks. No secrets were inspected/changed.

### Validation and remaining checks

- Focused tsx tests: 14 passed. Actual Edge handler bundled with mocked Auth/RPC/R2 covered unauthorized/expired/MFA paths, CORS preflight/disallowed origin, body validation, protected-dependency response, invalid/foreign object keys, partial cleanup, retry and success ordering. Unit tests cover deduplication, missing objects, cache matching and existing revision/publication behavior. First sandboxed invocation failed on Windows user-account lookup; authorized local retry passed.
- `npm run lint`: passed once. `npm run build`: passed once, with existing 532.17 kB main-chunk advisory. These ran before the small Tab-wrapping adjustment and browser-fixture additions; the final dialog source was then exercised by the browser suite. They were not repeatedly rerun.
- Offline browser tests passed 320, 375, 390, 430, 768, 1024 and 1440px in light/dark themes (14 combinations), plus all action dialogs. Checked viewport/footer containment, long content, comparison/photo previews, exact confirmation, inline failure/input retention, Tab containment and Escape. An initial Tab escape was fixed and the focused browser suite passed. Results: `docs/property-dialog-validation.json`; inspected screenshot: `docs/property-delete-dialog-mobile.png`. External requests were blocked; fixtures used no hosted credentials.
- `git diff --check` reports pre-existing whitespace in unrelated worktree files. No unrelated cleanup performed; touched-file whitespace was checked separately.
- PostgreSQL/psql and Deno were unavailable. M19 is source-reviewed, NOT executed or SQL-linted. Mocked Edge tests do not prove deployed gateway, Deno imports/startup, live CORS/Auth or real R2 behavior. No Docker setup or load tests.
- Staging acceptance still required: owner draft/approved archive retention/public hiding; owner/anon/AAL1 denial; admin all-status deletion with zero/current/historical photos; protected financial/tenant/cross-property records; active operations; invalid manifest with no purge; partial cleanup/finalizer/lost-response retries; archived edit/republish denial; actual SQL FK/trigger behavior and bucket configuration. Cross-browser visibility continues to depend on existing cache refresh behavior; no realtime infrastructure was added.

### Changed files

- `src/features/properties/`: AdminPropertiesPage.tsx, PropertyDialog.tsx, PropertyActionDialog.tsx, propertyApi.ts, propertyCache.ts, propertyDeletionErrors.ts.
- M19 above; `supabase/manual/diagnose_property_delete_manifest.sql`; `supabase/config.toml`.
- `supabase/functions/property-admin-permanent-delete/index.ts`; `_shared/property-deletion.ts`; `_shared/http.ts`.
- `tests/property-deletion.test.ts`, `tests/property-deletion-edge.test.mjs`, `tests/fixtures/property-dialogs.html`, `property-dialogs.tsx`, `property-dialog-api.ts`; `scripts/test-property-dialogs.mjs`.
- Both development documents; `docs/property-dialog-validation.json`; `docs/property-delete-dialog-mobile.png`.

## Earlier notes (superseded wherever they conflict with M19 above)


## Current task update

- The user confirmed that only M1–M17 have been executed in hosted Supabase; none of the three archive/admin-delete candidates had been executed. They authorized consolidation into `20261215000000_property_archive_and_admin_delete.sql`. No hosted SQL or deployment was performed.
- M18 consolidates the owner archive contract, the bounded Super Admin list contract (including archived and draft-only properties), and staged permanent deletion. Permanent deletion requires an active AAL2 Super Admin, a reason, an archived property, a fail-closed dependency check, and R2 cleanup before service-role database cleanup. The deletion job persists as an audit record and retries are idempotent.
- Duplicate candidates were backed up under `supabase/manual/property-archive-migration-backups/` and removed from `supabase/migrations/`; the requested M18 filename is the only archive/delete migration left there.
- Owner Delete now confirms and archives, retaining database rows, photos, revisions, and history. The M15 SQL signature matches the ten frontend arguments; an empty request type was rejected by the SQL validation (`22023`), so the frontend now sends `null` for the blank filter. Automatic retries are disabled. The shared browser was signed out, so no authenticated runtime error payload was captured.
- The first `npm run lint` and `npm run build` attempts both found duplicate trailing JSX closers in `src/features/properties/AdminPropertiesPage.tsx`. Those closers were removed. The commands were not rerun, per the request to run each once, so validation of the final worktree remains unconfirmed.
- Required deployment command (not run from the repository root): `supabase functions deploy property-admin-permanent-delete --project-ref qqohknxtrqgaycwlaqia`. Apply the M18 SQL manually before deploying the function.

- User-reported hosted state: M16 and M17 were successfully executed and the updated database contains 26 tables. The previously supplied inspection recorded 26 tables with RLS enabled, 100 functions, M5–M15 manually executed, and all five property Edge Functions deployed. These hosted facts were not independently rechecked in this task.
- Hosted migration history remains unreconciled. Do not infer M5–M15 are absent, rerun M16/M17, run hosted SQL, or deploy without explicit staging approval and fresh reconciliation.
- Add PG has three visible local-first steps (basic details, location, photos). Form fields are owner-scoped in localStorage; queued `File` objects remain React state and must be reselected after reload. Draft creation and uploads start only at final Submit; server drafts and media recovery remain for failed submissions.
- Approved properties have separate PROPERTY_SETTINGS, FOOD, RULES, and FACILITIES reads/saves. Saves merge into a locked draft revision, reject stale revision pointers and pending review, and are submitted for approval separately.
- Food uses `food = null` for unconfigured and an object with `foodAvailable = false` for an explicit unavailable setting. Public detail/list reads now derive food from the approved snapshot.
- Public snapshot conversion also honors `settings_configured = false`, so legacy placeholder columns from the compatibility validator cannot leak into public food responses.
- Owner summaries use bounded server pages (20 from the UI; SQL maximum 50), and approved module details are fetched by module.
- M16 (`20261213000000_fix_draft_v5_boolean_normalization.sql`) and M17 (`20261214000000_property_module_contracts_and_owner_pagination.sql`) are reported applied by the user. Do not rerun either migration.
- No hosted SQL, Edge Function, R2, browser-owner, load, or staging validation was performed in this continuation. Manual application testing remains with the user.

## Completed

The entries below describe implementation present in source; they are not claims of hosted execution or staging validation.

- Suitable For is absent from the property registration payload and UI.
- Nearby facilities use stable master codes and exact radio-button distance ranges.
- Amenity master categories cover common, room, bathroom, laundry, safety, parking and kitchen.
- Conditional amenity settings are persisted through `owner_save_property_draft_v4`.
- Food configuration, meal timing mode, property/facility timings and custom rule objects are persisted through `owner_save_property_draft_v5`.
- Draft revision storage and owner revision submit RPCs are present.
- Owner submission now displays actual stage progress.
- Admin verification list/detail now uses revision RPC contracts.
- Revision comparison changed paths are returned by the database.
- Public listing/detail frontend now uses revision-aware RPC names.
- Tenant details show nearby facilities, amenity settings, service timings and day switching.
- Owner editing blocks a second conflicting pending update.
- Revision publication claim/complete/failure RPCs are implemented source-level.
- Exact revision photo manifests and unchanged-photo reuse are implemented.
- Admin approval invokes the revision publication Edge Function.
- Changed photos are copied and verified; text-only approval performs zero R2 copies.
- Targeted property-query invalidation is implemented.
- Approved revision backfill is included in the incremental migration.
- Deployment correction migration normalizes camelCase submitted snapshots and preserves active approved photographs during replacement.
- Initial registration no longer displays or submits food, rules, or facilities.
- Module-save RPCs validate section payloads, merge into approved revision drafts under row locks, and require the expected revision pointer.
- Legacy direct draft/revision writes and obsolete direct approval RPC grants are revoked in M17; current owner and admin routes use the versioned contracts.
- M16 revokes client RPC access to security-definer food/rules payload helpers; M17 revokes old public listing/detail v1–v3 and keeps v4 as the public reader contract.
- The public listing/detail RPCs overlay food from the approved revision snapshot so configured-false remains distinct from unconfigured.

## Older hosted inspection snapshot (superseded; do not use)

> The detailed 16-table/45-function inventory and its M5–M15 “unapplied” claims below are an earlier snapshot. They are superseded by the later supplied inspection above. Migration history is still unreconciled, so neither snapshot authorizes migration execution.

The inventory below was recorded during an earlier inspection. It is not current deployment evidence. Current hosted migration state, schema, functions, data counts, and Edge Function versions were not checked during this task.

### Recorded as applied in the previous inspection

- 20261211000000_phase1_authentication — FULLY APPLIED
- 20261211160000_phase2_property_registration — FULLY APPLIED (guard block prevents re-run; applied manually)
- 20261211170000_owner_property_draft_autosave — FULLY APPLIED
- 20261211180000_property_photo_capacity_and_idempotency — FULLY APPLIED

### Recorded as not applied in the previous inspection (superseded)

- 20261211190000_property_food_menus_and_rules — UNAPPLIED (starting migration confirmed)
- 20261211200000_property_media_weighted_read_rate_limit — UNAPPLIED
- 20261211210000_property_foundation_corrections — UNAPPLIED
- 20261212103000_property_basic_nearby_facilities — UNAPPLIED
- 20261212120000_property_amenity_settings — UNAPPLIED
- 20261212130000_property_food_timing_rules — UNAPPLIED
- 20261212140000_property_revision_workflow — UNAPPLIED
- 20261212150000_property_revision_admin_public_rpcs — UNAPPLIED
- 20261212160000_property_revision_publication — UNAPPLIED
- 20261212161000_property_revision_media_rpc — UNAPPLIED
- 20261212162000_property_revision_deployment_corrections — UNAPPLIED
- 20261213000000_fix_draft_v5_boolean_normalization — status from this older inspection is superseded by the user's later execution confirmation

### Historical key evidence (not rechecked)

- property_food_menus and property_rules tables are absent from hosted 16-table list — confirms M5 unapplied.
- owner_save_property_draft_v2, owner_list_properties_v2, submit_property_for_approval_v2 RPCs absent from hosted — confirms M5 unapplied.
- consume_property_media_rate_limit_v2 absent from hosted — confirms M6 unapplied.
- property_revisions, property_revision_photos, property_revision_publications tables absent — confirms M11–M13 unapplied.
- supabase_migrations schema does not exist — migration history repair required before CLI tracking.

## Active blockers

- Migration state and `supabase_migrations` history require fresh staging reconciliation before any deployment plan.
- Docker is installed, but `supabase start` could not pull PostgREST image `v17.1` from configured registries; local PostgreSQL and SQL lint did not run.
- No approved staging environment was used for incremental migration, RLS, auth, RPC, R2 publication, or browser-owner smoke tests.
- The revised M16/M17 SQL therefore remains statically reviewed, not execution-validated.

## Deferred / incomplete

- Fresh and incremental local SQL execution and SQL lint for M16/M17.
- End-to-end registration, recovery, authorization, revision-conflict, configured-false/unconfigured and publication tests against local/staging Supabase.
- Live R2 publication, uncertain commit recovery and cleanup.
- Cross-browser publication events and stale public cache behavior.
- Reconciliation of hosted migration history before any staging deployment.
- Source/data dependency counts and explicit mappings before considering destructive cleanup.

## Validation

- `npm run lint` (TypeScript): passed in this continuation.
- `npm run build`: passed in this continuation; Vite reports the existing 531.99 kB main-chunk advisory.
- Focused property tests: 17 passed across seven selected test files in the prior work; not rerun in this continuation.
- `git diff --check`: reports trailing whitespace in pre-existing worktree edits to `src/data/demoData.ts` and `src/data/onboardingDemoData.ts`; neither file was changed in this continuation.
- `supabase start`: attempted; failed because PostgREST `v17.1` was not found in configured registries.
- `supabase db lint --local --schema public`: attempted; failed to connect because local Postgres was not running.
- Hosted schema inspection, SQL execution, RLS/auth, R2, load and browser-owner validation: not performed.

## Deployment readiness status

- Source changes: implemented at code level; this continuation checks TypeScript and production build only.
- Cleanup assessment: source-level only; live counts and mappings are unverified.
- SQL execution validation: NOT VALIDATED — local image pull failed.
- Edge Function compatibility: deployment status is user-reported; RPC compatibility was not tested against hosted services.
- M16/M17 hosted execution: user-reported; not independently verified. Do not rerun.
- Destructive cleanup: deferred until manual application testing, migration reconciliation, staging data/dependency checks, explicit mappings, and approval.
- No additional hosted migration or deployment is part of this task.

## Phase 5 rent management source status

Implemented source-level:

- Live authenticated owner route for rent collection, billing settings, invoice catch-up, payment recording, optional private proof upload, payment history and reversal.
- Typed Supabase RPC and Edge Function API module.
- Default billing agreement initialization during successful manual owner onboarding.
- M29/M30/M31 migrations with seven new tables, owner-authorized RPCs, RLS, idempotency, allocation locking, receipts and private media guards.
- Four payment-media Edge Functions using dedicated `R2_PAYMENT_*` credentials and bucket isolation.

Not performed:

- Hosted SQL, migration application, migration-history reconciliation, R2 creation/configuration, secret updates, Edge deployment, tests, lint, build or browser automation.
- SQL execution/lint and live RLS/auth validation.
- R2 CORS/PUT/HEAD/GET verification.
- Scheduler activation.
- Existing-stay agreement backfill or historical invoice initialization.

Expected table count from the user-reported 37-table baseline is 44, but this is arithmetic only. The hosted count was not inspected.

## Phase 5 targeted correction status

M29/M30/M31 source corrections are complete:

- Billing settings response fields match the frontend snake_case contract.
- Fixed-date initial proration, joining-date 31st anchors and contractual invoice classification are corrected.
- Agreement effective date controls invoice commencement.
- Owner and service-role invoice generation paths are explicit and bounded.
- Rent collection uses due-date reporting, room/bed labels, prior arrears and separate payment/deadline statuses.
- Payment preview/record enforce partial-payment settings, valid stay-scoped selections and normalized idempotency.
- Payment history filtering/counts, receipt payloads and reversal reason validation are corrected.
- Payment proof reservation/finalization/attachment/cleanup contracts are corrected and use the dedicated bucket.
- Manual and QR approval initialize billing after allocation with recoverable setup warnings.

No runtime validation was performed. SQL execution/lint, RPC signature compatibility, RLS, R2 CORS, Edge startup and live authorization remain manual staging requirements.

## Phase 5 final targeted SQL correction status

The final ten requested SQL corrections are source-complete in M29/M30/M31:

- Cursor continuation and requiring-generation filtering.
- Shared joining-date first-period calculation and checkout validation.
- Future-date blocking and null-safe service authorization.
- Aggregate rent cards with all applicable unpaid invoice IDs.
- Complete, untruncated receipt sequence values.
- Explicit MIME-independent request key identity.
- Serialized pending-upload limits.
- Locked media attachment authorization.
- Persistent staging deletion and safe cleanup leases.
- Bounded service-only cleanup discovery.

Automatic payment-media cleanup execution is not enabled. The discovery RPC is
service-only and bounded; cleanup execution remains owner-authorized. Unattended
service cleanup is deferred to scheduler configuration.

## Phase 5 M32 source status

M32 source is implemented at `supabase/migrations/20261229000000_rent_collection_tenant_details.sql`.
It adds the v2 collection card/summary and tenant details/history RPC contracts
without changing M29-M31 or creating tables.

Frontend:

- Rent Collection uses v2 card and summary RPCs.
- Property/month selection, compact cards and live status counts are wired.
- Dedicated Tenant Details route uses overview, history and stay tabs.
- Optional payment proof and existing payment validation workflows remain in use.

Validation:

- Production build passed.
- Full TypeScript check remains blocked by pre-existing property-module errors.
- M32 SQL execution, RLS/auth and live RPC validation remain manual staging work.

No hosted SQL, deployment, R2 operation, tests, lint, build, TypeScript compilation, Docker or browser automation was performed.
