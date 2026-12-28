import React, { useEffect, useMemo, useState } from 'react';
import { useNavigate, useSearchParams } from 'react-router-dom';
import {
  BedDouble, Building2, ChevronDown, ClipboardCheck, FileCheck2, MapPin,
  ReceiptIndianRupee, RefreshCw, Search, Users, Wrench,
} from 'lucide-react';
import type { PropertyRecord } from '../../features/properties/propertyApi';
import { onboardingRead, type OnboardingRow, type Page as OnboardingPage } from '../../features/onboarding/onboardingApi';
import { rentCardsV2, rentSummaryV2, type RentCardV2, type RentSummaryV2 } from '../../features/rent/rentApi';
import { tenantDashboardApi, type Complaint } from '../../features/tenant-dashboard/tenantDashboardApi';
import { listOwnerCheckoutRequests, type CheckoutRequestRow } from '../../features/checkout/checkoutApi';
import { Skeleton } from '../../components/ui/AnimationAndSkeleton';

type Section = 'overview' | 'joining' | 'rent' | 'deposits' | 'maintenance' | 'complaints' | 'checkouts' | 'documents' | 'approval' | 'location';

const INR = (value: number) =>
  new Intl.NumberFormat('en-IN', { style: 'currency', currency: 'INR', maximumFractionDigits: 0 }).format(Number.isFinite(value) ? value : 0);

const IST_DATE = (value?: string | null) => value
  ? new Intl.DateTimeFormat('en-IN', { timeZone: 'Asia/Kolkata', day: '2-digit', month: 'short', year: 'numeric' }).format(new Date(/^\d{4}-\d{2}-\d{2}$/.test(value) ? `${value}T12:00:00+05:30` : value))
  : '—';

const istToday = () => {
  const parts = new Intl.DateTimeFormat('en-CA', { timeZone: 'Asia/Kolkata', year: 'numeric', month: '2-digit', day: '2-digit' }).formatToParts(new Date());
  const get = (type: string) => parts.find((part) => part.type === type)?.value || '';
  return `${get('year')}-${get('month')}-${get('day')}`;
};

const currentMonthRange = () => {
  const today = istToday();
  const [year, month] = today.slice(0, 7).split('-').map(Number);
  const start = `${today.slice(0, 7)}-01`;
  const end = new Date(Date.UTC(year, month, 1)).toISOString().slice(0, 10);
  return { start, end };
};

const statusTone = (status: string) => {
  const value = status.toUpperCase();
  if (/(RESOLVED|APPROVED|PAID|ACTIVE|COMPLETED|VERIFIED|ISSUED)/.test(value)) return 'bg-emerald-50 text-emerald-700 dark:bg-emerald-950/40 dark:text-emerald-300';
  if (/(REJECT|CANCEL|DISPUT|OVERDUE|CRITICAL)/.test(value)) return 'bg-red-50 text-red-700 dark:bg-red-950/40 dark:text-red-300';
  if (/(PENDING|PARTIAL|DUE|REVIEW|AWAITING|ASSIGNED|IN_PROGRESS|OPEN)/.test(value)) return 'bg-orange-50 text-orange-700 dark:bg-orange-950/40 dark:text-orange-300';
  return 'bg-slate-100 text-slate-600 dark:bg-slate-800 dark:text-slate-300';
};

