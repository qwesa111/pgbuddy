# M43 Startup Events Implementation Report

## Hosted status supplied by the user
The user reports that the original M43 migration and both Edge Functions are deployed, 74 hosted tables were verified, Edge/Vault secret digests are synchronized, and the cleanup and notification cron jobs are active as jobs 4 and 5 (15- and 10-minute schedules). Automatic scheduled execution is also reported verified. Endpoint checks reportedly returned HTTP 200: media cleanup `cleaned=0, failed=0`; notifications `prepared=0, sent=0, failed=0`. Email remains disabled. Real media deletion and notification delivery remain untested. These hosted facts were not independently queried or changed in this task.

The user also reports that the cleanup alias correction was already applied to the hosted function. The local corrective migration below is deliberately separate and idempotent; it was tested locally but not run against Supabase.

## 1. Codex checkpoint inspected
Codex introduced an M43 startup-events feature set, but this report does not treat prior session output as evidence. The current worktree, migration, Edge Functions, tests and routes were inspected independently.

## 2. Existing features verified
- Admin list and action UI in `src/features/startup-events/AdminStartupEvents.tsx`
- Single-page event editor in `src/features/startup-events/EventWizard.tsx`
- Tenant/Owner discovery and registration UI in `src/features/startup-events/EventDiscovery.tsx`
- Shared Explore integration in `src/features/startup-events/EventsExplore.tsx`
- Internal/external event details, QR pass generation, calendar export and bookmark/cancellation controls
- M43 migration and PGlite frontend/database tests
- Private R2 staging/approved architecture in `startup-event-media`
- In-app and optional email delivery outbox in `startup-event-notifications`

## 3. Missing features or defects corrected
- Confirmed hosted `public.user_roles.role` values are `OWNER`, `TENANT`, and `SUPER_ADMIN`.
- M43 keeps `PG_OWNER` as the frontend/audience and notification contract, and explicitly maps `PG_OWNER` audience checks to database role `OWNER`.
- Notification target-role mapping converts database `OWNER` to notification `PG_OWNER`; `TENANT` and `SUPER_ADMIN` remain unchanged.
- Restored complete admin audience filter after an incomplete edit.
- Added media reservation validation for MIME, size, SHA-256 and caption.
- Added deduplicating/TTL-cached signed media reads to reduce repeated Edge calls.
- Added Startup Events Edge Function entries to `supabase/config.toml`.
- Extended `.env.example` for the M43 R2 buckets.
- Reworked the admin editor into one compact, grouped form with an allowlisted overview formatter, optional organizer/contact/community information, and source-verification attestation.
- Added shared discovery/admin event cards and attendee details with readable event/availability states, external ticket-price wording, organizer/speaker/agenda/FAQ sections, and Google Maps directions without requesting location access.
- External registration availability now supports explicit OPEN, OPENS_SOON, CLOSED, SOLD_OUT, and UNKNOWN states independently of internal registration dates. Unknown external dates no longer make an event appear not yet open.
- External events continue to use their official ticket/registration website for both free and paid events. PG Buddy events remain free and the database validation blocks publication/scheduling when a PG Buddy event has a nonzero price.
- Added an incremental M45 migration for structured optional content, Google Maps URL validation, external availability, and database-authoritative source verification metadata. It does not alter notification constraints, role constraints, or existing data.

## 4. Additional functionality completed
No new module was created. Existing M43 code was repaired and the local admin/discovery/detail experience was completed without changing notification or media architecture.

## 5. Bugs corrected
- `PG_OWNER` audience visibility maps to hosted `OWNER` role checks.
- Waitlist promotion and cancellation promotion accept `OWNER` and `TENANT` database roles and apply the `PG_OWNER` audience mapping.
- Notification routing writes `PG_OWNER` for `OWNER`, while querying `OWNER` in `public.user_roles`.
- IST date filters use `Asia/Kolkata` boundaries for event and audit date ranges.
- Cancel now delegates to `_startup_promote_v1`; registration-disabled and pre-opening states prevent promotion.
- `startup_event_deliveries` adds `lifecycle_id` and uniqueness is `(event_id,user_id,kind,lifecycle_id)`.
- Re-registration and cancellation generate distinct lifecycle receipts while retries of the same operation remain deduplicated.
- `_startup_notify_v1` uses a lifecycle-specific app-notification title and the existing `(user_id,target_role,title,reference_type,reference_id)` app notification index.
- Notification titles are human-readable and never include lifecycle UUIDs or timestamps.
- `_startup_promote_v1` is restricted to free `PG_BUDDY` events and deterministic role eligibility.
- Paid `PG_BUDDY` save/publish/schedule operations are rejected; external free and paid events remain official-link registrations.
- Manual feature/unfeature remains available for both event sources.
- Analytics uses Asia/Kolkata as the primary-key day and UI labels describe daily unique authenticated views/clicks.
- Media reservation, repeated REMOVE, cleanup state, and approved/staging reconciliation defects are corrected in migration and Edge source.
- Added `20270110000000_fix_startup_media_cleanup_alias.sql`, an idempotent exact-match correction for the `_startup_media_service_v1` CLEANUP update alias.
- Reviewed the rest of `_startup_media_service_v1`; no additional SQL table alias conflicts with its PL/pgSQL record variable `m` were found.
- Signed-read deduplication and 50-second cache for 60-second URLs.
- M43 media reservation can no longer accept out-of-contract values when called directly.

