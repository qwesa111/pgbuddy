import React, { useEffect, useMemo, useRef, useState } from 'react';
import { useNavigate, useSearchParams } from 'react-router-dom';
import { ArrowRight, BedDouble, Building2, CalendarDays, ChevronDown, ChevronLeft, Download, ReceiptIndianRupee, RefreshCw, TrendingUp, Users, WalletCards } from 'lucide-react';
import { Bar, BarChart, CartesianGrid, Cell, Legend, Pie, PieChart, ResponsiveContainer, Tooltip, XAxis, YAxis } from 'recharts';
import { listOwnerPropertySummaries, getPrivatePhotoUrls, type PropertyRecord } from '../../features/properties/propertyApi';
import { inventorySummary, type InventorySummary } from '../../features/properties/inventoryApi';
import { getExpenseSummary, listExpenses, type ExpenseRecord, type ExpenseSummary } from '../../features/expenses/expenseApi';
import { rentCardsV2, rentSummaryV2, type RentCardV2, type RentSummaryV2 } from '../../features/rent/rentApi';
import { AnimatedCounter, Skeleton, SplitBlurText } from '../../components/ui/AnimationAndSkeleton';
import { HomeSection } from '../tenant/tenantHomeMotion';

type Section = 'REVENUE' | 'EXPENSES' | 'RENT' | 'TENANTS' | 'OCCUPANCY' | 'PROPERTY';
interface PropertyAnalytics { property: PropertyRecord; inventory: InventorySummary; revenue: number; expenses: number; netIncome: number; outstanding: number; activeTenants: number; photoUrl: string | null }

const INR = (v: number) => new Intl.NumberFormat('en-IN', { style: 'currency', currency: 'INR', maximumFractionDigits: 0 }).format(Number.isFinite(v) ? v : 0);
const istToday = () => {
  const p = new Intl.DateTimeFormat('en-CA', { timeZone: 'Asia/Kolkata', year: 'numeric', month: '2-digit', day: '2-digit' }).formatToParts(new Date());
  const get = (t: string) => p.find((x) => x.type === t)?.value || '';
  return `${get('year')}-${get('month')}-${get('day')}`;
};
const monthStart = (d: string) => `${d.slice(0, 7)}-01`;
const isUuid = (v: unknown): v is string => typeof v === 'string' && /^[0-9a-f-]{36}$/i.test(v);
const formatDate = (d: string) => new Intl.DateTimeFormat('en-IN', { timeZone: 'Asia/Kolkata', day: '2-digit', month: 'short', year: 'numeric' }).format(new Date(`${d}T12:00:00+05:30`));

async function boundedMap<T, R>(items: T[], limit: number, worker: (item: T, index: number) => Promise<R>): Promise<R[]> {
  const out = new Array<R>(items.length);
  let cursor = 0;
  await Promise.all(Array.from({ length: Math.min(limit, items.length) }, async () => {
    while (cursor < items.length) {
      const i = cursor++;
      out[i] = await worker(items[i], i);
    }
  }));
  return out;
}

function EmptyChart({ message = 'No actual records for this period.' }: { message?: string }) {
  return <div className="grid h-full min-h-48 place-items-center rounded-xl bg-slate-50 px-4 text-center text-xs text-slate-500 dark:bg-slate-900">{message}</div>;
}

function DetailTable({ title, subtitle, columns, rows }: { title: string; subtitle: string; columns: string[]; rows: React.ReactNode[][] }) {
  const [page, setPage] = useState(0);
  const size = 10;
  const pages = Math.max(1, Math.ceil(rows.length / size));
  useEffect(() => setPage(0), [rows]);
  return (
    <details className="overflow-hidden rounded-2xl border border-slate-200 bg-white shadow-sm dark:border-slate-700 dark:bg-[#111827]">
      <summary className="flex min-h-14 cursor-pointer list-none items-center gap-3 px-4 py-3">
        <div className="flex h-9 w-9 items-center justify-center rounded-xl bg-emerald-50 text-emerald-700 dark:bg-emerald-950/40"><ReceiptIndianRupee className="h-4 w-4" /></div>
        <div className="flex-1"><p className="text-sm font-bold">{title}</p><p className="text-[10px] text-slate-500">{subtitle}</p></div><ChevronDown className="h-4 w-4" />
      </summary>
      <div className="border-t border-slate-100 px-3 pb-3 pt-2 dark:border-slate-800">
        <div className="max-w-full overflow-x-auto [scrollbar-width:thin]">
          <table className="w-full min-w-[720px] border-collapse text-left text-xs">
            <thead><tr className="border-b border-slate-200 text-slate-500 dark:border-slate-700">{columns.map((c) => <th key={c} className="whitespace-nowrap px-2 py-2">{c}</th>)}</tr></thead>
            <tbody>{rows.length ? rows.slice(page * size, page * size + size).map((row, i) => <tr key={i} className="border-b border-slate-100 dark:border-slate-800">{row.map((cell, j) => <td key={j} className="whitespace-nowrap px-2 py-2.5">{cell}</td>)}</tr>) : <tr><td colSpan={columns.length} className="py-8 text-center text-slate-500">No matching records.</td></tr>}</tbody>
          </table>
        </div>
        {rows.length > size && <div className="mt-3 flex justify-end gap-2 text-xs"><span>Page {page + 1} of {pages}</span><button disabled={page === 0} onClick={() => setPage(page - 1)} className="min-h-9 rounded-lg border px-3 disabled:opacity-40">Previous</button><button disabled={page + 1 >= pages} onClick={() => setPage(page + 1)} className="min-h-9 rounded-lg border px-3 disabled:opacity-40">Next</button></div>}
      </div>
    </details>
  );
}

