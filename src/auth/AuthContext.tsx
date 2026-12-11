import React, { createContext, useCallback, useContext, useEffect, useMemo, useRef, useState } from 'react';
import type { Session } from '@supabase/supabase-js';
import { supabase } from '../lib/supabase';
import type { DatabaseRole } from './roles';
import { logAuthFailure } from './diagnostics';

export type AuthRole = DatabaseRole;
export type AccountGender = 'MALE' | 'FEMALE' | 'OTHER' | 'PREFER_NOT_TO_SAY';

export interface AuthAccountContext {
  user_id: string;
  email: string;
  email_confirmed: boolean;
  full_name: string | null;
  mobile_number: string | null;
  gender: AccountGender | null;
  preferred_language: 'en' | 'te' | 'hi';
  city: string | null;
  password_set: boolean;
  registration_status: 'INCOMPLETE' | 'COMPLETED';
  account_status: 'ACTIVE' | 'SUSPENDED' | 'DEACTIVATED';
  created_at: string;
  role: AuthRole | null;
  owner_approval_status: string | null;
  admin_permissions: string[];
  is_super_admin: boolean;
  aal: string | null;
}

interface AuthContextValue {
  session: Session | null;
  account: AuthAccountContext | null;
  loading: boolean;
  error: string | null;
  refreshAccount: () => Promise<AuthAccountContext | null>;
  clearError: () => void;
}

const AuthContext = createContext<AuthContextValue | undefined>(undefined);

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null;
}

export function parseAuthAccountContext(value: unknown): AuthAccountContext | null {
  if (!isRecord(value)) return null;

  const role = value.role;
  const language = value.preferred_language;
  const registrationStatus = value.registration_status;
  const accountStatus = value.account_status;
  const permissions = value.admin_permissions;
  const gender = value.gender;

  if (
    typeof value.user_id !== 'string' ||
    typeof value.email !== 'string' ||
    typeof value.email_confirmed !== 'boolean' ||
    (role !== null && role !== 'OWNER' && role !== 'TENANT' && role !== 'SUPER_ADMIN') ||
    (language !== 'en' && language !== 'te' && language !== 'hi') ||
    (gender !== null && gender !== 'MALE' && gender !== 'FEMALE' &&
      gender !== 'OTHER' && gender !== 'PREFER_NOT_TO_SAY') ||
    (registrationStatus !== 'INCOMPLETE' && registrationStatus !== 'COMPLETED') ||
    (accountStatus !== 'ACTIVE' && accountStatus !== 'SUSPENDED' && accountStatus !== 'DEACTIVATED') ||
    !Array.isArray(permissions) ||
    !permissions.every((permission) => typeof permission === 'string') ||
    typeof value.password_set !== 'boolean' ||
    typeof value.is_super_admin !== 'boolean' ||
    typeof value.created_at !== 'string'
  ) {
    return null;
  }

  return {
    user_id: value.user_id,
    email: value.email,
    email_confirmed: value.email_confirmed,
    full_name: typeof value.full_name === 'string' ? value.full_name : null,
    mobile_number: typeof value.mobile_number === 'string' ? value.mobile_number : null,
    gender,
    preferred_language: language,
    city: typeof value.city === 'string' ? value.city : null,
    password_set: value.password_set,
    registration_status: registrationStatus,
    account_status: accountStatus,
    created_at: value.created_at,
    role,
    owner_approval_status:
      typeof value.owner_approval_status === 'string' ? value.owner_approval_status : null,
    admin_permissions: permissions,
    is_super_admin: value.is_super_admin,
    aal: typeof value.aal === 'string' ? value.aal : null,
  };
}