## 6. Exact frontend files created or modified
- `src/features/startup-events/AdminStartupEvents.tsx`
- `src/features/startup-events/EventWizard.tsx`
- `src/features/startup-events/EventCard.tsx`
- `src/features/startup-events/RichOverview.tsx`
- `src/features/startup-events/EventDetails.tsx`
- `src/features/startup-events/eventModel.ts`
- `src/features/startup-events/EventDiscovery.tsx`
- `src/features/startup-events/events.css`
- `src/features/startup-events/EventMedia.tsx`
- Existing route/API/discovery integration is in `src/App.tsx`, `src/features/startup-events/eventApi.ts`, `src/features/startup-events/EventDiscovery.tsx`, `src/features/startup-events/EventsExplore.tsx`, `src/pages/shared/ConnectEventsPage.tsx`, and the dashboard quick-link registries.

## 7. Exact backend files created or modified
- `supabase/migrations/20270109000000_startup_events_management.sql`
- `supabase/functions/startup-event-media/index.ts`
- `supabase/functions/startup-event-notifications/index.ts`
- `supabase/migrations/20270110000000_fix_startup_media_cleanup_alias.sql`
- `supabase/migrations/20270111000000_startup_event_content_and_availability.sql` (new, local only; not deployed)
- `supabase/manual/verify_m43_hosted_schema.sql` (read-only checks added for M45; not executed)
- `tests/startup-events.database.test.ts`
- `tests/startup-events.test.ts`
- `supabase/config.toml`
- `.env.example`

## 8. Migration filename
Original M43 migration: `supabase/migrations/20270109000000_startup_events_management.sql` (reported deployed by the user; do not reapply or edit).

Separate cleanup alias correction: `supabase/migrations/20270110000000_fix_startup_media_cleanup_alias.sql`. This uses `pg_get_functiondef` to replace exactly one known-old fragment, no-ops when the corrected fragment is already present, and raises on missing or unexpected function text. PostgreSQL `CREATE OR REPLACE` preserves the existing function owner/ACL; the local regression also verifies SECURITY DEFINER, search path, and ACL values remain unchanged. The corrective migration was not executed against the hosted database.

Local M45 extension: `supabase/migrations/20270111000000_startup_event_content_and_availability.sql`. It replaces validation, availability, discovery-price filtering, and external-click routing; adds a trigger for server-authoritative external-source verification metadata; and adds a private Google Maps URL validator. External dates are independently optional and never inferred from internal placeholder dates. It preserves optional event summaries and derives them in the editor, supports paid external events with unknown prices, and lets UNKNOWN availability link to the official event page. It does not update event rows, change shared role/notification constraints, or modify the deployed M43/alias-fix files. It has only been applied in the local PGlite test. Hosted migration history remains unreconciled; this migration is not deployed and must not be run without fresh history reconciliation and explicit staging approval.

The read-only `supabase/manual/verify_m45_startup_events_predeploy.sql` contains focused schema, function, trigger, permission, and compatibility checks. It was not executed against hosted Supabase.

## 9. Database tables and indexes
Tables: `startup_events`, `startup_event_registrations`, `startup_event_bookmarks`, `startup_event_audit_events`, `startup_event_analytics`, `startup_event_preferences`, `startup_event_media`, `startup_event_rate_limits`, `startup_event_deliveries`.

Indexes cover discovery, location, source/category, registrations, bookmarks, audit history, media cleanup, and notification queueing. All M43 tables are RPC-only and RLS-enabled in the migration.

## 10. Complete RPC list
Public: `startup_events_list_v1`, `startup_event_detail_v1`, `admin_startup_event_save_v1`, `admin_startup_event_action_v1`, `startup_event_register_v1`, `startup_event_cancel_registration_v1`, `startup_event_bookmark_v1`, `startup_event_track_v1`, `startup_event_preferences_v1`, `startup_event_preferences_get_v1`, `admin_startup_participants_v1`, `admin_startup_checkin_v1`, `admin_startup_summary_v1`, `admin_startup_history_v1`, `admin_startup_breakdown_v1`, `startup_event_media_list_v1`.

Internal/service RPCs: `_startup_actor_v1`, `_startup_visible_v1`, `_startup_validate_v1`, `_startup_notify_v1`, `_startup_promote_v1`, `_startup_notifications_prepare_v1`, `_startup_email_claim_v1`, `_startup_email_complete_v1`, `_startup_media_service_v1`, `_startup_rate_v1`.

## 11. Frontend-to-RPC signature mapping
Exact mappings are implemented in `src/features/startup-events/eventApi.ts` and `EventMedia.tsx`. The migration and API args use the same `p_...` named keys. Any hosted `PGRST202` or overload ambiguity must be resolved by schema verification and a PostgREST reload, not by creating overloads.