export const OwnerReportsPage: React.FC = () => {
  const navigate = useNavigate();
  const [params, setParams] = useSearchParams();
  const today = istToday();
  const [propertyId, setPropertyId] = useState(params.get('propertyId') || 'ALL');
  const [from, setFrom] = useState(monthStart(today));
  const [to, setTo] = useState(today);
  const [section, setSection] = useState<Section>('REVENUE');
  const [menuOpen, setMenuOpen] = useState(false);
  const [showZero, setShowZero] = useState(false);
  const [properties, setProperties] = useState<PropertyRecord[]>([]);
  const [propertyLoading, setPropertyLoading] = useState(true);
  const [propertyError, setPropertyError] = useState('');
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState('');
  const [inventory, setInventory] = useState<InventorySummary | null>(null);
  const [propertyAnalytics, setPropertyAnalytics] = useState<PropertyAnalytics[]>([]);
  const [rentSummary, setRentSummary] = useState<RentSummaryV2 | null>(null);
  const [expenseSummary, setExpenseSummary] = useState<ExpenseSummary | null>(null);
  const [expenseRecords, setExpenseRecords] = useState<ExpenseRecord[]>([]);
  const [rentCards, setRentCards] = useState<RentCardV2[]>([]);
  const [retry, setRetry] = useState(0);
  const ticketRef = useRef(0);
  const range = useMemo(() => ({ from: from <= to ? from : to, to: from <= to ? to : from }), [from, to]);

  useEffect(() => {
    let active = true;
    setPropertyLoading(true);
    void (async () => {
      try {
        const rows: PropertyRecord[] = [];
        let offset = 0;
        while (true) {
          const page = await listOwnerPropertySummaries({ limit: 50, offset, status: 'ALL' });
          rows.push(...page.items);
          offset += page.items.length;
          if (!page.items.length || offset >= page.totalCount) break;
        }
        if (!active) return;
        setProperties(rows);
        if (propertyId !== 'ALL' && !rows.some((p) => p.id === propertyId)) {
          setPropertyId('ALL');
          setParams({ tab: 'reports' });
        }
      } catch (reason) {
        if (active) setPropertyError(reason instanceof Error ? reason.message : 'Properties could not be loaded.');
      } finally {
        if (active) setPropertyLoading(false);
      }
    })();
    return () => { active = false; };
  }, []);

  useEffect(() => {
    if (!properties.length) { setLoading(propertyLoading); return; }
    const selected = propertyId === 'ALL' ? properties : properties.filter((p) => p.id === propertyId);
    if (!selected.length) return;
    const ticket = ++ticketRef.current;
    setLoading(true);
    setError('');
    void (async () => {
      try {
        const ids = selected.map((p) => p.id);
        const [rentRows, expenses, expenseList, inventories, cardPages] = await Promise.all([
          boundedMap(ids, 4, (id) => rentSummaryV2(id, range.from, range.to, true)).catch(() => []),
          getExpenseSummary('OWNER_BUSINESS', propertyId === 'ALL' ? null : propertyId, range.from, range.to),
          (async () => {
            const rows: ExpenseRecord[] = [];
            let offset = 0;
            while (true) {
              const page = await listExpenses({ scope: 'OWNER_BUSINESS', propertyId: propertyId === 'ALL' ? null : propertyId, from: range.from, to: range.to, state: 'ACTIVE', limit: 100, offset });
              rows.push(...page.items); offset += page.items.length;
              if (!page.items.length || offset >= page.total) break;
            }
            return rows;
          })(),
          boundedMap(ids, 4, inventorySummary),
          boundedMap(ids, 4, async (id) => {
            const rows: RentCardV2[] = []; let offset = 0;
            while (true) {
              const page = await rentCardsV2(id, range.from, range.to, '', 'ALL', { limit: 50, offset, includeEnded: true });
              rows.push(...page.items); offset += page.items.length;
              if (!page.items.length || offset >= page.total) break;
            }
            return rows;
          }),
        ]);
        if (ticket !== ticketRef.current) return;
        const rent = rentRows.reduce<RentSummaryV2 | null>((acc, row) => {
          if (!row) return acc;
          if (!acc) return { ...row };
          acc.expected_rent += row.expected_rent; acc.allocated_rent += row.allocated_rent;
          acc.outstanding_rent += row.outstanding_rent; acc.total_outstanding += row.total_outstanding;
          acc.overdue_outstanding += row.overdue_outstanding; acc.cash_received += row.cash_received;
          acc.paid_tenant_count += row.paid_tenant_count; acc.partial_tenant_count += row.partial_tenant_count;
          acc.due_soon_tenant_count += row.due_soon_tenant_count; acc.overdue_tenant_count += row.overdue_tenant_count;
          acc.collection_percentage = acc.expected_rent > 0 ? acc.allocated_rent / acc.expected_rent * 100 : 0;
          return acc;
        }, null);
        const cards = cardPages.flat();
        setRentSummary(rent); setExpenseSummary(expenses); setExpenseRecords(expenseList); setRentCards(cards);
        const inv = inventories.reduce<InventorySummary>((acc, row) => {
          acc.totalFloors += row.totalFloors; acc.totalRooms += row.totalRooms; acc.totalBeds += row.totalBeds;
          acc.availableBeds += row.availableBeds; acc.occupiedBeds += row.occupiedBeds; acc.reservedBeds += row.reservedBeds;
          acc.maintenanceBeds += row.maintenanceBeds; acc.inactiveBeds += row.inactiveBeds;
          acc.occupancyPercent = acc.totalBeds > 0 ? acc.occupiedBeds / Math.max(1, acc.totalBeds - acc.inactiveBeds) * 100 : 0;
          return acc;
        }, { totalFloors: 0, totalRooms: 0, totalBeds: 0, availableBeds: 0, occupiedBeds: 0, reservedBeds: 0, maintenanceBeds: 0, inactiveBeds: 0, occupancyPercent: 0, rentSettings: null, minRent: null, maxRent: null });
        setInventory(inv);
        const perProperty = await boundedMap(selected, 4, async (p, i) => {
          const invRow = inventories[i]; const rentRow = rentRows[i];
          const expenseRow = await getExpenseSummary('OWNER_BUSINESS', p.id, range.from, range.to);
          const activeCards = cards.filter((c) => c.property_id === p.id && c.stay_status === 'ACTIVE');
          const cover = (p.photos || []).find((x) => x.isCover) || (p.photos || [])[0];
          let photoUrl = cover?.mediaUrl || null;
          if (!photoUrl && cover && isUuid(cover.id)) photoUrl = (await getPrivatePhotoUrls([cover.id]))[cover.id]?.url || null;
          const expenseValue = expenseRow.totalExpensePaise / 100;
          const revenueValue = rentRow?.cash_received || 0;
          return { property: p, inventory: invRow, revenue: revenueValue, expenses: expenseValue, netIncome: revenueValue - expenseValue, outstanding: rentRow?.outstanding_rent || 0, activeTenants: new Set(activeCards.map((c) => c.stay_id)).size, photoUrl } satisfies PropertyAnalytics;
        });
        if (ticket !== ticketRef.current) return;
        setPropertyAnalytics(perProperty); setLoading(false);
      } catch (reason) {
        if (ticket !== ticketRef.current) return;
        setError(reason instanceof Error ? reason.message : 'Analytics could not be loaded.');
        setLoading(false);
      }
    })();
  }, [properties, propertyId, range, propertyLoading, retry]);

  const revenue = rentSummary?.cash_received || 0;
  const expenses = expenseSummary?.totalExpensePaise ? expenseSummary.totalExpensePaise / 100 : 0;
  const netIncome = revenue - expenses;
  const occupancy = inventory?.occupancyPercent || 0;
  const expenseCategories = [...(expenseSummary?.byCategory || [])].sort((a, b) => b.amountPaise - a.amountPaise);

  const financeChart = useMemo(() => {
    const map = new Map<string, { label: string; revenue: number; expenses: number; net: number }>();
    rentCards.forEach((card) => {
      const date = card.last_payment_date?.slice(0, 10) || card.period_start || range.from;
      if (date < range.from || date > range.to) return;
      const key = date.slice(0, 7);
      const point = map.get(key) || { label: key, revenue: 0, expenses: 0, net: 0 };
      point.revenue += card.last_payment_amount || 0;
      map.set(key, point);
    });
    expenseRecords.forEach((item) => {
      if (item.expenseDate < range.from || item.expenseDate > range.to) return;
      const key = item.expenseDate.slice(0, 7);
      const point = map.get(key) || { label: key, revenue: 0, expenses: 0, net: 0 };
      point.expenses += item.amountPaise / 100;
      map.set(key, point);
    });
    return [...map.entries()].sort(([a], [b]) => a.localeCompare(b)).map(([, point]) => ({ ...point, net: point.revenue - point.expenses }));
  }, [rentCards, expenseRecords, range]);

  const movement = useMemo(() => ({
    joinings: rentCards.filter((card) => card.joining_date >= range.from && card.joining_date <= range.to).length,
    checkouts: rentCards.filter((card) => card.ended_at && card.ended_at.slice(0, 10) >= range.from && card.ended_at.slice(0, 10) <= range.to).length,
    active: new Set(rentCards.filter((card) => card.stay_status === 'ACTIVE').map((card) => card.stay_id)).size,
  }), [rentCards, range]);

  const movementChart = useMemo(() => {
    const map = new Map<string, { label: string; joinings: number; checkouts: number }>();
    rentCards.forEach((card) => {
      if (card.joining_date >= range.from && card.joining_date <= range.to) {
        const key = card.joining_date.slice(0, 7);
        const point = map.get(key) || { label: key, joinings: 0, checkouts: 0 };
        point.joinings += 1; map.set(key, point);
      }
      if (card.ended_at) {
        const date = card.ended_at.slice(0, 10);
        if (date >= range.from && date <= range.to) {
          const key = date.slice(0, 7);
          const point = map.get(key) || { label: key, joinings: 0, checkouts: 0 };
          point.checkouts += 1; map.set(key, point);
        }
      }
    });
    return [...map.entries()].sort(([a], [b]) => a.localeCompare(b)).map(([, point]) => point);
  }, [rentCards, range]);

  const names: Record<Section, string> = {
    REVENUE: 'Revenue Analytics', EXPENSES: 'Expenses Analytics', RENT: 'Rent Collection Analytics',
    TENANTS: 'Tenant Analytics', OCCUPANCY: 'Occupancy Analytics', PROPERTY: 'Property Performance',
  };
  const icons: Record<Section, React.ReactNode> = {
    REVENUE: <TrendingUp className="h-4 w-4" />, EXPENSES: <ReceiptIndianRupee className="h-4 w-4" />,
    RENT: <WalletCards className="h-4 w-4" />, TENANTS: <Users className="h-4 w-4" />,
    OCCUPANCY: <BedDouble className="h-4 w-4" />, PROPERTY: <Building2 className="h-4 w-4" />,
  };
  const rentStatus = [
    { name: 'Paid', value: rentSummary?.paid_tenant_count || 0, color: '#047857' },
    { name: 'Due Soon', value: rentSummary?.due_soon_tenant_count || 0, color: '#f97316' },
    { name: 'Partial', value: rentSummary?.partial_tenant_count || 0, color: '#2563eb' },
    { name: 'Overdue', value: rentSummary?.overdue_tenant_count || 0, color: '#dc2626' },
  ].filter((item) => item.value > 0);
  const occupancyData = [
    { name: 'Occupied', value: inventory?.occupiedBeds || 0, color: '#047857' },
    { name: 'Available', value: inventory?.availableBeds || 0, color: '#60a5fa' },
    { name: 'Maintenance', value: inventory?.maintenanceBeds || 0, color: '#f97316' },
  ].filter((item) => item.value > 0);
  const propertyRevenue = propertyAnalytics.map((item) => ({ name: item.property.propertyName || 'Unnamed Property', value: item.revenue })).filter((item) => item.value > 0);
  const collectionEfficiency = rentSummary && rentSummary.expected_rent > 0 ? rentSummary.allocated_rent / rentSummary.expected_rent * 100 : null;

  const exportReport = () => {
    let headers: string[] = [];
    let rows: Array<Array<string | number>> = [];
    if (section === 'REVENUE') { headers = ['Period', 'Revenue', 'Expenses', 'Net Income']; rows = financeChart.map((p) => [p.label, p.revenue.toFixed(2), p.expenses.toFixed(2), p.net.toFixed(2)]); }
    else if (section === 'EXPENSES') { headers = ['Date', 'Category', 'Title', 'Vendor', 'Amount']; rows = expenseRecords.map((x) => [x.expenseDate, x.categoryName, x.title, x.vendor || '', (x.amountPaise / 100).toFixed(2)]); }
    else if (section === 'RENT') { headers = ['Stay', 'Tenant', 'Property', 'Payment State', 'Paid', 'Outstanding', 'Due']; rows = rentCards.map((x) => [x.stay_id, x.tenant_name, properties.find((p) => p.id === x.property_id)?.propertyName || x.property_id, x.payment_state, x.period_paid.toFixed(2), x.period_outstanding.toFixed(2), x.original_due_date || '']); }
    else if (section === 'TENANTS') { headers = ['Stay', 'Tenant', 'Property', 'Joining', 'Status', 'Ended']; rows = rentCards.map((x) => [x.stay_id, x.tenant_name, properties.find((p) => p.id === x.property_id)?.propertyName || x.property_id, x.joining_date, x.stay_status, x.ended_at?.slice(0, 10) || '']); }
    else if (section === 'OCCUPANCY') { headers = ['Property', 'Floors', 'Rooms', 'Beds', 'Occupied', 'Available', 'Maintenance', 'Inactive', 'Occupancy']; rows = propertyAnalytics.map((x) => [x.property.propertyName || '', x.inventory.totalFloors, x.inventory.totalRooms, x.inventory.totalBeds, x.inventory.occupiedBeds, x.inventory.availableBeds, x.inventory.maintenanceBeds, x.inventory.inactiveBeds, `${x.inventory.occupancyPercent.toFixed(1)}%`]); }
    else { headers = ['Property', 'Code', 'Revenue', 'Expenses', 'Net Income', 'Occupied', 'Available', 'Active Tenants', 'Outstanding']; rows = propertyAnalytics.map((x) => [x.property.propertyName || '', x.property.propertyCode, x.revenue.toFixed(2), x.expenses.toFixed(2), x.netIncome.toFixed(2), x.inventory.occupiedBeds, x.inventory.availableBeds, x.activeTenants, x.outstanding.toFixed(2)]); }
    const csv = [
      ['Property filter', propertyId === 'ALL' ? `All Properties (${properties.length})` : properties.find((p) => p.id === propertyId)?.propertyName || propertyId],
      ['Analytics section', names[section]], ['From date', range.from], ['To date', range.to], [], headers, ...rows,
    ].map((row) => row.map((cell) => `"${String(cell ?? '').replace(/"/g, '""')}"`).join(',')).join('\n');
    const url = URL.createObjectURL(new Blob([csv], { type: 'text/csv;charset=utf-8;' }));
    const link = document.createElement('a'); link.href = url; link.download = `pg-reports-${section.toLowerCase()}-${range.from}-to-${range.to}.csv`; link.click(); URL.revokeObjectURL(url);
  };

  return (
    <div className="pb-24">
      <HomeSection className="od-quick-reveal">
        <header className="overflow-hidden rounded-b-3xl bg-[#047857] px-4 pb-5 pt-4 text-white shadow-sm">
          <div className="flex items-start gap-3">
            <button type="button" onClick={() => navigate(-1)} aria-label="Back" className="flex h-10 w-10 items-center justify-center rounded-xl bg-white/10"><ChevronLeft className="h-5 w-5" /></button>
            <div className="min-w-0 flex-1"><SplitBlurText text="Reports & Analytics" as="h1" className="text-xl font-black" /><p className="mt-1 text-xs text-emerald-100">Understand your PG performance.</p></div>
            <button type="button" onClick={exportReport} aria-label="Download report" className="flex h-10 w-10 items-center justify-center rounded-xl bg-white/10"><Download className="h-5 w-5" /></button>
          </div>
        </header>
      </HomeSection>

      <div className="mt-4 space-y-4 px-3 sm:px-4">
        <section className="space-y-3">
          <label className="block text-xs font-semibold text-slate-500">Property
            {propertyLoading ? <Skeleton className="mt-1 h-11 w-full" /> :
              <div className="relative mt-1"><Building2 className="pointer-events-none absolute left-3 top-1/2 h-4 w-4 -translate-y-1/2 text-emerald-700" />
                <select value={propertyId} onChange={(e) => { setPropertyId(e.target.value); setParams({ tab: 'reports', ...(e.target.value !== 'ALL' ? { propertyId: e.target.value } : {}) }); }} className="h-11 w-full appearance-none rounded-xl border border-slate-200 bg-white pl-10 pr-9 text-sm font-semibold text-slate-900 shadow-sm dark:border-slate-700 dark:bg-[#111827] dark:text-white">
                  <option value="ALL">All Properties ({properties.length})</option>{properties.map((p) => <option key={p.id} value={p.id}>{p.propertyName || 'Unnamed Property'} · {p.propertyCode}</option>)}
                </select><ChevronDown className="pointer-events-none absolute right-3 top-1/2 h-4 w-4 -translate-y-1/2 text-slate-500" />
              </div>}
          </label>
          <div className="grid grid-cols-[32px_minmax(0,1fr)_18px_minmax(0,1fr)] items-center gap-2 rounded-xl border border-slate-200 bg-white px-3 py-2 shadow-sm dark:border-slate-700 dark:bg-[#111827]">
            <CalendarDays className="h-4 w-4 text-emerald-700" />
            <label className="min-w-0 text-[10px] font-semibold text-slate-500">From<input type="date" value={from} max={today} onChange={(e) => { setFrom(e.target.value); if (e.target.value > to) setTo(e.target.value); }} className="mt-0.5 h-8 w-full min-w-0 bg-transparent text-xs font-bold text-slate-900 outline-none dark:text-white" /></label>
            <ArrowRight className="h-3.5 w-3.5 text-slate-400" />
            <label className="min-w-0 text-[10px] font-semibold text-slate-500">To<input type="date" value={to} min={from} max={today} onChange={(e) => setTo(e.target.value)} className="mt-0.5 h-8 w-full min-w-0 bg-transparent text-xs font-bold text-slate-900 outline-none dark:text-white" /></label>
          </div>
          <p className="text-[10px] text-slate-500">Reporting range: {formatDate(range.from)} - {formatDate(range.to)} · Asia/Kolkata</p>
        </section>

        {(propertyError || error) && (
          <div className="rounded-xl border border-red-200 bg-red-50 p-3 text-sm text-red-700">{propertyError || error}<button type="button" onClick={() => setRetry((v) => v + 1)} className="ml-3 inline-flex items-center font-bold underline"><RefreshCw className="mr-1 h-3 w-3" />Retry</button></div>
        )}
        {loading ? (
          <div className="space-y-4"><div className="grid grid-cols-2 gap-3">{[0,1,2,3].map((i) => <Skeleton key={i} className="h-24 w-full" />)}</div><Skeleton className="h-12 w-full" /><Skeleton className="h-64 w-full" /></div>
        ) : (
          <>
            <section>
              <h2 className="mb-2 text-sm font-bold">Overview</h2>
              <div className="grid grid-cols-2 gap-px overflow-hidden rounded-2xl border border-slate-200 bg-slate-200 dark:border-slate-700 dark:bg-slate-700">
                {([
                  { title: 'Total Revenue', value: revenue, format: INR, icon: <WalletCards className="h-4 w-4" />, tone: 'text-emerald-700' },
                  { title: 'Total Expenses', value: expenses, format: INR, icon: <ReceiptIndianRupee className="h-4 w-4" />, tone: 'text-orange-700' },
                  { title: 'Net Income', value: netIncome, format: INR, icon: <TrendingUp className="h-4 w-4" />, tone: netIncome >= 0 ? 'text-emerald-700' : 'text-red-600' },
                  { title: 'Occupancy Rate', value: occupancy, format: (v: number) => `${v.toFixed(1)}%`, icon: <BedDouble className="h-4 w-4" />, tone: 'text-sky-700' },
                ] as const).map((metric) => (
                  <article key={metric.title} className="min-h-24 bg-white p-3 dark:bg-[#111827]">
                    <div className={`mb-2 flex items-center gap-1.5 ${metric.tone}`}><span>{metric.icon}</span><p className="text-[10px] font-semibold text-slate-500">{metric.title}</p></div>
                    <AnimatedCounter value={metric.value} format={metric.format} className={`block text-lg font-black ${metric.tone}`} />
                  </article>
                ))}
              </div>
            </section>

            <section className="relative z-20">
              <label className="mb-1 block text-xs font-semibold text-slate-500">Select Analytics</label>
              <button type="button" aria-haspopup="listbox" aria-expanded={menuOpen} onClick={() => setMenuOpen(!menuOpen)} className="flex h-12 w-full items-center gap-3 rounded-xl border border-emerald-200 bg-emerald-50 px-3 text-sm font-bold text-emerald-950 dark:border-emerald-900 dark:bg-emerald-950/25 dark:text-emerald-50">
                <span className="text-emerald-700">{icons[section]}</span><span className="flex-1 text-left">{names[section]}</span><ChevronDown className={`h-4 w-4 transition-transform ${menuOpen ? 'rotate-180' : ''}`} />
              </button>
              {menuOpen && <div role="listbox" className="absolute left-0 right-0 mt-1 overflow-hidden rounded-xl border border-slate-200 bg-white p-1 shadow-xl dark:border-slate-700 dark:bg-[#111827]">
                {(Object.keys(names) as Section[]).map((item) => <button key={item} type="button" role="option" aria-selected={section === item} onClick={() => { setSection(item); setMenuOpen(false); setShowZero(false); }} className={`flex min-h-11 w-full items-center gap-3 rounded-lg px-3 text-sm ${section === item ? 'bg-emerald-50 font-bold text-emerald-800 dark:bg-emerald-950/40' : 'text-slate-700 dark:text-slate-200'}`}><span className="text-slate-400">{icons[item]}</span>{names[item]}</button>)}
              </div>}
            </section>

            <div key={section} className="space-y-4 animate-[fadeSlide_0.45s_ease-out]">
              <h2 className="text-base font-black">{names[section]}</h2>

              {section === 'REVENUE' && <>
                <div className="grid grid-cols-3 gap-2">{[['Revenue', revenue, 'text-emerald-700'], ['Expenses', expenses, 'text-orange-700'], ['Net Income', netIncome, netIncome >= 0 ? 'text-emerald-700' : 'text-red-600']].map(([title, value, tone]) => <div key={String(title)} className="rounded-xl border border-slate-200 bg-white p-3 text-center dark:border-slate-700 dark:bg-[#111827]"><p className="text-[10px] text-slate-500">{title}</p><AnimatedCounter value={Number(value)} format={INR} className={`mt-1 block text-sm font-black ${tone}`} /></div>)}</div>
                <article className="rounded-2xl border border-slate-200 bg-white p-4 dark:border-slate-700 dark:bg-[#111827]"><h3 className="text-sm font-bold">Financial Performance</h3><div className="mt-3 h-64 overflow-x-auto [scrollbar-width:thin]">{financeChart.length ? <div className="h-full" style={{ minWidth: Math.max(320, financeChart.length * 72) }}><ResponsiveContainer width="100%" height="100%"><BarChart data={financeChart}><CartesianGrid strokeDasharray="3 3" /><XAxis dataKey="label" tick={{ fontSize: 10 }} /><YAxis tick={{ fontSize: 10 }} /><Tooltip formatter={(v) => INR(Number(v))} /><Legend wrapperStyle={{ fontSize: 11 }} /><Bar dataKey="revenue" name="Revenue" fill="#047857" /><Bar dataKey="expenses" name="Expenses" fill="#f97316" /><Bar dataKey="net" name="Net Income" fill="#2563eb" /></BarChart></ResponsiveContainer></div> : <EmptyChart />}</div></article>
                <article className="rounded-2xl border border-slate-200 bg-white p-4 dark:border-slate-700 dark:bg-[#111827]"><h3 className="text-sm font-bold">Revenue Distribution</h3>{revenue > 0 && revenue >= expenses ? <><div className="relative h-56"><ResponsiveContainer width="100%" height="100%"><PieChart><Pie data={[{ name: 'Net Income', value: Math.max(0, netIncome) }, { name: 'Expenses', value: expenses }]} dataKey="value" innerRadius={58} outerRadius={82} isAnimationActive><Cell fill="#047857" /><Cell fill="#f97316" /></Pie><Tooltip formatter={(v) => INR(Number(v))} /></PieChart></ResponsiveContainer><div className="pointer-events-none absolute inset-0 grid place-items-center text-center"><p className="text-xl font-black">{((netIncome / revenue) * 100).toFixed(1)}%</p></div></div><div className="grid grid-cols-2 gap-2 text-xs"><div className="rounded-xl bg-emerald-50 p-3"><p className="text-slate-500">Net income</p><b>{INR(netIncome)}</b></div><div className="rounded-xl bg-orange-50 p-3"><p className="text-slate-500">Expenses</p><b>{INR(expenses)}</b></div></div></> : <div className="mt-3 rounded-xl bg-red-50 p-4 text-sm text-red-700">{expenses > revenue ? `Financial loss: ${INR(revenue - expenses)}` : 'Revenue distribution is not available.'}</div>}</article>
              </>}

              {section === 'EXPENSES' && <>
                <div className="grid grid-cols-2 gap-2"><div className="rounded-xl border p-3 dark:border-slate-700"><p className="text-[10px] text-slate-500">Total Expenses</p><b>{INR(expenses)}</b></div><div className="rounded-xl border p-3 dark:border-slate-700"><p className="text-[10px] text-slate-500">Recorded Categories</p><b>{expenseCategories.filter((x) => x.amountPaise > 0).length}</b></div></div>
                <article className="rounded-2xl border border-slate-200 bg-white p-4 dark:border-slate-700 dark:bg-[#111827]"><h3 className="text-sm font-bold">Expenses by Category</h3><div className="mt-3 h-64 overflow-x-auto [scrollbar-width:thin]">{expenseCategories.length ? <div className="h-full" style={{ minWidth: Math.max(320, expenseCategories.length * 90) }}><ResponsiveContainer width="100%" height="100%"><BarChart data={expenseCategories.map((x) => ({ name: x.name, amount: x.amountPaise / 100 }))}><CartesianGrid strokeDasharray="3 3" /><XAxis dataKey="name" tick={{ fontSize: 10 }} /><YAxis /><Tooltip formatter={(v) => INR(Number(v))} /><Bar dataKey="amount" name="Expense" fill="#f97316" /></BarChart></ResponsiveContainer></div> : <EmptyChart />}</div></article>
                <article className="rounded-2xl border border-slate-200 bg-white p-4 dark:border-slate-700 dark:bg-[#111827]"><h3 className="text-sm font-bold">Expense Distribution</h3>{expenseCategories.some((x) => x.amountPaise > 0) ? <><div className="relative h-56"><ResponsiveContainer width="100%" height="100%"><PieChart><Pie data={expenseCategories.filter((x) => x.amountPaise > 0).map((x) => ({ name: x.name, value: x.amountPaise / 100 }))} dataKey="value" innerRadius={58} outerRadius={82} isAnimationActive>{expenseCategories.filter((x) => x.amountPaise > 0).map((x, i) => <Cell key={x.categoryId} fill={['#047857','#f97316','#2563eb','#7c3aed','#eab308','#0891b2','#64748b'][i % 7]} />)}</Pie><Tooltip formatter={(v) => INR(Number(v))} /></PieChart></ResponsiveContainer><div className="pointer-events-none absolute inset-0 grid place-items-center"><b>{INR(expenses)}</b></div></div><div className="space-y-2">{expenseCategories.filter((x) => showZero || x.amountPaise > 0).map((x) => { const amount = x.amountPaise / 100; const pct = expenses ? amount / expenses * 100 : 0; return <div key={x.categoryId}><div className="mb-1 flex justify-between text-xs"><b>{x.name}</b><span>{INR(amount)} · {pct.toFixed(1)}%</span></div><div className="h-2 overflow-hidden rounded-full bg-slate-100"><div className="h-full rounded-full bg-emerald-600" style={{ width: `${pct}%` }} /></div></div>; })}</div>{expenseCategories.some((x) => x.amountPaise === 0) && <button type="button" onClick={() => setShowZero(!showZero)} className="mt-3 text-xs font-bold text-emerald-700">{showZero ? 'Hide zero-expense categories' : 'Show zero-expense categories'}</button>}</> : <EmptyChart />}</article>
              </>}
              {section === 'RENT' && <>
                <div className="grid grid-cols-2 gap-2 sm:grid-cols-3">
                  {[['Expected Rent', rentSummary?.expected_rent || 0, 'currency'],['Actual Rent Received',rentSummary?.cash_received || 0,'currency'],['Rent Allocated',rentSummary?.allocated_rent || 0,'currency'],['Outstanding Rent',rentSummary?.outstanding_rent || 0,'currency'],['Collection Efficiency',collectionEfficiency,'percent']].map(([title,value,kind]) => <div key={String(title)} className="rounded-xl border border-slate-200 p-3 dark:border-slate-700 dark:bg-[#111827]"><p className="text-[10px] text-slate-500">{title}</p><b>{kind === 'percent' ? (value == null ? 'Not Available' : `${Number(value).toFixed(1)}%`) : INR(Number(value))}</b></div>)}
                </div>
                <article className="rounded-2xl border border-slate-200 bg-white p-4 dark:border-slate-700 dark:bg-[#111827]"><h3 className="text-sm font-bold">Rent Financial Overview</h3><div className="mt-3 h-64">{rentSummary ? <ResponsiveContainer width="100%" height="100%"><BarChart data={[{name:'Selected period',expected:rentSummary.expected_rent,received:rentSummary.cash_received,outstanding:rentSummary.outstanding_rent}]}><CartesianGrid strokeDasharray="3 3" /><XAxis dataKey="name" /><YAxis /><Tooltip formatter={(v)=>INR(Number(v))}/><Legend /><Bar dataKey="expected" name="Expected" fill="#94a3b8"/><Bar dataKey="received" name="Actual received" fill="#047857"/><Bar dataKey="outstanding" name="Outstanding" fill="#dc2626"/></BarChart></ResponsiveContainer> : <EmptyChart />}</div></article>
                <article className="rounded-2xl border border-slate-200 bg-white p-4 dark:border-slate-700 dark:bg-[#111827]"><h3 className="text-sm font-bold">Payment Status Distribution</h3>{rentStatus.length ? <><div className="relative h-56"><ResponsiveContainer width="100%" height="100%"><PieChart><Pie data={rentStatus} dataKey="value" innerRadius={58} outerRadius={82} isAnimationActive>{rentStatus.map((x)=> <Cell key={x.name} fill={x.color}/>)}</Pie><Tooltip /></PieChart></ResponsiveContainer><div className="pointer-events-none absolute inset-0 grid place-items-center text-center"><b>{rentStatus.reduce((n,x)=>n+x.value,0)}</b></div></div><div className="grid grid-cols-2 gap-2 text-xs">{rentStatus.map((x)=>{const total=rentStatus.reduce((n,r)=>n+r.value,0);return <div key={x.name} className="rounded-xl bg-slate-50 p-3"><p className="text-slate-500">{x.name}</p><b>{x.value} · {(total?x.value/total*100:0).toFixed(1)}%</b></div>;})}</div></> : <EmptyChart />}</article>
              </>}

              {section === 'TENANTS' && <>
                <div className="grid grid-cols-3 gap-2">{[['New Joinings',movement.joinings,'text-emerald-700'],['Checkouts',movement.checkouts,'text-orange-700'],['Active Stays',movement.active,'text-sky-700']].map(([title,value,tone])=><div key={String(title)} className="rounded-xl border p-3 text-center dark:border-slate-700"><p className="text-[10px] text-slate-500">{title}</p><AnimatedCounter value={Number(value)} format={(v)=>v.toLocaleString('en-IN')} className={`text-lg font-black ${tone}`} /></div>)}</div>
                <article className="rounded-2xl border border-slate-200 bg-white p-4 dark:border-slate-700 dark:bg-[#111827]"><h3 className="text-sm font-bold">Tenant Movement</h3><div className="mt-3 h-64">{movementChart.length?<ResponsiveContainer width="100%" height="100%"><BarChart data={movementChart}><CartesianGrid strokeDasharray="3 3"/><XAxis dataKey="label"/><YAxis allowDecimals={false}/><Tooltip/><Legend/><Bar dataKey="joinings" name="New Joinings" fill="#047857"/><Bar dataKey="checkouts" name="Checkouts" fill="#f97316"/></BarChart></ResponsiveContainer>:<EmptyChart/>}</div></article>
                <article className="rounded-2xl border border-slate-200 bg-white p-4 dark:border-slate-700 dark:bg-[#111827]"><h3 className="text-sm font-bold">Tenant Movement Distribution</h3><div className="relative h-56"><ResponsiveContainer width="100%" height="100%"><PieChart><Pie data={[{name:'Joinings',value:movement.joinings},{name:'Checkouts',value:movement.checkouts}].filter((x)=>x.value>0)} dataKey="value" innerRadius={58} outerRadius={82} isAnimationActive><Cell fill="#047857"/><Cell fill="#f97316"/></Pie><Tooltip/></PieChart></ResponsiveContainer><div className="pointer-events-none absolute inset-0 grid place-items-center"><b>{movement.joinings+movement.checkouts} events</b></div></div></article>
              </>}

              {section === 'OCCUPANCY' && <>
                <div className="rounded-xl border border-slate-200 bg-slate-50 px-3 py-2 text-[10px] font-bold text-slate-600 dark:border-slate-700 dark:bg-slate-900">Current Inventory Snapshot</div>
                <div className="grid grid-cols-3 gap-2">{[['Total Beds',inventory?.totalBeds||0],['Occupied',inventory?.occupiedBeds||0],['Available',inventory?.availableBeds||0]].map(([title,value])=><div key={String(title)} className="rounded-xl border p-3 text-center dark:border-slate-700"><p className="text-[10px] text-slate-500">{title}</p><b className="text-lg">{value}</b></div>)}</div>
                <article className="rounded-2xl border border-slate-200 bg-white p-4 dark:border-slate-700 dark:bg-[#111827]"><h3 className="text-sm font-bold">Bed Availability</h3><div className="mt-3 h-64"><ResponsiveContainer width="100%" height="100%"><BarChart data={[{name:'Inventory',occupied:inventory?.occupiedBeds||0,available:inventory?.availableBeds||0,maintenance:inventory?.maintenanceBeds||0,inactive:inventory?.inactiveBeds||0}]}><CartesianGrid strokeDasharray="3 3"/><XAxis dataKey="name"/><YAxis allowDecimals={false}/><Tooltip/><Legend/><Bar dataKey="occupied" name="Occupied" fill="#047857"/><Bar dataKey="available" name="Available" fill="#60a5fa"/><Bar dataKey="maintenance" name="Maintenance" fill="#f97316"/><Bar dataKey="inactive" name="Inactive" fill="#94a3b8"/></BarChart></ResponsiveContainer></div></article>
                <article className="rounded-2xl border border-slate-200 bg-white p-4 dark:border-slate-700 dark:bg-[#111827]"><h3 className="text-sm font-bold">Occupancy Distribution</h3>{occupancyData.length?<><div className="relative h-56"><ResponsiveContainer width="100%" height="100%"><PieChart><Pie data={occupancyData} dataKey="value" innerRadius={58} outerRadius={82} isAnimationActive>{occupancyData.map((x)=><Cell key={x.name} fill={x.color}/>)}</Pie><Tooltip/></PieChart></ResponsiveContainer><div className="pointer-events-none absolute inset-0 grid place-items-center text-center"><AnimatedCounter value={occupancy} format={(v)=>`${v.toFixed(1)}%`} className="text-xl font-black"/></div></div><div className="grid grid-cols-2 gap-2 text-xs">{[['Floors',inventory?.totalFloors||0],['Rooms',inventory?.totalRooms||0],['Beds',inventory?.totalBeds||0],['Occupied',inventory?.occupiedBeds||0],['Available',inventory?.availableBeds||0],['Maintenance',inventory?.maintenanceBeds||0],['Inactive',inventory?.inactiveBeds||0],['Vacancy',`${(100-occupancy).toFixed(1)}%`]].map(([label,value])=><div key={String(label)} className="rounded-xl bg-slate-50 p-3"><p className="text-slate-500">{label}</p><b>{value}</b></div>)}</div></>:<EmptyChart/>}</article>
              </>}

              {section === 'PROPERTY' && <>
                <div className="grid grid-cols-3 gap-2"><div className="rounded-xl border p-3 text-center"><p className="text-[10px] text-slate-500">Properties</p><b>{properties.length}</b></div><div className="rounded-xl border p-3 text-center"><p className="text-[10px] text-slate-500">Total Beds</p><b>{inventory?.totalBeds||0}</b></div><div className="rounded-xl border p-3 text-center"><p className="text-[10px] text-slate-500">Active Stays</p><b>{propertyAnalytics.reduce((n,x)=>n+x.activeTenants,0)}</b></div></div>
                <article className="rounded-2xl border border-slate-200 bg-white p-4 dark:border-slate-700 dark:bg-[#111827]"><h3 className="text-sm font-bold">Property-wise Financial Performance</h3><div className="mt-3 h-64 overflow-x-auto [scrollbar-width:thin]">{propertyAnalytics.length?<div className="h-full" style={{minWidth:Math.max(320,propertyAnalytics.length*150)}}><ResponsiveContainer width="100%" height="100%"><BarChart data={propertyAnalytics.map((x)=>({name:x.property.propertyName||'Unnamed',revenue:x.revenue,expenses:x.expenses,net:x.netIncome}))}><CartesianGrid strokeDasharray="3 3"/><XAxis dataKey="name" tick={{fontSize:10}}/><YAxis/><Tooltip formatter={(v)=>INR(Number(v))}/><Legend/><Bar dataKey="revenue" name="Revenue" fill="#047857"/><Bar dataKey="expenses" name="Expenses" fill="#f97316"/><Bar dataKey="net" name="Net Income" fill="#2563eb"/></BarChart></ResponsiveContainer></div>:<EmptyChart/>}</div></article>
                <article className="rounded-2xl border border-slate-200 bg-white p-4 dark:border-slate-700 dark:bg-[#111827]"><h3 className="text-sm font-bold">Property Revenue Distribution</h3>{propertyRevenue.length?<><div className="relative h-56"><ResponsiveContainer width="100%" height="100%"><PieChart><Pie data={propertyRevenue} dataKey="value" innerRadius={58} outerRadius={82} isAnimationActive>{propertyRevenue.map((x,i)=><Cell key={x.name} fill={['#047857','#2563eb','#f97316','#7c3aed','#0891b2'][i%5]}/>)}</Pie><Tooltip formatter={(v)=>INR(Number(v))}/></PieChart></ResponsiveContainer><div className="pointer-events-none absolute inset-0 grid place-items-center"><b>{INR(propertyRevenue.reduce((n,x)=>n+x.value,0))}</b></div></div><div className="space-y-2">{propertyRevenue.map((x)=>{const total=propertyRevenue.reduce((n,r)=>n+r.value,0);return <div key={x.name} className="flex justify-between text-xs"><span>{x.name}</span><b>{INR(x.value)} · {(total?x.value/total*100:0).toFixed(1)}%</b></div>;})}</div></>:<EmptyChart message="No revenue exists for this period."/>}</article>
                <div className="space-y-3">{propertyAnalytics.map((x)=><details key={x.property.id} className="rounded-2xl border border-slate-200 bg-white p-4 dark:border-slate-700 dark:bg-[#111827]"><summary className="flex cursor-pointer items-center gap-3 list-none"><div className="h-12 w-12 overflow-hidden rounded-xl bg-slate-100">{x.photoUrl?<img src={x.photoUrl} alt={x.property.propertyName||'Property'} className="h-full w-full object-cover"/>:<div className="grid h-full place-items-center"><Building2 className="h-5 w-5 text-slate-400"/></div>}</div><div className="flex-1"><p className="text-sm font-bold">{x.property.propertyName||'Unnamed Property'}</p><p className="text-[10px] text-slate-500">{x.property.propertyCode}</p></div><ChevronDown className="h-4 w-4"/></summary><div className="mt-3 grid grid-cols-2 gap-2 text-xs">{[['Floors',x.inventory.totalFloors],['Rooms',x.inventory.totalRooms],['Beds',x.inventory.totalBeds],['Occupied',x.inventory.occupiedBeds],['Available',x.inventory.availableBeds],['Maintenance',x.inventory.maintenanceBeds],['Active Stays',x.activeTenants],['Revenue',INR(x.revenue)],['Expenses',INR(x.expenses)],['Net Income',INR(x.netIncome)],['Outstanding',INR(x.outstanding)]].map(([label,value])=><div key={String(label)} className="rounded-xl bg-slate-50 p-3"><p className="text-slate-500">{label}</p><b>{value}</b></div>)}</div></details>)}</div>
              </>}

              {section === 'RENT' ? <DetailTable title="Detailed Rent Collection Report" subtitle="View detailed records" columns={['Stay','Tenant','Property','State','Paid','Outstanding','Due']} rows={rentCards.map((x)=>[x.stay_id,x.tenant_name,properties.find((p)=>p.id===x.property_id)?.propertyName||x.property_id,x.payment_state,INR(x.period_paid),INR(x.period_outstanding),x.original_due_date||'—'])}/> :
               section === 'EXPENSES' ? <DetailTable title="Detailed Expense Report" subtitle="View detailed records" columns={['Date','Category','Title','Vendor','Amount']} rows={expenseRecords.map((x)=>[x.expenseDate,x.categoryName,x.title,x.vendor||'—',INR(x.amountPaise/100)])}/> :
               section === 'TENANTS' ? <DetailTable title="Detailed Tenant Report" subtitle="View detailed records" columns={['Stay','Tenant','Property','Joining','Status','Ended']} rows={rentCards.map((x)=>[x.stay_id,x.tenant_name,properties.find((p)=>p.id===x.property_id)?.propertyName||x.property_id,x.joining_date,x.stay_status,x.ended_at?.slice(0,10)||'—'])}/> :
               section === 'OCCUPANCY' ? <DetailTable title="Detailed Occupancy Report" subtitle="View detailed records" columns={['Property','Floors','Rooms','Beds','Occupied','Available','Maintenance','Inactive','Occupancy']} rows={propertyAnalytics.map((x)=>[x.property.propertyName||'Unnamed',x.inventory.totalFloors,x.inventory.totalRooms,x.inventory.totalBeds,x.inventory.occupiedBeds,x.inventory.availableBeds,x.inventory.maintenanceBeds,x.inventory.inactiveBeds,`${x.inventory.occupancyPercent.toFixed(1)}%`])}/> :
               section === 'PROPERTY' ? <DetailTable title="Detailed Property Performance Report" subtitle="View detailed records" columns={['Property','Code','Revenue','Expenses','Net','Occupied','Available','Active','Outstanding']} rows={propertyAnalytics.map((x)=>[x.property.propertyName||'Unnamed',x.property.propertyCode,INR(x.revenue),INR(x.expenses),INR(x.netIncome),x.inventory.occupiedBeds,x.inventory.availableBeds,x.activeTenants,INR(x.outstanding)])}/> :
               <DetailTable title="Detailed Financial Report" subtitle="View detailed records" columns={['Period','Revenue','Expenses','Net Income']} rows={financeChart.map((x)=>[x.label,INR(x.revenue),INR(x.expenses),INR(x.net)])}/>}

              <button type="button" onClick={exportReport} className="flex min-h-11 w-full items-center justify-center gap-2 rounded-xl bg-[#047857] px-4 text-sm font-bold text-white"><Download className="h-4 w-4" />Download Report</button>
            </div>
          </>
        )}
      </div>
    </div>
  );
};
