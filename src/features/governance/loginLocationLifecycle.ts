import type { Session } from '@supabase/supabase-js';
import type { LoginCandidate } from './loginLocationTypes';

let candidate: LoginCandidate | null = null;
const oauthReturn = new URLSearchParams(window.location.search).has('code');
export function getLoginCandidate() { return candidate; }
export function clearLoginCandidate() { candidate = null; }
// Called only after explicit password/OTP success or a matching OAuth redirect intent.
// JWT parsing here is a UI hint. PostgreSQL independently verifies session ownership.
export function offerLoginLocation(session: Session | null) {
  if (!session) return;
  try {
    const payload = JSON.parse(atob(session.access_token.split('.')[1].replace(/-/g, '+').replace(/_/g, '/')));
    if (typeof payload.session_id !== 'string') return;
    candidate = { userId: session.user.id, sessionId: payload.session_id, startedAt: Date.now() };
    window.dispatchEvent(new Event('pgbuddy-login-candidate'));
  } catch { /* Optional capture cannot affect authentication. */ }
}
export function markOAuthLocationIntent() {
  try { sessionStorage.setItem('pgbuddy-login-oauth-intent', String(Date.now())); } catch { /* No capture without intent. */ }
}
export function acceptOAuthLocationReturn(session: Session | null) {
  try {
    const started = Number(sessionStorage.getItem('pgbuddy-login-oauth-intent'));
    if (!oauthReturn || !session || !started || Date.now() - started > 600_000) return;
    sessionStorage.removeItem('pgbuddy-login-oauth-intent');
    offerLoginLocation(session);
  } catch { /* Optional. */ }
}
