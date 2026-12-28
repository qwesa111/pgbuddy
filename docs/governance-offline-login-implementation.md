# M54 offline login location — source completion report

Prepared on 26 December 2026. No hosted SQL, bucket creation, function deployment, cron activation, production build, lint, Capacitor sync or APK generation was performed. M54 is treated as unexecuted based on the task's supplied status; hosted migration history remains unreconciled. M36 and M53 were not modified.

## 1. Architecture inspected

Inspected package.json and relevant package-lock entries; Capacitor configuration and installed plugin declarations; App.tsx HashRouter/provider hierarchy; AuthContext password, OTP, recovery, OAuth, restoration, refresh and logout flows; AuthPage registration/MFA/redirect flows; RegistrationForm; owner dashboard alias and OwnerHomePage; TenantHomePage; AdminDashboardPage; AdminAuditPage and governanceAuditApi; LocationContext and LocationPrivacyControls; Supabase client; locationApi; Android manifest; shared Edge authentication/CORS/security helpers and cleanup entry points; M36, M53, M54 and the existing audit table declarations referenced by M54. Repository searches found no reusable IndexedDB abstraction or archive manifest. Existing R2, notification and checkout implementations were left unchanged.

The live registration flow is in AuthPage. The separate RegistrationForm still contains demo wording; it was not changed. Existing dashboards remain unchanged.

## 2. Actual routes

- `/#/owner` redirects to `/#/owner/dashboard`.
- `/#/tenant` redirects to `/#/tenant/home`.
- `/#/admin` redirects to `/#/admin/dashboard`.
- Audit: `/#/admin/audit`.
- Existing settings integration: owner profile's Location privacy section and `/#/tenant/settings`.

## 3–5. File inventory and dependencies

Paths below are relative to the project root. “Modified” means present before this task, including files already untracked in the user's working tree. Existing unrelated changes were preserved.

Modified:

- `package.json`
- `package-lock.json`
- `src/auth/AuthContext.tsx`
- `src/context/LocationContext.tsx`
- `src/features/location/LocationPrivacyControls.tsx`
- `src/features/governance/governanceAuditApi.ts`
- `src/pages/admin/AdminAuditPage.tsx`
- `src/pages/public/AuthPage.tsx`
- `supabase/config.toml`
- `supabase/migrations/20270121000000_governance_audit_and_location_permissions.sql`

Created:

- `src/features/governance/loginLocationTypes.ts`
- `src/features/governance/loginLocationQueue.ts`
- `src/features/governance/loginLocationConsent.ts`
- `src/features/governance/loginLocationLifecycle.ts`
- `src/features/governance/loginLocationSync.ts`
- `src/features/governance/useLoginLocationSync.ts`
- `src/features/governance/auditDates.ts`
- `src/features/governance/LoginHistoryPanel.tsx`
- `src/features/governance/AuditArchivePanel.tsx`
- `supabase/functions/governance-audit-sync/index.ts`
- `supabase/functions/governance-audit-archive/index.ts`
- `supabase/manual/governance_retention_schedule_after_approval.sql`
- `docs/governance-offline-login-implementation.md`

Added exact dependency `@capacitor/network@9.0.3`; installed package declares `@capacitor/core >=9.0.0`, compatible with installed Core 9.2.0. App 9.0.3 and Geolocation 9.0.1 were reused. Network's Android library manifest contributes ACCESS_NETWORK_STATE after a later approved native sync. No app Android manifest changes or background permissions were needed. No Dexie or Redis dependency was added.

## 6. Complete corrected SQL

The complete migration is `supabase/migrations/20270121000000_governance_audit_and_location_permissions.sql`. It replaces the unexecuted draft, rather than modifying any applied migration. It creates default-deny tables/RPCs, trusted audit triggers, indexes, consent/queue contracts, the private bucket, archive manifest and cleanup functions in one transaction. It does not install cron jobs.

The former arbitrary frontend audit writer and precise check-in history exposure were removed from this module. Existing check-in functionality outside governance remains unchanged. Registration auditing now follows the database profile transition; client assertions no longer create authoritative registration or login outcomes. Logout intent is no longer recorded as a falsely authoritative successful logout before actual sign-out.

## 7. IndexedDB

Database: `pgbuddy-offline`, version 1. Store: `pendingLoginLocationEvents`, primary key `id`, index `userId`.

