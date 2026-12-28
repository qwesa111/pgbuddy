# Property Database Cleanup Audit

## Executive summary

This is a source-level audit of M1–M15, the M16 correction, the M17 property-module contracts, RPC callers, and the five property Edge Functions. It is not a live-schema or data audit. The latest hosted inspection supplied for this work recorded 26 public tables (all 26 with RLS enabled) and 100 functions; M5–M15 were manually executed, and all five property Edge Functions were deployed successfully. This was not rechecked during this task.

**Recommendation: NO-GO for destructive cleanup.** The user reports M16 (`20261213000000_fix_draft_v5_boolean_normalization.sql`) and M17 (`20261214000000_property_module_contracts_and_owner_pagination.sql`) were successfully executed in hosted Supabase and that the updated database contains 26 tables; this was not independently rechecked. Migration history remains unreconciled. Do not rerun M16/M17 or infer M5–M15 are missing. Keep candidate columns and tables pending manual application testing, staging dependency checks, explicit mappings, and approval.

### Phase 3 M24-M26 source correction

- M24 snapshot compatibility now preserves explicit JSON null and false values through key-existence checks.
- M24/M26 revision saves accept an optional expected revision timestamp alongside the UUID to reject stale same-draft overwrites.
- M26 routes FOOD through one authoritative validator and adapts only null unavailable-food enum fields for the existing M22 activation normalizer.
- M26 strengthens floor, room, sharing and bed consistency guards and makes v1 public inventory a wrapper over v2.
- M26 leaves existing RESERVED rows untouched with a `NOT VALID` constraint; new/updated RESERVED values are rejected.
- No destructive cleanup or hosted SQL was performed.

## Current implementation contracts

- Initial Add PG sends only name, category, contact person, mobile, required location/map values, and photos at final Submit. Field recovery is owner-scoped localStorage; queued files remain in React state and must be reselected after reload. Server drafts and media recovery remain for failed final submissions.
- M16 uses JSONB extraction to preserve boolean types, maps JSON null booleans to explicit `false`, rejects omitted required full-snapshot sections, and represents unconfigured food as `food = null`. `property_food_settings.settings_configured` distinguishes this from a configured row with `food_available = false`; public RPCs expose food from the approved revision snapshot.
- M17's public contracts are `owner_list_property_summaries_v2(p_limit, p_offset, p_search, p_status, p_property_id)`, `owner_get_property_module_v1(p_property_id, p_module)`, and `owner_save_property_module_v1(p_property_id, p_module, p_expected_revision_id, p_patch)`. Save returns a revision UUID.
- Module patch shapes: `PROPERTY_SETTINGS` accepts property/contact/location/nearby fields; photos continue through `owner_update_property_photos_v3`. `FOOD` requires `{food, food_menu}` and supports `food: null` only with an empty menu. `RULES` requires `{rules}` and supports explicit null clearing. `FACILITIES` requires `{amenity_codes, amenity_settings, service_timings}`.
- Module saves lock the property, check the expected draft revision pointer and pending-review state, replace only the requested section, and retain revision/photo-publication behavior.
- M17's public food adapter treats a snapshot row with `settings_configured = false` as unconfigured, preventing compatibility-only legacy values from appearing as an advertised food configuration.
- `owner_list_property_summaries_v2` caps pages at 50; the UI requests 20 at a time. Module reads are lazy by route/section. No page fan-out is used.
- M16 removes authenticated direct execution of the security-definer food/rules payload helpers. M17 revokes authenticated direct access to old full-snapshot write/revision helpers, legacy approval RPCs, and public listing/detail v1–v3; v4 remains the public read contract. No table or column is dropped.
- The front end retains the established one-to-seven-photo rule and maximum of seven; actual R2 confirmation/publication was not exercised.

## Current schema inventory from migrations

