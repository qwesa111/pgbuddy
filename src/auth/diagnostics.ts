export type AuthOperation =
  | 'OTP_SEND'
  | 'OTP_VERIFY'
  | 'SESSION_VALIDATION'
  | 'PASSWORD_UPDATE'
  | 'REGISTRATION_COMPLETE'
  | 'PROFILE_FETCH'
  | 'ROLE_FETCH'
  | 'LOGIN'
  | 'RECOVERY_SEND'
  | 'RECOVERY_VERIFY'
  | 'PASSWORD_RESET'
  | 'ROUTE_AUTHORIZATION';

export function logAuthFailure(operation: AuthOperation, error: unknown): void {
  if (!import.meta.env.DEV) return;

  const record =
    typeof error === 'object' && error !== null ? (error as Record<string, unknown>) : {};
  const message =
    typeof record.message === 'string'
      ? record.message
          .replace(/\b[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}\b/gi, '[email]')
          .replace(/\b\d{6,8}\b/g, '[code]')
          .slice(0, 240)
      : 'Unknown authentication error';

  console.warn(`[Supabase Auth] ${operation} failed`, {
    status: typeof record.status === 'number' ? record.status : undefined,
    code: typeof record.code === 'string' ? record.code : undefined,
    message,
  });
}
