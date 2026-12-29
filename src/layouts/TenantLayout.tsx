import { TenantErrorBoundary } from '../components/tenant/TenantStates';
import React, { useEffect } from 'react';
import { NavLink, Outlet, useLocation, useNavigate } from 'react-router-dom';
import {
  Bell,
  Building2,
  ChevronLeft,
  Heart,
  House,
  Search,
  Share2,
  UserRound,
  Users,
} from 'lucide-react';
import { usePGFinder } from '../context/PGFinderContext';
import { useTenantLanguage } from '../utils/tenantI18n';
import { publicAppUrl } from '../lib/appUrl';
import '../tenant.css';

const titles: Record<string, string> = {
  'pg-rules': 'PG Rules',
  'food-menu': 'Food Menu',
  rent: 'My Rent',
  complaints: 'Complaints',
  notices: 'Notices',
  parcels: 'Parcels',
  documents: 'Tenant Documents',
  home: 'PG Finder',
  join: 'Join a PG',
  explore: 'Explore PGs',
  connect: 'Connect',
  'my-pg': 'My PG',
  profile: 'My Account',
  events: 'Startup Events',
  local: 'Local Services',
  expenses: 'My Expenses',
  'visitor-pass': 'Guest Pass',
  referrals: 'Refer & Earn',
  rewards: 'My Rewards',
  maintenance: 'Maintenance',
  requests: 'My Requests',
  notifications: 'Notifications',
  settings: 'Settings',
  language: 'Select Language',
  support: 'Help & Support',
  'edit-profile': 'Edit Profile',
  more: 'More Services',
  'account-preferences': 'Account Preferences',
};

const tabTitles: Record<string, string> = {
  rent: 'Pay Rent',
  history: 'Payment History',
  food: 'Food Menu',
  complaints: 'Complaints',
  parcels: 'Parcels',
  notices: 'Notices',
  checkout: 'Leave PG',
  documents: 'Tenant Documents',
  rules: 'PG Rules',
};

const navigation = [
  ['home', House, 'home'],
  ['explore', Search, 'explore'],
  ['connect', Users, 'connect'],
  ['my-pg', Building2, 'myPg'],
  ['profile', UserRound, 'profile'],
] as const;

export function TenantLayout() {
  const {
    currentUser,
    selectedCity,
    notifications,
    properties,
    savedPropertyIds,
    toggleSaveProperty,
  } = usePGFinder();
  const { t } = useTenantLanguage();
  const location = useLocation();
  const navigate = useNavigate();
  const section = location.pathname.split('/')[2];
  const home = section === 'home';
  const myPg = section === 'my-pg';
  const profile = section === 'profile';
  const explore = /^\/tenant\/explore\/?$/.test(location.pathname);
  const reviewComposer = section === 'reviews' && Boolean(location.pathname.split('/')[3]);
  const details = section === 'explore' && /^\/tenant\/explore\/[^/]+/.test(location.pathname);
  const propertyId = details ? location.pathname.split('/')[3] : '';
  const detailsProperty = properties.find((property) => property.id === propertyId);
  const tab = new URLSearchParams(location.search).get('tab');
  const title = new URLSearchParams(location.search).get('join') === '1'
    ? 'Request to Join PG'
    : details
      ? 'PG Details'
      : new URLSearchParams(location.search).get('saved') === '1'
        ? 'Saved PGs'
        : tab && section === 'my-pg'
          ? tabTitles[tab]
          : titles[section];
  const events = section === 'events' || section === 'connect' || (section === 'explore' && tab === 'events');
  const unread = notifications.filter(
    (notification) => (notification.targetRole === 'TENANT' || notification.targetRole === 'ALL') && !notification.read,
  ).length;

  useEffect(() => {
    if (section !== 'explore') document.querySelector('.tenant-main')?.scrollTo(0, 0);
  }, [location.pathname, location.search, section]);

  const shareDetails = async () => {
    if (!detailsProperty) return;
    const url = publicAppUrl(`/tenant/explore/${detailsProperty.id}`);
    if (navigator.share) {
      await navigator.share({
        title: detailsProperty.name,
        text: `${detailsProperty.name} - ${detailsProperty.locality}, ${detailsProperty.city}`,
        url,
      });
    } else {
      await navigator.clipboard?.writeText(url);
    }
  };

  return (
    <div className={`tenant-app${details ? ' tenant-app-details' : ''}${reviewComposer ? ' tenant-app-review' : ''}${home ? ' tenant-app-home' : ''}${myPg ? ' tenant-app-my-pg' : ''}${profile ? ' tenant-app-profile' : ''}${explore ? ' tenant-app-explore' : ''}`}>
      {!reviewComposer
        ? (
          <>
            {!home && !myPg && !profile && !explore && !details && !events
              ? (
                <header className="tenant-header">
                  <div className="tenant-header-row">
                    <button
                      type="button"
                      aria-label="Back"
                      onClick={() => window.history.length > 1 ? navigate(-1) : navigate('/tenant/home')}
                    >
                      <ChevronLeft />
                    </button>
                    <h1>{title || 'PG Details'}</h1>
                    {details
                      ? (
                        <>
                          {detailsProperty
                            ? (
                              <button
                                type="button"
                                aria-label={savedPropertyIds.includes(detailsProperty.id) ? 'Remove saved PG' : 'Save PG'}
                                onClick={() => {
                                  if (!currentUser) {
                                    navigate('/auth', { state: { from: location } });
                                    return;
                                  }
                                  toggleSaveProperty(detailsProperty.id);
                                }}
                                className="tenant-notification"
                              >
                                <Heart fill={savedPropertyIds.includes(detailsProperty.id) ? 'currentColor' : 'none'} />
                              </button>
                            )
                            : null}
                          <button type="button" aria-label="Share PG" onClick={() => void shareDetails()}>
                            <Share2 />
                          </button>
                        </>
                      )
                      : (
                        <button
                          type="button"
                          aria-label={`Notifications${unread ? `, ${unread} unread` : ''}`}
                          onClick={() => navigate('/tenant/notifications')}
                          className="tenant-notification"
                        >
                          <Bell />
                          {unread > 0 ? <span /> : null}
                        </button>
                      )}
                  </div>
                </header>
              )
              : null}
            <aside className="tenant-desktop-sidebar" aria-label="Tenant desktop navigation">
              <div className="tenant-sidebar-brand"><House /><strong>PG Finder</strong></div>
              <nav>
                {navigation.map(([path, Icon, key]) => (
                  <NavLink
                    key={path}
                    to={`/tenant/${path}`}
                    className={({ isActive }) => isActive ? 'active' : ''}
                  >
                    <Icon size={20} />
                    <span>{t(key)}</span>
                  </NavLink>
                ))}
              </nav>
            </aside>
          </>
        )
        : null}
      <main className="tenant-main">
        <div className="tenant-content">
          <TenantErrorBoundary key={events ? `${location.pathname}:events` : explore ? location.pathname : location.pathname + location.search}>
            <Outlet />
          </TenantErrorBoundary>
        </div>
      </main>
      {!details && !reviewComposer
        ? (
          <nav className="tenant-bottom" aria-label="Tenant navigation">
            {navigation.map(([path, Icon, key]) => (
              <NavLink
                key={path}
                to={`/tenant/${path}`}
                className={({ isActive }) => isActive ? 'active' : ''}
              >
                <span><Icon size={25} /></span>
                <small>{t(key)}</small>
              </NavLink>
            ))}
          </nav>
        )
        : null}
    </div>
  );
}