Fields: id, loginEventId, userId, integer latitudeCell/longitudeCell, capturedAt, consentId, consentVersion, status, retryCount, nextRetryAt, expiresAt, leaseUntil. A cell spans 0.1 degrees; raw GPS coordinates never enter the queue or login-location table. The displayed Maps point is the cell center, not the measured coordinate. Geographic cell dimensions vary with latitude.

The queue caps at 100 records across accounts. Writes and claims use read/write transactions, resolve only after commit, and reject on abort/quota failure. Initialization/version blocking fails safely; connections close on version changes. States are PENDING, SYNCING and RETRY_PENDING; acknowledged/permanently rejected/expired records are removed rather than retained as terminal-state rows. A 60-second lease recovers interrupted workers across tabs. Independent local expiry sweeps run at startup and every minute while the app runs, including signed-out sessions.

IndexedDB is evictable and is not permanent or protected from malicious same-origin scripts. No tokens, credentials, OTPs, documents or raw authentication responses are stored there.

## 8–10. Permission behavior

The shared green modal presents separate nearby-service and approximate-login choices. Login recording is unchecked initially. OS permission is not recording consent. The allow action dismisses the modal immediately; optional work does not block dashboard rendering. Nearby access follows the existing foreground flow. Login-only access requests coarse native permission after explicit interaction, or uses the browser foreground API.

Not Now persists dismissal, disables login recording on this device, discards pending records, and attempts server withdrawal. An offline withdrawal is retried before upload. No alternate location source is used. Existing native/browser denial prevents capture. Modal dismissal does not request location. Settings can reopen the choices and change recording consent. Consent enablement requires a successful server acknowledgment; an offline enable is never silently replayed.

## 11. Multiple logins

A trusted AFTER INSERT trigger on `auth.sessions` writes one immutable governance login event using the server session UUID and timestamp. Token refresh updates, restored sessions, UI remounts and navigation do not insert session rows. The optional client capture candidate is offered only by explicit password/email OTP success or an OAuth redirect with a matching short-lived local intent. Recovery OTP does not offer location capture.

A server capture claim is allowed once for the current authenticated session, within ten minutes of login, with valid consent. This prevents duplicate capture from tabs/remounts. A failure after a claim intentionally loses the optional capture rather than re-reading GPS. Each new genuine authentication session has its own login record. Old pre-M54 sessions/history are not fabricated or backfilled.
Repeated capture-claim requests reuse the existing claim only when the session, account and consent reference still match. A changed consent reference or expired claim is rejected rather than silently replacing an existing claim.

## 12–17. Network, synchronization, retries and accounts

After queue commit, sync starts immediately; it does not wait to accumulate a batch. Batches contain at most 20 records and at most 16 KiB. Capacitor Network reconnect, App foreground, browser online/visibility, authentication availability and a 30-second retry scheduler resume existing pending work. Only the explicit candidate path captures location. A network indicator is not treated as proof that Supabase is reachable.

The endpoint verifies the user through shared auth helpers and calls a user-scoped RPC. PostgreSQL checks ACTIVE/COMPLETED owner/tenant membership, current consent reference/version, capture claim ownership, login identity, timestamp bounds, integer cell bounds and exact allowed fields. Direct RPC calls face the same validation and rate limit (ten batches per minute per account). Per-account transaction locks serialize revocation and uploads. Unique event IDs and unique login-event associations prevent duplicates atomically.

Actual durable RPC acknowledgment removes local data. Permanent invalid, expired, unauthorized or revoked records are discarded. Timeouts/network/temporary failures use exponential backoff with jitter, capped at one hour, at most twelve attempts and a 24-hour lifetime. Retry-After seconds or HTTP dates are respected. Authentication failures retain the record without consuming attempts; valid authentication is rechecked on later recovery. A 20-second request timeout is shorter than the lease.

Workers abort on account changes. Consent RPCs receive an expected account ID; capture claims must match the JWT session; upload user IDs must match auth.uid(). Logout/account switching removes the old account's queued records. Late capture results check identity and consent before writing. Other tabs observe consent changes. Permission denial drops pending records; unknown OS permission conservatively pauses upload rather than requesting permission automatically.

## 18. PostgreSQL tables

