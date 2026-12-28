import { supabase } from '../../lib/supabase';

export interface GovernanceAuditRow {
  id: string;
  source: string;
  occurredAt: string;
  category: string;
  actorName: string | null;
  actorId: string | null;
  actorRole: 'SUPER_ADMIN' | 'OWNER' | 'TENANT' | 'SYSTEM';
  action: string;
  targetType: string | null;
  targetId: string | null;
  summary: string;
  outcome: 'SUCCESS' | 'FAILED' | 'BLOCKED';
  metadata: Record<string, unknown>;
  locationAvailability: string;
  locationPermission: string | null;
  locationConsent: string | null;
}

export interface GovernanceAuditResult {
  items: GovernanceAuditRow[];
  totalCount: number;
  summary: Record<string, number>;
}

export interface LoginHistoryRow {
  id: string; occurredAt: string; capturedAt: string | null; receivedAt: string | null;
  expiresAt: string | null; area: string | null; permission: string; consent: string; availability: string;
}
export interface LoginHistoryResult {
  profile: { id: string; name: string; role: string; accountStatus: string; registrationStatus: string } | null;
  items: LoginHistoryRow[]; totalCount: number;
}
export async function listLoginHistory(userId: string, limit: number, offset: number, search: string, from?: string, to?: string) {
  const { data, error } = await supabase.rpc('governance_login_history_v1', {
    p_user_id: userId, p_limit: limit, p_offset: offset, p_search: search.trim() || null,
    p_date_from: from || null, p_date_to: to || null,
  });
  if (error) throw new Error(error.message);
  return data as LoginHistoryResult;
}
export interface ArchiveBatch {
  id: string; period_start: string; period_end: string; record_count: number; retention_expiry: string;
}
export async function listAuditArchives(from?: string, to?: string, offset = 0): Promise<ArchiveBatch[]> {
  const { data, error } = await supabase.rpc('governance_archive_list_v1', { p_from: from || null, p_to: to || null, p_offset: offset });
  if (error) throw new Error(error.message);
  return data;
}
export async function downloadAuditArchive(id: string) {
  const { data, error } = await supabase.functions.invoke('governance-audit-archive', { body: { id } });
  if (error) throw new Error('Archive could not be downloaded.');
  const url = URL.createObjectURL(data instanceof Blob ? data : new Blob([data]));
  const link = document.createElement('a'); link.href = url; link.download = `audit-${id}.json.gz`; link.click();
  setTimeout(() => URL.revokeObjectURL(url), 1000);
}

export async function listGovernanceAudit(input: {
  limit: number;
  offset: number;
  search?: string;
  category?: string;
  role?: string;
  outcome?: string;
  userId?: string;
  propertyId?: string;
  permissionStatus?: string;
  consentStatus?: string;
  dateFrom?: string;
  dateTo?: string;
}): Promise<GovernanceAuditResult> {
  const { data, error } = await supabase.rpc('governance_audit_list_v1', {
    p_limit: input.limit,
    p_offset: input.offset,
    p_search: input.search?.trim() || null,
    p_category: input.category && input.category !== 'ALL' ? input.category : null,
    p_role: input.role && input.role !== 'ALL' ? input.role : null,
    p_outcome: input.outcome && input.outcome !== 'ALL' ? input.outcome : null,
    p_user_id: input.userId || null,
    p_property_id: input.propertyId || null,
    p_permission_status: input.permissionStatus && input.permissionStatus !== 'ALL' ? input.permissionStatus : null,
    p_consent_status: input.consentStatus && input.consentStatus !== 'ALL' ? input.consentStatus : null,
    p_date_from: input.dateFrom || null,
    p_date_to: input.dateTo || null,
  });
  if (error) throw new Error(error.message);
  return data as GovernanceAuditResult;
}

