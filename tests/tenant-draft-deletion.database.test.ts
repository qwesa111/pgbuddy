import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { PGlite } from '../node_modules/.m43-test-tools/node_modules/@electric-sql/pglite/dist/index.js';

// Disposable local PostgreSQL only. Never connects to Supabase or R2.
const db = new PGlite();
const owner = crypto.randomUUID(), other = crypto.randomUUID(), tenant = crypto.randomUUID();
const property = crypto.randomUUID(), foreignProperty = crypto.randomUUID();
await db.exec(`
  create role anon; create role authenticated; create role service_role;
  create schema auth;
  create function auth.uid() returns uuid language sql stable as $$select nullif(current_setting('test.uid',true),'')::uuid$$;
  create table public.profiles(id uuid primary key, account_status text default 'ACTIVE', registration_status text default 'COMPLETED');
  create table public.user_roles(user_id uuid references public.profiles(id), role text);
  create table public.properties(id uuid primary key, owner_id uuid references public.profiles(id), deleted_at timestamptz);
  create table public.property_beds(id uuid primary key, property_id uuid references public.properties(id));
  create table public.property_admin_deletion_jobs(property_id uuid);
`);
const original = readFileSync('supabase/migrations/20261224000000_tenant_onboarding_and_allocation.sql', 'utf8');
// Use the actual complete onboarding, stay, media and audit table definitions.
await db.exec(original.slice(original.indexOf('alter table public.property_beds'), original.indexOf('-- Deny direct writes')));
await db.exec(original.slice(original.indexOf('create function public._tenant_actor'), original.indexOf('create function public._tenant_can_read')));
const mediaMigration = readFileSync('supabase/migrations/20261225000000_tenant_private_media.sql', 'utf8');
await db.exec(mediaMigration.slice(mediaMigration.indexOf('alter table'), mediaMigration.indexOf('create function')));
await db.query('insert into profiles(id) values ($1),($2),($3)', [owner, other, tenant]);
await db.query("insert into user_roles values($1,'OWNER'),($2,'OWNER'),($3,'TENANT')", [owner, other, tenant]);
await db.query('insert into properties values($1,$2,null),($3,$4,null)', [property, owner, foreignProperty, other]);
const createDraft = async (status = 'DRAFT', prop = property, creator = owner) => {
  const id = crypto.randomUUID();
  await db.query(`insert into tenant_onboardings(id,property_id,created_by,source,request_key,status)
    values($1,$2,$3,'MANUAL',$4,$5)`, [id, prop, creator, crypto.randomUUID(), status]);
  await db.query("insert into tenant_onboarding_events(onboarding_id,actor_id,event,detail) values($1,$2,'DRAFT_CREATED','{\"retained\":true}')", [id, creator]);
  return id;
};
const priorDraft = await createDraft();
const auditBefore = (await db.query('select * from tenant_onboarding_events where onboarding_id=$1', [priorDraft])).rows;
await db.exec(readFileSync('supabase/migrations/20270118000000_owner_tenant_draft_deletion.sql', 'utf8'));
const actor = async (id: string) => { await db.query("select set_config('test.uid',$1,false)", [id]); };
const remove = async (id: string) => (await db.query<{result: {deleted: boolean; alreadyDeleted: boolean; mediaCleanupPending: boolean}}>('select owner_delete_tenant_draft_v1($1) result', [id])).rows[0].result;
const remains = async (id: string) => (await db.query('select id from tenant_onboardings where id=$1', [id])).rows.length === 1;
const media = async (id: string, state = 'VERIFIED', lease = false) => {
  const mediaId = crypto.randomUUID();
  const prefix = `tenant-onboarding/${property}/${id}`;
  await db.query(`insert into tenant_media(id,onboarding_id,property_id,category,capture_source,bucket,upload_key,object_key,filename,mime,bytes,status,created_by,upload_expires_at,sha256,request_key,finalization_expires_at)
    values($1,$2,$3,'PHOTO','UPLOAD','private-test-bucket',$4,$5,'private.jpg','image/jpeg',50,$6,$7,now()+interval '5 minutes',$8,$9,case when $10 then now()+interval '2 minutes' else null end)`,
    [mediaId, id, property, `${prefix}/uploads/${mediaId}.jpg`, `${prefix}/photos/${mediaId}.jpg`, state, owner, 'a'.repeat(64), crypto.randomUUID(), lease]);
  return mediaId;
};
await actor(''); await assert.rejects(() => remove(priorDraft), /access denied/);
await actor(other); await assert.rejects(() => remove(priorDraft), /access denied/);
await actor(tenant); await assert.rejects(() => remove(priorDraft), /access denied/);
await actor(owner);
const foreignDraft = await createDraft('DRAFT', foreignProperty, other);
await assert.rejects(() => remove(foreignDraft), /access denied/);
const tenantDraft = await createDraft('DRAFT', property, tenant);
await assert.rejects(() => remove(tenantDraft), /access denied/);
for (const status of ['PENDING', 'AWAITING_CONFIRMATION', 'APPROVED', 'REJECTED', 'CANCELLED']) {
  const id = await createDraft(status);
  await assert.rejects(() => remove(id), /unfinished draft/); assert(await remains(id));
}
const submitted = await createDraft();
await db.query('update tenant_onboardings set submitted_at=now() where id=$1', [submitted]);
await assert.rejects(() => remove(submitted), /unfinished draft/);
for (const status of ['ACTIVE', 'ENDED']) {
  const id = await createDraft();
  await db.query(`insert into tenant_stays(onboarding_id,property_id,status,joining_date,stay_type,base_rent,agreed_rent,pricing_source,terms,created_by)
    values($1,$2,$3,current_date,'MONTHLY',100,100,'TEST','{}',$4)`, [id, property, status, owner]);
  await assert.rejects(() => remove(id), /unfinished draft/); assert(await remains(id));
}
const uploading = await createDraft(); await media(uploading, 'FINALIZING', true);
await assert.rejects(() => remove(uploading), /being confirmed/); assert(await remains(uploading));
const brokenKeys = await createDraft(); const brokenMedia = await media(brokenKeys);
await db.query("update tenant_media set object_key='not-this-draft' where id=$1", [brokenMedia]);
await assert.rejects(() => remove(brokenKeys), /administrator review/); assert(await remains(brokenKeys));