| Area | Current source schema and lifecycle fields |
|---|---|
| `properties` | Stable `id`, `property_code`, `creation_request_id`, `owner_id`; name/category/contact/mobile/description; `accommodation_type`, `established_year`, `managed_by`, WhatsApp/contact-hour/visiting-hour fields; approval, listing and publication statuses; submission version/timestamps; soft-delete timestamp; approved/draft/pending revision pointers. |
| `property_locations` | Address/locality/PIN/landmark, latitude/longitude, GPS accuracy/source/capture time, location verification state and reviewer metadata; `building_door_number` and `road_access_type` are later additions. |
| `property_photos` | Private upload and published-object keys, media metadata, checksum, ordering/cover/status, replacement and finalization/cleanup claims, plus revision linkage. |
| Facilities | `amenities_master`, `property_amenities`, `property_amenity_settings`, `nearby_facilities_master`, `property_nearby_facilities`, and `property_service_timings`. |
| Food | `property_food_settings` (base fields plus later food-type, menu, meal-timing, packed-food and holiday additions) and `property_food_menus` (one row per property/day/meal, with dishes, description, dietary type, times and special marker). |
| Rules | `property_rules` contains access, visitor/food, smoking/alcohol/pet, quiet-hour, notice, custom JSON and later operational/financial fields. `property_custom_rules` is the later relational custom-rule table. |
| Approval/publication | `property_verification_requests`, `property_status_history`, `property_revisions`, `property_revision_photos`, `property_revision_publications`, and `property_media_rate_limits`. Revision numbers are unique per property; property pointers and submitted snapshots preserve approved/pending state. |

## Retain/remove-candidate assessment

“Remove candidate” below means proposed for a later destructive migration only after data and dependency checks; it does not mean approved for removal.

| Candidate | Source-level dependents / mapping assessment | Data status |
|---|---|---|
| `properties.accommodation_type` | Present in draft payload and property registration serialization. Keep until downstream listing/classification use is confirmed; it may be needed for future accommodation classes. | Unknown; no row counts inspected. |
| `properties.established_year`, `managed_by`, `preferred_contact_hours` | Draft RPC normalization and owner edit payload include these fields. No safe migration target is defined. | Unknown. |
| `property_locations.road_access_type` | Registration payload, location details, and draft normalizer include it. No retained table currently replaces it. | Unknown. |
| `property_food_settings.vegetarian_available`, `non_vegetarian_available` | Can map to canonical `food_type`: both -> `BOTH`, vegetarian only -> `VEGETARIAN`, non-vegetarian only -> `NON_VEGETARIAN`. Conflicts with an existing non-null `food_type` must be reported, not overwritten. | Unknown; conflict counts not collected. |
| `eggs_available`, `jain_available` | Not representable by the three-value `food_type`; do not silently fold into it or discard. | Unknown. |
| `preparation_type`, `serving_method`, `additional_servings` | No equivalent in the proposed retained food fields. Keep until an explicit replacement or reviewed loss approval exists. | Unknown. |
| `packed_breakfast`, `packed_lunch` | Not equivalent to meal availability; mapping them to breakfast/lunch would conflate packed service with meal provision. | Unknown. |
| `special_dietary_requests`, `sunday_food_available`, `public_holiday_food_available` | No retained equivalent. Keep or explicitly map to a future capability. | Unknown. |
| `menu_configuration_mode`, `meal_timing_mode` | Grouping/configuration semantics are not captured by `default_meal_timings` alone. Keep until a reviewed migration proves equivalence. | Unknown. |
| `property_food_menus.description`, `dietary_type`, `is_special` | Description and special status have no direct target. Per-meal `dietary_type` cannot be safely collapsed into property-level `food_type`. The unique `(property_id, day_of_week, meal_type)` constraint already exists. | Unknown. |
| `property_rules.quiet_hours_start/end`, `late_night_entry_policy`, `family_visitors`, `visitor_registration`, `food_delivery_allowed`, `personal_refrigerator_allowed`, `loud_music_allowed`, `room_decorations_allowed`, `personal_appliances_allowed`, `common_area_cleanliness_policy`, `waste_disposal_policy` | Several are still serialized/validated by the draft RPC and shown in the owner editor. Meaningful text can be proposed as custom rules, but that does not preserve structured behavior. Keep until callers and values are migrated. | Unknown. |
| `property_rules.custom_rules` JSONB | Duplicates `property_custom_rules`. The existing migration copies JSON array elements into generated `Rule N` titles and text descriptions. This can lose original object titles/shape and must be reconciled before dropping the JSON column. | Unknown; migration source indicates a transform, not proof of complete live migration. |
| `property_amenity_settings` | Read/written by the v4+ save chain and included in property payloads used by owner/admin/tenant pages. Retire only after values are counted/migrated and all RPC/frontend readers are removed. | Unknown. |
| `property_service_timings` service codes outside the reduced UI list | Existing rows must remain readable and preserved when saving the reduced set. Current draft RPC deletes/reinserts the full submitted list, so a narrower UI cannot safely submit partial service settings without a module-specific contract. | Unknown. |
| `property_verification_requests` | Initial submission snapshots/review history use it; it is not interchangeable with revision pointers/history. | Unknown. |
| Revision/publication tables and photo fields | Owner editing, admin review, R2 publication, unchanged-photo reuse, approved listing reads and recovery depend on these fields. | Unknown. |

