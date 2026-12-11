# Supabase authentication setup

The browser app uses Supabase Auth and the publishable key. Authentication role
and account decisions are made by PostgreSQL functions and RLS, not by the
frontend. The UI's property, finance, and dashboard data still comes from the
existing demo context; this migration does not migrate those business tables.

## Review and apply the database migration

The versioned migration is `supabase/migrations/20261210163000_authentication.sql`.
It is additive and contains no table drops or resets. The hosted database schema
could not be inspected from this workspace, so compare it with the live schema
and resolve any existing objects with the same names before applying.

From the project directory:

```powershell
supabase login
supabase link --project-ref qqohknxtrqgaycwlaqia
supabase migration list
supabase db push --dry-run
```

Only after reviewing the dry run and confirming the target project is the
intended staging database should an authorized operator run:

```powershell
supabase db push
```

Do not run `supabase db reset` against the hosted project. The migration has
not been applied by this code change.

For the first Super Admin only, create and verify an Auth user in Supabase,
then review and run `supabase/manual/initial_super_admin.sql` in the SQL Editor.
Replace its email and name placeholders. Treat that SQL as privileged
provisioning; do not make a public registration route for Super Admin.

## Auth and email dashboard settings

In the Supabase project's Auth settings:

- Enable email confirmation and email OTP.
- Set email OTP length to **8** and expiry to **300 seconds**.
- Set email resend/rate limits to at least **60 seconds** and review the
  project's actual provider quotas before launch.
- Enable CAPTCHA and configure the Turnstile **secret** in Supabase Auth after
  setting the matching public site key as `VITE_TURNSTILE_SITE_KEY`.
- Configure a custom SMTP provider using the verified sender domain in Resend:
  - Host: `smtp.resend.com`
  - Port: `465` with SSL or `587` with STARTTLS
  - Username: `resend`
  - Password: a newly rotated Resend API key
  - Sender address: a sender verified in Resend
- Update the Supabase email-confirmation, magic-link, and password-recovery
  templates to render the eight-digit value with `{{ .Token }}`. Do not send duplicate OTP
  email from the browser.
- Authenticator-app MFA codes remain six digits; only email OTPs use eight.
- Enable password-changed security notifications and set a minimum password
  length of 12 characters.
- Configure redirect allow-lists for the deployed app and local development.

The old Resend key was shared in chat and must be rotated before it is used.
The key is not stored in `.env.local` or any browser bundle. The Edge Function
uses `RESEND_API_KEY` from Supabase Function Secrets for administrator
invitations only; Auth OTP/recovery email uses SMTP configured in Auth settings.

Create a local Edge Function secrets file from the placeholders and fill it
with the rotated key and verified sender details. Then upload it using the
linked project. The local `.env` file is Git-ignored:

```powershell
Copy-Item supabase/functions/.env.example supabase/functions/.env
# Fill the local file without committing it, then:
supabase secrets set --env-file supabase/functions/.env --project-ref qqohknxtrqgaycwlaqia
supabase functions deploy admin-invitation
```

For local Edge Function development, copy
`supabase/functions/.env.example` to `supabase/functions/.env`, fill it with
local values, and use that file only with the local Supabase CLI. It is ignored
by Git. Do not use the legacy JWT secret, a service-role key, or a database
password in the frontend or this Edge Function.

## Routes and authorization

- `/auth`: Owner/Tenant registration, sign-in, and recovery.
- `/auth?mode=admin-invitation&token=...`: one-use invitation acceptance.
- `/auth?mode=admin-mfa`: administrator TOTP enrollment/verification.
- Owner, Tenant, and Admin dashboard routes require a completed, active account
  with the matching database role. Admin database policies also require AAL2.
- Guest property exploration stays public; joining and saving require a signed-in
  Tenant account.

The `admin-invitation` Edge Function verifies the caller's Auth session and MFA
assurance, creates only a hashed, expiring invitation through an RPC, and sends
the raw one-use token by Resend. The database accepts it only for the matching
verified email and consumes it atomically.

## Retention, staging, and launch checks

- Keep incomplete Auth registrations for up to 30 days, then review and remove
  abandoned accounts through an authorized maintenance process. No automatic
  account deletion is configured.
- Retain security audit records for at least 365 days, subject to applicable
  legal requirements and incident holds. Restrict access to AAL2 administrators.
- Use separate Supabase projects for staging and production. Test migrations,
  SMTP, OTP/recovery templates, RLS with two separate users, invite expiry and
  replay rejection, account suspension, and AAL2 enforcement in staging first.
- The repository has no Capacitor configuration or Capacitor packages; native
  secure storage and app-restart tests remain unimplemented.
- No production email delivery, remote migration, MFA policy, or concurrency
  test is claimed by this setup. Measure those in staging before launch.
