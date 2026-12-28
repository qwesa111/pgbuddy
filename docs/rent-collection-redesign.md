# Rent Collection implementation report

## Result and scope

The existing live-owner RentManagementPage now has a purple Finance heading, equal segmented tabs, 60/40 property/month selectors with property codes, four pastel financial tiles, five exclusive status counters, collection progress, server-filtered search, compact tenant cards and existing bounded pagination. Mobile uses two summary columns and one card column; desktop uses four summary columns and two tenant columns. Dark equivalents, focus outlines, reduced motion, skeletons, retry states and safe-area spacing are included. The existing DashboardShell header, sidebar and bottom navigation are unchanged.

Cards show current agreed rent separately from selected-period invoice totals, payment progress, paired invoice due/deadline dates, arrears, daily chargeable days and a separate overdue-checkout warning. Existing collection, details, proof, receipt and correction workflows remain. Payment changes refresh parent summaries/cards/history and open details without reloading the browser. A pre-existing correction-result field typo was fixed in both rent screens.

Production uses existing authorized APIs, not test fixtures. Browser and SQL fixtures are confined to tests.

## Modified and added files

| File | Change |
|---|---|
| `src/features/rent/RentManagementPage.tsx` | Page redesign, Unpaid filter, property code, error/loading states, backend facets, timeline, refresh integration and return from dedicated history route |
| `src/features/rent/RentManagementPage.css` | Scoped purple/pastel layout, responsive cards, dark theme, safe area and accessibility styling |
| `src/features/rent/rentPresentation.ts` | Primary status and truthful date/countdown presentation |
| `src/features/rent/rentApi.ts` | Additive summary/card/facet TypeScript contracts |
| `src/features/rent/RentTenantDetailsPage.tsx` | External refresh support and corrected payment-response field mapping |
| `src/features/rent/TenantAvatar.tsx` | Retry signed-URL retrieval once on image failure; retain private access and initials fallback |
| `src/pages/owner/useOwnerDashboard.ts` | Preserve propertyCode from existing property summary response |
| `supabase/migrations/20270130000000_rent_collection_dashboard_read_contract.sql` | Forward-only replacement of existing read functions, with unchanged signatures and authorization |
| `tests/rent-presentation.test.ts` | Date, status, no-invoice and arrears presentation tests |
| `tests/rent-dashboard.database.test.ts` | Isolated PostgreSQL execution of the migration and financial read-contract scenarios |
| `tests/rent-dashboard.browser.test.mjs` | Isolated browser fixtures for responsive layout and interactions |
| `docs/rent-collection-redesign.md` | This report and field audit |

## Source audit and financial contract

Inspected all repository references to the rent collection functions. The latest checked-in card-row and paginated-card definitions were in `20261229000000_rent_collection_tenant_details.sql`; the latest checked-in summary definition was in `20270125000000_current_tenant_stay_rent_fields.sql`. Later conversion migrations were inspected for patches. These are source facts, not verification of deployed definitions. Hosted migration history remains unreconciled.

The existing reporting scope is ISSUED invoices whose original due date is within the selected month, with previous arrears reported separately. It is not a calendar-month cash-received metric or a requirement that billing cycles start on the first. Summary Outstanding now uses `outstanding_rent` from that same scope; cards separately expose `previous_arrears` and `total_outstanding`. Allocation aggregation still excludes reversed payments; VOID invoices remain excluded. No issuance, proration, discount, allocation, credit or checkout charging rules were changed.

Primary classification is Paid > Overdue > Due Soon (including due today, final deadline today and grace) > Partial > Unpaid. Setup-required and not-issued stays remain separate states and are never counted as Paid. Thus the five financial counters need not equal active stays when invoices are missing, and historical periods can include ended stays while Active Tenants remains the current active-stay count. Payment state and deadline state remain separate fields.

Compatibility change: existing Due/Partial/Paid/Overdue list filters and counts now use exclusive primary categories. For example, a partially paid overdue stay appears in Overdue, while its card still says partially paid in the deadline message. `status_contract_version: 1` identifies the new summary semantics. Older backend responses show unavailable counts instead of fabricated zeroes.

For multiple unpaid invoices, the displayed due date and final deadline now come from one invoice: earliest final deadline, then due date, then ID. `deadline_invoice_number` identifies it. This avoids pairing unrelated minimum dates. Existing aggregate amounts remain unchanged.

## Database field audit

Available means available in the pre-change checked-in read contract, not independently verified hosted availability. Related fields are grouped below.

