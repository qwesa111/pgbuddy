import React from 'react';
import { Navigate, useLocation } from 'react-router-dom';
import { useAuth } from './AuthContext';
import type { UserRole } from '../types/pgfinder';

export const RequireRole: React.FC<{
  role: UserRole;
  superAdminOnly?: boolean;
  children: React.ReactNode;
}> = ({ role, superAdminOnly = false, children }) => {
  const { loading, profileLoading, profileLoadError, refreshProfile, user, assuranceLevel, role: databaseRole, profile } = useAuth();
  const location = useLocation();

  if (loading || (user && profileLoading)) {
    return <div className="min-h-screen grid place-items-center text-sm text-[#64748B]">Loading account…</div>;
  }
  if (!user) return <Navigate to="/auth" replace state={{ from: location }} />;
  if (profileLoadError) {
    return (
      <div className="min-h-screen grid place-items-center p-4 text-sm text-[#64748B]">
        <div className="max-w-sm space-y-3 text-center">
          <p>We couldn’t verify your account details. Access is blocked until they can be loaded.</p>
          <button type="button" onClick={() => void refreshProfile()} className="rounded-lg bg-[#047857] px-4 py-2 font-semibold text-white">
            Retry
          </button>
        </div>
      </div>
    );
  }
  if (!profile || profile.registration_status !== 'COMPLETED') {
    return <Navigate to="/auth" replace state={{ registrationResume: true }} />;
  }
  if (profile.account_status !== 'ACTIVE') {
    return <Navigate to="/auth" replace state={{ accountDenied: true }} />;
  }
  if (superAdminOnly ? databaseRole !== 'SUPER_ADMIN' : databaseRole !== role) {
    const target = databaseRole === 'PG_OWNER'
      ? '/owner/dashboard'
      : databaseRole === 'TENANT'
        ? '/tenant/home'
        : '/';
    return <Navigate to={target} replace />;
  }
  if (superAdminOnly && assuranceLevel !== 'aal2') {
    return <Navigate to="/auth" replace state={{ adminMfaRequired: true }} />;
  }
  return <>{children}</>;
};
