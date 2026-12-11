import React, { useEffect, useMemo, useRef, useState } from 'react';
import { useLocation, useNavigate, useSearchParams } from 'react-router-dom';
import { ArrowLeft, CheckCircle2, Eye, EyeOff, ShieldCheck } from 'lucide-react';
import { useAuth } from '../../auth/AuthContext';
import { parseAuthAccountContext } from '../../auth/AuthContext';
import type { DatabaseRole } from '../../auth/roles';
import { logAuthFailure } from '../../auth/diagnostics';
import { TurnstileCaptcha } from '../../auth/TurnstileCaptcha';
import { ThemeSwitch } from '../../components/ui/Primitives';
import { supabase } from '../../lib/supabase';
import { AdminInvitationPage } from './AdminInvitationPage';
import { RegistrationForm } from './RegistrationForm';

type AuthMode = 'login' | 'register' | 'forgot' | 'admin-mfa' | 'admin-invitation' | 'restricted';
type RecoveryStep = 'email' | 'otp' | 'password' | 'success';

function safeRoleRedirect(path: string | undefined, role: string | null): string {
  if (!path) {
    if (role === 'OWNER') return '/owner/dashboard';
    if (role === 'SUPER_ADMIN') return '/admin/dashboard';
    return '/tenant/home';
  }
  if (role === 'OWNER' && path.startsWith('/owner/')) return path;
  if (role === 'TENANT' && (path.startsWith('/tenant/') || path.startsWith('/join/'))) return path;
  if (role === 'SUPER_ADMIN' && path.startsWith('/admin/')) return path;
  return safeRoleRedirect(undefined, role);
}

