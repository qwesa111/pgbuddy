import React, { useCallback, useEffect, useMemo, useState } from 'react';
import { useNavigate, useSearchParams } from 'react-router-dom';
import {
  AlertCircle,
  ArrowUpRight,
  BedDouble,
  Building2,
  CheckCircle2,
  ChevronRight,
  Clock3,
  Gift,
  LayoutGrid,
  Plus,
  QrCode,
  Settings,
  Users,
  Wallet,
  Wrench,
} from 'lucide-react';
import { usePGFinder } from '../../context/PGFinderContext';
import { MoreService, MoreServiceCategory, MoreServicesSheet } from '../../components/ui/MoreServicesSheet';
import { QuickLinkTile, StatusText } from '../../components/ui/Primitives';
import { getOwnerServiceRegistry } from '../../data/serviceRegistry';
import { formatINR } from '../../utils/formatters';

const DEFAULT_OWNER_SERVICE_IDS = [
  'my-properties',
  'floors-beds',
  'all-tenants',
  'tenant-onboarding',
  'rent-collection',
  'business-expenses',
  'maintenance',
  'complaints',
  'visitor-management',
  'tracking-analytics',
  'food-mess',
];

const LEGACY_SERVICE_IDS: Record<string, string> = {
  'Add PG': 'add-pg',
  'My Properties': 'my-properties',
  'Floors & Beds': 'floors-beds',
  'All Tenants': 'all-tenants',
  'Tenant Onboarding': 'tenant-onboarding',
  'Join Tenant': 'tenant-onboarding',
  'Rent Collection': 'rent-collection',
  'Collect Rent': 'rent-collection',
  'Business Expenses': 'business-expenses',
  Expenses: 'business-expenses',
  Maintenance: 'maintenance',
  Repairs: 'maintenance',
  Complaints: 'complaints',
  'Visitor Management': 'visitor-management',
  'Guest Passes': 'visitor-management',
  'Tracking & Analytics': 'tracking-analytics',
  'Tracking Center': 'tracking-analytics',
  'Reports & Analytics': 'tracking-analytics',
  Analytics: 'tracking-analytics',
  'Food & Mess Menu': 'food-mess',
  'Food & Mess': 'food-mess',
  'Transfer Tenant': 'transfer-tenant',
  'Change Room': 'transfer-tenant',
  Checkouts: 'checkouts',
  'Leaving Requests': 'checkouts',
  'Security Deposits': 'security-deposits',
  Deposits: 'security-deposits',
  'Subscription & Plans': 'subscription-plans',
  'Subscription Plans': 'subscription-plans',
  'Featured Listings': 'featured-listings',
  'Promote PG': 'featured-listings',
  'Refer & Grow': 'refer-grow',
  'My Profile': 'owner-profile',
  'Help & Support': 'owner-help-support',
  'PG Finder Local': 'pg-local',
  'Startup Events': 'startup-events',
  'Reviews & Ratings': 'reviews-ratings',
  'Location Requests': 'location-requests',
  'Scheduled Tasks': 'scheduled-tasks',
  'PG Rules & Policies': 'pg-rules',
  Parcels: 'parcels',
  'Staff Management': 'staff-management',
  'Tenant Documents': 'tenant-documents',
  'Payment History': 'payment-history',
  Settings: 'owner-settings',
};

const loadServiceSelection = (storageKey: string): string[] => {
  try {
    const stored = JSON.parse(localStorage.getItem(storageKey) || 'null') as unknown;
    if (!Array.isArray(stored)) return DEFAULT_OWNER_SERVICE_IDS;

    const migrated = stored
      .filter((value): value is string => typeof value === 'string')
      .map((value) => LEGACY_SERVICE_IDS[value] || value);
    const unique = Array.from(new Set(migrated)).slice(0, 11);
    return unique.length > 0 ? unique : DEFAULT_OWNER_SERVICE_IDS;
  } catch {
    return DEFAULT_OWNER_SERVICE_IDS;
  }
};

const withPropertyFilter = (to: string, propertyId: string): string => {
  if (propertyId === 'ALL') return to;
  const [path, query = ''] = to.split('?');
  const params = new URLSearchParams(query);
  params.set('propertyId', propertyId);
  return `${path}?${params.toString()}`;
};

