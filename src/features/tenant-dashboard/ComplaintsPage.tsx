import React, { FormEvent, useEffect, useMemo, useRef, useState } from 'react';
import { useSearchParams } from 'react-router-dom';
import {
  BedDouble, Building2, CalendarDays, CheckCircle2, ChevronDown, ChevronLeft, ChevronRight,
  CircleAlert, Clock3, Droplets, Eye, LayoutGrid, MessageSquare,
  MessageSquareWarning, Search, ShieldAlert, SlidersHorizontal, Sparkles,
  Table2, Utensils, UserRound, Wifi, Wrench, X, Zap,
} from 'lucide-react';
import { AnimatedCounter, AnimatedSection, Skeleton, SplitBlurText } from '../../components/ui/AnimationAndSkeleton';
import { ModalSheet } from '../../components/ui/Primitives';
import { tenantDashboardApi as api, type Complaint } from './tenantDashboardApi';
import { label, LoadState, PageHeading, Pager, StatusBadge, useLiveData } from './shared';
import './ComplaintsPage.css';

export const complaintCategories = [
  'Food & Mess', 'Water Supply', 'Electricity', 'Wi-Fi', 'Cleaning',
  'Room Maintenance', 'Bathroom', 'Safety & Security', 'Staff Behaviour', 'Other',
];

const statuses = ['OPEN', 'ACKNOWLEDGED', 'IN_PROGRESS', 'RESOLVED', 'CLOSED'];
const priorities = ['LOW', 'NORMAL', 'HIGH', 'URGENT'];
const SERVER_PAGE_SIZE = 20;
const OWNER_PAGE_SIZE = 10;

export type ComplaintPropertyOption = { id: string; name: string };

type ComplaintsPageProps = {
  owner?: boolean;
  propertyId?: string | null;
  properties?: ComplaintPropertyOption[];
  propertyLoading?: boolean;
  propertyError?: string;
  propertyPage?: number;
  propertyTotal?: number;
  onPropertyChange?: (id: string) => void;
  onPropertyPageChange?: (page: number) => void;
  onPropertyRetry?: () => void;
};

type ComplaintList = Awaited<ReturnType<typeof api.complaints>>;

const formatDate = (value: string | null | undefined) => {
  if (!value) return 'Not available';
  const date = new Date(value);
  if (Number.isNaN(date.getTime())) return value;
  return new Intl.DateTimeFormat('en-IN', {
    timeZone: 'Asia/Kolkata',
    day: '2-digit',
    month: 'short',
    year: 'numeric',
    hour: 'numeric',
    minute: '2-digit',
  }).format(date);
};

const indiaDateKey = (value: string) => {
  const date = new Date(value);
  if (Number.isNaN(date.getTime())) return '';
  return new Intl.DateTimeFormat('en-CA', {
    timeZone: 'Asia/Kolkata',
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
  }).format(date);
};

function CategoryIcon({ category, size = 16 }: { category: string; size?: number }) {
  const Icon = category === 'Food & Mess' ? Utensils
    : category === 'Water Supply' ? Droplets
      : category === 'Electricity' ? Zap
        : category === 'Wi-Fi' ? Wifi
          : category === 'Cleaning' ? Sparkles
            : category === 'Safety & Security' ? ShieldAlert
              : category === 'Room Maintenance' || category === 'Bathroom' ? Wrench
                : MessageSquareWarning;
  return <Icon size={size} aria-hidden="true" />;
}

function ComplaintStatus({ status }: { status: string }) {
  const Icon = status === 'RESOLVED' ? CheckCircle2
    : status === 'CLOSED' ? CheckCircle2
      : status === 'IN_PROGRESS' ? Clock3
        : status === 'ACKNOWLEDGED' ? CheckCircle2
          : CircleAlert;
  return (
    <span className={`complaint-status complaint-status-${status.toLowerCase()}`}>
      <Icon size={14} aria-hidden="true" />
      {label(status)}
    </span>
  );
}

function ComplaintSkeletons() {
  return (
    <div className="complaint-list-grid" role="status" aria-label="Loading complaints">
      {Array.from({ length: 4 }, (_, index) => (
        <div className="complaint-card complaint-skeleton" key={index}>
          <div className="complaint-skeleton-row"><Skeleton className="h-9 w-9 rounded-full" /><Skeleton className="h-5 w-2/3" /></div>
          <Skeleton className="mt-3 h-6 w-3/4" />
          <Skeleton className="mt-3 h-4 w-1/2" />
          <Skeleton className="mt-3 h-12 w-full" />
          <Skeleton className="mt-3 h-10 w-full" />
        </div>
      ))}
    </div>
  );
}

export function ComplaintsPage({
  owner = false,
  propertyId = null,
  properties = [],
  propertyLoading = false,
  propertyError = '',
  propertyPage = 0,
  propertyTotal = 0,
  onPropertyChange,
  onPropertyPageChange,
  onPropertyRetry,
}: ComplaintsPageProps) {
  if (owner) {
    return (
      <OwnerComplaintsDashboard
        propertyId={propertyId}
        properties={properties}
        propertyLoading={propertyLoading}
        propertyError={propertyError}
        propertyPage={propertyPage}
        propertyTotal={propertyTotal}
        onPropertyChange={onPropertyChange}
        onPropertyPageChange={onPropertyPageChange}
        onPropertyRetry={onPropertyRetry}
      />
    );
  }
  return <TenantComplaintsPage />;
}