No candidate has been dropped, truncated, rewritten, or “cleaned” in this work.

## Obsolete-code and cleanup inventory

The simplified initial registration payload no longer includes `accommodation_type`, `established_year`, `managed_by`, alternate/WhatsApp/contact-hours/visiting-hours fields, nearby facilities, amenities, food, rules, or service timings. This is a UI/payload scope decision, not approval to drop database fields: several remain part of approved Property Settings or retained future capabilities.

| Cleanup area | Current source-level candidates | Disposition |
|---|---|---|
| Property columns | `properties.accommodation_type`, `established_year`, `managed_by`, `preferred_contact_hours`, `property_visiting_hours`; contact extension fields not required by initial registration | Keep for now; source callers exist or a reviewed final target/mapping is not approved. |
| Location columns | `property_locations.building_door_number`, `landmark`, `road_access_type`, and GPS capture metadata | Keep location verification/map data. Confirm required fields and downstream use before proposing removal. |
| Food columns | Legacy veg/non-veg flags, eggs/Jain, preparation/serving/additional servings, packed meals, holiday flags, timing/configuration fields | Keep; several are still in the approved Food & Mess module and no lossless target is approved. |
| Rules columns/tables | Structured visitor/overnight/outside-food, quiet-hours, operational/financial fields, `custom_rules` JSONB, and `property_custom_rules` | Keep financial/room-management data and both custom-rule stores until staged mapping and caller checks prove safe retirement. |
| Facility tables | `property_amenity_settings`, `property_service_timings`, nearby-facility tables and master data | Keep; used by independent Facility/Property Settings contracts. |
| Workflow/media tables | `property_verification_requests`, `property_revisions`, `property_revision_photos`, `property_revision_publications`, photo claims, status history and rate-limit records | Retain; approval, audit, photo verification, publication, retries and recovery depend on them. |
| Legacy RPCs | `owner_save_property_draft`, v2–v5 wrappers, `_v5_legacy`, direct `owner_begin_property_revision`, `owner_save_property_revision`, old admin-approval RPCs, public listing/detail v1–v3, and food/rules payload helpers | M16/M17 revoke direct client execution where versioned contracts replace it. Functions are retained; do not drop until dependency/runtime checks and explicit approval. |
| Frontend/TypeScript | Initial wizard's old broad `PropertyDraftData` fields and validations remain shared with approved-module editing | Initial form now uses `InitialPropertyRegistrationData`. Do not remove shared module fields or validation helpers until call-site and test references are enumerated. |

These are candidates and scope boundaries, not a declaration that all listed fields are obsolete. No destructive SQL or `DROP CASCADE` is prepared.

## RPC and caller dependency map

