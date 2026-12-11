import React from 'react';
import { Navigate, useLocation } from 'react-router-dom';
import type { UserRole } from '../types/pgfinder';
import { useAuth } from './AuthContext';
import { toDatabaseRole } from './roles';
import { logAuthFailure } from './diagnostics';

export const RequireRole: React.FC<{
  role: UserRole;
  superAdminOnly?: boolean;
  children: React.ReactNode;
}> = ({ role, superAdminOnly = false, children }) => {
  const { account, error, loading, refreshAccount, session } = useAuth();
  const location = useLocation();

  if (loading) {
    return (
      <main className="min-h-screen flex items-center justify-center bg-[#F7F9F8] dark:bg-[#0B1220]">
        <p role="status" className="text-sm text-[#64748B] dark:text-[#9CA3AF]">
          Checking your account…
        </p>
      </main>
    );
  }

  if (error) {
    return (
      <main className="min-h-screen flex flex-col items-center justify-center gap-3 bg-[#F7F9F8] px-5 dark:bg-[#0B1220]">
        <p role="alert" className="text-sm text-[#DC2626]">{error}</p>
        <button
          type="button"
          onClick={() => void refreshAccount()}
          className="rounded-lg bg-[#047857] px-4 py-2 text-sm font-semibold text-white"
        >
          Retry
        </button>
      </main>
    );
  }

  if (!session) {
    return <Navigate to="/auth" replace state={{ from: location }} />;
  }

  if (!account?.email_confirmed || account.registration_status !== 'COMPLETED' || !account.role) {
    return <Navigate to="/auth?mode=register" replace state={{ from: location }} />;
  }

  if (account.account_status !== 'ACTIVE') {
    return <Navigate to="/auth?mode=restricted" replace state={{ from: location }} />;
  }

  const expectedRole = toDatabaseRole(role);
  if (account.role !== expectedRole) {
    logAuthFailure('ROUTE_AUTHORIZATION', new Error('Authenticated role does not match route'));
    return <Navigate to="/" replace />;
  }

  if (role === 'SUPER_ADMIN' && account.aal !== 'aal2') {
    return <Navigate to="/auth?mode=admin-mfa" replace state={{ from: location }} />;
  }

  if (superAdminOnly && !account.is_super_admin) {
    return <Navigate to="/admin/dashboard" replace />;
  }

  return <>{children}</>;
};
