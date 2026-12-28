# Phase 1 Supabase setup

## Unified bed availability and reservations

`migrations/20270131000000_unified_bed_availability_and_reservations.sql` is a source-only incremental migration. It depends on the existing operational property inventory, tenant onboarding/allocation, and transfer contracts. It adds shared owner/public availability RPCs and a reservation table with database-enforced date-range overlap, allocation, transfer, and request-closure safeguards. Multiple open reservations may share a bed only when their date ranges do not overlap. The matching frontend calls the new RPCs; apply the reviewed migration in staging before publishing that frontend. No Edge Function deployment is required.

Reservations are separate from occupancy and billing. A reservation behind an active daily stay must begin on or after its planned checkout, but actual checkout is still required before activating the incoming tenant. Stay extensions and stay-type changes that overlap a reservation are blocked; the owner must use the existing Transfer Tenant workflow or explicitly cancel the conflicting reservation. Reservations are never cancelled automatically, and a joining request with an open reservation cannot be closed until that reservation is explicitly cancelled. Monthly checkout scheduling is not included. Public RPCs return aggregate availability only; occupant details remain owner-authorized.

Hosted migration history remains unreconciled. Do not infer that this migration or its dependencies are missing, execute SQL, or deploy without a fresh read-only reconciliation and explicit staging approval. No hosted SQL, deployment, or staging validation is implied by this source change.

## Current property module/inventory continuation

The latest source-only continuation adds M26 at `migrations/20261223000000_property_food_save_and_inventory_status_guard.sql`. M24 (`20261221000000_property_module_edit_completion.sql`) and M25 (`20261222000000_property_operational_inventory.sql`) are also present locally. Hosted application state is unknown and migration history remains unreconciled; these files must not be used to infer which migrations are missing or authorize execution.

After read-only reconciliation and explicit staging approval, apply only the missing files in timestamp order. M26 depends on M24's revision workflow and M25's inventory tables. It adds `owner_save_property_food_module_v1`, `get_public_property_inventory_v2`, and a `NOT VALID` reservation-status check; it adds no Edge Functions or environment variables. Review/release any existing RESERVED bed rows before validating that check. The front end now uses the M26 RPC names, so stage SQL before publishing the matching front-end code. No hosted SQL or deployment is implied by these instructions.

Do not apply the migration automatically.

1. Open the Supabase SQL Editor and run `inspect_phase1_schema.sql` first.
2. Review existing columns, constraints, triggers and RLS policies.
3. Configure the controlled staging project and run `migrations/20261211000000_phase1_authentication.sql`.
4. Test registration, login, password recovery and direct REST authorization in staging.
5. Apply the same reviewed migration to production only after staging validation.

## Auth settings

- OTP length: 8
- OTP expiry: 300 seconds
- Resend minimum interval: 60 seconds
- Minimum password length: 12 characters
- Enable email confirmations.
- Preserve the existing Resend SMTP provider.
- Registration and recovery email templates must use `{{ .Token }}` for the eight-digit code.

## Custom Resend SMTP

Configure Supabase **Authentication > SMTP Settings** separately from Edge Function or database secrets:

- Host: `smtp.resend.com`
- Port: `465`
- Username: `resend`
- Password: the Resend API key
- Sender email: an address on a domain verified in Resend
- Sender name: `PG Finder`

Storing `RESEND_API_KEY` in Supabase Secrets only makes it available to Functions. It does not configure Supabase Auth SMTP.

Configure these templates in Supabase **Authentication > Email Templates**:

- **Magic Link**: include `{{ .Token }}`
- **Confirm Signup**: include `{{ .Token }}`
- **Reset Password**: include `{{ .Token }}`

Supabase Auth OTP length, expiry and resend interval must also be configured in the Dashboard. The frontend expects:

- Eight digits
- 300-second expiry
- 60-second resend interval

## Phase 2 property registration

The Phase 2 SQL migration and Edge Functions are local files only. Do not apply or deploy them until the existing hosted schema has been reviewed and the storage setup below is complete.