- Initial property save: `owner_save_property_draft_v6` -> normalized `owner_save_property_draft_v5` -> legacy v5 -> v4 -> v3 -> v2/base save. The v6 path enforces owner/revision state and routes approved edits into revision snapshots.
- Initial submission/update: `submit_property_revision_v6`; initial submissions still create `property_verification_requests` snapshots, while approved updates use `property_revisions` and immutable revision photo manifests.
- Owner listing/detail: `owner_list_property_summaries_v2` is the bounded summary contract; `owner_get_property_module_v1` lazily reads approved snapshots. `owner_list_properties_v3` remains for non-module/detail history compatibility.
- Admin and public listing/detail/review RPCs consume revision snapshots, food/rules payload helpers, facility settings and approval state.
- `src/features/properties/propertyApi.ts` calls owner summary/detail/module/save/submit and media APIs. `OwnerPropertiesPage.tsx` sends narrow module patches after approval; initial registration uses a separate minimal payload. Details/admin/tenant pages consume food, rules, amenity and timing fields.
- The five Edge Functions are `property-media-upload-url`, `property-media-confirm`, `property-media-delete`, `property-media-read-url`, and `property-admin-review`. They call service RPCs for photo reservation/finalization/deletion, rate limiting, and publication. Keep the private R2 staging bucket distinct from the approved public bucket.
- The source Edge Function RPC contracts include: upload URL -> `service_reserve_property_photo_v3` / `service_reject_property_photo_v3`; confirm -> `service_begin_property_photo_finalization_v3`, `service_cancel_property_photo_finalization`, `service_confirm_property_photo_v3` (with v2 fallbacks); delete/cleanup -> `service_claim_property_photo_cleanup`, `service_release_property_photo_cleanup`, `service_complete_property_photo_cleanup`, `service_delete_property_photo_v3`; shared media authorization/rate limit -> `consume_property_media_rate_limit_v2`; Admin publication -> `service_begin_property_revision_publication`, `service_complete_property_revision_publication`, `service_get_property_revision_publication`, `service_fail_property_revision_publication`, and authenticated `admin_review_property_revision_v1`. Existing Admin pathways also call `admin_review_property` and `admin_finish_property_unpublish`.
- The original deployment-correction wrapper's `->>` conversions turned booleans into strings before legacy validation. M16 replaces that wrapper with type-preserving normalization and a configuration flag. M17 reserves full-snapshot saves for initial/pre-approval use and routes approved changes through the independent revision contract.

## Index and constraint audit

The source migration index inventory is:

- Properties: `properties_owner_created_idx`, `properties_status_submitted_idx`, `properties_city_category_idx`, `properties_one_draft_revision_idx`, `properties_one_pending_revision_idx`.
- Locations: `property_locations_city_locality_idx`, `property_locations_verification_idx`.
- Photos: `property_photos_property_sort_idx`, `property_photos_status_idx`, `property_photos_one_cover_idx`, `property_photos_unique_verified_checksum_idx`, `property_photos_upload_object_key_idx`, `property_photos_reservation_idx`, `property_photos_one_pending_replacement_idx`, `property_photos_revision_idx`.
- Review/history and normalized records: `property_verification_requests_submitted_idx`, `property_status_history_property_idx`, `property_nearby_facilities_distance_idx`, `property_custom_rules_property_order_idx`, `property_revisions_property_status_idx`, `property_revision_photos_one_cover_idx`.
- Authentication/support: `user_consents_unique_idx`, `profiles_registration_status_idx`, `profiles_account_status_idx`, `user_consents_user_id_idx`, `referral_attributions_referrer_idx`.

The migration source also defines a unique weekly-meal key, unique `(property_id, revision_number)`, and the one-cover/one-pending-replacement/one-draft/one-pending partial constraints. This is a migration-defined inventory, not proof that each index exists in the hosted database or is useful for actual query plans.

Do not add indexes based only on the proposed final schema. First compare live `pg_indexes`, `pg_constraint`, query plans and observed workload in staging; duplicate indexes add write cost and storage.

## Proposed target shape (non-destructive proposal)

