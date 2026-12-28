# Reviews and Ratings — Expected Local Schema (M40)

> **Not hosted-verified.** This document describes the intended schema in the local M40 migration only. It is not a report of deployed Supabase objects. The migration has not been executed.

Migration source: [`migrations/20270106000000_reviews_and_ratings_management.sql`](./migrations/20270106000000_reviews_and_ratings_management.sql)

## New tables

| Table | Expected purpose and principal columns |
| --- | --- |
| `public.property_reviews` | One active review per tenant/property. `id`, `property_id`, `tenant_user_id`, `verified_stay_id`, `overall_rating`, `title`, `review_text`, `is_anonymous`, `publication_status`, idempotency `request_key` and `last_payload_hash`, revision/timestamps and `deleted_at`. Property, profile and stay references preserve the existing property/stay lifecycle. |
| `public.property_review_category_ratings` | Per-review normalized category scores; composite primary key `(review_id, category_code)`, rating 1–5. |
| `public.property_review_media` | Private review-image reservation and verified-object metadata: nullable review/creator links use `ON DELETE SET NULL` so permanent property/review/account deletion preserves the bucket and object keys until cleanup. Includes MIME type, size, checksum, sort order, upload/moderation states, a tokenized 10-minute finalization lease, staging-cleanup completion and tokenized cleanup lease/completion timestamps. Expired finalizations and abandoned staging objects are reclaimed; verified final objects are not deleted by staging-only cleanup. |
| `public.property_review_responses` | One current response per review, with owner, response text, review revision, publication state and soft-delete timestamps. A partial unique index permits a replacement response after soft deletion. |
| `public.property_review_helpful_votes` | One vote per `(review_id, voter_user_id)`. |
| `public.property_review_reports` | Review/response report reason, optional explanation, stable `target_type`/`target_id`, open/resolved state, reviewer, resolution reason and timestamps. Review, response, reporter and reviewer references are nulled on deletion so report and moderation history survive without retaining deleted account identities. A resolved report requires `resolved_at` but does not require the moderator profile to remain. |
| `public.property_review_audit_events` | Immutable review/response/moderation event metadata, actor, old/new JSON summaries, optional reason and timestamp. Foreign-key reference nulling is permitted only when a referenced review/profile is deleted; event payload edits/deletes are rejected. |

All seven tables have RLS enabled. `anon` and `authenticated` receive no direct table grants. `service_role` receives table access for server-mediated operations. Application reads and writes go through the granted RPCs.

## New indexes

- `property_reviews_one_active_per_tenant_property`
- `property_reviews_public_property_page`
- `property_reviews_public_property_rating_page`
- `property_reviews_author_page`
- `property_reviews_moderation_page`
- `property_review_category_ratings_code_rating`
- `property_review_media_review_order`
- `property_review_media_cleanup`
- `property_review_media_finalization_expiry`
- `property_review_responses_one_active_per_review`
- `property_review_responses_owner_page`
- `property_review_helpful_votes_voter`
- `property_review_reports_one_open_target_per_reporter`
- `property_review_reports_queue`
- `property_review_reports_open_review`
- `property_review_audit_review_page`
- `property_review_audit_event_page`

## RPC groups

### Internal helpers

`_property_review_audit_immutable_v1`, `_property_review_check_stay_v1`, `_property_review_active_actor_v1`, `_property_review_require_admin_v1`, `_property_review_summary_v1`, `_property_review_validate_filters_v1`, `_property_review_matches_filters_v1`, `_tenant_review_save_v1`, `_property_review_owner_check_v1`, `_property_review_media_reserve_v1`, `_property_review_media_begin_finalize_v1`, `_property_review_media_finalize_v1`, `_property_review_media_read_v1`, `_property_review_media_staging_cleanup_complete_v1`, `_property_review_media_cleanup_v1`, `_property_review_media_cleanup_complete_v1`, and `_property_review_retention_purge_v1`.

### Tenant

`tenant_review_eligibility_v1`, `tenant_review_create_v1`, `tenant_review_update_v1`, `tenant_review_delete_v1`, `tenant_review_media_delete_v1`, `tenant_review_media_read_v1`, `tenant_my_reviews_v1`, `tenant_review_helpful_toggle_v1`, and `property_review_report_v1`.

### Owner

`owner_review_summary_v1`, `owner_reviews_list_v1`, `owner_review_details_v1`, `owner_review_response_save_v1`, and `owner_review_response_delete_v1`.

### Public

`public_property_rating_summary_v1`, `public_property_rating_summaries_v1`, `public_property_reviews_v1`, `get_public_property_listings_reviews_v1`, and `nearby_properties_reviews_v1`.

### Super Admin

`admin_review_summary_v1`, `admin_review_reports_list_v1`, `admin_review_moderate_v1`, `admin_review_report_resolve_v1`, and `admin_review_media_read_v1`.

All internal helpers and service media reservation/finalization/read/cleanup functions are revoked from application roles and granted to `service_role` only. Tenant and Owner RPCs are granted to `authenticated` and recheck active role/ownership. Public RPCs are granted to `anon, authenticated` and return only public listing content. Admin RPCs are granted to `authenticated` but independently require an active `SUPER_ADMIN` and `aal2`.

## Existing referenced structures

The migration expects the existing schema to provide:

- `properties(id, owner_id, property_code, approved_revision_id, approval_status, listing_status, publication_status, deleted_at)`
- `property_revisions(id, property_id, status, snapshot)`
- `property_locations(property_id, verification_status)`
- `tenant_stays(id, property_id, user_id, status, joining_date, actual_checkout_date, created_at)`
- `profiles(id, full_name, registration_status, account_status)`
- `user_roles(user_id, role)`
- `property_revision_photos(revision_id, photo_id, is_cover, sort_order)`
- `property_photos(id, upload_status, public_object_key, object_key, media_url)`
- `app_notifications` with the existing notification conflict key and review references.

These are source-level dependencies inferred from existing local migrations and function definitions; reconcile them against a reviewed staging schema before execution. No hosted SQL, migration execution, R2 operation, load test, or deployment is implied.
