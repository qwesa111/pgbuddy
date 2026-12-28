import { supabase } from '../../lib/supabase';
import { refreshOnboarding, Terms } from '../onboarding/onboardingApi';
import type { InventoryKind, InventoryRow } from '../properties/inventoryApi';

export interface TransferRequest {
 id: string; stay_id: string; property_id: string; tenant_user_id: string; owner_id: string;
 propertyName: string; tenantName: string; source_terms: Terms; proposed_terms: Terms;
 effective_date: string; rent_applicable_date: string | null; reason: string; notes: string | null;
 request_version: number; status: 'PENDING_TENANT' | 'ACCEPTED' | 'REJECTED' | 'CANCELLED' | 'EXPIRED' | 'COMPLETED' | 'BLOCKED';
 accepted_at: string | null; accepted_version: number | null; expires_at: string; created_at: string;
 rejection_reason: string | null; execution_result: { message?: string; code?: string };
}
export interface TransferQuote { sourceTerms: Terms; proposedTerms: Terms; effectiveDate: string; rentApplicableDate: string | null }
export class TransferRpcError extends Error {
 constructor(public rpc: string, public code: string, message: string, public details: string | null, public hint: string | null) {
  super(`${rpc} [${code}]: ${message}${details ? `\nDetails: ${details}` : ''}${hint ? `\nHint: ${hint}` : ''}`);
  this.name = 'TransferRpcError';
 }
}
export async function transferRpc<T>(name: string, args: Record<string, unknown> = {}): Promise<T> {
 const { data, error } = await supabase.rpc(name, args);
 if (error) throw new TransferRpcError(name, error.code, error.message, error.details || null, error.hint || null);
 return data as T;
}
export const requestTenantTransfer = (input: {
 stayId: string;
 bedId: string;
 agreedRent: number;
 effectiveDate: string;
 reason: string;
 notes: string;
 idempotencyKey: string;
 expectedTerms: TransferQuote;
}) => transferRpc('owner_request_tenant_transfer_v1', {
 p_stay_id: input.stayId,
 p_bed_id: input.bedId,
 p_agreed_rent: input.agreedRent,
 p_effective_date: input.effectiveDate,
 p_reason: input.reason,
 p_notes: input.notes,
 p_idempotency_key: input.idempotencyKey,
 p_expected_terms: input.expectedTerms,
});
export const respondToTenantTransfer = (input: {
 requestId: string;
 version: number;
 accept: boolean;
 reason: string | null;
}) => transferRpc<TransferRequest>('tenant_respond_transfer_v1', {
 p_request_id: input.requestId,
 p_version: input.version,
 p_accept: input.accept,
 p_reason: input.reason,
});
export const transferInventory = (propertyId: string, kind: InventoryKind, offset = 0, filters: Record<string,string> = {}, limit = 50) =>
 transferRpc<{items: InventoryRow[]; totalCount: number}>('owner_transfer_inventory_v1', { p_property_id: propertyId, p_kind: kind, p_filters: filters, p_offset: offset, p_limit: limit });
export async function refreshTransfers() {
 await refreshOnboarding();
 window.dispatchEvent(new Event('tenant-transfer-updated'));
}