| Table | Purpose |
| --- | --- |
| governance_audit_events | Immutable trusted login/registration metadata plus existing cross-module read aggregation |
| governance_location_permission_events | Immutable, explicitly client-reported permission/consent observations; no coordinates |
| governance_login_consents | Current revocable recording consent and version |
| governance_login_capture_claims | One-time login capture claim and non-location receipt/expiry marker |
| user_login_location_events | Separately expirable approximate cell and capture/receipt timestamps |
| governance_sync_limits | Bounded per-account synchronization rate window |
| governance_retention_policy | Reviewable retention/archival configuration |
| governance_audit_archive_batches | Searchable archive manifest, checksum, verification and expiry |
| governance_archive_members | Idempotent bounded archive membership |

Immutable metadata uses historical actor UUIDs without cascading profile FKs so account deletion cannot conflict with append-only triggers. Mutable privacy data uses profile FKs with cascade. All new tables enable RLS and revoke ordinary direct access. Admin RPCs follow M53's ACTIVE, COMPLETED, SUPER_ADMIN and AAL2 conventions. Service-only archival/cleanup functions are not executable by authenticated users. All security-definer functions use explicit safe search paths.

## 19–20. Bucket and archives

Private bucket: `pgbuddy-governance-archive`, 1 MiB object cap, gzip only. Restrictive object policy denies ordinary anon/authenticated access even if another permissive policy exists. Frontend clients cannot upload, list, read, modify or delete archive objects directly.

Path: `governance/year=YYYY/month=MM/day=DD/batch-UUID.json.gz`. No names, email, phone or coordinates in paths or payloads. A batch contains at most 500 login metadata records: event UUID, timestamp, action, outcome and role; no actor identifier or location data.

The server claims deterministic membership, uploads gzip, downloads it again, compares SHA-256 checksums and only then marks the manifest VERIFIED. Retrying a pending batch reuses its object path and membership. Source rows are never deleted or edited. Expired objects are deleted through Storage API in batches of 20, then marked DELETED. Cleanup retries failed operations.
If an archive retry encounters an already-existing object, the Edge Function verifies its checksum and accepts the existing object only when it exactly matches the retry payload. Stale workers are still blocked by lease-token and status checks.

Authorized AAL2 admins browse 20 manifests per page filtered by date range and download one verified batch at a time through the Edge Function. No archive scan is needed for normal search because source audit rows remain searchable. Search within compressed archives is intentionally not implemented.

## 21–22. Admin audit and Maps

Existing summary cards, categories, role/outcome/permission filters, search, refresh, bounded CSV export, pagination and navigation remain. Cross-source event IDs are namespaced to avoid collisions between numeric source IDs. CSV timestamps now match the IST header and formula-like cells are escaped; export reports its 10,000-row cap.

View opens the existing large scroll-locked modal with actual profile/status information and a separate server-paginated login history. Search, all-history, today/yesterday, last 7/30 days, month ranges, custom IST ranges and 10/25/50/100 page sizes are supported. Date arithmetic no longer depends on the device time zone. Requests ignore stale responses and show actual loading/error states.

Location availability is server-derived: Available, Not provided, Permission declined, or Expired. No invented local-pending state is shown. Maps links exist only for authorized, unexpired approximate grid centers; coordinates from unrelated private check-ins are not exposed by governance.

## 23–24. Security and retention

Client location remains an untrusted observation, never proof of physical presence. Server login time, client capture time and receipt time are separate. Coordinates are excluded from immutable audit rows and all archives. Consent withdrawal deletes synchronized login locations and discards pending local data. Existing nearby search/check-in consent is separate.

Proposed defaults requiring approval: local queue 24 hours; approximate server location 30 days from capture; archival eligibility after 90 days; archive objects 365 days from creation. Server fields allow shorter local/location retention. Read RPCs suppress expired locations immediately, even before cleanup. The prepared cleanup defaults to 1,000 location rows and 1,000 auxiliary rows per invocation. The proposed schedule is every two minutes, with a theoretical maximum of 720,000 location rows per day, before considering database performance or invocation success. Archive scheduling remains disabled until separately approved. Monitor cleanup backlog, retained capture claims and successful invocation counts, and increase approved scheduling capacity only after measurement.

Append-only source audit metadata is retained, including records copied to archives. The 90-day value is an archive eligibility boundary, not an implemented source-deletion policy. A finite source-retention design needs separate approval; no existing append-only protections were bypassed.

## 25. Verification, limitations and blockers