const periodLabel = (date: Date): string =>
  date.toLocaleDateString('en-IN', { month: 'long', year: 'numeric' });

const displayDate = (value: string): string => {
  const date = new Date(value);
  return Number.isNaN(date.getTime())
    ? value
    : date.toLocaleDateString('en-IN', { day: 'numeric', month: 'short' });
};

export const OwnerDashboardPage: React.FC = () => {
  const {
    currentUser,
    properties,
    rooms,
    beds,
    stays,
    joiningRequests,
    rentInvoices,
    rentPayments,
    ownerExpenses,
    complaints,
    maintenanceRequests,
    checkouts,
    visitorRequests,
    parcels,
    ownerSelectedPropertyId,
    setOwnerSelectedPropertyId,
  } = usePGFinder();
  const navigate = useNavigate();
  const [searchParams, setSearchParams] = useSearchParams();
  const [customizeOpen, setCustomizeOpen] = useState(false);
  const [preferenceError, setPreferenceError] = useState('');
  const preferenceKey = `pgfinder-mobile-owner-${currentUser?.id || 'owner'}`;
  const [selectedServiceIds, setSelectedServiceIds] = useState<string[]>(() => loadServiceSelection(preferenceKey));

  const ownerProperties = useMemo(
    () => properties.filter((property) => property.ownerId === (currentUser?.id || 'usr-owner-1') && !property.archived),
    [properties, currentUser]
  );
  const hasSelectedProperty = ownerProperties.some((property) => property.id === ownerSelectedPropertyId);
  const effectivePropertyId = ownerSelectedPropertyId === 'ALL' || !hasSelectedProperty
    ? 'ALL'
    : ownerSelectedPropertyId;
  const scopedProperties = useMemo(
    () => ownerProperties.filter((property) => effectivePropertyId === 'ALL' || property.id === effectivePropertyId),
    [effectivePropertyId, ownerProperties]
  );
  const scopedPropertyIds = useMemo(() => scopedProperties.map((property) => property.id), [scopedProperties]);
  const propertyQuery = (path: string) => withPropertyFilter(path, effectivePropertyId);

  useEffect(() => {
    if (ownerSelectedPropertyId !== 'ALL' && !hasSelectedProperty) {
      setOwnerSelectedPropertyId('ALL');
    }
  }, [hasSelectedProperty, ownerSelectedPropertyId, setOwnerSelectedPropertyId]);

  useEffect(() => {
    setSelectedServiceIds(loadServiceSelection(preferenceKey));
  }, [preferenceKey]);

  useEffect(() => {
    if (searchParams.get('customize') === '1') setCustomizeOpen(true);
  }, [searchParams]);

  const scopedBeds = beds.filter((bed) => scopedPropertyIds.includes(bed.propertyId));
  const occupiedBeds = scopedBeds.filter((bed) => bed.status === 'Occupied').length;
  const availableBeds = scopedBeds.filter((bed) => bed.status === 'Available').length;
  const reservedBeds = scopedBeds.filter((bed) => bed.status === 'Reserved').length;
  const maintenanceBeds = scopedBeds.filter((bed) => bed.status === 'Under Maintenance').length;
  const inactiveBeds = scopedBeds.filter((bed) => bed.status === 'Inactive').length;
  const occupancyPercent = scopedBeds.length
    ? Math.round((occupiedBeds / scopedBeds.length) * 100)
    : 0;
  const activeTenants = stays.filter(
    (stay) => scopedPropertyIds.includes(stay.propertyId) && stay.status === 'Active'
  ).length;

  const currentDate = new Date();
  const currentMonth = `${currentDate.getFullYear()}-${String(currentDate.getMonth() + 1).padStart(2, '0')}`;
  const monthRentCollected = rentPayments
    .filter(
      (payment) =>
        scopedPropertyIds.includes(payment.propertyId) &&
        !payment.reversed &&
        payment.paidAt.slice(0, 7) === currentMonth
    )
    .reduce((sum, payment) => sum + payment.amount, 0);
  const outstandingRent = rentInvoices
    .filter((invoice) => scopedPropertyIds.includes(invoice.propertyId) && invoice.status !== 'Cancelled')
    .reduce(
      (sum, invoice) => sum + Math.max(0, invoice.rentAmount + invoice.additionalCharges - invoice.paidAmount),
      0
    );
  const monthExpenses = ownerExpenses
    .filter(
      (expense) =>
        scopedPropertyIds.includes(expense.propertyId) &&
        !expense.reversed &&
        expense.date.slice(0, 7) === currentMonth
    )
    .reduce((sum, expense) => sum + expense.amount, 0);

  const pendingJoiningRequests = joiningRequests.filter(
    (request) =>
      scopedPropertyIds.includes(request.propertyId) &&
      ['New', 'Under Review', 'Awaiting Bed Assignment'].includes(request.status)
  ).length;
  const pendingGuestRequests = visitorRequests.filter(
    (request) => scopedPropertyIds.includes(request.propertyId) && request.status === 'Pending'
  ).length;
  const openComplaints = complaints.filter(
    (complaint) =>
      scopedPropertyIds.includes(complaint.propertyId) &&
      complaint.status !== 'Resolved' &&
      complaint.status !== 'Closed'
  ).length;
  const pendingCheckouts = checkouts.filter(
    (checkout) => scopedPropertyIds.includes(checkout.propertyId) && checkout.status !== 'Completed'
  ).length;
  const openRepairs = maintenanceRequests.filter(
    (request) =>
      scopedPropertyIds.includes(request.propertyId) &&
      request.status !== 'Resolved' &&
      request.status !== 'Closed'
  ).length;
  const overdueInvoices = rentInvoices.filter(
    (invoice) => scopedPropertyIds.includes(invoice.propertyId) && invoice.status === 'Overdue'
  ).length;
  const correctionProperties = scopedProperties.filter(
    (property) =>
      property.approvalStatus === 'CORRECTIONS_REQUIRED' ||
      property.locationVerificationStatus === 'CORRECTIONS_REQUIRED' ||
      property.approvalStatus === 'REJECTED'
  );
  const eligibleProperties = scopedProperties.filter(
    (property) =>
      property.approvalStatus === 'APPROVED' &&
      property.locationVerificationStatus === 'VERIFIED'
  );

  const serviceRegistry = useMemo(
    () =>
      getOwnerServiceRegistry({
        requests: pendingJoiningRequests,
        visitorRequests: pendingGuestRequests,
        complaints: openComplaints,
        maintenance: openRepairs,
        checkouts: pendingCheckouts,
        parcels: parcels.filter(
          (parcel) => scopedPropertyIds.includes(parcel.propertyId) && parcel.status !== 'Collected'
        ).length,
      }),
    [pendingJoiningRequests, pendingGuestRequests, openComplaints, openRepairs, pendingCheckouts, parcels, scopedPropertyIds]
  );
  const serviceById = useMemo(
    () => new Map(serviceRegistry.map((service) => [service.id, service])),
    [serviceRegistry]
  );
  const eligibleServiceIds = useMemo(
    () => new Set(serviceRegistry.map((service) => service.id)),
    [serviceRegistry]
  );
  const validSelectedIds = useMemo(
    () => selectedServiceIds.filter((id) => eligibleServiceIds.has(id)).slice(0, 11),
    [eligibleServiceIds, selectedServiceIds]
  );
  const quickServices: MoreService[] = useMemo(
    () =>
      validSelectedIds
        .map((id) => serviceById.get(id))
        .filter((service): service is NonNullable<typeof service> => Boolean(service))
        .map((service) => ({
          id: service.id,
          label: service.label,
          icon: service.icon,
          tone: service.tone,
          to: service.to,
          count: service.count,
        })),
    [serviceById, validSelectedIds]
  );
  const availableForCustomization: MoreService[] = useMemo(
    () =>
      serviceRegistry
        .filter((service) => service.customizable !== false && Boolean(service.to))
        .map((service) => ({
          id: service.id,
          label: service.label,
          icon: service.icon,
          tone: service.tone,
          to: service.to,
          count: service.count,
        })),
    [serviceRegistry]
  );
  const customizationCategories: MoreServiceCategory[] = useMemo(
    () =>
      Array.from(new Set(serviceRegistry.map((service) => service.category))).map((category) => ({
        title: category,
        services: availableForCustomization.filter(
          (service) => serviceRegistry.find((registered) => registered.id === service.id)?.category === category
        ),
      })),
    [availableForCustomization, serviceRegistry]
  );

  const recentPayments = rentPayments
    .filter((payment) => scopedPropertyIds.includes(payment.propertyId) && !payment.reversed)
    .sort((a, b) => b.paidAt.localeCompare(a.paidAt))
    .slice(0, 3);
  const invoiceById = new Map(rentInvoices.map((invoice) => [invoice.id, invoice]));
  const tenantNameById = new Map(stays.map((stay) => [stay.tenantId, stay.tenantName]));
  const propertyById = new Map(properties.map((property) => [property.id, property]));
  const isOperational = (property: (typeof ownerProperties)[number]) =>
    property.approvalStatus === 'APPROVED' &&
    property.locationVerificationStatus === 'VERIFIED';
  const displayName = currentUser?.name?.trim().split(/\s+/)[0] || 'there';
  const hasAnyOwnerProperty = ownerProperties.length > 0;
  const hasOperationalProperty = eligibleProperties.length > 0;
  const pendingProperty = scopedProperties.find((property) => !isOperational(property));

  const saveSelection = (ids: string[]) => {
    const uniqueIds = Array.from(new Set(ids)).filter((id) => eligibleServiceIds.has(id)).slice(0, 11);
    try {
      localStorage.setItem(preferenceKey, JSON.stringify(uniqueIds));
      setSelectedServiceIds(uniqueIds);
      setPreferenceError('');
    } catch {
      setPreferenceError('Quick Links could not be saved on this device. Please check browser storage settings.');
    }
  };

  const resetSelection = () => saveSelection(DEFAULT_OWNER_SERVICE_IDS);

  const openCustomize = () => setCustomizeOpen(true);
  const closeCustomize = useCallback(() => {
    setCustomizeOpen(false);
    if (searchParams.has('customize')) {
      const next = new URLSearchParams(searchParams);
      next.delete('customize');
      setSearchParams(next, { replace: true });
    }
  }, [searchParams, setSearchParams]);

  const renderSetupState = () => {
    if (!hasAnyOwnerProperty) {
      return (
        <section className="owner-setup-card">
          <div className="owner-setup-icon owner-service-icon owner-service-property"><Building2 className="h-6 w-6" /></div>
          <p className="owner-eyebrow">Let&apos;s get started</p>
          <h2>Welcome to PG Finder, {displayName}!</h2>
          <p>Add your first PG to start managing rooms, tenants and rent in one place.</p>
          <button type="button" className="owner-primary-action" onClick={() => navigate('/owner/properties?wizard=1')}>
            <Plus className="h-5 w-5" /> Add Your PG
          </button>
          <ol className="owner-setup-steps">
            <li><span>1</span><div><strong>Add your property</strong><small>Share the basic PG details</small></div></li>
            <li><span>2</span><div><strong>Complete verification</strong><small>Submit the property and location for review</small></div></li>
            <li><span>3</span><div><strong>Add rooms and beds</strong><small>Set up your available inventory</small></div></li>
            <li><span>4</span><div><strong>Start managing</strong><small>Invite tenants and track your business</small></div></li>
          </ol>
          <button type="button" className="owner-secondary-action" onClick={() => navigate('/owner/more')}>
            Browse available services <ChevronRight className="h-4 w-4" />
          </button>
        </section>
      );
    }

    const property = correctionProperties[0] || pendingProperty || scopedProperties[0] || ownerProperties[0];
    if (!property) return null;
    const needsCorrection =
      correctionProperties.length > 0 ||
      property.approvalStatus === 'CORRECTIONS_REQUIRED' ||
      property.locationVerificationStatus === 'CORRECTIONS_REQUIRED' ||
      property.approvalStatus === 'REJECTED';
    const approvedAndVerified =
      property.approvalStatus === 'APPROVED' &&
      property.locationVerificationStatus === 'VERIFIED';
    const correctionMessage = property.adminComment || property.locationNotes;

    if (approvedAndVerified && scopedBeds.length === 0) {
      return (
        <section className="owner-setup-card">
          <div className="owner-setup-icon owner-service-icon owner-service-property"><CheckCircle2 className="h-6 w-6" /></div>
          <p className="owner-eyebrow">Property approved</p>
          <h2>Your rooms are ready to be set up</h2>
          <p>{property.name} is approved. Add floors, rooms and beds before bringing in tenants.</p>
          <div className="owner-setup-statuses">
            <span><CheckCircle2 className="h-4 w-4" /> PG approval <strong>Approved</strong></span>
            <span><CheckCircle2 className="h-4 w-4" /> Location <strong>Verified</strong></span>
            <span><BedDouble className="h-4 w-4" /> Inventory <strong>Not set up</strong></span>
          </div>
          <button
            type="button"
            className="owner-primary-action"
            onClick={() => {
              setOwnerSelectedPropertyId(property.id);
              navigate(`/owner/floors-beds/${property.id}`);
            }}
          >
            <BedDouble className="h-5 w-5" /> Set Up Rooms &amp; Beds
          </button>
          <button type="button" className="owner-secondary-action" onClick={() => navigate('/owner/properties')}>
            View my properties <ChevronRight className="h-4 w-4" />
          </button>
        </section>
      );
    }

    return (
      <section className={`owner-setup-card ${needsCorrection ? 'owner-setup-card-warning' : ''}`}>
        <div className={`owner-setup-icon owner-service-icon ${needsCorrection ? 'owner-service-complaints' : 'owner-service-analytics'}`}>
          {needsCorrection ? <AlertCircle className="h-6 w-6" /> : <Clock3 className="h-6 w-6" />}
        </div>
        <p className="owner-eyebrow">{needsCorrection ? 'Action needed' : 'Verification in progress'}</p>
        <h2>{needsCorrection ? 'Your PG needs an update' : 'Your PG is under review'}</h2>
        <p>
          {needsCorrection
            ? correctionMessage || 'Review the verification status and update the submitted property details.'
            : `${property.name} is waiting for the required approval and location checks.`}
        </p>
        <div className="owner-setup-statuses">
          <span><Building2 className="h-4 w-4" /> PG approval <StatusText status={property.approvalStatus} /></span>
          <span><CheckCircle2 className="h-4 w-4" /> Location <StatusText status={property.locationVerificationStatus} /></span>
        </div>
        <button type="button" className="owner-primary-action" onClick={() => navigate('/owner/properties')}>
          {needsCorrection ? 'Update Property' : 'View Verification Status'}
        </button>
        <button type="button" className="owner-secondary-action" onClick={() => navigate('/owner/profile')}>
          Help &amp; Support <ChevronRight className="h-4 w-4" />
        </button>
      </section>
    );
  };

  if (ownerProperties.length === 0 || !hasOperationalProperty) {
    return (
      <div className="owner-home space-y-5">
        <header className="owner-home-heading">
          <div>
            <p className="owner-eyebrow">PG Finder Owner</p>
            <h1>Welcome, {displayName}</h1>
            <p>Manage your PG business with less effort.</p>
          </div>
          <button type="button" className="owner-icon-action" aria-label="All services" onClick={() => navigate('/owner/more')}>
            <LayoutGrid className="h-5 w-5" />
          </button>
        </header>
        {renderSetupState()}
        <button type="button" className="owner-referral-card" onClick={() => navigate('/owner/referrals')}>
          <span className="owner-referral-icon"><Gift className="h-5 w-5" /></span>
          <span className="min-w-0 flex-1 text-left">
            <strong>Refer &amp; Grow</strong>
            <small>Invite other PG owners and explore your rewards.</small>
          </span>
          <ChevronRight className="h-5 w-5 shrink-0" />
        </button>
        <MoreServicesSheet
          open={customizeOpen}
          onClose={closeCustomize}
          title="Customize Quick Links"
          categories={customizationCategories}
          onNavigate={(service) => {
            if (service.to) navigate(propertyQuery(service.to));
          }}
          customizeLabel="Customize Quick Links"
          availableForCustomization={availableForCustomization}
          selectedIds={validSelectedIds}
          maxSelections={11}
          onSaveCustomization={saveSelection}
          onResetCustomization={resetSelection}
          initialCustomizing
        />
      </div>
    );
  }

  const attentionItems = [
    {
      id: 'joining',
      label: 'Joining requests',
      description: 'Review new tenant applications',
      count: pendingJoiningRequests,
      icon: <Users className="h-5 w-5" />,
      tone: 'joining',
      to: propertyQuery('/owner/tenant-onboarding?tab=requests'),
    },
    {
      id: 'guests',
      label: 'Guest pass requests',
      description: 'Approve or decline visits',
      count: pendingGuestRequests,
      icon: <QrCode className="h-5 w-5" />,
      tone: 'guests',
      to: propertyQuery('/owner/visitor-management'),
    },
    {
      id: 'complaints',
      label: 'Open complaints',
      description: 'Follow up with your tenants',
      count: openComplaints,
      icon: <AlertCircle className="h-5 w-5" />,
      tone: 'complaints',
      to: propertyQuery('/owner/more?section=complaints'),
    },
    {
      id: 'leaving',
      label: 'Leaving requests',
      description: 'Review tenant checkout requests',
      count: pendingCheckouts,
      icon: <ArrowUpRight className="h-5 w-5" />,
      tone: 'joining',
      to: propertyQuery('/owner/tenants?tab=checkouts'),
    },
    {
      id: 'repairs',
      label: 'Pending repairs',
      description: 'Track outstanding repair work',
      count: openRepairs,
      icon: <Wrench className="h-5 w-5" />,
      tone: 'repairs',
      to: propertyQuery('/owner/maintenance?tab=requests'),
    },
    {
      id: 'overdue',
      label: 'Overdue rent',
      description: 'Follow up on unpaid invoices',
      count: overdueInvoices,
      icon: <Wallet className="h-5 w-5" />,
      tone: 'rent',
      to: propertyQuery('/owner/finance?tab=rent&status=Overdue'),
    },
  ];

  return (
    <div className="owner-home space-y-5">
      <header className="owner-home-heading">
        <div>
          <p className="owner-eyebrow">PG Finder Owner</p>
          <h1>Good {currentDate.getHours() < 12 ? 'morning' : currentDate.getHours() < 17 ? 'afternoon' : 'evening'}, {displayName}</h1>
          <p>Manage your PG business.</p>
        </div>
        <div className="owner-home-heading-actions">
          <button
            type="button"
            className="owner-icon-action"
            aria-label="Customize Quick Links"
            title="Customize Quick Links"
            onClick={openCustomize}
          >
            <Settings className="h-5 w-5" />
          </button>
          <button
            type="button"
            className="owner-icon-action"
            aria-label="Open profile"
            title="Profile"
            onClick={() => navigate('/owner/profile')}
          >
            <span className="owner-avatar">{currentUser?.avatarInitials || 'PG'}</span>
          </button>
        </div>
      </header>

      <section className="owner-property-filter">
        <div>
          <span className="owner-eyebrow">{ownerProperties.length > 1 ? 'View business' : 'Your property'}</span>
          <strong>{ownerProperties.length > 1 ? 'Property overview' : ownerProperties[0]?.name}</strong>
        </div>
        {ownerProperties.length > 1 ? (
          <select
            value={effectivePropertyId}
            onChange={(event) => setOwnerSelectedPropertyId(event.target.value)}
            aria-label="Filter dashboard by property"
          >
            <option value="ALL">All Properties</option>
            {ownerProperties.map((property) => (
              <option key={property.id} value={property.id}>{property.name}</option>
            ))}
          </select>
        ) : (
          <span className="owner-property-city">{ownerProperties[0]?.city}</span>
        )}
      </section>

      {correctionProperties.length > 0 && (
        <button type="button" className="owner-correction-banner" onClick={() => navigate('/owner/properties')}>
          <AlertCircle className="h-5 w-5 shrink-0" />
          <span><strong>{correctionProperties.length} PG{correctionProperties.length === 1 ? '' : 's'} need an update</strong><small>Review the correction details and resubmit when ready.</small></span>
          <ChevronRight className="h-5 w-5 shrink-0" />
        </button>
      )}

      <section className="owner-rent-card">
        <div className="owner-rent-heading">
          <div>
            <span>Rent collected</span>
            <small>{periodLabel(currentDate)}</small>
          </div>
          <Wallet className="h-5 w-5" />
        </div>
        <strong className="owner-rent-total">{formatINR(monthRentCollected)}</strong>
        <div className="owner-rent-footer">
          <div>
            <span>Pending rent</span>
            <strong>{formatINR(outstandingRent)}</strong>
            <small>Expenses this month: {formatINR(monthExpenses)}</small>
          </div>
          <button type="button" onClick={() => navigate(propertyQuery('/owner/finance?tab=rent'))}>
            Collect Rent <ChevronRight className="h-4 w-4" />
          </button>
        </div>
      </section>

      <section className="owner-inventory-section">
        <div className="owner-section-heading">
          <div>
            <h2>Bed availability</h2>
            <p>{activeTenants} active {activeTenants === 1 ? 'tenant' : 'tenants'}</p>
          </div>
          <button type="button" onClick={() => navigate(propertyQuery('/owner/floors-beds'))}>
            View beds <ChevronRight className="h-4 w-4" />
          </button>
        </div>
        <div className="owner-bed-grid">
          {[
            { label: 'Total beds', value: scopedBeds.length, tone: 'property', status: 'All' },
            { label: 'Occupied', value: occupiedBeds, tone: 'occupied', status: 'Occupied' },
            { label: 'Available', value: availableBeds, tone: 'available', status: 'Available' },
            { label: 'Reserved', value: reservedBeds, tone: 'reserved', status: 'Reserved' },
          ].map((item) => (
            <button
              type="button"
              key={item.label}
              className={`owner-bed-card owner-bed-${item.tone}`}
              onClick={() => navigate(propertyQuery(`/owner/floors-beds?status=${encodeURIComponent(item.status)}`))}
            >
              <span>{item.label}</span>
              <strong>{item.value}</strong>
            </button>
          ))}
        </div>
        {(maintenanceBeds > 0 || inactiveBeds > 0) && (
          <div className="owner-bed-extra">
            {maintenanceBeds > 0 && <span><i className="owner-dot owner-dot-maintenance" /> Maintenance <strong>{maintenanceBeds}</strong></span>}
            {inactiveBeds > 0 && <span><i className="owner-dot owner-dot-inactive" /> Inactive <strong>{inactiveBeds}</strong></span>}
          </div>
        )}
      </section>

      <section className="owner-card owner-occupancy-card">
        <div className="owner-section-heading">
          <div>
            <h2>Occupancy</h2>
            <p>{occupiedBeds} of {scopedBeds.length} beds occupied</p>
          </div>
          <strong>{occupancyPercent}%</strong>
        </div>
        <div className="owner-occupancy-track" role="img" aria-label={`Occupancy ${occupancyPercent} percent`}>
          {scopedBeds.length > 0 && (
            <>
              <span className="owner-segment-occupied" style={{ width: `${(occupiedBeds / scopedBeds.length) * 100}%` }} />
              <span className="owner-segment-available" style={{ width: `${(availableBeds / scopedBeds.length) * 100}%` }} />
              <span className="owner-segment-reserved" style={{ width: `${(reservedBeds / scopedBeds.length) * 100}%` }} />
              <span className="owner-segment-maintenance" style={{ width: `${(maintenanceBeds / scopedBeds.length) * 100}%` }} />
              <span className="owner-segment-inactive" style={{ width: `${(inactiveBeds / scopedBeds.length) * 100}%` }} />
            </>
          )}
        </div>
        <div className="owner-occupancy-legend">
          <span><i className="owner-dot owner-dot-occupied" />Occupied {occupiedBeds}</span>
          <span><i className="owner-dot owner-dot-available" />Available {availableBeds}</span>
          <span><i className="owner-dot owner-dot-reserved" />Reserved {reservedBeds}</span>
          {maintenanceBeds > 0 && <span><i className="owner-dot owner-dot-maintenance" />Maintenance {maintenanceBeds}</span>}
          {inactiveBeds > 0 && <span><i className="owner-dot owner-dot-inactive" />Inactive {inactiveBeds}</span>}
        </div>
      </section>

      <section className="owner-quick-links-section">
        <div className="owner-section-heading">
          <div>
            <h2>Quick Links</h2>
            <p>Your everyday PG services</p>
          </div>
          <button type="button" onClick={openCustomize}>Customize</button>
        </div>
        <div className="owner-quick-links-grid">
          {quickServices.map((service) => (
            <QuickLinkTile
              key={service.id}
              icon={service.icon}
              label={service.label}
              count={service.count}
              tone={service.tone || 'more'}
              variant="owner"
              onClick={() => service.to && navigate(propertyQuery(service.to))}
            />
          ))}
          <QuickLinkTile
            icon={<LayoutGrid />}
            label="More"
            tone="more"
            variant="owner"
            onClick={() => navigate('/owner/more')}
          />
        </div>
      </section>
      {preferenceError && (
        <p role="alert" className="rounded-xl border border-red-300 bg-red-50 px-3 py-2 text-sm text-red-800 dark:border-red-900 dark:bg-red-950/40 dark:text-red-200">
          {preferenceError}
        </p>
      )}

      <section className="owner-card owner-attention-card">
        <div className="owner-section-heading">
          <div>
            <h2>Needs your attention</h2>
            <p>Tasks that may need a follow-up</p>
          </div>
        </div>
        {attentionItems.some((item) => item.count > 0) ? (
          <div className="owner-attention-list">
            {attentionItems.filter((item) => item.count > 0).map((item) => (
              <button type="button" key={item.id} className="owner-attention-row" onClick={() => navigate(item.to)}>
                <span className={`owner-service-icon owner-service-${item.tone}`}>{item.icon}</span>
                <span className="owner-attention-copy"><strong>{item.label}</strong><small>{item.description}</small></span>
                <strong className="owner-attention-count">{item.count}</strong>
                <ChevronRight className="h-4 w-4 shrink-0 text-slate-400" />
              </button>
            ))}
          </div>
        ) : (
          <div className="owner-attention-empty">
            <CheckCircle2 className="h-5 w-5" />
            <span><strong>You&apos;re all caught up</strong><small>There are no pending tasks right now.</small></span>
          </div>
        )}
      </section>

      <section className="owner-card owner-activity-card">
        <div className="owner-section-heading">
          <div>
            <h2>Recent rent payments</h2>
            <p>Latest payments recorded for these properties</p>
          </div>
          <button type="button" onClick={() => navigate(propertyQuery('/owner/finance?tab=history'))}>
            View all <ChevronRight className="h-4 w-4" />
          </button>
        </div>
        {recentPayments.length > 0 ? (
          <div className="owner-activity-list">
            {recentPayments.map((payment) => {
              const invoice = invoiceById.get(payment.invoiceId);
              const property = propertyById.get(payment.propertyId);
              return (
                <div key={payment.id} className="owner-activity-row">
                  <span className="owner-service-icon owner-service-rent"><Wallet className="h-5 w-5" /></span>
                  <span className="owner-activity-copy">
                    <strong>{invoice?.tenantName || tenantNameById.get(payment.tenantId) || 'Tenant rent payment'}</strong>
                    <small>{property?.name || 'Property'} · {displayDate(payment.paidAt)}</small>
                  </span>
                  <strong className="owner-activity-amount">{formatINR(payment.amount)}</strong>
                </div>
              );
            })}
          </div>
        ) : (
          <div className="owner-empty-message">No rent payments have been recorded for this property yet.</div>
        )}
      </section>

      <button type="button" className="owner-referral-card" onClick={() => navigate('/owner/referrals')}>
        <span className="owner-referral-icon"><Gift className="h-5 w-5" /></span>
        <span className="min-w-0 flex-1 text-left">
          <strong>Refer &amp; Grow</strong>
          <small>Invite other PG owners and explore your rewards.</small>
        </span>
        <ChevronRight className="h-5 w-5 shrink-0" />
      </button>

      <MoreServicesSheet
        open={customizeOpen}
        onClose={closeCustomize}
        title="Customize Quick Links"
        categories={customizationCategories}
        onNavigate={(service) => {
          if (service.to) navigate(propertyQuery(service.to));
        }}
        customizeLabel="Customize Quick Links"
        availableForCustomization={availableForCustomization}
        selectedIds={validSelectedIds}
        maxSelections={11}
        onSaveCustomization={saveSelection}
        onResetCustomization={resetSelection}
        initialCustomizing
      />
    </div>
  );
};
