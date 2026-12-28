import { supabase } from '../../lib/supabase';

export interface ReferralSummary {
  code: string | null;
  totalReferrals: number;
  successfulRegistrations: number;
  pendingRegistrations: number;
  tenantReferrals: number;
  ownerReferrals: number;
  successfulTenantReferrals: number;
  successfulOwnerReferrals: number;
}

export interface ReferralHistoryItem {
  id: string;
  displayName: string;
  role: 'TENANT' | 'OWNER';
  status: 'PENDING' | 'COMPLETED';
  attributedAt: string;
  completedAt: string | null;
}

export interface ReferralHistoryPage {
  items: ReferralHistoryItem[];
  totalCount: number;
}

export interface ReferralValidation {
  valid: boolean;
  code?: string;
  displayName?: string | null;
}

async function rpc<T>(name: string, args: Record<string, unknown>): Promise<T> {
  const { data, error } = await supabase.rpc(name, args);
  if (error) throw new Error(error.message || 'Referral request failed.');
  return data as T;
}

export const normalizeReferralCode = (value: string) =>
  value.trim().toUpperCase().replace(/[^A-Z0-9]/g, '').slice(0, 8);

export const validateReferralCode = (code: string) =>
  rpc<ReferralValidation>('referral_validate_code', { p_code: normalizeReferralCode(code) });

export const getMyReferralSummary = () =>
  rpc<ReferralSummary>('referral_my_summary_v1', {});

export const getMyReferralHistory = (limit = 20, offset = 0) =>
  rpc<ReferralHistoryPage>('referral_my_history_v1', { p_limit: limit, p_offset: offset });

export interface AdminReferralSummary {
  totalRegisteredUsers: number;
  totalReferralCodes: number;
  totalAttributedReferrals: number;
  successfulRegistrations: number;
  pendingRegistrations: number;
  activeReferrers: number;
  successfulTenantReferrals: number;
  successfulOwnerReferrals: number;
}

export interface AdminReferralUser {
  id: string;
  fullName: string;
  mobileNumber: string | null;
  email: string | null;
  role: 'OWNER' | 'TENANT';
  referralCode: string | null;
  totalReferrals: number;
  successfulReferrals: number;
  pendingReferrals: number;
  tenantReferrals: number;
  ownerReferrals: number;
  registeredAt: string;
  accountStatus: 'ACTIVE' | 'SUSPENDED' | 'DEACTIVATED';
  registrationStatus: 'COMPLETED' | 'INCOMPLETE';
}

export const getAdminReferralSummary = () =>
  rpc<AdminReferralSummary>('admin_referral_summary_v1', {});

export const listAdminReferralUsers = (input: {
  limit: number;
  offset: number;
  search?: string;
  role?: 'OWNER' | 'TENANT';
  accountStatus?: string;
  activity?: 'ALL' | 'WITH_REFERRALS' | 'WITHOUT_REFERRALS';
}) =>
  rpc<{ items: AdminReferralUser[]; totalCount: number }>('admin_referral_users_v1', {
    p_limit: input.limit,
    p_offset: input.offset,
    p_search: input.search?.trim() || null,
    p_role: input.role || null,
    p_account_status: input.accountStatus && input.accountStatus !== 'ALL' ? input.accountStatus : null,
    p_activity: input.activity && input.activity !== 'ALL' ? input.activity : null,
  });

export interface ReferralLeaderboardItem {
  id: string;
  fullName: string;
  role: 'OWNER' | 'TENANT';
  referralCode: string | null;
  total: number;
  successful: number;
  pending: number;
  tenantSuccessful: number;
  ownerSuccessful: number;
}

export const getReferralLeaderboard = (limit = 25) =>
  rpc<ReferralLeaderboardItem[]>('admin_referral_leaderboard_v1', { p_limit: limit });

export interface AdminReferralUserDetails {
  referrer: {
    id: string;
    fullName: string;
    mobileNumber: string | null;
    email: string | null;
    role: 'OWNER' | 'TENANT';
    referralCode: string | null;
    registeredAt: string;
    accountStatus: 'ACTIVE' | 'SUSPENDED' | 'DEACTIVATED';
    registrationStatus: 'COMPLETED' | 'INCOMPLETE';
  } | null;
  referredBy: {
    id: string;
    fullName: string;
    mobileNumber: string | null;
    email: string | null;
    role: 'OWNER' | 'TENANT';
    referralCode: string;
  } | null;
  summary: {
    totalReferrals: number;
    successfulReferrals: number;
    pendingReferrals: number;
    tenantReferrals: number;
    ownerReferrals: number;
  };
  referredPeople: Array<{
    id: string;
    fullName: string;
    mobileNumber: string | null;
    email: string | null;
    role: 'OWNER' | 'TENANT';
    referralCodeUsed: string;
    registeredAt: string;
    attributedAt: string;
    completedAt: string | null;
    status: 'PENDING' | 'COMPLETED';
    accountStatus: 'ACTIVE' | 'SUSPENDED' | 'DEACTIVATED';
  }>;
}

export const getAdminReferralUserDetails = (userId: string) =>
  rpc<AdminReferralUserDetails>('admin_referral_user_details_v1', { p_user_id: userId });
