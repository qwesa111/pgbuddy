# Simplified stay-type conversion

This is the replacement for the undeployed M56/M61 conversion design. The old migration IDs remain no-op supersession markers; the replacement is [20270129000000_simplified_stay_type_conversion.sql](../supabase/migrations/20270129000000_simplified_stay_type_conversion.sql).

## Data and execution model

- `tenant_stay_conversion_requests` is the only conversion table. It stores old and proposed rent/billing terms, financial preview and settlement snapshots, tenant approval, execution details, and conversion history.
- The active `tenant_stays` row and its existing `tenant_billing_agreements` row are updated in place. Their IDs and `UNIQUE(stay_id)` remain unchanged. No conversion-events table or second agreement is introduced.
- Owner requests do not change the active rent. Tenant acceptance approves the immutable proposal version. Acceptance effective today executes transactionally; future acceptance retains existing terms until the scheduled execution date.
- Execution settles eligible prior invoices, creates the new invoice on the same agreement, and records billing events/notifications. Payments and allocations are never rewritten. If allocated payments exceed the revised charge or the financial snapshot changed, execution blocks without changing active terms.
- `stay_type_effective_date` anchors a converted daily segment while preserving the original joining date. `collection_day` is separate from the monthly billing-period anchor.

## Application and SQL files

- The existing owner and tenant request surfaces reuse [StayTypeConversion.tsx](../src/features/rent/StayTypeConversion.tsx) and the rent RPC contracts in [rentApi.ts](../src/features/rent/rentApi.ts).
- The standalone hosted installer is [02_install.sql](../supabase/manual/stay_conversion_simplified/02_install.sql). It does not require installing the superseded M56/M61 SQL.
- The separate pg_cron setup is [03_install_scheduler.sql](../supabase/manual/stay_conversion_simplified/03_install_scheduler.sql).
- [verify_stay_conversion_readonly.sql](../supabase/manual/verify_stay_conversion_readonly.sql) contains read-only contract and financial checks.
- The former hosted installer and scheduler paths are retired with explicit instructions to use the simplified files.

## Validation and deployment

Run the focused local database contract test with:

```powershell
node --import tsx tests/stay-conversion-settlement.database.test.ts
```

This exercises both conversion directions, same-agreement identity, immediate and scheduled execution, financial settlement, invoice-change consent, payment preservation, and converted daily checkout terms in local PGlite. It does not validate hosted SQL, pg_cron, production RLS, the full M60 transfer workflow, or multi-session concurrency.

Do not deploy or run hosted SQL until migration history is freshly reconciled and staging is explicitly approved. M56/M61 are reported undeployed; M16/M17 are reported applied by the user. Those hosted facts have not been independently verified here.

## M60 transfer compatibility

The simplified migration patches the existing M60 quote, execute, and transfer helpers to pass `COALESCE(stay_type_effective_date, joining_date)` into `_tenant_terms`. Joining date and duration remain unchanged; transfer terms retain the converted checkout origin, while existing agreement collection and billing fields are not reset. The local test verifies patched call sites and checkout calculation, but full M60 transfer execution remains a staging verification gate.
