import React, { useEffect, useRef, useState } from 'react';
import { Building2, CheckCircle2, MailCheck, UserRound } from 'lucide-react';
import { useAuth, parseAuthAccountContext } from '../../auth/AuthContext';
import type { AccountGender } from '../../auth/AuthContext';
import { getAuthCopy } from '../../auth/authCopy';
import { logAuthFailure } from '../../auth/diagnostics';
import type { DatabaseRole } from '../../auth/roles';
import { TurnstileCaptcha } from '../../auth/TurnstileCaptcha';
import { INDIAN_CITIES } from '../../data/demoData';
import { isValidIndianMobile } from '../../utils/formatters';
import { useTenantLanguage } from '../../utils/tenantI18n';
import { supabase } from '../../lib/supabase';

const EMAIL_OTP_LENGTH = 8;
const TERMS_VERSION = 'v1';
const PRIVACY_VERSION = 'v1';

interface RegistrationFormData {
  role: 'OWNER' | 'TENANT';
  fullName: string;
  mobileNumber: string;
  gender: AccountGender | '';
  city: string;
  email: string;
  password: string;
  confirmPassword: string;
  preferredLanguage: 'en' | 'te' | 'hi';
  referralCode: string;
  acceptedTerms: boolean;
  acceptedPrivacy: boolean;
}

type EmailVerificationState = 'IDLE' | 'SENDING' | 'OTP_SENT' | 'VERIFYING' | 'VERIFIED';
type RegistrationState = 'IDLE' | 'COMPLETING';
type AuthDiagnosticError = { code?: string; message?: string; status?: number };

interface RegistrationFormProps {
  onLogin: (email: string) => void;
  onExistingAccount: (email: string) => void;
  onRegistered: (role: DatabaseRole) => void;
  onForgotPassword: (email: string) => void;
}

const inputClass =
  'mt-1.5 h-12 w-full rounded-lg border border-[#E2E8F0] bg-white px-3 text-sm text-[#111827] outline-none focus:border-[#047857] focus:ring-2 focus:ring-[#047857]/15 disabled:cursor-not-allowed disabled:bg-[#F1F5F9] disabled:text-[#64748B] dark:border-[#374151] dark:bg-[#1F2937] dark:text-[#F9FAFB] dark:disabled:bg-[#111827]';

function normalizeEmail(email: string): string {
  return email.trim().toLowerCase();
}

function normalizeMobile(mobile: string): string | null {
  const digits = mobile.replace(/\D/g, '');
  const national = digits.length === 12 && digits.startsWith('91') ? digits.slice(2) : digits;
  return isValidIndianMobile(national) ? `+91${national}` : null;
}

function mobileInputValue(mobile: string | null): string {
  if (!mobile) return '';
  return mobile.replace(/\D/g, '').replace(/^91(?=\d{10}$)/, '');
}

function authErrorMessage(
  error: AuthDiagnosticError,
  operation: 'OTP_SEND' | 'OTP_VERIFY' | 'PASSWORD_UPDATE' | 'REGISTRATION_COMPLETE',
  t: (key: Parameters<typeof getAuthCopy>[1]) => string
): string {
  const code = error.code?.toLowerCase() || '';
  const message = error.message?.toLowerCase() || '';

  if (code.includes('rate_limit') || error.status === 429 || message.includes('too many')) {
    return 'Too many requests. Please wait a moment and try again.';
  }
  if (operation === 'OTP_VERIFY') return t('otpExpired');
  if (operation === 'PASSWORD_UPDATE') {
    if (code.includes('weak_password') || message.includes('weak password')) return t('passwordShort');
    if (code.includes('same_password')) return 'Choose a password different from your current password.';
    if (code.includes('reauthentication')) return t('sessionExpired');
    return 'Password could not be saved. Check the requirements and try again.';
  }
  if (operation === 'REGISTRATION_COMPLETE') return t('registrationFailed');
  return 'Could not send a verification code. Check your email and try again.';
}

function isRateLimited(error: AuthDiagnosticError): boolean {
  return error.status === 429 ||
    Boolean(error.code?.toLowerCase().includes('rate_limit')) ||
    Boolean(error.message?.toLowerCase().includes('too many'));
}

