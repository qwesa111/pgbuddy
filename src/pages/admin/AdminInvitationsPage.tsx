import React, { useState } from 'react';
import { useNavigate } from 'react-router-dom';
import { ShieldCheck } from 'lucide-react';

const PERMISSIONS = [
  { value: 'properties:read', label: 'Read properties' },
  { value: 'properties:review', label: 'Review properties' },
  { value: 'users:read', label: 'Read users' },
  { value: 'users:suspend', label: 'Suspend users' },
  { value: 'support:manage', label: 'Manage support' },
  { value: 'audit:read', label: 'Read audit logs' },
] as const;

interface DemoInvitation {
  id: string;
  intended_email: string;
  permissions: string[];
  expires_at: string;
  status: 'Pending' | 'Accepted' | 'Revoked' | 'Expired';
  created_at: string;
}

const DEMO_INVITATIONS: DemoInvitation[] = [
  {
    id: 'inv-demo-1',
    intended_email: 'ops.admin@pgfinder.in',
    permissions: ['properties:read', 'properties:review'],
    expires_at: '2026-12-10T10:00:00Z',
    status: 'Accepted',
    created_at: '2026-12-09',
  },
  {
    id: 'inv-demo-2',
    intended_email: 'support.admin@pgfinder.in',
    permissions: ['users:read', 'support:manage'],
    expires_at: '2026-12-15T10:00:00Z',
    status: 'Pending',
    created_at: '2026-12-14',
  },
];

export const AdminInvitationsPage: React.FC = () => {
  const navigate = useNavigate();
  const [email, setEmail] = useState('');
  const [permissions, setPermissions] = useState<string[]>(['properties:read', 'users:read']);
  const [invitations, setInvitations] = useState<DemoInvitation[]>(DEMO_INVITATIONS);
  const [notice, setNotice] = useState('');
  const [error, setError] = useState('');

  const togglePermission = (permission: string) => {
    setPermissions((current) =>
      current.includes(permission)
        ? current.filter((v) => v !== permission)
        : [...current, permission]
    );
  };

  const sendInvitation = (event: React.FormEvent) => {
    event.preventDefault();
    setError('');
    setNotice('');
    if (!email.includes('@') || permissions.length === 0) {
      setError('Enter an email and select at least one permission.');
      return;
    }
    const expiry = new Date(Date.now() + 24 * 60 * 60 * 1000).toISOString();
    setInvitations((prev) => [
      {
        id: `inv-${Date.now()}`,
        intended_email: email.trim().toLowerCase(),
        permissions,
        expires_at: expiry,
        status: 'Pending',
        created_at: new Date().toISOString().slice(0, 10),
      },
      ...prev,
    ]);
    setEmail('');
    setNotice('Demo invitation created. It expires in 24 hours (backend not connected).');
  };

  const revokeInvitation = (id: string) => {
    setInvitations((prev) =>
      prev.map((inv) => (inv.id === id ? { ...inv, status: 'Revoked' } : inv))
    );
    setNotice('Invitation revoked (demo).');
  };

  return (
    <div className="space-y-5">
      <header>
        <h1 className="text-xl font-bold font-display">Administrator Invitations</h1>
        <p className="mt-1 text-sm text-[#64748B] dark:text-[#9CA3AF]">
          Demo mode — invitations are stored locally and not sent via email.
        </p>
      </header>

      <div className="flex items-center gap-2 p-3 rounded-xl border border-[#047857]/30 bg-[#047857]/5 text-xs text-[#047857] dark:text-[#34D399]">
        <ShieldCheck className="w-4 h-4 shrink-0" />
        <span>
          Backend not connected. Use the{' '}
          <button
            type="button"
            onClick={() => navigate('/auth')}
            className="font-semibold underline"
          >
            demo sign-in
          </button>{' '}
          to access the admin dashboard directly.
        </span>
      </div>

      <form
        onSubmit={sendInvitation}
        className="space-y-4 rounded-2xl border border-[#E2E8F0] bg-white p-5 dark:border-[#374151] dark:bg-[#111827]"
      >
        <label className="block text-sm font-medium">
          Invite email
          <input
            type="email"
            autoComplete="email"
            required
            value={email}
            onChange={(e) => setEmail(e.target.value)}
            className="mt-1.5 h-11 w-full rounded-xl border border-[#E2E8F0] bg-[#F7F9F8] px-3 dark:border-[#374151] dark:bg-[#1F2937]"
          />
        </label>
        <fieldset>
          <legend className="mb-2 text-sm font-medium">Permissions</legend>
          <div className="grid gap-2 sm:grid-cols-2">
            {PERMISSIONS.map((permission) => (
              <label
                key={permission.value}
                className="flex items-center gap-2 text-sm text-[#475569] dark:text-[#CBD5E1]"
              >
                <input
                  type="checkbox"
                  checked={permissions.includes(permission.value)}
                  onChange={() => togglePermission(permission.value)}
                  className="accent-[#047857]"
                />
                {permission.label}
              </label>
            ))}
          </div>
        </fieldset>
        <button
          type="submit"
          className="min-h-11 rounded-xl bg-[#047857] px-4 font-semibold text-white"
        >
          Create Demo Invitation
        </button>
      </form>

      {notice && (
        <p role="status" className="rounded-xl bg-[#047857]/10 p-3 text-sm text-[#047857]">
          {notice}
        </p>
      )}
      {error && (
        <p role="alert" className="rounded-xl bg-[#DC2626]/10 p-3 text-sm text-[#DC2626]">
          {error}
        </p>
      )}

      <section className="space-y-3">
        <h2 className="text-lg font-semibold">Recent Invitations</h2>
        {invitations.length === 0 ? (
          <p className="rounded-xl border border-[#E2E8F0] bg-white p-4 text-sm text-[#64748B] dark:border-[#374151] dark:bg-[#111827]">
            No invitations found.
          </p>
        ) : (
          invitations.map((invitation) => (
            <article
              key={invitation.id}
              className="flex flex-wrap items-center justify-between gap-3 rounded-xl border border-[#E2E8F0] bg-white p-4 dark:border-[#374151] dark:bg-[#111827]"
            >
              <div>
                <p className="font-medium">{invitation.intended_email}</p>
                <p className="text-xs text-[#64748B]">
                  {invitation.status} · Expires {new Date(invitation.expires_at).toLocaleString()}
                </p>
                <p className="mt-1 text-xs text-[#64748B]">
                  {invitation.permissions.join(', ') || 'No permissions selected'}
                </p>
              </div>
              {invitation.status === 'Pending' && (
                <button
                  type="button"
                  onClick={() => revokeInvitation(invitation.id)}
                  className="rounded-lg border border-[#E2E8F0] px-3 py-2 text-sm font-medium text-[#DC2626]"
                >
                  Revoke
                </button>
              )}
            </article>
          ))
        )}
      </section>
    </div>
  );
};
