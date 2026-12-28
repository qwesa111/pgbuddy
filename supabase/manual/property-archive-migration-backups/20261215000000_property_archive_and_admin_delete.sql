begin;

-- M18: property archive (owner soft-delete) and admin permanent delete
--
-- owner_archive_property
--   Owners may soft-delete any of their own properties regardless of approval
--   status. Sets deleted_at, clears listing/publication status, and writes an
--   audit row. The property is immediately hidden from all owner and public
--   queries (which already filter deleted_at IS NULL) but all records, photos,
--   revisions and history are retained. Super Admins can still see it.
--
-- admin_permanently_delete_property
--   Only an AAL2 Super Admin may permanently delete a property. Blocked when
--   active tenant stays or required financial records exist. Cascades through
--   all child tables via FK ON DELETE CASCADE. Writes a final audit row before
--   the cascade so the history is preserved in property_status_history until
--   the cascade removes it.

-- ---------------------------------------------------------------------------
-- owner_archive_property
-- ---------------------------------------------------------------------------

create or replace function public.owner_archive_property(p_property_id uuid)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_user_id  uuid := auth.uid();
  v_property public.properties;
begin
  -- Require an active, completed Owner account.
  if v_user_id is null or not exists (
    select 1 from public.user_roles r
    join public.profiles pr on pr.id = r.user_id
    where r.user_id = v_user_id and r.role = 'OWNER'
      and pr.registration_status = 'COMPLETED'
      and pr.account_status = 'ACTIVE'
  ) then
    raise exception 'Active Owner account required' using errcode = '42501';
  end if;

  -- Lock the row and verify ownership.
  select * into v_property
  from public.properties p
  where p.id = p_property_id
    and p.owner_id = v_user_id
    and p.deleted_at is null
  for update;

  if not found then
    raise exception 'Property not found or already archived' using errcode = '42501';
  end if;

  -- Soft-delete: stamp deleted_at and clear public-facing statuses so the
  -- property disappears from all queries that filter deleted_at IS NULL.
  update public.properties
  set deleted_at       = now(),
      listing_status   = 'NOT_LISTED',
      publication_status = 'NOT_PUBLISHED'
  where id = p_property_id;

  -- Audit trail.
  insert into public.property_status_history (
    property_id, actor_user_id, action_type,
    previous_status, new_status, reason
  ) values (
    p_property_id, v_user_id, 'OWNER_ARCHIVED',
    v_property.approval_status, v_property.approval_status,
    'Owner archived property'
  );
end;
$$;

-- ---------------------------------------------------------------------------
-- admin_permanently_delete_property
-- ---------------------------------------------------------------------------

create or replace function public.admin_permanently_delete_property(
  p_property_id uuid,
  p_reason      text
)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_user_id  uuid := auth.uid();
  v_property public.properties;
begin
  -- Require AAL2 Super Admin.
  if v_user_id is null
    or coalesce(auth.jwt() ->> 'aal', '') <> 'aal2'
    or not exists (
      select 1 from public.user_roles r
      join public.profiles pr on pr.id = r.user_id
      where r.user_id = v_user_id and r.role = 'SUPER_ADMIN'
        and pr.registration_status = 'COMPLETED'
        and pr.account_status = 'ACTIVE'
    )
  then
    raise exception 'Active AAL2 Super Admin required' using errcode = '42501';
  end if;

  -- Reason is mandatory for the audit trail.
  if char_length(btrim(coalesce(p_reason, ''))) < 10 then
    raise exception 'A reason of at least 10 characters is required for permanent deletion'
      using errcode = '22023';
  end if;

  -- Lock the property row (it may already be soft-deleted; that is fine).
  select * into v_property
  from public.properties p
  where p.id = p_property_id
  for update;

  if not found then
    raise exception 'Property not found' using errcode = '42501';
  end if;

  -- Block deletion when active tenant stays exist.
  -- (Adjust the table/column names to match your actual tenancy schema.)
  if exists (
    select 1 from public.tenant_stays ts
    where ts.property_id = p_property_id
      and ts.status = 'ACTIVE'
  ) then
    raise exception 'Cannot permanently delete a property with active tenant stays'
      using errcode = '23503';
  end if;

  -- Block deletion when open financial records exist.
  -- (Adjust to match your actual finance schema if the table name differs.)
  if exists (
    select 1 from public.rent_invoices ri
    where ri.property_id = p_property_id
      and ri.status not in ('PAID', 'CANCELLED', 'VOID')
  ) then
    raise exception 'Cannot permanently delete a property with open financial records'
      using errcode = '23503';
  end if;

  -- Write a final audit row before the cascade removes child rows.
  insert into public.property_status_history (
    property_id, actor_user_id, action_type,
    previous_status, new_status, reason
  ) values (
    p_property_id, v_user_id, 'ADMIN_PERMANENTLY_DELETED',
    v_property.approval_status, 'DELETED',
    btrim(p_reason)
  );

  -- Hard delete — FK ON DELETE CASCADE handles all child tables.
  delete from public.properties where id = p_property_id;
end;
$$;

-- ---------------------------------------------------------------------------
-- Permissions
-- ---------------------------------------------------------------------------

revoke all on function public.owner_archive_property(uuid)
  from public, anon;
grant execute on function public.owner_archive_property(uuid)
  to authenticated;

revoke all on function public.admin_permanently_delete_property(uuid, text)
  from public, anon, authenticated;
grant execute on function public.admin_permanently_delete_property(uuid, text)
  to service_role;
-- Super Admins call this through the authenticated role; grant to authenticated
-- so PostgREST can route it. The AAL2 + SUPER_ADMIN guard inside the function
-- enforces the actual permission boundary.
grant execute on function public.admin_permanently_delete_property(uuid, text)
  to authenticated;

notify pgrst, 'reload schema';

commit;