| Required UI field | Existing database source | Existing RPC field / resulting mapping | Already available? | Frontend mapping change? | Backend change? |
|---|---|---|---|---|---|
| Property ID/name/code | properties.id/property_name/property_code | owner property summaries id/propertyName/propertyCode | Yes | Carry code through DashboardProperty | No |
| Selected period | Selected month and RPC input | period_start/period_end | Yes | Retain month across history return | No |
| Issued rent | tenant_rent_invoices, ISSUED, due-date scope | expected_rent / period_rent | Yes | Four-tile display | No |
| Collected rent | tenant_payment_allocations joined to nonreversed tenant_rent_payments | allocated_rent / period_paid | Yes | Four-tile display | No |
| Outstanding rent | Issued invoice balances in selected scope | outstanding_rent / period_outstanding | Yes | Replace all-period total in summary tile | No |
| Collection percentage | Same-scope issued and allocated sums | collection_percentage | Yes | Progress and collected tile | No |
| Active tenant count | tenant_stays.property_id/status=ACTIVE | active_tenant_count | No | New tile | Yes, independent current active count |
| Paid/Due/Overdue/Partial/Unpaid counts | Existing card-row payment and deadline states | *_tenant_count; unpaid_tenant_count added | Partial; Unpaid absent, others overlapping | Five buttons | Yes, exclusive precedence |
| Missing invoices | Invoice existence and billing agreement existence | billing_state, payment_state; not_invoiced_tenant_count added | Row state yes | Truthful Not issued label | Add summary count |
| Total matching rows | Authorized, searched/filtered card rows | cards.total | Yes | Existing pagination retained | Bed search and primary filters extended |
| Stay/onboarding/property identity | tenant_stays and tenant_onboardings | stay_id/onboarding_id/property_id | Yes | Retained | No; null user_id not excluded |
| Tenant name | Existing tenant_onboardings identity resolution | tenant_name | Yes | Larger card identity | No account matching added |
| Tenant photo | tenant_media PHOTO/VERIFIED, private signed URL function | photo_media_id | Yes | Existing avatar plus one retry | No public objects or permanent URLs |
| Room/bed/floor | current tenant_bed_assignments plus property_beds/rooms/floors | room_id/room_number/bed_id/bed_code/bed_label/floor_id/floor_name | Yes | Prefer bed_code | No identity join changes |
| Room/floor filter options | Same authorized row relation, distinct room/floor labels | facets.rooms/floors | Previously only visible-page frontend options | Consume server facets | Yes; before list pagination |
| Stay type/status | tenant_stays current fields | stay_type/stay_status | Yes | Stay pill, checkout guard | No |
| Current agreed/base rent/discount | tenant_stays | agreed_rent/base_rent/discount | Yes | Reuse CurrentRentDisplay | No |
| Joining/effective stay date | tenant_stays.joining_date/stay_type_effective_date | joining_date; stay_type_effective_date added | Effective date absent | Exposed optional contract | Yes; daily elapsed days use effective segment |
| Planned/actual checkout/ended date | tenant_stays | planned_checkout/ended_at; actual_checkout_date added | Actual checkout absent | Contract preserved/additive | Yes, expose actual date |
| Invoice identity and period | tenant_rent_invoices | invoice_id/invoice_number/period_start/period_end | Yes | Show invoice identity for daily chargeable days | No |
| Chargeable days/actual invoice amount | tenant_rent_invoices | chargeable_days/invoice_amount; period_rent is aggregate | Yes | Daily invoice-days note; aggregate financial row | No |
| Previous arrears/total collectible | Existing arrears/collectible CTEs | previous_arrears/total_outstanding/unpaid_invoice_ids | Yes | Independent arrears line; retain collection action | No |
| Original due date/final deadline | Actual issued invoice fields | original_due_date/final_payment_deadline, oldest_unpaid_due/oldest_unpaid_deadline | Yes | Three-column timeline | Pair unpaid dates from one relevant invoice |
| Deadline invoice reference | tenant_rent_invoices.invoice_number | deadline_invoice_number | No | Display relevant invoice reference | Yes |
| Last payment date | Nonreversed tenant_rent_payments for the stay | last_payment_date | Yes | Label Last payment, not Paid on | No |
| Fully-paid date / on-time or late settlement | Would require reliable invoice-specific settlement event | Not provided reliably by current contract | No | Deliberately use Last payment fallback | No inferred settlement or lateness claim |
| Due-soon threshold | property_billing_settings.due_soon_days | Used internally already; due_soon_days exposed | Internal only | No hardcoded UI threshold | Add response field |
| Days until due / grace remaining / overdue days | Server Asia/Kolkata business date and invoice dates | as_of_date/days_until_due/grace_days_remaining/overdue_days | Yes | Human-readable countdown | Uses paired relevant dates |
| Payment state / deadline state | Existing authoritative aggregates | payment_state/deadline_state | Yes | Keep payment progress independent from urgency | Add primary_status without removing either |
| Checkout overdue days | Planned checkout versus server business date | checkout_overdue_days | Yes | Independent warning only for active daily stays | No extra rent generated |
| Rent covered until | Existing settled-invoice coverage logic | rent_covered_until | Yes | Existing details retained | No |
| Can collect / permissions | Existing outstanding IDs, billing initialization and owner-authorized payment RPCs | total_outstanding/unpaid_invoice_ids/billing_state plus existing handler | Equivalent existing fields | Paid disabled only with no collectible outstanding | No frontend authorization substitute |
| Billing model, anchor, grace and policies | tenant_billing_agreements/property_billing_settings | Existing agreement fields/details billing_settings | Yes | Preserve existing dialogs | No billing-policy changes |