export const RegistrationForm: React.FC<RegistrationFormProps> = ({
  onLogin,
  onExistingAccount,
  onRegistered,
  onForgotPassword,
}) => {
  const { account, refreshAccount, session } = useAuth();
  const { language, setLanguage } = useTenantLanguage();
  const t = (key: Parameters<typeof getAuthCopy>[1]) => getAuthCopy(language, key);
  const [form, setForm] = useState<RegistrationFormData>({
    role: 'TENANT',
    fullName: '',
    mobileNumber: '',
    gender: '',
    city: '',
    email: '',
    password: '',
    confirmPassword: '',
    preferredLanguage: language,
    referralCode: '',
    acceptedTerms: false,
    acceptedPrivacy: false,
  });
  const [verificationState, setVerificationState] = useState<EmailVerificationState>('IDLE');
  const [otpSentForEmail, setOtpSentForEmail] = useState<string | null>(null);
  // verifiedEmailRef holds the verified email across AuthContext re-renders.
  // When onAuthStateChange fires after verifyOtp(), AuthContext sets account=null
  // briefly. Without this ref the isEmailVerified derived value would flip to
  // false, disabling the password fields. The ref is the source of truth;
  // verifiedEmail state drives re-renders.
  const verifiedEmailRef = useRef<string | null>(null);
  const [verifiedEmail, setVerifiedEmailState] = useState<string | null>(null);
  const setVerifiedEmail = (email: string | null) => {
    verifiedEmailRef.current = email;
    setVerifiedEmailState(email);
  };
  const [otp, setOtp] = useState('');
  const [resendAt, setResendAt] = useState(0);
  const [secondsRemaining, setSecondsRemaining] = useState(0);
  const [passwordAlreadySet, setPasswordAlreadySet] = useState(false);
  const [savedPassword, setSavedPassword] = useState<string | null>(null);
  const [lockedRole, setLockedRole] = useState(false);
  const [registrationState, setRegistrationState] = useState<RegistrationState>('IDLE');
  const [captchaToken, setCaptchaToken] = useState('');
  const [captchaVersion, setCaptchaVersion] = useState(0);
  const [showPasswords, setShowPasswords] = useState(false);
  const [error, setError] = useState('');
  const [notice, setNotice] = useState('');
  const [fieldErrors, setFieldErrors] = useState<Record<string, string>>({});
  const operationRef = useRef(false);
  const resumedUserId = useRef<string | null>(null);
  const otpInput = useRef<HTMLInputElement>(null);
  const turnstileSiteKey = import.meta.env.VITE_TURNSTILE_SITE_KEY || '';

  const normalizedEmail = normalizeEmail(form.email);
  // isEmailVerified: do NOT check session.user.email_confirmed_at here.
  // Supabase does not always populate that field in the JWT immediately after
  // verifyOtp(). The authoritative check is done server-side by the RPC.
  // Use verifiedEmailRef (not state) so a transient account=null from
  // AuthContext does not flip this to false and disable the password fields.
  const isEmailVerified =
    verificationState === 'VERIFIED' &&
    verifiedEmailRef.current !== null &&
    verifiedEmailRef.current === normalizedEmail &&
    session !== null &&
    session.user.email?.toLowerCase() === normalizedEmail;
  const passwordUpdatedForCurrentValue = savedPassword !== null && savedPassword === form.password;
  const busy = verificationState === 'SENDING' ||
    verificationState === 'VERIFYING' ||
    registrationState === 'COMPLETING';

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

  useEffect(() => {
    if (!otpSentForEmail || verifiedEmail) return;
    otpInput.current?.focus();
  }, [otpSentForEmail, verifiedEmail]);

  // Resume guard: only run once per user_id, and only when account is fully
  // loaded (not null). This prevents the transient account=null from
  // AuthContext (fired by onAuthStateChange after verifyOtp) from clearing
  // the verified email state.
  useEffect(() => {
    if (
      !session ||
      !account ||
      account.user_id !== session.user.id ||
      account.registration_status !== 'INCOMPLETE' ||
      account.role === 'SUPER_ADMIN' ||
      !account.email_confirmed ||
      resumedUserId.current === account.user_id
    ) {
      return;
    }

    resumedUserId.current = account.user_id;
    setForm((current) => ({
      ...current,
      role: account.role === 'OWNER' || account.role === 'TENANT' ? account.role : current.role,
      fullName: current.fullName || account.full_name || '',
      mobileNumber: current.mobileNumber || mobileInputValue(account.mobile_number),
      gender: current.gender || account.gender || '',
      city: current.city || account.city || '',
      email: account.email,
      preferredLanguage: account.preferred_language,
    }));
    // Only set verifiedEmail if not already verified (don't overwrite a
    // freshly-verified email with the account's stored email).
    if (verifiedEmailRef.current === null) {
      setVerifiedEmail(account.email.toLowerCase());
      setOtpSentForEmail(account.email.toLowerCase());
    }
    setPasswordAlreadySet(account.password_set);
    setLockedRole(account.role === 'OWNER' || account.role === 'TENANT');
    setVerificationState('VERIFIED');
  }, [account, session]);

  const updateForm = <K extends keyof RegistrationFormData>(
    key: K,
    value: RegistrationFormData[K]
  ) => {
    setForm((current) => ({ ...current, [key]: value }));
    setFieldErrors((current) => ({ ...current, [key]: '' }));
  };

  const clearAlerts = () => {
    setError('');
    setNotice('');
  };

  const requestOtp = async () => {
    if (operationRef.current || secondsRemaining > 0) return;
    clearAlerts();
    const email = normalizeEmail(form.email);
    if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) {
      setFieldErrors((current) => ({ ...current, email: t('invalidEmail') }));
      return;
    }
    if (turnstileSiteKey && !captchaToken) {
      setError('Complete the security check before continuing.');
      return;
    }

    operationRef.current = true;
    setVerificationState('SENDING');
    try {
      const { error: sendError } = await supabase.auth.signInWithOtp({
        email,
        options: {
          shouldCreateUser: true,
          ...(captchaToken ? { captchaToken } : {}),
        },
      });
      if (sendError) {
        logAuthFailure('OTP_SEND', sendError);
        setError(authErrorMessage(sendError, 'OTP_SEND', t));
        setVerificationState(otpSentForEmail === email ? 'OTP_SENT' : 'IDLE');
        return;
      }

      setOtp('');
      setOtpSentForEmail(email);
      setVerifiedEmail(null);
      setVerificationState('OTP_SENT');
      setResendAt(Date.now() + 60_000);
      setCaptchaToken('');
      setCaptchaVersion((version) => version + 1);
      setNotice(t('otpSent'));
    } catch (sendError) {
      logAuthFailure('OTP_SEND', sendError);
      setError('Could not send a verification code. Check your connection and try again.');
      setVerificationState(otpSentForEmail === email ? 'OTP_SENT' : 'IDLE');
    } finally {
      operationRef.current = false;
    }
  };

  const verifyEmail = async () => {
    if (operationRef.current) return;
    clearAlerts();
    const email = normalizeEmail(form.email);
    if (otpSentForEmail !== email) {
      setError(t('verifyEmailFirst'));
      return;
    }
    if (!new RegExp(`^\\d{${EMAIL_OTP_LENGTH}}$`).test(otp)) {
      setFieldErrors((current) => ({ ...current, otp: t('invalidOtp') }));
      return;
    }

    operationRef.current = true;
    setVerificationState('VERIFYING');
    try {
      const { data, error: verifyError } = await supabase.auth.verifyOtp({
        email,
        token: otp,
        type: 'email',
      });
      if (verifyError) {
        logAuthFailure('OTP_VERIFY', verifyError);
        setError(authErrorMessage(verifyError, 'OTP_VERIFY', t));
        setVerificationState('OTP_SENT');
        return;
      }
      if (
        !data.session ||
        !data.user ||
        data.user.id !== data.session.user.id ||
        data.user.email?.toLowerCase() !== email
      ) {
        logAuthFailure('SESSION_VALIDATION', new Error('OTP response did not return a valid session'));
        setError(t('sessionExpired'));
        setVerificationState('OTP_SENT');
        return;
      }
      // Immediately refresh the session so the access token reflects the
      // newly confirmed email. This prevents the 422 on updateUser({password})
      // that occurs when the OTP-issued token has not yet been exchanged.
      await supabase.auth.refreshSession();

      setOtp('');
      setVerifiedEmail(email);
      setVerificationState('VERIFIED');

      const { data: accountData, error: accountError } = await supabase.rpc('get_my_account_context');
      if (accountError) {
        logAuthFailure('PROFILE_FETCH', accountError);
        setError('Email was verified, but your registration status could not be loaded. Complete registration to retry.');
        return;
      }
      const verifiedAccount = parseAuthAccountContext(accountData);
      if (
        !verifiedAccount ||
        verifiedAccount.user_id !== data.user.id ||
        verifiedAccount.email.toLowerCase() !== email
      ) {
        logAuthFailure('SESSION_VALIDATION', new Error('Account context does not match verified Auth user'));
        setError(t('sessionExpired'));
        return;
      }

      if (verifiedAccount.registration_status === 'COMPLETED') {
        const { error: signOutError } = await supabase.auth.signOut();
        if (signOutError) {
          logAuthFailure('SESSION_VALIDATION', signOutError);
          setError('This account is already registered. Sign out and log in with your password.');
          return;
        }
        onExistingAccount(email);
        return;
      }

      if (verifiedAccount.account_status !== 'ACTIVE' || verifiedAccount.role === 'SUPER_ADMIN') {
        setError('This account cannot be registered through public signup. Please contact support.');
        return;
      }
      if (verifiedAccount.role === 'OWNER' || verifiedAccount.role === 'TENANT') {
        const verifiedRole = verifiedAccount.role;
        setLockedRole(true);
        setForm((current) => ({ ...current, role: verifiedRole }));
      }

      setForm((current) => ({
        ...current,
        fullName: current.fullName || verifiedAccount.full_name || '',
        mobileNumber: current.mobileNumber || mobileInputValue(verifiedAccount.mobile_number),
        gender: current.gender || verifiedAccount.gender || '',
        city: current.city || verifiedAccount.city || '',
        preferredLanguage: verifiedAccount.preferred_language,
      }));
      setPasswordAlreadySet(verifiedAccount.password_set);
      setNotice('Email verified. You can finish creating your account.');
    } catch (verifyError) {
      logAuthFailure('OTP_VERIFY', verifyError);
      setError('Email verification could not be completed. Request a new code and try again.');
      setVerificationState('OTP_SENT');
    } finally {
      operationRef.current = false;
    }
  };

  const changeEmail = async () => {
    if (operationRef.current) return;
    clearAlerts();
    operationRef.current = true;
    try {
      if (isEmailVerified) {
        const { error: signOutError } = await supabase.auth.signOut();
        if (signOutError) {
          logAuthFailure('SESSION_VALIDATION', signOutError);
          setError('Could not safely reset this verification. Please sign out and try again.');
          return;
        }
      }
      setForm((current) => ({ ...current, email: '', password: '', confirmPassword: '' }));
      setOtp('');
      setOtpSentForEmail(null);
      setVerifiedEmail(null);
      setPasswordAlreadySet(false);
      setSavedPassword(null);
      setVerificationState('IDLE');
      setResendAt(0);
      setLockedRole(false);
      resumedUserId.current = null;
    } catch (changeError) {
      logAuthFailure('SESSION_VALIDATION', changeError);
      setError('Could not reset email verification. Please try again.');
    } finally {
      operationRef.current = false;
    }
  };

  const loadAccount = async (userId: string, email: string) => {
    const { data, error: accountError } = await supabase.rpc('get_my_account_context');
    if (accountError) {
      logAuthFailure('PROFILE_FETCH', accountError);
      return null;
    }
    const parsed = parseAuthAccountContext(data);
    if (!parsed || parsed.user_id !== userId || parsed.email.toLowerCase() !== email.toLowerCase()) {
      logAuthFailure('PROFILE_FETCH', new Error('Account context identity mismatch'));
      return null;
    }
    return parsed;
  };

  const completeRegistration = async (event: React.FormEvent) => {
    event.preventDefault();
    if (operationRef.current) return;
    clearAlerts();
    const normalizedEmail = normalizeEmail(form.email);
    const normalizedMobile = normalizeMobile(form.mobileNumber);
    const nextFieldErrors: Record<string, string> = {};

    if (form.fullName.trim().length < 2) nextFieldErrors.fullName = t('invalidName');
    if (!normalizedMobile) nextFieldErrors.mobileNumber = t('invalidMobile');
    if (!normalizedEmail || verifiedEmail !== normalizedEmail || !isEmailVerified) {
      nextFieldErrors.email = t('verifyEmailFirst');
    }
    if (form.role === 'OWNER' && !form.city) nextFieldErrors.city = t('requiredCity');
    if (!passwordAlreadySet && !passwordUpdatedForCurrentValue && form.password.length < 12) {
      nextFieldErrors.password = t('passwordShort');
    }
    if (!passwordAlreadySet && !passwordUpdatedForCurrentValue && form.password !== form.confirmPassword) {
      nextFieldErrors.confirmPassword = t('passwordMismatch');
    }
    if (!form.acceptedTerms || !form.acceptedPrivacy) nextFieldErrors.consent = t('acceptBoth');

    if (Object.keys(nextFieldErrors).length > 0) {
      setFieldErrors(nextFieldErrors);
      setError(Object.values(nextFieldErrors)[0]);
      return;
    }

    operationRef.current = true;
    setRegistrationState('COMPLETING');
    try {
      const { data: sessionData, error: sessionError } = await supabase.auth.getSession();
      const activeSession = sessionData.session;
      if (
        sessionError ||
        !activeSession ||
        activeSession.user.email?.toLowerCase() !== normalizedEmail
      ) {
        if (sessionError) logAuthFailure('SESSION_VALIDATION', sessionError);
        setError(t('sessionExpired'));
        setVerificationState('IDLE');
        setVerifiedEmail(null);
        setOtpSentForEmail(null);
        return;
      }

      const currentAccount = await loadAccount(activeSession.user.id, normalizedEmail);
      if (!currentAccount) {
        setError('Your account status could not be verified. Please retry.');
        return;
      }
      if (currentAccount.registration_status === 'COMPLETED') {
        onExistingAccount(normalizedEmail);
        return;
      }
      if (
        !currentAccount.email_confirmed ||
        currentAccount.account_status !== 'ACTIVE' ||
        (currentAccount.role !== null && currentAccount.role !== form.role)
      ) {
        setError('This account cannot be completed with the selected account type.');
        return;
      }

      if (!currentAccount.password_set && !passwordUpdatedForCurrentValue) {
        const { data: passwordData, error: passwordError } = await supabase.auth.updateUser({
          password: form.password,
        });
        if (passwordError) {
          logAuthFailure('PASSWORD_UPDATE', passwordError);
          const recheckedAccount = await loadAccount(activeSession.user.id, normalizedEmail);
          if (!recheckedAccount?.password_set) {
            setError(authErrorMessage(passwordError, 'PASSWORD_UPDATE', t));
            return;
          }
          setPasswordAlreadySet(true);
        } else if (
          !passwordData.user ||
          passwordData.user.id !== activeSession.user.id ||
          passwordData.user.email?.toLowerCase() !== normalizedEmail
        ) {
          logAuthFailure('PASSWORD_UPDATE', new Error('Password update returned an unexpected user'));
          setError(t('sessionExpired'));
          return;
        } else {
          setPasswordAlreadySet(true);
          setSavedPassword(form.password);
        }
      } else {
        setPasswordAlreadySet(true);
      }

      const { data: registrationData, error: registrationError } = await supabase.rpc(
        'complete_registration',
        {
          p_requested_role: form.role,
          p_full_name: form.fullName.trim(),
          p_mobile_number: normalizedMobile,
          p_gender: form.gender || null,
          p_preferred_language: form.preferredLanguage,
          p_city: form.city.trim() || null,
          p_referral_code: form.referralCode.trim() || null,
          p_terms_version: TERMS_VERSION,
          p_privacy_version: PRIVACY_VERSION,
        }
      );
      if (registrationError) {
        logAuthFailure('REGISTRATION_COMPLETE', registrationError);
        setError(authErrorMessage(registrationError, 'REGISTRATION_COMPLETE', t));
        return;
      }

      const completedAccount = parseAuthAccountContext(registrationData);
      if (
        !completedAccount ||
        completedAccount.user_id !== activeSession.user.id ||
        completedAccount.registration_status !== 'COMPLETED' ||
        completedAccount.role !== form.role
      ) {
        logAuthFailure('REGISTRATION_COMPLETE', new Error('Registration RPC returned incomplete account'));
        setError(t('registrationFailed'));
        return;
      }

      const refreshedAccount = await refreshAccount();
      if (
        !refreshedAccount ||
        refreshedAccount.user_id !== completedAccount.user_id ||
        refreshedAccount.registration_status !== 'COMPLETED' ||
        refreshedAccount.role !== form.role
      ) {
        setError('Account was created, but its latest status could not be refreshed. Please retry.');
        return;
      }

      setForm((current) => ({ ...current, password: '', confirmPassword: '' }));
      setOtp('');
      setNotice(t('accountReady'));
      onRegistered(form.role);
    } catch (registrationError) {
      logAuthFailure('REGISTRATION_COMPLETE', registrationError);
      setError(t('registrationFailed'));
    } finally {
      operationRef.current = false;
      setRegistrationState('IDLE');
    }
  };

  const handleEmailChange = (value: string) => {
    updateForm('email', value);
    if (normalizeEmail(value) !== otpSentForEmail) {
      setOtp('');
      setOtpSentForEmail(null);
      setVerifiedEmail(null);
      setVerificationState('IDLE');
      setPasswordAlreadySet(false);
      setSavedPassword(null);
      setResendAt(0);
    }
  };

  const clearPasswordInput = (key: 'password' | 'confirmPassword', value: string) => {
    updateForm(key, value);
    if (key === 'password' && savedPassword && value !== savedPassword) {
      setPasswordAlreadySet(false);
    }
  };

  const availableCities = INDIAN_CITIES;

  return (
    <form onSubmit={completeRegistration} className="space-y-4 sm:space-y-5">
      <header className="space-y-1">
        <h1 className="text-[23px] font-bold text-[#111827] dark:text-white">{t('title')}</h1>
        <p className="text-sm text-[#64748B] dark:text-[#9CA3AF]">
          Select an account type and verify your email to continue.
        </p>
      </header>

      <fieldset>
        <legend className="mb-2 text-sm font-medium">{t('accountType')}</legend>
        <div className="grid grid-cols-2 gap-3">
          {([
            { value: 'TENANT', label: t('tenant'), Icon: UserRound, color: 'text-blue-600', bg: 'bg-blue-50 dark:bg-blue-950/40' },
            { value: 'OWNER', label: t('owner'), Icon: Building2, color: 'text-[#047857]', bg: 'bg-[#D1FAE5] dark:bg-emerald-950/40' },
          ] as const).map(({ value, label, Icon, color, bg }) => {
            const selected = form.role === value;
            return (
              <button
                key={value}
                type="button"
                disabled={lockedRole || busy}
                aria-pressed={selected}
                onClick={() => updateForm('role', value)}
                className={`flex min-h-14 items-center gap-3 rounded-xl border p-3 text-left transition-colors disabled:cursor-not-allowed ${
                  selected
                    ? 'border-[#047857] bg-[#ECFDF5] ring-1 ring-[#047857]/20 dark:bg-emerald-950/30'
                    : 'border-[#E2E8F0] bg-white dark:border-[#374151] dark:bg-[#111827]'
                }`}
              >
                <span className={`grid h-9 w-9 shrink-0 place-items-center rounded-lg ${bg} ${color}`}>
                  <Icon size={19} />
                </span>
                <span className="flex-1 text-sm font-semibold">{label}</span>
                {selected && <CheckCircle2 size={18} className="text-[#047857]" aria-label="Selected" />}
              </button>
            );
          })}
        </div>
      </fieldset>

      <div className="grid gap-3 sm:grid-cols-2">
        <label className="block text-sm font-medium">
          {t('fullName')} *
          <input
            value={form.fullName}
            onChange={(event) => updateForm('fullName', event.target.value)}
            autoComplete="name"
            maxLength={120}
            required
            className={inputClass}
          />
          {fieldErrors.fullName && <span className="mt-1 block text-xs text-[#DC2626]">{fieldErrors.fullName}</span>}
        </label>
        <label className="block text-sm font-medium">
          {t('mobile')} *
          <span className="mt-1.5 flex h-12 overflow-hidden rounded-lg border border-[#E2E8F0] bg-white dark:border-[#374151] dark:bg-[#1F2937]">
            <span className="inline-flex shrink-0 items-center gap-1 border-r border-[#E2E8F0] px-3 text-sm text-[#475569] dark:border-[#374151] dark:text-[#CBD5E1]">
              <span aria-hidden="true">🇮🇳</span> +91
            </span>
            <input
              type="tel"
              value={form.mobileNumber}
              onChange={(event) => updateForm('mobileNumber', event.target.value.replace(/\D/g, '').slice(-10))}
              autoComplete="tel-national"
              inputMode="numeric"
              pattern="[6-9][0-9]{9}"
              maxLength={10}
              required
              aria-label={`${t('mobile')} +91`}
              className="min-w-0 flex-1 bg-transparent px-3 text-sm outline-none"
            />
          </span>
          {fieldErrors.mobileNumber && <span className="mt-1 block text-xs text-[#DC2626]">{fieldErrors.mobileNumber}</span>}
        </label>
      </div>

      <div className="grid gap-3 sm:grid-cols-2">
        <label className="block text-sm font-medium">
          {t('gender')}
          <select
            value={form.gender}
            onChange={(event) => updateForm('gender', event.target.value as AccountGender | '')}
            className={inputClass}
          >
            <option value="">{t('chooseGender')}</option>
            <option value="MALE">{t('male')}</option>
            <option value="FEMALE">{t('female')}</option>
            <option value="OTHER">{t('other')}</option>
            <option value="PREFER_NOT_TO_SAY">{t('chooseGender')}</option>
          </select>
        </label>
        <label className="block text-sm font-medium">
          {t('city')} {form.role === 'OWNER' ? '*' : `(${t('ownerCityOptional')})`}
          <select
            value={form.city}
            onChange={(event) => updateForm('city', event.target.value)}
            required={form.role === 'OWNER'}
            className={inputClass}
          >
            {form.role === 'TENANT' && <option value="">Not specified</option>}
            <option value="" disabled={form.role === 'TENANT'}>Select city</option>
            {availableCities.map((city) => <option key={city} value={city}>{city}</option>)}
          </select>
          {fieldErrors.city && <span className="mt-1 block text-xs text-[#DC2626]">{fieldErrors.city}</span>}
        </label>
      </div>

      <section aria-label={t('email')} className="space-y-2">
        <label htmlFor="registration-email" className="block text-sm font-medium">{t('email')} *</label>
        <div className="flex flex-col gap-2 sm:flex-row">
          <input
            id="registration-email"
            type="email"
            value={form.email}
            onChange={(event) => handleEmailChange(event.target.value)}
            autoComplete="email"
            readOnly={isEmailVerified}
            required
            aria-invalid={Boolean(fieldErrors.email)}
            className={`${inputClass} mt-0 flex-1`}
          />
          {isEmailVerified ? (
            <button type="button" onClick={() => void changeEmail()} disabled={busy} className="inline-flex min-h-12 shrink-0 items-center justify-center gap-2 rounded-lg border border-emerald-200 bg-[#ECFDF5] px-4 text-sm font-semibold text-[#047857] dark:border-emerald-900 dark:bg-emerald-950/30">
              <CheckCircle2 size={17} /> {t('verified')}
            </button>
          ) : (
            <button type="button" onClick={() => void requestOtp()} disabled={busy || secondsRemaining > 0} className="min-h-12 shrink-0 rounded-lg bg-[#047857] px-4 text-sm font-semibold text-white hover:bg-[#065F46] disabled:opacity-60">
              {verificationState === 'SENDING' ? 'Sending…' : t('sendOtp')}
            </button>
          )}
        </div>
        {fieldErrors.email && <p className="text-xs text-[#DC2626]">{fieldErrors.email}</p>}
        {turnstileSiteKey && !isEmailVerified && (
          <TurnstileCaptcha key={`register-${captchaVersion}`} siteKey={turnstileSiteKey} onToken={setCaptchaToken} />
        )}

        {otpSentForEmail && !isEmailVerified && (
          <div className="rounded-xl border border-blue-100 bg-blue-50/70 p-3 dark:border-blue-900 dark:bg-blue-950/20">
            <div className="mb-2 flex items-center gap-2 text-sm font-medium text-[#1E3A8A] dark:text-blue-200">
              <MailCheck size={17} /> {t('otp')}
            </div>
            <div className="flex flex-col gap-2 sm:flex-row">
              <input
                ref={otpInput}
                type="text"
                inputMode="numeric"
                autoComplete="one-time-code"
                pattern="[0-9]{8}"
                maxLength={EMAIL_OTP_LENGTH}
                value={otp}
                onChange={(event) => {
                  setOtp(event.target.value.replace(/\D/g, '').slice(0, EMAIL_OTP_LENGTH));
                  setFieldErrors((current) => ({ ...current, otp: '' }));
                }}
                onKeyDown={(event) => {
                  if (event.key === 'Enter') {
                    event.preventDefault();
                    void verifyEmail();
                  }
                }}
                aria-label={t('otp')}
                aria-invalid={Boolean(fieldErrors.otp)}
                className={`${inputClass} mt-0 flex-1 text-center font-mono tracking-[0.3em]`}
              />
              <button type="button" onClick={() => void verifyEmail()} disabled={busy} className="min-h-12 shrink-0 rounded-lg bg-[#047857] px-5 text-sm font-semibold text-white disabled:opacity-60">
                {verificationState === 'VERIFYING' ? 'Verifying…' : t('verifyOtp')}
              </button>
            </div>
            {fieldErrors.otp && <p className="mt-1 text-xs text-[#DC2626]">{fieldErrors.otp}</p>}
            <div className="mt-2 flex flex-wrap items-center justify-between gap-2 text-xs">
              <button type="button" onClick={() => void requestOtp()} disabled={busy || secondsRemaining > 0} className="font-medium text-[#047857] disabled:text-[#94A3B8]">
                {secondsRemaining > 0 ? `${t('resendIn')} 00:${String(secondsRemaining).padStart(2, '0')}` : t('resendOtp')}
              </button>
              <button type="button" onClick={() => void changeEmail()} disabled={busy} className="text-[#64748B] underline underline-offset-2">
                {t('changeEmail')}
              </button>
            </div>
          </div>
        )}

        {isEmailVerified && (
          <p role="status" className="inline-flex items-center gap-1.5 text-xs font-medium text-[#047857]">
            <CheckCircle2 size={15} /> {t('verified')}
          </p>
        )}
      </section>

      {passwordAlreadySet && !savedPassword && (
        <p className="rounded-lg bg-blue-50 p-3 text-xs text-[#1E3A8A] dark:bg-blue-950/30 dark:text-blue-200">
          {t('passwordAlreadySet')}{' '}
          <button type="button" onClick={() => onForgotPassword(normalizedEmail)} className="font-semibold underline">
            Forgot password
          </button>
        </p>
      )}

      <div className="grid gap-3 sm:grid-cols-2">
        {([
          { key: 'password', label: t('password') },
          { key: 'confirmPassword', label: t('confirmPassword') },
        ] as const).map(({ key, label }) => (
          <label key={key} className="block text-sm font-medium">
            {label} *
            <input
              type={showPasswords ? 'text' : 'password'}
              value={form[key]}
              onChange={(event) => clearPasswordInput(key, event.target.value)}
              autoComplete="new-password"
              minLength={12}
              maxLength={128}
              required={!passwordAlreadySet || savedPassword !== null}
              disabled={!isEmailVerified || (passwordAlreadySet && !savedPassword)}
              className={inputClass}
            />
            {fieldErrors[key] && <span className="mt-1 block text-xs text-[#DC2626]">{fieldErrors[key]}</span>}
          </label>
        ))}
      </div>
      <div className="flex flex-wrap items-center justify-between gap-2 text-xs text-[#64748B] dark:text-[#9CA3AF]">
        <p>{t('passwordHint')}</p>
        <button type="button" onClick={() => setShowPasswords((show) => !show)} className="min-h-11 px-2 font-medium text-[#047857]">
          {showPasswords ? 'Hide passwords' : 'Show passwords'}
        </button>
      </div>

      <div className="grid gap-3 sm:grid-cols-2">
        <label className="block text-sm font-medium">
          {t('language')} *
          <select
            value={form.preferredLanguage}
            onChange={(event) => {
              const nextLanguage = event.target.value as RegistrationFormData['preferredLanguage'];
              updateForm('preferredLanguage', nextLanguage);
              setLanguage(nextLanguage);
            }}
            required
            className={inputClass}
          >
            <option value="en">English</option>
            <option value="te">తెలుగు</option>
            <option value="hi">हिन्दी</option>
          </select>
        </label>
        <label className="block text-sm font-medium">
          {t('referral')}
          <input
            value={form.referralCode}
            onChange={(event) => updateForm('referralCode', event.target.value.slice(0, 32))}
            autoComplete="off"
            maxLength={32}
            className={inputClass}
          />
        </label>
      </div>

      <fieldset className="space-y-2">
        <legend className="sr-only">Legal consent</legend>
        <label className="flex min-h-11 items-center gap-2 text-sm text-[#475569] dark:text-[#CBD5E1]">
          <input type="checkbox" checked={form.acceptedTerms} onChange={(event) => updateForm('acceptedTerms', event.target.checked)} className="h-4 w-4 accent-[#047857]" />
          <span>{t('terms')}</span>
        </label>
        <label className="flex min-h-11 items-center gap-2 text-sm text-[#475569] dark:text-[#CBD5E1]">
          <input type="checkbox" checked={form.acceptedPrivacy} onChange={(event) => updateForm('acceptedPrivacy', event.target.checked)} className="h-4 w-4 accent-[#047857]" />
          <span>{t('privacy')}</span>
        </label>
        {fieldErrors.consent && <p className="text-xs text-[#DC2626]">{fieldErrors.consent}</p>}
      </fieldset>

      {error && <p role="alert" className="rounded-lg bg-red-50 p-3 text-sm text-[#DC2626] dark:bg-red-950/30">{error}</p>}
      {notice && <p role="status" className="rounded-lg bg-emerald-50 p-3 text-sm text-[#047857] dark:bg-emerald-950/30">{notice}</p>}

      <button type="submit" disabled={busy} className="min-h-12 w-full rounded-lg bg-[#047857] px-4 text-sm font-semibold text-white hover:bg-[#065F46] disabled:opacity-60">
        {registrationState === 'COMPLETING' ? 'Creating account…' : t('createAccount')}
      </button>
      <p className="text-center text-sm text-[#64748B] dark:text-[#9CA3AF]">
        {t('haveAccount')}{' '}
        <button type="button" onClick={() => onLogin(form.email)} className="font-semibold text-[#047857] dark:text-[#34D399]">
          {t('login')}
        </button>
      </p>
    </form>
  );
};