const mediaId = await media(priorDraft);
await db.exec('set role authenticated');
assert.equal((await remove(priorDraft)).deleted, true);
assert.equal((await remove(priorDraft)).alreadyDeleted, true);
await assert.rejects(() => db.query('select * from tenant_draft_media_cleanup'), /permission denied/);
await assert.rejects(() => db.query("select service_tenant_draft_cleanup_v1('CLAIM')"), /permission denied/);
await db.exec('reset role');
assert.equal(await remains(priorDraft), false);
assert.deepEqual((await db.query("select * from tenant_onboarding_events where onboarding_id=$1 and event='DRAFT_CREATED'", [priorDraft])).rows, auditBefore);
assert.equal((await db.query("select * from tenant_onboarding_events where onboarding_id=$1 and event='DRAFT_DELETED'", [priorDraft])).rows.length, 1);
assert.equal((await db.query('select * from tenant_media where onboarding_id=$1', [priorDraft])).rows.length, 0);
assert(await remains(foreignDraft)); assert(await remains(tenantDraft));
const cleanup = async (action: string, id: string | null = null, token: string | null = null) => (await db.query<{result: any}>('select service_tenant_draft_cleanup_v1($1,$2,$3) result', [action, id, token])).rows[0].result;
await db.exec('set role service_role'); assert.deepEqual(await cleanup('CLAIM'), []); await db.exec('reset role');
await db.query("update tenant_draft_media_cleanup set not_before=now()-interval '1 second' where media_id=$1", [mediaId]);
await db.exec('set role service_role');
const first = await cleanup('CLAIM'); assert.equal(first.length, 1); assert.equal(first[0].id, mediaId);
assert.deepEqual(await cleanup('CLAIM'), []);
await assert.rejects(() => cleanup('COMPLETE', mediaId, crypto.randomUUID()), /claim stale/);
await db.exec('reset role');
await db.query("update tenant_draft_media_cleanup set lease_expires_at=now()-interval '1 second' where media_id=$1", [mediaId]);
await db.exec('set role service_role');
const retry = await cleanup('CLAIM'); assert.equal(retry.length, 1); assert.notEqual(retry[0].token, first[0].token);
await assert.rejects(() => cleanup('COMPLETE', mediaId, first[0].token), /claim stale/);
await cleanup('COMPLETE', mediaId, retry[0].token); assert.deepEqual(await cleanup('CLAIM'), []);
await db.exec('reset role');
await actor(owner); assert.equal((await remove(priorDraft)).mediaCleanupPending, false);
const emptyDraft = await createDraft(); assert.equal((await remove(emptyDraft)).mediaCleanupPending, false);
await db.exec('set role anon'); await assert.rejects(() => remove(emptyDraft), /permission denied/); await db.exec('reset role');
console.log('PASS: local PostgreSQL migration syntax, real source-table FKs, ownership/role/status/stay/upload guards, permanent draft deletion, unchanged audit events, idempotency, outbox delay/leases/retry/token isolation and restricted permissions. No hosted calls.');
await db.close();
