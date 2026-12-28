import React from 'react';
import { Link } from 'react-router-dom';
import { Bell, House, Moon, Sun } from 'lucide-react';
import { usePGFinder } from '../../context/PGFinderContext';
import { useTheme } from '../../context/ThemeContext';

export function TenantHomeHeaderTop() {
  const context = usePGFinder();
  const { resolvedTheme, setPreference } = useTheme();
  const unreadNotifications = context.notifications.filter(
    (notification) => (notification.targetRole === 'TENANT' || notification.targetRole === 'ALL') && !notification.read,
  ).length;

  return (
    <div className="tenant-home-header-top">
      <Link to="/tenant/home" className="tenant-home-brand" aria-label="PG Buddy home">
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
          aria-label={`Notifications${unreadNotifications ? `, ${unreadNotifications} unread` : ''}`}
        >
          <Bell size={22} aria-hidden="true" />
          {!context.notificationsLoading && !context.notificationsError && unreadNotifications > 0
            ? <span>{unreadNotifications > 9 ? '9+' : unreadNotifications}</span>
            : null}
        </Link>
      </div>
    </div>
  );
}