export const AuthPage: React.FC = () => {
  const { clearError, refreshAccount } = useAuth();
  const navigate = useNavigate();
  const location = useLocation();
  const [searchParams] = useSearchParams();
  const initialMode = searchParams.get('mode');
  const [mode, setMode] = useState<AuthMode>(
    initialMode === 'register' || initialMode === 'forgot' || initialMode === 'admin-mfa' ||
    initialMode === 'admin-invitation' || initialMode === 'restricted'
      ? initialMode
      : 'login'
  );
  const [recoveryStep, setRecoveryStep] = useState<RecoveryStep>('email');
  const [email, setEmail] = useState('');
  const [otp, setOtp] = useState('');
  const [password, setPassword] = useState('');
  const [confirmPassword, setConfirmPassword] = useState('');
  const [showPassword, setShowPassword] = useState(false);
  const [error, setError] = useState('');
  const [info, setInfo] = useState('');
  const [busy, setBusy] = useState(false);
  const [resendAt, setResendAt] = useState(0);
  const [secondsRemaining, setSecondsRemaining] = useState(0);
  const [captchaToken, setCaptchaToken] = useState('');
  const [captchaWidgetVersion, setCaptchaWidgetVersion] = useState(0);
  const turnstileSiteKey = import.meta.env.VITE_TURNSTILE_SITE_KEY || '';
  const operationRef = useRef(false);

  const redirectPath = useMemo(() => {
    const state = location.state;
    if (typeof state !== 'object' || state === null || !('from' in state)) return undefined;
    const from = (state as { from?: { pathname?: unknown; search?: unknown } }).from;
    if (typeof from?.pathname !== 'string') return undefined;
    const search = typeof from.search === 'string' && from.search.startsWith('?') ? from.search : '';
    return `${from.pathname}${search}`;
  }, [location.state]);

  useEffect(() => {
    if (!resendAt) {
      setSecondsRemaining(0);
      return;
    }
    const updateCountdown = () => setSecondsRemaining(Math.max(0, Math.ceil((resendAt - Date.now()) / 1000)));
    updateCountdown();
    const timer = window.setInterval(updateCountdown, 1000);
    return () => window.clearInterval(timer);
  }, [resendAt]);

  const clearMessages = () => {
    setError('');
    setInfo('');
    clearError();
  };

  const changeMode = (nextMode: AuthMode) => {
    clearMessages();
    setMode(nextMode);
    setPassword('');
    setConfirmPassword('');
    setOtp('');
    setCaptchaToken('');
  };

  const readAccountAndRoute = async () => {
    const { data, error: accountError } = await supabase.rpc('get_my_account_context');
    if (accountError) {
      logAuthFailure('PROFILE_FETCH', accountError);
      setError('Your account details are not ready. Please try again or contact support.');
      return;
    }
    const account = parseAuthAccountContext(data);
    if (!account) {
      logAuthFailure('ROLE_FETCH', new Error('Invalid account context after login'));
      setError('Your account details are not ready. Please try again or contact support.');
      return;
    }
    if (account.account_status !== 'ACTIVE') {
      setMode('restricted');
      return;
    }
    if (account.registration_status === 'INCOMPLETE' || !account.role) {
      setMode('register');
      return;
    }
    if (account.role === 'SUPER_ADMIN' && account.aal !== 'aal2') {
      navigate('/auth?mode=admin-mfa', { replace: true });
      return;
    }
    navigate(safeRoleRedirect(redirectPath, account.role), { replace: true });
  };

  const signIn = async (event: React.FormEvent) => {
    event.preventDefault();
    clearMessages();
    if (operationRef.current) return;
    if (!email.trim() || !password) {
      setError('Enter your email and password.');
      return;
    }
    operationRef.current = true;
    setBusy(true);
    try {
      const { data, error: loginError } = await supabase.auth.signInWithPassword({
        email: email.trim().toLowerCase(),
        password,
      });
      if (loginError) {
        logAuthFailure('LOGIN', loginError);
        setError(loginError.status === 429 ? 'Too many attempts. Please wait and try again.' : 'Email or password is incorrect.');
        return;
      }
      if (!data.user || !data.session || data.user.id !== data.session.user.id) {
        logAuthFailure('SESSION_VALIDATION', new Error('Password login returned no matching session'));
        setError('Sign in could not be completed. Please try again.');
        return;
      }
      setPassword('');
      await readAccountAndRoute();
    } catch {
      logAuthFailure('LOGIN', new Error('Sign-in request failed'));
      setError('Sign in failed. Check your connection and try again.');
    } finally {
      operationRef.current = false;
      setBusy(false);
    }
  };

  const requestRecovery = async (event?: React.FormEvent) => {
    event?.preventDefault();
    clearMessages();
    if (operationRef.current) return;
    if (!email.includes('@')) {
      setError('Enter a valid email address.');
      return;
    }
    if (turnstileSiteKey && !captchaToken) {
      setError('Complete the security check before continuing.');
      return;
    }
    operationRef.current = true;
    setBusy(true);
    try {
      const { error: resetError } = await supabase.auth.resetPasswordForEmail(
        email.trim().toLowerCase(),
        captchaToken ? { captchaToken } : undefined
      );
      if (resetError) {
        logAuthFailure('RECOVERY_SEND', resetError);
        setError(resetError.status === 429
          ? 'Too many requests. Please wait and try again.'
          : 'If an account exists for this email, a recovery code will be sent.');
        return;
      }
      setRecoveryStep('otp');
      setOtp('');
      setResendAt(Date.now() + 60_000);
      setCaptchaToken('');
      setCaptchaWidgetVersion((version) => version + 1);
      setInfo('If an account exists for this email, a recovery code will be sent.');
    } catch (recoveryError) {
      logAuthFailure('RECOVERY_SEND', recoveryError);
      setError('We could not request password recovery. Check your connection and try again.');
    } finally {
      operationRef.current = false;
      setBusy(false);
    }
  };

  const verifyRecoveryOtp = async (event: React.FormEvent) => {
    event.preventDefault();
    clearMessages();
    if (operationRef.current) return;
    if (!/^\d{6}$/.test(otp)) {
      setError('Enter the six-digit recovery code.');
      return;
    }
    operationRef.current = true;
    setBusy(true);
    try {
      const { error: verifyError, data } = await supabase.auth.verifyOtp({
        email: email.trim().toLowerCase(),
        token: otp,
        type: 'recovery',
      });
      if (verifyError || !data.session) {
        if (verifyError) logAuthFailure('RECOVERY_VERIFY', verifyError);
        setError('The recovery code is invalid or expired. Request a new code and try again.');
        return;
      }
      if (!data.user || data.session.user.id !== data.user.id ||
        data.user.email?.toLowerCase() !== email.trim().toLowerCase()) {
        logAuthFailure('SESSION_VALIDATION', new Error('Recovery OTP returned an unexpected user'));
        setError('Your session could not be verified. Request a new recovery code.');
        return;
      }
      setOtp('');
      setResendAt(0);
      setRecoveryStep('password');
    } catch {
      logAuthFailure('RECOVERY_VERIFY', new Error('Recovery OTP verification failed'));
      setError('We could not verify that recovery code. Request a new one and try again.');
    } finally {
      operationRef.current = false;
      setBusy(false);
    }
  };

  const resetPassword = async (event: React.FormEvent) => {
    event.preventDefault();
    clearMessages();
    if (operationRef.current) return;
    if (password.length < 12) return setError('Use a password with at least 12 characters.');
    if (password !== confirmPassword) return setError('Passwords do not match.');
    operationRef.current = true;
    setBusy(true);
    try {
      const { data: sessionData, error: sessionError } = await supabase.auth.getSession();
      if (
        sessionError ||
        !sessionData.session ||
        sessionData.session.user.email?.toLowerCase() !== email.trim().toLowerCase()
      ) {
        if (sessionError) logAuthFailure('SESSION_VALIDATION', sessionError);
        setError('Your recovery session expired. Request a new recovery code.');
        return;
      }
      // Refresh the token before updating the password to avoid 422 on PUT /auth/v1/user.
      const { data: refreshedData, error: refreshError } = await supabase.auth.refreshSession();
      if (refreshError || !refreshedData.session) {
        logAuthFailure('SESSION_VALIDATION', refreshError ?? new Error('Session refresh failed'));
        setError('Your recovery session expired. Request a new recovery code.');
        return;
      }
      const { data: passwordData, error: passwordError } = await supabase.auth.updateUser({ password });
      if (passwordError) {
        logAuthFailure('PASSWORD_RESET', passwordError);
        setError('We could not reset the password. Choose a different password and try again.');
        return;
      }
      if (!passwordData.user) {
        logAuthFailure('PASSWORD_RESET', new Error('Password reset returned no user'));
        setError('The password response could not be verified. Please try again.');
        return;
      }
      setPassword('');
      setConfirmPassword('');
      const { error: signOutError } = await supabase.auth.signOut({ scope: 'global' });
      setRecoveryStep('success');
      if (signOutError) {
        logAuthFailure('SESSION_VALIDATION', signOutError);
        setInfo('Password changed, but other sessions could not be signed out. Sign in again after closing this page.');
      }
    } catch (passwordResetError) {
      logAuthFailure('PASSWORD_RESET', passwordResetError);
      setError('Password recovery failed. Check your connection and try again.');
    } finally {
      operationRef.current = false;
      setBusy(false);
    }
  };

  const changeRecoveryEmail = async (): Promise<boolean> => {
    if (operationRef.current) return false;
    clearMessages();
    operationRef.current = true;
    setBusy(true);
    try {
      if (recoveryStep === 'password') {
        const { error: signOutError } = await supabase.auth.signOut();
        if (signOutError) {
          logAuthFailure('SESSION_VALIDATION', signOutError);
          setError('Could not safely reset recovery. Please sign out and try again.');
          return false;
        }
      }
      setRecoveryStep('email');
      setOtp('');
      setPassword('');
      setConfirmPassword('');
      setResendAt(0);
      setCaptchaToken('');
      return true;
    } catch (recoveryError) {
      logAuthFailure('SESSION_VALIDATION', recoveryError);
      setError('Could not reset recovery. Please try again.');
      return false;
    } finally {
      operationRef.current = false;
      setBusy(false);
    }
  };

  const leaveRecovery = async () => {
    if (recoveryStep === 'password' && !(await changeRecoveryEmail())) return;
    changeMode('login');
  };

  const beginRegistration = () => {
    clearMessages();
    setMode('register');
    setPassword('');
    setConfirmPassword('');
  };

  const submitButton = (label: string) => (
    <button
      type="submit"
      disabled={busy}
      className="w-full min-h-12 rounded-xl bg-[#047857] hover:bg-[#065F46] disabled:opacity-60 dark:bg-[#34D399] dark:hover:bg-[#10B981] text-white dark:text-[#0B1220] text-sm font-semibold transition-colors"
    >
      {busy ? 'Please wait…' : label}
    </button>
  );

  const passwordFields = (showConfirm = true) => (
    <>
      <label className="block text-xs font-medium">
        Password
        <div className="relative mt-1.5">
          <input
            type={showPassword ? 'text' : 'password'}
            value={password}
            onChange={(event) => setPassword(event.target.value)}
            autoComplete={mode === 'login' ? 'current-password' : 'new-password'}
            minLength={12}
            required
            className="w-full h-12 pl-3 pr-11 rounded-xl border border-[#E2E8F0] dark:border-[#374151] bg-[#F7F9F8] dark:bg-[#1F2937] text-sm"
          />
          <button
            type="button"
            onClick={() => setShowPassword((shown) => !shown)}
            aria-label={showPassword ? 'Hide password' : 'Show password'}
            className="absolute right-3 top-1/2 -translate-y-1/2 text-[#64748B]"
          >
            {showPassword ? <EyeOff size={18} /> : <Eye size={18} />}
          </button>
        </div>
      </label>
      {showConfirm && (
        <label className="block text-xs font-medium">
          Confirm password
          <input
            type="password"
            value={confirmPassword}
            onChange={(event) => setConfirmPassword(event.target.value)}
            autoComplete="new-password"
            minLength={12}
            required
            className="mt-1.5 w-full h-12 px-3 rounded-xl border border-[#E2E8F0] dark:border-[#374151] bg-[#F7F9F8] dark:bg-[#1F2937] text-sm"
          />
        </label>
      )}
      <p className="text-xs text-[#64748B] dark:text-[#9CA3AF]">Use at least 12 characters. Password managers and paste are supported.</p>
    </>
  );

  const currentForm = () => {
    if (mode === 'restricted') {
      return (
        <section className="text-center">
          <ShieldCheck className="mx-auto mb-3 text-[#DC2626]" size={34} />
          <h1 className="text-xl font-bold">Account access restricted</h1>
          <p className="mt-2 text-sm text-[#64748B]">This account cannot access PG Finder right now. Contact support for help.</p>
          <button type="button" onClick={() => void supabase.auth.signOut().then(() => navigate('/'))} className="mt-5 w-full min-h-12 rounded-xl bg-[#047857] text-white">Sign out</button>
        </section>
      );
    }

    if (mode === 'admin-mfa') {
      return <AdminMfaStep onComplete={() => navigate('/admin/dashboard', { replace: true })} />;
    }
    if (mode === 'admin-invitation') return <AdminInvitationPage />;

    if (mode === 'register') {
      return (
        <RegistrationForm
          onLogin={(loginEmail) => {
            setEmail(loginEmail);
            changeMode('login');
          }}
          onExistingAccount={(loginEmail) => {
            setEmail(loginEmail);
            changeMode('login');
            setInfo('This account is already registered. Please log in with your password.');
          }}
          onRegistered={(role: DatabaseRole) => {
            navigate(safeRoleRedirect(redirectPath, role), { replace: true });
          }}
          onForgotPassword={(recoveryEmail) => {
            setEmail(recoveryEmail);
            setRecoveryStep('email');
            changeMode('forgot');
          }}
        />
      );
    }

    if (mode === 'forgot') {
      if (recoveryStep === 'success') {
        return (
          <section className="text-center">
            <CheckCircle2 className="mx-auto mb-3 text-[#047857]" size={36} />
            <h1 className="text-xl font-bold">Password reset complete</h1>
            <p className="mt-2 text-sm text-[#64748B]">Sign in with your new password. Other access tokens may remain valid until they expire.</p>
            <button type="button" onClick={() => { setRecoveryStep('email'); changeMode('login'); }} className="mt-5 w-full min-h-12 rounded-xl bg-[#047857] text-white">Back to sign in</button>
          </section>
        );
      }
      return (
        <form
          onSubmit={(event) => {
            if (recoveryStep === 'email') return void requestRecovery(event);
            if (recoveryStep === 'otp') return void verifyRecoveryOtp(event);
            return void resetPassword(event);
          }}
          className="space-y-4"
        >
          <div>
            <h1 className="text-xl font-bold">Reset your password</h1>
            <p className="mt-1 text-sm text-[#64748B]">
              If an account exists for this email, a recovery code will be sent.
            </p>
          </div>
          <label className="block text-xs font-medium">
            Email address
            <input
              type="email"
              value={email}
              onChange={(event) => setEmail(event.target.value)}
              autoComplete="email"
              readOnly={recoveryStep !== 'email'}
              required
              className="mt-1.5 h-12 w-full rounded-xl border border-[#E2E8F0] bg-[#F7F9F8] px-3 text-sm dark:border-[#374151] dark:bg-[#1F2937]"
            />
          </label>

          {recoveryStep === 'email' && (
            <>
              {turnstileSiteKey && <TurnstileCaptcha key={`recovery-email-${captchaWidgetVersion}`} siteKey={turnstileSiteKey} onToken={setCaptchaToken} />}
              {submitButton('Send recovery code')}
            </>
          )}

          {recoveryStep === 'otp' && (
            <>
              <label htmlFor="recovery-otp" className="block text-xs font-medium">Six-digit recovery code</label>
              <input
                id="recovery-otp"
                type="text"
                inputMode="numeric"
                autoComplete="one-time-code"
                pattern="[0-9]{6}"
                maxLength={6}
                value={otp}
                onChange={(event) => setOtp(event.target.value.replace(/\D/g, '').slice(0, 6))}
                required
                className="h-14 w-full rounded-xl border border-[#E2E8F0] bg-[#F7F9F8] text-center font-mono text-2xl tracking-[0.35em] dark:border-[#374151] dark:bg-[#1F2937]"
              />
              {turnstileSiteKey && <TurnstileCaptcha key={`recovery-otp-${captchaWidgetVersion}`} siteKey={turnstileSiteKey} onToken={setCaptchaToken} />}
              {submitButton('Verify recovery code')}
              <button type="button" disabled={secondsRemaining > 0 || busy} onClick={() => void requestRecovery()} className="min-h-11 w-full text-xs text-[#047857] disabled:text-[#94A3B8]">
                {secondsRemaining ? `Resend code in 00:${String(secondsRemaining).padStart(2, '0')}` : 'Resend code'}
              </button>
            </>
          )}

          {recoveryStep === 'password' && (
            <>
              <h2 className="text-base font-semibold">Choose a new password</h2>
              {passwordFields()}
              {submitButton('Reset password')}
            </>
          )}

          {recoveryStep !== 'email' && (
            <button type="button" disabled={busy} onClick={() => void changeRecoveryEmail()} className="min-h-11 w-full text-xs text-[#64748B]">
              Change email
            </button>
          )}
          <button type="button" disabled={busy} onClick={() => void leaveRecovery()} className="min-h-11 w-full text-xs text-[#64748B] disabled:opacity-60">
            Back to sign in
          </button>
        </form>
      );
    }

    return (
      <form onSubmit={signIn} className="space-y-4">
        <div>
          <h1 className="text-xl font-bold">Sign in to PG Finder</h1>
          <p className="mt-1 text-sm text-[#64748B]">Use your verified email and password.</p>
        </div>
        <label className="block text-xs font-medium">Email address
          <input type="email" value={email} onChange={(event) => setEmail(event.target.value)} autoComplete="email" required className="mt-1.5 w-full h-12 px-3 rounded-xl border border-[#E2E8F0] dark:border-[#374151] bg-[#F7F9F8] dark:bg-[#1F2937] text-sm" />
        </label>
        {passwordFields(false)}
        <button type="button" onClick={() => { setRecoveryStep('email'); changeMode('forgot'); }} className="w-full text-right text-xs text-[#047857]">Forgot password?</button>
        {submitButton('Sign in')}
        <button type="button" onClick={beginRegistration} className="w-full text-xs text-[#64748B]">New to PG Finder? Create an account</button>
      </form>
    );
  };

  return (
    <div className="min-h-screen bg-[#F7F9F8] dark:bg-[#0B1220] text-[#111827] dark:text-[#F9FAFB] flex flex-col">
      <header className="h-14 border-b border-[#E2E8F0] dark:border-[#374151] bg-white dark:bg-[#111827] px-4 sm:px-6 flex items-center justify-between">
        <button type="button" onClick={() => navigate('/')} className="inline-flex items-center gap-2 text-sm font-medium text-[#64748B]">
          <ArrowLeft className="w-4 h-4" />
          <span className="font-bold text-[#047857] dark:text-[#34D399]">PG Finder</span>
        </button>
        <ThemeSwitch compact />
      </header>
      <div className="flex-1 flex items-center justify-center p-4 sm:p-6">
        <main className="w-full max-w-md rounded-2xl border border-[#E2E8F0] dark:border-[#374151] bg-white dark:bg-[#111827] p-6">
          {currentForm()}
          {error && <p role="alert" className="mt-4 p-3 rounded-xl bg-[#DC2626]/10 text-[#DC2626] text-sm">{error}</p>}
          {info && <p role="status" className="mt-4 p-3 rounded-xl bg-[#047857]/10 text-[#047857] text-sm flex items-start gap-2"><CheckCircle2 className="w-4 h-4 shrink-0 mt-0.5" /><span>{info}</span></p>}
          {mode !== 'admin-mfa' && mode !== 'admin-invitation' && mode !== 'restricted' && mode !== 'register' && (
            <p className="mt-4 text-center text-[11px] text-[#64748B]">Your password is securely managed by Supabase Auth.</p>
          )}
        </main>
      </div>
    </div>
  );
};

