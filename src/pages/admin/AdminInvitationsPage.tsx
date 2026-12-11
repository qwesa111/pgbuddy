import React, { useCallback, useEffect, useState } from 'react';
import { supabase } from '../../lib/supabase';

const PERMISSIONS = [
  { value: 'properties:read', label: 'Read properties' },
  { value: 'properties:review', label: 'Review properties' },
  { value: 'users:read', label: 'Read users' },
  { value: 'users:suspend', label: 'Suspend users' },
  { value: 'support:manage', label: 'Manage support' },
  { value: 'audit:read', label: 'Read audit logs' },
] as const;

interface InvitationRow {
  id: string;
  intended_email: string;
  permissions: string[];
  expires_at: string;
  consumed_at: string | null;
  revoked_at: string | null;
  created_at: string;
}

function isInvitationRow(value: unknown): value is InvitationRow {
  if (typeof value !== 'object' || value === null) return false;
  const row = value as Record<string, unknown>;
  return (
    typeof row.id === 'string' &&
    typeof row.intended_email === 'string' &&
    Array.isArray(row.permissions) &&
    row.permissions.every((permission) => typeof permission === 'string') &&
    typeof row.expires_at === 'string' &&
    (typeof row.consumed_at === 'string' || row.consumed_at === null) &&
    (typeof row.revoked_at === 'string' || row.revoked_at === null) &&
    typeof row.created_at === 'string'
  );
}

export const AdminInvitationsPage: React.FC = () => {
  const [email, setEmail] = useState('');
  const [permissions, setPermissions] = useState<string[]>(['properties:read', 'users:read']);
  const [invitations, setInvitations] = useState<InvitationRow[]>([]);
  const [loading, setLoading] = useState(true);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const [notice, setNotice] = useState('');

  const loadInvitations = useCallback(async () => {
    setLoading(true);
    setError('');
    const { data, error: loadError } = await supabase
      .from('admin_invitations')
      .select('id,intended_email,permissions,expires_at,consumed_at,revoked_at,created_at')
      .order('created_at', { ascending: false })
      .limit(100);
    if (loadError || !Array.isArray(data) || !data.every(isInvitationRow)) {
      setError('Could not load administrator invitations. Please retry.');
      setInvitations([]);
    } else {
      setInvitations(data);
    }
    setLoading(false);
  }, []);

  useEffect(() => {
    void loadInvitations();
  }, [loadInvitations]);

  const togglePermission = (permission: string) => {
    setPermissions((current) =>
      current.includes(permission)
        ? current.filter((value) => value !== permission)
        : [...current, permission]
    );
  };

  const sendInvitation = async (event: React.FormEvent) => {
    event.preventDefault();
    setError('');
    setNotice('');
    if (!email.includes('@') || permissions.length === 0) {
      setError('Enter an email and select at least one permission.');
      return;
    }
    setBusy(true);
    try {
      const { error: inviteError } = await supabase.functions.invoke('admin-invitation', {
        body: { email: email.trim().toLowerCase(), permissions },
      });
      if (inviteError) {
        setError('The invitation could not be sent. Check the email and try again later.');
        return;
      }
      setEmail('');
      setNotice('Invitation sent. It expires in 24 hours and can be accepted only once.');
      await loadInvitations();
    } catch {
      setError('The invitation service is unavailable. Please try again later.');
    } finally {
      setBusy(false);
    }
  };

  const revokeInvitation = async (invitationId: string) => {
    setError('');
    setNotice('');
    setBusy(true);
    try {
      const { error: revokeError } = await supabase.rpc('revoke_admin_invitation', {
        p_invitation_id: invitationId,
      });
      if (revokeError) {
        setError('This invitation could not be revoked. It may already be used or expired.');
        return;
      }
      setNotice('Invitation revoked.');
      await loadInvitations();
    } catch {
      setError('Could not revoke the invitation. Please try again.');
    } finally {
      setBusy(false);
    }
  };

  return (
    <div className="space-y-5">
      <header>
        <h1 className="text-xl font-bold font-display">Administrator invitations</h1>
        <p className="mt-1 text-sm text-[#64748B] dark:text-[#9CA3AF]">
          Only verified invitations grant administrator access. Every invited administrator must enroll in MFA.
        </p>
      </header>

      <form onSubmit={sendInvitation} className="space-y-4 rounded-2xl border border-[#E2E8F0] bg-white p-5 dark:border-[#374151] dark:bg-[#111827]">
        <label className="block text-sm font-medium">Invite email
          <input type="email" autoComplete="email" required value={email} onChange={(event) => setEmail(event.target.value)} className="mt-1.5 h-11 w-full rounded-xl border border-[#E2E8F0] bg-[#F7F9F8] px-3 dark:border-[#374151] dark:bg-[#1F2937]" />
        </label>
        <fieldset>
          <legend className="mb-2 text-sm font-medium">Permissions</legend>
          <div className="grid gap-2 sm:grid-cols-2">
            {PERMISSIONS.map((permission) => (
              <label key={permission.value} className="flex items-center gap-2 text-sm text-[#475569] dark:text-[#CBD5E1]">
                <input type="checkbox" checked={permissions.includes(permission.value)} onChange={() => togglePermission(permission.value)} className="accent-[#047857]" />
                {permission.label}
              </label>
            ))}
          </div>
        </fieldset>
        <button type="submit" disabled={busy} className="min-h-11 rounded-xl bg-[#047857] px-4 font-semibold text-white disabled:opacity-60">
          {busy ? 'Sending…' : 'Send invitation'}
        </button>
      </form>

      {notice && <p role="status" className="rounded-xl bg-[#047857]/10 p-3 text-sm text-[#047857]">{notice}</p>}
      {error && <p role="alert" className="rounded-xl bg-[#DC2626]/10 p-3 text-sm text-[#DC2626]">{error}</p>}

      <section className="space-y-3">
        <h2 className="text-lg font-semibold">Recent invitations</h2>
        {loading ? <p role="status" className="text-sm text-[#64748B]">Loading invitations…</p> : invitations.length === 0 ? (
          <p className="rounded-xl border border-[#E2E8F0] bg-white p-4 text-sm text-[#64748B] dark:border-[#374151] dark:bg-[#111827]">No invitations found.</p>
        ) : invitations.map((invitation) => {
          const expired = Date.parse(invitation.expires_at) <= Date.now();
          const status = invitation.consumed_at
            ? 'Accepted'
            : invitation.revoked_at
              ? 'Revoked'
              : expired
                ? 'Expired'
                : 'Pending';
          return (
            <article key={invitation.id} className="flex flex-wrap items-center justify-between gap-3 rounded-xl border border-[#E2E8F0] bg-white p-4 dark:border-[#374151] dark:bg-[#111827]">
              <div>
                <p className="font-medium">{invitation.intended_email}</p>
                <p className="text-xs text-[#64748B]">{status} · Expires {new Date(invitation.expires_at).toLocaleString()}</p>
                <p className="mt-1 text-xs text-[#64748B]">{invitation.permissions.join(', ') || 'No permissions selected'}</p>
              </div>
              {status === 'Pending' && (
                <button type="button" disabled={busy} onClick={() => void revokeInvitation(invitation.id)} className="rounded-lg border border-[#E2E8F0] px-3 py-2 text-sm font-medium text-[#DC2626] disabled:opacity-60">
                  Revoke
                </button>
              )}
            </article>
          );
        })}
      </section>
    </div>
  );
};
