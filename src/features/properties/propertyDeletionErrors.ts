export function deletionTransportError(status: number, offline: boolean) {
  if (offline) return { code: 'network_offline', message: 'You are offline. Reconnect, refresh the property status and retry safely.' };
  if (status === 401) return { code: 'unauthenticated', message: 'Your session was rejected. Sign in again and complete MFA.' };
  if (status === 403) return { code: 'admin_required', message: 'Deletion requires an active Super Admin account and MFA.' };
  if (status === 404 || status >= 500) return { code: 'edge_unavailable', message: 'The deletion service is unavailable. Check its deployment and configuration, then retry safely.' };
  return { code: 'edge_unreachable', message: 'The deletion service could not be reached. Check the connection; an administrator may need to verify deployment, allowed origin and function logs. Refresh the property status before retrying.' };
}