1. Run `inspect_phase2_schema.sql` in the Supabase SQL Editor and review every returned column, trigger, and policy. The Phase 2 migration intentionally aborts if any of its property tables or sequence already exist; reconcile an existing schema with a reviewed incremental migration instead of assuming `CREATE TABLE IF NOT EXISTS` updated it.
2. Validate and apply `migrations/20261211160000_phase2_property_registration.sql` manually in a staging project. Do not apply it to production until staging checks pass.
3. Configure the secrets below, then deploy the five `property-*` functions manually to staging. User requests are still authenticated inside each function; `property-media-delete` alone has gateway JWT verification disabled for its secret-protected scheduler route.
4. Configure two distinct Cloudflare R2 buckets: `R2_BUCKET_NAME` is private staging storage; `R2_APPROVED_BUCKET_NAME` is the separately published bucket. Only approved media may be served publicly. Never point pending uploads at the existing public development bucket.
5. Apply `migrations/20261211170000_owner_property_draft_autosave.sql` only after the Phase 2 migration in an approved staging project. It relaxes required Owner property fields only while a draft is editable, adds server-side draft resume, and keeps full validation on submission. This migration remains part of the existing-property/server draft contract; the current initial Add PG flow is local-first and does not create a server draft or upload photos until the final Submit action. Do not rerun the original Phase 2 migration to pick up these changes.
6. Test Owner draft recovery, explicit existing-property saves, media upload/retry/replacement/deletion, AAL2 Admin review and suspension, and Tenant public Explore/details in staging before any production rollout. No staging result is implied by these instructions.
7. Before applying `migrations/20261211180000_property_photo_capacity_and_idempotency.sql`, run the read-only compatibility/count queries below against staging and review every property with more than seven verified photos. The migration does not delete verified photos. It marks pre-existing pending reservations for delayed cleanup because older signed PUT URLs target the final key; rotate the R2 signing credentials before rollout if any such URLs may still be valid. This migration introduces separate temporary upload keys and server-controlled finalized private keys. Confirmation first obtains a database finalization claim, copies and verifies the bytes in the private staging bucket, then atomically marks the row `VERIFIED`. Cleanup atomically makes expired pending rows non-confirmable, observes a grace period, and performs a second idempotent deletion. Verified draft photos are not cleanup candidates; only their temporary upload object is eligible.
8. Apply the migration manually in staging, then deploy the updated `property-media-upload-url`, `property-media-confirm`, `property-media-delete`, and `property-admin-review` functions together. The RPC protocol changes, so pause Owner photo mutations between applying SQL and completing the function rollout; the old Edge Functions call RPCs removed by this migration. Do not deploy or apply either side automatically as part of this repository task. Admin publication begin/complete RPCs are service-role-only and recheck the active database Super Admin role plus AAL2 supplied by the authenticated Edge Function. The Edge Function verifies the copied bytes in the approved R2 bucket before completion. Exercise normal and simultaneous uploads, replacement at seven verified photos, expired reservation renewal, duplicate checksums, lost-response retries, competing replacements, deletion/cover fallback, finalization-vs-cleanup races, scheduled cleanup retries, direct authenticated RPC denial, and Admin publication.
9. Configure a managed scheduler (for example, a scheduled GitHub Actions workflow) to POST to `/functions/v1/property-media-delete` every 10 minutes with `x-photo-cleanup-secret` set from a protected secret store and `{}` as the body. Alert on non-2xx responses and inspect cleanup attempts for reconciliation. The secret is required only for the cleanup route; ordinary delete requests still require a valid authenticated Supabase user token, which the function verifies itself. `property-media-delete` has gateway JWT verification disabled solely so the secret-authenticated scheduled request can reach the function; never expose the cleanup secret in browser code, URLs, logs, or repository files.

## Phase 2 food, menu, rules, and query update

`migrations/20261211190000_property_food_menus_and_rules.sql` is an unapplied incremental migration. It depends on the Phase 2 property schema, Owner draft autosave migration, and property-photo capacity migration. It does not create an Edge Function or change the previously applied migrations.

Before applying it, run `inspect_phase2_schema.sql` in the target project and confirm that the property tables, columns, constraints, RPC signatures, RLS policies, and existing photo counts match the reviewed local migrations. Check whether `property_food_menus` or `property_rules` already exist; `CREATE TABLE IF NOT EXISTS` does not reconcile a pre-existing, incompatible table. If either table exists with a different schema, stop and prepare a reviewed compatibility migration rather than assuming it is empty. The hosted project could not be inspected with the current account because the read-only migration/function inventory returned HTTP 403.

