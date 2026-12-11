import { tenantServices } from './tenantServices';
import React from 'react';
import {
  Activity,
  ArrowLeftRight,
  BedDouble,
  Bookmark,
  Building2,
  CalendarClock,
  CalendarDays,
  ChartNoAxesCombined,
  ClipboardCheck,
  ClipboardList,
  Compass,
  Contact,
  ContactRound,
  CreditCard,
  FileBarChart,
  FileText,
  Gift,
  HelpCircle,
  History,
  Layers,
  MapPin,
  Megaphone,
  MessageSquareWarning,
  LogOut,
  Package,
  Plus,
  QrCode,
  ReceiptIndianRupee,
  Rocket,
  Search,
  Settings,
  ShieldCheck,
  Sparkles,
  Star,
  UserPlus,
  Users,
  Utensils,
  Wallet,
  Wrench,
} from 'lucide-react';

export interface RegisteredService {
  id: string;
  label: string;
  icon: React.ReactNode;
  tone?: OwnerServiceTone;
  to?: string;
  action?: 'qr';
  keywords: string[];
  category: string;
  count?: number;
  disabled?: boolean;
  customizable?: boolean;
}

export type ServiceRole = 'TENANT' | 'PG_OWNER';
export type OwnerServiceTone =
  | 'property'
  | 'floors'
  | 'tenants'
  | 'joining'
  | 'rent'
  | 'expenses'
  | 'repairs'
  | 'complaints'
  | 'guests'
  | 'analytics'
  | 'food'
  | 'notices'
  | 'parcels'
  | 'staff'
  | 'referrals'
  | 'featured'
  | 'subscriptions'
  | 'more';

export const tenantCategories = [
  'Accommodation',
  'Discovery & Joining',
  'Finance & Expenses',
  'Daily Services',
  'Referral & Rewards',
  'Explore & Community',
  'Account & Personalization',
] as const;

export const ownerCategories = [
  'Property Management',
  'Tenant Management',
  'Finance & Accounts',
  'Daily Operations',
  'Tracking & Analytics',
  'Business & Growth',
  'Referral & Rewards',
  'Account & Personalization',
] as const;

