import React, { useEffect, useMemo, useState } from 'react';
import { useNavigate, useSearchParams } from 'react-router-dom';
import {
  Building2,
  FileText,
  Image as ImageIcon,
  RefreshCw,
  ShieldCheck,
  UserPlus,
  X,
} from 'lucide-react';
import { supabase } from '../../lib/supabase';
import { AdminDataTable, TableColumn } from '../../components/ui/AdminDataTable';
import { KpiCard, StatusText } from '../../components/ui/Primitives';
import {
  getAdminOwnerDetails,
  getAdminTenantDetails,
  listAdminAccounts,
  AccountSummary,
  OwnerAccountRow,
  TenantAccountRow,
} from '../../features/admin/userAdministrationApi';
import { getPrivatePhotoUrls } from '../../features/properties/propertyApi';

type Tab = 'owners' | 'tenants' | 'roles';
type JsonRecord = Record<string, unknown>;

const notProvided = (value: unknown) =>
  value === null || value === undefined || value === '' ? 'Not Provided' : String(value);

const formatDate = (value: unknown) => {
  if (!value) return 'Not Provided';
  const date = new Date(String(value));
  return Number.isNaN(date.getTime()) ? 'Not Provided' : date.toLocaleString();
};

const languageLabel = (value: unknown) =>
  value === 'te' ? 'Telugu' : value === 'hi' ? 'Hindi' : value === 'en' ? 'English' : 'Not Provided';

const arr = (value: unknown): JsonRecord[] => (Array.isArray(value) ? value as JsonRecord[] : []);

function DetailModal({
  open,
  title,
  subtitle,
  onClose,
  children,
  loading,
  error,
  onRetry,
}: {
  open: boolean;
  title: string;
  subtitle?: string;
  onClose: () => void;
  children: React.ReactNode;
  loading?: boolean;
  error?: string;
  onRetry?: () => void;
}) {
  useEffect(() => {
    if (!open) return;
    const previous = document.body.style.overflow;
    document.body.style.overflow = 'hidden';
    const onKey = (event: KeyboardEvent) => {
      if (event.key === 'Escape') onClose();
    };
    window.addEventListener('keydown', onKey);
    return () => {
      document.body.style.overflow = previous;
      window.removeEventListener('keydown', onKey);
    };
  }, [open, onClose]);

  if (!open) return null;
  return (
    <div className="fixed inset-0 z-50 flex items-end sm:items-center justify-center bg-black/50 p-0 sm:p-4" role="dialog" aria-modal="true">
      <div className="w-full sm:max-w-[94vw] sm:h-[90dvh] max-h-[94dvh] flex min-h-0 flex-col overflow-hidden rounded-t-3xl border border-emerald-900/20 bg-white shadow-xl sm:rounded-2xl dark:border-slate-700 dark:bg-[#111827]">
        <div className="flex shrink-0 items-start justify-between gap-4 bg-[#064E3B] px-5 py-4 text-white">
          <div className="min-w-0">
            <h2 className="truncate text-base font-semibold">{title}</h2>
            {subtitle && <p className="mt-0.5 truncate text-xs text-emerald-100">{subtitle}</p>}
          </div>
          <button type="button" onClick={onClose} aria-label="Close dialog" className="flex h-10 w-10 shrink-0 items-center justify-center rounded-lg hover:bg-white/10">
            <X className="h-4 w-4" />
          </button>
        </div>
        <div className="min-h-0 flex-1 overflow-y-auto p-4 sm:p-5 [scrollbar-width:thin]">
          {loading ? (
            <div className="grid gap-3">
              <div className="h-24 animate-pulse rounded-xl bg-slate-100 dark:bg-slate-800" />
              <div className="h-40 animate-pulse rounded-xl bg-slate-100 dark:bg-slate-800" />
            </div>
          ) : error ? (
            <div className="rounded-xl border border-red-200 bg-red-50 p-4 text-sm text-red-700 dark:border-red-900 dark:bg-red-950/30 dark:text-red-300">
              <div>{error}</div>
              {onRetry && (
                <button type="button" onClick={onRetry} className="mt-3 inline-flex items-center gap-2 rounded-lg border px-3 py-2 font-semibold">
                  <RefreshCw className="h-4 w-4" /> Retry
                </button>
              )}
            </div>
          ) : children}
        </div>
        <div className="sticky bottom-0 flex shrink-0 justify-end border-t border-slate-200 bg-white px-4 py-3 dark:border-slate-700 dark:bg-[#111827]">
          <button type="button" onClick={onClose} className="min-h-10 rounded-xl border border-slate-300 px-5 text-xs font-semibold dark:border-slate-600">Close</button>
        </div>
      </div>
    </div>
  );
}

function FieldGrid({ fields }: { fields: Array<[string, React.ReactNode]> }) {
  return (
    <div className="grid grid-cols-1 gap-2 rounded-xl border border-slate-200 p-3 text-xs sm:grid-cols-2 dark:border-slate-700">
      {fields.map(([label, value]) => (
        <div key={label}>
          <span className="text-slate-500 dark:text-slate-400">{label}: </span>
          <span className="font-medium text-slate-900 dark:text-slate-100">{value}</span>
        </div>
      ))}
    </div>
  );
}

async function readTenantMedia(mediaId: string) {
  const { data, error } = await supabase.functions.invoke('tenant-media-read-url', {
    body: { mediaId, purpose: 'Super Admin account review' },
  });
  if (error) {
    let status = 0;
    let responseBody = '';
    if (error.context instanceof Response) {
      status = error.context.status;
      try {
        responseBody = await error.context.clone().text();
      } catch {
        responseBody = '';
      }
    }
    throw new Error(
      `Tenant media request failed (HTTP ${status || 'unknown'}${responseBody ? `: ${responseBody}` : ''})`,
    );
  }
  return String((data as { url?: string })?.url || '');
}

