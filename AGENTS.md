# PG Buddy agent guidance

- Preserve existing working authentication, property registration, media and cache behavior.
- Do not edit already-applied migrations; add timestamped incremental migrations.
- Keep database authorization in PostgreSQL/RLS/RPCs; frontend role checks are not authorization.
- Use `npm run lint`, `npm run build`, focused `tsx` tests and `git diff --check`.
- Do not deploy hosted migrations, Edge Functions or load tests without explicit staging approval.
- Keep private R2 staging and approved public media buckets separate.
- Prefer summary-first RPCs and bounded pagination.
- Keep initial Add PG registration local-first until explicit final submission; do not reintroduce server autosave or early photo uploads without a requirements change.
- Treat the property cleanup audit as source-level only. Do not remove columns/tables or claim data mappings are safe without staging counts, dependency checks, and explicit approval.
- Preserve the distinction between absent/unconfigured food settings and an explicit `false` when changing database or API semantics.
- Redis integration is deferred until measured usage justifies it; do not add Redis dependencies or infrastructure.
- User-supplied hosted facts: 26 tables, all with RLS, and 100 functions; M5–M15 were manually executed and all five property Edge Functions were deployed. The user also reports M16 and M17 were successfully executed and the updated database contains 26 tables. These are not independently verified here.
- Hosted migration history remains unreconciled. Never infer M5–M15 are missing, reapply them, run hosted SQL, or deploy without explicit staging approval and a fresh reconciliation.
- M16 (`20261213000000_fix_draft_v5_boolean_normalization.sql`) and M17 (`20261214000000_property_module_contracts_and_owner_pagination.sql`) are reported applied by the user. Do not rerun them; reconcile migration history before any future hosted database changes.
- Preserve `food = null` (unconfigured) separately from a configured `{ foodAvailable: false }` in database snapshots, RPC responses and UI state.
