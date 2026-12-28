// Generates an incremental migration from reviewed definitions without rewriting history.
import fs from 'node:fs';
const read = (name) => fs.readFileSync(`supabase/migrations/${name}.sql`, 'utf8');
const menus = read('20261211190000_property_food_menus_and_rules');
const media = read('20261211180000_property_photo_capacity_and_idempotency');
const base = read('20261211160000_phase2_property_registration');
function definition(source, name) {
  const start = source.search(new RegExp(`create (?:or replace )?function public\\.${name}\\(`));
  if (start < 0) throw new Error(`Missing definition ${name}`);
  const end = source.indexOf('$$;', start) + 3;
  return source.slice(start, end).replace(/^create function/, 'create or replace function');
}
const parts = ['begin;', '-- Corrective migration. Historical migrations remain unchanged.'];
let rate = definition(read('20261211200000_property_media_weighted_read_rate_limit'), 'consume_property_media_rate_limit_v2');
rate = rate.replace("p_action <> 'read_url'", "p_action is distinct from 'read_url'")
  .replace('p_limit not between 1 and 100', 'p_limit is null or p_limit not between 1 and 120')
  .replace('p_cost not between 1 and 7', 'p_cost is null or p_cost not between 1 and 7');
parts.push(rate);
let save = definition(menus, 'owner_save_property_draft_v2');
save = save.replace('property_id, eggs_available, jain_available, breakfast_available,', 'property_id, food_available, eggs_available, jain_available, breakfast_available,')
  .replace(/    v_property_id,\r?\n    coalesce/, '    v_property_id, v_food_available,\n    coalesce')
  .replace(/  on conflict \(property_id\) do update set\r?\n    eggs_available =/, '  on conflict (property_id) do update set\n    food_available = excluded.food_available,\n    eggs_available =');
parts.push('-- Include food_available so BEFORE INSERT normalization does not erase EXCLUDED menu fields.', save);
for (const name of ['owner_list_property_summaries', 'admin_list_property_summaries', 'get_public_property_listings_v2']) {
  let body = definition(menus, name);
  if (name === 'get_public_property_listings_v2') {
    body = body.replace(/            from public\.property_photos ph\r?\n            where ph\.property_id = p\.id and ph\.upload_status = 'VERIFIED'\r?\n              and ph\.media_url is not null and ph\.public_object_key = ph\.object_key/, "            from (\n              select photo.id, photo.media_url, photo.sort_order, photo.is_cover\n              from public.property_photos photo\n              where photo.property_id = p.id and photo.upload_status = 'VERIFIED'\n                and photo.media_url is not null and photo.public_object_key = photo.object_key\n              order by photo.is_cover desc, photo.sort_order, photo.id\n              limit 1\n            ) ph");
  }
  body = body.replace('if p_limit not between', 'if p_limit is null or p_offset is null or p_limit not between');
  body = body.replaceAll('q.created_at desc)', 'q.created_at desc, q.id)')
    .replaceAll('q.submitted_at desc nulls last)', 'q.submitted_at desc nulls last, q.id)')
    .replaceAll('q.property_name)', 'q.property_name, q.id)')
    .replace('select p.created_at,', 'select p.id, p.created_at,')
    .replace('select p.submitted_at,', 'select p.id, p.submitted_at,')
    .replace('select p.property_name,', 'select p.id, p.property_name,')
    .replace(/order by p\.created_at desc\r?\n/g, 'order by p.created_at desc, p.id\n')
    .replace(/order by p\.submitted_at desc nulls last\r?\n/g, 'order by p.submitted_at desc nulls last, p.id\n')
    .replace(/order by p\.property_name\r?\n/g, 'order by p.property_name, p.id\n');
  parts.push(body);
}
let begin = definition(media, 'service_admin_begin_property_approval');
begin = begin.replace("('NOT_PUBLISHED', 'FAILED', 'PUBLISHING')", "('NOT_PUBLISHED', 'FAILED')");
parts.push('-- Do not allow simultaneous workers to publish/delete the same object keys. Interrupted PUBLISHING requires reconciliation.', begin);
let review = definition(base, 'admin_review_property');
review = review.replace("  if p_decision = 'SUSPENDED' then", "  if v_property.publication_status = 'PUBLISHING' then\n    raise exception 'Publication is in progress; reconcile it before review' using errcode = '40001';\n  end if;\n  if p_decision = 'SUSPENDED' then");
parts.push(review);
let submit = definition(media, 'submit_property_for_approval');
submit = submit.replace('  select count(*), count(*) filter (where ph.is_cover)', `  if exists (select 1 from public.property_food_settings f where f.property_id = p_property_id and f.food_available) then
    if not exists (select 1 from public.property_food_settings f where f.property_id = p_property_id and f.menu_configuration_mode <> 'NOT_CONFIGURED')
      or (select count(*) from public.property_food_menus m where m.property_id = p_property_id) <> 28
      or not exists (select 1 from public.property_food_menus m where m.property_id = p_property_id and m.is_available)
      or exists (select 1 from public.property_food_menus m where m.property_id = p_property_id and m.is_available
        and (cardinality(m.dishes) = 0 or m.start_time is null or m.end_time is null or m.start_time >= m.end_time)) then
      raise exception 'Complete weekly meals and timings are required before submission' using errcode = '22023';
    end if;
  end if;
  select count(*), count(*) filter (where ph.is_cover)`);
submit = submit.replace("'SUBMITTED', 'DRAFT', v_new_status", "'SUBMITTED', case when v_new_status = 'RESUBMITTED' then 'CORRECTIONS_REQUIRED' else 'DRAFT' end, v_new_status");
parts.push(submit);
parts.push("revoke all on function public.consume_property_media_rate_limit_v2(uuid,text,integer,integer) from public, anon, authenticated;\ngrant execute on function public.consume_property_media_rate_limit_v2(uuid,text,integer,integer) to service_role;");
parts.push("-- Match the existing API's 2,000-character reason contract.\nalter table public.property_verification_requests drop constraint if exists property_review_reason_length;\nalter table public.property_verification_requests add constraint property_review_reason_length check (review_reason is null or char_length(review_reason) <= 2000);");
parts.push("notify pgrst, 'reload schema';", 'commit;');
fs.writeFileSync('supabase/migrations/20261211210000_property_foundation_corrections.sql', parts.join('\n\n') + '\n');