Retain stable properties, location/GPS verification, photo and revision/publication workflows, amenities and nearby-facility master codes, service timings, food settings/menu, rules/custom rules, status history, media limits and verification requests. Keep `food_type` as canonical classification only after reporting conflicts against the existing veg/non-veg flags. Keep the financial and room-management fields. Keep `property_amenity_settings` and both custom-rule representations until their data and all readers/writers are reconciled. The table/column candidates above remain pending explicit approval.

M16/M17 now define module-specific contracts for approved properties. The full-snapshot legacy path remains for initial/pre-approval submissions only; do not use it for approved-property updates.

## Required read-only staging data checks

Run only after staging access is approved and a backup is verified. Record counts and conflicting values before proposing destructive DDL. For each candidate column, report both non-null count and distinct values; for boolean flags, count true/false/null. Compare `food_type` with veg/non-veg flags and compare JSON custom rules with relational custom rules by property and content. Also check every FK, trigger, policy, view, function body and index dependency before dropping a column/table. These queries were not executed here.

## Prepared change and deployment order

1. Reconcile hosted migration history and inspect the actual schema/functions/RLS in approved staging before any future hosted database change. The user reports M5–M17 were executed; never reapply them based on historical notes or an empty migration ledger.
2. Resolve local Docker image availability and validate the full chain on a fresh database and an incremental database with representative legacy data. Run SQL lint and tests for role grants, RLS, legacy RPC validation, idempotency, explicit false/unconfigured food, photo verification, and publication. M16 must precede M17.
3. Do not rerun M16 or M17. If a future change is proposed, require fresh read-only reconciliation, an approved backup, and explicit staging approval before preparing any additional migration.
4. Verify owner/admin authorization, stale revision conflicts, pending-review locks, module isolation, failed-submission recovery, photo manifest preservation, public approved snapshots, and R2 publication on staging. Confirm deployed Edge Function RPC compatibility; the previously reported successful deployments are not runtime validation.
5. Deploy the frontend only after the staging database contracts pass. Initial registration remains local-first until final Submit; owner summaries are paginated; approved modules use explicit independent Save Changes.
6. Destructive cleanup remains a separate future proposal. First collect per-column/table counts, mappings, conflicts, and all dependency/runtime checks, then obtain explicit approval. Never use `DROP CASCADE`.

M16/M17 are transactional migration files, but a post-deployment rollback must be a reviewed forward corrective migration or a verified restore plan. M16 changes schema and RPC behavior; M17 changes RPC definitions and grants. Do not reverse them with ad hoc DDL or restore the broken boolean-string behavior without assessing impact.

## Validation and release decision

- `npm run lint` (TypeScript): passed in this continuation.
- `npm run build`: passed in this continuation; Vite reports the existing 531.99 kB main-chunk advisory.
- Focused property/cache tests: 17 passed across seven selected test files in prior work; not rerun in this continuation.
- `git diff --check`: reports trailing whitespace in pre-existing worktree edits to `src/data/demoData.ts` and `src/data/onboardingDemoData.ts`; neither file was changed in this continuation.
- Touched-file trailing-whitespace check: passed. Repository-wide `git diff --check` reports existing whitespace in unrelated `src/data/demoData.ts` and `src/data/onboardingDemoData.ts`; those files were not changed.
- `supabase start`: attempted; could not pull PostgREST image `v17.1` from configured registries.
- `supabase db lint --local --schema public`: attempted; failed to connect because local PostgreSQL did not start.
- Fresh/incremental SQL, authorization/RLS, submission recovery, module-save isolation, explicit-false/unconfigured food, approved revision preservation, and R2 publication: blocked pending working local Supabase/staging environment.
- Hosted schema/data, RLS authorization, R2, browser-owner, API integration, load and publication checks: not run.

**Next:** user-led manual application testing; retain all database objects until the separate cleanup prerequisites are met.
**NO-GO:** destructive cleanup or further hosted SQL/deployment without reconciled staging evidence and explicit approval.