Read-only hosted schema preflight for the new tables and related RPCs:

```sql
select
  to_regclass('public.property_food_menus') as property_food_menus,
  to_regclass('public.property_rules') as property_rules;

select table_name, column_name, data_type, is_nullable, column_default
from information_schema.columns
where table_schema = 'public'
  and table_name in ('property_food_settings', 'property_food_menus', 'property_rules')
order by table_name, ordinal_position;

select
  p.proname as function_name,
  pg_get_function_identity_arguments(p.oid) as arguments,
  pg_get_function_result(p.oid) as result_type,
  p.prosecdef as security_definer,
  p.proconfig as function_settings,
  p.proacl as function_acl
from pg_proc p
join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public'
  and p.proname in (
    'owner_save_property_draft_v2',
    'owner_list_property_summaries',
    'admin_list_property_summaries',
    'admin_get_property_details',
    'get_public_property_listings_v2',
    'get_public_property_detail_v2',
    'submit_property_for_approval_v2'
  )
order by p.proname, arguments;
```

Apply the SQL manually in a staging project's Supabase SQL Editor only after reviewing the complete migration. Do not apply it to production until the six-step Owner draft/resume flow, Admin submission snapshots, approved-only Tenant details, menu filters, and role/AAL2 restrictions have passed staging tests. Apply the static frontend update only after the staging database exposes the new RPCs. No Edge Function deployment is required for this change.

## Incremental property development migrations

The following local migrations continue the property module without rewriting applied history:

- `20261212103000_property_basic_nearby_facilities.sql`
- `20261212120000_property_amenity_settings.sql`
- `20261212130000_property_food_timing_rules.sql`
- `20261212140000_property_revision_workflow.sql`
- `20261212150000_property_revision_admin_public_rpcs.sql`
- `20261212160000_property_revision_publication.sql`
- `20261212161000_property_revision_media_rpc.sql`
- `20261212162000_property_revision_deployment_corrections.sql`

Apply them manually in timestamp order only after the earlier Phase 2 migrations are present and the staging schema has been inspected. The publication migration adds a durable claim/complete/failure state, exact revision photo manifests and safe approved-property backfill. The media migration adds revision-aware upload, confirmation, deletion and rejection RPCs. The deployment correction migration normalizes camelCase submitted snapshots and preserves active approved photographs during replacement. Execute them only in staging after review; do not deploy hosted functions or modify R2 objects automatically.

The migration adds normalized weekly meal rows, typed food settings, property rules, summary-only Owner/Admin queues, and detail RPCs. New tables deny direct application-role access and are served through fixed-search-path `SECURITY DEFINER` RPCs. Tenant menu, rule, location-facet, and food-filter data are returned only for the existing approved, published, location-verified listing set. Admin summary/detail RPCs require an active database `SUPER_ADMIN` role and `aal2`.

Run local frontend checks with:

```powershell
npm run lint
npm run build
```

These commands do not validate PostgreSQL SQL. If local PostgreSQL is available, run `supabase db lint --local --schema public` after starting the local Supabase stack. Do not use `supabase db push` for this rollout; execute the reviewed SQL manually in staging and production only after explicit review.

For each linked project, set the cleanup secret without placing its value in source control or command history (PowerShell example):

```powershell
$bytes = New-Object byte[] 32
$rng = [Security.Cryptography.RandomNumberGenerator]::Create()
$rng.GetBytes($bytes)
$photoCleanupSecret = [Convert]::ToBase64String($bytes)
supabase secrets set "PHOTO_CLEANUP_SECRET=$photoCleanupSecret" --project-ref YOUR_PROJECT_REF
[Array]::Clear($bytes, 0, $bytes.Length)
Remove-Variable photoCleanupSecret, rng, bytes
```

Store the same value as a protected scheduler secret. Do not schedule cleanup until the migration and updated function have been deployed together.

Example staged function deployment commands (link to the staging project first; these commands deploy functions only and do not apply SQL):

```powershell
supabase link --project-ref YOUR_STAGING_PROJECT_REF
supabase functions deploy property-media-upload-url
supabase functions deploy property-media-confirm
supabase functions deploy property-media-delete
supabase functions deploy property-admin-review
```

To manually test the scheduled cleanup endpoint, read the secret from a protected environment variable and use:

```powershell
$headers = @{ 'x-photo-cleanup-secret' = $env:PHOTO_CLEANUP_SECRET }
Invoke-RestMethod -Method Post -Uri "https://YOUR_PROJECT_REF.supabase.co/functions/v1/property-media-delete" -Headers $headers -ContentType 'application/json' -Body '{}'
```

Read-only photo compatibility/count query for the SQL Editor. Review and resolve over-capacity properties through the existing correction workflow; do not delete or rewrite verified rows automatically:

```sql
select
  p.id as property_id,
  p.owner_id,
  p.approval_status,
  count(ph.id) filter (where ph.upload_status = 'VERIFIED') as verified_photo_count,
  count(ph.id) filter (where ph.upload_status = 'PENDING') as pending_photo_count,
  count(ph.id) filter (where ph.upload_status = 'DELETE_PENDING') as cleanup_pending_count
from public.properties p
left join public.property_photos ph on ph.property_id = p.id
where p.deleted_at is null
group by p.id, p.owner_id, p.approval_status
having count(ph.id) filter (where ph.upload_status = 'VERIFIED') > 7
    or count(ph.id) filter (where ph.upload_status = 'PENDING') > 0
order by verified_photo_count desc, p.id;
```

Read-only cleanup reconciliation query for the SQL Editor:

```sql
select id, property_id, upload_status, cleanup_as, cleanup_attempts,
       upload_expires_at, upload_object_key, finalization_claimed_at,
       cleanup_first_pass_at, cleanup_claimed_at
from public.property_photos
where upload_status in ('PENDING', 'FAILED', 'DELETED', 'DELETE_PENDING')
  and upload_expires_at <= now() - interval '10 minutes'
order by cleanup_attempts desc, upload_expires_at;
```

Set these Supabase Edge Function secrets; never put the R2 credentials in `VITE_*` variables:

- `R2_ACCOUNT_ID`
- `R2_REGION` (normally `auto`)
- `R2_ENDPOINT` (`https://<account-id>.r2.cloudflarestorage.com`)
- `R2_ACCESS_KEY_ID` and `R2_SECRET_ACCESS_KEY` (least-privilege R2 credentials)
- `R2_BUCKET_NAME` (private upload bucket)
- `R2_APPROVED_BUCKET_NAME` (different approved-media bucket)
- `R2_PUBLIC_BASE_URL` (HTTPS public domain for the approved bucket only)
- `PROPERTY_APP_ORIGINS` (comma-separated exact browser origins, with no trailing slash; include only deployed app origins)

Configure the private staging bucket's CORS rules manually in Cloudflare. The browser uploads directly to R2 with a signed `PUT`, and loads private previews with signed `GET` URLs. Supabase Edge Function CORS does not configure R2 bucket CORS. A read-only staging preflight check returned `403 CORS not configured for this bucket` from R2 for `http://localhost:3000` and `http://127.0.0.1:3000`; the Edge Function OPTIONS responses already allow those origins.

Use the exact deployed application origins in `AllowedOrigins`; add production origins only when deployed and do not use `*`. For local staging, the corresponding policy is:

```json
[
  {
    "AllowedOrigins": [
      "http://localhost:3000",
      "http://127.0.0.1:3000"
    ],
    "AllowedMethods": ["PUT", "GET", "HEAD"],
    "AllowedHeaders": ["Content-Type"],
    "ExposeHeaders": ["ETag"],
    "MaxAgeSeconds": 3600
  }
]
```

The upload URL is generated by the server, and the browser applies the exact `requiredHeaders` returned with it. The Edge S3 client disables optional request/response checksum calculation (`WHEN_REQUIRED`) to avoid SDK-generated checksum headers/parameters that R2 does not require; do not remove server-side image validation or the SHA-256 integrity check. If the upload implementation later adds a signed request header, add that exact header to the bucket CORS `AllowedHeaders` list. Keep the approved bucket's public domain separate from the private upload bucket. Do not enable public access on the staging bucket. Keep the R2 API credentials limited to the required buckets and operations.

The public Tenant RPCs return only approved, published, location-verified property details and approved photo URLs. They do not return Owner identity/contact information. Room inventory, rent, joining requests, and other Tenant business modules remain mock-backed or explicitly unavailable; do not infer availability or pricing from a property listing.