- Changed TypeScript/TSX and Edge files passed syntax transformation review without a production build. `LocationContext.tsx` uses the supported plugin APIs and provides a safe Android settings-instructions fallback instead of unsupported `App.openUrl`.
- Scoped `git diff --check` with CRLF-aware whitespace handling passed. The raw repository-wide check reported substantial existing CRLF/whitespace findings in unrelated work; those were not rewritten.
- SQL was source-reviewed against referenced migration declarations. No local PostgreSQL parser/server or Deno executable was available, so SQL execution, trigger privileges, RLS behavior and Edge runtime/type verification remain unverified.
- Supabase documents session creation on sign-in and JWT session_id correlation. Its source schema defines auth.sessions id/user_id/created_at. The actual hosted schema/permissions still need fresh staging verification. A failing trusted auth trigger can affect sign-in; exercise all auth methods before activation. No failure is swallowed to pretend an audit event exists.
- Existing pre-M54 sessions cannot acquire a fabricated audit ID or location claim. New logins after deployment produce the new events.
- Login capture needs a server consent acknowledgment and one-time claim before GPS. If connectivity fails before that claim, optional location is skipped; if it fails after the claim/queue write, normal offline retry applies. Authentication remains independent.
- Safari/webviews without a usable Permissions API conservatively defer unattended capture/upload; explicit interaction can capture, but upload still requires a positively observable permission state. Native Android uses Capacitor permissions.
- If storage is unavailable, an in-memory withdrawal stops this runtime and attempts server withdrawal. If both persistence and network fail, a closed app cannot guarantee that the unsaved preference survives restart. The settings error communicates failed server withdrawal.
- Closed or force-stopped apps do not synchronize or sweep local storage. Cleanup resumes on reopening. Storage eviction can lose optional locations without losing server login audits.
- OAuth location capture requires an intent in the same browser session and an observed PKCE code return. Cross-browser/deep-link behaviors need device verification; no speculative capture is performed on ordinary reopening.
- Runtime browser/mobile checks, database migration execution, auth lifecycle regression checks, denial/revocation/offline/tab races, archive failure recovery, role/AAL2 denials and actual Storage policies require staging validation. No mock users or records were created here.

Reference contracts: [Supabase sessions](https://supabase.com/docs/guides/auth/sessions), [Supabase session schema](https://raw.githubusercontent.com/supabase/auth/master/migrations/20220811173540_add_sessions_table.up.sql), [Capacitor Network v9](https://capacitorjs.com/docs/apis/network).

## 26. Later deployment instructions — NOT EXECUTED

Only after explicit staging approval, reconcile the hosted migration history and verify M36/M53 dependencies and auth.sessions. Do not use an unrestricted `supabase db push` against this unreconciled repository. Do not reapply any already-applied migration.

Run from the project root after the operator supplies the approved staging database connection in `PG_BUDDY_STAGING_DB_URL`:

```powershell
supabase link --project-ref qqohknxtrqgaycwlaqia
supabase migration list --linked
psql "$env:PG_BUDDY_STAGING_DB_URL" -v ON_ERROR_STOP=1 -f supabase/migrations/20270121000000_governance_audit_and_location_permissions.sql
```

The project reference is user-supplied; verify it is the explicitly approved target before running. Only after successful execution and full history reconciliation, record the applied M54 version using the approved migration-history procedure (`supabase migration repair 20270121000000 --status applied --linked`).

Create a private local secrets file outside version control with `GOVERNANCE_ARCHIVE_SECRET` and the existing `PROPERTY_APP_ORIGINS` allowlist (include the approved web origin and Capacitor origin; preserve current entries). The usual Supabase URL/anon/service keys are injected by the hosted runtime. Then:

```powershell
supabase secrets set --project-ref qqohknxtrqgaycwlaqia --env-file "$env:PG_BUDDY_GOVERNANCE_SECRETS_FILE"
supabase functions deploy governance-audit-sync --project-ref qqohknxtrqgaycwlaqia --no-verify-jwt
supabase functions deploy governance-audit-archive --project-ref qqohknxtrqgaycwlaqia --no-verify-jwt
```

`--no-verify-jwt` is intentional: handlers validate user tokens with auth.getUser; archive scheduling uses its dedicated server secret. No service-role key goes into the frontend.

After runtime checks and separate retention approval, enable Supabase pg_cron. Run the cleanup-only section of `supabase/manual/governance_retention_schedule_after_approval.sql` using the approved database connection. It schedules bounded location cleanup every two minutes at 1,000 location rows plus 1,000 auxiliary rows per invocation. Archive scheduling remains disabled. pg_net and Vault should not be enabled for this implementation until archival is separately approved.

For native delivery, a later separately approved `npx cap sync android` is required to register the Network plugin. No native sync, build or APK was generated during this task.
