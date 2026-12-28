import { useCallback, useEffect, useRef, useState } from 'react';
import { Capacitor } from '@capacitor/core';
import { App } from '@capacitor/app';
import { Network } from '@capacitor/network';
import { Geolocation } from '@capacitor/geolocation';
import { useAuth } from '../../auth/AuthContext';
import { supabase } from '../../lib/supabase';
import { LOGIN_LOCATION } from './loginLocationTypes';
import { getLoginCandidate, clearLoginCandidate } from './loginLocationLifecycle';
import { changeLoginConsent, readLocalConsent, reconcileConsent } from './loginLocationConsent';
import { discardLoginLocations, pruneLoginLocations, queueLoginLocation } from './loginLocationQueue';
import { loginPermission, syncLoginLocations } from './loginLocationSync';

export function useLoginLocationSync() {
  const { user, role, profile } = useAuth();
  const userId = user?.id;
  const eligible = (role === 'PG_OWNER' || role === 'TENANT') && profile?.account_status === 'ACTIVE' && profile.registration_status === 'COMPLETED';
  const [enabled, setEnabled] = useState(false);
  const [notice, setNotice] = useState('');
  const capturing = useRef(false);
  const identity = useRef(userId);
  identity.current = userId;
  useEffect(() => {
    const prune = () => { void pruneLoginLocations().catch(() => undefined); };
    prune();
    const timer = setInterval(prune, 60_000);
    return () => clearInterval(timer);
  }, []);

  const capture = useCallback(async (interactive = false) => {
    const candidate = getLoginCandidate();
    if (!userId || !eligible || capturing.current || candidate?.userId !== userId || Date.now() - candidate.startedAt > 600_000) return;
    capturing.current = true;
    try {
      const consent = readLocalConsent(userId);
      if (!consent?.enabled || consent.dirty) return;
      const permission = await loginPermission();
      if (permission === 'denied') {
        clearLoginCandidate();
        await discardLoginLocations(userId);
        await supabase.rpc('governance_login_permission_v1', { p_session_id: candidate.sessionId, p_status: 'DENIED', p_expected_user_id: userId, p_consent_id: readLocalConsent(userId)?.id ?? null });
        return;
      }
      if (!interactive && permission !== 'granted') return;
      const { data: claim, error } = await supabase.rpc('governance_login_capture_claim_v1', { p_session_id: candidate.sessionId, p_consent_id: consent.id });
      if (error || !claim?.id) return;
      clearLoginCandidate(); // Server also claims once across tabs/devices/remounts.
      if (Capacitor.isNativePlatform() && permission !== 'granted') {
        const granted = await Geolocation.requestPermissions({ permissions: ['coarseLocation'] });
        if (granted.coarseLocation !== 'granted') {
          await discardLoginLocations(userId);
          await supabase.rpc('governance_login_permission_v1', { p_session_id: candidate.sessionId, p_status: 'DENIED', p_expected_user_id: userId, p_consent_id: readLocalConsent(userId)?.id ?? null });
          return;
        }
      }
      const position = Capacitor.isNativePlatform()
        ? await Geolocation.getCurrentPosition({ enableHighAccuracy: false, maximumAge: 0, timeout: 15_000 })
        : await new Promise<GeolocationPosition>((resolve, reject) => navigator.geolocation.getCurrentPosition(resolve, reject,
          { enableHighAccuracy: false, maximumAge: 0, timeout: 15_000 }));
      if (identity.current !== userId || readLocalConsent(userId)?.id !== consent.id || !readLocalConsent(userId)?.enabled) return;
      const now = Date.now();
      await queueLoginLocation({ id: crypto.randomUUID(), loginEventId: claim.id, userId,
        latitudeCell: Math.min(899, Math.floor(position.coords.latitude * 10)),
        longitudeCell: Math.min(1799, Math.floor(position.coords.longitude * 10)),
        capturedAt: new Date(position.timestamp || now).toISOString(), consentId: consent.id, consentVersion: LOGIN_LOCATION.version,
        status: 'PENDING', retryCount: 0, nextRetryAt: now, expiresAt: now + LOGIN_LOCATION.ttl, leaseUntil: 0 });
      window.dispatchEvent(new Event('pgbuddy-login-location-queued'));
    } catch {
      if (await loginPermission() === 'denied') {
        await discardLoginLocations(userId).catch(() => undefined);
        await supabase.rpc('governance_login_permission_v1', { p_session_id: candidate.sessionId, p_status: 'DENIED', p_expected_user_id: userId, p_consent_id: readLocalConsent(userId)?.id ?? null }).then(() => undefined, () => undefined);
      }
      setNotice('Optional login location could not be saved. You can continue normally.');
    }
    finally { capturing.current = false; }
  }, [userId, eligible]);

  const setConsent = useCallback(async (value: boolean) => {
    if (!userId || !eligible) return;
    setNotice('');
    if (!value) { setEnabled(false); clearLoginCandidate(); }
    try {
      await changeLoginConsent(userId, value);
      if (identity.current !== userId) return;
      setEnabled(value);
      if (value) await capture(true);
    } catch (error) { setNotice(error instanceof Error ? error.message : 'Preference could not be saved.'); }
  }, [userId, eligible, capture]);

  useEffect(() => {
    setEnabled(userId ? readLocalConsent(userId)?.enabled === true && !readLocalConsent(userId)?.dirty : false);
    if (!userId || !eligible) return;
    const controller = new AbortController();
    let busy = false;
    const sync = async () => {
      if (busy || controller.signal.aborted || document.visibilityState === 'hidden') return;
      busy = true;
      try {
        await syncLoginLocations(userId, controller.signal);
        if (!controller.signal.aborted) setEnabled(readLocalConsent(userId)?.enabled === true && !readLocalConsent(userId)?.dirty);
      } catch { /* The leased record remains retryable. Authentication stays usable. */ }
      finally { busy = false; }
    };
    const captureCandidate = () => { void capture(); };
    const consentChanged = () => {
      setEnabled(readLocalConsent(userId)?.enabled === true && !readLocalConsent(userId)?.dirty);
      if (!readLocalConsent(userId)?.enabled) void discardLoginLocations(userId).catch(() => undefined);
    };
    const foreground = () => { void sync(); };
    window.addEventListener('online', foreground);
    window.addEventListener('storage', consentChanged);
    window.addEventListener('pgbuddy-login-consent', consentChanged);
    window.addEventListener('pgbuddy-login-location-queued', foreground);
    window.addEventListener('pgbuddy-login-candidate', captureCandidate);
    document.addEventListener('visibilitychange', foreground);
    const handles: Array<{ remove: () => Promise<void> }> = [];
    const addHandle = (handle: { remove: () => Promise<void> }) => { if (controller.signal.aborted) void handle.remove(); else handles.push(handle); };
    if (Capacitor.isNativePlatform()) {
      void Network.addListener('networkStatusChange', state => { if (state.connected) foreground(); }).then(addHandle).catch(() => undefined);
      void App.addListener('appStateChange', state => { if (state.isActive) foreground(); }).then(addHandle).catch(() => undefined);
    }
    let permission: PermissionStatus | undefined;
    if (!Capacitor.isNativePlatform() && navigator.permissions) void navigator.permissions.query({ name: 'geolocation' }).then(value => {
      if (controller.signal.aborted) return;
      permission = value;
      value.onchange = () => { if (value.state === 'denied') void discardLoginLocations(userId).catch(() => undefined); };
    }).catch(() => undefined);
    void reconcileConsent(userId).then(() => { if (!controller.signal.aborted) { captureCandidate(); foreground(); } }).catch(() => undefined);
    const timer = setInterval(foreground, 30_000);
    return () => {
      controller.abort(); clearInterval(timer);
      for (const handle of handles) void handle.remove();
      if (permission) permission.onchange = null;
      window.removeEventListener('online', foreground);
      window.removeEventListener('storage', consentChanged);
      window.removeEventListener('pgbuddy-login-consent', consentChanged);
      window.removeEventListener('pgbuddy-login-location-queued', foreground);
      window.removeEventListener('pgbuddy-login-candidate', captureCandidate);
      document.removeEventListener('visibilitychange', foreground);
    };
  }, [userId, eligible, capture]);
  return { enabled, setConsent, notice };
}