export const getTenantServiceRegistry = (counts: {
  savedPgs?: number;
  requests?: number;
  complaints?: number;
  notices?: number;
  parcels?: number;
  events?: number;
}): RegisteredService[] => [
  { id: 'visitor-pass', label: 'Visitor Pass', icon: <QrCode />, to: '/tenant/visitor-pass', keywords: ['visitor', 'guest', 'friend', 'family', 'visitor pass', 'visitor qr', 'guest meals', 'entry', 'checkout'], category: 'Accommodation', customizable: true },
  { id: 'my-pg', label: 'My PG', icon: <Building2 />, to: '/tenant/my-pg', keywords: ['stay', 'accommodation', 'room'], category: 'Accommodation', customizable: true },
  { id: 'room-bed', label: 'Room & Bed Details', icon: <BedDouble />, to: '/tenant/my-pg', keywords: ['bed', 'room', 'sharing'], category: 'Accommodation', customizable: true },
  { id: 'pg-rules', label: 'PG Rules & Policies', icon: <FileText />, to: '/tenant/my-pg?tab=rules', keywords: ['rules', 'policy', 'agreement'], category: 'Accommodation', customizable: true },
  { id: 'stay-history', label: 'Stay History', icon: <History />, to: '/tenant/my-pg', keywords: ['history', 'stay'], category: 'Accommodation', customizable: true },
  { id: 'checkout', label: 'Checkout', icon: <ArrowLeftRight />, to: '/tenant/my-pg?tab=checkout', keywords: ['leave', 'checkout', 'exit'], category: 'Accommodation', customizable: true },
  { id: 'find-pg', label: 'Find PG', icon: <Search />, to: '/tenant/explore', keywords: ['discover', 'search', 'verified pg'], category: 'Discovery & Joining', customizable: true },
  { id: 'saved-pgs', label: 'Saved PGs', icon: <Bookmark />, to: '/tenant/explore?saved=1', keywords: ['saved', 'favourite', 'bookmark'], category: 'Discovery & Joining', count: counts.savedPgs, customizable: true },
  { id: 'scan-qr', label: 'Scan QR', icon: <QrCode />, action: 'qr' as const, keywords: ['qr', 'scan', 'join'], category: 'Discovery & Joining', customizable: true },
  { id: 'joining-requests', label: 'Joining Requests', icon: <UserPlus />, to: '/tenant/my-pg', keywords: ['request', 'joining', 'application'], category: 'Discovery & Joining', count: counts.requests, customizable: true },
  { id: 'pay-rent', label: 'Pay Rent', icon: <CreditCard />, to: '/tenant/my-pg?tab=rent', keywords: ['rent', 'payment', 'pay'], category: 'Finance & Expenses', customizable: true },
  { id: 'expense-tracker', label: 'Expense Tracker', icon: <ReceiptIndianRupee />, to: '/tenant/expenses', keywords: ['expense', 'budget', 'tracker'], category: 'Finance & Expenses', customizable: true },
  { id: 'roommate-splits', label: 'Roommate Splits', icon: <Users />, to: '/tenant/expenses?tab=shared', keywords: ['split', 'roommate', 'shared expense'], category: 'Finance & Expenses', customizable: true },
  { id: 'receipts', label: 'Receipts', icon: <FileText />, to: '/tenant/my-pg?tab=rent', keywords: ['receipt', 'rent payment'], category: 'Finance & Expenses', customizable: true },
  { id: 'security-deposit', label: 'Security Deposit', icon: <Wallet />, to: '/tenant/my-pg?tab=rent', keywords: ['deposit', 'security'], category: 'Finance & Expenses', customizable: true },
  { id: 'payment-history', label: 'Payment History', icon: <History />, to: '/tenant/my-pg?tab=rent', keywords: ['rent', 'history', 'payment'], category: 'Finance & Expenses', customizable: true },
  { id: 'food-menu', label: 'Food Menu', icon: <Utensils />, to: '/tenant/my-pg?tab=food', keywords: ['food', 'mess', 'menu', 'meal'], category: 'Daily Services', customizable: true },
  { id: 'raise-complaint', label: 'Raise Complaint', icon: <MessageSquareWarning />, to: '/tenant/my-pg?tab=complaints', keywords: ['complaint', 'issue', 'report'], category: 'Daily Services', count: counts.complaints, customizable: true },
  { id: 'maintenance', label: 'Maintenance', icon: <Wrench />, to: '/tenant/my-pg?tab=complaints', keywords: ['maintenance', 'repair', 'service'], category: 'Daily Services', customizable: true },
  { id: 'notices', label: 'Notices', icon: <Megaphone />, to: '/tenant/my-pg?tab=notices', keywords: ['notice', 'announcement'], category: 'Daily Services', count: counts.notices, customizable: true },
  { id: 'parcels', label: 'Parcels', icon: <Package />, to: '/tenant/my-pg?tab=parcels', keywords: ['parcel', 'package', 'delivery'], category: 'Daily Services', count: counts.parcels, customizable: true },
  { id: 'refer-save', label: 'Refer & Save', icon: <Gift />, to: '/tenant/referrals', keywords: ['referral', 'refer', 'rent credit', 'reward'], category: 'Referral & Rewards', customizable: true },
  { id: 'referral-targets', label: 'Referral Targets', icon: <Activity />, to: '/tenant/referrals', keywords: ['referral', 'target', 'progress'], category: 'Referral & Rewards', customizable: true },
  { id: 'referral-history', label: 'Referral History', icon: <History />, to: '/tenant/referrals', keywords: ['referral', 'history'], category: 'Referral & Rewards', customizable: true },
  { id: 'rent-credits', label: 'My Rent Credits', icon: <CreditCard />, to: '/tenant/referrals', keywords: ['rent', 'credit', 'reward'], category: 'Referral & Rewards', customizable: true },
  { id: 'referral-rules', label: 'Rules & Eligibility', icon: <ShieldCheck />, to: '/tenant/referrals', keywords: ['referral', 'rules', 'eligibility'], category: 'Referral & Rewards', customizable: true },
  { id: 'local-services', label: 'Local Services', icon: <Compass />, to: '/tenant/local', keywords: ['local', 'service', 'nearby'], category: 'Explore & Community', customizable: true },
  { id: 'startup-events', label: 'Startup Events', icon: <CalendarDays />, to: '/tenant/events', keywords: ['event', 'startup', 'community'], category: 'Explore & Community', count: counts.events, customizable: true },
  { id: 'reviews-ratings', label: 'Reviews & Ratings', icon: <Star />, to: '/tenant/my-pg', keywords: ['review', 'rating', 'feedback'], category: 'Explore & Community', customizable: true },
  { id: 'tenant-profile', label: 'My Profile', icon: <Users />, to: '/tenant/profile', keywords: ['profile', 'account', 'personal'], category: 'Account & Personalization', customizable: false },
  { id: 'settings', label: 'Settings', icon: <Settings />, to: '/tenant/profile', keywords: ['settings', 'preferences', 'privacy'], category: 'Account & Personalization', customizable: false },
  { id: 'theme-preferences', label: 'Theme Preferences', icon: <Sparkles />, to: '/tenant/profile', keywords: ['theme', 'dark', 'light'], category: 'Account & Personalization', customizable: false },
  { id: 'help-support', label: 'Help & Support', icon: <HelpCircle />, to: '/tenant/profile', keywords: ['help', 'support', 'ticket'], category: 'Account & Personalization', customizable: false },
].map((service): RegisteredService => {
  const approved=tenantServices.find(s=>s.id===service.id);
  if(approved){const Icon=approved.icon;return {...service,label:approved.label,to:approved.to,icon:<Icon/>};}
  const destinations:Record<string,string>={'rent-credits':'/tenant/rewards','payment-history':'/tenant/my-pg?tab=history','tenant-profile':'/tenant/profile','theme-preferences':'/tenant/settings','stay-history':'/tenant/account-preferences'};
  return {...service,to:destinations[service.id]||service.to};
});

