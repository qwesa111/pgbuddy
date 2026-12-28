import { supabase } from '../../lib/supabase';

export interface AccountSummary {
  total: number;
  active: number;
  suspended: number;
  deactivated: number;
  completed: number;
  incomplete: number;
  newRecent: number;
  currentlyStaying?: number;
  notCurrentlyStaying?: number;
  unclaimedManualStays?: number;
  approvedProperties?: number;
  pendingProperties?: number;
  publishedProperties?: number;
}

export interface AccountListResult<T> {
  items: T[];
  totalCount: number;
  summary: AccountSummary;
  cities: string[];
}

export interface OwnerAccountRow {
  id: string;
  fullName: string;
  avatarUrl: string | null;
  mobileNumber: string | null;
  email: string | null;
  emailVerified: boolean;
  mobileVerifiedAt: string | null;
  gender: string | null;
  city: string | null;
  preferredLanguage: string;
  registrationStatus: 'COMPLETED' | 'INCOMPLETE';
  accountStatus: 'ACTIVE' | 'SUSPENDED' | 'DEACTIVATED';
  createdAt: string;
  updatedAt: string;
  totalProperties: number;
  approvedProperties: number;
  publishedProperties: number;
  activeTenants: number;
  occupiedStays: number;
}

export interface TenantAccountRow {
  id: string;
  fullName: string;
  avatarUrl: string | null;
  mobileNumber: string | null;
  email: string | null;
  emailVerified: boolean;
  mobileVerifiedAt: string | null;
  gender: string | null;
  city: string | null;
  preferredLanguage: string;
  registrationStatus: 'COMPLETED' | 'INCOMPLETE';
  accountStatus: 'ACTIVE' | 'SUSPENDED' | 'DEACTIVATED';
  createdAt: string;
  updatedAt: string;
  activeStayId: string | null;
  propertyId: string | null;
  propertyName: string | null;
  propertyCode: string | null;
  floorName: string | null;
  floorNumber: number | null;
  roomNumber: string | null;
  roomName: string | null;
  bedLabel: string | null;
  sharingType: string | null;
  stayType: 'MONTHLY' | 'DAILY' | null;
  stayStatus: 'ACTIVE' | 'ENDED' | null;
  joiningDate: string | null;
  activeAssignmentConflict: boolean;
  activeStayConflict: boolean;
  source: 'MANUAL' | 'QR' | null;
}

export type OwnerDetail = Record<string, unknown>;
export type TenantDetail = Record<string, unknown>;

async function invokeAccountRpc<T>(name: string, args: Record<string, unknown>): Promise<T> {
  const { data, error } = await supabase.rpc(name, args);
  if (error) throw new Error(error.message || 'Supabase request failed.');
  return data as T;
}

export function listAdminAccounts<T>(
  role: 'OWNER' | 'TENANT',
  options: {
    limit: number;
    offset: number;
    search?: string;
    accountStatus?: string;
    registrationStatus?: string;
    city?: string;
    stayStatus?: string;
    stayType?: string;
    source?: string;
    registeredAfter?: string;
    registeredBefore?: string;
  },
): Promise<AccountListResult<T>> {
  return invokeAccountRpc<AccountListResult<T>>('admin_list_accounts_v1', {
    p_role: role,
    p_limit: options.limit,
    p_offset: options.offset,
    p_search: options.search?.trim() || null,
    p_account_status: options.accountStatus && options.accountStatus !== 'ALL' ? options.accountStatus : null,
    p_registration_status: options.registrationStatus && options.registrationStatus !== 'ALL' ? options.registrationStatus : null,
    p_city: options.city && options.city !== 'ALL' ? options.city : null,
    p_stay_status: options.stayStatus && options.stayStatus !== 'ALL' ? options.stayStatus : null,
    p_stay_type: options.stayType && options.stayType !== 'ALL' ? options.stayType : null,
    p_source: options.source && options.source !== 'ALL' ? options.source : null,
    p_registered_after: options.registeredAfter || null,
    p_registered_before: options.registeredBefore || null,
  });
}

export function getAdminOwnerDetails(userId: string): Promise<OwnerDetail> {
  return invokeAccountRpc<OwnerDetail>('admin_get_owner_details_v1', { p_user_id: userId });
}

export function getAdminTenantDetails(userId: string): Promise<TenantDetail> {
  return invokeAccountRpc<TenantDetail>('admin_get_tenant_details_v1', { p_user_id: userId });
}
