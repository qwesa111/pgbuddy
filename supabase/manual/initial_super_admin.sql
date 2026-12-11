-- Run manually in the Supabase SQL Editor only after creating and verifying
-- the first administrator's Auth account. Replace both placeholders first.
begin;

do $$
declare
  v_admin_email text := lower('replace-with-verified-admin@example.com');
  v_admin_name text := 'Replace With Administrator Name';
  v_admin_id uuid;
begin
  if v_admin_email like 'replace-with-%' or v_admin_name like 'Replace With %' then
    raise exception 'Replace the initial administrator placeholders before running this script';
  end if;

  select u.id
  into v_admin_id
  from auth.users u
  where lower(u.email) = v_admin_email
    and u.email_confirmed_at is not null
  for update;

  if v_admin_id is null then
    raise exception 'No verified Auth account exists for the configured administrator email';
  end if;

  if exists (select 1 from public.user_roles where user_id = v_admin_id) then
    raise exception 'This account already has an assigned role';
  end if;

  insert into public.profiles (id, full_name, registration_status, account_status)
  values (v_admin_id, trim(v_admin_name), 'COMPLETED', 'ACTIVE')
  on conflict (id) do update
    set full_name = excluded.full_name,
        registration_status = 'COMPLETED',
        account_status = 'ACTIVE';

  insert into public.user_roles (user_id, role)
  values (v_admin_id, 'SUPER_ADMIN');

  insert into public.admin_profiles (user_id, permissions, is_super_admin)
  values (
    v_admin_id,
    array[
      'properties:read', 'properties:review', 'users:read',
      'users:suspend', 'support:manage', 'audit:read'
    ],
    true
  );

  insert into public.auth_audit_logs (actor_user_id, target_user_id, action, details)
  values (
    v_admin_id,
    v_admin_id,
    'INITIAL_SUPER_ADMIN_PROVISIONED',
    jsonb_build_object('provisioned_by', 'authorized_database_administrator')
  );
end;
$$;

commit;
