import React from 'react';
import { Languages, ShieldCheck, Wallet, Utensils, Receipt, QrCode, MessageCircleWarning, Wrench, Package, Bell, BedDouble, FileText, Gift, LayoutGrid, Heart, ClipboardList, MapPin, CalendarDays, Trophy, Headphones, Settings, UserRound } from 'lucide-react';
export const tenantPalette = {
 rent:['#047857','#D1FAE5'], food:['#EA580C','#FFEDD5'], expenses:['#0891B2','#CFFAFE'], guest:['#7C3AED','#EDE9FE'], complaints:['#DC2626','#FEE2E2'], repairs:['#2563EB','#DBEAFE'], parcels:['#D97706','#FEF3C7'], notices:['#2563EB','#DBEAFE'], stay:['#4F46E5','#E0E7FF'], referral:['#DB2777','#FCE7F3'], more:['#475569','#E2E8F0'], rewards:['#D97706','#FEF3C7'],
} as const;
const entries = [
 ['pay-rent','Pay Rent','my-pg?tab=rent',Wallet,'rent','payRent',true],
 ['food-menu','Food Menu','my-pg?tab=food',Utensils,'food','foodMenu',true],
 ['expense-tracker','My Expenses','expenses',Receipt,'expenses','expenses',false],
 ['visitor-pass','Guest Pass','visitor-pass',QrCode,'guest','guestPass',true],
 ['raise-complaint','Complaints','my-pg?tab=complaints',MessageCircleWarning,'complaints','complaint',true],
 ['maintenance','Repairs','maintenance',Wrench,'repairs','repairs',true],
 ['parcels','Parcels','my-pg?tab=parcels',Package,'parcels','parcels',true],
 ['notices','Notices','my-pg?tab=notices',Bell,'notices','notices',true],
 ['my-pg','My Stay','my-pg',BedDouble,'stay','myStay',true],
 ['receipts','Receipts','my-pg?tab=history',FileText,'rent','receipts',true],
 ['refer-save','Refer & Earn','referrals',Gift,'referral','referSave',false],
 ['more','More','more',LayoutGrid,'more','more',false],
 ['saved-pgs','Saved PGs','explore?saved=1',Heart,'referral','savedPgs',false],
 ['joining-requests','Requests','requests',ClipboardList,'notices','requests',false],
 ['local-services','Local Services','local',MapPin,'rent','localServices',false],
 ['startup-events','Events','events',CalendarDays,'guest','events',false],
 ['rewards','Rewards','rewards',Trophy,'rewards','rewards',false],
 ['help-support','Support','support',Headphones,'guest','support',false],
 ['settings','Settings','settings',Settings,'more','settings',false],
 ['profile','My Account','profile',UserRound,'rent','profile',false],
 ['language','App Language','language',Languages,'guest','language',false],
 ['privacy','Privacy & Security','account-preferences',ShieldCheck,'rent','privacy',false],
] as const;
export const tenantServices = entries.map(([id,label,path,icon,tone,key,requiresStay]) => ({id,label,to:`/tenant/${path}`,icon,tone,key,requiresStay,permissions:['TENANT'],aliases:[label.toLowerCase(),id]}));
export function TenantServiceIcon({id}:{id:string}) { const s=tenantServices.find(s=>s.id===id) || tenantServices[11]; const Icon=s.icon; const [color,background]=tenantPalette[s.tone]; return <span className="tenant-service-icon" style={{color,background}}><Icon size={28}/></span>; }
