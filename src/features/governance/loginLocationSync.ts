import { Capacitor } from '@capacitor/core';
import { Geolocation } from '@capacitor/geolocation';
import { supabase } from '../../lib/supabase';
import { claimLoginLocations, discardLoginLocations, finishLoginLocations, hasPendingLoginLocations } from './loginLocationQueue';
import { readLocalConsent, reconcileConsent } from './loginLocationConsent';

export async function loginPermission(): Promise<'granted' | 'denied' | 'unknown'> {
  try {
    if (Capacitor.isNativePlatform()) {
      const result = await Geolocation.checkPermissions();
      return result.coarseLocation === 'granted' ? 'granted' : result.coarseLocation === 'denied' ? 'denied' : 'unknown';
    }
    const result = await navigator.permissions.query({ name: 'geolocation' });
    return result.state === 'granted' ? 'granted' : result.state === 'denied' ? 'denied' : 'unknown';
  } catch { return 'unknown'; }
}

export async function syncLoginLocations(userId: string, signal: AbortSignal) {
  const local = readLocalConsent(userId);
  if (!(local?.dirty && !local.enabled) && !await hasPendingLoginLocations(userId)) return;
  const consent = await reconcileConsent(userId);
  if (signal.aborted || !consent?.enabled) return;
  const permission = await loginPermission();
  if (permission === 'denied') { await discardLoginLocations(userId); return; }
  // Unknown permission must not be treated as continued authorization for an upload.
  if (permission !== 'granted') return;
  const batch = await claimLoginLocations(userId, consent.id);
  if (!batch.length) return;
  const retry = Math.min(3_600_000, 5000 * 2 ** Math.max(...batch.map(row => row.retryCount))) * (0.75 + Math.random() * 0.5);
  let terminal: string[] = [], delay = retry, authExpired = false;
  try {
    const { data: session } = await supabase.auth.getSession();
    if (signal.aborted || session.session?.user.id !== userId || readLocalConsent(userId)?.id !== consent.id || !readLocalConsent(userId)?.enabled) return;
    const controller = new AbortController();
    const abort = () => controller.abort();
    const consentChanged = () => {
      const current = readLocalConsent(userId);
      if (!current?.enabled || current.id !== consent.id || current.dirty) controller.abort();
    };
    signal.addEventListener('abort', abort, { once: true });
    window.addEventListener('pgbuddy-login-consent', consentChanged);
    window.addEventListener('storage', consentChanged);
    const timer = setTimeout(abort, 20_000);
    try {
      const response = await fetch(`${import.meta.env.VITE_SUPABASE_URL}/functions/v1/governance-audit-sync`, {
        method: 'POST', signal: controller.signal,
        headers: { 'Content-Type': 'application/json', apikey: import.meta.env.VITE_SUPABASE_PUBLISHABLE_KEY,
          Authorization: `Bearer ${session.session.access_token}` },
        body: JSON.stringify({ records: batch.map(({ id, loginEventId, userId, latitudeCell, longitudeCell, capturedAt, consentId, consentVersion }) =>
          ({ id, loginEventId, userId, latitudeCell, longitudeCell, capturedAt, consentId, consentVersion })) }),
      });
      authExpired = response.status === 401;
      if (response.status === 429) {
        const header = response.headers.get('Retry-After');
        const wait = header && /^\d+$/.test(header) ? Number(header) * 1000 : Date.parse(header || '') - Date.now();
        if (Number.isFinite(wait)) delay = Math.min(3_600_000, Math.max(delay, wait));
      }
      if (response.ok) {
        const result = await response.json();
        if (Array.isArray(result.results)) terminal = result.results.filter((row: { status: string }) =>
          ['ACKNOWLEDGED', 'INVALID', 'EXPIRED', 'REVOKED', 'UNAUTHORIZED'].includes(row.status)).map((row: { id: string }) => row.id);
      } else if ([400, 403, 413, 422].includes(response.status)) terminal = batch.map(row => row.id);
    } finally {
      clearTimeout(timer); signal.removeEventListener('abort', abort);
      window.removeEventListener('pgbuddy-login-consent', consentChanged);
      window.removeEventListener('storage', consentChanged);
    }
  } finally { await finishLoginLocations(batch, terminal, authExpired ? 60_000 : delay, authExpired); }
}
