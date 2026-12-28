# Owner tenant management redesign

Implemented in the existing application. No hosted SQL, migrations, RPC definitions, RLS, Edge Functions, deployments, APK rebuilds, billing rules, or dependencies were changed. Existing unrelated working-tree changes were left intact.

## Files changed

Paths are relative to `C:\Users\vishn\Desktop\Frelance\personal\pg_project\Pg_All_Updated-main\Pg_All_Updated-main`.

- `src/features/onboarding/OwnerTenantManagement.tsx`: listing, filters, identity/details, history, property selection and action previews.
- `src/features/onboarding/ownerTenantManagement.css`: compact status colours, responsive layout, detail sections, wizard/review styling and reused animation styles.
- `src/features/onboarding/OwnerTenantActionSheet.tsx`: new read-only delete/rent/transfer previews, disabled mutation confirmations, keyboard focus containment and Escape handling.
- `src/features/onboarding/OnboardingForm.tsx`: retained five steps and validation; review sections, loading skeleton and current-step progress wording.
- `src/features/onboarding/RoomRentFields.tsx`: optional separate floor/room/bed summary rows and an explicit final-rent styling hook; no calculation changes.
- `src/features/properties/OwnerQrOnboarding.tsx`: compact photo/location cards, actual QR availability and existing QR dialog; normalize optional location values for its TypeScript contract.
- `scripts/check-owner-tenant-layout.mjs`: focused browser layout check using existing local Playwright/Chrome tools; no fabricated tenant records or hosted calls.
- `docs/owner-tenant-ui-redesign.md`: this report.

## Screens and behavior

| Area | Result |
| --- | --- |
| Joining Requests | Equal-width QR/Add actions, scrollable count filters, compact search/filter sheet, status-coloured cards, wrapping names, outlined actions and separate request/stay statuses. |
| Tenant Details | Identity with three compact facts; mint Overview, blue Room & Rent, teal Account & Transfer, purple Documents, grey Activity History. Separate allocation rows and highlighted agreed rent. |
| Add Tenant | Existing Basic Details, Room & Rent, Government ID, Tenant Photograph, Review & Submit order retained. Progress identifies the current step, not successful submission. Pastel upload/review sections and existing safe-area action bar retained. |
| Continue Draft | Existing detail read restores saved contact, terms and media state and selects the next incomplete step. No new persistence workflow. |
| Delete Draft | Only draft cards expose a preview. Confirmation is disabled because no authorized draft-delete operation was found. Nothing is deleted. |
| Edit Rent | Active approved stays expose the current rent and unavailable revised-rent sheet. Save Changes is disabled. Ended stays have no edit action. |
| Transfer | Active approved stays expose current allocation and unavailable new-allocation sheet. Confirm Transfer is disabled. No destination is selected, reserved or mutated. |
| Property QR | Actual owned approved property summaries, public verified photo where supplied, location, QR status and existing View QR dialog/actions. Missing public photos retain the fallback. |
| Search/filters | Existing property, stay type, source, joining date, status, search and bounded pagination preserved. URL filter state and return navigation retained; scroll restoration now waits for listing loading to finish. |
| History | Five newest events initially, expandable to all records returned by the existing authorized detail RPC, with readable titles/date/time. The RPC caps history at 100; this UI cannot claim a lifetime event total. |

The shared five-item Owner navigation remains Home / Properties / Tenants / Finance / Profile. Its Tenants destination remains the account-wide listing; explicit property query filters still apply. Tenant and Super Admin navigation were not changed.

Preserved routes:

- `/#/owner/tenant-onboarding`
- `/#/owner/tenant-onboarding/add`
- `/#/owner/tenant-onboarding?tab=qr`
- `/#/owner/tenant-onboarding/:onboardingId` for both details and saved drafts
- `/#/owner/dashboard` and `/#/owner/profile`

## Existing live-data contracts retained