## 12. RLS and authorization
M43 direct table access is revoked. Public functions are revoked and authenticated-facing functions granted explicitly. Admin operations depend on `_property_review_require_admin_v1` for active AAL2 `SUPER_ADMIN` authorization. Participant contact data is only returned by admin participant RPCs. Meeting URLs are only returned to admins or confirmed, un-cancelled participants.

## 13-16. Routes and integrations
- Admin route: `/admin/startup-events`
- Tenant route: `/tenant/events`
- Owner route: `/owner/events`
- Tenant Explore: `/tenant/explore?tab=events`
- Owner Explore: `/owner/explore?tab=events`
- Admin/tenant/owner quick links reuse existing dashboard registries and route definitions.

## 17-18. Concurrency and QR
Event locks and PostgreSQL advisory locks protect save/registration mutations. Confirmed capacity and waitlist promotion are database-side. QR payloads contain event ID and UUID pass token, not personal fields. QR/manual check-in requires Super Admin AAL2 and identity confirmation; cancelled/waitlisted registrations are denied and duplicate check-in is idempotent.

## 19. R2 architecture
Required private staging and approved buckets:
- Staging: unverified signed uploads.
- Approved: verified event media copied by the Edge Function, private and read by short-lived signed URLs.

The implementation validates MIME and image dimensions, 1–5 MB size, SHA-256, signed upload expiry, finalization lease and cleanup leases. Upload URLs expire no later than their database reservation; read URLs expire in 60 seconds. Each media file is requested once per cache/dedup window in the UI.

The local hotfix fixes the CLEANUP statement's table alias from `m` to `sm`, avoiding collision with the PL/pgSQL record variable `m`. Other statements in this function were inspected; no similar alias collision was found.

## 20. Notification architecture
`app_notifications` remains the in-app infrastructure. `startup_event_deliveries` is an outbox/deduplication layer. Resend is optional and disabled unless `STARTUP_EVENT_EMAIL_ENABLED=true` and valid secrets exist. No real email should be sent during local verification.

## 21. Targeted test results
- `npx tsx tests/startup-events.test.ts` passed, including map URL validation, manual external availability, verification requirements, free/paid labels, and overview sanitizer fallback.
- `npx tsx tests/startup-events.database.test.ts` passed with the alias hotfix applied twice and the new M45 migration loaded locally. It covers external source verification persistence/re-verification, unknown external registration dates, optional structured content, invalid map/markup rejection, and prior M43 lifecycle/security regressions.
- The test confirms the old fragment is replaced, the corrected fragment is present, and SECURITY DEFINER, function search path, and ACL are unchanged.
- The test invokes `_startup_media_service_v1` CLEANUP and CLEANED locally; the cleanup batch is claimed once and a repeated claim returns no rows.
- `npm run lint` was attempted. It still fails on existing errors in unrelated modules (`PGFinderContext`, checkout, expenses, properties, rent, and owner reports); no Startup Events TypeScript errors remain.
- `git diff --check` across the full worktree reports trailing whitespace in unrelated pre-existing demo data edits. M43-scoped checks are recorded after final verification.
- These are targeted local regressions, not hosted SQL or R2 validation. No hosted SQL, build, Edge deploy, or real-email action occurred.

## 22. Existing unrelated errors
Not independently retested. The worktree contains unrelated pre-existing edits and potentially existing TypeScript errors outside M43.

## 23-27. Limitations and requirements
No hosted SQL, migration deployment, Edge deployment, secret/Vault/R2 changes, cron changes or load testing were performed in this task. The M43 migration and related hosted services are reported deployed by the user, including scheduled execution verification. The new M45 migration is local only. Actual media deletion and notification delivery with real records remain untested. Email remains disabled.

Residual media limitation: SQL leases cannot prove that an external R2 PUT or DELETE completed successfully. Ambiguous finalization is reconciled against current database state, and cleanup retries eligible records; a very late R2 completion after a record is marked `DELETED` may still require operator reconciliation.

## Latest focused M45 correction
- External verification is NULL-safe and backend-authoritative; unverified drafts save, while publish/schedule requires trusted verification, and duplicates become unverified drafts.
- Optional external registration dates are independent of internal placeholder dates. OPEN and UNKNOWN external actions route to the official website; no internal registration is created.
- Paid external events with unknown exact prices remain in the Paid filter and display “Check Official Website for Pricing.” The editor derives its summary from the overview and uses one official event/registration URL.
- Updated only the existing M45 migration, directly related Startup Events UI/model/tests, this report, and the deployment guide. The focused read-only SQL is `supabase/manual/verify_m45_startup_events_predeploy.sql`.
- Targeted local tests passed: `npx tsx tests/startup-events.test.ts` and `npx tsx tests/startup-events.database.test.ts`. No hosted SQL, deployment, full build, or project-wide lint was run. M45 remains local and pending manual review.
