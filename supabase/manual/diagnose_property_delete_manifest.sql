-- Read-only diagnostic. Replace the UUID below with the failed property's ID.
-- Returns only its recorded media keys/IDs and M18 rejection clues; no mutations.
with target as (select '00000000-0000-0000-0000-000000000000'::uuid id),
raw as (
  select 'property_photos' source, ph.id::text photo_id, keys.storage, ph.bucket_name, keys.object_key
  from public.property_photos ph join target t on t.id=ph.property_id
  cross join lateral (values ('STAGING',ph.object_key),('STAGING',ph.upload_object_key),('APPROVED',ph.public_object_key)) keys(storage,object_key)
  union all
  select 'property_revision_photos',rp.photo_id::text,'APPROVED',null,rp.public_object_key
  from public.property_revision_photos rp join public.property_revisions r on r.id=rp.revision_id join target t on t.id=r.property_id
  union all
  select 'publication ' || pub.revision_id::text,coalesce(item.value->>'photoId',item.value->>'photo_id',item.value->>'id'),keys.storage,null,keys.object_key
  from public.property_revision_publications pub join target t on t.id=pub.property_id
  cross join lateral jsonb_array_elements(pub.media_manifest || pub.published_media) item(value)
  cross join lateral (values ('STAGING',item.value->>'objectKey'),('STAGING',item.value->>'object_key'),('APPROVED',item.value->>'publicObjectKey'),('APPROVED',item.value->>'public_object_key')) keys(storage,object_key)
  union all
  select 'deletion job ' || job.id::text,item.value->>'photoId',item.value->>'storage',item.value->>'bucketName',item.value->>'objectKey'
  from public.property_admin_deletion_jobs job join target t on t.id=job.property_id
  cross join lateral jsonb_array_elements(job.media_manifest) item(value)
)
select raw.*, ph.property_id as photo_owner_property_id,
  case when raw.photo_id is null then 'Missing photo ID: check exact stored key relationship'
    when ph.id is null then 'Photo ID missing or belongs to another property'
    when raw.object_key = '' then 'Empty key'
    when raw.object_key !~ ('^properties/' || t.id::text || '/(final/' || ph.id::text || '\.(jpg|png|webp)|uploads/' || ph.id::text || '/[0-9a-f-]{36}\.(jpg|png|webp))$') then 'Rejected by M18 key format'
    else 'M18 format matches; inspect bucket and deployed function version' end as diagnosis
from raw cross join target t
left join public.property_photos ph on ph.id::text=lower(raw.photo_id) and ph.property_id=t.id
where raw.object_key is not null
order by source,storage,object_key;
