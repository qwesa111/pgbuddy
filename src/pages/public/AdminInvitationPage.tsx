import React, { useEffect, useState } from 'react';
import { CheckCircle2, MailCheck, ShieldCheck } from 'lucide-react';
import { useNavigate, useSearchParams } from 'react-router-dom';
import { useAuth } from '../../auth/AuthContext';
import { TurnstileCaptcha } from '../../auth/TurnstileCaptcha';
import { supabase } from '../../lib/supabase';

type InviteStep = 'email' | 'otp' | 'password' | 'details';

async function hashToken(token: string) {
  const digest = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(token));
  return Array.from(new Uint8Array(digest), (byte) => byte.toString(16).padStart(2, '0')).join('');
}

export const AdminInvitationPage: React.FC = () => {
  const [searchParams] = useSearchParams();
  const navigate = useNavigate();
  const { refreshAccount } = useAuth();
  const token = searchParams.get('token') || '';
  const [step, setStep] = useState<InviteStep>('email');
  const [email, setEmail] = useState('');
  const [code, setCode] = useState('');
  const [name, setName] = useState('');
  const [password, setPassword] = useState('');
  const [confirmation, setConfirmation] = useState('');
  const [termsAccepted, setTermsAccepted] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const [info, setInfo] = useState('');
  const [cooldown, setCooldown] = useState(0);
  const [captchaToken, setCaptchaToken] = useState('');
  const [captchaWidgetVersion, setCaptchaWidgetVersion] = useState(0);
  const turnstileSiteKey = import.meta.env.VITE_TURNSTILE_SITE_KEY || '';

  useEffect(() => {
    if (!cooldown) return;
    const timer = window.setTimeout(() => setCooldown((value) => Math.max(0, value - 1)), 1000);
    return () => window.clearTimeout(timer);
  }, [cooldown]);

  const sendCode = async () => {
    setError('');
    setInfo('');
    if (!token || !email.includes('@')) {
      setError('This invitation link or email address is invalid.');
      return;
    }
    if (turnstileSiteKey && !captchaToken) {
      setError('Complete the security check before continuing.');
      return;
    }
    setBusy(true);
    try {
      const { error: sendError } = await supabase.auth.signInWithOtp({
        email: email.trim().toLowerCase(),
        options: {
          shouldCreateUser: true,
          ...(captchaToken ? { captchaToken } : {}),
        },
      });
      if (sendError) {
        setError('Could not send a verification code. Check the email and try again later.');
        return;
      }
      setStep('otp');
      setCode('');
      setCooldown(60);
      setCaptchaToken('');
      setCaptchaWidgetVersion((version) => version + 1);
      setInfo('If the invitation is valid, a verification code will arrive shortly.');
    } catch {
      setError('Could not send a verification code. Check your connection and try again.');
    } finally {
      setBusy(false);
    }
  };

  const submitEmail = async (event: React.FormEvent) => {
    event.preventDefault();
    await sendCode();
  };

  const resendCode = async () => {
    if (!cooldown && !busy) await sendCode();
  };

  const verifyEmail = async (event: React.FormEvent) => {
    event.preventDefault();
    setError('');
    setInfo('');
    if (!/^\d{8}$/.test(code)) {
      setError('Enter the eight-digit verification code.');
      return;
    }
    setBusy(true);
    try {
      const { data, error: verifyError } = await supabase.auth.verifyOtp({
        email: email.trim().toLowerCase(),
        token: code,
        type: 'email',
      });
      if (verifyError || !data.session) {
        setError('The code is invalid, expired, or already used. Request a new code.');
        return;
      }
      const { data: account, error: accountError } = await supabase.rpc('get_my_account_context');
      if (accountError || !account || typeof account !== 'object' || !('role' in account)) {
        setError('Could not verify the account for this invitation.');
        return;
      }
      if (account.role !== null || account.registration_status === 'COMPLETED') {
        await supabase.auth.signOut();
        setError('This invitation is only available to an account without an existing role.');
        return;
      }
      setCode('');
      setCooldown(0);
      setStep('password');
    } catch {
      setError('Email verification failed. Please try again.');
    } finally {
      setBusy(false);
    }
  };

  const savePassword = async (event: React.FormEvent) => {
    event.preventDefault();
    setError('');
    if (password.length < 12) {
      setError('Use a password with at least 12 characters.');
      return;
    }
    if (password !== confirmation) {
      setError('Passwords do not match.');
      return;
    }
    setBusy(true);
    try {
      const { error: passwordError } = await supabase.auth.updateUser({ password });
      if (passwordError) {
        setError('Could not save this password. Choose a different password and try again.');
        return;
      }
      setPassword('');
      setConfirmation('');
      setStep('details');
    } catch {
      setError('Could not save this password. Check your connection and try again.');
    } finally {
      setBusy(false);
    }
  };

  const acceptInvitation = async (event: React.FormEvent) => {
    event.preventDefault();
    setError('');
    if (name.trim().length < 2) {
      setError('Enter your full name.');
      return;
    }
    if (!termsAccepted) {
      setError('Accept the Terms and Privacy Policy to continue.');
      return;
    }
    setBusy(true);
    try {
      const tokenHash = await hashToken(token);
      const { error: acceptError } = await supabase.rpc('accept_admin_invitation', {
        p_token_hash: tokenHash,
        p_full_name: name.trim(),
        p_terms_version: 'v1',
        p_privacy_version: 'v1',
      });
      if (acceptError) {
        setError('The invitation is invalid, expired, or has already been used.');
        return;
      }
      await refreshAccount();
      navigate('/auth?mode=admin-mfa', { replace: true });
    } catch {
      setError('Could not accept this invitation. Try again or ask the inviter to issue a new one.');
    } finally {
      setBusy(false);
    }
  };

  const submit = (event: React.FormEvent) => {
    if (step === 'email') return void submitEmail(event);
    if (step === 'otp') return void verifyEmail(event);
    if (step === 'password') return void savePassword(event);
    return void acceptInvitation(event);
  };

  return (
    <section className="space-y-4">
      <div className="text-center">
        <ShieldCheck className="mx-auto mb-2 text-[#047857]" size={34} />
        <h1 className="text-xl font-bold">Accept administrator invitation</h1>
        <p className="mt-1 text-sm text-[#64748B]">Verify the invited email and complete the secure setup.</p>
      </div>
      {!token && <p role="alert" className="text-sm text-[#DC2626]">The invitation link is missing its one-time token.</p>}
      {step === 'email' && (
        <form onSubmit={submit} className="space-y-4">
          <label className="block text-xs font-medium">Invited email address
            <input type="email" value={email} onChange={(event) => setEmail(event.target.value)} autoComplete="email" required className="mt-1.5 w-full h-12 px-3 rounded-xl border border-[#E2E8F0] bg-[#F7F9F8] dark:bg-[#1F2937]" />
          </label>
          {turnstileSiteKey && <TurnstileCaptcha key={`invite-email-${captchaWidgetVersion}`} siteKey={turnstileSiteKey} onToken={setCaptchaToken} />}
          <button type="submit" disabled={busy || !token} className="w-full min-h-12 rounded-xl bg-[#047857] text-white disabled:opacity-60">{busy ? 'Please wait…' : 'Send verification code'}</button>
        </form>
      )}
      {step === 'otp' && (
        <form onSubmit={submit} className="space-y-4">
          <MailCheck className="mx-auto text-[#047857]" size={30} />
          <p className="text-center text-sm text-[#64748B]">Enter the eight-digit code sent to {email}.</p>
          <label className="sr-only" htmlFor="admin-invite-otp">Six-digit email code</label>
          <input id="admin-invite-otp" value={code} onChange={(event) => setCode(event.target.value.replace(/\D/g, '').slice(0, 8))} inputMode="numeric" autoComplete="one-time-code" pattern="[0-9]{8}" maxLength={8} required className="w-full h-14 text-center text-2xl tracking-[0.5em] font-mono rounded-xl border border-[#E2E8F0] bg-[#F7F9F8] dark:bg-[#1F2937]" />
          {turnstileSiteKey && <TurnstileCaptcha key={`invite-otp-${captchaWidgetVersion}`} siteKey={turnstileSiteKey} onToken={setCaptchaToken} />}
          <button type="submit" disabled={busy} className="w-full min-h-12 rounded-xl bg-[#047857] text-white">{busy ? 'Verifying…' : 'Verify email'}</button>
          <button type="button" disabled={busy || cooldown > 0} onClick={() => void resendCode()} className="w-full text-xs text-[#047857] disabled:text-[#94A3B8]">{cooldown ? `Resend code in ${cooldown}s` : 'Resend code'}</button>
        </form>
      )}
      {step === 'password' && (
        <form onSubmit={submit} className="space-y-4">
          <label className="block text-xs font-medium">Create password
            <input type="password" value={password} onChange={(event) => setPassword(event.target.value)} autoComplete="new-password" minLength={12} required className="mt-1.5 w-full h-12 px-3 rounded-xl border border-[#E2E8F0] bg-[#F7F9F8] dark:bg-[#1F2937]" />
          </label>
          <label className="block text-xs font-medium">Confirm password
            <input type="password" value={confirmation} onChange={(event) => setConfirmation(event.target.value)} autoComplete="new-password" minLength={12} required className="mt-1.5 w-full h-12 px-3 rounded-xl border border-[#E2E8F0] bg-[#F7F9F8] dark:bg-[#1F2937]" />
          </label>
          <p className="text-xs text-[#64748B]">Use at least 12 characters. Passwords are managed by Supabase Auth.</p>
          <button type="submit" disabled={busy} className="w-full min-h-12 rounded-xl bg-[#047857] text-white">{busy ? 'Saving…' : 'Save password'}</button>
        </form>
      )}
      {step === 'details' && (
        <form onSubmit={submit} className="space-y-4">
          <label className="block text-xs font-medium">Full name
            <input value={name} onChange={(event) => setName(event.target.value)} autoComplete="name" minLength={2} maxLength={120} required className="mt-1.5 w-full h-12 px-3 rounded-xl border border-[#E2E8F0] bg-[#F7F9F8] dark:bg-[#1F2937]" />
          </label>
          <label className="flex items-start gap-2 text-xs text-[#64748B]">
            <input type="checkbox" checked={termsAccepted} onChange={(event) => setTermsAccepted(event.target.checked)} className="mt-0.5 accent-[#047857]" />
            <span>I accept the Terms and Privacy Policy.</span>
          </label>
          <button type="submit" disabled={busy} className="w-full min-h-12 rounded-xl bg-[#047857] text-white">{busy ? 'Accepting…' : 'Accept invitation'}</button>
        </form>
      )}
      {info && <p role="status" className="text-sm text-[#047857]">{info}</p>}
      {error && <p role="alert" className="text-sm text-[#DC2626]">{error}</p>}
      <button type="button" onClick={() => navigate('/auth')} className="w-full text-xs text-[#64748B]">Back to sign in</button>
    </section>
  );
};
