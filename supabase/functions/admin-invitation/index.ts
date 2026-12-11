
import { createClient } from 'npm:@supabase/supabase-js@2';

const allowedPermissions = new Set([
  'properties:read',
  'properties:review',
  'users:read',
  'users:suspend',
  'support:manage',
  'audit:read',
]);

function jsonResponse(status: number, body: Record<string, unknown>, origin: string) {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      'Content-Type': 'application/json',
      'Access-Control-Allow-Origin': origin,
      'Access-Control-Allow-Headers': 'authorization, apikey, content-type',
      'Access-Control-Allow-Methods': 'POST, OPTIONS',
      'Vary': 'Origin',
    },
  });
}

function escapeHtml(value: string) {
  return value.replace(/[&<>"']/g, (character) => ({
    '&': '&amp;',
    '<': '&lt;',
    '>': '&gt;',
    '"': '&quot;',
    "'": '&#39;',
  })[character] || character);
}

function randomToken() {
  const bytes = crypto.getRandomValues(new Uint8Array(32));
  return Array.from(bytes, (byte) => byte.toString(16).padStart(2, '0')).join('');
}

async function sha256(value: string) {
  const digest = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(value));
  return Array.from(new Uint8Array(digest), (byte) => byte.toString(16).padStart(2, '0')).join('');
}

Deno.serve(async (request) => {
  const configuredAppUrl = Deno.env.get('PGFINDER_APP_URL');
  if (!configuredAppUrl) return new Response('Server configuration is incomplete.', { status: 500 });

  let appOrigin: string;
  try {
    appOrigin = new URL(configuredAppUrl).origin;
  } catch {
    return new Response('Server configuration is incomplete.', { status: 500 });
  }

  const requestOrigin = request.headers.get('origin') || '';
  if (requestOrigin !== appOrigin) return new Response('Origin not allowed.', { status: 403 });
  if (request.method === 'OPTIONS') return new Response(null, {
    status: 204,
    headers: {
      'Access-Control-Allow-Origin': appOrigin,
      'Access-Control-Allow-Headers': 'authorization, apikey, content-type',
      'Access-Control-Allow-Methods': 'POST, OPTIONS',
      'Vary': 'Origin',
    },
  });
  if (request.method !== 'POST') return jsonResponse(405, { error: 'Method not allowed.' }, appOrigin);

  const authorization = request.headers.get('authorization');
  const accessToken = authorization?.match(/^Bearer\s+(.+)$/i)?.[1];
  const supabaseUrl = Deno.env.get('SUPABASE_URL');
  const supabaseAnonKey = Deno.env.get('SUPABASE_ANON_KEY');
  const resendApiKey = Deno.env.get('RESEND_API_KEY');
  const resendFromEmail = Deno.env.get('RESEND_FROM_EMAIL');
  if (!accessToken) return jsonResponse(401, { error: 'Sign in is required.' }, appOrigin);
  if (!supabaseUrl || !supabaseAnonKey || !resendApiKey || !resendFromEmail) {
    return jsonResponse(500, { error: 'Invitation service is not configured.' }, appOrigin);
  }

  const supabase = createClient(supabaseUrl, supabaseAnonKey, {
    auth: { autoRefreshToken: false, persistSession: false },
    global: { headers: { Authorization: `Bearer ${accessToken}` } },
  });

  const { data: userResult, error: userError } = await supabase.auth.getUser(accessToken);
  if (userError || !userResult.user?.email_confirmed_at) {
    return jsonResponse(401, { error: 'A verified administrator session is required.' }, appOrigin);
  }

  const { data: assurance, error: assuranceError } =
    await supabase.auth.mfa.getAuthenticatorAssuranceLevel(accessToken);
  if (assuranceError || assurance.currentLevel !== 'aal2') {
    return jsonResponse(403, { error: 'Complete administrator verification first.' }, appOrigin);
  }

  let body: unknown;
  try {
    body = await request.json();
  } catch {
    return jsonResponse(400, { error: 'Invalid request.' }, appOrigin);
  }
  if (typeof body !== 'object' || body === null || !('email' in body) || !('permissions' in body)) {
    return jsonResponse(400, { error: 'Invitation details are required.' }, appOrigin);
  }

  const email = body.email;
  const permissions = body.permissions;
  if (
    typeof email !== 'string' ||
    !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email) ||
    !Array.isArray(permissions) ||
    !permissions.every((permission) => typeof permission === 'string' && allowedPermissions.has(permission))
  ) {
    return jsonResponse(400, { error: 'Check the email and permissions.' }, appOrigin);
  }

  const token = randomToken();
  const tokenHash = await sha256(token);
  const expiresAt = new Date(Date.now() + 24 * 60 * 60 * 1000).toISOString();
  const { data: invitationId, error: invitationError } = await supabase.rpc('create_admin_invitation', {
    p_email: email.trim().toLowerCase(),
    p_permissions: permissions,
    p_token_hash: tokenHash,
    p_expires_at: expiresAt,
  });
  if (invitationError || typeof invitationId !== 'string') {
    return jsonResponse(400, { error: 'The invitation could not be created.' }, appOrigin);
  }

  const inviteUrl = `${configuredAppUrl.replace(/\/+$/, '')}/#/auth?mode=admin-invitation&token=${token}`;
  const safeEmail = escapeHtml(email.trim());
  let emailResponse: Response | null = null;
  try {
    emailResponse = await fetch('https://api.resend.com/emails', {
      method: 'POST',
      headers: {
        Authorization: `Bearer ${resendApiKey}`,
        'Content-Type': 'application/json',
      },
      body: JSON.stringify({
        from: resendFromEmail,
        to: [email.trim().toLowerCase()],
        subject: 'Your PG Finder administrator invitation',
        html: `<p>You have been invited to PG Finder Admin by an authorized administrator.</p><p>This one-time invitation expires in 24 hours.</p><p><a href="${inviteUrl}">Accept invitation for ${safeEmail}</a></p>`,
        text: `You have been invited to PG Finder Admin. This one-time invitation expires in 24 hours. Accept it here: ${inviteUrl}`,
      }),
    });
  } catch (error) {
    console.error('Resend invitation request failed.', error);
  }

  if (!emailResponse?.ok) {
    if (emailResponse) {
      console.error('Resend rejected invitation email.', emailResponse.status);
    }
    const { error: revokeError } = await supabase.rpc('revoke_admin_invitation', {
      p_invitation_id: invitationId,
    });
    if (revokeError) {
      console.error('Could not revoke an undelivered invitation.', revokeError.message);
      return jsonResponse(500, {
        error: 'Email delivery failed and the pending invitation requires administrator review.',
      }, appOrigin);
    }
    return jsonResponse(502, { error: 'The invitation email could not be delivered. Try again later.' }, appOrigin);
  }

  return jsonResponse(201, { message: 'Invitation sent.' }, appOrigin);
});
