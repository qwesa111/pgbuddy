import { useEffect, useState } from 'react';

export const availabilityDate = (value: string | null | undefined) => value
  ? new Intl.DateTimeFormat('en-IN', { day: 'numeric', month: 'short', year: 'numeric', timeZone: 'UTC' }).format(new Date(`${value.slice(0, 10)}T00:00:00Z`))
  : 'Not scheduled';

// Reuse allocation events and focus refresh; no availability polling or separate cron.
export function useAvailabilityRefresh() {
  const [revision, setRevision] = useState(0);
  useEffect(() => {
    const refresh = () => setRevision(value => value + 1);
    const visible = () => { if (document.visibilityState === 'visible') refresh(); };
    window.addEventListener('tenant-allocation-updated', refresh);
    window.addEventListener('inventory-updated', refresh);
    window.addEventListener('focus', refresh);
    document.addEventListener('visibilitychange', visible);
    return () => {
      window.removeEventListener('tenant-allocation-updated', refresh);
      window.removeEventListener('inventory-updated', refresh);
      window.removeEventListener('focus', refresh);
      document.removeEventListener('visibilitychange', visible);
    };
  }, []);
  return revision;
}