function TableCard({ title, columns, rows }: { title: string; columns: string[]; rows: React.ReactNode[][] }) {
  const [page, setPage] = useState(0);
  const size = 10;
  const pages = Math.max(1, Math.ceil(rows.length / size));
  useEffect(() => setPage(0), [rows]);
  return (
    <article className="overflow-hidden rounded-2xl border border-slate-200 bg-white dark:border-slate-700 dark:bg-[#111827]">
      <h3 className="border-b border-slate-100 px-4 py-3 text-sm font-bold dark:border-slate-800">{title}</h3>
      <div className="overflow-x-auto px-3 [scrollbar-width:thin]">
        <table className="w-full min-w-[720px] border-collapse text-left text-xs">
          <thead><tr className="border-b border-slate-200 text-slate-500 dark:border-slate-700">{columns.map((column) => <th key={column} className="whitespace-nowrap px-2 py-2 font-semibold">{column}</th>)}</tr></thead>
          <tbody>
            {rows.length ? rows.slice(page * size, page * size + size).map((row, rowIndex) => (
              <tr key={rowIndex} className="border-b border-slate-100 last:border-0 dark:border-slate-800">{row.map((cell, cellIndex) => <td key={cellIndex} className="whitespace-nowrap px-2 py-2.5">{cell}</td>)}</tr>
            )) : <tr><td colSpan={columns.length} className="py-10 text-center text-slate-500">No matching records.</td></tr>}
          </tbody>
        </table>
      </div>
      {rows.length > size && (
        <div className="flex items-center justify-end gap-2 px-3 py-3 text-xs">
          <span>Page {page + 1} of {pages}</span>
          <button type="button" disabled={page === 0} onClick={() => setPage((value) => value - 1)} className="min-h-9 rounded-lg border px-3 disabled:opacity-40">Previous</button>
          <button type="button" disabled={page + 1 >= pages} onClick={() => setPage((value) => value + 1)} className="min-h-9 rounded-lg border px-3 disabled:opacity-40">Next</button>
        </div>
      )}
    </article>
  );
}

