import type { UserRole } from '../types/pgfinder';

export type DatabaseRole = 'OWNER' | 'TENANT' | 'SUPER_ADMIN';

export function toFrontendRole(role: DatabaseRole): UserRole {
  return role === 'OWNER' ? 'PG_OWNER' : role;
}

export function toDatabaseRole(role: UserRole): DatabaseRole {
  return role === 'PG_OWNER' ? 'OWNER' : role;
}
