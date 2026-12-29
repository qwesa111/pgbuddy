import React, { useEffect, useMemo, useRef, useState } from 'react';
import { useNavigate, useSearchParams } from 'react-router-dom';
import {
  CalendarDays, Camera, CheckCircle2, ChevronLeft, ChevronRight, Clock3, Download,
  Eye, History, Search, Settings2, Upload, Wallet, Filter, X, LayoutGrid, Table2,
  CircleCheck, CircleAlert, Layers3, Landmark, CreditCard, Banknote, ReceiptText,
  Building2, MoreVertical, Pencil, Copy, Users, Flag, CircleDashed,
} from 'lucide-react';
import { createPortal } from 'react-dom';
import { Skeleton, SplitBlurText } from '../../components/ui/AnimationAndSkeleton';
import { CurrentRentDisplay } from '../../components/ui/CurrentRentDisplay';
import { useOwnerDashboard } from '../../pages/owner/useOwnerDashboard';
import { exportRowsToCsv, formatINR } from '../../utils/formatters';
import {
  BillingSettings, PaymentHistoryPage as PaymentHistoryResponse, PaymentHistoryV2Row, PaymentMethod, RentCardV2, RentSummaryV2, RentFilterFacets,
  commenceBilling, generateEligibleInvoices, getBillingSettings,
  paymentHistoryV2, previewPayment, previewBillingAgreement, receiptDetailsV2,
  recordPayment, rentCardsV2, rentSummaryV2, saveBillingSettings,
  preparePaymentProof, uploadPaymentProof, cleanupPaymentProof, rentTenantDetails,
} from './rentApi';
import { TenantAvatar } from './TenantAvatar';
import { PaymentProofCamera } from './PaymentProofCamera';
import { downloadPaymentReceipt, PaymentCorrectionDialog, PaymentDetailsDialog } from './PaymentHistoryDialogs';
import { useFinanceActionPage } from './useFinanceActionPage';
import './RentManagementPage.css';
import { primaryRentStatus, rentDeadlineText, rentDate } from './rentPresentation';

const RentTenantDetailsOverlay = React.lazy(() =>
  import('./RentTenantDetailsPage').then((module) => ({ default: module.RentTenantDetailsPage })),
);

type PaymentProofOperation = {
  file: File;
  filename: string;
  bytes: number;
  requestKey: string;
  mediaId: string | null;
  status: 'uploading' | 'verifying' | 'failed' | 'verified';
  progress: number;
};

const indianDate = () => new Intl.DateTimeFormat('en-CA', {
  timeZone: 'Asia/Kolkata', year: 'numeric', month: '2-digit', day: '2-digit',
}).format(new Date());

const monthLabel = (month: string) => {
  const [year, monthNumber] = month.split('-').map(Number);
  if (!year || !monthNumber) return month;
  return new Intl.DateTimeFormat('en-IN', { month: 'short', year: 'numeric' })
    .format(new Date(Date.UTC(year, monthNumber - 1, 1)));
};

const dateLabel = (value: string | null | undefined) => {
  if (!value) return 'Not available';
  const date = new Date(`${value.slice(0, 10)}T12:00:00`);
  return Number.isNaN(date.getTime()) ? value : date.toLocaleDateString('en-IN', {
    day: '2-digit', month: 'short', year: 'numeric',
  });
};

const monthRange = (month: string) => {
  const [year, monthNumber] = month.split('-').map(Number);
  return {
    start: `${month}-01`,
    end: new Date(Date.UTC(year, monthNumber, 1)).toISOString().slice(0, 10),
  };
};

