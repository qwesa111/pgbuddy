import React from 'react';
import { Link } from 'react-router-dom';
import { Bell, House, Moon, Sun } from 'lucide-react';
import { usePGFinder } from '../../context/PGFinderContext';
import { useTheme } from '../../context/ThemeContext';
import { HomeSection } from '../../pages/tenant/tenantHomeMotion';

export function ExploreHeader() {
  const context = usePGFinder();
  const { resolvedTheme, setPreference } = useTheme();
  const unread = context.notifications.filter(item =>
    (item.targetRole === 'TENANT' || item.targetRole === 'ALL') && !item.read,
  ).length;

  return (
    <header className="tenant-home-header explore-header">
      <div className="tenant-home-header-top">
        <Link to="/tenant/home" className="tenant-home-brand" aria-label="Home">
          <House size={22} aria-hidden="true" />
        </Link>
        <div className="tenant-home-header-actions">
          <button
            type="button"
            className="tenant-home-theme"
            aria-label={`Switch to ${resolvedTheme === 'dark' ? 'light' : 'dark'} mode`}
            onClick={() => setPreference(resolvedTheme === 'dark' ? 'light' : 'dark')}
          >
            <Sun size={22} aria-hidden="true" className={resolvedTheme === 'dark' ? 'is-active' : ''} />
            <Moon size={22} aria-hidden="true" className={resolvedTheme === 'light' ? 'is-active' : ''} />
          </button>
          <Link
            to="/tenant/notifications"
            className="tenant-home-notifications"
            aria-label={`Notifications${unread ? `, ${unread} unread` : ''}`}
          >
            <Bell size={22} aria-hidden="true" />
            {!context.notificationsLoading && !context.notificationsError && unread > 0
              ? <span>{unread > 9 ? '9+' : unread}</span>
              : null}
          </Link>
        </div>
      </div>
    </header>
  );
}

export function ExploreNavigation({ activeTab }: { activeTab: string }) {
  return (
    <HomeSection delay={450}>
      <nav className="explore-tabs" aria-label="Discovery">
        <Link aria-current={activeTab === 'pgs' ? 'page' : undefined} to="/tenant/explore">Explore PGs</Link>
        <Link aria-current={activeTab === 'local' ? 'page' : undefined} to="/tenant/explore?tab=local">Local Services</Link>
        <Link aria-current={activeTab === 'events' ? 'page' : undefined} to="/tenant/explore?tab=events">Startup Events</Link>
      </nav>
    </HomeSection>
  );
}
