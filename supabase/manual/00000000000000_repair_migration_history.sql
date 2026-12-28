-- Migration history repair.
-- The supabase_migrations schema and schema_migrations table do not exist on hosted
-- because M1-M4 were applied manually through the SQL Editor before the Supabase CLI
-- was linked. This file creates the tracking infrastructure and marks those four
-- migrations as applied so that `supabase migration list --linked` reports them
-- correctly and does not attempt to re-run them.
--
-- Run once via:
--   supabase db query --linked --file supabase/migrations/00000000000000_repair_migration_history.sql
--
-- Verify with:
--   supabase migration list --linked
--
-- Do NOT run this file more than once. The ON CONFLICT DO NOTHING clause makes it
-- safe to re-run, but it should not be necessary.

create schema if not exists supabase_migrations;

create table if not exists supabase_migrations.schema_migrations (
  version text primary key,
  statements text[],
  name text
);

insert into supabase_migrations.schema_migrations (version, name)
values
  ('20261211000000', 'phase1_authentication'),
  ('20261211160000', 'phase2_property_registration'),
  ('20261211170000', 'owner_property_draft_autosave'),
  ('20261211180000', 'property_photo_capacity_and_idempotency')
on conflict (version) do nothing;