function OwnerComplaintsDashboard({
  propertyId,
  properties = [],
  propertyLoading,
  propertyError,
  propertyPage = 0,
  propertyTotal = 0,
  onPropertyChange,
  onPropertyPageChange,
  onPropertyRetry,
}: Required<Pick<ComplaintsPageProps, 'propertyLoading' | 'propertyError'>> & Pick<
  ComplaintsPageProps, 'propertyId' | 'properties' | 'propertyPage' | 'propertyTotal' |
  'onPropertyChange' | 'onPropertyPageChange' | 'onPropertyRetry'
>) {
  const [params, setParams] = useSearchParams();
  const selected = params.get('complaint');
  const [page, setPage] = useState(0);
  const [status, setStatus] = useState('');
  const [view, setView] = useState<'cards' | 'table'>('cards');
  const [searchDraft, setSearchDraft] = useState('');
  const [search, setSearch] = useState('');
  const [filtersOpen, setFiltersOpen] = useState(false);
  const [filterStatus, setFilterStatus] = useState('');
  const [filterCategory, setFilterCategory] = useState('');
  const [filterPriority, setFilterPriority] = useState('');
  const [filterFrom, setFilterFrom] = useState('');
  const [filterThrough, setFilterThrough] = useState('');
  const [draftStatus, setDraftStatus] = useState('');
  const [draftCategory, setDraftCategory] = useState('');
  const [draftPriority, setDraftPriority] = useState('');
  const [draftFrom, setDraftFrom] = useState('');
  const [draftThrough, setDraftThrough] = useState('');
  const [response, setResponse] = useState('');
  const [nextStatus, setNextStatus] = useState('ACKNOWLEDGED');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const [notice, setNotice] = useState('');
  const [closing, setClosing] = useState(false);
  const closeTimer = useRef<number | null>(null);
  const request = useRef<{ payload: string; key: string } | null>(null);
  const cachedAll = useRef<{ key: string; items: Complaint[]; total: number; counts: Record<string, number> } | null>(null);
  const listKey = JSON.stringify([propertyId, status]);
  const usesClientFilters = Boolean(search || filterCategory || filterPriority || filterFrom || filterThrough);
  const serverStatus = status;

  useEffect(() => {
    const timer = window.setTimeout(() => setSearch(searchDraft.trim().toLocaleLowerCase()), 250);
    return () => window.clearTimeout(timer);
  }, [searchDraft]);

  useEffect(() => {
    setPage(0);
  }, [propertyId, status, search, filterCategory, filterPriority, filterFrom, filterThrough]);

  const list = useLiveData(async (): Promise<ComplaintList> => {
    const serverPage = usesClientFilters ? 0 : Math.floor(page / 2);
    const first = await api.complaints(true, propertyId, serverStatus, serverPage);
    if (!usesClientFilters) {
      const pageOffset = (page % 2) * OWNER_PAGE_SIZE;
      return { ...first, items: first.items.slice(pageOffset, pageOffset + OWNER_PAGE_SIZE) };
    }

    let dataset = cachedAll.current?.key === listKey ? cachedAll.current : null;
    if (!dataset) {
      const items = [...first.items];
      const pageCount = Math.ceil(first.total / SERVER_PAGE_SIZE);
      if (pageCount > 10001) throw new Error('Complaint search exceeds the available paged result limit.');
      for (let start = 1; start < pageCount; start += 5) {
        const batch = Array.from(
          { length: Math.min(5, pageCount - start) },
          (_, index) => api.complaints(true, propertyId, serverStatus, start + index),
        );
        const results = await Promise.all(batch);
        items.push(...results.flatMap((result) => result.items));
      }
      dataset = { key: listKey, items, total: first.total, counts: first.counts };
      cachedAll.current = dataset;
    }

    const matches = dataset.items.filter((complaint) => {
      if (filterCategory && complaint.category !== filterCategory) return false;
      if (filterPriority && complaint.priority !== filterPriority) return false;
      if (filterFrom || filterThrough) {
        const created = indiaDateKey(complaint.created_at);
        if (filterFrom && created < filterFrom) return false;
        if (filterThrough && created > filterThrough) return false;
      }
      if (search) {
        const searchable = [
          complaint.reference,
          complaint.title,
          complaint.tenant_name,
          complaint.room_number,
          complaint.category,
        ].join(' ').toLocaleLowerCase();
        if (!searchable.includes(search)) return false;
      }
      return true;
    });
    return {
      ...first,
      items: matches.slice(page * OWNER_PAGE_SIZE, (page + 1) * OWNER_PAGE_SIZE),
      total: matches.length,
    };
  }, [propertyId, serverStatus, page, search, filterCategory, filterPriority, filterFrom, filterThrough]);

  const detail = useLiveData(
    () => selected ? api.complaint(selected, true) : Promise.resolve(null),
    [selected],
  );
  const latestOwnerResponse = useMemo(
    () => [...(detail.data?.history || [])].reverse().find((entry) => entry.response?.trim()),
    [detail.data?.history],
  );

  useEffect(() => {
    if (!detail.data) return;
    setNextStatus(detail.data.status);
    setResponse('');
    setError('');
  }, [detail.data]);

  useEffect(() => () => {
    if (closeTimer.current !== null) window.clearTimeout(closeTimer.current);
  }, []);

  const selectComplaint = (id: string | null) => {
    setClosing(false);
    setError('');
    if (closeTimer.current !== null) {
      window.clearTimeout(closeTimer.current);
      closeTimer.current = null;
    }
    setParams((current) => {
      const next = new URLSearchParams(current);
      if (id) next.set('complaint', id);
      else next.delete('complaint');
      return next;
    });
  };

  const closeDetails = () => {
    if (!selected || closeTimer.current !== null) return;
    if (window.matchMedia('(prefers-reduced-motion: reduce)').matches) {
      selectComplaint(null);
      return;
    }
    setClosing(true);
    closeTimer.current = window.setTimeout(() => {
      closeTimer.current = null;
      selectComplaint(null);
    }, 220);
  };

  useEffect(() => {
    if (!selected) return;
    const previousOverflow = document.body.style.overflow;
    const previouslyFocused = document.activeElement instanceof HTMLElement ? document.activeElement : null;
    document.body.style.overflow = 'hidden';
    const frame = window.requestAnimationFrame(() => {
      document.querySelector<HTMLButtonElement>('.complaint-detail-close')?.focus();
    });
    const closeOnEscape = (event: KeyboardEvent) => {
      if (event.key !== 'Escape') return;
      event.preventDefault();
      closeDetails();
    };
    window.addEventListener('keydown', closeOnEscape);
    return () => {
      window.cancelAnimationFrame(frame);
      window.removeEventListener('keydown', closeOnEscape);
      document.body.style.overflow = previousOverflow;
      if (previouslyFocused?.isConnected) previouslyFocused.focus();
    };
  }, [selected]);

  const refresh = () => {
    cachedAll.current = null;
    list.refresh();
    detail.refresh();
  };

  const update = async (complaint: Complaint) => {
    const payload = JSON.stringify({ id: complaint.id, version: complaint.version, nextStatus, response });
    if (request.current?.payload !== payload) request.current = { payload, key: crypto.randomUUID() };
    setBusy(true);
    setError('');
    try {
      await api.updateComplaint(complaint, nextStatus, response, request.current.key);
      request.current = null;
      setNotice('Complaint updated.');
      refresh();
    } catch (reason) {
      setError(reason instanceof Error ? reason.message : 'Unable to update complaint.');
    } finally {
      setBusy(false);
    }
  };

  const resetDraftFilters = () => {
    setDraftStatus('');
    setDraftCategory('');
    setDraftPriority('');
    setDraftFrom('');
    setDraftThrough('');
  };
  const activeFilterCount = [
    filterStatus,
    filterCategory,
    filterPriority,
    filterFrom,
    filterThrough,
  ].filter(Boolean).length;

  return (
    <main className="complaint-page td-live">
      <section className="complaint-property-section" aria-label="Property selection">
        <div className="complaint-property-picker">
          <Building2 size={22} aria-hidden="true" />
          <label htmlFor="complaint-property-select">
            <strong>Property</strong>
            <span>{propertyId ? properties.find((property) => property.id === propertyId)?.name || 'Selected property' : 'All authorized properties'}</span>
          </label>
          <ChevronDown size={20} aria-hidden="true" />
          <select
            id="complaint-property-select"
            value={propertyId || ''}
            disabled={propertyLoading}
            onChange={(event) => onPropertyChange?.(event.target.value)}
            aria-label="Filter complaints by property"
          >
            <option value="">All authorized properties</option>
            {properties.map((property) => <option key={property.id} value={property.id}>{property.name}</option>)}
          </select>
        </div>
        <div className="complaint-property-chips" role="group" aria-label="Quick property filters">
          <button type="button" className={!propertyId ? 'is-selected' : ''} aria-pressed={!propertyId} onClick={() => onPropertyChange?.('')}>
            <Building2 size={17} aria-hidden="true" />All authorized properties
          </button>
          {properties.map((property) => (
            <button
              type="button"
              key={property.id}
              className={propertyId === property.id ? 'is-selected' : ''}
              aria-pressed={propertyId === property.id}
              onClick={() => onPropertyChange?.(property.id)}
            >
              <Building2 size={17} aria-hidden="true" />{property.name}
              {propertyId === property.id && <CheckCircle2 size={17} aria-hidden="true" />}
            </button>
          ))}
        </div>
        {propertyTotal > 20 && (
          <div className="complaint-property-pagination">
            <button type="button" disabled={propertyPage === 0 || propertyLoading} onClick={() => onPropertyPageChange?.(propertyPage - 1)}>Previous properties</button>
            <span>{Math.min(propertyPage * 20 + 1, propertyTotal)}–{Math.min((propertyPage + 1) * 20, propertyTotal)} of {propertyTotal}</span>
            <button type="button" disabled={(propertyPage + 1) * 20 >= propertyTotal || propertyLoading} onClick={() => onPropertyPageChange?.(propertyPage + 1)}>More properties</button>
          </div>
        )}
        {propertyError && <p className="complaint-inline-error" role="alert">{propertyError} <button type="button" onClick={onPropertyRetry}>Retry</button></p>}
      </section>

      <section className="complaint-summary-grid" aria-label="Complaint summary">
        {[
          { key: 'total', title: 'Total Complaints', icon: MessageSquare, tone: 'purple' },
          { key: 'open', title: 'Open', icon: CircleAlert, tone: 'green' },
          { key: 'in_progress', title: 'In Progress', icon: Clock3, tone: 'amber' },
          { key: 'resolved', title: 'Resolved / Closed', icon: CheckCircle2, tone: 'blue' },
        ].map((item, index) => {
          const Icon = item.icon;
          return (
            <AnimatedSection key={item.key} delay={index * 55} className={`complaint-summary-card complaint-summary-${item.tone}`}>
              <span className="complaint-summary-icon"><Icon size={22} aria-hidden="true" /></span>
              <div><strong><AnimatedCounter value={Number(list.data?.counts[item.key] || 0)} /></strong><small>{item.title}</small></div>
            </AnimatedSection>
          );
        })}
      </section>

      {notice && <p className="complaint-notice" role="status">{notice}</p>}

      <div className="complaint-status-tabs" role="group" aria-label="Filter by complaint status">
        {['', ...statuses].map((value) => (
          <button
            type="button"
            key={value || 'all'}
            className={status === value ? 'is-selected' : ''}
            aria-pressed={status === value}
            onClick={() => { setStatus(value); setFilterStatus(value); setPage(0); }}
          >
            {value ? label(value) : 'All'}
          </button>
        ))}
      </div>

      <div className="complaint-controls">
        <label className="complaint-search">
          <Search size={20} aria-hidden="true" />
          <span className="sr-only">Search complaints</span>
          <input
            value={searchDraft}
            onChange={(event) => { setSearchDraft(event.target.value); setPage(0); }}
            placeholder="Search ID, title, tenant, room or category..."
          />
        </label>
        <button
          type="button"
          className={`complaint-icon-button ${filtersOpen ? 'is-active' : ''}`}
          aria-label="Open complaint filters"
          aria-expanded={filtersOpen}
          onClick={() => {
            setDraftStatus(filterStatus);
            setDraftCategory(filterCategory);
            setDraftPriority(filterPriority);
            setDraftFrom(filterFrom);
            setDraftThrough(filterThrough);
            setFiltersOpen(true);
          }}
        >
          <SlidersHorizontal size={21} />
          {activeFilterCount > 0 && <span className="complaint-filter-count">{activeFilterCount}</span>}
        </button>
        <button
          type="button"
          className="complaint-icon-button"
          aria-label={view === 'cards' ? 'Switch to table view' : 'Switch to card view'}
          onClick={() => setView((current) => current === 'cards' ? 'table' : 'cards')}
        >
          {view === 'cards' ? <Table2 size={21} /> : <LayoutGrid size={21} />}
        </button>
      </div>

      {list.error && <div className="complaint-load-error" role="alert"><p>{list.error}</p><button type="button" onClick={refresh}>Retry</button></div>}
      {list.loading && !list.data && <ComplaintSkeletons />}
      {list.loading && list.data && <p className="complaint-loading-inline" role="status">Refreshing complaints…</p>}
      {list.data && !list.error && (
        <>
          {list.data.items.length === 0 ? (
            <p className="complaint-empty">No complaints match these filters.</p>
          ) : view === 'cards' ? (
            <div className="complaint-list-grid" key="complaint-cards" aria-busy={list.loading}>
              {list.data.items.map((complaint, index) => (
                <ComplaintCard key={complaint.id} complaint={complaint} index={index} onOpen={() => selectComplaint(complaint.id)} />
              ))}
            </div>
          ) : (
            <div className="complaint-table-wrap" key="complaint-table" role="region" aria-label="Complaint table" tabIndex={0}>
              <table className="complaint-table">
                <thead>
                  <tr><th>Complaint ID</th><th>Title</th><th>Tenant</th><th>Property / Room</th><th>Category</th><th>Priority</th><th>Status</th><th>Submitted</th><th>Actions</th></tr>
                </thead>
                <tbody>
                  {list.data.items.map((complaint) => (
                    <tr key={complaint.id}>
                      <td className="complaint-table-id">{complaint.reference}</td>
                      <td className="complaint-table-title">{complaint.title}</td>
                      <td>{complaint.tenant_name || 'Not provided'}</td>
                      <td>{complaint.property_name} · Room {complaint.room_number || '—'}</td>
                      <td><span className="complaint-table-category"><CategoryIcon category={complaint.category} />{complaint.category}</span></td>
                      <td><span className={`complaint-priority complaint-priority-${complaint.priority.toLowerCase()}`}>{label(complaint.priority)}</span></td>
                      <td><ComplaintStatus status={complaint.status} /></td>
                      <td>{formatDate(complaint.created_at)}</td>
                      <td><button type="button" className="complaint-table-action" aria-label={`View ${complaint.reference}`} onClick={() => selectComplaint(complaint.id)}><Eye size={18} /></button></td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          )}
          <div className="complaint-pagination">
            <button type="button" disabled={page === 0 || list.loading} onClick={() => setPage((current) => Math.max(0, current - 1))} aria-label="Previous page"><ChevronLeft size={22} /></button>
            <span>Page <strong>{page + 1}</strong> of <strong>{Math.max(1, Math.ceil(list.data.total / OWNER_PAGE_SIZE))}</strong><small>{list.data.total} records</small></span>
            <button type="button" disabled={(page + 1) * OWNER_PAGE_SIZE >= list.data.total || list.loading} onClick={() => setPage((current) => current + 1)} aria-label="Next page"><ChevronRight size={22} /></button>
          </div>
        </>
      )}

      {filtersOpen && (
        <div className="complaint-filter-overlay" onMouseDown={(event) => {
          if (event.target === event.currentTarget) setFiltersOpen(false);
        }}>
          <aside className="complaint-filter-panel" role="dialog" aria-modal="true" aria-label="Complaint filters">
            <header className="complaint-filter-header">
              <div><SplitBlurText as="h2" text="Filters" /><p>Refine complaint results</p></div>
              <button type="button" aria-label="Close filters" onClick={() => setFiltersOpen(false)}><X size={22} /></button>
            </header>
            <div className="complaint-filter-content">
              <label>Status<select value={draftStatus} onChange={(event) => setDraftStatus(event.target.value)}><option value="">All statuses</option>{statuses.map((value) => <option key={value} value={value}>{label(value)}</option>)}</select></label>
              <label>Category<select value={draftCategory} onChange={(event) => setDraftCategory(event.target.value)}><option value="">All categories</option>{complaintCategories.map((value) => <option key={value}>{value}</option>)}</select></label>
              <label>Priority<select value={draftPriority} onChange={(event) => setDraftPriority(event.target.value)}><option value="">All priorities</option>{priorities.map((value) => <option key={value} value={value}>{label(value)}</option>)}</select></label>
              <label className="complaint-filter-dates">Date range
                <span><input type="date" aria-label="From date" value={draftFrom} onChange={(event) => setDraftFrom(event.target.value)} /><input type="date" aria-label="Through date" value={draftThrough} onChange={(event) => setDraftThrough(event.target.value)} /></span>
              </label>
              <p className="complaint-filter-hint">Property is selected above. Search and these filters include matching records across the existing paged complaint results.</p>
            </div>
            <footer className="complaint-filter-footer">
              <button type="button" onClick={() => { resetDraftFilters(); setFilterStatus(''); setFilterCategory(''); setFilterPriority(''); setFilterFrom(''); setFilterThrough(''); setPage(0); setFiltersOpen(false); }}>Reset</button>
              <button type="button" onClick={() => {
                setFilterStatus(draftStatus);
                setFilterCategory(draftCategory);
                setFilterPriority(draftPriority);
                setFilterFrom(draftFrom);
                setFilterThrough(draftThrough);
                setStatus(draftStatus);
                setPage(0);
                setFiltersOpen(false);
              }}>Apply Filters</button>
            </footer>
          </aside>
        </div>
      )}

      {selected && (
        <ComplaintDetailsPopup
          complaint={detail.data}
          listComplaint={list.data?.items.find((item) => item.id === selected)}
          loading={detail.loading}
          error={detail.error}
          refresh={detail.refresh}
          onClose={closeDetails}
          closing={closing}
          response={response}
          setResponse={setResponse}
          nextStatus={nextStatus}
          setNextStatus={setNextStatus}
          busy={busy}
          updateError={error}
          onUpdate={update}
        />
      )}
    </main>
  );
}

function ComplaintCard({ complaint, index, onOpen }: { complaint: Complaint; index: number; onOpen: () => void }) {
  return (
    <AnimatedSection
      delay={index * 45}
      className={`complaint-card complaint-card-${complaint.status.toLowerCase()} ${index % 2 ? 'complaint-enter-from-right' : 'complaint-enter-from-left'}`}
    >
      <div className="complaint-card-top">
        <span className="complaint-card-icon"><MessageSquareWarning size={20} aria-hidden="true" /></span>
        <strong className="complaint-reference">{complaint.reference}</strong>
        <ComplaintStatus status={complaint.status} />
      </div>
      <SplitBlurText as="h2" text={complaint.title} className="complaint-card-title" />
      <div className="complaint-meta">
        <span className="complaint-category"><CategoryIcon category={complaint.category} />{complaint.category}</span>
        <span className={`complaint-priority complaint-priority-${complaint.priority.toLowerCase()}`}>{label(complaint.priority)} priority</span>
        <span className="complaint-date"><CalendarDays size={15} />{formatDate(complaint.created_at)}</span>
      </div>
      <p className="complaint-description-preview">{complaint.description}</p>
      <div className="complaint-tenant-row">
        <span><Building2 size={16} />{complaint.property_name}</span>
        <span><BedDouble size={16} />Room {complaint.room_number || '—'}</span>
        <span><UserRound size={16} />{complaint.tenant_name || 'Tenant details unavailable'}</span>
      </div>
      {complaint.latest_response
        ? <p className="complaint-owner-response"><MessageSquare size={18} /><span><strong>Owner response:</strong>{complaint.latest_response}</span></p>
        : <p className="complaint-no-response"><MessageSquare size={18} /><span>No owner response recorded yet.</span></p>}
      <button type="button" className="complaint-view-details" onClick={onOpen}><Eye size={19} /><span>View Details</span><ChevronRight size={21} /></button>
    </AnimatedSection>
  );
}

function ComplaintDetailsPopup({
  complaint,
  listComplaint,
  loading,
  error,
  refresh,
  onClose,
  closing,
  response,
  setResponse,
  nextStatus,
  setNextStatus,
  busy,
  updateError,
  onUpdate,
}: {
  complaint: Complaint | null;
  listComplaint?: Complaint;
  loading: boolean;
  error: string;
  refresh: () => void;
  onClose: () => void;
  closing: boolean;
  response: string;
  setResponse: (value: string) => void;
  nextStatus: string;
  setNextStatus: (value: string) => void;
  busy: boolean;
  updateError: string;
  onUpdate: (complaint: Complaint) => void;
}) {
  const complaintRef = complaint?.reference || listComplaint?.reference || 'Complaint';
  const tenantName = complaint?.tenant_name || listComplaint?.tenant_name || '';
  const responseHistory = (complaint?.history || []).filter((item) => item.response?.trim());
  const initials = tenantName.trim().split(/\s+/).slice(0, 2).map((part) => part[0]).join('').toUpperCase();

  return (
    <div className={`complaint-detail-overlay ${closing ? 'is-closing' : ''}`} role="presentation" onMouseDown={(event) => {
      if (event.target === event.currentTarget) onClose();
    }}>
      <section className={`complaint-detail-popup ${closing ? 'is-closing' : ''}`} role="dialog" aria-modal="true" aria-label="Complaint details">
        <header className="complaint-detail-header">
          <div className="complaint-detail-heading">
            <SplitBlurText as="h2" text="Complaint Details" />
            <p>{complaintRef} {complaint && <ComplaintStatus status={complaint.status} />}</p>
          </div>
          <button type="button" className="complaint-detail-close" aria-label="Close complaint details" onClick={onClose}><X size={22} /></button>
        </header>
        <div className="complaint-detail-scroll">
          {loading && !complaint && (
            <div className="complaint-detail-skeleton" role="status" aria-label="Loading complaint details">
              <Skeleton className="h-32 w-full" /><Skeleton className="h-28 w-full" />
              <Skeleton className="h-24 w-full" /><Skeleton className="h-32 w-full" />
            </div>
          )}
          {error && <div className="complaint-load-error" role="alert"><p>{error}</p><button type="button" onClick={refresh}>Retry</button></div>}
          {complaint && (
            <>
              <AnimatedSection className="complaint-detail-card complaint-detail-overview">
                <h3><MessageSquareWarning size={19} />Complaint Overview</h3>
                <dl>
                  <div><dt>Reference</dt><dd>{complaint.reference}</dd></div>
                  <div><dt>Title</dt><dd>{complaint.title}</dd></div>
                  <div><dt>Category</dt><dd><span className="complaint-table-category"><CategoryIcon category={complaint.category} />{complaint.category}</span></dd></div>
                  <div><dt>Priority</dt><dd><span className={`complaint-priority complaint-priority-${complaint.priority.toLowerCase()}`}>{label(complaint.priority)}</span></dd></div>
                  <div><dt>Submitted</dt><dd>{formatDate(complaint.created_at)}</dd></div>
                  <div><dt>Current status</dt><dd><ComplaintStatus status={complaint.status} /></dd></div>
                </dl>
                <div className="complaint-full-description"><strong>Description</strong><p>{complaint.description}</p></div>
              </AnimatedSection>

              <AnimatedSection delay={45} className="complaint-detail-card complaint-detail-tenant">
                <h3><UserRound size={19} />Tenant Details</h3>
                <div className="complaint-tenant-detail">
                  <span className="complaint-avatar" aria-hidden="true">{initials || <UserRound size={22} />}</span>
                  <div><strong>{tenantName || 'Tenant name is not included in this detail response'}</strong><p>{complaint.property_name}</p><p>Room {complaint.room_number || 'Not provided'}</p></div>
                </div>
                <p className="complaint-detail-note">The complaint detail API does not include tenant photo, floor, bed, or contact fields.</p>
              </AnimatedSection>

              <AnimatedSection delay={90} className="complaint-detail-card complaint-detail-attachments">
                <h3><MessageSquare size={19} />Complaint Attachments</h3>
                <p>No attachment metadata or secure attachment action is available in the current complaint API.</p>
              </AnimatedSection>

              <AnimatedSection delay={135} className="complaint-detail-card complaint-detail-response">
                <h3><MessageSquare size={19} />Owner Response</h3>
                {responseHistory.length ? responseHistory.map((item) => (
                  <article className="complaint-response-entry" key={item.id}>
                    <p>{item.response}</p>
                    <small>{item.actor_name} · {formatDate(item.created_at)}</small>
                  </article>
                )) : <p>No owner response has been recorded yet.</p>}
              </AnimatedSection>

              <AnimatedSection delay={180} className="complaint-detail-card complaint-detail-history">
                <h3><Clock3 size={19} />Complaint Status History</h3>
                {complaint.history?.length ? (
                  <ol className="complaint-timeline">
                    {complaint.history.map((item) => (
                      <li key={item.id}>
                        <span className="complaint-timeline-dot" />
                        <div><ComplaintStatus status={item.status} /><small>{formatDate(item.created_at)} · {item.actor_name}</small>{item.response && <p>{item.response}</p>}</div>
                      </li>
                    ))}
                  </ol>
                ) : <p>No status history is available.</p>}
              </AnimatedSection>

              {(complaint.resolved_at || ['RESOLVED', 'CLOSED'].includes(complaint.status)) && (
                <AnimatedSection delay={225} className="complaint-detail-card complaint-detail-resolution">
                  <h3><CheckCircle2 size={19} />Resolution Details</h3>
                  {complaint.resolved_at && <p>Resolved / closed on {formatDate(complaint.resolved_at)}</p>}
                  {responseHistory.find((item) => ['RESOLVED', 'CLOSED'].includes(item.status))?.response
                    ? <p>{responseHistory.find((item) => ['RESOLVED', 'CLOSED'].includes(item.status))?.response}</p>
                    : <p>No resolution note is available.</p>}
                  <p className="complaint-detail-note">A separate closed date is not returned by the complaint detail API.</p>
                </AnimatedSection>
              )}

              <section className="complaint-detail-card complaint-detail-manage">
                <h3><SlidersHorizontal size={19} />Manage Complaint</h3>
                <form id="complaint-update-form" onSubmit={(event: FormEvent) => {
                  event.preventDefault();
                  onUpdate(complaint);
                }}>
                  <label>Status<select value={nextStatus} onChange={(event) => setNextStatus(event.target.value)}>{statuses.map((value) => <option key={value} value={value}>{label(value)}</option>)}</select></label>
                  <label>Owner response<textarea value={response} maxLength={2000} required={['RESOLVED', 'CLOSED'].includes(nextStatus)} minLength={['RESOLVED', 'CLOSED'].includes(nextStatus) ? 3 : undefined} onChange={(event) => setResponse(event.target.value)} placeholder="Add an update or resolution note" /></label>
                </form>
                {updateError && <p className="complaint-inline-error" role="alert">{updateError}</p>}
              </section>
            </>
          )}
        </div>
        {complaint && <footer className="complaint-detail-footer">
          <button type="button" className="complaint-detail-cancel" onClick={onClose} disabled={busy}>Close</button>
          <button type="submit" form="complaint-update-form" className="complaint-detail-save" disabled={busy}>{busy ? 'Saving…' : 'Save response & status'}</button>
        </footer>}
      </section>
    </div>
  );
}

function TenantComplaintsPage() {
  const [params, setParams] = useSearchParams();
  const selected = params.get('complaint');
  const [page, setPage] = useState(0);
  const [status, setStatus] = useState('');
  const [form, setForm] = useState(false);
  const [category, setCategory] = useState(complaintCategories.includes(params.get('category') || '') ? params.get('category')! : complaintCategories[0]);
  const [title, setTitle] = useState('');
  const [description, setDescription] = useState('');
  const [priority, setPriority] = useState('NORMAL');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const [notice, setNotice] = useState('');
  const [response, setResponse] = useState('');
  const [nextStatus, setNextStatus] = useState('ACKNOWLEDGED');
  const request = useRef<{ payload: string; key: string } | null>(null);
  const updateRequest = useRef<{ payload: string; key: string } | null>(null);
  const stay = useLiveData(() => api.current(), []);
  const list = useLiveData(() => api.complaints(false, null, status, page), [status, page]);
  const detail = useLiveData(() => selected ? api.complaint(selected, false) : Promise.resolve(null), [selected]);

  useEffect(() => { setPage(0); }, [status]);
  useEffect(() => {
    if (detail.data) {
      setNextStatus(detail.data.status === 'OPEN' ? 'ACKNOWLEDGED' : detail.data.status);
      setResponse('');
    }
  }, [detail.data]);

  const refresh = () => { stay.refresh(); list.refresh(); detail.refresh(); };
  const select = (id: string | null) => {
    setError('');
    setParams((current) => {
      const next = new URLSearchParams(current);
      if (id) next.set('complaint', id);
      else next.delete('complaint');
      return next;
    });
  };

  async function submit() {
    setError('');
    if (title.trim().length < 3 || description.trim().length < 10) {
      setError('Enter a title (3–120 characters) and description (10–4000 characters).');
      return;
    }
    const payload = JSON.stringify({ category, title: title.trim(), description: description.trim(), priority });
    if (request.current?.payload !== payload) request.current = { payload, key: crypto.randomUUID() };
    setBusy(true);
    try {
      const result = await api.createComplaint(category, title, description, priority, request.current.key);
      setNotice(`Complaint ${result.reference} submitted.`);
      request.current = null;
      setTitle('');
      setDescription('');
      setForm(false);
      refresh();
    } catch (reason) {
      setError(reason instanceof Error ? reason.message : 'Complaint could not be submitted.');
    } finally {
      setBusy(false);
    }
  }

  async function update(complaint: Complaint) {
    const payload = JSON.stringify({ id: complaint.id, version: complaint.version, nextStatus, response });
    if (updateRequest.current?.payload !== payload) updateRequest.current = { payload, key: crypto.randomUUID() };
    setBusy(true);
    setError('');
    try {
      await api.updateComplaint(complaint, nextStatus, response, updateRequest.current.key);
      updateRequest.current = null;
      setNotice('Complaint updated.');
      refresh();
    } catch (reason) {
      setError(reason instanceof Error ? reason.message : 'Unable to update complaint.');
    } finally {
      setBusy(false);
    }
  }

  return (
    <div className="td-live">
      <PageHeading title="My Complaints" subtitle={stay.data?.property_name} refresh={refresh} />
      {notice && <p className="tenant-panel" role="status">{notice}</p>}
      <LoadState {...stay} retry={refresh} />
      <button disabled={stay.loading || !!stay.error || !stay.data} className="tenant-primary td-row" onClick={() => { setError(''); setForm(true); }}><MessageSquareWarning size={18} />Raise Complaint</button>
      {!stay.loading && !stay.error && !stay.data && <p className="tenant-panel">Join a PG to raise a new complaint. Your previous complaint history remains available below.</p>}
      {list.data && <div className="grid grid-cols-2 gap-3 sm:grid-cols-4">{[['total', 'Total complaints'], ['open', 'Open'], ['in_progress', 'In progress'], ['resolved', 'Resolved / Closed']].map(([key, name]) => <div className="tenant-panel" key={key}><strong className="block text-xl">{list.data!.counts[key]}</strong><small>{name}</small></div>)}</div>}
      <div className="td-tabs" aria-label="Complaint status filters">{['', ...statuses].map((value) => <button key={value} aria-selected={status === value} onClick={() => setStatus(value)}>{value ? label(value) : 'All'}</button>)}</div>
      <LoadState {...list} retry={refresh} />
      {list.data && !list.loading && <>
        {!list.data.items.length && <p className="tenant-panel">No complaints match this filter.</p>}
        <div className="td-grid">{list.data.items.map((complaint) => <article className="tenant-panel space-y-3" key={complaint.id}>
          <div className="td-row justify-between"><span className="td-row"><MessageSquareWarning size={18} />{complaint.reference}</span><StatusBadge status={complaint.status} /></div>
          <h3>{complaint.title}</h3><p className="tenant-muted text-xs">{complaint.category} · {label(complaint.priority)} priority · {formatDate(complaint.created_at)}</p>
          <p className="text-sm line-clamp-2">{complaint.description}</p><p className="tenant-muted text-xs">{complaint.property_name} · Room {complaint.room_number || '—'}</p>
          {complaint.latest_response && <p className="text-sm line-clamp-2">Owner response: {complaint.latest_response}</p>}
          <button className="tenant-text-action" onClick={() => select(complaint.id)}>View Details</button>
        </article>)}</div>
        <Pager page={page} total={list.data.total} onPage={setPage} />
      </>}

      <ModalSheet open={form} onClose={() => { if (!busy) setForm(false); }} title="Raise Complaint" subtitle={stay.data ? `${stay.data.property_name} · Room ${stay.data.room_number || '—'} · Bed ${stay.data.bed_code || '—'}` : ''}>
        <form className="td-live" onSubmit={(event) => { event.preventDefault(); void submit(); }}>
          <label>Category<select value={category} onChange={(event) => setCategory(event.target.value)}>{complaintCategories.map((value) => <option key={value}>{value}</option>)}</select></label>
          <label>Title<input required minLength={3} maxLength={120} value={title} onChange={(event) => setTitle(event.target.value)} /></label>
          <label>Detailed description<textarea required minLength={10} maxLength={4000} value={description} onChange={(event) => setDescription(event.target.value)} /></label>
          <label>Priority<select value={priority} onChange={(event) => setPriority(event.target.value)}>{priorities.map((value) => <option key={value} value={value}>{label(value)}</option>)}</select></label>
          {error && <p role="alert" className="text-red-700">{error}</p>}
          <button type="submit" className="tenant-primary" disabled={busy}>{busy ? 'Submitting…' : 'Submit Complaint'}</button>
        </form>
      </ModalSheet>
      <ModalSheet open={!!selected} onClose={() => select(null)} title={detail.data?.reference || 'Complaint Details'}>
        <div className="td-live">
          <LoadState {...detail} retry={detail.refresh} />
          {detail.data && <>
            <h3>{detail.data.title}</h3><p>{detail.data.property_name} · Room {detail.data.room_number || '—'}</p>
            <p className="tenant-muted">{detail.data.category} · {formatDate(detail.data.created_at)}</p>
            <p className="whitespace-pre-wrap">{detail.data.description}</p><StatusBadge status={detail.data.status} />
            {detail.data.resolved_at && <p>Resolved {formatDate(detail.data.resolved_at)}</p>}
            <h3>Responses & status history</h3>
            {detail.data.history?.map((item) => <div key={item.id} className="tenant-panel space-y-2"><StatusBadge status={item.status} /><p className="text-xs tenant-muted">{item.actor_name} · {formatDate(item.created_at)}</p>{item.response && <p className="whitespace-pre-wrap">{item.response}</p>}</div>)}
            <form className="space-y-3" onSubmit={(event) => { event.preventDefault(); void update(detail.data!); }}>
              <label>Update status<select value={nextStatus} onChange={(event) => setNextStatus(event.target.value)}>{statuses.map((value) => <option key={value} value={value}>{label(value)}</option>)}</select></label>
              <label>Owner response<textarea value={response} maxLength={2000} required={['RESOLVED', 'CLOSED'].includes(nextStatus)} minLength={['RESOLVED', 'CLOSED'].includes(nextStatus) ? 3 : undefined} onChange={(event) => setResponse(event.target.value)} /></label>
              <button className="tenant-primary" disabled={busy}>{busy ? 'Saving…' : 'Save response & status'}</button>
            </form>
          </>}
          {error && <p role="alert" className="text-red-700">{error}</p>}
        </div>
      </ModalSheet>
    </div>
  );
}