export const OwnerTrackingPage: React.FC<{
  properties: PropertyRecord[];
  propertyId: string;
}> = ({ properties, propertyId }) => {
  const navigate = useNavigate();
  const [params, setParams] = useSearchParams();
  const initialSection = (params.get('tracking') as Section) || 'overview';
  const [section, setSection] = useState<Section>(
    ['overview','joining','rent','deposits','maintenance','complaints','checkouts','documents','approval','location'].includes(initialSection) ? initialSection : 'overview',
  );
  const [menuOpen, setMenuOpen] = useState(false);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState('');
  const [retry, setRetry] = useState(0);
  const [onboarding, setOnboarding] = useState<OnboardingRow[]>([]);
  const [onboardingCounts, setOnboardingCounts] = useState({ pending: 0, approved: 0, rejected: 0, total: 0 });
  const [rentCards, setRentCards] = useState<RentCardV2[]>([]);
  const [rentSummary, setRentSummary] = useState<RentSummaryV2 | null>(null);
  const [complaints, setComplaints] = useState<Complaint[]>([]);
  const [complaintCounts, setComplaintCounts] = useState<Record<string, number>>({});
  const [checkouts, setCheckouts] = useState<CheckoutRequestRow[]>([]);
  const [checkoutCounts, setCheckoutCounts] = useState<Record<string, number>>({});
  const [search, setSearch] = useState('');
  const [onboardingLoading, setOnboardingLoading] = useState(true);
  const [onboardingError, setOnboardingError] = useState('');
  const [onboardingRetry, setOnboardingRetry] = useState(0);
  const [awaitingConfirmationCount, setAwaitingConfirmationCount] = useState(0);
  const onboardingTicket = React.useRef(0);

  useEffect(() => {
    const next = params.get('tracking') as Section | null;
    if (next) setSection(next);
  }, [params]);

  const selectedProperty = propertyId === 'ALL' ? null : propertyId;
  const propertyScopeKey = propertyId === 'ALL'
    ? properties.map((property) => property.id).sort().join(',')
    : propertyId;

  useEffect(() => {
    const ticket = ++onboardingTicket.current;
    let active = true;
    setOnboardingLoading(true);
    setOnboardingError('');

    const filters: Record<string, string> = {};
    if (selectedProperty) filters.propertyId = selectedProperty;

    void (async () => {
      try {
        const [requests, awaitingConfirmation] = await Promise.all([
          onboardingRead<OnboardingPage<OnboardingRow>>('tenant_onboarding_list_v1', {
            p_mode: 'REQUESTS',
            p_filters: filters,
            p_offset: 0,
            p_limit: 50,
          }),
          onboardingRead<OnboardingPage<OnboardingRow>>('tenant_onboarding_list_v1', {
            p_mode: 'REQUESTS',
            p_filters: { ...filters, status: 'AWAITING_CONFIRMATION' },
            p_offset: 0,
            p_limit: 1,
          }),
        ]);
        if (!active || ticket !== onboardingTicket.current) return;
        setOnboarding(requests.items);
        const combinedPending = requests.counts?.pending ?? 0;
        setAwaitingConfirmationCount(awaitingConfirmation.total);
        setOnboardingCounts({
          pending: Math.max(0, combinedPending - awaitingConfirmation.total),
          approved: requests.counts?.approved ?? 0,
          rejected: requests.counts?.rejected ?? 0,
          total: requests.total,
        });
      } catch (reason) {
        if (!active || ticket !== onboardingTicket.current) return;
        setOnboarding([]);
        setOnboardingCounts({ pending: 0, approved: 0, rejected: 0, total: 0 });
        setAwaitingConfirmationCount(0);
        setOnboardingError(reason instanceof Error ? reason.message : 'Joining requests could not be loaded.');
      } finally {
        if (active && ticket === onboardingTicket.current) setOnboardingLoading(false);
      }
    })();
    return () => { active = false; };
  }, [propertyScopeKey, onboardingRetry]);

  useEffect(() => {
    let active = true;
    setLoading(true);
    setError('');
    void (async () => {
      try {
        const ids = propertyId === 'ALL'
          ? properties.map((property) => property.id)
          : properties.filter((property) => property.id === propertyId).map((property) => property.id);

        const rent = ids.length
          ? await Promise.all(ids.map(async (id) => {
              const range = currentMonthRange();
              const includeEnded = range.start.slice(0, 7) < istToday().slice(0, 7);
              const [summary, cards] = await Promise.all([
                rentSummaryV2(id, range.start, range.end, includeEnded).catch(() => null),
                (async () => {
                  const rows: RentCardV2[] = [];
                  let offset = 0;
                  while (true) {
                    const page = await rentCardsV2(id, range.start, range.end, '', 'ALL', { limit: 50, offset, includeEnded });
                    rows.push(...page.items);
                    offset += page.items.length;
                    if (!page.items.length || offset >= page.total) break;
                  }
                  return rows;
                })(),
              ]);
              return { summary, cards };
            }))
          : [];

        const rentCardsCombined = rent.flatMap((item) => item.cards);
        const rentCombined = rent.reduce<RentSummaryV2 | null>((acc, item) => {
          const row = item.summary;
          if (!row) return acc;
          if (!acc) return { ...row };
          acc.expected_rent += row.expected_rent;
          acc.allocated_rent += row.allocated_rent;
          acc.outstanding_rent += row.outstanding_rent;
          acc.total_outstanding += row.total_outstanding;
          acc.overdue_outstanding += row.overdue_outstanding;
          acc.cash_received += row.cash_received;
          acc.paid_tenant_count += row.paid_tenant_count;
          acc.partial_tenant_count += row.partial_tenant_count;
          acc.due_soon_tenant_count += row.due_soon_tenant_count;
          acc.overdue_tenant_count += row.overdue_tenant_count;
          return acc;
        }, null);

        const complaintPage = await tenantDashboardApi.complaints(true, selectedProperty, '', 0).catch(() => null);
        const checkoutPage = await listOwnerCheckoutRequests(
          selectedProperty ? { propertyId: selectedProperty } : {},
          0,
          50,
        ).catch(() => null);

        if (!active) return;
        setRentCards(rentCardsCombined);
        setRentSummary(rentCombined);
        setComplaints(complaintPage?.items || []);
        setComplaintCounts(complaintPage?.counts || {});
        setCheckouts(checkoutPage?.items || []);
        setCheckoutCounts(checkoutPage?.counts || {});
      } catch (reason) {
        if (active) setError(reason instanceof Error ? reason.message : 'Tracking data could not be loaded.');
      } finally {
        if (active) setLoading(false);
      }
    })();
    return () => { active = false; };
  }, [properties, propertyId, selectedProperty, retry]);

  const names: Record<Section, string> = {
    overview: 'Overview',
    joining: 'Tenant Joining',
    rent: 'Rent Tracking',
    deposits: 'Deposit Tracking',
    maintenance: 'Maintenance Tracking',
    complaints: 'Complaint Tracking',
    checkouts: 'Checkout Tracking',
    documents: 'Document Verification',
    approval: 'Property Approval',
    location: 'Location Sharing Requests',
  };
  const icons: Record<Section, React.ReactNode> = {
    overview: <ClipboardCheck className="h-4 w-4" />,
    joining: <Users className="h-4 w-4" />,
    rent: <ReceiptIndianRupee className="h-4 w-4" />,
    deposits: <BedDouble className="h-4 w-4" />,
    maintenance: <Wrench className="h-4 w-4" />,
    complaints: <ClipboardCheck className="h-4 w-4" />,
    checkouts: <Users className="h-4 w-4" />,
    documents: <FileCheck2 className="h-4 w-4" />,
    approval: <Building2 className="h-4 w-4" />,
    location: <MapPin className="h-4 w-4" />,
  };

  const switchSection = (next: Section) => {
    setSection(next);
    setMenuOpen(false);
    setParams((current) => {
      const nextParams = new URLSearchParams(current);
      nextParams.set('tracking', next);
      if (propertyId !== 'ALL') nextParams.set('propertyId', propertyId);
      else nextParams.delete('propertyId');
      return nextParams;
    });
  };

  const dueRentCards = rentCards.filter((card) => card.period_outstanding > 0 && card.payment_state !== 'PAID');
  const pendingCheckouts = checkouts.filter((row) => row.status === 'PENDING').length;
  const openComplaints = complaints.filter((row) => !['RESOLVED', 'CLOSED', 'CANCELLED'].includes(row.status.toUpperCase())).length;

  const filteredOnboarding = useMemo(() => onboarding.filter((row) =>
    `${row.fullName} ${row.mobile} ${row.propertyName} ${row.status}`.toLowerCase().includes(search.toLowerCase()),
  ), [onboarding, search]);
  const filteredRent = useMemo(() => rentCards.filter((card) =>
    `${card.tenant_name} ${card.property_id} ${card.room_number || ''} ${card.bed_code || ''}`.toLowerCase().includes(search.toLowerCase()),
  ), [rentCards, search]);
  const filteredComplaints = useMemo(() => complaints.filter((row) =>
    `${row.tenant_name || ''} ${row.property_name} ${row.title} ${row.reference}`.toLowerCase().includes(search.toLowerCase()),
  ), [complaints, search]);
  const filteredCheckouts = useMemo(() => checkouts.filter((row) =>
    `${row.tenant_name || ''} ${row.property_name} ${row.id}`.toLowerCase().includes(search.toLowerCase()),
  ), [checkouts, search]);

  const cards: Array<{ label: string; value: React.ReactNode; section: Section; tone: string; icon: React.ReactNode }> = [
    { label: 'Pending Joining', value: onboardingLoading ? 'Loading' : onboardingError ? 'Unable to load' : onboardingCounts.pending, section: 'joining', tone: onboardingError ? 'text-red-700' : 'text-orange-700', icon: <Users className="h-5 w-5" /> },
    { label: 'Due / Overdue Rent', value: loading ? 'Loading' : dueRentCards.length, section: 'rent', tone: 'text-red-700', icon: <ReceiptIndianRupee className="h-5 w-5" /> },
    { label: 'Pending Deposits', value: 'Not Available', section: 'deposits', tone: 'text-slate-500', icon: <BedDouble className="h-5 w-5" /> },
    { label: 'Open Maintenance', value: 'Not Available', section: 'maintenance', tone: 'text-slate-500', icon: <Wrench className="h-5 w-5" /> },
    { label: 'Open Complaints', value: loading ? 'Loading' : openComplaints, section: 'complaints', tone: 'text-orange-700', icon: <ClipboardCheck className="h-5 w-5" /> },
    { label: 'Pending Checkouts', value: loading ? 'Loading' : pendingCheckouts, section: 'checkouts', tone: 'text-orange-700', icon: <Users className="h-5 w-5" /> },
    { label: 'Unverified Tenant Docs', value: 'Not Available', section: 'documents', tone: 'text-slate-500', icon: <FileCheck2 className="h-5 w-5" /> },
    { label: 'Location Requests', value: 'Not Available', section: 'location', tone: 'text-slate-500', icon: <MapPin className="h-5 w-5" /> },
  ];

  return (
    <div className="space-y-4">
      {error && (
        <div role="alert" className="flex items-center justify-between rounded-xl border border-red-200 bg-red-50 p-3 text-sm text-red-700 dark:border-red-900 dark:bg-red-950/30 dark:text-red-300">
          <span>{error}</span><button type="button" onClick={() => setRetry((value) => value + 1)} className="ml-3 inline-flex items-center font-bold underline"><RefreshCw className="mr-1 h-3.5 w-3.5" />Retry</button>
        </div>
      )}

      {loading ? (
        <div className="grid grid-cols-2 gap-3 sm:grid-cols-4">{[0,1,2,3,4,5,6,7].map((item) => <Skeleton key={item} className="h-24 w-full" />)}</div>
      ) : (
        <div className="grid grid-cols-2 gap-3 sm:grid-cols-4">
          {cards.map((card) => (
            <button type="button" key={card.label} onClick={() => switchSection(card.section)} className="min-h-24 rounded-2xl border border-slate-200 bg-white p-3 text-left shadow-sm dark:border-slate-700 dark:bg-[#111827]">
              <div className={`mb-2 flex items-center gap-1.5 ${card.tone}`}>{card.icon}<span className="text-[10px] font-semibold text-slate-500">{card.label}</span></div>
              <span className={`block text-lg font-black ${card.tone}`}>{card.value}</span>
            </button>
          ))}
        </div>
      )}

      <section className="relative z-20">
        <label className="mb-1 block text-xs font-semibold text-slate-500">Select Tracking Category</label>
        <button type="button" aria-haspopup="listbox" aria-expanded={menuOpen} onClick={() => setMenuOpen((open) => !open)} className="flex h-12 w-full items-center gap-3 rounded-xl border border-emerald-200 bg-emerald-50 px-3 text-sm font-bold text-emerald-950 dark:border-emerald-900 dark:bg-emerald-950/25 dark:text-emerald-50">
          <span className="text-emerald-700">{icons[section]}</span><span className="flex-1 text-left">{names[section]}</span><ChevronDown className={`h-4 w-4 transition-transform ${menuOpen ? 'rotate-180' : ''}`} />
        </button>
        {menuOpen && (
          <div role="listbox" className="absolute left-0 right-0 mt-1 overflow-hidden rounded-xl border border-slate-200 bg-white p-1 shadow-xl dark:border-slate-700 dark:bg-[#111827]">
            {(Object.keys(names) as Section[]).map((item) => (
              <button type="button" role="option" aria-selected={section === item} key={item} onClick={() => switchSection(item)} className={`flex min-h-11 w-full items-center gap-3 rounded-lg px-3 text-sm ${section === item ? 'bg-emerald-50 font-bold text-emerald-800 dark:bg-emerald-950/40 dark:text-emerald-300' : 'text-slate-700 dark:text-slate-200'}`}>
                <span className={section === item ? 'text-emerald-700' : 'text-slate-400'}>{icons[item]}</span>{names[item]}
              </button>
            ))}
          </div>
        )}
      </section>
      <div key={section} className="space-y-4 animate-[fadeSlide_0.45s_ease-out]">
        <h2 className="text-base font-black">{names[section]}</h2>

        {section === 'overview' && (
          <div className="grid gap-3 sm:grid-cols-2">
            {[
              ['Pending owner actions', onboardingCounts.pending + pendingCheckouts],
              ['Outstanding rent records', dueRentCards.length],
              ['Open complaints', openComplaints],
              ['Approved properties', properties.filter((p) => p.approvalStatus === 'APPROVED').length],
            ].map(([label, value]) => (
              <div key={String(label)} className="rounded-2xl border border-slate-200 bg-white p-4 text-sm dark:border-slate-700 dark:bg-[#111827]">
                <p className="text-slate-500">{label}</p><b className="mt-1 block text-xl">{value}</b>
              </div>
            ))}
          </div>
        )}

        {section === 'joining' && (
          <>
            {onboardingError && (
              <div role="alert" className="flex items-center justify-between rounded-xl border border-red-200 bg-red-50 p-3 text-sm text-red-700">
                <span>{onboardingError}</span>
                <button type="button" onClick={() => setOnboardingRetry((value) => value + 1)} className="ml-3 inline-flex items-center font-bold underline"><RefreshCw className="mr-1 h-3.5 w-3.5" />Retry</button>
              </div>
            )}
            <div className="grid grid-cols-2 gap-2 sm:grid-cols-4">
              {[
                ['Pending approval', onboardingLoading ? 'Loading' : onboardingCounts.pending],
                ['Awaiting tenant confirmation', onboardingLoading ? 'Loading' : awaitingConfirmationCount],
                ['Approved', onboardingLoading ? 'Loading' : onboardingCounts.approved],
                ['Rejected', onboardingLoading ? 'Loading' : onboardingCounts.rejected],
              ].map(([label, value]) => <div key={String(label)} className="rounded-xl border p-3 dark:border-slate-700"><p className="text-[10px] text-slate-500">{label}</p><b>{value}</b></div>)}
            </div>
            <div className="relative"><Search className="absolute left-3 top-1/2 h-4 w-4 -translate-y-1/2 text-slate-400" /><input value={search} onChange={(event) => setSearch(event.target.value)} placeholder="Search tenant or property" className="h-11 w-full rounded-xl border border-slate-200 bg-white pl-9 pr-3 text-sm dark:border-slate-700 dark:bg-[#111827]" /></div>
            <TableCard title="Joining Requests" columns={['Tenant','Mobile','Property','Joining','Stay','Source','Status','Submitted','Action']} rows={filteredOnboarding.map((row) => [
              row.fullName, row.mobile, row.propertyName, IST_DATE(row.joiningDate), row.stayType, row.source,
              <span key={row.id} className={`rounded-full px-2 py-1 text-[10px] font-bold ${statusTone(row.status)}`}>{row.status.replaceAll('_',' ')}</span>,
              IST_DATE(row.submittedAt), <button type="button" key={row.id} onClick={() => navigate(`/owner/tenant-onboarding/${row.id}`)} className="font-bold text-emerald-700">Open</button>,
            ])} />
          </>
        )}

        {section === 'rent' && (
          <>
            <div className="grid grid-cols-2 gap-2 sm:grid-cols-4">
              {[
                ['Expected', rentSummary?.expected_rent || 0],
                ['Received', rentSummary?.cash_received || 0],
                ['Outstanding', rentSummary?.outstanding_rent || 0],
                ['Paid', rentSummary?.paid_tenant_count || 0],
                ['Due Soon', rentSummary?.due_soon_tenant_count || 0],
                ['Partial', rentSummary?.partial_tenant_count || 0],
                ['Overdue', rentSummary?.overdue_tenant_count || 0],
              ].map(([label, value]) => <div key={String(label)} className="rounded-xl border p-3 dark:border-slate-700"><p className="text-[10px] text-slate-500">{label}</p><b>{typeof value === 'number' && label !== 'Paid' && label !== 'Due Soon' && label !== 'Partial' && label !== 'Overdue' ? INR(value) : value}</b></div>)}
            </div>
            <div className="relative"><Search className="absolute left-3 top-1/2 h-4 w-4 -translate-y-1/2 text-slate-400" /><input value={search} onChange={(event) => setSearch(event.target.value)} placeholder="Search tenant or room" className="h-11 w-full rounded-xl border border-slate-200 bg-white pl-9 pr-3 text-sm dark:border-slate-700 dark:bg-[#111827]" /></div>
            <TableCard title="Rent Tracking" columns={['Tenant','Property','Room / Bed','Billing','Period','Expected','Paid','Outstanding','Due','Status','Action']} rows={filteredRent.map((card) => [
              card.tenant_name, properties.find((p) => p.id === card.property_id)?.propertyName || '—',
              `${card.room_number || '—'} / ${card.bed_code || '—'}`, card.stay_type,
              `${IST_DATE(card.period_start)} - ${IST_DATE(card.period_end)}`, INR(card.period_rent),
              INR(card.period_paid), INR(card.period_outstanding), IST_DATE(card.original_due_date),
              <span className={`rounded-full px-2 py-1 text-[10px] font-bold ${statusTone(card.payment_state)}`}>{card.payment_state}</span>,
              <button type="button" onClick={() => navigate(`/owner/rent/tenants/${card.stay_id}`)} className="font-bold text-emerald-700">Open</button>,
            ])} />
          </>
        )}

        {section === 'deposits' && (
          <div className="rounded-2xl border border-slate-200 bg-white p-5 text-sm dark:border-slate-700 dark:bg-[#111827]">
            <p className="font-bold">Security deposit ledger unavailable</p>
            <p className="mt-1 text-slate-500">The existing authorized frontend does not expose a verified deposit collection/refund ledger. This metric is not estimated.</p>
            <TableCard title="Configured Deposit Obligations" columns={['Tenant','Property','Room / Bed','Agreed Deposit','Collection Status']} rows={rentCards.filter((card) => card.security_deposit != null).map((card) => [card.tenant_name, properties.find((p) => p.id === card.property_id)?.propertyName || '—', `${card.room_number || '—'} / ${card.bed_code || '—'}`, INR(card.security_deposit || 0), 'Not Available'])} />
          </div>
        )}
        {section === 'maintenance' && (
          <div className="rounded-2xl border border-slate-200 bg-white p-5 text-sm dark:border-slate-700 dark:bg-[#111827]">
            <p className="font-bold">Live maintenance records unavailable</p>
            <p className="mt-1 text-slate-500">The owner maintenance UI currently uses local application state and exposes no reviewed owner-facing Supabase maintenance list API.</p>
            <button type="button" onClick={() => navigate('/owner/maintenance')} className="mt-4 min-h-10 rounded-xl bg-[#047857] px-4 text-sm font-bold text-white">Open Maintenance</button>
          </div>
        )}
        {section === 'complaints' && (
          <>
            <div className="grid grid-cols-3 gap-2">
              {[
                ['Open', complaints.filter((row) => row.status.toUpperCase() === 'OPEN').length],
                ['In Progress', complaints.filter((row) => /IN_PROGRESS|ASSIGNED/.test(row.status.toUpperCase())).length],
                ['Resolved', complaints.filter((row) => /RESOLVED|CLOSED/.test(row.status.toUpperCase())).length],
              ].map(([label, value]) => <div key={String(label)} className="rounded-xl border p-3 text-center dark:border-slate-700"><p className="text-[10px] text-slate-500">{label}</p><b>{value}</b></div>)}
            </div>
            <div className="relative"><Search className="absolute left-3 top-1/2 h-4 w-4 -translate-y-1/2 text-slate-400" /><input value={search} onChange={(event) => setSearch(event.target.value)} placeholder="Search complaint or tenant" className="h-11 w-full rounded-xl border border-slate-200 bg-white pl-9 pr-3 text-sm dark:border-slate-700 dark:bg-[#111827]" /></div>
            <TableCard title="Complaints" columns={['Reference','Tenant','Property','Category','Description','Submitted','Status','Action']} rows={filteredComplaints.map((row) => [
              row.reference, row.tenant_name || '—', row.property_name, row.category, row.title, IST_DATE(row.created_at),
              <span className={`rounded-full px-2 py-1 text-[10px] font-bold ${statusTone(row.status)}`}>{row.status.replaceAll('_',' ')}</span>,
              <button type="button" onClick={() => navigate('/owner/complaints')} className="font-bold text-emerald-700">Open</button>,
            ])} />
          </>
        )}
        {section === 'checkouts' && (
          <>
            <div className="grid grid-cols-4 gap-2">
              {[
                ['Pending', checkoutCounts.PENDING || 0],
                ['Disputed', checkoutCounts.DISPUTED || 0],
                ['Approved', checkoutCounts.APPROVED || 0],
                ['Completed', checkouts.filter((row) => row.actual_checkout_date).length],
              ].map(([label, value]) => <div key={String(label)} className="rounded-xl border p-3 text-center dark:border-slate-700"><p className="text-[10px] text-slate-500">{label}</p><b>{value}</b></div>)}
            </div>
            <div className="relative"><Search className="absolute left-3 top-1/2 h-4 w-4 -translate-y-1/2 text-slate-400" /><input value={search} onChange={(event) => setSearch(event.target.value)} placeholder="Search tenant or request" className="h-11 w-full rounded-xl border border-slate-200 bg-white pl-9 pr-3 text-sm dark:border-slate-700 dark:bg-[#111827]" /></div>
            <TableCard title="Checkout Requests" columns={['Tenant','Property','Room / Bed','Requested','Actual','Outstanding','Reason','Status']} rows={filteredCheckouts.map((row) => [
              row.tenant_name || '—', row.property_name, `${row.room_number || '—'} / ${row.bed_code || '—'}`,
              IST_DATE(row.requested_checkout_date), IST_DATE(row.actual_checkout_date), INR(row.outstanding_rent),
              row.checkout_reason, <span className={`rounded-full px-2 py-1 text-[10px] font-bold ${statusTone(row.status)}`}>{row.status}</span>,
            ])} />
          </>
        )}
        {section === 'documents' && (
          <div className="rounded-2xl border border-slate-200 bg-white p-5 text-sm dark:border-slate-700 dark:bg-[#111827]">
            <p className="font-bold">Document review status unavailable</p>
            <p className="mt-1 text-slate-500">Joining rows do not expose a document review or KYC verification state in this view. File upload completion is not treated as identity verification.</p>
            <TableCard title="Tenant Onboarding Documents" columns={['Tenant','Property','Room / Bed','Document Status','KYC Status','Agreement','Uploaded']} rows={onboarding.map((row) => [
              row.fullName, row.propertyName, row.terms ? `${row.terms.roomNumber} / ${row.terms.bedLabel}` : '—',
              'Not Available', 'Not Available', 'Not Available', IST_DATE(row.submittedAt),
            ])} />
          </div>
        )}
        {section === 'approval' && (
          <TableCard title="Property Approval" columns={['Property','Code','Category','City','Approval','Location','Publication','Updated']} rows={properties.filter((property) => propertyId === 'ALL' || property.id === propertyId).map((property) => [
            property.propertyName, property.propertyCode, property.propertyCategory,
            property.location?.city || property.location?.locality || '—',
            <span className={`rounded-full px-2 py-1 text-[10px] font-bold ${statusTone(property.approvalStatus)}`}>{property.approvalStatus}</span>,
            <span className={`rounded-full px-2 py-1 text-[10px] font-bold ${statusTone(property.location?.verificationStatus || '')}`}>{property.location?.verificationStatus || 'Not Available'}</span>,
            property.listingStatus || 'Not Available', IST_DATE(property.revisionUpdatedAt || property.submittedAt || property.createdAt),
          ])} />
        )}
        {section === 'location' && (
          <div className="rounded-2xl border border-slate-200 bg-white p-5 text-sm dark:border-slate-700 dark:bg-[#111827]">
            <p className="font-bold">Location-sharing request list unavailable</p>
            <p className="mt-1 text-slate-500">The existing owner-facing API is not exposed by the live frontend module. This page does not use login-location audit records or bypass tenant consent.</p>
          </div>
        )}
      </div>
    </div>
  );
};
