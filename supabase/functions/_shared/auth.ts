import { createClient, type User } from 'npm:@supabase/supabase-js@2';

export interface AuthContext {
  user: User;
  aal: string | null;
  userClient: ReturnType<typeof createClient>;
  serviceClient: ReturnType<typeof createClient>;
}

function decodeJwtPayload(token: string): Record<string, unknown> | null {
  try {
    const encoded = token.split('.')[1];
    if (!encoded) return null;
    const normalized = encoded.replace(/-/g, '+').replace(/_/g, '/');
    const decoded = atob(normalized.padEnd(Math.ceil(normalized.length / 4) * 4, '='));
    const payload: unknown = JSON.parse(decoded);
    return payload && typeof payload === 'object'
      ? payload as Record<string, unknown>
      : null;
  } catch {
    return null;
  }
}

export async function authenticate(request: Request): Promise<AuthContext | null> {
  const authorization = request.headers.get('authorization');
  const token = authorization?.match(/^Bearer\s+(.+)$/i)?.[1];
  const supabaseUrl = Deno.env.get('SUPABASE_URL');
  const anonKey = Deno.env.get('SUPABASE_ANON_KEY');
  const serviceRoleKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  if (!token || !supabaseUrl || !anonKey || !serviceRoleKey) return null;

  const userClient = createClient(supabaseUrl, anonKey, {
    auth: { persistSession: false, autoRefreshToken: false },
    global: { headers: { Authorization: `Bearer ${token}` } },
  });
  const { data, error } = await userClient.auth.getUser(token);
  if (error || !data.user) return null;

  const serviceClient = createClient(supabaseUrl, serviceRoleKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  return {
    user: data.user,
    aal: typeof decodeJwtPayload(token)?.aal === 'string'
      ? decodeJwtPayload(token)?.aal as string
      : null,
    userClient,
    serviceClient,
  };
}

export async function isActiveOwner(context: AuthContext): Promise<boolean> {
  const [profileResult, roleResult] = await Promise.all([
    context.serviceClient.from('profiles')
      .select('registration_status,account_status')
      .eq('id', context.user.id)
      .maybeSingle(),
    context.serviceClient.from('user_roles')
      .select('role')
      .eq('user_id', context.user.id)
      .maybeSingle(),
  ]);
  return !profileResult.error
    && !roleResult.error
    && profileResult.data?.registration_status === 'COMPLETED'
    && profileResult.data.account_status === 'ACTIVE'
    && roleResult.data?.role === 'OWNER';
}

export async function isActiveSuperAdmin(context: AuthContext): Promise<boolean> {
  if (context.aal !== 'aal2') return false;
  const [profileResult, roleResult] = await Promise.all([
    context.serviceClient.from('profiles')
      .select('registration_status,account_status')
      .eq('id', context.user.id)
      .maybeSingle(),
    context.serviceClient.from('user_roles')
      .select('role')
      .eq('user_id', context.user.id)
      .maybeSingle(),
  ]);
  return !profileResult.error
    && !roleResult.error
    && profileResult.data?.registration_status === 'COMPLETED'
    && profileResult.data.account_status === 'ACTIVE'
    && roleResult.data?.role === 'SUPER_ADMIN';
}

export class RateLimitRpcError extends Error {
  constructor(readonly postgresCode: string | null, readonly diagnosticMessage: string) {
    super('PROPERTY_RATE_LIMIT_UNAVAILABLE');
    this.name = 'RateLimitRpcError';
  }
}

export async function consumeRateLimit(
  context: AuthContext,
  action: 'upload_url' | 'confirm' | 'read_url' | 'delete',
  limit: number,
  cost = 1,
): Promise<boolean> {
  if (action === 'read_url') {
    const { data, error } = await context.serviceClient.rpc('consume_property_media_rate_limit_v2', {
      p_user_id: context.user.id,
      p_action: action,
      p_limit: limit,
      p_cost: cost,
    });
    if (error) throw new RateLimitRpcError(error.code ?? null, error.message);
    return data === true;
  }
  const { data, error } = await context.serviceClient.rpc('consume_property_media_rate_limit', {
    p_user_id: context.user.id,
    p_action: action,
    p_limit: limit,
  });
  if (error) throw new RateLimitRpcError(error.code ?? null, error.message);
  return data === true;
}