export const AuthProvider: React.FC<{ children: React.ReactNode }> = ({ children }) => {
  const [session, setSession] = useState<Session | null>(null);
  const [sessionReady, setSessionReady] = useState(false);
  const [account, setAccount] = useState<AuthAccountContext | null>(null);
  const [accountLoading, setAccountLoading] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const accountRequestId = useRef(0);
  // Track the last user-id we loaded an account for so we never wipe a
  // freshly-verified registration session when the same user re-authenticates.
  const loadedForUserId = useRef<string | null>(null);

  useEffect(() => {
    let active = true;
    let authEventReceived = false;
    const {
      data: { subscription },
    } = supabase.auth.onAuthStateChange((event, nextSession) => {
      authEventReceived = true;
      accountRequestId.current += 1;

      const nextUserId = nextSession?.user.id ?? null;
      const prevUserId = loadedForUserId.current;

      // When the same user gets a new session (e.g. after OTP verification or
      // token refresh) we keep the existing account object so that
      // RegistrationForm is never unmounted mid-flow.
      const sameUser = nextUserId !== null && nextUserId === prevUserId;

      if (event === 'SIGNED_IN' && sameUser) {
        // Only update the session token; leave account and loading untouched.
        setSession(nextSession);
        return;
      }

      // For every other event (new user sign-in, sign-out, password recovery
      // session, etc.) reset account state so the new session is loaded fresh.
      setSession(nextSession);
      setAccount(null);
      loadedForUserId.current = null;
      setAccountLoading(Boolean(nextSession));
      setError(null);
    });

    void supabase.auth.getSession().then(({ data, error: sessionError }) => {
      if (!active) return;
      if (sessionError && !authEventReceived) {
        logAuthFailure('SESSION_VALIDATION', sessionError);
        setError('Could not restore your sign-in session. Please try again.');
      }
      if (!authEventReceived) setSession(data.session);
      setSessionReady(true);
    });

    return () => {
      active = false;
      subscription.unsubscribe();
    };
  }, []);

  const refreshAccount = useCallback(async (): Promise<AuthAccountContext | null> => {
    const requestId = ++accountRequestId.current;
    if (!session) {
      setAccount(null);
      loadedForUserId.current = null;
      setAccountLoading(false);
      return null;
    }

    setAccountLoading(true);
    setError(null);
    const { data, error: accountError } = await supabase.rpc('get_my_account_context');
    if (accountError) {
      logAuthFailure('PROFILE_FETCH', accountError);
      if (requestId !== accountRequestId.current) return null;
      setAccount(null);
      loadedForUserId.current = null;
      setError('Could not load your account security details. Please try again.');
      setAccountLoading(false);
      return null;
    }

    const parsedAccount = parseAuthAccountContext(data);
    if (requestId !== accountRequestId.current) return null;
    if (!parsedAccount) {
      logAuthFailure('PROFILE_FETCH', new Error('Invalid account context response'));
      setAccount(null);
      loadedForUserId.current = null;
      setError('Your account details are incomplete. Please contact support if this continues.');
    } else {
      setAccount(parsedAccount);
      loadedForUserId.current = parsedAccount.user_id;
    }
    setAccountLoading(false);
    return parsedAccount;
  }, [session]);

  useEffect(() => {
    if (!sessionReady) return;
    if (!session) {
      setAccount(null);
      loadedForUserId.current = null;
      setAccountLoading(false);
      return;
    }
    // Skip the fetch when we already have a valid account for this session user.
    if (loadedForUserId.current === session.user.id) {
      setAccountLoading(false);
      return;
    }
    void refreshAccount();
  }, [refreshAccount, session, sessionReady]);

  const value = useMemo<AuthContextValue>(
    () => ({
      session,
      account,
      loading: !sessionReady || accountLoading,
      error,
      refreshAccount,
      clearError: () => setError(null),
    }),
    [account, accountLoading, error, refreshAccount, session, sessionReady]
  );

  return <AuthContext.Provider value={value}>{children}</AuthContext.Provider>;
};

export function useAuth(): AuthContextValue {
  const context = useContext(AuthContext);
  if (!context) throw new Error('useAuth must be used inside AuthProvider');
  return context;
}
