# Copilot project instructions

- Continue the existing modular React/Vite/Supabase project; do not restart it.
- Preserve Codex and Copilot changes in the worktree.
- Read relevant source, migrations and tests before editing.
- Use incremental migrations and preserve existing data.
- Keep property RPCs transactional and server-authoritative.
- Initial Add PG registration is local-first through the final Submit action; do not reintroduce server autosave or early photo uploads without a requirements change.
- Do not remove property columns/tables based on static inspection alone; require staging data counts, dependency checks, explicit mappings, and approval.
- Preserve absent/unconfigured food settings separately from an explicit `false` across database, RPC, and frontend contracts.
- Run local lint/build/tests after code changes.
- Never claim hosted SQL, R2 or load-test validation without an executed staging check.
- Redis integration is deferred; continue with PostgreSQL, Supabase, TanStack Query and R2.
- User-supplied hosted facts: 26 tables, all with RLS, and 100 functions; M5–M15 were manually executed and all five property Edge Functions were deployed. The user also reports M16 and M17 were successfully executed and the updated database contains 26 tables. These are not independently verified here.
- Hosted migration history remains unreconciled. Do not infer M5–M15 are absent, reapply them, run hosted SQL, or deploy without explicit staging approval and fresh reconciliation.
- M16 (`20261213000000_fix_draft_v5_boolean_normalization.sql`) and M17 (`20261214000000_property_module_contracts_and_owner_pagination.sql`) are reported applied by the user. Do not rerun them; reconcile migration history before any future hosted database changes.
- Preserve unconfigured food (`food = null`) separately from configured food unavailable (`foodAvailable = false`) through snapshots, RPCs and public responses.
