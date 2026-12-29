import { useEffect, useState } from 'react';
import { useAuth } from '../../auth/AuthContext';
import { usePGFinder } from '../../context/PGFinderContext';
import { listOwnerPropertySummaries, listOwnerFinancialProperties } from '../../features/properties/propertyApi';

export interface DashboardProperty { id: string; name: string; code?: string; status: string }
export function useOwnerDashboard(approvedOnly = false, financialHistory = false) {
  const { user } = useAuth();
  const { currentUser, properties, ownerSelectedPropertyId, setOwnerSelectedPropertyId } = usePGFinder();
  const [records, setRecords] = useState<DashboardProperty[]>([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState('');
  const [page, setPage] = useState(0);
  const [total, setTotal] = useState(0);
  const [refresh, setRefresh] = useState(0);
  const ownerId = currentUser?.id || '';
  useEffect(() => {
    let active = true;
    setLoading(true); setError('');
    if (!user) {
      const items = properties.filter((p) => p.ownerId === ownerId && !p.archived && (!approvedOnly || p.approvalStatus === 'APPROVED')).map((p) => ({ id: p.id, name: p.name, status: p.approvalStatus }));
      setRecords(items); setTotal(items.length); setLoading(false);
      return;
    }
    const listProperties = financialHistory ? listOwnerFinancialProperties : listOwnerPropertySummaries;
    void listProperties({ limit: 20, offset: page * 20, status: approvedOnly ? 'APPROVED' : 'ALL' }).then(async (result) => {
      const items = result.items.map((p) => ({ id: p.id, name: p.propertyName || 'Untitled PG', code: p.propertyCode, status: p.approvalStatus }));
      // Keep the selected record available even when it belongs to another bounded page.
      if (ownerSelectedPropertyId !== 'ALL' && !items.some((p) => p.id === ownerSelectedPropertyId)) {
        const selected = await listProperties({ limit: 1, offset: 0, propertyId: ownerSelectedPropertyId, status: approvedOnly ? 'APPROVED' : 'ALL' });
        items.push(...selected.items.map((p) => ({ id: p.id, name: p.propertyName || 'Untitled PG', code: p.propertyCode, status: p.approvalStatus })));
      }
      // An approved property may be beyond the first page of draft properties.
      if (!approvedOnly && !items.some((p) => p.status === 'APPROVED')) {
        const approved = await listProperties({ limit: 1, offset: 0, status: 'APPROVED' });
        items.push(...approved.items.filter((p) => !items.some((item) => item.id === p.id)).map((p) => ({ id: p.id, name: p.propertyName || 'Untitled PG', code: p.propertyCode, status: p.approvalStatus })));
      }
      if (active) { setRecords(items); setTotal(result.totalCount); }
    }).catch((reason: unknown) => { if (active) setError(reason instanceof Error ? reason.message : 'Unable to load properties.'); })
      .finally(() => { if (active) setLoading(false); });
    return () => { active = false; };
  }, [user, ownerId, properties, approvedOnly, financialHistory, page, refresh, ownerSelectedPropertyId]);
  const approved = records.filter((p) => p.status === 'APPROVED');
  const selected = approved.find((p) => p.id === ownerSelectedPropertyId) || approved[0];
  return { records, approved, selected, loading, error, total, page, setPage, ownerId, demo: !user, retry: () => setRefresh((n) => n + 1), select: setOwnerSelectedPropertyId };
}
