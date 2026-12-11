export type ReferralStatus =
  | 'Registered'
  | 'Under Verification'
  | 'Operational Verification'
  | 'Qualified'
  | 'Rejected';

export interface ReferralRecord {
  id: string;
  pgName: string;
  referredAt: string;
  status: ReferralStatus;
  phase: 1 | 2;
  phaseProgress: number;
  rewardStatus: 'Pending' | 'Earned' | 'Available' | 'Rejected';
}

export interface ReferralReward {
  id: string;
  name: string;
  durationDays: number;
  earnedAt: string;
  status: 'Locked' | 'Earned' | 'Available' | 'Scheduled' | 'Active' | 'Redeemed' | 'Expired';
  propertyName?: string;
  activationDate?: string;
  expiryDate?: string;
}

export const DEMO_TENANT_REFERRALS: ReferralRecord[] = [
  { id: 'PG-REF-1001', pgName: 'Sri Sai Premium PG', referredAt: '2026-10-12', status: 'Qualified', phase: 2, phaseProgress: 100, rewardStatus: 'Available' },
  { id: 'PG-REF-1002', pgName: 'Green Nest Coliving', referredAt: '2026-10-18', status: 'Qualified', phase: 2, phaseProgress: 100, rewardStatus: 'Available' },
  { id: 'PG-REF-1003', pgName: 'Urban Door PG', referredAt: '2026-11-02', status: 'Qualified', phase: 2, phaseProgress: 100, rewardStatus: 'Available' },
  { id: 'PG-REF-1004', pgName: 'Lakeview Residency', referredAt: '2026-11-10', status: 'Qualified', phase: 2, phaseProgress: 100, rewardStatus: 'Available' },
  { id: 'PG-REF-1005', pgName: 'Campus Hub Homes', referredAt: '2026-11-19', status: 'Qualified', phase: 2, phaseProgress: 100, rewardStatus: 'Available' },
  { id: 'PG-REF-1006', pgName: 'Nova Living PG', referredAt: '2026-11-24', status: 'Operational Verification', phase: 2, phaseProgress: 68, rewardStatus: 'Pending' },
  { id: 'PG-REF-1007', pgName: 'Bluebell Stay', referredAt: '2026-11-28', status: 'Under Verification', phase: 1, phaseProgress: 82, rewardStatus: 'Pending' },
];

export const DEMO_OWNER_REFERRALS: ReferralRecord[] = [
  { id: 'OWNER-REF-2001', pgName: 'Hill View Mens PG', referredAt: '2026-09-21', status: 'Qualified', phase: 2, phaseProgress: 100, rewardStatus: 'Earned' },
  { id: 'OWNER-REF-2002', pgName: 'Palm Grove Coliving', referredAt: '2026-10-04', status: 'Qualified', phase: 2, phaseProgress: 100, rewardStatus: 'Earned' },
  { id: 'OWNER-REF-2003', pgName: 'The Nest PG', referredAt: '2026-10-16', status: 'Qualified', phase: 2, phaseProgress: 100, rewardStatus: 'Earned' },
  { id: 'OWNER-REF-2004', pgName: 'Metro Beds', referredAt: '2026-11-07', status: 'Operational Verification', phase: 2, phaseProgress: 56, rewardStatus: 'Pending' },
  { id: 'OWNER-REF-2005', pgName: 'Silver Oak PG', referredAt: '2026-11-22', status: 'Under Verification', phase: 1, phaseProgress: 72, rewardStatus: 'Pending' },
];

export const DEMO_OWNER_REWARDS: ReferralReward[] = [
  { id: 'RW-3001', name: 'Featured Listing Reward', durationDays: 1, earnedAt: '2026-11-18', status: 'Available' },
  { id: 'RW-3002', name: 'Featured Listing Reward', durationDays: 1, earnedAt: '2026-11-24', status: 'Scheduled', propertyName: 'Demo Sunrise PG', activationDate: '2026-12-08', expiryDate: '2026-12-09' },
];
