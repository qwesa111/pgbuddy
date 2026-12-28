# M43 Startup Events Deployment Guide

Hosted status below is supplied by the user and was not independently queried in this task. Do not run hosted SQL, deploy functions, set secrets, create buckets or schedule jobs without explicit staging approval.

## Current hosted status
- M43 migration deployed; user reports 74 database tables verified.
- The cleanup alias hotfix is reported already applied to the hosted function.
- Both Edge Functions are deployed, and Edge/Vault secret digests are synchronized.
- Media cleanup is cron job 4, every 15 minutes; notification processing is cron job 5, every 10 minutes. Both are reported active.
- Automatic scheduled execution is reported verified. Recent endpoint calls reportedly returned HTTP 200: media cleanup `cleaned=0, failed=0`; notifications `prepared=0, sent=0, failed=0`.
- Real media deletion and notification delivery with actual records remain untested. Email delivery is disabled.

Do not rerun M43, recreate either cron job, redeploy functions, or alter secrets/Vault/R2 for this correction.

## 1. Hosted schema verification
The user reports hosted schema verification has completed, with 74 tables. Do not rerun it as part of this hotfix. The local read-only verification file remains available at `supabase/manual/verify_m43_hosted_schema.sql` for a future approved review.

```powershell
Get-Content .\supabase\manual\verify_m43_hosted_schema.sql -Raw
```

Do not paste/run SQL against hosted Supabase for this task.

## 2. M43 migration history

The original `20270109000000_startup_events_management.sql` is reported deployed. Do not modify or reapply it.

The separate local correction is `20270110000000_fix_startup_media_cleanup_alias.sql`. It performs an exact-match `pg_get_functiondef` patch, skips an already-corrected function, and fails closed if the function or expected fragment is missing. The hosted function is reported already corrected; this local migration has not been run against the host.

The local UI/content compatibility extension is `20270111000000_startup_event_content_and_availability.sql`. It adds server validation for optional event content and official maps links, records external-source verification actor/time in a trigger, strips client-supplied trusted metadata, and requires renewed verification for material changes before publish/schedule. External registration opening/closing dates are optional independently; availability does not infer dates from internal placeholder timestamps. The migration also classifies paid external events with unknown ticket prices as PAID and allows UNKNOWN external availability to open the official listing without creating an internal registration. PG Buddy events remain free. The local read-only review file is `supabase/manual/verify_m45_startup_events_predeploy.sql`. Neither file has been run against hosted Supabase. Hosted migration history remains unreconciled; deploy only after fresh history reconciliation and explicit staging approval. No existing M43 rows, shared role/notification constraints, buckets, or Edge Functions are modified.

Do not use `supabase db push`, reset, migration repair, or a hosted SQL editor for this correction. The function signature is unchanged, so no PostgREST schema reload is required solely for the alias fix.

## 3. Event editor and external-event behavior
The local editor is a single-page grouped form. Its rich overview editor and public renderer use an HTML allowlist; pasted markup is not rendered as trusted HTML. Optional contact methods and community links are bounded and validated by the pending M45 migration. Maps links accept only Google Maps domains; directions use the supplied venue/address and do not request GPS.

External events may be free or paid, but registration and ticket payment remain on the official external website. The editor uses one required official event/registration URL; source verification is bound to that URL rather than requiring it twice. External registration opening and closing times can each be omitted. When supplied, they affect availability independently; otherwise the administrator-selected state is used. OPEN shows “Reserve a Spot”; UNKNOWN shows “Check Availability” and opens the official listing. Disabled, cancelled, sold-out, and ended events do not show an active registration action. External actions only record a daily unique external interaction and never create internal registrations, tickets, QR passes, or payments. Paid external events without an exact price are labeled “Check Official Website for Pricing” and remain in the Paid filter. PG Buddy events remain free; internal registration/waitlist behavior is not used for external events.

## 4. R2 bucket configuration
Create or confirm two separate private buckets:
- `pgbuddy-events-staging`: PENDING uploads and cleanup source.
- `pgbuddy-events-approved`: VERIFIED media, no public access.

The buckets must be separate. The staging bucket should not allow public listing/download. The approved bucket must not expose public URLs.

## 5. R2 access token
Create a token scoped only to the two event buckets with Object Read, Object Write and Object Delete permissions. Do not use the Supabase service role key or Cloudflare global API key. M43 credentials are isolated from the property, payment, tenant and review media tokens.

The token permissions need:
- staging bucket: `PutObject`, `GetObject`, `DeleteObject`
- approved bucket: `PutObject`, `GetObject`, `DeleteObject`

## 6. R2 CORS
Configure the staging bucket CORS for the exact app origin and signed PUT:

```json
[
  {
    "AllowedOrigins": ["https://<approved-app-origin>"],
    "AllowedMethods": ["PUT", "GET", "HEAD"],
    "AllowedHeaders": ["content-type", "x-amz-*"],
    "ExposeHeaders": ["etag"],
    "MaxAgeSeconds": 300
  }
]
```

Do not allow wildcard origins in production.

## 7. Supabase Edge secrets
Set in the Supabase Dashboard only, not in source:

Required existing Supabase Edge variables:
- `SUPABASE_URL`
- `SUPABASE_ANON_KEY`
- `SUPABASE_SERVICE_ROLE_KEY`