Profile user ID and assignment ID are not needed to render this card and are not fetched by new per-card queries. Existing identity, historical assignment selection and null-user stays are retained. The existing photo service signs one media reference at a time; no new database query or public/batch media endpoint was introduced.

## Backend and manual actions

This is **not frontend-only**. Full status/count/search/facet behavior needs the SQL migration:

`supabase/migrations/20270130000000_rent_collection_dashboard_read_contract.sql`

That file contains the complete SQL to review and execute manually. It replaces only `_rent_collection_card_rows_v1`, `rent_collection_summary_v2` and `rent_collection_cards_v2`. It keeps SECURITY DEFINER, empty search_path, owner authorization, argument signatures, internal-helper revocation and authenticated public-RPC grants. It adds no tables or dynamic-value columns.

1. Reconcile hosted migration history and compare current deployed definitions with the checked-in functions. Do not reapply M5-M17 or infer missing hosted migrations.
2. After explicit staging approval, manually execute the new migration file against staging. Do not overwrite differing deployed function customizations without reconciling them first.
3. Verify real owner/property authorization, payment collection/proof/receipt/correction, checked-out payment history, media expiry and multi-invoice cards on staging.
4. Publish the frontend through the existing deployment process after staging acceptance.

No Edge Function deployment, environment variable changes, Redis, schema dump or historical financial-data changes are required. Nothing was deployed or executed against hosted Supabase.

## Verification

- `npx tsx tests/rent-presentation.test.ts`: passed; payment/deadline precedence, partial overdue, due today, grace/final deadline, missing invoices, paid checkout independence, prior arrears and date-only formatting.
- `npx tsx tests/rent-dashboard.database.test.ts`: passed in isolated PGlite PostgreSQL. Executes the actual new read functions against a minimal schema fixture. Covers daily paid/monthly unpaid/partial, due today/grace/final deadline, configured due threshold, overdue checkout, reversed/replacement allocations, VOID invoices, independent active counts, historical ended stays, paired multi-invoice deadlines and arrears, zero-issued month, bed search, pagination, facets and denial when the authorization helper rejects access. The fixture authorization helper is a test stub, not a hosted RLS verification.
- `node tests/rent-dashboard.browser.test.mjs`: passed using an isolated Vite server and headless Chrome, blocking external requests. Checked 360/375/390/412/430/900/1280px in light/dark themes, four tiles, five counters on one row, page overflow and bottom padding, status clearing, pagination reset, property/month changes, search empty state and API failure without fake successful totals. This is fixture-browser verification, not live authenticated browser verification.
- `npm run build`: passed; existing large-chunk warning remains.
- `npm run lint`: blocked by 11 TypeScript errors in untouched checkout, expenses, notifications, property pages and referrals. No errors reported in modified rent files after fixing the correction field mapping.
- `git -c core.whitespace=cr-at-eol diff --check`: passed. The override recognizes the repository's existing CRLF rent files; their line endings were preserved.

Remaining staging work: actual signed media, real full/partial collections and corrections, receipt generation, and current hosted definitions were not exercised. Existing shell bottom navigation was preserved by source inspection; the isolated browser geometry test covers page safe padding, not the entire authenticated shell.