## Google OAuth

Enable the Google provider under Supabase **Authentication > Providers**. In Google Cloud Console, keep the authorized redirect URI set to:

`https://qqohknxtrqgaycwlaqia.supabase.co/auth/v1/callback`

In Supabase **Authentication > URL Configuration**, set the production Site URL and allow the app callback URL used by this hash-router app (`https://YOUR_APP_HOST/#/auth`). Add the development URL (for example `http://localhost:3000/#/auth`) only for development. The client uses PKCE and Supabase's built-in `detectSessionInUrl` callback exchange; do not call `exchangeCodeForSession` manually as a second exchange.

Existing verified identities must be linked by Supabase's supported identity behavior; the app does not merge accounts by matching email text. The database registration RPC checks the authenticated UUID, confirmed auth email and verified Google identity record. It never trusts a frontend provider flag.

## Admin and details views

Admin dashboard routes require database role `SUPER_ADMIN`, a completed active profile, and Supabase assurance level `aal2`. A verified TOTP factor is required for the in-app step-up challenge. Google sign-in by itself does not assign an Admin role.

On first Admin sign-in without a verified TOTP factor, PG Finder starts Supabase MFA enrollment and displays the QR code and an optional revealable setup key. The Admin scans it with Google Authenticator, Microsoft Authenticator, or another TOTP app, then enters the current six-digit code to verify the factor. If an enrollment is abandoned and its secret is no longer in the page session, the next setup attempt removes only unverified TOTP factors before creating one fresh factor; verified factors are never automatically removed. The QR code and secret remain in page memory only and must not be logged, stored in browser storage, or shared.

The migration creates `pgfinder_private.owner_details`, `tenant_details`, and `admin_details`. The schema is not granted to `anon` or `authenticated`, and the views use invoker security. Use Supabase SQL Editor/database-admin access to inspect them. These views are not exposed through PostgREST. The admin view includes only selected existing `admin_profiles` metadata keys when that table exists.

The Phase 1 migration exposes no Admin mutation RPCs: its registration/profile functions reject `SUPER_ADMIN`, its public-table grants are read-only for authenticated users, and the private detail views are not granted to application roles. Admin route authorization is therefore checked in the app, while no Admin database mutation endpoint is currently available to enforce AAL2. Any future Admin RPC or RLS write policy must independently check the authoritative `SUPER_ADMIN` role and `auth.jwt() ->> 'aal' = 'aal2'`; frontend guards alone are not authorization.

## Capacitor deployment note

For Android, use the system browser for Google OAuth and configure a verified Capacitor deep-link callback and Supabase redirect allowlist entry. Handle callback delivery in the native shell and test refresh/session restoration on device. Do not reuse localhost callbacks or embed Google client secrets in the application.

## Expense tracker (M35)

`migrations/20270101000000_expense_tracker_foundation.sql` is a local additive migration for personal expenses, owner business expenses, budgets, recurring schedules, immutable audit records, and private bill metadata. It reads owner rent income from the existing rent ledger and supports an explicit tenant rent import; it does not duplicate rent payments. The migration and frontend are not hosted or validated. Reconcile hosted migration history, inspect the target schema, and apply only in an explicitly approved staging project before publishing the matching frontend.

Private bill uploads require a distinct private R2 bucket named `pgbuddy-expense-private`. Do not reuse the public approved-media bucket or the payment-proof bucket. Configure these Supabase Edge Function secrets for the expense-media functions:

- `R2_EXPENSE_BUCKET_NAME=pgbuddy-expense-private`
- `R2_EXPENSE_ACCESS_KEY_ID`
- `R2_EXPENSE_SECRET_ACCESS_KEY`
- Existing `R2_ENDPOINT`, `R2_REGION`, and `PROPERTY_APP_ORIGINS`

Configure the private bucket's CORS separately for the deployed app origins and signed `PUT`/`GET` requests. Do not enable public access. After applying M35 in approved staging, deploy all four matching functions together:

```powershell
supabase functions deploy expense-media-upload-url
supabase functions deploy expense-media-confirm
supabase functions deploy expense-media-read-url
supabase functions deploy expense-media-cleanup
```