M43 R2 variables:
- `R2_ACCOUNT_ID`
- `R2_EVENTS_STAGING_BUCKET`
- `R2_EVENTS_APPROVED_BUCKET`
- `R2_REGION=auto`
- `R2_ENDPOINT`
- `R2_EVENTS_ACCESS_KEY_ID`
- `R2_EVENTS_SECRET_ACCESS_KEY`
- `STARTUP_EVENT_MEDIA_CLEANUP_SECRET` (independent random secret, at least 32 characters)

Notification variables:
- `STARTUP_EVENT_JOB_SECRET`
- `STARTUP_EVENT_EMAIL_ENABLED=false` for safe default
- `STARTUP_EVENT_EMAIL_FROM` only when email is intentionally enabled
- `RESEND_API_KEY` only when email is intentionally enabled

## Notification lifecycle
After migration, verify `startup_event_deliveries.lifecycle_id` and the existing `app_notifications_retry_unique` index. The notification worker uses the delivery ID plus lifecycle ID as the Resend idempotency key.

Verify that notification titles are human-readable and that no lifecycle UUID or timestamp appears in `app_notifications.title`.

The required event-specific credentials are `R2_EVENTS_ACCESS_KEY_ID`, `R2_EVENTS_SECRET_ACCESS_KEY`, and `STARTUP_EVENT_MEDIA_CLEANUP_SECRET`; shared R2 values remain `R2_ACCOUNT_ID`, `R2_ENDPOINT`, and `R2_REGION`. The notification job uses `STARTUP_EVENT_JOB_SECRET`, with `STARTUP_EVENT_EMAIL_ENABLED=false`. The user reports Edge/Vault secret digests are synchronized. Do not set or rotate secrets for this hotfix.

## 8. Edge deployment status
Both `startup-event-media` and `startup-event-notifications` are reported deployed. Do not redeploy them for this SQL alias correction. The handlers retain explicit user authentication and authorization even though gateway JWT verification is disabled for secret-authenticated schedules.

## 9. Scheduled jobs
The user reports active job 4 (`startup-event-media` cleanup, every 15 minutes) and job 5 (`startup-event-notifications`, every 10 minutes). Do not call `cron.schedule`, recreate either job, or modify Vault. Automatic scheduled execution is reported verified; recent endpoint calls processed no records.

```sql
-- Read-only job metadata check for a separately approved verification session.
select jobid, jobname, schedule, active
from cron.job
where jobid in (4, 5);
```

The media scheduler sends only `{ "action": "cleanup" }` with `x-startup-event-media-cleanup-secret`; the notification scheduler uses `x-event-job-secret`. The media secret cannot authorize upload, confirm, read, remove or another action. Manual cleanup still requires AAL2 Super Admin authentication and `CLEANUP_EVENT_MEDIA` confirmation. Cleanup handles at most 50 rows with five concurrent workers and bounded R2 request timeouts. Failed rows become eligible for retry after the cleanup lease and its 10-minute grace expire, up to 20 minutes after a claim. Email remains disabled.

### Storage consistency limitation
PostgreSQL leases and status checks cannot make R2 writes/deletes transactional. Finalization uses bounded R2 requests, validates its claim immediately before upload and finish, reconciles ambiguous FINISH results against current database state, and never deletes an approved object from the finalization error path. Cleanup revalidates its lease before each delete and `CLEANED` transition. If an R2 request completes remotely after its client timeout or an Edge invocation terminates between R2 and PostgreSQL operations, temporary orphaned objects or delayed cleanup remain possible. Scheduled cleanup retries records whose cleanup lease remains eligible; a very late R2 completion after a record is marked `DELETED` is not tracked by a separate orphan inventory and may require operator reconciliation. Do not treat the SQL lease alone as proof that remote object state is consistent.

## 10. RPC verification

```sql
select p.oid::regprocedure,pg_get_function_arguments(p.oid),pg_get_function_result(p.oid)
from pg_proc p join pg_namespace n on n.oid=p.pronamespace
where n.nspname='public' and p.proname like '%startup%'
order by p.proname,p.oid::regprocedure::text;
```

Test frontend calls exactly with `p_filters`, `p_page`, `p_admin`, and all documented named keys.

## 11-16. Staging test matrix
1. Super Admin creates, previews, saves and publishes an All Users event.
2. Confirm Tenant and PG Owner discovery and Explore visibility.
3. Confirm TENANT-only and PG_OWNER-only events are isolated.
4. Register internally, test duplicate idempotency and waitlist promotion.
5. Confirm paid internal events do not issue confirmed registration.
6. External event redirects through a validated HTTPS URL and records one deduplicated visitor-day click, not registration.
7. Scan and manually check in only confirmed participants.
8. Verify cancelled/waitlisted/double check-in behavior.
9. Upload JPEG/PNG/WebP, replace and remove images.
10. Actual media deletion and notification delivery with real records remain pending; validate these only in an explicitly approved staging session.
11. The new local M45 content/availability migration has not been deployed. Reconcile hosted migration history and obtain staging approval before applying it.

No real notification email should be sent unless `STARTUP_EVENT_EMAIL_ENABLED=true` and sender/domain verification is independently complete.