| Data/action | Existing source |
| --- | --- |
| Listing and status counts | `tenant_onboarding_list_v1`, mode `REQUESTS`, limit 20. All/Pending/Approved/Rejected use server `counts`; Draft uses the same RPC with status `DRAFT`, limit 1, and its server `total`. No count comes from the displayed page length. Loading does not display zero. |
| Details, saved draft, document metadata, history | `tenant_onboarding_detail_v1`; limits from `tenant_onboarding_policy_v1`. |
| Owned properties | `listOwnerPropertySummaries` and its existing authorized property/QR status APIs, with bounded property pagination. No account association requirement added. |
| Draft creation/save/contact validation | `tenant_onboarding_draft_v1`, `tenant_onboarding_save_v1`, `tenant_onboarding_contact_check_v1`. |
| Available inventory and pricing | `tenant_onboarding_inventory_v1`, `tenant_onboarding_quote_v1`, existing `RoomRentFields`. |
| Submit/approve/reject | `tenant_onboarding_submit_v1`, `tenant_onboarding_allocate_v1`, `tenant_onboarding_review_v1` and existing ApprovalPanel. |
| Private media | Existing `TenantMediaFields` and `SecureMediaButton`: upload/confirm APIs unchanged; `tenant-media-read-url` requested only after Secure View. No automatic tenant photo or document fetches were added. Uploaded status is not government verification. |
| Refresh | Existing `refreshOnboarding()` invalidation and `tenant-allocation-updated` event retained for successful supported operations. No polling/subscriptions added. |
| Notifications/theme | Existing DashboardShell notification state/unread count and animated theme controls retained. |

## Missing backend dependencies

These are source-level findings, not claims about the hosted schema or deployment state.

1. **Delete draft:** no owner-authorized draft deletion API found. Required operation must lock/recheck ownership and DRAFT status, handle `tenant_onboardings`, `tenant_media`, `tenant_onboarding_events` and retention/private-media cleanup safely. `tenant_onboarding_review_v1` is not a delete API, and media cleanup is not authority to delete the onboarding record.
2. **Rent revision:** `rent_billing_agreement_initialize_v1` and `rent_billing_agreement_preview_v1` exist, but no authorized effective-date revision API was found. A revision contract must preserve `tenant_billing_agreements`, `tenant_rent_invoices`, `tenant_rent_payments`, `tenant_payment_allocations`, `tenant_billing_events` and stay terms, using existing daily/monthly rules. Initialization is not used to overwrite an agreement.
3. **Transfer:** no owner-authorized atomic transfer API found. Required operation must validate active `tenant_stays`, lock eligible inventory, release/assign `tenant_bed_assignments` atomically, prevent double allocation, preserve one-active-stay constraints, rent/deposit/payment history and audit events. `tenant_onboarding_allocate_v1` creates onboarding allocations and is not used as a transfer workaround.
4. **Complete lifetime history:** the detail RPC exposes at most 100 events and no independent lifetime count/paginated history contract. The expansion accurately describes returned records.
5. **Rejection details on listing cards:** the listing response does not include `rejection_reason`; the actual rejection reason remains available on Tenant Details. No additional per-card private detail reads were introduced.

## Animations and mobile checks

Reused `HomeEntranceContext`, `HomeSection`, `HomeText` from `src/pages/tenant/tenantHomeMotion.tsx`, existing reveal keyframes from `src/pages/tenant/tenantHome.css`, and `SplitBlurText`, `AnimatedProgressBar`, `Skeleton` from `src/components/ui/AnimationAndSkeleton.tsx` with shared styles in `src/index.css`. No animation library was installed. Viewport replay does not fetch data. Reduced-motion and focus visibility are respected.

Changes include constrained grid tracks, `min-width: 0`, wrapping names, 44px actions, equal-width primary buttons, intentional status-row scrolling, compact mobile facts and existing safe-area navigation/action bars. The 320px overflow found during checking was fixed.

Validation:

- `node scripts/check-owner-tenant-layout.mjs`: passed at 320, 360, 375, 390, 393, 412, 430, 768 and 1280px, light/dark. Checked listing loading/error shell, filters, equal primary action widths, action sheets, disabled confirmations, touch targets and Escape dismissal. External network requests were blocked; no tenant fixtures were used.
- Targeted esbuild TSX/CSS syntax checks: passed for modified component/style files.
- Scoped `git diff --check`: passed. Repository-wide check reports unrelated existing whitespace issues.
- `npm run lint`: blocked by existing TypeScript errors in untouched checkout, expense, notification, property, rent and reports files. No errors were reported in the changed onboarding/QR files after the edits.
- No production build, hosted mutations, deployment or APK rebuild was run.

Remaining verification: a fresh browser session at `http://localhost:3000/#/owner/tenant-onboarding` redirected to `/#/auth`. Authenticated populated cards/details, real draft resume/save, uploads, approval/rejection, QR images and device keyboard/safe-area behavior were not exercised. The layout checks do not substitute for that signed-in verification or prove hosted API availability. Wizard transitions retain the existing HomeSection entrance behavior; a separate exit-transition choreography was not introduced.
