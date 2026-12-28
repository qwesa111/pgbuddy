import { supabase } from '../../lib/supabase';
import { discardLoginLocations } from './loginLocationQueue';
import { LOGIN_LOCATION, type LoginConsent } from './loginLocationTypes';

const key = (userId: string) => `pgbuddy-login-location:${userId}`;
const emergencyWithdrawal = new Map<string, LoginConsent & { dirty: boolean }>();
export function readLocalConsent(userId: string): (LoginConsent & { dirty?: boolean }) | null {
  if (emergencyWithdrawal.has(userId)) return emergencyWithdrawal.get(userId)!;
  try { return JSON.parse(localStorage.getItem(key(userId)) || 'null'); } catch { return null; }
}
export function storeConsent(userId: string, consent: LoginConsent & { dirty?: boolean }) {
  localStorage.setItem(key(userId), JSON.stringify(consent));
  window.dispatchEvent(new Event('pgbuddy-login-consent'));
}
export async function changeLoginConsent(userId: string, enabled: boolean): Promise<LoginConsent> {
  // Disable locally first, even when offline. Synchronize withdrawal before any upload.
  const intent = { id: crypto.randomUUID(), enabled, version: LOGIN_LOCATION.version, dirty: true };
  if (!enabled) emergencyWithdrawal.set(userId, intent);
  try { storeConsent(userId, intent); } catch { if (enabled) throw new Error('Preference storage is unavailable. Recording remains disabled.'); }
  if (enabled) emergencyWithdrawal.delete(userId);
  await discardLoginLocations(userId).catch(() => undefined);
  let previousConsentId: string | null = null;
  if (enabled) {
    const current = await supabase.rpc('governance_login_consent_read_v1', { p_expected_user_id: userId });
    if (current.error) throw new Error('Login location consent could not be checked. Recording remains disabled.');
    previousConsentId = current.data?.id ?? null;
    if (readLocalConsent(userId)?.id !== intent.id) throw new Error('Location preference changed.');
  }
  const { data, error } = await supabase.rpc('governance_login_consent_v1', {
    p_enabled: enabled, p_consent_id: intent.id, p_expected_user_id: userId, p_previous_consent_id: previousConsentId,
  });
  if (error) throw new Error(enabled ? 'Login location consent could not be saved. No location was collected.' : 'Recording stopped on this device. Server withdrawal will retry when connected.');
  if (readLocalConsent(userId)?.id === intent.id) {
    storeConsent(userId, data);
    emergencyWithdrawal.delete(userId);
  }
  return data as LoginConsent;
}
export async function reconcileConsent(userId: string): Promise<LoginConsent | null> {
  const local = readLocalConsent(userId);
  // Never replay an offline enable: it needs another explicit user action.
  const { data, error } = local?.dirty && !local.enabled
    ? await supabase.rpc('governance_login_consent_v1', { p_enabled: false, p_consent_id: local.id, p_expected_user_id: userId })
    : await supabase.rpc('governance_login_consent_read_v1', { p_expected_user_id: userId });
  if (error) throw error;
  if (local?.dirty && local.enabled) return null;
  if (readLocalConsent(userId)?.id !== local?.id) return null;
  if (data) { storeConsent(userId, data); emergencyWithdrawal.delete(userId); }
  if (!data?.enabled) await discardLoginLocations(userId);
  return data as LoginConsent | null;
}