Verification deletes the temporary upload object after the verified copy is committed. Expired and unlinked media still needs an operational cleanup process invoking the service-only `service_expense_media_discover_cleanup_v1` and cleanup lease RPCs. Do not report cleanup scheduling, R2 configuration, migration application, or deployment as complete until independently verified in staging.

## Native OTP limitations

Native Supabase OTP sessions create authenticated sessions after successful verification. The frontend must not treat OTP verification or local state as proof of registration completion. The database RPC verifies the authenticated user, confirmed email, password configuration for email registrations or a trusted verified Google identity, and all profile data. A completed account is not changed to a new role or reactivated by registration. Recovery OTPs should be used only for password reset and should be signed out after completion.

The registration UI checks the account's authoritative profile before calling `auth.updateUser({ password })`, so a completed account is not intentionally sent through password setup. This is a frontend guard, not a server-enforced restriction: a native Supabase OTP session is an authenticated user session and can call password-update APIs directly. Without a trusted server component, the client cannot guarantee that an authenticated user will only use `updateUser` during recovery or incomplete registration. Do not treat this UI flow as a security boundary for password changes.

## Reviews and ratings (M40 — expected, not hosted-verified)

`migrations/20270106000000_reviews_and_ratings_management.sql` is a new local migration draft. It has not been executed or deployed. Reconcile hosted migration history and review the complete SQL before requesting staging approval; do not infer hosted state from this file.

The migration adds private, RLS-enabled review tables exposed through fixed-search-path RPCs. Direct application-role table access is revoked. Tenant submissions require an account-linked active/recent stay; Super Admin report moderation checks the active database role and `aal2`. Public ratings/reviews are limited to published, location-verified property listings. See `reviews_and_ratings_expected_schema.md` for the expected local schema; it is not evidence of hosted schema.

Review images use the dedicated **private** bucket `pgbuddy-review-private`. Required user-configured Edge Function secrets are `R2_ACCOUNT_ID`, `R2_REGION=auto`, `R2_ENDPOINT=https://<ACCOUNT_ID>.r2.cloudflarestorage.com`, `R2_APPROVED_BUCKET_NAME` (the existing approved-media bucket name), `R2_REVIEW_BUCKET_NAME=pgbuddy-review-private`, `R2_REVIEW_ACCESS_KEY_ID`, `R2_REVIEW_SECRET_ACCESS_KEY`, `PROPERTY_APP_ORIGINS`, and `REVIEW_MEDIA_CLEANUP_SECRET`. Use a separate least-privilege R2 key scoped to the review bucket. Supabase Edge Functions provide `SUPABASE_URL`, `SUPABASE_ANON_KEY`, and `SUPABASE_SERVICE_ROLE_KEY`; do not set or commit them manually. Do not enable public access or reuse property-photo, payment, tenant-document, or expense buckets.

Configure this CORS rule on `pgbuddy-review-private`, replacing the production origin with the exact deployed web origin(s). Keep `PROPERTY_APP_ORIGINS` identical; do not use `*`.

```json
[
  {
    "AllowedOrigins": ["https://<PRODUCTION_APP_ORIGIN>", "http://localhost:5173"],
    "AllowedMethods": ["GET", "HEAD", "PUT"],
    "AllowedHeaders": ["Content-Type"],
    "ExposeHeaders": ["ETag"],
    "MaxAgeSeconds": 3600
  }
]
```

Set `PROPERTY_APP_ORIGINS` to a comma-separated list of those exact origins. Also set `REVIEW_MEDIA_CLEANUP_SECRET` to a high-entropy secret in Supabase Functions and in the existing scheduler. The cleanup function has JWT verification disabled and requires that value in `x-review-cleanup-secret`; schedule a POST to `https://<PROJECT_REF>.supabase.co/functions/v1/review-media-cleanup` with body `{}` and `Content-Type: application/json`. Use the scheduler already available to the deployment; do not add a paid service solely for cleanup. Alert on non-2xx responses.

After an approved staging migration and bucket setup, deploy the matching functions manually:

```text
supabase functions deploy review-media-upload-url --project-ref <PROJECT_REF>
supabase functions deploy review-media-confirm --project-ref <PROJECT_REF>
supabase functions deploy review-media-read-url --project-ref <PROJECT_REF>
supabase functions deploy review-media-cleanup --project-ref <PROJECT_REF>
```

These commands are reference instructions only; no migration, bucket, scheduler, or function deployment has been run here.