export function RentManagementPage({ historyOnly = false }: { historyOnly?: boolean } = {}) {
  const dashboard = useOwnerDashboard(true, historyOnly);
  const navigate = useNavigate();
  const [params, setParams] = useSearchParams();
  const propertyId = dashboard.selected?.id;
  const [month, setMonth] = useState(() => /^\d{4}-(0[1-9]|1[0-2])$/.test(params.get('month') || '') ? params.get('month')! : indianDate().slice(0, 7));
  const range = useMemo(() => monthRange(month), [month]);
  const [tab, setTab] = useState<'collection' | 'history'>(() => historyOnly || params.get('tab') === 'history' ? 'history' : 'collection');
  const [summary, setSummary] = useState<RentSummaryV2 | null>(null);
  const [cards, setCards] = useState<RentCardV2[]>([]);
  const [rentFacets, setRentFacets] = useState<RentFilterFacets>({ floors: [], rooms: [] });
  const [totalCards, setTotalCards] = useState(0);
  const [loadingMore, setLoadingMore] = useState(false);
  const loadingMoreRef = useRef(false);
  const listQueryKeyRef = useRef('');
  const [historyData, setHistoryData] = useState<PaymentHistoryResponse | null>(null);
  const [historyLoading, setHistoryLoading] = useState(false);
  const [historyOffset, setHistoryOffset] = useState(0);
  const [historySearch, setHistorySearch] = useState('');
  const [historyDatePreset, setHistoryDatePreset] = useState<'TODAY' | 'THIS_MONTH' | 'LAST_MONTH' | 'ALL' | 'CUSTOM'>(historyOnly ? 'ALL' : 'THIS_MONTH');
  const [historyCustomFrom, setHistoryCustomFrom] = useState('');
  const [historyCustomThrough, setHistoryCustomThrough] = useState('');
  const [historyStatus, setHistoryStatus] = useState<'ALL' | 'CURRENT' | 'HISTORICAL'>('ALL');
  const [historyCorrection, setHistoryCorrection] = useState<'ALL' | 'ORIGINAL' | 'CORRECTED'>('ALL');
  const [historyFloorId, setHistoryFloorId] = useState('');
  const [historyRoomId, setHistoryRoomId] = useState('');
  const [search, setSearch] = useState('');
  const [status, setStatus] = useState('ALL');
  const [stayType, setStayType] = useState('');
  const [floorId, setFloorId] = useState('');
  const [roomId, setRoomId] = useState('');
  const [billingModel, setBillingModel] = useState('');
  const [dueStart, setDueStart] = useState('');
  const [dueEnd, setDueEnd] = useState('');
  const [historyMethod, setHistoryMethod] = useState<PaymentMethod | 'ALL'>('ALL');
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState('');
  const [notice, setNotice] = useState('');
  const [settingsOpen, setSettingsOpen] = useState(false);
  const [filtersOpen, setFiltersOpen] = useState(false);
  const [settings, setSettings] = useState<BillingSettings | null>(null);
  const [collect, setCollect] = useState<RentCardV2 | null>(null);
  const [detailsSelection, setDetailsSelection] = useState<{ stayId: string; propertyId: string; period: string } | null>(null);
  const [billingStart, setBillingStart] = useState<RentCardV2 | null>(null);
  const [success, setSuccess] = useState<{ paymentId: string; receiptNumber: string; amount: number; remainingBalance: number; tenantName: string } | null>(null);
  const [paymentDetails, setPaymentDetails] = useState<{ payment?: PaymentHistoryV2Row; paymentId?: string; view: 'details' | 'receipt'; focusHistory?: boolean } | null>(null);
  const [paymentToCorrect, setPaymentToCorrect] = useState<PaymentHistoryV2Row | null>(null);
  const [paymentActionMenu, setPaymentActionMenu] = useState<{
    payment: PaymentHistoryV2Row;
    top: number;
    left: number;
  } | null>(null);
  const paymentActionMenuRef = useRef<HTMLDivElement>(null);
  const paymentActionTriggerRef = useRef<HTMLButtonElement>(null);
  const [refresh, setRefresh] = useState(0);
  const [rentView, setRentView] = useState<'cards' | 'table'>('cards');
  const [historyView, setHistoryView] = useState<'cards' | 'table'>('cards');
  const [rentPage, setRentPage] = useState(0);
  const [historyPage, setHistoryPage] = useState(0);
  const historyRows = historyData?.items || [];
  useEffect(() => {
    if (!paymentActionMenu) return;
    paymentActionMenuRef.current?.querySelector<HTMLButtonElement>('button')?.focus();
    const closeOnOutsideClick = (event: PointerEvent) => {
      const target = event.target;
      if (!(target instanceof Node)) return;
      if (paymentActionMenuRef.current?.contains(target) || paymentActionTriggerRef.current?.contains(target)) return;
      setPaymentActionMenu(null);
    };
    const closeOnKey = (event: KeyboardEvent) => {
      if (event.key === 'Escape') {
        setPaymentActionMenu(null);
        paymentActionTriggerRef.current?.focus();
      }
    };
    const closeOnViewportChange = () => setPaymentActionMenu(null);
    document.addEventListener('pointerdown', closeOnOutsideClick);
    document.addEventListener('keydown', closeOnKey);
    window.addEventListener('resize', closeOnViewportChange);
    window.addEventListener('scroll', closeOnViewportChange, true);
    return () => {
      document.removeEventListener('pointerdown', closeOnOutsideClick);
      document.removeEventListener('keydown', closeOnKey);
      window.removeEventListener('resize', closeOnViewportChange);
      window.removeEventListener('scroll', closeOnViewportChange, true);
    };
  }, [paymentActionMenu]);
  const noPaymentsRecorded = historyOnly && historyDatePreset === 'ALL' && !historySearch.trim() &&
    historyMethod === 'ALL' && historyStatus === 'ALL' && historyCorrection === 'ALL' &&
    !historyFloorId && !historyRoomId && historyData?.total === 0;
  const historyDates = useMemo(() => {
    const today = indianDate();
    if (historyDatePreset === 'ALL') return { from: null, through: null };
    if (historyDatePreset === 'TODAY') {
      if (month === today.slice(0, 7)) return { from: today, through: today };
      const [year, monthNumber] = month.split('-').map(Number);
      const selectedDay = new Date(Date.UTC(year, monthNumber, 0)).toISOString().slice(0, 10);
      return { from: selectedDay, through: selectedDay };
    }
    if (historyDatePreset === 'CUSTOM') return { from: historyCustomFrom || null, through: historyCustomThrough || null };
    const [year, monthNumber] = month.split('-').map(Number);
    if (historyDatePreset === 'LAST_MONTH') {
      const start = new Date(Date.UTC(year, monthNumber - 2, 1)).toISOString().slice(0, 10);
      const through = new Date(Date.UTC(year, monthNumber - 1, 0)).toISOString().slice(0, 10);
      return { from: start, through };
    }
    const from = `${month}-01`;
    const through = new Date(Date.UTC(year, monthNumber, 0)).toISOString().slice(0, 10);
    return { from, through };
  }, [historyDatePreset, historyCustomFrom, historyCustomThrough, month, refresh]);
  const historyQueryKey = JSON.stringify([
    propertyId, tab, refresh, historyDates.from, historyDates.through, historySearch, historyMethod,
    historyStatus, historyCorrection, historyFloorId, historyRoomId,
  ]);
  const historyQueryKeyRef = useRef('');
  const includeEnded = month < indianDate().slice(0, 7);
  const listQueryKey = JSON.stringify([
    propertyId, range.start, range.end, search, status, stayType, floorId, roomId,
    billingModel, dueStart, dueEnd, includeEnded, refresh,
  ]);
  const roomOptions = rentFacets.rooms.filter(room => !floorId || room.floorId === floorId);

  useEffect(() => {
    setRentPage(0);
  }, [propertyId, range.start, range.end, search, status, stayType, floorId, roomId, billingModel, dueStart, dueEnd]);

  useEffect(() => {
    setHistoryPage(0);
  }, [propertyId, historyDates.from, historyDates.through, historySearch, historyMethod, historyStatus, historyCorrection, historyFloorId, historyRoomId]);

  useEffect(() => {
    listQueryKeyRef.current = listQueryKey;
  }, [listQueryKey]);

  useEffect(() => {
    historyQueryKeyRef.current = historyQueryKey;
  }, [historyQueryKey]);

  useEffect(() => {
    const now = Date.now();
    const istNow = now + (5.5 * 60 * 60 * 1000);
    const istDate = new Date(istNow);
    const nextIstMidnight = Date.UTC(istDate.getUTCFullYear(), istDate.getUTCMonth(), istDate.getUTCDate() + 1);
    const timer = window.setTimeout(() => setRefresh((value) => value + 1), Math.max(100, nextIstMidnight - istNow));
    return () => window.clearTimeout(timer);
  }, [refresh]);

  useEffect(() => {
    const refreshOnResume = () => setRefresh((value) => value + 1);
    const onVisibility = () => { if (document.visibilityState === 'visible') refreshOnResume(); };
    window.addEventListener('focus', refreshOnResume);
    window.addEventListener('tenant-allocation-updated', refreshOnResume);
    document.addEventListener('visibilitychange', onVisibility);
    return () => {
      window.removeEventListener('focus', refreshOnResume);
      window.removeEventListener('tenant-allocation-updated', refreshOnResume);
      document.removeEventListener('visibilitychange', onVisibility);
    };
  }, []);

  useEffect(() => {
    const selected = params.get('propertyId');
    if (selected) dashboard.select(selected);
  }, [params, dashboard.select]);

  useEffect(() => {
    setTab(historyOnly || params.get('tab') === 'history' ? 'history' : 'collection');
  }, [historyOnly, params]);

  useEffect(() => {
    if (historyOnly) {
      setLoading(false);
      return;
    }
    if (!propertyId) return;
    let active = true;
    setLoading(true);
    setSummary(null);
    setCards([]);
    setError('');
    const includeEnded = month < indianDate().slice(0, 7);
    const timer = window.setTimeout(() => {
      Promise.all([
        rentSummaryV2(propertyId, range.start, range.end, includeEnded),
        rentCardsV2(propertyId, range.start, range.end, search, status, {
          limit: 10, offset: rentPage * 10, includeEnded,
          stayType: stayType || null, floorId: floorId || null,
          roomId: roomId || null, billingModel: billingModel || null,
          dueStart: dueStart || null, dueEnd: dueEnd || null,
        }),
      ]).then(([summaryResult, cardsResult]) => {
        if (!active) return;
        setSummary(summaryResult);
        setCards(cardsResult.items);
        setRentFacets(cardsResult.facets ?? { floors: [], rooms: [] });
        setTotalCards(cardsResult.total);
        setRentPage((current) => Math.min(current, Math.max(0, Math.ceil(cardsResult.total / 10) - 1)));
      }).catch((reason: unknown) => {
        if (active) setError(reason instanceof Error ? reason.message : 'Rent records could not be loaded.');
      }).finally(() => {
        if (active) setLoading(false);
      });
    }, search ? 350 : 0);
    return () => {
      active = false;
      window.clearTimeout(timer);
    };
  }, [historyOnly, propertyId, range.start, range.end, search, status, stayType, floorId, roomId, billingModel, dueStart, dueEnd, month, rentPage, refresh, dashboard.select]);

  useEffect(() => {
    if (!propertyId || tab !== 'history') return;
    let active = true;
    setHistoryLoading(true);
    setHistoryData(null);
    setHistoryOffset(0);
    setError('');
    const timer = window.setTimeout(() => {
      void paymentHistoryV2(propertyId, {
        from: historyDates.from,
        through: historyDates.through,
        search: historySearch,
        method: historyMethod === 'ALL' ? null : historyMethod,
        status: historyStatus,
        correction: historyCorrection,
        floorId: historyFloorId || null,
        roomId: historyRoomId || null,
        limit: 10,
        offset: historyPage * 10,
      }).then((result) => {
        if (!active) return;
        setHistoryData(result);
        setHistoryOffset(historyPage * 10 + result.items.length);
        setHistoryPage((current) => Math.min(current, Math.max(0, Math.ceil(result.total / 10) - 1)));
      }).catch((reason: unknown) => {
        if (active) setError(reason instanceof Error ? reason.message : 'Payment history could not be loaded.');
      }).finally(() => {
        if (active) setHistoryLoading(false);
      });
    }, historySearch ? 300 : 0);
    return () => {
      active = false;
      window.clearTimeout(timer);
    };
  }, [
    propertyId, tab, historyDates.from, historyDates.through, historySearch, historyMethod,
    historyStatus, historyCorrection, historyFloorId, historyRoomId, historyPage, refresh,
  ]);

  const selectProperty = (id: string) => {
    dashboard.select(id);
    setFloorId('');
    setRoomId('');
    setRentPage(0);
    const next = new URLSearchParams(params);
    next.set('propertyId', id);
    setParams(next);
  };

  const selectTab = (nextTab: 'collection' | 'history') => {
    setTab(nextTab);
    const next = new URLSearchParams(params);
    if (nextTab === 'history') next.set('tab', 'history');
    else next.delete('tab');
    if (historyOnly && nextTab === 'collection') {
      next.set('month', month);
      if (propertyId) next.set('propertyId', propertyId);
      navigate(`/owner/finance?${next.toString()}`);
      return;
    }
    setParams(next);
  };

  const historyFilters = {
    from: historyDates.from,
    through: historyDates.through,
    search: historySearch,
    method: historyMethod === 'ALL' ? null : historyMethod,
    status: historyStatus,
    correction: historyCorrection,
    floorId: historyFloorId || null,
    roomId: historyRoomId || null,
  } as const;

  const loadMoreHistory = async () => {
    if (!propertyId || historyLoading || historyRows.length >= (historyData?.total || 0)) return;
    const requestKey = historyQueryKeyRef.current;
    setHistoryLoading(true);
    try {
      const result = await paymentHistoryV2(propertyId, { ...historyFilters, limit: 50, offset: historyOffset });
      if (requestKey !== historyQueryKeyRef.current) return;
      setHistoryData((current) => {
        if (!current) return result;
        const byId = new Map<string, PaymentHistoryV2Row>();
        current.items.forEach((item) => byId.set(item.id, item));
        result.items.forEach((item) => { if (!byId.has(item.id)) byId.set(item.id, item); });
        return { ...result, items: [...byId.values()] };
      });
      setHistoryOffset((current) => current + result.items.length);
    } catch (reason) {
      if (requestKey === historyQueryKeyRef.current) {
        setError(reason instanceof Error ? reason.message : 'More payment history could not be loaded.');
      }
    } finally {
      if (requestKey === historyQueryKeyRef.current) setHistoryLoading(false);
    }
  };

  const exportHistory = async () => {
    if (!propertyId) return;
    setHistoryLoading(true);
    setError('');
    try {
      const items: PaymentHistoryV2Row[] = [];
      let offset = 0;
      let total = historyData?.total || 0;
      do {
        const page = await paymentHistoryV2(propertyId, { ...historyFilters, limit: 100, offset });
        items.push(...page.items);
        total = page.total;
        offset += page.items.length;
        if (!page.items.length) break;
      } while (offset < total);
      exportRowsToCsv('pgbuddy-payment-history.csv', [
        'Tenant', 'Mobile', 'Property', 'Floor', 'Room', 'Bed', 'Receipt',
        'Amount', 'Method', 'Received Date', 'Status', 'Reference', 'Notes',
        'Recorded By', 'Recorded At', 'Last Edited By', 'Last Edited At',
      ], items.map((item) => [
        item.tenant_name, item.mobile, item.property_name, item.floor_name || '', item.room_number || '',
        item.bed_label || '', item.receipt_number, item.amount, item.method, item.received_date,
        item.correction_status, item.reference || '', item.notes || '', item.recorded_by_name || item.recorded_by,
        item.recorded_at, item.last_edited_by_name || item.last_edited_by || '', item.last_edited_at || '',
      ]));
    } catch (reason) {
      setError(reason instanceof Error ? reason.message : 'Payment history could not be exported.');
    } finally {
      setHistoryLoading(false);
    }
  };

  const loadMore = async () => {
    if (!propertyId || cards.length >= totalCards || loadingMoreRef.current) return;
    loadingMoreRef.current = true;
    setLoadingMore(true);
    const requestedQueryKey = listQueryKeyRef.current;
    try {
      const result = await rentCardsV2(propertyId, range.start, range.end, search, status, {
        limit: 50,
        offset: cards.length,
        includeEnded,
        stayType: stayType || null,
        floorId: floorId || null,
        roomId: roomId || null,
        billingModel: billingModel || null,
        dueStart: dueStart || null,
        dueEnd: dueEnd || null,
      });
      if (requestedQueryKey !== listQueryKeyRef.current) return;
      setCards((current) => {
        const byStay = new Map<string, RentCardV2>();
        current.forEach((card) => byStay.set(card.stay_id, card));
        result.items.forEach((card) => {
          if (!byStay.has(card.stay_id)) byStay.set(card.stay_id, card);
        });
        return [...byStay.values()];
      });
      setTotalCards(result.total);
    } catch (reason) {
      setError(reason instanceof Error ? reason.message : 'More tenants could not be loaded.');
    } finally {
      loadingMoreRef.current = false;
      setLoadingMore(false);
    }
  };

  const openSettings = async () => {
    if (!propertyId) return;
    setError('');
    try {
      setSettings(await getBillingSettings(propertyId));
      setSettingsOpen(true);
    } catch (reason) {
      setError(reason instanceof Error ? reason.message : 'Billing settings could not be loaded.');
    }
  };

  const saveSettings = async () => {
    if (!settings) return;
    setLoading(true);
    setError('');
    try {
      setSettings(await saveBillingSettings(settings));
      setSettingsOpen(false);
      setRefresh((value) => value + 1);
    } catch (reason) {
      setError(reason instanceof Error ? reason.message : 'Settings could not be saved.');
    } finally {
      setLoading(false);
    }
  };

  const generate = async () => {
    if (!propertyId) return;
    setLoading(true);
    setError('');
    try {
      await generateEligibleInvoices(propertyId, indianDate());
      setRefresh((value) => value + 1);
    } catch (reason) {
      setError(reason instanceof Error ? reason.message : 'Invoices could not be generated.');
    } finally {
      setLoading(false);
    }
  };

  const openCollect = async (card: RentCardV2) => {
    if (!propertyId) return;
    setError('');
    setNotice('');
    setLoading(true);
    try {
      let latest = (await rentTenantDetails(propertyId, card.stay_id, range.start, range.end)).card;
      setCards((current) => current.map((item) => item.stay_id === latest.stay_id ? latest : item));
      if (!latest.agreement_id) {
        setBillingStart(latest);
        return;
      }
      if (!latest.unpaid_invoice_ids.length && latest.total_outstanding <= 0 && latest.payment_state === 'PAID') {
        setNotice(`This tenant is paid${latest.next_billing_date ? `. Next billing date: ${latest.next_billing_date}` : ''}.`);
        return;
      }
      if (!latest.unpaid_invoice_ids.length || latest.total_outstanding <= 0) {
        await generateEligibleInvoices(propertyId, indianDate());
        const detail = await rentTenantDetails(propertyId, card.stay_id, range.start, range.end);
        latest = detail.card;
        setCards((current) => current.map((item) => item.stay_id === latest.stay_id ? latest : item));
        setRefresh((value) => value + 1);
      }
      if (latest.unpaid_invoice_ids.length && latest.total_outstanding > 0) {
        setCollect(latest);
      } else if (latest.payment_state === 'PAID') {
        setNotice(`This tenant is paid${latest.next_billing_date ? `. Next billing date: ${latest.next_billing_date}` : ''}.`);
      } else {
        const nextDate = latest.next_billing_date || latest.effective_date || latest.billing_start_date;
        setNotice(nextDate
          ? `There is no collectible invoice yet. The next eligible billing date is ${nextDate}.`
          : 'There is no collectible invoice for this tenant yet.');
      }
    } catch (reason) {
      setError(reason instanceof Error ? reason.message : 'Collectible invoices could not be prepared.');
    } finally {
      setLoading(false);
    }
  };

  const paymentActions = (payment: PaymentHistoryV2Row) => (
    <>
      <button type="button" onClick={() => setPaymentDetails({ payment, view: 'details' })} className="rounded-lg border px-3 py-2">View Details</button>
      <button type="button" onClick={() => setPaymentDetails({ payment, view: 'details', focusHistory: true })} className="rounded-lg border px-3 py-2">Edit History</button>
      <button type="button" onClick={() => setPaymentDetails({ payment, view: 'receipt' })} className="rounded-lg border px-3 py-2">View Receipt</button>
      {(payment.correction_status === 'RECORDED' || payment.correction_status === 'CORRECTED') &&
        <button type="button" onClick={() => setPaymentToCorrect(payment)} className="rounded-lg bg-[#047857] px-3 py-2 text-white">Edit Payment</button>}
    </>
  );

  const openPaymentActionMenu = (event: React.MouseEvent<HTMLButtonElement>, payment: PaymentHistoryV2Row) => {
    const rect = event.currentTarget.getBoundingClientRect();
    if (paymentActionMenu?.payment.id === payment.id) {
      setPaymentActionMenu(null);
      return;
    }
    const width = 196;
    const height = 196;
    const top = rect.bottom + height <= window.innerHeight - 8
      ? rect.bottom + 4
      : Math.max(8, rect.top - height - 4);
    const left = Math.max(8, Math.min(window.innerWidth - width - 8, rect.right - width));
    paymentActionTriggerRef.current = event.currentTarget;
    setPaymentActionMenu({ payment, top, left });
  };

  const selectPaymentAction = (action: 'details' | 'history' | 'receipt' | 'edit') => {
    if (!paymentActionMenu) return;
    const { payment } = paymentActionMenu;
    setPaymentActionMenu(null);
    if (action === 'details') setPaymentDetails({ payment, view: 'details' });
    if (action === 'history') setPaymentDetails({ payment, view: 'details', focusHistory: true });
    if (action === 'receipt') setPaymentDetails({ payment, view: 'receipt' });
    if (action === 'edit') setPaymentToCorrect(payment);
  };

  if (!propertyId && !historyOnly) {
    if (dashboard.loading) return <div className="p-4" role="status" aria-label="Loading properties"><Skeleton className="h-16 w-full" /></div>;
    if (dashboard.error) return <div role="alert" className="p-4">{dashboard.error}<button onClick={dashboard.retry}>Retry</button></div>;
    return <div className="p-4 text-sm text-[#64748B]">Add and approve a property to manage rent.</div>;
  }

  return (
    <div className="rent-finance-page min-h-full bg-[#F8FAFC] dark:bg-[#0B1220] p-3 pb-24 sm:p-5 sm:pb-24">
      <header className="rent-finance-header mb-3 flex items-center justify-between gap-3">
        <div className="flex items-center gap-2">
          <button aria-label="Back" onClick={() => navigate(-1)} className="rent-finance-back p-2"><ChevronLeft /></button>
          <div>
            <small>Finance</small><h1 className="text-xl font-bold"><Wallet size={22} /> {historyOnly || tab === 'history' ? 'Payment History' : 'Rent Collection'}</h1>
            <p>Collect rent, track payments and manage billing</p>
          </div>
        </div>
        <div className="flex items-center gap-1">
          {!historyOnly && <button type="button" aria-label="Billing settings" onClick={openSettings} className="rent-finance-header-icon"><Settings2 size={19} /></button>}
        </div>
      </header>

      <nav className="rent-finance-tabs mb-3" aria-label="Finance sections">
        <button type="button" onClick={() => selectTab('collection')} className={(!historyOnly && tab === 'collection') ? 'active' : ''}>
          <Wallet size={17} /> Rent Collection
        </button>
        <button type="button" onClick={() => selectTab('history')} className={(historyOnly || tab === 'history') ? 'active' : ''}>
          <History size={17} /> Payment History
        </button>
      </nav>

      <div className="rent-finance-select-row mb-3">
        {propertyId && <label>
          <Building2 size={17} />
          <span className="rent-property-label"><select value={propertyId} onChange={(event) => { if (event.target.value === '__next__') dashboard.setPage(page => page + 1); else if (event.target.value === '__previous__') dashboard.setPage(page => Math.max(0, page - 1)); else selectProperty(event.target.value); }} aria-label="Property">
            {dashboard.approved.map((property) => <option key={property.id} value={property.id}>{property.name}</option>)}
            {dashboard.page > 0 && <option value="__previous__">Previous properties</option>}
            {(dashboard.page + 1) * 20 < dashboard.total && <option value="__next__">More properties</option>}
          </select><small>{dashboard.selected?.code}</small></span>
          <ChevronRight size={16} className="rent-finance-select-chevron" />
        </label>}
        <label>
          <CalendarDays size={17} />
          <input type="month" value={month} onChange={(event) => { if (event.target.value) setMonth(event.target.value); setRentPage(0); }} aria-label="Month and year" />
          <ChevronRight size={16} className="rent-finance-select-chevron" />
        </label>
      </div>

      {error && <div role="alert" className="mb-3 flex flex-wrap items-center justify-between gap-2 rounded-xl border border-red-200 bg-red-50 p-3 text-sm text-red-700"><span>{error}</span><button type="button" onClick={() => setRefresh((value) => value + 1)} className="rounded-lg border border-red-300 px-3 py-1.5 font-semibold">Retry</button></div>}
      {notice && <div role="status" className="mb-3 rounded-xl border border-emerald-200 bg-emerald-50 p-3 text-sm text-emerald-900">{notice}</div>}
      {historyOnly && dashboard.loading && <div role="status" aria-label="Loading properties" className="mb-4 h-20 animate-pulse rounded-2xl bg-slate-200 dark:bg-slate-700" />}
      {historyOnly && dashboard.error && <div role="alert" className="mb-4 rounded-xl border border-red-200 bg-red-50 p-4 text-sm text-red-700">{dashboard.error}<button type="button" onClick={dashboard.retry} className="ml-3 underline">Retry</button></div>}
      {!propertyId && historyOnly && !dashboard.loading && !dashboard.error && <div role="status" className="mb-4 rounded-xl border bg-white p-4 text-sm text-[#64748B]">No properties with accessible financial history are available.</div>}
      {!historyOnly && tab === 'collection' && loading && <div className="rent-summary-loading" role="status" aria-label="Loading rent summary">
        <div className="rent-kpi-grid">{[0, 1, 2, 3].map(i => <Skeleton key={i} className="h-24 rounded-xl" />)}</div>
        <Skeleton className="h-20 rounded-xl" /><Skeleton className="h-20 rounded-xl" />
      </div>}
      {!historyOnly && tab === 'collection' && summary && !error && !loading && <>
        <section className="rent-kpi-grid" aria-label="Rent summary">
          {[
            { label: 'Issued Rent', value: formatINR(summary.expected_rent), tone: 'issued', icon: <ReceiptText size={18} /> },
            { label: 'Collected', value: formatINR(summary.allocated_rent), tone: 'collected', icon: <CircleCheck size={18} />, extra: `${summary.collection_percentage}%` },
            { label: 'Outstanding', value: formatINR(summary.outstanding_rent), tone: 'outstanding', icon: <Wallet size={18} /> },
            { label: 'Active Tenants', value: summary.active_tenant_count ?? '\u2014', tone: 'tenants', icon: <Users size={18} /> },
          ].map(item => <div className={`rent-kpi ${item.tone}`} key={item.label}><span>{item.icon}{item.label}</span><strong>{item.value}</strong>{item.extra && <small>{item.extra}</small>}</div>)}
        </section>
        {summary.status_contract_version !== 1 && <p role="status" className="rent-contract-notice">Payment status counts are temporarily unavailable. Please contact your administrator.</p>}
        <section className="rent-finance-status-grid" aria-label="Filter by primary payment status">
          {[
            ['PAID', 'Paid', summary.paid_tenant_count, <CircleCheck size={16} />],
            ['DUE', 'Due Soon', summary.due_soon_tenant_count, <Clock3 size={16} />],
            ['OVERDUE', 'Overdue', summary.overdue_tenant_count, <CircleAlert size={16} />],
            ['PARTIAL', 'Partial', summary.partial_tenant_count, <Layers3 size={16} />],
            ['UNPAID', 'Unpaid', summary.unpaid_tenant_count, <CircleDashed size={16} />],
          ].map(([key, label, count, icon]) => <button key={String(key)} type="button" aria-pressed={status === key} disabled={summary.status_contract_version !== 1} onClick={() => setStatus(status === key ? 'ALL' : String(key))} className={status === key ? 'active' : ''}>{icon}<strong>{summary.status_contract_version === 1 ? count ?? '\u2014' : '\u2014'}</strong><span>{label}</span></button>)}
        </section>
        <section className="rent-progress-card" aria-label="Collection progress">
          <div><strong>Collection Progress</strong><b>{summary.collection_percentage}%</b></div>
          <div className="rent-finance-progress" role="progressbar" aria-label="Rent collected" aria-valuemin={0} aria-valuemax={100} aria-valuenow={Math.min(100, Math.max(0, summary.collection_percentage))}><span style={{ width: `${Math.min(100, Math.max(0, summary.collection_percentage))}%` }} /></div>
          <p>{formatINR(summary.allocated_rent)} collected of {formatINR(summary.expected_rent)} issued</p>
        </section>
      </>}

      {!historyOnly && tab === 'collection' ? (
        <>
          <div className="rent-finance-search-row" data-rent-cards>
            <label className="rent-finance-search">
              <Search size={17} />
              <input value={search} onChange={(event) => setSearch(event.target.value)} aria-label="Search tenants by name, room or bed" placeholder="Search tenant (name, room, bed)..." />
            </label>
            <button type="button" aria-label="Open rent filters" onClick={() => setFiltersOpen(true)} className="rent-finance-icon-button">
              <Filter size={18} />
              {Boolean(stayType || floorId || roomId || billingModel || dueStart || dueEnd || status !== 'ALL') && <span>{[stayType, floorId, roomId, billingModel, dueStart, dueEnd, status !== 'ALL'].filter(Boolean).length}</span>}
            </button>
            <button type="button" aria-label={rentView === 'cards' ? 'Show table view' : 'Show card view'} onClick={() => setRentView(rentView === 'cards' ? 'table' : 'cards')} className="rent-finance-icon-button">
              {rentView === 'cards' ? <Table2 size={18} /> : <LayoutGrid size={18} />}
            </button>
          </div>
          {status !== 'ALL' && <button className="rent-clear-filter" onClick={() => setStatus('ALL')}><X size={14} /> Clear status filter</button>}
          {loading && (
            <div className={rentView === 'cards' ? 'rent-finance-card-list' : 'rent-finance-table-wrap'} role="status" aria-label="Loading rent records">
              {[0, 1, 2].map((item) => <div key={item} className="rent-finance-skeleton" />)}
            </div>
          )}
          {!loading && !error && cards.length === 0 && (
            <div className="rent-empty-state rounded-2xl border p-6 text-center">
              <Wallet className="mx-auto mb-2" />
              <p>{search ? 'No search results.' : status !== 'ALL' || stayType || floorId || roomId || billingModel || dueStart || dueEnd ? 'No tenants matching filters.' : summary?.active_tenant_count === 0 ? 'No active tenants.' : 'No invoices for the selected period.'}</p>
              <button onClick={generate} className="rent-generate-empty mt-3 rounded-xl px-4 py-2 text-white">Generate invoices</button>
            </div>
          )}
          {!loading && rentView === 'cards' && (
            <div className="rent-finance-card-list">
              {cards.map((card, index) => {
                const paid = primaryRentStatus(card) === 'PAID';
                const overdue = primaryRentStatus(card) === 'OVERDUE';
                const dueSoon = primaryRentStatus(card) === 'DUE';
                const statusClass = paid ? 'paid' : overdue ? 'overdue' : dueSoon ? 'due' : card.payment_state === 'PARTIAL' ? 'partial' : 'neutral';
                return (
                  <article key={card.stay_id} className={`rent-finance-tenant-card ${statusClass}`} style={{ '--rent-card-delay': `${Math.min(index, 9) * 45}ms` } as React.CSSProperties}>
                    <div className="rent-finance-tenant-heading">
                      <TenantAvatar mediaId={card.photo_media_id} name={card.tenant_name} />
                      <div className="rent-finance-tenant-name">
                        <strong>{card.tenant_name}</strong>
                        <p>Room {card.room_number || "\u2014"} &middot; Bed {card.bed_code || card.bed_label || "\u2014"}</p>
                      </div>
                      <span className={`rent-finance-status ${statusClass}`}>{card.billing_state && card.total_outstanding <= 0 ? 'Not issued' : paid ? 'Paid' : overdue ? 'Overdue' : dueSoon ? 'Due soon' : card.payment_state === 'PARTIAL' ? 'Partial' : 'Unpaid'}</span>
                    </div>
                    <div className="rent-finance-current-rent">
                      <span className="rent-stay-pill">{card.stay_type === 'DAILY' ? 'Daily Stay' : 'Monthly Stay'}</span><span className="sr-only">Current agreed rent</span>
                      <CurrentRentDisplay baseRent={card.base_rent} agreedRent={card.agreed_rent} stayType={card.stay_type} />
                    </div>
                    <div className="rent-finance-card-financials">
                      <div><span>Total Rent</span><strong>{formatINR(card.period_rent)}</strong></div>
                      <div><span>Paid</span><strong className="green">{formatINR(card.period_paid)}</strong></div>
                      <div><span>Balance</span><strong className={card.period_outstanding > 0 ? "red" : "green"}>{formatINR(card.period_outstanding)}</strong></div>
                    </div>
                    <div className="rent-card-timeline">
                      <span><CalendarDays size={14} /> Due<strong>{rentDate(card.total_outstanding > 0 ? card.oldest_unpaid_due : card.original_due_date)}</strong></span>
                      <span><Flag size={14} /> Final<strong>{rentDate(card.total_outstanding > 0 ? card.oldest_unpaid_deadline : card.final_payment_deadline)}</strong></span>
                      <span className="rent-deadline-message">{rentDeadlineText(card)}</span>
                    </div>
                    {card.deadline_invoice_number && card.total_outstanding > 0 && <p className="rent-finance-card-arrears">Deadline for {card.deadline_invoice_number}</p>}
                    {card.stay_type === 'DAILY' && card.chargeable_days != null && <p className="rent-finance-card-arrears">Invoice {card.invoice_number}: {card.chargeable_days} chargeable days</p>}
                    {card.stay_type === 'DAILY' && card.stay_status === 'ACTIVE' && card.checkout_overdue_days > 0 && <p className="rent-checkout-warning"><CircleAlert size={14} /> Checkout overdue by {card.checkout_overdue_days} days</p>}
                    {card.previous_arrears > 0 && <p className="rent-finance-card-arrears">Previous arrears: {formatINR(card.previous_arrears)}</p>}
                    {card.billing_state && <p className="rent-finance-card-arrears">No issued invoice yet. Unbilled rent is not included in the outstanding balance.</p>}
                    <div className="rent-finance-card-actions">
                      <button type="button" onClick={() => setDetailsSelection({ stayId: card.stay_id, propertyId: card.property_id, period: month })}>View Details</button>
                      {paid && card.unpaid_invoice_ids.length === 0 && card.total_outstanding <= 0
                        ? <button type="button" className="paid" disabled>Paid</button>
                        : <button type="button" className="collect" onClick={() => void openCollect(card)}><Wallet size={15} /> Collect Rent</button>}
                    </div>
                  </article>
                );
              })}
            </div>
          )}
          {!loading && rentView === 'table' && (
            <div className="rent-finance-table-wrap" role="region" aria-label="Rent collection table" tabIndex={0}>
              <table className="rent-finance-table">
                <thead><tr><th>Tenant</th><th>Room / Bed</th><th>Current Agreed Rent</th><th>Period Rent</th><th>Paid</th><th>Balance</th><th>Status</th><th>Actions</th></tr></thead>
                <tbody>
                  {cards.map((card) => {
                    const paid = primaryRentStatus(card) === 'PAID';
                    const overdue = primaryRentStatus(card) === 'OVERDUE';
                    return (
                      <tr key={card.stay_id}>
                        <td><div className="rent-finance-table-tenant"><TenantAvatar mediaId={card.photo_media_id} name={card.tenant_name} /><strong>{card.tenant_name}</strong></div></td>
                        <td>{card.room_number || '—'} / {card.bed_label || '—'}</td>
                        <td><CurrentRentDisplay baseRent={card.base_rent} agreedRent={card.agreed_rent} stayType={card.stay_type} /></td>
                        <td>{formatINR(card.period_rent)}</td>
                        <td className="green">{formatINR(card.period_paid)}</td>
                        <td className="red">{formatINR(card.period_outstanding)}</td>
                        <td><span className={`rent-finance-status ${paid ? 'paid' : overdue ? 'overdue' : card.payment_state === 'PARTIAL' ? 'partial' : 'neutral'}`}>{paid ? 'Paid' : overdue ? 'Overdue' : primaryRentStatus(card) === 'DUE' ? 'Due soon' : card.billing_state && card.total_outstanding <= 0 ? 'Not issued' : card.payment_state === 'PARTIAL' ? 'Partial' : 'Unpaid'}</span></td>
                        <td><div className="rent-finance-table-actions"><button type="button" onClick={() => setDetailsSelection({ stayId: card.stay_id, propertyId: card.property_id, period: month })}>View</button>{!(paid && card.unpaid_invoice_ids.length === 0) && <button type="button" onClick={() => void openCollect(card)}>Collect</button>}</div></td>
                      </tr>
                    );
                  })}
                </tbody>
              </table>
            </div>
          )}
          {!loading && cards.length > 0 && (
            <div className="rent-finance-pagination">
              <button type="button" disabled={rentPage === 0} onClick={() => setRentPage((page) => Math.max(0, page - 1))}>Previous</button>
              <div><strong>Page {rentPage + 1} of {Math.max(1, Math.ceil(totalCards / 10))}</strong><span>Showing {rentPage * 10 + 1}–{Math.min(rentPage * 10 + cards.length, totalCards)} of {totalCards}</span></div>
              <button type="button" disabled={(rentPage + 1) * 10 >= totalCards} onClick={() => setRentPage((page) => page + 1)}>Next</button>
            </div>
          )}
        </>
      ) : propertyId ? (
        <section>
          <div className="rent-finance-search-row">
            <label className="rent-finance-search"><Search size={17} /><input value={historySearch} onChange={(event) => setHistorySearch(event.target.value)} placeholder="Search payment or receipt" /></label>
            <button type="button" aria-label="Open payment filters" onClick={() => setFiltersOpen(true)} className="rent-finance-icon-button">
              <Filter size={18} />
              {Boolean(historyMethod !== 'ALL' || historyStatus !== 'ALL' || historyCorrection !== 'ALL' || historyFloorId || historyRoomId || historyDatePreset !== 'THIS_MONTH') && <span>{[historyMethod !== 'ALL', historyStatus !== 'ALL', historyCorrection !== 'ALL', historyFloorId, historyRoomId, historyDatePreset !== 'THIS_MONTH'].filter(Boolean).length}</span>}
            </button>
            <button type="button" aria-label={historyView === 'cards' ? 'Show payment table view' : 'Show payment card view'} onClick={() => setHistoryView(historyView === 'cards' ? 'table' : 'cards')} className="rent-finance-icon-button">
              {historyView === 'cards' ? <Table2 size={18} /> : <LayoutGrid size={18} />}
            </button>
          </div>
          {historyData && (
            <>
              <section className="rent-payment-summary">
                <div className="rent-payment-summary-icon"><ReceiptText size={23} /></div>
                <div><span>Total Rent Collected</span><strong>{formatINR(historyData.summary.received)}</strong><small>{historyData.summary.paymentCount} Payment{historyData.summary.paymentCount === 1 ? '' : 's'} · {historyData.summary.correctedCount} Correction{historyData.summary.correctedCount === 1 ? '' : 's'}</small></div>
              </section>
              <div className="rent-payment-method-grid">
                {[
                  ['UPI', historyData.summary.upi, 'upi'],
                  ['Cash', historyData.summary.cash, 'cash'],
                  ['Bank', historyData.summary.bankTransfer, 'bank'],
                  ['Card', historyData.summary.card, 'card'],
                  ['Other', historyData.summary.other, 'other'],
                ].map(([label, amount, tone]) => (
                  <div key={String(label)} className={`rent-payment-method ${tone}`}>
                    {tone === 'upi' ? <Wallet size={18} /> : tone === 'cash' ? <Banknote size={18} /> : tone === 'bank' ? <Landmark size={18} /> : tone === 'card' ? <CreditCard size={18} /> : <Layers3 size={18} />}
                    <span>{label as string}</span><strong>{formatINR(Number(amount))}</strong>
                  </div>
                ))}
              </div>
              <div className="rent-payment-summary-actions">
                <button type="button" disabled={historyLoading} onClick={() => void exportHistory()}><Download size={16} /> Export</button>
              </div>
            </>
          )}
          {historyView === 'table' && <div className="rent-finance-table-wrap rent-payment-table-wrap">
            <table className="w-full min-w-[1050px] text-left text-sm">
              <thead className="border-b text-xs text-[#64748B] dark:border-[#374151]">
                <tr>
                  <th className="px-3 py-3 font-medium">Tenant</th><th className="px-3 py-3 font-medium">Property / room</th>
                  <th className="px-3 py-3 font-medium">Amount / method</th><th className="px-3 py-3 font-medium">Received</th>
                  <th className="px-3 py-3 font-medium">Receipt / status</th><th className="px-3 py-3 font-medium">Proof</th>
                  <th className="px-3 py-3 font-medium">Actions</th>
                </tr>
              </thead>
              <tbody className="divide-y dark:divide-[#374151]">
                {historyRows.map((payment) => (
                  <tr key={payment.id}>
                    <td className="px-3 py-3">
                      <div className="flex items-center gap-2">
                        <span className="grid h-9 w-9 shrink-0 place-items-center rounded-full bg-[#D1FAE5] text-xs font-bold text-[#047857] dark:bg-[#064E3B] dark:text-[#34D399]">{payment.tenant_name.split(/\s+/).map((part) => part[0]).join('').slice(0, 2).toUpperCase()}</span>
                        <span><strong className="block">{payment.tenant_name}</strong><small className="text-[#64748B]">{payment.mobile}</small></span>
                      </div>
                    </td>
                    <td className="px-3 py-3">{payment.property_name}<small className="block text-[#64748B]">{payment.floor_name || 'Floor not assigned'} · {payment.room_number || 'Room not assigned'} · {payment.bed_label || 'Bed not assigned'}</small></td>
                    <td className="px-3 py-3"><strong>{formatINR(Number(payment.amount))}</strong><small className="block text-[#64748B]">{payment.method.replaceAll('_', ' ')}</small></td>
                    <td className="px-3 py-3">{dateLabel(payment.received_date)}</td>
                    <td className="px-3 py-3">{payment.receipt_number}<small className="block text-[#64748B]">{payment.correction_status.replaceAll('_', ' ')}</small></td>
                    <td className="px-3 py-3">{payment.effective_media_id ? 'Available' : 'Not attached'}</td>
                    <td className="px-3 py-3">
                      <button
                        type="button"
                        aria-label={`Actions for payment ${payment.receipt_number}`}
                        aria-haspopup="menu"
                        aria-expanded={paymentActionMenu?.payment.id === payment.id}
                        onClick={(event) => openPaymentActionMenu(event, payment)}
                        className="rent-finance-action-trigger"
                      >
                        <MoreVertical size={18} />
                      </button>
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>}
          {historyView === 'cards' && <div className="rent-finance-card-list rent-payment-card-list">
            {historyRows.map((payment) => (
              <article key={payment.id} className="rounded-2xl border bg-white p-4 dark:border-[#374151] dark:bg-[#111827]">
                <div className="flex flex-wrap justify-between gap-3">
                  <div className="flex min-w-0 items-center gap-2">
                    <span className="grid h-10 w-10 shrink-0 place-items-center rounded-full bg-[#D1FAE5] text-xs font-bold text-[#047857] dark:bg-[#064E3B] dark:text-[#34D399]">{payment.tenant_name.split(/\s+/).map((part) => part[0]).join('').slice(0, 2).toUpperCase()}</span>
                    <div className="min-w-0"><strong>{payment.tenant_name}</strong><p className="text-xs text-[#64748B]">{payment.mobile} · {payment.property_name} · {payment.floor_name || 'Floor not assigned'} · {payment.room_number || 'Room not assigned'} · {payment.bed_label || 'Bed not assigned'}</p></div>
                  </div>
                  <div className="text-right"><strong>{formatINR(Number(payment.amount))}</strong><p className="text-xs text-[#64748B]">{dateLabel(payment.received_date)}</p></div>
                </div>
                <div className="mt-1 flex flex-wrap items-center gap-2 text-xs">
                  <span>{payment.receipt_number}</span><span>·</span><span>{payment.method.replaceAll('_', ' ')}</span>
                  <span className={`rounded-full px-2 py-1 ${payment.correction_status === 'CORRECTED' ? 'bg-emerald-100 text-emerald-800' : payment.correction_status === 'SUPERSEDED' || payment.correction_status === 'REVERSED' ? 'bg-amber-100 text-amber-800' : 'bg-slate-100 text-slate-700'}`}>{payment.correction_status.replaceAll('_', ' ')}</span>
                  <span>Proof {payment.effective_media_id ? 'available' : 'not attached'}</span>
                </div>
                <div className="mt-2 flex flex-wrap items-center gap-2 text-xs text-[#64748B]">
                  <span>Recorded by {payment.recorded_by_name || payment.recorded_by} · {new Date(payment.recorded_at).toLocaleString('en-IN')}</span>
                  {payment.last_edited_at && <span>· Last edited by {payment.last_edited_by_name || payment.last_edited_by || 'Owner'} · {new Date(payment.last_edited_at).toLocaleString('en-IN')}</span>}
                </div>
                {payment.reversal_reason && <p className="mt-2 text-xs text-amber-800">{payment.correction_status === 'SUPERSEDED' ? 'Correction: ' : 'Reversal: '}{payment.reversal_reason}</p>}
                <div className="mt-3 flex flex-wrap gap-2 text-sm">
                  {paymentActions(payment)}
                </div>
              </article>
            ))}
          </div>}
          {historyLoading && !historyData && <div role="status" aria-label="Loading payment history" className="grid gap-3"><div className="h-20 animate-pulse rounded-2xl bg-slate-200 dark:bg-slate-700" /><div className="h-20 animate-pulse rounded-2xl bg-slate-200 dark:bg-slate-700" /></div>}
          {historyLoading && historyData && <p role="status" className="mt-3 rounded-xl border bg-white p-4 text-sm text-[#64748B]">Loading payment history…</p>}
          {propertyId && !historyLoading && !error && !historyRows.length && <div className="rounded-xl border bg-white p-6 text-center text-sm text-[#64748B] dark:bg-[#111827]">
            <p>{noPaymentsRecorded ? 'No payments recorded yet.' : 'No payments match these filters.'}</p>
            {noPaymentsRecorded && <button type="button" onClick={() => navigate(`/owner/finance?tab=rent${propertyId ? `&propertyId=${encodeURIComponent(propertyId)}` : ''}`)} className="mt-3 rounded-xl bg-[#047857] px-4 py-2 font-semibold text-white">Go to Rent Collection</button>}
          </div>}
          {!historyLoading && historyData && historyRows.length > 0 && (
            <div className="rent-finance-pagination">
              <button type="button" disabled={historyPage === 0} onClick={() => setHistoryPage((page) => Math.max(0, page - 1))}>Previous</button>
              <div><strong>Page {historyPage + 1} of {Math.max(1, Math.ceil(historyData.total / 10))}</strong><span>Showing {historyPage * 10 + 1}–{Math.min(historyPage * 10 + historyRows.length, historyData.total)} of {historyData.total}</span></div>
              <button type="button" disabled={(historyPage + 1) * 10 >= historyData.total} onClick={() => setHistoryPage((page) => page + 1)}>Next</button>
            </div>
          )}
        </section>
      ) : null}

      {filtersOpen && (
        <div className="rent-finance-filter-backdrop" role="presentation" onMouseDown={(event) => { if (event.target === event.currentTarget) setFiltersOpen(false); }}>
          <aside className="rent-finance-filter-panel" role="dialog" aria-modal="true" aria-label="Finance filters">
            <header className="rent-finance-filter-header">
              <button type="button" aria-label="Back" onClick={() => setFiltersOpen(false)}><ChevronLeft size={20} /></button>
              <h2>Filters</h2>
              <button type="button" aria-label="Close filters" onClick={() => setFiltersOpen(false)}><X size={20} /></button>
            </header>
            <div className="rent-finance-filter-body">
              {tab === 'history' || historyOnly ? (
                <>
                  <label>Date range
                    <select value={historyDatePreset} onChange={(event) => setHistoryDatePreset(event.target.value as typeof historyDatePreset)}>
                      <option value="TODAY">Today</option><option value="THIS_MONTH">This month</option><option value="LAST_MONTH">Last month</option><option value="ALL">All payments</option><option value="CUSTOM">Custom range</option>
                    </select>
                  </label>
                  {historyDatePreset === 'CUSTOM' && <div className="rent-finance-filter-two"><label>From<input type="date" value={historyCustomFrom} onChange={(event) => setHistoryCustomFrom(event.target.value)} /></label><label>Through<input type="date" value={historyCustomThrough} onChange={(event) => setHistoryCustomThrough(event.target.value)} /></label></div>}
                  <label>Payment method
                    <select value={historyMethod} onChange={(event) => setHistoryMethod(event.target.value as PaymentMethod | 'ALL')}><option value="ALL">All methods</option>{['UPI','CASH','BANK_TRANSFER','CARD','OTHER'].map((method) => <option key={method} value={method}>{method.replaceAll('_',' ')}</option>)}</select>
                  </label>
                  <label>Payment status
                    <select value={historyStatus} onChange={(event) => setHistoryStatus(event.target.value as typeof historyStatus)}><option value="ALL">All statuses</option><option value="CURRENT">Current</option><option value="HISTORICAL">Reversed / superseded</option></select>
                  </label>
                  <label>Original or corrected
                    <select value={historyCorrection} onChange={(event) => setHistoryCorrection(event.target.value as typeof historyCorrection)}><option value="ALL">All</option><option value="ORIGINAL">Original</option><option value="CORRECTED">Corrected</option></select>
                  </label>
                  <label>Floor
                    <select value={historyFloorId} onChange={(event) => { setHistoryFloorId(event.target.value); setHistoryRoomId(''); }}><option value="">All floors</option>{(historyData?.facets.floors || []).map((floor) => <option key={floor.id} value={floor.id}>{floor.name}</option>)}</select>
                  </label>
                  <label>Room
                    <select value={historyRoomId} onChange={(event) => setHistoryRoomId(event.target.value)}><option value="">All rooms</option>{(historyData?.facets.rooms || []).map((room) => <option key={room.id} value={room.id}>{room.name}</option>)}</select>
                  </label>
                </>
              ) : (
                <>
                  <label>Payment status
                    <select value={status} onChange={(event) => setStatus(event.target.value)}><option value="ALL">All</option><option value="PAID">Paid</option><option value="DUE">Due soon</option><option value="OVERDUE">Overdue</option><option value="PARTIAL">Partial</option><option value="UNPAID">Unpaid</option><option value="NOT_INVOICED">Rent not issued</option><option value="BILLING_SETUP_REQUIRED">Billing setup required</option><option value="OUTSTANDING">Outstanding</option></select>
                  </label>
                  <label>Stay type
                    <select value={stayType} onChange={(event) => setStayType(event.target.value)}><option value="">All</option><option value="MONTHLY">Monthly</option><option value="DAILY">Daily</option></select>
                  </label>
                  <label>Billing model
                    <select value={billingModel} onChange={(event) => setBillingModel(event.target.value)}><option value="">All</option><option value="MONTHLY_JOINING_DATE">Joining date</option><option value="MONTHLY_FIXED_DATE">Fixed date</option><option value="DAILY">Daily</option></select>
                  </label>
                  <label>Floor
                    <select value={floorId} onChange={(event) => { setFloorId(event.target.value); setRoomId(''); }}><option value="">All floors</option>{rentFacets.floors.map((floor) => <option key={floor.id} value={floor.id}>{floor.name}</option>)}</select>
                  </label>
                  <label>Room
                    <select value={roomId} onChange={(event) => setRoomId(event.target.value)}><option value="">All rooms</option>{roomOptions.map((room) => <option key={room.id} value={room.id}>{room.name}</option>)}</select>
                  </label>
                  <div className="rent-finance-filter-two"><label>Due from<input type="date" value={dueStart} onChange={(event) => setDueStart(event.target.value)} /></label><label>Due to<input type="date" value={dueEnd} onChange={(event) => setDueEnd(event.target.value)} /></label></div>
                  <button type="button" className="rent-finance-generate" onClick={generate}><CalendarDays size={18} /> Generate invoices</button>
                </>
              )}
            </div>
            <footer className="rent-finance-filter-footer">
              <button type="button" onClick={() => {
                if (tab === 'history' || historyOnly) {
                  setHistoryDatePreset('THIS_MONTH'); setHistoryMethod('ALL'); setHistoryStatus('ALL'); setHistoryCorrection('ALL'); setHistoryFloorId(''); setHistoryRoomId(''); setHistoryCustomFrom(''); setHistoryCustomThrough('');
                } else {
                  setStatus('ALL'); setStayType(''); setFloorId(''); setRoomId(''); setBillingModel(''); setDueStart(''); setDueEnd('');
                }
              }}>Reset</button>
              <button type="button" onClick={() => setFiltersOpen(false)}>Apply Filters</button>
            </footer>
          </aside>
        </div>
      )}
      {settingsOpen && settings && <SettingsDialog settings={settings} setSettings={setSettings} onSave={saveSettings} onClose={() => setSettingsOpen(false)} />}
      {detailsSelection && (
        <React.Suspense fallback={
          <div className="rent-details-backdrop">
            <section className="rent-details-sidebar" role="dialog" aria-modal="true" aria-label="Loading tenant details">
              <header className="rent-details-header">
                <button type="button" aria-label="Back" onClick={() => setDetailsSelection(null)}><ChevronLeft size={21} /></button>
                <div><SplitBlurText as="h1" text="Rent Details" /><p>Loading tenant information</p></div>
                <button type="button" aria-label="Close" onClick={() => setDetailsSelection(null)}><X size={20} /></button>
              </header>
              <div className="rent-details-scroll" role="status">
                <div className="rent-details-loading-person"><Skeleton className="h-12 w-12 rounded-full" /><div className="flex-1"><Skeleton className="h-4 w-2/3" /><Skeleton className="mt-2 h-3 w-1/2" /></div></div>
                <div className="mt-4 grid grid-cols-3 gap-2"><Skeleton className="h-24" /><Skeleton className="h-24" /><Skeleton className="h-24" /></div>
                <Skeleton className="mt-4 h-40" /><Skeleton className="mt-3 h-40" />
              </div>
            </section>
          </div>
        }>
          <RentTenantDetailsOverlay
            externalRefresh={refresh}
            stayId={detailsSelection.stayId}
            propertyId={detailsSelection.propertyId}
            period={detailsSelection.period}
            onClose={() => setDetailsSelection(null)}
            onFinancialChange={() => setRefresh((value) => value + 1)}
          />
        </React.Suspense>
      )}
      {billingStart && propertyId && <BillingCommencementDialog
        propertyId={propertyId}
        card={billingStart}
        periodStart={range.start}
        periodEnd={range.end}
        onClose={() => setBillingStart(null)}
        onReady={(latest) => {
          setBillingStart(null);
          setRefresh((value) => value + 1);
          if (latest.unpaid_invoice_ids.length && latest.total_outstanding > 0) {
            setNotice('');
            setCollect(latest);
          } else {
            const nextDate = latest.next_billing_date || latest.effective_date || latest.billing_start_date;
            setNotice(nextDate
              ? `Billing is set up. No invoice is collectible yet; the next eligible billing date is ${nextDate}.`
              : 'Billing is set up. There is no collectible invoice for this tenant yet.');
          }
        }}
      />}
      {paymentActionMenu && createPortal(
        <div
          ref={paymentActionMenuRef}
          className="rent-finance-row-menu"
          role="menu"
          aria-label={`Actions for ${paymentActionMenu.payment.receipt_number}`}
          style={{ top: paymentActionMenu.top, left: paymentActionMenu.left }}
        >
          <button type="button" role="menuitem" onClick={() => selectPaymentAction('details')}><Eye size={16} /> View Details</button>
          <button type="button" role="menuitem" onClick={() => selectPaymentAction('history')}><History size={16} /> Edit History</button>
          <button type="button" role="menuitem" onClick={() => selectPaymentAction('receipt')}><ReceiptText size={16} /> View Receipt</button>
          <button
            type="button"
            role="menuitem"
            disabled={paymentActionMenu.payment.correction_status !== 'RECORDED' && paymentActionMenu.payment.correction_status !== 'CORRECTED'}
            onClick={() => selectPaymentAction('edit')}
          ><Pencil size={16} /> Edit Payment</button>
        </div>,
        document.body,
      )}
      {collect && <CollectDialog card={collect} propertyName={dashboard.selected?.name || ''} onClose={() => setCollect(null)} onSuccess={(paymentId, receiptNumber, amount, remainingBalance) => {
        setCollect(null);
        setSuccess({ paymentId: paymentId, receiptNumber, amount, remainingBalance, tenantName: collect.tenant_name });
        setRefresh((value) => value + 1);
      }} />}
      {paymentDetails && <PaymentDetailsDialog
        payment={paymentDetails.payment}
        paymentId={paymentDetails.paymentId}
        initialView={paymentDetails.view}
        focusHistory={paymentDetails.focusHistory}
        onClose={() => setPaymentDetails(null)}
      />}
      {paymentToCorrect && <PaymentCorrectionDialog
        payment={paymentToCorrect}
        onClose={() => setPaymentToCorrect(null)}
        onProofCleanupNotice={setNotice}
        onSaved={(result) => {
          setPaymentToCorrect(null);
          setNotice(`Payment corrected. New receipt ${result.receiptNumber}; balance on affected invoices ${formatINR(Number(result.updatedAffectedInvoiceOutstanding))}.`);
          setRefresh((value) => value + 1);
        }}
      />}
      {success && (
        <div className="fixed inset-0 z-50 grid place-items-center bg-black/40 p-4">
          <div className="w-full max-w-sm rounded-3xl bg-white p-6 text-center">
            <CheckCircle2 className="mx-auto text-[#059669]" size={56} />
            <h2 className="mt-3 text-xl font-bold">Payment Recorded Successfully</h2>
            <p className="mt-2 text-sm text-[#64748B]">{success.tenantName}</p>
            <p className="mt-1 text-2xl font-bold">{formatINR(success.amount)}</p>
            <p className="text-sm text-[#64748B]">Receipt {success.receiptNumber}</p>
            <p className="mt-3 rounded-xl bg-slate-50 p-3 text-sm">Remaining balance <b>{formatINR(success.remainingBalance)}</b></p>
            <button onClick={() => {
              setPaymentDetails({ paymentId: success.paymentId, view: 'receipt' });
              setSuccess(null);
            }} className="mt-4 w-full rounded-xl border py-3">View Receipt</button>
            <button onClick={() => setSuccess(null)} className="mt-2 w-full rounded-xl bg-[#047857] py-3 text-white">Back to Rent Collection</button>
          </div>
        </div>
      )}
    </div>
  );
}

export function PaymentHistoryPage() {
  return <RentManagementPage historyOnly />;
}

function SettingsDialog({ settings, setSettings, onSave, onClose }: {
  settings: BillingSettings;
  setSettings: (value: BillingSettings) => void;
  onSave: () => void;
  onClose: () => void;
}) {
  return (
    <div className="fixed inset-0 z-40 flex items-end justify-center bg-black/40 p-4 sm:items-center">
      <form onSubmit={(event) => { event.preventDefault(); onSave(); }} className="w-full max-w-lg rounded-3xl bg-white p-5">
        <h2 className="text-lg font-bold">Rent & Billing Settings</h2>
        <div className="mt-4 grid gap-3">
          <label>Monthly billing model<select value={settings.monthly_model} onChange={(event) => setSettings({ ...settings, monthly_model: event.target.value as BillingSettings['monthly_model'] })}><option value="JOINING_DATE">Joining Date</option><option value="FIXED_DATE">Fixed Date</option></select></label>
          {settings.monthly_model === 'FIXED_DATE' && <label>Fixed billing day<input type="number" min={1} max={31} value={settings.fixed_billing_day || ''} onChange={(event) => setSettings({ ...settings, fixed_billing_day: Number(event.target.value) })} /></label>}
          <label>Grace period (days)<input type="number" min={0} max={31} value={settings.grace_days} onChange={(event) => setSettings({ ...settings, grace_days: Number(event.target.value) })} /></label>
          <label>Due-soon threshold (days)<input type="number" min={0} max={31} value={settings.due_soon_days} onChange={(event) => setSettings({ ...settings, due_soon_days: Number(event.target.value) })} /></label>
          <label>Proration method<select value={settings.proration_method} onChange={(event) => setSettings({ ...settings, proration_method: event.target.value as BillingSettings['proration_method'] })}><option value="STANDARD_30">Standard 30-day</option><option value="ACTUAL_CALENDAR">Actual calendar days</option></select></label>
          <label>Daily payment deadline<select value={settings.daily_deadline_policy} onChange={(event) => setSettings({ ...settings, daily_deadline_policy: event.target.value as BillingSettings['daily_deadline_policy'] })}><option value="JOINING_DATE">Joining date</option><option value="CHECKOUT_DATE">Checkout date</option><option value="CUSTOM_DATE">Custom date</option></select></label>
          {settings.daily_deadline_policy === 'CUSTOM_DATE' && <label>Custom deadline<input type="date" value={settings.daily_deadline_date || ''} onChange={(event) => setSettings({ ...settings, daily_deadline_date: event.target.value })} /></label>}
          <label className="flex gap-2"><input type="checkbox" checked={settings.partial_payments_enabled} onChange={(event) => setSettings({ ...settings, partial_payments_enabled: event.target.checked })} /> Allow partial payments</label>
        </div>
        <div className="mt-5 flex gap-2">
          <button type="button" onClick={onClose} className="flex-1 rounded-xl border py-3">Cancel</button>
          <button type="submit" className="flex-1 rounded-xl bg-[#047857] py-3 text-white">Save Settings</button>
        </div>
      </form>
    </div>
  );
}

export function BillingCommencementDialog({ propertyId, card, periodStart, periodEnd, onClose, onReady }: {
  propertyId: string;
  card: RentCardV2;
  periodStart: string;
  periodEnd: string;
  onClose: () => void;
  onReady: (card: RentCardV2) => void;
}) {
  const [settings, setSettings] = useState<BillingSettings | null>(null);
  const [effectiveDate, setEffectiveDate] = useState(() => card.joining_date > indianDate() ? card.joining_date : indianDate());
  const [preview, setPreview] = useState<Awaited<ReturnType<typeof previewBillingAgreement>> | null>(null);
  const [loading, setLoading] = useState(true);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const minimumEffectiveDate = card.joining_date > indianDate() ? card.joining_date : indianDate();
  const model = card.stay_type === 'DAILY'
    ? 'DAILY'
    : settings?.monthly_model === 'FIXED_DATE'
      ? 'MONTHLY_FIXED_DATE'
      : 'MONTHLY_JOINING_DATE';

  useEffect(() => {
    let active = true;
    void getBillingSettings(propertyId)
      .then((result) => { if (active) setSettings(result); })
      .catch((reason: unknown) => { if (active) setError(reason instanceof Error ? reason.message : 'Property billing defaults could not be loaded.'); })
      .finally(() => { if (active) setLoading(false); });
    return () => { active = false; };
  }, [propertyId]);

  useEffect(() => {
    if (!settings) return;
    let active = true;
    setPreview(null);
    setError('');
    void previewBillingAgreement(
      card.stay_id, model, settings.fixed_billing_day,
      settings.proration_method, effectiveDate,
    ).then((value) => { if (active) setPreview(value); })
      .catch((reason: unknown) => { if (active) setError(reason instanceof Error ? reason.message : 'Billing preview could not be calculated.'); });
    return () => { active = false; };
  }, [settings, card.stay_id, model, effectiveDate]);

  const confirm = async () => {
    if (!settings || !preview || busy) return;
    setBusy(true);
    setError('');
    try {
      await commenceBilling(
        card.stay_id, model, settings.fixed_billing_day, settings.grace_days,
        settings.proration_method, settings.daily_deadline_policy,
        settings.daily_deadline_date, effectiveDate,
      );
      const details = await rentTenantDetails(propertyId, card.stay_id, periodStart, periodEnd);
      onReady(details.card);
    } catch (reason) {
      setError(reason instanceof Error ? reason.message : 'Billing commencement could not be saved.');
    } finally {
      setBusy(false);
    }
  };

  return (
    <div className="fixed inset-0 z-[100] flex items-end justify-center bg-black/40 p-0 sm:items-center sm:p-4">
      <section className="w-full max-w-lg rounded-t-3xl bg-white p-5 dark:bg-[#111827] sm:rounded-3xl">
        <div className="flex items-start justify-between gap-3">
          <div><h2 className="text-lg font-bold">Start Rent Billing</h2><p className="text-sm text-[#64748B]">{card.tenant_name}</p><CurrentRentDisplay baseRent={card.base_rent} agreedRent={card.agreed_rent} stayType={card.stay_type}/></div>
          <button type="button" aria-label="Close" onClick={onClose}>×</button>
        </div>
        <p className="mt-3 text-sm">This tenant does not have a billing agreement. Confirm a billing start date; no rent before that date will be invoiced.</p>
        <label className="mt-4 block text-sm">Billing commencement date
          <input type="date" min={minimumEffectiveDate} max={card.planned_checkout || undefined} value={effectiveDate} onChange={(event) => setEffectiveDate(event.target.value)} className="mt-1 w-full rounded-xl border px-3 py-3" />
        </label>
        {loading && <p role="status" className="mt-3 text-sm">Loading property billing defaults…</p>}
        {error && <p role="alert" className="mt-3 text-sm text-red-700">{error}</p>}
        {preview && <div className="mt-4 rounded-xl bg-emerald-50 p-4 text-sm">
          <p><b>{model === 'DAILY' ? 'Daily stay' : model === 'MONTHLY_FIXED_DATE' ? 'Fixed-date monthly' : 'Joining-date monthly'}</b> · {settings?.grace_days} grace days · {settings?.proration_method.replaceAll('_', ' ')}</p>
          <p className="mt-2">First invoice period: {preview.periodStart} – {preview.periodEnd}</p>
          <p>Chargeable days: {preview.chargeableDays}</p>
          <p className="mt-1 text-lg font-bold">First invoice: {formatINR(preview.amount)}</p>
          {effectiveDate > indianDate() && <p className="mt-2 text-amber-800">This billing start date is in the future. No invoice will be issued until it becomes eligible.</p>}
        </div>}
        <div className="mt-5 grid grid-cols-2 gap-2">
          <button type="button" onClick={onClose} className="rounded-xl border py-3">Cancel</button>
          <button type="button" disabled={busy || loading || !preview} onClick={() => void confirm()} className="rounded-xl bg-[#047857] py-3 text-white disabled:opacity-50">{busy ? 'Starting billing…' : 'Confirm & Continue'}</button>
        </div>
      </section>
    </div>
  );
}

export function CollectDialog({ card, propertyName = '', onClose, onSuccess }: {
  card: RentCardV2;
  propertyName?: string;
  onClose: () => void;
  onSuccess: (paymentId: string, receipt: string, amount: number, remainingBalance: number) => void;
}) {
  const [amount, setAmount] = useState(String(card.total_outstanding));
  const [method, setMethod] = useState<PaymentMethod>('UPI');
  const [date, setDate] = useState(indianDate());
  const [reference, setReference] = useState('');
  const [notes, setNotes] = useState('');
  const [proofOperation, setProofOperation] = useState<PaymentProofOperation | null>(null);
  const [failedProofSelection, setFailedProofSelection] = useState<File | null>(null);
  const [proofUrl, setProofUrl] = useState('');
  const [uploadingProof, setUploadingProof] = useState(false);
  const [preparingProof, setPreparingProof] = useState(false);
  const [idempotencyKey] = useState(() => crypto.randomUUID());
  const [preview, setPreview] = useState<{ allocations: Array<{ invoiceId: string; invoiceNumber: string; amount: number }>; remainingBalance: number } | null>(null);
  const [previewLoading, setPreviewLoading] = useState(false);
  const [referenceCopied, setReferenceCopied] = useState(false);
  const [error, setError] = useState('');
  const [proofError, setProofError] = useState('');
  const [proofNotice, setProofNotice] = useState('');
  const [busy, setBusy] = useState(false);
  const [cameraOpen, setCameraOpen] = useState(false);
  const pageRef = useRef<HTMLDivElement>(null);
  const galleryInput = useRef<HTMLInputElement>(null);
  const proofWorkRef = useRef(false);
  const submitWorkRef = useRef(false);
  const proof = proofOperation?.file || null;
  const displayedProofFilename = failedProofSelection?.name || proofOperation?.filename || proof?.name;
  const displayedProofBytes = failedProofSelection?.size ?? proofOperation?.bytes ?? proof?.size;
  const mediaId = proofOperation?.status === 'verified' ? proofOperation.mediaId : null;

  const closeSidebar = () => {
    if (cameraOpen) {
      setCameraOpen(false);
      return;
    }
    if (uploadingProof || busy) return;
    const hasUnsavedChanges = amount !== String(card.total_outstanding)
      || method !== 'UPI'
      || date !== indianDate()
      || Boolean(reference.trim())
      || Boolean(notes.trim())
      || Boolean(proofOperation)
      || Boolean(failedProofSelection);
    if (hasUnsavedChanges && !window.confirm('Discard this payment and its selected proof?')) return;
    onClose();
  };

  useFinanceActionPage(pageRef, closeSidebar);

  useEffect(() => {
    const url = proof ? URL.createObjectURL(proof) : '';
    setProofUrl(url);
    return () => {
      if (url) URL.revokeObjectURL(url);
    };
  }, [proof]);

  useEffect(() => {
    if (!card.unpaid_invoice_ids.length || !amount || Number(amount) <= 0) {
      setPreview(null);
      setPreviewLoading(false);
      return;
    }
    let active = true;
    setPreview(null);
    setPreviewLoading(true);
    setError('');
    const timer = window.setTimeout(() => {
      previewPayment(card.stay_id, card.unpaid_invoice_ids, Number(amount))
        .then((result) => { if (active) setPreview(result); })
        .catch((reason) => { if (active) setError(reason instanceof Error ? reason.message : 'Payment preview failed.'); })
        .finally(() => { if (active) setPreviewLoading(false); });
    }, 300);
    return () => {
      active = false;
      window.clearTimeout(timer);
    };
  }, [card, amount]);

  const attemptCleanup = async (operation: PaymentProofOperation | null) => {
    if (!operation?.mediaId) return;
    try {
      await cleanupPaymentProof(operation.mediaId);
    } catch (reason) {
      const message = reason instanceof Error ? reason.message : 'The previous proof could not be removed yet.';
      setProofNotice(`The previous proof is no longer selected. Existing cleanup rules did not permit immediate deletion: ${message}`);
    }
  };

  const uploadOperation = async (operation: PaymentProofOperation) => {
    setProofOperation({ ...operation, status: 'uploading', progress: 0 });
    setProofError('');
    try {
      const uploadedMediaId = await uploadPaymentProof(
        card.stay_id,
        operation.file,
        operation.requestKey,
        (reservedMediaId) => setProofOperation((current) => current?.requestKey === operation.requestKey
          ? { ...current, mediaId: reservedMediaId }
          : current),
        (progress) => setProofOperation((current) => current?.requestKey === operation.requestKey
          ? { ...current, progress }
          : current),
        () => setProofOperation((current) => current?.requestKey === operation.requestKey
          ? { ...current, status: 'verifying', progress: 100 }
          : current),
      );
      setProofOperation((current) => current?.requestKey === operation.requestKey
        ? { ...current, mediaId: uploadedMediaId, status: 'verified', progress: 100 }
        : current);
    } catch (reason) {
      const message = reason instanceof Error ? reason.message : 'Payment proof upload failed.';
      setProofError(message);
      setProofOperation((current) => current?.requestKey === operation.requestKey
        ? { ...current, status: 'failed' }
        : current);
    }
  };

  const selectProof = async (file: File | null) => {
    if (!file || proofWorkRef.current || busy) return;
    proofWorkRef.current = true;
    setUploadingProof(true);
    setPreparingProof(true);
    setProofError('');
    setProofNotice('');
    setFailedProofSelection(null);
    try {
      const prepared = await preparePaymentProof(file);
      setPreparingProof(false);
      await attemptCleanup(proofOperation);
      const operation: PaymentProofOperation = {
        file: prepared,
        filename: file.name,
        bytes: file.size,
        requestKey: crypto.randomUUID(),
        mediaId: null,
        status: 'uploading',
        progress: 0,
      };
      setProofOperation(operation);
      await uploadOperation(operation);
    } catch (reason) {
      setProofError(reason instanceof Error ? reason.message : 'Payment proof could not be prepared.');
      setFailedProofSelection(file);
    } finally {
      setPreparingProof(false);
      proofWorkRef.current = false;
      setUploadingProof(false);
    }
  };

  const retryProof = async () => {
    if (!proofOperation || proofWorkRef.current || busy) return;
    proofWorkRef.current = true;
    setUploadingProof(true);
    setProofError('');
    try {
      await uploadOperation(proofOperation);
    } finally {
      proofWorkRef.current = false;
      setUploadingProof(false);
    }
  };

  const removeProof = async () => {
    if (proofWorkRef.current || busy) return;
    const previous = proofOperation;
    proofWorkRef.current = true;
    setUploadingProof(Boolean(previous?.mediaId));
    setProofOperation(null);
    setFailedProofSelection(null);
    setProofError('');
    setProofNotice('');
    try {
      await attemptCleanup(previous);
    } finally {
      proofWorkRef.current = false;
      setUploadingProof(false);
    }
  };

  const submit = async () => {
    if (!card.unpaid_invoice_ids.length || submitWorkRef.current) return;
    submitWorkRef.current = true;
    setBusy(true);
    setError('');
    setProofError('');
    try {
      const numericAmount = Number(amount);
      if (!Number.isFinite(numericAmount) || numericAmount <= 0) throw new Error('Payment amount must be greater than zero.');
      if (!/^\d+(?:\.\d{1,2})?$/.test(amount)) throw new Error('Payment amount can have at most two decimal places.');
      if (numericAmount > card.total_outstanding) throw new Error('Payment amount cannot exceed the authorized outstanding balance.');
      if (failedProofSelection) throw new Error('Remove the failed image or choose another image before confirming.');
      if (proof && !mediaId) throw new Error(uploadingProof ? 'Wait for the payment proof to finish uploading.' : 'Upload a verified payment proof or remove the selected image.');
      const result = await recordPayment(card.stay_id, card.unpaid_invoice_ids, Number(amount),
        method, date, reference, notes, idempotencyKey, mediaId);
      onSuccess(result.paymentId, result.receiptNumber, result.amount, preview?.remainingBalance ?? Math.max(0, card.total_outstanding - result.amount));
    } catch (reason) {
      setError(reason instanceof Error ? reason.message : 'Payment could not be recorded.');
    } finally {
      submitWorkRef.current = false;
      setBusy(false);
    }
  };

  return (
    createPortal(<div ref={pageRef} className="rent-finance-action-backdrop rent-collect-backdrop" role="presentation" onMouseDown={(event) => {
      if (event.target === event.currentTarget) closeSidebar();
    }}>
      <form onSubmit={(event) => { event.preventDefault(); void submit(); }} className="rent-finance-action-sidebar rent-collect-sidebar" role="dialog" aria-modal="true" aria-labelledby="rent-collect-title">
        <header className="rent-finance-action-header">
          <button type="button" aria-label="Back" onClick={closeSidebar} disabled={uploadingProof || busy}><ChevronLeft size={21} /></button>
          <div><h2 id="rent-collect-title">Collect Rent</h2><p>Record tenant payment</p></div>
          <button type="button" aria-label="Close" onClick={closeSidebar} disabled={uploadingProof || busy}><X size={20} /></button>
        </header>
        <div className="rent-finance-action-body">
          <section className="rent-collect-tenant">
            <TenantAvatar mediaId={card.photo_media_id} name={card.tenant_name} size={48} />
            <div className="min-w-0">
              <strong>{card.tenant_name}</strong>
              <p>{propertyName || 'Property'} · {card.floor_name || 'Floor not assigned'} · Room {card.room_number || 'Not assigned'} · Bed {card.bed_label || 'Not assigned'} · {card.sharing_type_name || 'Sharing not available'} · {card.stay_type === 'DAILY' ? 'Daily' : 'Monthly'} stay</p>
              <small className={`rent-details-status ${card.stay_status === 'ACTIVE' ? 'paid' : 'neutral'}`}>{card.stay_status === 'ACTIVE' ? 'Active' : 'Ended'}</small>
            </div>
            <div className="rent-collect-invoice">
              <span title={card.invoice_number || undefined}>{card.invoice_number || 'Multiple invoices'}</span>
              {card.invoice_number && <button type="button" aria-label="Copy invoice reference" onClick={() => {
                if (!navigator.clipboard?.writeText) {
                  setError('Invoice reference copy is not available in this browser.');
                  return;
                }
                void navigator.clipboard.writeText(card.invoice_number || '')
                  .then(() => setReferenceCopied(true))
                  .catch((reason: unknown) => setError(reason instanceof Error ? reason.message : 'Invoice reference could not be copied.'));
              }}><Copy size={16} /></button>}
              {referenceCopied && <small role="status">Copied</small>}
            </div>
          </section>

          <section className="rent-collect-current-rate">
            <small>Current accommodation rent</small>
            <CurrentRentDisplay baseRent={card.base_rent} agreedRent={card.agreed_rent} stayType={card.stay_type} />
          </section>
          <section className="rent-collect-outstanding">
            <div><small>Remaining Outstanding</small><strong>{formatINR(card.total_outstanding)}</strong></div>
            <dl>
              <div><dt>Billing period</dt><dd>{card.period_start && card.period_end ? `${dateLabel(card.period_start)} – ${dateLabel(card.period_end)}` : 'Multiple or unavailable'}</dd></div>
              <div><dt>Chargeable days</dt><dd>{card.chargeable_days ?? 'Not available'}</dd></div>
              <div><dt>Issued invoice amount</dt><dd>{card.invoice_amount === null ? 'Multiple or unavailable' : formatINR(card.invoice_amount)}</dd></div>
              <div><dt>Previously allocated</dt><dd>{formatINR(card.invoice_id ? card.invoice_paid_amount || 0 : card.period_paid)}</dd></div>
              <div><dt>Due date</dt><dd>{card.original_due_date ? dateLabel(card.original_due_date) : 'Not available'}</dd></div>
              <div><dt>Final payment deadline</dt><dd>{card.final_payment_deadline ? dateLabel(card.final_payment_deadline) : 'Not available'}</dd></div>
              <div><dt>Previous Arrears</dt><dd>{formatINR(card.previous_arrears)}</dd></div>
            </dl>
            {typeof card.calculation_snapshot?.rent === 'number'
              && card.calculation_snapshot.rent !== card.agreed_rent && (
              <p className="rent-collect-period-note">
                This invoice was issued at {formatINR(card.calculation_snapshot.rent)}/{card.invoice_type === 'DAILY_STAY' ? 'day' : 'month'} before the current rate. Its amount and balance are unchanged.
              </p>
            )}
          </section>

          {error && <p role="alert" className="rent-collect-error">{error}</p>}
          {proofError && <div role="alert" className="rent-collect-error">
            <p>{proofError}</p>
            {proofOperation?.status === 'failed' && !/expired|no longer active|already used for different/i.test(proofError)
              && <button type="button" disabled={uploadingProof} onClick={() => void retryProof()} className="mt-2 underline disabled:opacity-50">Retry upload</button>}
          </div>}
          {proofNotice && <p role="status" className="rent-collect-notice">{proofNotice}</p>}

          <section className="rent-collect-section">
            <h3>Payment Amount</h3>
            <label className="rent-collect-field">Payment amount
              <input required type="number" inputMode="decimal" min="0.01" step="0.01" value={amount} onChange={(event) => setAmount(event.target.value)} />
            </label>
            <div className="rent-collect-amount-options">
              {[
                ['Full', card.total_outstanding],
                ['Half', card.total_outstanding / 2],
                ['Quarter', card.total_outstanding / 4],
              ].map(([label, value]) => {
                const preset = Number(value).toFixed(2);
                const selected = amount === preset || (label === 'Full' && Number(amount) === Number(value));
                return (
                  <button key={label as string} type="button" onClick={() => setAmount(preset)} className={selected ? 'selected' : ''} aria-pressed={selected}>
                    {selected && <CheckCircle2 size={16} />}
                    <b>{label as string}</b><span>{formatINR(Number(value))}</span>
                  </button>
                );
              })}
            </div>
          </section>

          <fieldset className="rent-collect-section">
            <legend>Payment Method</legend>
            <div className="rent-collect-method-options">
              {(['UPI', 'CASH', 'BANK_TRANSFER', 'CARD', 'OTHER'] as PaymentMethod[]).map((value) => {
                const label = value === 'BANK_TRANSFER' ? 'Bank Transfer' : value === 'CASH' ? 'Cash' : value === 'OTHER' ? 'Other' : value;
                const Icon = value === 'UPI' ? Wallet : value === 'CASH' ? Banknote : value === 'BANK_TRANSFER' ? Landmark : value === 'CARD' ? CreditCard : Layers3;
                return (
                  <button key={value} type="button" className={`method-${value.toLowerCase()} ${method === value ? 'selected' : ''}`} onClick={() => setMethod(value)} aria-pressed={method === value}>
                    <Icon size={20} /> <span>{label}</span>{method === value && <CheckCircle2 size={16} />}
                  </button>
                );
              })}
            </div>
          </fieldset>

          <section className="rent-collect-section">
            <h3>Payment Information</h3>
            <div className="rent-collect-fields">
              <label className="rent-collect-field">
                <span className="rent-collect-date-label"><CalendarDays size={15} /> Payment received date</span>
                <input required type="date" max={indianDate()} value={date} onChange={(event) => setDate(event.target.value)} />
              </label>
              <label className="rent-collect-field">Transaction reference (optional)
                <input value={reference} onChange={(event) => setReference(event.target.value)} placeholder="Enter UPI / transaction ID" />
              </label>
              <label className="rent-collect-field">Notes (optional)
                <textarea value={notes} onChange={(event) => setNotes(event.target.value)} placeholder="Add a note (e.g., payment remark)" />
              </label>
            </div>
          </section>

          <section className="rent-collect-section rent-collect-proof">
            <div className="rent-collect-proof-heading">
              <div><h3>Upload Payment Proof</h3><p>Optional · JPEG, PNG or WebP · Maximum 5 MB</p></div>
              {proofUrl && <img src={proofUrl} alt="Payment proof preview" />}
            </div>
            {preparingProof && <p className="rent-collect-proof-status" role="status">Preparing image…</p>}
            {displayedProofFilename && displayedProofBytes !== undefined && (
              <p className="rent-collect-proof-file">{displayedProofFilename} · {(displayedProofBytes / 1024).toFixed(1)} KB</p>
            )}
            <div className="rent-collect-proof-actions">
              <button type="button" disabled={uploadingProof || busy} onClick={() => setCameraOpen(true)}><Camera size={22} /> Take Photo</button>
              <button type="button" disabled={uploadingProof || busy} onClick={() => galleryInput.current?.click()}><Upload size={22} /> Choose Image</button>
            </div>
            <input ref={galleryInput} type="file" accept="image/jpeg,image/png,image/webp" className="hidden" disabled={uploadingProof || busy} onChange={(event) => {
              const file = event.currentTarget.files?.[0] || null;
              event.currentTarget.value = '';
              void selectProof(file);
            }} />
            {proofOperation?.status === 'uploading' && <div className="mt-3" role="status">
              <p className="text-xs text-[#047857]">Uploading image… {proofOperation.progress}%</p>
              <progress className="mt-1 w-full accent-[#047857]" max={100} value={proofOperation.progress} />
            </div>}
            {proofOperation?.status === 'verifying' && <p className="mt-2 text-xs text-[#047857]" role="status">Verifying image…</p>}
            {proofOperation?.status === 'verified' && <p className="mt-2 text-xs text-emerald-700"><CheckCircle2 size={15} className="mr-1 inline" />Image uploaded successfully</p>}
            {failedProofSelection && <button type="button" disabled={uploadingProof || busy} onClick={() => {
              setFailedProofSelection(null);
              setProofError('');
            }} className="mt-2 text-red-700 underline disabled:opacity-50">Remove failed image selection</button>}
            {proof && <div className="mt-2 flex gap-4 text-sm">
              <button type="button" disabled={uploadingProof || busy} onClick={() => galleryInput.current?.click()} className="text-[#047857] underline disabled:opacity-50">Replace</button>
              <button type="button" disabled={uploadingProof || busy} onClick={() => void removeProof()} className="text-red-700 underline disabled:opacity-50">Remove</button>
            </div>}
          </section>

          <section className="rent-collect-allocation" aria-live="polite">
            <h3>Allocation Preview</h3>
            {previewLoading && <p role="status" className="rent-collect-preview-loading">Calculating invoice allocation…</p>}
            {preview?.allocations.map((item) => (
              <div key={item.invoiceId}><span>{item.invoiceNumber}</span><strong>{formatINR(item.amount)}</strong></div>
            ))}
            {preview && <div className="remaining"><span>Remaining Outstanding</span><strong>{formatINR(preview.remainingBalance)}</strong></div>}
          </section>
        </div>
        <footer className="rent-finance-action-footer">
          <button type="button" onClick={closeSidebar} disabled={uploadingProof || busy}>Cancel</button>
          <button disabled={busy || uploadingProof || previewLoading || !preview || !!failedProofSelection || (!!proof && !mediaId)} type="submit">
            {busy ? 'Recording payment…' : uploadingProof ? 'Verifying image…' : 'Confirm Payment'}
          </button>
        </footer>
      </form>
      {cameraOpen && <PaymentProofCamera onCapture={(file) => { setCameraOpen(false); void selectProof(file); }} onClose={() => setCameraOpen(false)} />}
    </div>, document.body)
  );
}