export const getOwnerServiceRegistry = (counts: {
  requests?: number;
  visitorRequests?: number;
  complaints?: number;
  maintenance?: number;
  parcels?: number;
  checkouts?: number;
  locationRequests?: number;
}): RegisteredService[] => [
  { id: 'visitor-management', label: 'Guest Passes', icon: <ContactRound />, tone: 'guests', to: '/owner/visitor-management', keywords: ['visitor', 'visitors', 'guest', 'friend', 'family', 'visitor management', 'visitor pass', 'guest meals', 'visitor qr', 'visitor approval', 'entry', 'checkout'], category: 'Daily Operations', count: counts.visitorRequests, customizable: true },
  { id: 'add-pg', label: 'Add PG', icon: <Plus />, tone: 'property', to: '/owner/properties?wizard=1', keywords: ['add', 'new pg', 'property'], category: 'Property Management', customizable: true },
  { id: 'my-properties', label: 'My Properties', icon: <Building2 />, tone: 'property', to: '/owner/properties', keywords: ['properties', 'pg'], category: 'Property Management', customizable: true },
  { id: 'floors-beds', label: 'Floors & Beds', icon: <BedDouble />, tone: 'floors', to: '/owner/floors-beds', keywords: ['floor', 'floors', 'room', 'rooms', 'bed', 'beds', 'vacancy', 'vacancies', 'occupancy', 'available beds', 'room management', 'bed management', 'inventory'], category: 'Property Management', customizable: true },
  { id: 'tenant-onboarding', label: 'Join Tenant', icon: <UserPlus />, tone: 'joining', to: '/owner/tenant-onboarding', keywords: ['onboarding', 'tenant onboarding', 'qr', 'joining', 'joining requests', 'request', 'manual onboarding', 'tenant'], category: 'Tenant Management', customizable: true },
  { id: 'all-tenants', label: 'All Tenants', icon: <Users />, tone: 'tenants', to: '/owner/tenants', keywords: ['tenant', 'people'], category: 'Tenant Management', customizable: true },
  { id: 'transfer-tenant', label: 'Change Room', icon: <ArrowLeftRight />, tone: 'tenants', to: '/owner/floors-beds?transfer=1', keywords: ['transfer', 'tenant', 'room change'], category: 'Tenant Management', customizable: true },
  { id: 'checkouts', label: 'Leaving Requests', icon: <LogOut />, tone: 'joining', to: '/owner/tenants?tab=checkouts', keywords: ['checkout', 'checkouts', 'leaving', 'leaving requests', 'exit'], category: 'Tenant Management', count: counts.checkouts, customizable: true },
  { id: 'tenant-documents', label: 'Tenant Documents', icon: <FileText />, to: '/owner/tenants?tab=documents', keywords: ['document', 'tenant'], category: 'Tenant Management', customizable: true },
  { id: 'rent-collection', label: 'Collect Rent', icon: <CreditCard />, tone: 'rent', to: '/owner/finance?tab=rent', keywords: ['rent collection', 'rent', 'collection', 'payment', 'collect'], category: 'Finance & Accounts', customizable: true },
  { id: 'payment-history', label: 'Payment History', icon: <History />, tone: 'rent', to: '/owner/finance?tab=history', keywords: ['payment', 'history'], category: 'Finance & Accounts', customizable: true },
  { id: 'security-deposits', label: 'Deposits', icon: <Wallet />, tone: 'rent', to: '/owner/finance?tab=deposits', keywords: ['security deposits', 'deposit', 'security'], category: 'Finance & Accounts', customizable: true },
  { id: 'business-expenses', label: 'Expenses', icon: <ReceiptIndianRupee />, tone: 'expenses', to: '/owner/expenses', keywords: ['business expenses', 'expense', 'business'], category: 'Finance & Accounts', customizable: true },
  { id: 'maintenance', label: 'Repairs', icon: <Wrench />, tone: 'repairs', to: '/owner/maintenance?tab=requests', keywords: ['maintenance', 'repair', 'repairs'], category: 'Daily Operations', count: counts.maintenance, customizable: true },
  { id: 'scheduled-tasks', label: 'Scheduled Tasks', icon: <CalendarClock />, to: '/owner/maintenance?tab=scheduled', keywords: ['scheduled', 'task'], category: 'Daily Operations', customizable: true },
  { id: 'pg-rules', label: 'PG Rules & Policies', icon: <ClipboardList />, to: '/owner/maintenance?tab=rules', keywords: ['rules', 'policy'], category: 'Daily Operations', customizable: true },
  { id: 'complaints', label: 'Complaints', icon: <MessageSquareWarning />, tone: 'complaints', to: '/owner/more?section=complaints', keywords: ['complaint', 'issue'], category: 'Daily Operations', count: counts.complaints, customizable: true },
  { id: 'food-mess', label: 'Food & Mess', icon: <Utensils />, tone: 'food', to: '/owner/more?section=food', keywords: ['food', 'mess', 'menu'], category: 'Daily Operations', customizable: true },
  { id: 'notices', label: 'Notices', icon: <Megaphone />, tone: 'notices', to: '/owner/more?section=notices', keywords: ['notice', 'announcement'], category: 'Daily Operations', customizable: true },
  { id: 'parcels', label: 'Parcels', icon: <Package />, tone: 'parcels', to: '/owner/more?section=parcels', keywords: ['parcel', 'package'], category: 'Daily Operations', count: counts.parcels, customizable: true },
  { id: 'staff-management', label: 'Staff', icon: <Contact />, tone: 'staff', to: '/owner/more?section=staff', keywords: ['staff', 'employee', 'staff management'], category: 'Daily Operations', customizable: true },
  { id: 'tracking-analytics', label: 'Analytics', icon: <ChartNoAxesCombined />, tone: 'analytics', to: '/owner/tracking-analytics', keywords: ['tracking', 'tracking center', 'reports', 'reports & analytics', 'analytics', 'occupancy', 'revenue', 'financial reports'], category: 'Tracking & Analytics', count: counts.locationRequests, customizable: true },
  { id: 'reviews-ratings', label: 'Reviews & Ratings', icon: <Star />, to: '/owner/reviews', keywords: ['review', 'rating'], category: 'Tracking & Analytics', customizable: true },
  { id: 'location-requests', label: 'Location Requests', icon: <MapPin />, to: '/owner/tracking?tab=location', keywords: ['location', 'map', 'permission'], category: 'Tracking & Analytics', customizable: true },
  { id: 'subscription-plans', label: 'Subscription Plans', icon: <ClipboardCheck />, tone: 'subscriptions', to: '/owner/more?section=subscription', keywords: ['subscription', 'plan', 'billing'], category: 'Business & Growth', customizable: true },
  { id: 'startup-events', label: 'Startup Events', icon: <CalendarDays />, to: '/owner/events', keywords: ['event', 'startup'], category: 'Business & Growth', customizable: true },
  { id: 'pg-local', label: 'PG Finder Local', icon: <Compass />, to: '/owner/local', keywords: ['local', 'nearby'], category: 'Business & Growth', customizable: true },
  { id: 'featured-listings', label: 'Promote PG', icon: <Rocket />, tone: 'featured', to: '/owner/more?section=subscription', keywords: ['featured', 'featured listings', 'promotion', 'listing', 'promote'], category: 'Business & Growth', customizable: true },
  { id: 'refer-grow', label: 'Refer & Grow', icon: <Gift />, tone: 'referrals', to: '/owner/referrals', keywords: ['referral', 'refer', 'reward'], category: 'Referral & Rewards', customizable: true },
  { id: 'referral-targets', label: 'Referral Targets', icon: <Activity />, to: '/owner/referrals', keywords: ['referral', 'target', 'progress'], category: 'Referral & Rewards', customizable: true },
  { id: 'referral-history', label: 'Referral History', icon: <History />, to: '/owner/referrals', keywords: ['referral', 'history'], category: 'Referral & Rewards', customizable: true },
  { id: 'my-rewards', label: 'My Rewards', icon: <Gift />, to: '/owner/referrals', keywords: ['reward', 'featured listing'], category: 'Referral & Rewards', customizable: true },
  { id: 'referral-rules', label: 'Rules & Eligibility', icon: <ShieldCheck />, to: '/owner/referrals', keywords: ['referral', 'rules', 'eligibility'], category: 'Referral & Rewards', customizable: true },
  { id: 'owner-profile', label: 'My Profile', icon: <Users />, to: '/owner/profile', keywords: ['profile', 'account'], category: 'Account & Personalization', customizable: false },
  { id: 'owner-settings', label: 'Settings', icon: <Settings />, to: '/owner/profile', keywords: ['settings', 'preferences'], category: 'Account & Personalization', customizable: false },
  { id: 'theme-preferences', label: 'Theme Preferences', icon: <Sparkles />, to: '/owner/profile', keywords: ['theme', 'dark', 'light'], category: 'Account & Personalization', customizable: false },
  { id: 'owner-help-support', label: 'Help & Support', icon: <HelpCircle />, to: '/owner/profile', keywords: ['help', 'support', 'ticket'], category: 'Account & Personalization', customizable: false },
];
