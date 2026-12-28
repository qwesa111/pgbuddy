import { OwnerTenantServices } from '../../features/tenant-dashboard/OwnerTenantServices';
import React, { useMemo, useState } from 'react';
import { useNavigate, useSearchParams } from 'react-router-dom';
import { ChevronRight, Gift, Search as SearchIcon, Settings, X } from 'lucide-react';
import { usePGFinder } from '../../context/PGFinderContext';
import {
  getOwnerServiceRegistry,
  getTenantServiceRegistry,
  ownerCategories,
  RegisteredService,
  tenantCategories,
} from '../../data/serviceRegistry';
import { AnimatedSection, Skeleton } from '../../components/ui/AnimationAndSkeleton';
import { OwnerAllFeaturesPage } from '../owner/OwnerFeaturePages';
import { OwnerMorePage } from '../owner/OwnerMorePage';

export interface MorePageProps {
  role: 'TENANT' | 'PG_OWNER';
}

export const MorePage: React.FC<MorePageProps> = ({ role }) => {
  const navigate = useNavigate();
  const {
    currentUser,
    savedPropertyIds,
    joiningRequests,
    complaints,
    notices,
    parcels,
    locationRequests,
    maintenanceRequests,
    stays,
    properties,
    visitorRequests,
  } = usePGFinder();
  const [query, setQuery] = useState('');
  const tenant = role === 'TENANT';

  const tenantStay = tenant
    ? stays.find((stay) => stay.tenantId === currentUser?.id && stay.status !== 'Completed')
    : undefined;
  const tenantNotices = tenantStay
    ? notices.filter((notice) =>
        notice.propertyId === tenantStay.propertyId &&
        !notice.readByTenantIds.includes(currentUser?.id || '')
      ).length
    : 0;
  const tenantParcels = tenantStay
    ? parcels.filter((parcel) =>
        parcel.propertyId === tenantStay.propertyId && parcel.status !== 'Collected'
      ).length
    : 0;
  const ownerPropertyIds = new Set(
    properties
      .filter((property) => property.ownerId === (currentUser?.id || 'usr-owner-1') && !property.archived)
      .map((property) => property.id)
  );

  const counts = tenant
    ? {
        savedPgs: savedPropertyIds.length,
        requests: joiningRequests.filter((item) => item.tenantId === currentUser?.id).length,
        complaints: complaints.filter((item) => item.tenantId === currentUser?.id && item.status !== 'Resolved' && item.status !== 'Closed').length,
        notices: tenantNotices,
        parcels: tenantParcels,
        events: 0,
        visitorRequests: 0,
      }
    : {
        requests: joiningRequests.filter((item) => ownerPropertyIds.has(item.propertyId)).length,
        complaints: complaints.filter((item) => ownerPropertyIds.has(item.propertyId) && item.status !== 'Resolved' && item.status !== 'Closed').length,
        maintenance: maintenanceRequests.filter((item) => ownerPropertyIds.has(item.propertyId) && item.status !== 'Resolved' && item.status !== 'Closed').length,
        parcels: parcels.filter((item) => ownerPropertyIds.has(item.propertyId) && item.status !== 'Collected').length,
        locationRequests: locationRequests.filter((item) => ownerPropertyIds.has(item.propertyId)).length,
        visitorRequests: visitorRequests.filter((item) => ownerPropertyIds.has(item.propertyId) && item.status === 'Pending').length,
      };

  let services = tenant
    ? getTenantServiceRegistry(counts)
    : getOwnerServiceRegistry(counts);
  if (tenant && !tenantStay) {
    const activeStayOnlyIds = new Set([
      'room-bed',
      'pg-rules',
      'stay-history',
      'checkout',
      'pay-rent',
      'roommate-splits',
      'receipts',
      'security-deposit',
      'payment-history',
      'food-menu',
      'raise-complaint',
      'maintenance',
      'notices',
      'parcels',
      'visitor-pass',
    ]);
    services = services.filter((service) => !activeStayOnlyIds.has(service.id));
  }
  if (!tenant) {
    const ownerProps = properties.filter(
      (property) => property.ownerId === (currentUser?.id || 'usr-owner-1') && !property.archived
    );
    if (!ownerProps.some((property) => property.approvalStatus === 'APPROVED')) {
      const alwaysEligibleOwnerIds = new Set([
        'add-pg',
        'my-properties',
        'subscription-plans',
        'startup-events',
        'pg-local',
        'featured-listings',
        'refer-grow',
        'referral-targets',
        'referral-history',
        'my-rewards',
        'referral-rules',
        'owner-profile',
        'owner-settings',
        'theme-preferences',
        'owner-help-support',
      ]);
      services = services.filter((service) => alwaysEligibleOwnerIds.has(service.id));
    }
  }
  const categories = tenant ? tenantCategories : ownerCategories;

  const filteredServices = useMemo(() => {
    const normalized = query.trim().toLowerCase();
    if (!normalized) return services;
    return services.filter((service) =>
      [service.label, service.category, ...service.keywords]
        .join(' ')
        .toLowerCase()
        .includes(normalized)
    );
  }, [query, services]);

  const executeService = (service: RegisteredService) => {
    if (service.action === 'qr') {
      navigate('/tenant/home?scanQR=1');
      return;
    }
    if (service.id === 'settings' || service.id === 'owner-settings' || service.id === 'theme-preferences') {
      navigate(tenant ? '/tenant/profile' : '/owner/profile');
      return;
    }
    if (service.id === 'tenant-profile' || service.id === 'owner-profile') {
      navigate(tenant ? '/tenant/profile' : '/owner/profile');
      return;
    }
    if (service.to) navigate(service.to);
  };

  const openCustomization = () => {
    navigate(tenant ? '/tenant/home?customize=1' : '/owner/dashboard?customize=1');
  };

  const profileRoute = tenant ? '/tenant/profile' : '/owner/profile';

  return (
    <div className="space-y-5 pb-safe">
      <div>
        <h1 className="text-xl font-bold font-display">All Services</h1>
        <p className="mt-0.5 text-xs text-[#64748B] dark:text-[#9CA3AF]">{tenant ? 'Find accommodation, payments and daily services' : 'Find the tools to manage your PG business'}</p>
      </div>

      <button
        type="button"
        onClick={() => navigate(profileRoute)}
        className="pg-card-interactive flex w-full items-center justify-between rounded-2xl border border-[#E2E8F0] bg-white p-4 text-left shadow-sm dark:border-[#374151] dark:bg-[#111827]"
      >
        <div className="flex min-w-0 items-center gap-3">
          <div className="flex h-12 w-12 shrink-0 items-center justify-center rounded-full bg-[#047857]/12 text-sm font-bold text-[#047857] dark:bg-[#34D399]/15 dark:text-[#34D399]">
            {currentUser?.avatarInitials || (tenant ? 'TN' : 'PG')}
          </div>
          <div className="min-w-0">
            <div className="truncate text-sm font-semibold">{currentUser?.name || (tenant ? 'Tenant' : 'PG Owner')}</div>
            <div className="mt-0.5 text-xs text-[#64748B] dark:text-[#9CA3AF]">{tenant ? 'Tenant' : 'PG Owner'} · View Profile</div>
          </div>
        </div>
        <ChevronRight className="h-5 w-5 shrink-0 text-[#64748B]" />
      </button>

      <div className="relative">
        <SearchIcon className="absolute left-3 top-1/2 h-4 w-4 -translate-y-1/2 text-[#64748B]" />
        <input
          value={query}
          onChange={(event) => setQuery(event.target.value)}
          placeholder={tenant ? 'Search services...' : 'Search all services...'}
          className="h-11 w-full rounded-xl border border-[#E2E8F0] bg-white pl-9 pr-10 text-sm outline-none focus:border-[#047857] dark:border-[#374151] dark:bg-[#111827]"
        />
        {query && (
          <button
            type="button"
            onClick={() => setQuery('')}
            aria-label="Clear search"
            className="absolute right-2 top-1/2 flex h-8 w-8 -translate-y-1/2 items-center justify-center rounded-lg text-[#64748B]"
          >
            <X className="h-4 w-4" />
          </button>
        )}
      </div>

      {!query && (
        <AnimatedSection>
          <button
            type="button"
            onClick={() => navigate(tenant ? '/tenant/referrals' : '/owner/referrals')}
            className={`pg-card-interactive relative w-full overflow-hidden rounded-2xl p-4 text-left ${
              tenant
                ? 'bg-gradient-to-r from-[#047857] to-[#065F46] text-white'
                : 'border border-[#FBCFE8] bg-[#FDF2F8] text-[#831843] dark:border-[#63223F] dark:bg-[#3B1729] dark:text-[#F9A8D4]'
            }`}
          >
            <div className="flex items-center justify-between gap-3">
              <div className="min-w-0">
                <div className={`text-xs font-bold uppercase tracking-wider ${tenant ? 'text-emerald-100' : 'opacity-75'}`}>
                  {tenant ? 'Refer & Save' : 'Refer & Grow'}
                </div>
                <div className="mt-1 text-sm font-semibold">
                  {tenant
                    ? 'Earn ₹500 in rent credits for every 3 qualified PG referrals.'
                    : 'Invite other PG owners and unlock rewards as referrals qualify.'}
                </div>
                <div className={`mt-2 text-xs font-semibold ${tenant ? 'text-emerald-100' : ''}`}>View Referral Targets →</div>
              </div>
              <div className={`flex h-11 w-11 shrink-0 items-center justify-center rounded-2xl ${tenant ? 'bg-white/12' : 'bg-[#FCE7F3] text-[#BE185D] dark:bg-[#63223F] dark:text-[#F9A8D4]'}`}>
                <Gift className="h-5 w-5" />
              </div>
            </div>
          </button>
        </AnimatedSection>
      )}

      {query && filteredServices.length === 0 ? (
        <div className="py-12 text-center text-sm text-[#64748B] dark:text-[#9CA3AF]">
          No services match "{query}"
        </div>
      ) : (
        <div className="space-y-6">
          {categories.map((category) => {
            const categoryServices = filteredServices.filter((service) => service.category === category);
            if (categoryServices.length === 0) return null;
            return (
              <section key={category}>
                <h2 className="mb-2.5 text-xs font-semibold text-[#64748B] dark:text-[#9CA3AF]">{category}</h2>
                <div className="grid grid-cols-3 gap-2 min-[390px]:grid-cols-4">
                  {categoryServices.map((service) => (
                    <button
                      key={service.id}
                      type="button"
                      disabled={service.disabled}
                      onClick={() => executeService(service)}
                      className="pg-card-interactive relative flex h-[82px] min-w-0 flex-col items-center justify-center gap-1.5 rounded-xl border border-[#E2E8F0] bg-white px-1.5 text-center active:scale-[0.98] disabled:opacity-40 dark:border-[#374151] dark:bg-[#111827]"
                    >
                      {typeof service.count === 'number' && service.count > 0 && (
                        <span className="absolute right-1.5 top-1.5 min-w-4 rounded-full bg-[#047857] px-1 text-[10px] font-bold text-white dark:bg-[#34D399] dark:text-[#0B1220]">
                          {service.count > 99 ? '99+' : service.count}
                        </span>
                      )}
                      <span className={`[&>svg]:h-5 [&>svg]:w-5 ${tenant ? 'text-[#047857] dark:text-[#34D399]' : `owner-service-icon owner-service-${service.tone || 'more'}`}`}>{service.icon}</span>
                      <span className="line-clamp-2 max-w-full text-[11px] font-medium leading-snug">{service.label}</span>
                    </button>
                  ))}
                  {category === 'Account & Personalization' && (
                    <button
                      type="button"
                      onClick={openCustomization}
                      className="pg-card-interactive relative flex h-[82px] min-w-0 flex-col items-center justify-center gap-1.5 rounded-xl border border-[#047857]/30 bg-[#047857]/5 px-1.5 text-center text-[#047857] dark:border-[#34D399]/30 dark:bg-[#34D399]/10 dark:text-[#34D399]"
                    >
                      <Settings className="h-5 w-5" />
                      <span className="line-clamp-2 text-[11px] font-medium leading-snug">
                        {tenant ? 'Customize Quick Actions' : 'Customize Quick Links'}
                      </span>
                    </button>
                  )}
                </div>
              </section>
            );
          })}
        </div>
      )}
    </div>
  );
};

export const OwnerMoreRoute: React.FC = () => {
  const [searchParams] = useSearchParams();
  const section = searchParams.get('section');
  if (section === 'complaints' || section === 'food') return <OwnerTenantServices food={section === 'food'} />;
  if (section) return <OwnerMorePage />;
  return <OwnerAllFeaturesPage />;
};