export const AdminUsersPage: React.FC = () => {
  const navigate = useNavigate();
  const [searchParams, setSearchParams] = useSearchParams();
  const initialTab = (searchParams.get('tab') as Tab) || 'owners';
  const [tab, setTab] = useState<Tab>(initialTab);

  const [ownerRows, setOwnerRows] = useState<OwnerAccountRow[]>([]);
  const [tenantRows, setTenantRows] = useState<TenantAccountRow[]>([]);
  const [ownerSummary, setOwnerSummary] = useState<AccountSummary | null>(null);
  const [tenantSummary, setTenantSummary] = useState<AccountSummary | null>(null);
  const [cities, setCities] = useState<string[]>([]);
  const [ownerTotal, setOwnerTotal] = useState(0);
  const [tenantTotal, setTenantTotal] = useState(0);
  const [page, setPage] = useState(1);
  const [pageSize, setPageSize] = useState<10 | 25 | 50 | 100>(10);
  const [search, setSearch] = useState('');
  const [sortKey, setSortKey] = useState('');
  const [sortDir, setSortDir] = useState<'asc' | 'desc'>('asc');
  const [ownerFilters, setOwnerFilters] = useState<Record<string, string>>({
    accountStatus: 'ALL', registrationStatus: 'ALL', city: 'ALL',
  });
  const [tenantFilters, setTenantFilters] = useState<Record<string, string>>({
    accountStatus: 'ALL', registrationStatus: 'ALL', stayStatus: 'ALL',
    city: 'ALL', stayType: 'ALL', source: 'ALL',
  });
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState('');
  const [selectedOwner, setSelectedOwner] = useState<OwnerAccountRow | null>(null);
  const [selectedTenant, setSelectedTenant] = useState<TenantAccountRow | null>(null);
  const [ownerDetail, setOwnerDetail] = useState<JsonRecord | null>(null);
  const [tenantDetail, setTenantDetail] = useState<JsonRecord | null>(null);
  const [detailLoading, setDetailLoading] = useState(false);
  const [detailError, setDetailError] = useState('');
  const [propertyDetail, setPropertyDetail] = useState<JsonRecord | null>(null);
  const [propertyLoading, setPropertyLoading] = useState(false);
  const [propertyError, setPropertyError] = useState('');
  const [propertyMedia, setPropertyMedia] = useState<Array<{ photoId: string; url: string }>>([]);
  const [propertyMediaError, setPropertyMediaError] = useState('');
  const [previewPhoto, setPreviewPhoto] = useState<string | null>(null);

  useEffect(() => {
    if (!previewPhoto) return;
    const onKey = (event: KeyboardEvent) => {
      if (event.key === 'Escape') setPreviewPhoto(null);
    };
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  }, [previewPhoto]);

  const activeFilters = tab === 'owners' ? ownerFilters : tenantFilters;

  const load = async () => {
    setLoading(true);
    setError('');
    try {
      if (tab === 'owners') {
        const result = await listAdminAccounts<OwnerAccountRow>('OWNER', {
          limit: pageSize,
          offset: (page - 1) * pageSize,
          search,
          accountStatus: ownerFilters.accountStatus,
          registrationStatus: ownerFilters.registrationStatus,
          city: ownerFilters.city,
        });
        setOwnerRows(result.items);
        setOwnerTotal(result.totalCount);
        setOwnerSummary(result.summary);
        setCities(result.cities);
      } else if (tab === 'tenants') {
        const result = await listAdminAccounts<TenantAccountRow>('TENANT', {
          limit: pageSize,
          offset: (page - 1) * pageSize,
          search,
          accountStatus: tenantFilters.accountStatus,
          registrationStatus: tenantFilters.registrationStatus,
          stayStatus: tenantFilters.stayStatus,
          stayType: tenantFilters.stayType,
          source: tenantFilters.source,
          city: tenantFilters.city,
        });
        setTenantRows(result.items);
        setTenantTotal(result.totalCount);
        setTenantSummary(result.summary);
        setCities(result.cities);
      }
    } catch (reason) {
      setError(reason instanceof Error ? reason.message : 'Supabase request failed.');
    } finally {
      setLoading(false);
    }
  };

  useEffect(() => {
    void load();
  }, [tab, page, pageSize, search, sortKey, sortDir, ownerFilters, tenantFilters]);

  const switchTab = (next: Tab) => {
    setTab(next);
    setPage(1);
    setSearch('');
    setSearchParams({ tab: next });
  };

  const openOwner = async (row: OwnerAccountRow) => {
    setSelectedOwner(row);
    setOwnerDetail(null);
    setDetailError('');
    setDetailLoading(true);
    try {
      setOwnerDetail(await getAdminOwnerDetails(row.id) as JsonRecord);
    } catch (reason) {
      setDetailError(reason instanceof Error ? reason.message : 'Failed to load owner details.');
    } finally {
      setDetailLoading(false);
    }
  };

  const openTenant = async (row: TenantAccountRow) => {
    setSelectedTenant(row);
    setTenantDetail(null);
    setDetailError('');
    setDetailLoading(true);
    try {
      setTenantDetail(await getAdminTenantDetails(row.id) as JsonRecord);
    } catch (reason) {
      setDetailError(reason instanceof Error ? reason.message : 'Failed to load tenant details.');
    } finally {
      setDetailLoading(false);
    }
  };

  const openProperty = async (propertyId: string) => {
    setPropertyDetail(null);
    setPropertyMedia([]);
    setPropertyMediaError('');
    setPropertyError('');
    setPropertyLoading(true);
    try {
      const { data, error } = await supabase.rpc('admin_get_property_details', { p_property_id: propertyId });
      if (error) throw error;
      const detail = data as JsonRecord;
      setPropertyDetail(detail);
      const photos = arr(detail.photos);
      const ids = photos
        .filter((photo) => photo.uploadStatus === 'VERIFIED')
        .map((photo) => String(photo.id))
        .filter((id) => /^[0-9a-f-]{36}$/i.test(id));
      if (ids.length) {
        const resolved = await getPrivatePhotoUrls(ids);
        const media = ids.flatMap((photoId) => {
          const result = resolved[photoId];
          return result?.url ? [{ photoId, url: result.url }] : [];
        });
        setPropertyMedia(media);
        const failures = ids
          .map((photoId) => resolved[photoId]?.error)
          .filter((message): message is string => Boolean(message));
        if (failures.length) setPropertyMediaError(failures.join(' | '));
      }
    } catch (reason) {
      setPropertyError(reason instanceof Error ? reason.message : 'Failed to load property details.');
    } finally {
      setPropertyLoading(false);
    }
  };

  const ownerColumns: TableColumn<OwnerAccountRow>[] = [
    { key: 'id', label: 'Owner ID', csvValue: (r) => r.id, render: (r) => <span className="font-mono text-[11px]">{r.id}</span> },
    { key: 'name', label: 'Profile / Name', csvValue: (r) => r.fullName, render: (r) => (
      <div className="flex items-center gap-2"><div className="h-8 w-8 shrink-0 overflow-hidden rounded-full bg-emerald-100 text-xs font-bold text-emerald-800">{r.avatarUrl ? <img src={r.avatarUrl} alt="" className="h-full w-full object-cover" /> : r.fullName.slice(0, 1)}</div><div><div className="font-semibold">{r.fullName}</div><div className="text-[11px] text-slate-500">{r.gender || 'Gender Not Provided'}</div></div></div>
    ) },
    { key: 'contact', label: 'Mobile / Email', csvValue: (r) => `${r.mobileNumber || ''} | ${r.email || ''}`, render: (r) => <div><div>{r.mobileNumber || 'Not Provided'}</div><div className="text-[11px] text-slate-500">{r.email || 'Email Not Provided'}</div></div> },
    { key: 'city', label: 'City', csvValue: (r) => r.city || '', render: (r) => <span>{r.city || 'Not Provided'}</span> },
    { key: 'properties', label: 'Properties', csvValue: (r) => `${r.totalProperties} total / ${r.approvedProperties} approved / ${r.publishedProperties} published`, render: (r) => <div><div>{r.totalProperties} total · {r.approvedProperties} approved</div><div className="text-[11px] text-slate-500">{r.publishedProperties} published</div></div> },
    { key: 'tenants', label: 'Active / Stays', csvValue: (r) => `${r.activeTenants} tenants / ${r.occupiedStays} stays`, render: (r) => <div>{r.activeTenants} tenants<div className="text-[11px] text-slate-500">{r.occupiedStays} occupied stays</div></div> },
    { key: 'status', label: 'Registration / Account', csvValue: (r) => `${r.registrationStatus} / ${r.accountStatus}`, render: (r) => <div className="space-y-1"><StatusText status={r.registrationStatus} /><StatusText status={r.accountStatus} /></div> },
    { key: 'registered', label: 'Registered', csvValue: (r) => r.createdAt, render: (r) => <span className="text-[11px] text-slate-500">{formatDate(r.createdAt)}</span> },
    { key: 'actions', label: 'Actions', align: 'right', render: (r) => <button type="button" onClick={() => void openOwner(r)} className="rounded-lg border border-emerald-700 px-3 py-1.5 text-xs font-semibold text-emerald-700 dark:text-emerald-300">View</button> },
  ];

  const tenantColumns: TableColumn<TenantAccountRow>[] = [
    { key: 'id', label: 'Tenant ID', csvValue: (r) => r.id, render: (r) => <span className="font-mono text-[11px]">{r.id}</span> },
    { key: 'name', label: 'Profile / Name', csvValue: (r) => r.fullName, render: (r) => <div><div className="font-semibold">{r.fullName}</div><div className="text-[11px] text-slate-500">{r.gender || 'Gender Not Provided'}</div></div> },
    { key: 'contact', label: 'Mobile / Email', csvValue: (r) => `${r.mobileNumber || ''} | ${r.email || ''}`, render: (r) => <div><div>{r.mobileNumber || 'Not Provided'}</div><div className="text-[11px] text-slate-500">{r.email || 'Email Not Provided'}</div></div> },
    { key: 'city', label: 'City', csvValue: (r) => r.city || '', render: (r) => <span>{r.city || 'Not Provided'}</span> },
    { key: 'accommodation', label: 'Current PG / Inventory', csvValue: (r) => r.activeStayConflict || r.activeAssignmentConflict ? 'Accommodation conflict' : r.propertyName ? `${r.propertyName} (${r.propertyCode || ''}) / ${r.floorName || ''} / ${r.roomNumber || ''} / ${r.bedLabel || ''}` : 'Not Currently Staying', render: (r) => r.activeStayConflict || r.activeAssignmentConflict ? <div className="text-amber-700 dark:text-amber-300"><div className="font-semibold">Accommodation conflict</div><div className="text-[11px]">Multiple active records; room not confirmed</div></div> : r.propertyName ? <div><div className="font-medium">{r.propertyName}</div><div className="text-[11px] text-slate-500">{r.propertyCode} · {r.floorName} · Room {r.roomNumber} · Bed {r.bedLabel}</div></div> : <span className="text-slate-500">Not Currently Staying</span> },
    { key: 'sharing', label: 'Sharing / Stay', csvValue: (r) => `${r.sharingType || ''} / ${r.stayType || ''}`, render: (r) => <div>{r.sharingType || 'Not Provided'}<div className="text-[11px] text-slate-500">{r.stayType || 'Not Provided'} · {r.stayStatus || 'Not Currently Staying'}</div></div> },
    { key: 'joining', label: 'Joining', csvValue: (r) => r.joiningDate || '', render: (r) => <span>{r.joiningDate || 'Not Provided'}</span> },
    { key: 'status', label: 'Registration / Account', csvValue: (r) => `${r.registrationStatus} / ${r.accountStatus}`, render: (r) => <div className="space-y-1"><StatusText status={r.registrationStatus} /><StatusText status={r.accountStatus} /></div> },
    { key: 'registered', label: 'Registered', csvValue: (r) => r.createdAt, render: (r) => <span className="text-[11px] text-slate-500">{formatDate(r.createdAt)}</span> },
    { key: 'actions', label: 'Actions', align: 'right', render: (r) => <button type="button" onClick={() => void openTenant(r)} className="rounded-lg border border-emerald-700 px-3 py-1.5 text-xs font-semibold text-emerald-700 dark:text-emerald-300">View</button> },
  ];

  const exportRows = async () => {
    const role = tab === 'owners' ? 'OWNER' : 'TENANT';
    let offset = 0;
    const all: Array<OwnerAccountRow | TenantAccountRow> = [];
    while (true) {
      const result = await listAdminAccounts<OwnerAccountRow | TenantAccountRow>(role, {
        limit: 100,
        offset,
        search,
        accountStatus: tab === 'owners' ? ownerFilters.accountStatus : tenantFilters.accountStatus,
        registrationStatus: tab === 'owners' ? ownerFilters.registrationStatus : tenantFilters.registrationStatus,
        city: tab === 'owners' ? ownerFilters.city : tenantFilters.city,
        stayStatus: tab === 'tenants' ? tenantFilters.stayStatus : undefined,
        stayType: tab === 'tenants' ? tenantFilters.stayType : undefined,
        source: tab === 'tenants' ? tenantFilters.source : undefined,
      });
      all.push(...result.items);
      offset += 100;
      if (all.length >= result.totalCount || result.items.length === 0) break;
    }
    const cols = tab === 'owners' ? ownerColumns : tenantColumns;
    const headers = cols.filter((c) => c.key !== 'actions').map((c) => `"${c.label.replace(/"/g, '""')}"`);
    const rows = all.map((row) => cols.filter((c) => c.key !== 'actions').map((col) => {
      const value = col.csvValue ? col.csvValue(row as never) : '';
      return `"${String(value ?? '').replace(/"/g, '""')}"`;
    }).join(','));
    const blob = new Blob([[headers.join(','), ...rows].join('\n')], { type: 'text/csv;charset=utf-8;' });
    const url = URL.createObjectURL(blob);
    const anchor = document.createElement('a');
    anchor.href = url;
    anchor.download = tab === 'owners' ? 'pg-owners.csv' : 'tenants.csv';
    anchor.click();
    URL.revokeObjectURL(url);
  };

  const summary = tab === 'owners' ? ownerSummary : tenantSummary;
  const total = tab === 'owners' ? ownerTotal : tenantTotal;

  const ownerProfile = ownerDetail?.profile as JsonRecord | undefined;
  const tenantProfile = tenantDetail?.profile as JsonRecord | undefined;

  return (
    <div className="space-y-5">
      <div className="flex flex-wrap items-start justify-between gap-3">
        <div>
          <h1 className="text-xl font-bold">User &amp; Role Administration</h1>
          <p className="mt-0.5 text-xs text-slate-500 dark:text-slate-400">Manage authorized PG owner and tenant accounts.</p>
        </div>
        <button type="button" onClick={() => navigate('/admin/invitations')} className="inline-flex min-h-10 items-center gap-2 rounded-xl bg-[#047857] px-3 text-xs font-semibold text-white">
          <UserPlus className="h-4 w-4" /> Invite Admin
        </button>
      </div>

      <div className="flex w-fit flex-wrap items-center gap-1 rounded-xl border border-slate-200 bg-white p-1 dark:border-slate-700 dark:bg-[#111827]">
        {([
          ['owners', `PG Owners (${ownerSummary?.total ?? 0})`],
          ['tenants', `Tenants (${tenantSummary?.total ?? 0})`],
          ['roles', 'Admin Sub-Roles'],
        ] as Array<[Tab, string]>).map(([id, label]) => (
          <button key={id} type="button" onClick={() => switchTab(id)} className={`whitespace-nowrap rounded-lg px-3 py-1.5 text-xs font-semibold ${tab === id ? 'bg-[#047857] text-white' : 'text-slate-500'}`}>{label}</button>
        ))}
      </div>

      {error && (
        <div className="flex items-center justify-between rounded-xl border border-red-200 bg-red-50 p-3 text-xs text-red-700 dark:border-red-900 dark:bg-red-950/30 dark:text-red-300">
          <span>{error}</span>
          <button type="button" onClick={() => void load()} className="inline-flex items-center gap-2 font-semibold"><RefreshCw className="h-3.5 w-3.5" /> Retry</button>
        </div>
      )}

      {tab === 'owners' && (
        <div className="space-y-4">
          <div className="grid grid-cols-2 gap-3 sm:grid-cols-3 lg:grid-cols-6">
            <KpiCard label="Total PG Owners" value={summary?.total ?? 0} />
            <KpiCard label="Active Owners" value={summary?.active ?? 0} tone="success" />
            <KpiCard label="Suspended Owners" value={summary?.suspended ?? 0} tone="error" />
            <KpiCard label="Deactivated Owners" value={summary?.deactivated ?? 0} />
            <KpiCard label="Completed Registration" value={summary?.completed ?? 0} tone="success" />
            <KpiCard label="New Recent" value={summary?.newRecent ?? 0} tone="info" />
          </div>
          <AdminDataTable
            data={ownerRows}
            columns={ownerColumns}
            rowKey={(row) => row.id}
            searchPlaceholder="Search owner ID, name, mobile, email or property"
            filters={[
              { key: 'accountStatus', label: 'Account Status', options: [{ label: 'Active', value: 'ACTIVE' }, { label: 'Suspended', value: 'SUSPENDED' }, { label: 'Deactivated', value: 'DEACTIVATED' }] },
              { key: 'registrationStatus', label: 'Registration Status', options: [{ label: 'Completed', value: 'COMPLETED' }, { label: 'Incomplete', value: 'INCOMPLETE' }] },
              { key: 'city', label: 'City', options: cities.map((city) => ({ label: city, value: city })) },
            ]}
            filterValues={ownerFilters}
            onFilterChange={(key, value) => { setPage(1); setOwnerFilters((prev) => ({ ...prev, [key]: value })); }}
            onClearFilters={() => setOwnerFilters({ accountStatus: 'ALL', registrationStatus: 'ALL', city: 'ALL' })}
            remote={{
              totalCount: total, page, pageSize, search, sortKey, sortDir, loading,
              onSearchChange: setSearch, onSortChange: (key, direction) => { setSortKey(key); setSortDir(direction); },
              onPageChange: setPage, onPageSizeChange: (size) => { setPage(1); setPageSize(size as 10 | 25 | 50 | 100); },
              onRefresh: () => void load(), onExport: () => void exportRows(),
            }}
            emptyTitle="No PG owners found"
            emptySubtitle="No registered OWNER accounts match the current filters."
          />
        </div>
      )}

      {tab === 'tenants' && (
        <div className="space-y-4">
          <div className="grid grid-cols-2 gap-3 sm:grid-cols-3 lg:grid-cols-6">
            <KpiCard label="Total Registered Tenants" value={summary?.total ?? 0} />
            <KpiCard label="Active Accounts" value={summary?.active ?? 0} tone="success" />
            <KpiCard label="Suspended" value={summary?.suspended ?? 0} tone="error" />
            <KpiCard label="Currently Staying" value={summary?.currentlyStaying ?? 0} tone="primary" />
            <KpiCard label="Not Currently Staying" value={summary?.notCurrentlyStaying ?? 0} />
            <KpiCard label="New Recent" value={summary?.newRecent ?? 0} tone="info" />
          </div>
          <AdminDataTable
            data={tenantRows}
            columns={tenantColumns}
            rowKey={(row) => row.id}
            searchPlaceholder="Search tenant ID, name, mobile, email, PG or room"
            filters={[
              { key: 'accountStatus', label: 'Account Status', options: [{ label: 'Active', value: 'ACTIVE' }, { label: 'Suspended', value: 'SUSPENDED' }, { label: 'Deactivated', value: 'DEACTIVATED' }] },
              { key: 'registrationStatus', label: 'Registration Status', options: [{ label: 'Completed', value: 'COMPLETED' }, { label: 'Incomplete', value: 'INCOMPLETE' }] },
              { key: 'stayStatus', label: 'Accommodation', options: [{ label: 'Currently Staying', value: 'ACTIVE' }, { label: 'Not Currently Staying', value: 'NOT_CURRENTLY_STAYING' }] },
              { key: 'city', label: 'City', options: cities.map((city) => ({ label: city, value: city })) },
              { key: 'stayType', label: 'Stay Type', options: [{ label: 'Monthly', value: 'MONTHLY' }, { label: 'Daily', value: 'DAILY' }] },
              { key: 'source', label: 'Onboarding Source', options: [{ label: 'Manual', value: 'MANUAL' }, { label: 'QR', value: 'QR' }] },
            ]}
            filterValues={tenantFilters}
            onFilterChange={(key, value) => { setPage(1); setTenantFilters((prev) => ({ ...prev, [key]: value })); }}
            onClearFilters={() => setTenantFilters({ accountStatus: 'ALL', registrationStatus: 'ALL', stayStatus: 'ALL', city: 'ALL', stayType: 'ALL', source: 'ALL' })}
            remote={{
              totalCount: total, page, pageSize, search, sortKey, sortDir, loading,
              onSearchChange: setSearch, onSortChange: (key, direction) => { setSortKey(key); setSortDir(direction); },
              onPageChange: setPage, onPageSizeChange: (size) => { setPage(1); setPageSize(size as 10 | 25 | 50 | 100); },
              onRefresh: () => void load(), onExport: () => void exportRows(),
            }}
            emptyTitle="No tenants found"
            emptySubtitle="No registered TENANT accounts match the current filters."
          />
        </div>
      )}

      {tab === 'roles' && (
        <div className="rounded-xl border border-slate-200 bg-white p-4 text-xs text-slate-500 dark:border-slate-700 dark:bg-[#111827]">
          <div className="flex items-center gap-2"><ShieldCheck className="h-4 w-4 text-emerald-700" /><strong>Admin sub-role configuration is not available in the current system.</strong></div>
          <p className="mt-2">No admin governance sub-role records or permissions are implemented. Invite Admin remains unchanged.</p>
        </div>
      )}

      <DetailModal
        open={Boolean(selectedOwner)}
        title="Owner Details"
        subtitle={selectedOwner ? `${selectedOwner.fullName} · ${selectedOwner.id}` : undefined}
        onClose={() => { setSelectedOwner(null); setOwnerDetail(null); setPropertyDetail(null); setPropertyMedia([]); setPropertyMediaError(''); setPreviewPhoto(null); }}
        loading={detailLoading}
        error={detailError}
        onRetry={() => selectedOwner && void openOwner(selectedOwner)}
      >
        {ownerDetail && ownerProfile && (
          <div className="space-y-4 text-xs">
            <FieldGrid fields={[
              ['Full Name', notProvided(ownerProfile.fullName)],
              ['User UUID', notProvided(ownerProfile.id)],
              ['Role', 'OWNER'],
              ['Account Status', notProvided(ownerProfile.accountStatus)],
              ['Registration Status', notProvided(ownerProfile.registrationStatus)],
              ['Registered Date', formatDate(ownerProfile.createdAt)],
              ['Last Updated', formatDate(ownerProfile.updatedAt)],
            ]} />
            <section><h3 className="mb-2 font-semibold">Personal and Contact</h3><FieldGrid fields={[
              ['Mobile Number', notProvided(ownerProfile.mobileNumber)],
              ['Mobile Verified', ownerProfile.mobileVerifiedAt ? formatDate(ownerProfile.mobileVerifiedAt) : 'Not Verified'],
              ['Email Address', notProvided(ownerProfile.email)],
              ['Email Verified', ownerProfile.emailVerified ? 'Verified' : 'Not Verified'],
              ['Gender', notProvided(ownerProfile.gender)],
              ['City', notProvided(ownerProfile.city)],
              ['Preferred Language', languageLabel(ownerProfile.preferredLanguage)],
            ]} /></section>
            <section><h3 className="mb-2 font-semibold">Owned Properties</h3>
              {arr(ownerDetail.properties).length === 0 ? <p className="text-slate-500">No properties found.</p> : (
                <div className="grid gap-2">{arr(ownerDetail.properties).map((property) => (
                  <div key={String(property.id)} className="rounded-xl border border-slate-200 p-3 dark:border-slate-700">
                    <div className="flex flex-wrap items-center justify-between gap-2"><div><div className="font-semibold">{notProvided(property.propertyName)}</div><div className="text-slate-500">{notProvided(property.propertyCode)} · {notProvided(property.propertyCategory)}</div></div><StatusText status={String(property.approvalStatus)} /></div>
                  {property.inventory ? <div className="mt-2 grid grid-cols-2 gap-1 text-[11px] text-slate-500 sm:grid-cols-3">
                    {Object.entries(property.inventory as JsonRecord).map(([label, value]) => <span key={label}>{label.replace(/([A-Z])/g, ' $1').trim()}: {notProvided(value)}</span>)}
                  </div> : null}
                  <div className="mt-2 text-[11px] text-slate-500">{arr(property.photos).length} authorized property photograph record(s)</div>
                    <div className="mt-2"><button type="button" onClick={() => void openProperty(String(property.id))} className="rounded-lg border border-emerald-700 px-3 py-1.5 font-semibold text-emerald-700 dark:text-emerald-300">View Property Details</button></div>
                  </div>
                ))}</div>
              )}
            </section>
            <section><h3 className="mb-2 font-semibold">Owner Documents</h3><p className="text-slate-500">No owner documents are available in the current system.</p></section>
            <section><h3 className="mb-2 font-semibold">Account and Consent</h3><FieldGrid fields={[
              ['Account Status', notProvided(ownerProfile.accountStatus)],
              ['Registration Status', notProvided(ownerProfile.registrationStatus)],
              ['Mobile Verification', ownerProfile.mobileVerifiedAt ? 'Verified' : 'Not Verified'],
              ['Email Verification', ownerProfile.emailVerified ? 'Verified' : 'Not Verified'],
              ['Terms / Privacy / Consent', arr(ownerDetail.consents).length ? arr(ownerDetail.consents).map((c) => `${notProvided(c.termsVersion)} / ${notProvided(c.privacyVersion)} / ${formatDate(c.acceptedAt)}`).join('; ') : 'Not Provided'],
            ]} /></section>
            <section><h3 className="mb-2 font-semibold">Referral Details</h3>
              {ownerDetail.referral ? <FieldGrid fields={[['Referral Code', notProvided((ownerDetail.referral as JsonRecord).code)], ['Status', (ownerDetail.referral as JsonRecord).isActive ? 'Active' : 'Inactive'], ['Attribution Count', notProvided((ownerDetail.referral as JsonRecord).attributions)], ['Referred By', notProvided((ownerDetail.referral as JsonRecord).referredBy)]]} /> : <p className="text-slate-500">Not Provided</p>}
            </section>
            {propertyLoading || propertyError || propertyDetail ? (
              <section className="rounded-xl border border-emerald-700/30 p-3"><h3 className="mb-2 flex items-center gap-2 font-semibold"><Building2 className="h-4 w-4" /> Property Detailed Information</h3>
                {propertyLoading ? <p>Loading property...</p> : propertyError ? <p className="text-red-600">{propertyError}</p> : propertyDetail && (
                  <div className="space-y-3"><FieldGrid fields={Object.entries(propertyDetail).filter(([key]) => ['propertyName','propertyCode','propertyCategory','accommodationType','contactPersonName','primaryMobile','alternateMobile','whatsappContact','approvalStatus','listingStatus','publicationStatus','description','approvedAt','createdAt'].includes(key)).map(([key, value]) => [key, notProvided(value)])} />
                    {propertyMediaError && <p className="rounded-lg border border-amber-300 bg-amber-50 p-2 text-amber-800 dark:border-amber-800 dark:bg-amber-950/30 dark:text-amber-300">{propertyMediaError}</p>}
                    {propertyMedia.length > 0 && <div className="grid grid-cols-2 gap-2 sm:grid-cols-4">{propertyMedia.map((photo) => (
                      <button key={photo.photoId} type="button" aria-label="Enlarge property photograph" onClick={() => setPreviewPhoto(photo.url)} className="block overflow-hidden rounded-lg border border-slate-200 dark:border-slate-700">
                        <img src={photo.url} alt="Property photograph" referrerPolicy="no-referrer" className="h-28 w-full cursor-zoom-in object-cover" />
                      </button>
                    ))}</div>}
                  </div>
                )}
              </section>
            ) : null}
          </div>
        )}
      </DetailModal>

      <DetailModal
        open={Boolean(selectedTenant)}
        title="Tenant Details"
        subtitle={selectedTenant ? `${selectedTenant.fullName} · ${selectedTenant.id}` : undefined}
        onClose={() => { setSelectedTenant(null); setTenantDetail(null); }}
        loading={detailLoading}
        error={detailError}
        onRetry={() => selectedTenant && void openTenant(selectedTenant)}
      >
        {tenantDetail && tenantProfile && (
          <div className="space-y-4 text-xs">
            <FieldGrid fields={[
              ['Full Name', notProvided(tenantProfile.fullName)], ['Tenant UUID', notProvided(tenantProfile.id)],
              ['Role', 'TENANT'], ['Account Status', notProvided(tenantProfile.accountStatus)],
              ['Registration Status', notProvided(tenantProfile.registrationStatus)],
              ['Registered Date', formatDate(tenantProfile.createdAt)], ['Last Updated', formatDate(tenantProfile.updatedAt)],
            ]} />
            <section><h3 className="mb-2 font-semibold">Personal and Contact</h3><FieldGrid fields={[
              ['Registered Mobile', notProvided(tenantProfile.mobileNumber)],
              ['Mobile Verification', tenantProfile.mobileVerifiedAt ? 'Verified' : 'Not Verified'],
              ['Registered Email', notProvided(tenantProfile.email)],
              ['Email Verification', tenantProfile.emailVerified ? 'Verified' : 'Not Verified'],
              ['Gender', notProvided(tenantProfile.gender)], ['City', notProvided(tenantProfile.city)],
              ['Preferred Language', languageLabel(tenantProfile.preferredLanguage)],
            ]} /></section>
            <section><h3 className="mb-2 font-semibold">Current Accommodation</h3>
              {(() => {
                const activeStays = arr(tenantDetail.stays).filter((stay) => stay.status === 'ACTIVE');
                if (activeStays.length === 0) return <p className="text-slate-500">Not Currently Staying</p>;
                if (activeStays.length > 1) return <p className="rounded-lg border border-amber-300 bg-amber-50 p-3 text-amber-800 dark:border-amber-800 dark:bg-amber-950/30 dark:text-amber-300">Accommodation conflict: multiple ACTIVE stays exist. Confirmed room and bed are not shown.</p>;
                const stay = activeStays[0];
                if (stay.activeAssignmentConflict) return <p className="rounded-lg border border-amber-300 bg-amber-50 p-3 text-amber-800 dark:border-amber-800 dark:bg-amber-950/30 dark:text-amber-300">Accommodation conflict: multiple active bed assignments exist. Confirmed room and bed are not shown.</p>;
                const accommodation = stay.accommodation as JsonRecord | undefined;
                if (!accommodation) return <p className="text-slate-500">Active stay found, but no active bed assignment is available.</p>;
                return <FieldGrid fields={[
                  ['Property', notProvided(stay.propertyName)],
                  ['Property Code', notProvided(stay.propertyCode)],
                  ['Property Address', notProvided(stay.propertyAddress)],
                  ['Owner', notProvided(stay.propertyOwnerName)],
                  ['Floor', notProvided(accommodation.floorName)],
                  ['Floor Number', notProvided(accommodation.floorNumber)],
                  ['Room', notProvided(accommodation.roomNumber)],
                  ['Room Name', notProvided(accommodation.roomName)],
                  ['AC', accommodation.ac ? 'Yes' : 'No'],
                  ['Sharing Type', notProvided(accommodation.sharingType)],
                  ['Bed', notProvided(accommodation.bedLabel)],
                  ['Stay Type', notProvided(stay.stayType)],
                  ['Joining Date', notProvided(stay.joiningDate)],
                  ['Planned Checkout', notProvided(stay.plannedCheckout)],
                ]} />;
              })()}
            </section>
            <section><h3 className="mb-2 font-semibold">Stay and Rent Information</h3>
              {arr(tenantDetail.stays).length === 0 ? <p className="text-slate-500">No stay records found.</p> : (
                <div className="grid gap-2">{arr(tenantDetail.stays).map((stay) => <div key={String(stay.id)} className="rounded-xl border border-slate-200 p-3 dark:border-slate-700"><FieldGrid fields={[
                  ['Stay ID', notProvided(stay.id)], ['Property', notProvided(stay.propertyName)],
                  ['Stay Type', notProvided(stay.stayType)], ['Joining Date', notProvided(stay.joiningDate)],
                  ['Planned Checkout', notProvided(stay.plannedCheckout)], ['Actual Checkout', notProvided(stay.actualCheckoutDate)],
                  ['Base Rent', typeof stay.baseRent === 'number' ? `₹${Number(stay.baseRent).toLocaleString('en-IN')}` : 'Not Provided'],
                  ['Agreed Rent', typeof stay.agreedRent === 'number' ? `₹${Number(stay.agreedRent).toLocaleString('en-IN')}` : 'Not Provided'],
                  ['Security Deposit', typeof stay.securityDeposit === 'number' ? `₹${Number(stay.securityDeposit).toLocaleString('en-IN')}` : 'Not Provided'],
                  ['Pricing Source', notProvided(stay.pricingSource)], ['Status', notProvided(stay.status)],
                ]} /></div>)}</div>
              )}
            </section>
            <section><h3 className="mb-2 font-semibold">Tenant Onboarding</h3>
              {arr(tenantDetail.onboardings).length === 0 ? <p className="text-slate-500">No onboarding records found.</p> : arr(tenantDetail.onboardings).map((onboarding) => (
                <div key={String(onboarding.id)} className="mb-2 rounded-xl border border-slate-200 p-3 dark:border-slate-700"><FieldGrid fields={[
                  ['Onboarding ID', notProvided(onboarding.id)], ['Source', notProvided(onboarding.source)],
                  ['Status', notProvided(onboarding.status)], ['Submitted Name', notProvided(onboarding.fullName)],
                  ['Email', notProvided(onboarding.email)], ['Mobile', notProvided(onboarding.mobile)],
                  ['Alternate Mobile', notProvided(onboarding.alternateMobile)], ['Joining Date', notProvided(onboarding.joiningDate)],
                  ['Stay Type', notProvided(onboarding.stayType)], ['Consent Date', formatDate(onboarding.consentAt)],
                  ['Consent Version', notProvided(onboarding.consentVersion)], ['Submitted', formatDate(onboarding.submittedAt)],
                ]} /></div>
              ))}
            </section>
            <section><h3 className="mb-2 font-semibold">Documents and Photographs</h3>
              {arr(tenantDetail.media).length === 0 ? <p className="text-slate-500">No verified tenant media found.</p> : arr(tenantDetail.media).map((media) => (
                <div key={String(media.id)} className="mb-2 flex flex-wrap items-center justify-between gap-2 rounded-xl border border-slate-200 p-3 dark:border-slate-700">
                  <div><div className="font-semibold">{String(media.documentType || (media.category === 'PHOTO' ? 'Tenant Photograph' : 'Other Document'))}</div><div className="text-slate-500">{notProvided(media.fileName)} · {notProvided(media.mime)} · {notProvided(media.status)}</div></div>
                  <button type="button" onClick={async () => { try { const url = await readTenantMedia(String(media.id)); window.open(url, '_blank', 'noopener,noreferrer'); } catch (reason) { setDetailError(reason instanceof Error ? reason.message : 'Secure media access failed.'); } }} className="inline-flex items-center gap-1 rounded-lg border border-emerald-700 px-3 py-1.5 font-semibold text-emerald-700">{media.category === 'PHOTO' ? <ImageIcon className="h-3.5 w-3.5" /> : <FileText className="h-3.5 w-3.5" />} View</button>
                </div>
              ))}
            </section>
            <section><h3 className="mb-2 font-semibold">Stay History and Bed Transfers</h3>
              {arr(tenantDetail.bedAssignments).length === 0 ? <p className="text-slate-500">No bed assignment history found.</p> : arr(tenantDetail.bedAssignments).map((assignment) => (
                <div key={String(assignment.id)} className="mb-2 rounded-xl border border-slate-200 p-3 dark:border-slate-700"><FieldGrid fields={[
                  ['Property', notProvided(assignment.propertyName)], ['Floor', notProvided(assignment.floorName)],
                  ['Room', notProvided(assignment.roomNumber)], ['Bed', notProvided(assignment.bedLabel)],
                  ['Sharing', notProvided(assignment.sharingType)], ['Started', formatDate(assignment.startedAt)],
                  ['Ended', formatDate(assignment.endedAt)], ['Status', notProvided(assignment.status)],
                ]} /></div>
              ))}
            </section>
            <section><h3 className="mb-2 font-semibold">Checkout Information</h3>
              {arr(tenantDetail.checkoutRequests).length === 0 ? <p className="text-slate-500">No checkout requests found.</p> : arr(tenantDetail.checkoutRequests).map((checkout) => <div key={String(checkout.id)} className="mb-2 rounded-xl border border-slate-200 p-3 dark:border-slate-700"><FieldGrid fields={[
                ['Requested Date', notProvided(checkout.requestedCheckoutDate)], ['Actual Date', notProvided(checkout.actualCheckoutDate)],
                ['Status', notProvided(checkout.status)], ['Submitted', formatDate(checkout.submittedAt)],
                ['Reason', notProvided(checkout.checkoutReason)], ['Resolution', notProvided(checkout.adminResolutionReason)],
              ]} /></div>)}
            </section>
            <section><h3 className="mb-2 font-semibold">Account and Consent</h3><FieldGrid fields={[
              ['Account Status', notProvided(tenantProfile.accountStatus)], ['Registration Status', notProvided(tenantProfile.registrationStatus)],
              ['Mobile Verification', tenantProfile.mobileVerifiedAt ? 'Verified' : 'Not Verified'],
              ['Email Verification', tenantProfile.emailVerified ? 'Verified' : 'Not Verified'],
              ['Consent Records', arr(tenantDetail.consents).length ? arr(tenantDetail.consents).map((c) => `${notProvided(c.termsVersion)} / ${notProvided(c.privacyVersion)} / ${formatDate(c.acceptedAt)}`).join('; ') : 'Not Provided'],
            ]} /></section>
            <section><h3 className="mb-2 font-semibold">Referral Details</h3>{tenantDetail.referral ? <FieldGrid fields={[['Referral Code', notProvided((tenantDetail.referral as JsonRecord).code)], ['Status', (tenantDetail.referral as JsonRecord).isActive ? 'Active' : 'Inactive'], ['Attributions', notProvided((tenantDetail.referral as JsonRecord).attributions)], ['Referred By', notProvided((tenantDetail.referral as JsonRecord).referredBy)]]} /> : <p className="text-slate-500">Not Provided</p>}</section>
          </div>
        )}
      </DetailModal>
      {previewPhoto && (
        <div
          className="fixed inset-0 z-[60] flex items-center justify-center bg-black/80 p-4"
          role="dialog"
          aria-modal="true"
          aria-label="Property photograph preview"
          onClick={() => setPreviewPhoto(null)}
        >
          <button
            type="button"
            aria-label="Close property photograph preview"
            onClick={() => setPreviewPhoto(null)}
            className="absolute right-4 top-4 flex h-10 w-10 items-center justify-center rounded-full bg-white text-slate-900 shadow-lg"
          >
            <X className="h-5 w-5" />
          </button>
          <img
            src={previewPhoto}
            alt="Enlarged property photograph"
            referrerPolicy="no-referrer"
            onClick={(event) => event.stopPropagation()}
            className="max-h-[90dvh] max-w-[94vw] object-contain"
          />
        </div>
      )}
    </div>
  );
};