const AdminMfaStep: React.FC<{ onComplete: () => void }> = ({ onComplete }) => {
  const { refreshAccount, session } = useAuth();
  const [factorId, setFactorId] = useState('');
  const [challengeId, setChallengeId] = useState('');
  const [qrCode, setQrCode] = useState('');
  const [code, setCode] = useState('');
  const [loading, setLoading] = useState(true);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');

  useEffect(() => {
    let active = true;
    const setup = async () => {
      if (!session) {
        setError('An authorized administrator session is required.');
        setLoading(false);
        return;
      }

      const { data: accountContext, error: accountError } = await supabase.rpc('get_my_account_context');
      if (
        accountError ||
        !accountContext ||
        typeof accountContext !== 'object' ||
        !('role' in accountContext) ||
        accountContext.role !== 'SUPER_ADMIN'
      ) {
        setError('An authorized administrator session is required.');
        setLoading(false);
        return;
      }

      const { data, error: listError } = await supabase.auth.mfa.listFactors();
      if (listError) {
        setError('Could not load authenticator setup. Please try again.');
        setLoading(false);
        return;
      }

      const totpFactors = data.all.filter((factor) => factor.factor_type === 'totp');
      const verifiedFactor = totpFactors.find((factor) => factor.status === 'verified');
      if (verifiedFactor) {
        const { data: challenge, error: challengeError } = await supabase.auth.mfa.challenge({
          factorId: verifiedFactor.id,
        });
        if (challengeError || !challenge) {
          setError('Could not start authenticator verification. Please try again.');
        } else if (active) {
          setFactorId(verifiedFactor.id);
          setChallengeId(challenge.id);
        }
        setLoading(false);
        return;
      }

      const unverifiedFactor = totpFactors.find((factor) => factor.status === 'unverified');
      if (unverifiedFactor) {
        const { error: unenrollError } = await supabase.auth.mfa.unenroll({ factorId: unverifiedFactor.id });
        if (unenrollError) {
          setError('Could not clear an unfinished authenticator setup. Please try again.');
          setLoading(false);
          return;
        }
      }
      const { data: enrollment, error: enrollError } = await supabase.auth.mfa.enroll({
        factorType: 'totp',
        friendlyName: 'PG Finder administrator',
      });
      if (enrollError || !enrollment?.totp) {
        setError('Could not set up an authenticator. Please try again.');
      } else if (active) {
        setFactorId(enrollment.id);
        setQrCode(enrollment.totp.qr_code);
      }
      setLoading(false);
    };

    void setup();
    return () => {
      active = false;
    };
  }, [session]);

  const verify = async (event: React.FormEvent) => {
    event.preventDefault();
    setError('');
    if (!/^\d{6}$/.test(code) || !factorId) {
      setError('Enter the six-digit authenticator code.');
      return;
    }
    setBusy(true);
    try {
      let activeChallengeId = challengeId;
      if (!activeChallengeId) {
        const { data: challenge, error: challengeError } = await supabase.auth.mfa.challenge({ factorId });
        if (challengeError || !challenge) {
          setError('Could not verify the authenticator code. Try again.');
          return;
        }
        activeChallengeId = challenge.id;
      }
      const { error: verifyError } = await supabase.auth.mfa.verify({
        factorId,
        challengeId: activeChallengeId,
        code,
      });
      if (verifyError) {
        setError('That authenticator code is invalid or expired.');
        return;
      }
      await refreshAccount();
      onComplete();
    } catch {
      setError('Authenticator verification failed. Check your connection and try again.');
    } finally {
      setBusy(false);
    }
  };

  return (
    <section className="space-y-4">
      <div className="text-center">
        <ShieldCheck className="mx-auto mb-2 text-[#047857]" size={32} />
        <h1 className="text-xl font-bold">Administrator verification</h1>
        <p className="mt-1 text-sm text-[#64748B]">Set up or verify your authenticator before opening admin tools.</p>
      </div>
      {loading ? <p role="status" className="text-center text-sm text-[#64748B]">Loading secure setup…</p> : (
        <form onSubmit={verify} className="space-y-4">
          {qrCode && <div className="text-center"><img src={qrCode} alt="Scan this authenticator QR code" className="mx-auto max-w-48 rounded-lg border p-2" /><p className="mt-2 text-xs text-[#64748B]">Scan with an authenticator app, then enter its six-digit code.</p></div>}
          <label className="block text-xs font-medium">Authenticator code
            <input value={code} onChange={(event) => setCode(event.target.value.replace(/\D/g, '').slice(0, 6))} inputMode="numeric" autoComplete="one-time-code" maxLength={6} required className="mt-1.5 w-full h-12 px-3 text-center tracking-[0.4em] rounded-xl border border-[#E2E8F0] bg-[#F7F9F8] dark:bg-[#1F2937]" />
          </label>
          <button type="submit" disabled={busy} className="w-full min-h-12 rounded-xl bg-[#047857] text-white disabled:opacity-60">{busy ? 'Verifying…' : 'Verify and continue'}</button>
        </form>
      )}
      {error && <p role="alert" className="text-sm text-[#DC2626]">{error}</p>}
    </section>
  );
};
