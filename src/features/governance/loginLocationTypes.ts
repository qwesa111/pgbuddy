// Review these defaults with the server retention policy before production activation.
export const LOGIN_LOCATION = { version: 'login-area-v1', ttl: 86_400_000, batch: 20, maxQueue: 100, lease: 60_000, maxAttempts: 12 } as const;
export interface PendingLoginLocation {
  id: string;
  loginEventId: string;
  userId: string;
  // Integer cell indexes on a 0.1 degree grid, never raw GPS coordinates.
  latitudeCell: number;
  longitudeCell: number;
  capturedAt: string;
  consentId: string;
  consentVersion: string;
  status: 'PENDING' | 'SYNCING' | 'RETRY_PENDING';
  retryCount: number;
  nextRetryAt: number;
  expiresAt: number;
  leaseUntil: number;
}
export interface LoginConsent { id: string; enabled: boolean; version: string }
export interface LoginCandidate { userId: string; sessionId: string; startedAt: number }
