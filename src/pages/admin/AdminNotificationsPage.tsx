import React, { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { BellRing, Copy, Megaphone, Plus, RefreshCw, Send } from 'lucide-react';
import { useAuth } from '../../auth/AuthContext';
import {
  ActionBtn,
  ConfirmDialog,
  KpiCard,
  ModalSheet,
  StatusText,
} from '../../components/ui/Primitives';
import {
  AdminDataTable,
  AdminDataTableRemoteState,
  TableColumn,
} from '../../components/ui/AdminDataTable';
import {
  AudienceMode,
  AudienceOption,
  AudiencePreview,
  CampaignDetail,
  CampaignExportResponse,
  CampaignRow,
  CampaignStatus,
  CampaignStats,
  NotificationChannel,
  cancelCampaign,
  createCampaign,
  duplicateCampaign,
  exportCampaigns,
  listCampaigns,
  loadCampaignDetail,
  loadCampaignStats,
  previewAudience,
  searchAudience,
  updateCampaignDraft,
} from './notificationAdminApi';

const CATEGORIES = [
  'System Maintenance',
  'Policy Update',
  'Property Verification',
  'Location Verification',
  'Document Action',
  'Subscription Reminder',
  'Payment Alert',
  'Feature Update',
  'Safety Advisory',
  'Event Announcement',
  'Promotional Update',
  'Support Update',
] as const;

const AUDIENCE_MODES: { value: AudienceMode; label: string }[] = [
  { value: 'ALL_ELIGIBLE_USERS', label: 'All eligible users' },
  { value: 'ALL_OWNERS', label: 'All PG owners' },
  { value: 'ALL_TENANTS', label: 'All tenants' },
  { value: 'SPECIFIC_CITY_USERS', label: 'Specific city users' },
  { value: 'PROPERTY_OWNERS', label: 'Specific property owners' },
  { value: 'PROPERTY_TENANTS', label: 'Specific property tenants' },
  { value: 'INDIVIDUAL_USER', label: 'Individual user' },
  { value: 'SELECTED_USERS', label: 'Selected users' },
  { value: 'SELECTED_PROPERTIES', label: 'Selected properties (owners and tenants)' },
];

const STATUS_TABS: { id: string; label: string; status: string | null }[] = [
  { id: 'all', label: 'All', status: null },
  { id: 'EXPANDING', label: 'Expanding', status: 'EXPANDING' },
  { id: 'PUBLISHED', label: 'Published', status: 'PUBLISHED' },
  { id: 'SCHEDULED', label: 'Scheduled', status: 'SCHEDULED' },
  { id: 'DRAFT', label: 'Drafts', status: 'DRAFT' },
  { id: 'CANCELLED', label: 'Cancelled / Withdrawn', status: 'CANCELLED' },
  { id: 'FAILED', label: 'Failed', status: 'FAILED' },
];

type PublishMode = 'PUBLISHED' | 'SCHEDULED' | 'DRAFT';
type QuerySnapshot = {
  page: number;
  pageSize: number;
  search: string;
  status: string | null;
  sortBy: string;
  sortDir: 'asc' | 'desc';
  userId: string | null;
  authorized: boolean;
};
type CampaignForm = {
  title: string;
  message: string;
  category: string;
  audienceMode: AudienceMode;
  audienceIds: string[];
  filterValue: string;
  channels: NotificationChannel[];
  publishMode: PublishMode;
  scheduledAt: string;
};

const defaultForm = (): CampaignForm => ({
  title: '',
  message: '',
  category: 'System Maintenance',
  audienceMode: 'ALL_ELIGIBLE_USERS',
  audienceIds: [],
  filterValue: '',
  channels: ['IN_APP', 'PUSH'],
  publishMode: 'PUBLISHED',
  scheduledAt: istInputValue(new Date(Date.now() + 10 * 60 * 1000)),
});

function sanitizedErrorMessage(error: unknown): string {
  let message = '';
  if (error instanceof Error) message = error.message;
  else if (error && typeof error === 'object' && 'message' in error
      && typeof error.message === 'string') message = error.message;
  return message.replace(/[\u0000-\u001f\u007f]/g, ' ')
    .replace(/\s+/g, ' ')
    .trim()
    .slice(0, 300) || 'The notification request failed.';
}

function categoryForBackend(category: string): string {
  return category === 'Promotional Update' ? 'PROMOTIONAL' : category;
}

function categoryForDisplay(category: string): string {
  return ['PROMO', 'PROMOTION', 'PROMOTIONAL', 'PROMOTIONAL UPDATE']
    .includes(category.trim().toUpperCase())
    ? 'Promotional Update'
    : category;
}

function normalizeNotificationChannels(channels: readonly string[]): NotificationChannel[] {
  return [...new Set(channels.map((channel) => channel === 'IN-APP' ? 'IN_APP' : channel)
    .filter((channel): channel is NotificationChannel => channel === 'IN_APP' || channel === 'PUSH'))];
}

function audienceLabel(mode: AudienceMode): string {
  return AUDIENCE_MODES.find((option) => option.value === mode)?.label || mode;
}

function campaignAudience(row: CampaignRow): string {
  if (row.audience_mode === 'SPECIFIC_CITY_USERS') {
    return `${audienceLabel(row.audience_mode)} · ${row.filter_value || 'No city selected'}`;
  }
  if (row.audience_mode === 'INDIVIDUAL_USER') {
    return `${audienceLabel(row.audience_mode)} · ${row.filter_value || 'No user selected'}`;
  }
  if (row.audience_ids.length) {
    return `${audienceLabel(row.audience_mode)} · ${row.audience_ids.length} selected`;
  }
  return audienceLabel(row.audience_mode);
}

function statusLabel(status: string): string {
  const labels: Record<string, string> = {
    DRAFT: 'Draft',
    SCHEDULED: 'Scheduled',
    EXPANDING: 'Expanding',
    PUBLISHED: 'Published',
    CANCELLED: 'Cancelled',
    WITHDRAWN: 'Withdrawn',
    FAILED: 'Failed',
  };
  return labels[status] || status;
}

function istInputValue(value: Date): string {
  const parts = new Intl.DateTimeFormat('en-CA', {
    timeZone: 'Asia/Kolkata',
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
    hour: '2-digit',
    minute: '2-digit',
    hourCycle: 'h23',
  }).formatToParts(value);
  const part = (type: string) => parts.find((item) => item.type === type)?.value || '';
  return `${part('year')}-${part('month')}-${part('day')}T${part('hour')}:${part('minute')}`;
}

function istInputToIso(value: string): string | null {
  const match = /^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2})$/.exec(value);
  if (!match) return null;
  const [, yearText, monthText, dayText, hourText, minuteText] = match;
  const utcMillis = Date.UTC(
    Number(yearText),
    Number(monthText) - 1,
    Number(dayText),
    Number(hourText),
    Number(minuteText),
  ) - 330 * 60 * 1000;
  const date = new Date(utcMillis);
  const componentsMatch = istInputValue(date) === value;
  return componentsMatch ? date.toISOString() : null;
}

function formatIst(value: string | null): string {
  if (!value) return '—';
  const date = new Date(value);
  if (!Number.isFinite(date.getTime())) return '—';
  return `${new Intl.DateTimeFormat('en-IN', {
    timeZone: 'Asia/Kolkata',
    dateStyle: 'medium',
    timeStyle: 'short',
  }).format(date)} IST`;
}

function safeCsvCell(value: unknown): string {
  const raw = String(value ?? '');
  const formulaSafe = /^[\t\r\n ]*[=+\-@]/.test(raw) ? `'${raw}` : raw;
  return `"${formulaSafe.replace(/"/g, '""')}"`;
}

function downloadCsv(rows: Array<Record<string, unknown>>, filename: string): void {
  const columns = [
    ['Title', 'title'],
    ['Category', 'category'],
    ['Audience mode', 'audience_mode'],
    ['Audience IDs', 'audience_ids'],
    ['Filter', 'filter_value'],
    ['Channels', 'channels'],
    ['Status', 'status'],
    ['Recipients', 'recipient_count'],
    ['Device queue rows', 'devices_expanded'],
    ['Created at (IST)', 'created_at'],
    ['Scheduled at (IST)', 'scheduled_at'],
    ['Published at (IST)', 'published_at'],
  ] as const;
  const csvRows = [
    columns.map(([label]) => safeCsvCell(label)).join(','),
    ...rows.map((row) => columns.map(([, key]) => {
      const value = row[key];
      if (key === 'channels' || key === 'audience_ids') {
        return safeCsvCell(Array.isArray(value) ? value.join('; ') : value);
      }
      if (key === 'created_at' || key === 'scheduled_at' || key === 'published_at') {
        return safeCsvCell(value ? formatIst(String(value)) : '');
      }
      return safeCsvCell(value);
    }).join(',')),
  ];
  const blob = new Blob([csvRows.join('\r\n')], { type: 'text/csv;charset=utf-8;' });
  const url = URL.createObjectURL(blob);
  const link = document.createElement('a');
  link.href = url;
  link.download = filename;
  link.click();
  window.setTimeout(() => URL.revokeObjectURL(url), 0);
}

export const AdminNotificationsPage: React.FC = () => {
  const { user, role, assuranceLevel, loading: authLoading, profileLoading } = useAuth();
  const userId = user?.id ?? null;
  const authorized = Boolean(
    userId && role === 'SUPER_ADMIN' && assuranceLevel === 'aal2'
      && !authLoading && !profileLoading,
  );
  const activeUserId = useRef(userId);
  activeUserId.current = userId;
  const previousUserId = useRef(userId);
  const authorizedRef = useRef(authorized);
  authorizedRef.current = authorized;
  const mounted = useRef(false);
  const refreshPromise = useRef<Promise<void> | null>(null);
  const refreshPending = useRef(false);
  const detailRequestId = useRef(0);
  const detailIdRef = useRef<string | null>(null);
  const publishIntent = useRef<{ fingerprint: string; key: string } | null>(null);
  const duplicateKeys = useRef(new Map<string, string>());
  const submitLock = useRef(false);
  const retryOperation = useRef<(() => Promise<void>) | null>(null);
  const audienceRequestId = useRef(0);

  const [rows, setRows] = useState<CampaignRow[]>([]);
  const [rowsOwner, setRowsOwner] = useState<string | null>(null);
  const [stats, setStats] = useState<CampaignStats | null>(null);
  const [statsOwner, setStatsOwner] = useState<string | null>(null);
  const [totalRows, setTotalRows] = useState(0);
  const [loading, setLoading] = useState(false);
  const [pageError, setPageError] = useState('');
  const [retryAvailable, setRetryAvailable] = useState(false);
  const [banner, setBanner] = useState('');
  const [tab, setTab] = useState('all');
  const [search, setSearch] = useState('');
  const [debouncedSearch, setDebouncedSearch] = useState('');
  const [page, setPage] = useState(1);
  const [pageSize, setPageSize] = useState(25);
  const [sortBy, setSortBy] = useState('created_at');
  const [sortDir, setSortDir] = useState<'asc' | 'desc'>('desc');
  const [tabVisible, setTabVisible] = useState(
    typeof document === 'undefined' || document.visibilityState === 'visible',
  );

  const [composeOpen, setComposeOpen] = useState(false);
  const [previewStep, setPreviewStep] = useState(false);
  const [formLoading, setFormLoading] = useState(false);
  const [submitting, setSubmitting] = useState(false);
  const [formError, setFormError] = useState('');
  const [form, setForm] = useState<CampaignForm>(defaultForm);
  const [editingId, setEditingId] = useState<string | null>(null);
  const [editingUpdatedAt, setEditingUpdatedAt] = useState<string | null>(null);
  const [preview, setPreview] = useState<AudiencePreview | null>(null);
  const [audienceSearchText, setAudienceSearchText] = useState('');
  const [audienceOptions, setAudienceOptions] = useState<AudienceOption[]>([]);
  const [audienceLoading, setAudienceLoading] = useState(false);

  const [detailId, setDetailId] = useState<string | null>(null);
  const [detail, setDetail] = useState<CampaignDetail | null>(null);
  const [detailOwner, setDetailOwner] = useState<string | null>(null);
  const [detailLoading, setDetailLoading] = useState(false);
  const [cancelTarget, setCancelTarget] = useState<CampaignRow | null>(null);
  const [rowActionId, setRowActionId] = useState<string | null>(null);

  const statusFilter = STATUS_TABS.find((item) => item.id === tab)?.status ?? null;
  const queryRef = useRef<QuerySnapshot>({
    page, pageSize, search: debouncedSearch, status: statusFilter, sortBy, sortDir, userId, authorized,
  });
  queryRef.current = {
    page, pageSize, search: debouncedSearch, status: statusFilter, sortBy, sortDir, userId, authorized,
  };
  detailIdRef.current = detailId;

  const visibleRows = rowsOwner === userId ? rows : [];
  const visibleStats = statsOwner === userId ? stats : null;
  const visibleTotal = rowsOwner === userId ? totalRows : 0;
  const visibleDetail = detailOwner === userId ? detail : null;

  const invalidateRetry = () => {
    retryOperation.current = null;
    setRetryAvailable(false);
  };

  const refreshData = useCallback((): Promise<void> => {
    if (!authorizedRef.current || !activeUserId.current) return Promise.resolve();
    if (refreshPromise.current) {
      refreshPending.current = true;
      return refreshPromise.current;
    }

    let request: Promise<void>;
    request = (async () => {
      do {
        refreshPending.current = false;
        const query = queryRef.current;
        if (!query.authorized || !query.userId) break;
        setLoading(true);
        const openDetailId = detailIdRef.current;
        try {
          const [campaignPage, campaignStats] = await Promise.all([
            listCampaigns({
              page: query.page,
              pageSize: query.pageSize,
              search: query.search,
              status: query.status,
              sortBy: query.sortBy,
              sortDir: query.sortDir,
            }),
            loadCampaignStats(),
          ]);
          const queryIsCurrent = JSON.stringify(queryRef.current) === JSON.stringify(query);
          if (!mounted.current || activeUserId.current !== query.userId
              || !authorizedRef.current) continue;
          if (!queryIsCurrent) {
            refreshPending.current = true;
            continue;
          }
          const lastPage = Math.max(1, Math.ceil(campaignPage.total / query.pageSize));
          if (query.page > lastPage) {
            setPage(lastPage);
            continue;
          }
          setRows(campaignPage.items);
          setRowsOwner(query.userId);
          setTotalRows(campaignPage.total);
          setStats(campaignStats);
          setStatsOwner(query.userId);
          setPageError('');
          setRetryAvailable(false);
          if (openDetailId && detailIdRef.current === openDetailId) {
            try {
              const campaignDetail = await loadCampaignDetail(openDetailId);
              if (mounted.current && activeUserId.current === query.userId
                  && authorizedRef.current && detailIdRef.current === openDetailId) {
                setDetail(campaignDetail);
                setDetailOwner(query.userId);
                setDetailLoading(false);
              }
            } catch (error) {
              if (mounted.current && activeUserId.current === query.userId
                  && authorizedRef.current && detailIdRef.current === openDetailId) {
                setDetailLoading(false);
                setPageError(sanitizedErrorMessage(error));
                setRetryAvailable(true);
                retryOperation.current = refreshData;
              }
            }
          }
        } catch (error) {
          if (mounted.current && activeUserId.current === query.userId && authorizedRef.current) {
            setPageError(sanitizedErrorMessage(error));
            setRetryAvailable(true);
            retryOperation.current = null;
          }
        }
      } while (refreshPending.current);
      if (mounted.current && activeUserId.current === queryRef.current.userId) setLoading(false);
    })().finally(() => {
      if (refreshPromise.current === request) refreshPromise.current = null;
    });
    refreshPromise.current = request;
    return request;
  }, []);

  const loadDetail = useCallback(async (id: string) => {
    const requestId = ++detailRequestId.current;
    const expectedUserId = activeUserId.current;
    if (!expectedUserId || !authorizedRef.current) return;
    setDetailLoading(true);
    try {
      const value = await loadCampaignDetail(id);
      if (requestId !== detailRequestId.current || detailIdRef.current !== id
          || activeUserId.current !== expectedUserId || !authorizedRef.current) return;
      setDetail(value);
      setDetailOwner(expectedUserId);
      setDetailLoading(false);
    } catch (error) {
      if (requestId === detailRequestId.current
          && activeUserId.current === expectedUserId && authorizedRef.current) {
        setDetailLoading(false);
        setPageError(sanitizedErrorMessage(error));
        setRetryAvailable(true);
        retryOperation.current = async () => loadDetail(id);
      }
    }
  }, []);

  useEffect(() => {
    mounted.current = true;
    return () => {
      mounted.current = false;
    };
  }, []);

  useEffect(() => {
    if (previousUserId.current === userId) return;
    previousUserId.current = userId;
    submitLock.current = false;
    retryOperation.current = null;
    publishIntent.current = null;
    detailIdRef.current = null;
    setRows([]);
    setRowsOwner(null);
    setStats(null);
    setStatsOwner(null);
    setTotalRows(0);
    setLoading(false);
    setPageError('');
    setRetryAvailable(false);
    setBanner('');
    setComposeOpen(false);
    setPreviewStep(false);
    setForm(defaultForm());
    setEditingId(null);
    setEditingUpdatedAt(null);
    setPreview(null);
    setAudienceOptions([]);
    setDetailId(null);
    setDetail(null);
    setDetailOwner(null);
    setDetailLoading(false);
    setCancelTarget(null);
    setRowActionId(null);
    setSubmitting(false);
  }, [userId]);

  useEffect(() => {
    const timer = window.setTimeout(() => setDebouncedSearch(search.trim()), 250);
    return () => window.clearTimeout(timer);
  }, [search]);

  useEffect(() => {
    if (authorized) void refreshData();
  }, [authorized, userId, tab, debouncedSearch, page, pageSize, sortBy, sortDir, refreshData]);

  useEffect(() => {
    const onVisibilityChange = () => {
      const visible = document.visibilityState === 'visible';
      setTabVisible(visible);
      if (visible && authorizedRef.current) void refreshData();
    };
    document.addEventListener('visibilitychange', onVisibilityChange);
    return () => document.removeEventListener('visibilitychange', onVisibilityChange);
  }, [refreshData]);

  const pollingInterval = visibleStats && (
    visibleStats.expandingCampaigns > 0
      || visibleStats.pendingPushDevices > 0
      || visibleStats.processingPushDevices > 0
  )
    ? 10000
    : visibleStats?.scheduledCampaigns
      ? 60000
      : 0;
  useEffect(() => {
    if (!authorized || !tabVisible || !pollingInterval) return;
    const timer = window.setInterval(() => {
      if (document.visibilityState === 'visible') void refreshData();
    }, pollingInterval);
    return () => window.clearInterval(timer);
  }, [authorized, tabVisible, pollingInterval, refreshData]);

  const audienceSearchKind = useMemo(() => {
    if (form.audienceMode === 'INDIVIDUAL_USER' || form.audienceMode === 'SELECTED_USERS') return 'USERS';
    if (form.audienceMode === 'PROPERTY_OWNERS') return 'PROPERTY_OWNERS';
    if (form.audienceMode === 'PROPERTY_TENANTS') return 'PROPERTY_TENANTS';
    if (form.audienceMode === 'SELECTED_PROPERTIES') return 'SELECTED_PROPERTIES';
    return null;
  }, [form.audienceMode]);

  useEffect(() => {
    const requestId = ++audienceRequestId.current;
    const expectedUserId = userId;
    if (!composeOpen || !authorized || !audienceSearchKind) {
      setAudienceOptions([]);
      return;
    }
    const timer = window.setTimeout(() => {
      setAudienceLoading(true);
      void searchAudience(audienceSearchKind, audienceSearchText.trim())
        .then((options) => {
          if (requestId === audienceRequestId.current
              && activeUserId.current === expectedUserId && authorizedRef.current) {
            setAudienceOptions(options);
          }
        })
        .catch((error: unknown) => {
          if (requestId === audienceRequestId.current
              && activeUserId.current === expectedUserId && authorizedRef.current) {
            setFormError(sanitizedErrorMessage(error));
          }
        })
        .finally(() => {
          if (requestId === audienceRequestId.current) setAudienceLoading(false);
        });
    }, 200);
    return () => {
      window.clearTimeout(timer);
      audienceRequestId.current += 1;
    };
  }, [composeOpen, authorized, audienceSearchKind, audienceSearchText, userId]);

  const closeComposer = () => {
    setComposeOpen(false);
    setPreviewStep(false);
    setPreview(null);
    setFormError('');
  };

  const openNewComposer = () => {
    invalidateRetry();
    setForm(defaultForm());
    setEditingId(null);
    setEditingUpdatedAt(null);
    setAudienceSearchText('');
    setPreview(null);
    setPreviewStep(false);
    setFormError('');
    setComposeOpen(true);
  };

  const openEditor = async (id: string, publishNow = false) => {
    const expectedUserId = activeUserId.current;
    if (!expectedUserId) return;
    invalidateRetry();
    setFormLoading(true);
    setFormError('');
    setComposeOpen(true);
    setPreviewStep(false);
    try {
      const campaign = await loadCampaignDetail(id);
      if (activeUserId.current !== expectedUserId || !authorizedRef.current) return;
      setEditingId(campaign.id);
      setEditingUpdatedAt(campaign.updatedAt);
      setForm({
        title: campaign.title,
        message: campaign.message,
        category: categoryForDisplay(campaign.category),
        audienceMode: campaign.audienceMode,
        audienceIds: campaign.audienceIds || [],
        filterValue: campaign.filterValue || '',
        channels: normalizeNotificationChannels(campaign.channels),
        publishMode: publishNow ? 'PUBLISHED'
          : campaign.status === 'SCHEDULED' ? 'SCHEDULED' : 'DRAFT',
        scheduledAt: campaign.scheduledAt
          ? istInputValue(new Date(campaign.scheduledAt))
          : istInputValue(new Date(Date.now() + 10 * 60 * 1000)),
      });
      setAudienceSearchText(
        campaign.audienceMode === 'INDIVIDUAL_USER'
          ? campaign.filterValue || ''
          : campaign.audienceIds.length === 1 ? campaign.audienceIds[0] : '',
      );
      setPreview(null);
    } catch (error) {
      if (activeUserId.current === expectedUserId && authorizedRef.current) {
        setFormError(sanitizedErrorMessage(error));
      }
    } finally {
      if (activeUserId.current === expectedUserId) setFormLoading(false);
    }
  };

  const updateForm = <K extends keyof CampaignForm>(key: K, value: CampaignForm[K]) => {
    invalidateRetry();
    setForm((current) => ({ ...current, [key]: value }));
    setPreview(null);
  };

  const setAudienceMode = (mode: AudienceMode) => {
    invalidateRetry();
    setForm((current) => ({ ...current, audienceMode: mode, audienceIds: [], filterValue: '' }));
    setAudienceSearchText('');
    setAudienceOptions([]);
    setPreview(null);
  };

  const toggleAudienceId = (id: string) => {
    invalidateRetry();
    setForm((current) => ({
      ...current,
      audienceIds: current.audienceIds.includes(id)
        ? current.audienceIds.filter((value) => value !== id)
        : [...current.audienceIds, id].slice(0, 100),
    }));
    setPreview(null);
  };

  const toggleChannel = (channel: NotificationChannel) => {
    invalidateRetry();
    setForm((current) => ({
      ...current,
      channels: current.channels.includes(channel)
        ? current.channels.filter((value) => value !== channel)
        : [...current.channels, channel],
    }));
    setPreview(null);
  };

  const buildPayload = (): {
    title: string;
    message: string;
    category: string;
    audienceMode: AudienceMode;
    audienceIds: string[];
    filterValue: string | null;
    channels: NotificationChannel[];
    status: PublishMode;
    scheduledAt: string | null;
  } | null => {
    setFormError('');
    if (form.title.trim().length < 3 || form.title.trim().length > 160) {
      setFormError('Title must be between 3 and 160 characters.');
      return null;
    }
    if (form.message.trim().length < 3 || form.message.trim().length > 4000) {
      setFormError('Message must be between 3 and 4000 characters.');
      return null;
    }
    if (!form.channels.length) {
      setFormError('Choose In-App, Push, or both channels.');
      return null;
    }
    let filterValue: string | null = null;
    let audienceIds = form.audienceIds;
    if (form.audienceMode === 'SPECIFIC_CITY_USERS') {
      filterValue = form.filterValue.trim() || null;
      if (!filterValue) {
        setFormError('Enter a city to target.');
        return null;
      }
      audienceIds = [];
    } else if (form.audienceMode === 'INDIVIDUAL_USER') {
      filterValue = form.filterValue;
      if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(filterValue)) {
        setFormError('Select an eligible individual user.');
        return null;
      }
      audienceIds = [];
    } else if (['PROPERTY_OWNERS','PROPERTY_TENANTS'].includes(form.audienceMode)) {
      if (audienceIds.length !== 1) {
        setFormError('Select one eligible property.');
        return null;
      }
      filterValue = null;
    } else if (['SELECTED_USERS','SELECTED_PROPERTIES'].includes(form.audienceMode)) {
      if (!audienceIds.length || audienceIds.length > 100) {
        setFormError('Select between 1 and 100 eligible users or properties.');
        return null;
      }
      filterValue = null;
    } else {
      audienceIds = [];
      filterValue = null;
    }

    let scheduledAt: string | null = null;
    if (form.publishMode === 'SCHEDULED') {
      scheduledAt = istInputToIso(form.scheduledAt);
      if (!scheduledAt || new Date(scheduledAt).getTime() <= Date.now() + 2 * 60 * 1000) {
        setFormError('Choose a valid future schedule time at least two minutes from now (Asia/Kolkata).');
        return null;
      }
    }
    return {
      title: form.title.trim(),
      message: form.message.trim(),
      category: categoryForBackend(form.category),
      audienceMode: form.audienceMode,
      audienceIds,
      filterValue,
      channels: form.channels,
      status: form.publishMode,
      scheduledAt,
    };
  };

  const requestPreview = async () => {
    const payload = buildPayload();
    if (!payload) return;
    setFormError('');
    setFormLoading(true);
    try {
      const result = await previewAudience({
        title: payload.title,
        message: payload.message,
        audienceMode: payload.audienceMode,
        audienceIds: payload.audienceIds,
        filterValue: payload.filterValue,
        category: payload.category,
        channels: payload.channels,
      });
      if (activeUserId.current !== userId || !authorizedRef.current) return;
      setPreview(result);
      setPreviewStep(true);
    } catch (error) {
      if (activeUserId.current === userId && authorizedRef.current) {
        setFormError(sanitizedErrorMessage(error));
      }
    } finally {
      if (activeUserId.current === userId) setFormLoading(false);
    }
  };

  const executeSubmission = async (
    payload: NonNullable<ReturnType<typeof buildPayload>>,
    idempotencyKey: string | null,
    campaignId: string | null,
    expectedUpdatedAt: string | null,
  ) => {
    if (submitLock.current || !userId
        || activeUserId.current !== userId || !authorizedRef.current) return;
    submitLock.current = true;
    setSubmitting(true);
    setPageError('');
    setFormError('');
    try {
      let actualCampaignId = campaignId;
      let actualStatus: CampaignStatus;
      if (campaignId) {
        if (!expectedUpdatedAt) {
          throw new Error('The campaign version is missing. Reload the draft before saving.');
        }
        const result = await updateCampaignDraft({
          id: campaignId,
          expectedUpdatedAt,
          title: payload.title,
          message: payload.message,
          category: payload.category,
          audienceMode: payload.audienceMode,
          audienceIds: payload.audienceIds,
          filterValue: payload.filterValue,
          channels: payload.channels,
          status: payload.status,
          scheduledAt: payload.scheduledAt,
          idempotencyKey: payload.status === 'PUBLISHED' ? idempotencyKey : null,
        });
        actualStatus = result.status;
      } else {
        if (!idempotencyKey) throw new Error('A publish idempotency key was not created.');
        const result = await createCampaign({
          title: payload.title,
          message: payload.message,
          category: payload.category,
          audienceMode: payload.audienceMode,
          audienceIds: payload.audienceIds,
          filterValue: payload.filterValue,
          channels: payload.channels,
          status: payload.status,
          scheduledAt: payload.scheduledAt,
          idempotencyKey,
        });
        actualCampaignId = result.id;
        actualStatus = result.status
          || (payload.status === 'PUBLISHED' ? 'EXPANDING' : payload.status);
      }
      if (!actualCampaignId) throw new Error('The server did not return a campaign ID.');
      if (activeUserId.current !== userId || !authorizedRef.current) return;
      publishIntent.current = null;
      setComposeOpen(false);
      setPreviewStep(false);
      setPreview(null);
      setEditingUpdatedAt(null);
      setDetailId(actualCampaignId);
      detailIdRef.current = actualCampaignId;
      setDetail(null);
      setDetailOwner(null);
      setDetailLoading(true);
      setBanner(
        actualStatus === 'EXPANDING'
          ? 'Campaign accepted and expanding. It will show as Published only after backend expansion completes.'
          : actualStatus === 'PUBLISHED'
          ? 'Campaign is Published. FCM acceptance does not confirm handset delivery.'
          : actualStatus === 'SCHEDULED'
          ? `Campaign scheduled for ${formatIst(payload.scheduledAt)}.`
          : 'Campaign draft saved to Supabase.',
      );
      retryOperation.current = null;
      setRetryAvailable(false);
      void refreshData();
    } catch (error) {
      if (activeUserId.current === userId && authorizedRef.current) {
        const message = sanitizedErrorMessage(error);
        setFormError(message);
        retryOperation.current = () => executeSubmission(
          payload,idempotencyKey,campaignId,expectedUpdatedAt
        );
        setRetryAvailable(true);
      }
    } finally {
      submitLock.current = false;
      if (activeUserId.current === userId) setSubmitting(false);
    }
  };

  const commitNotification = async () => {
    const payload = buildPayload();
    if (!payload) return;
    if (!preview) {
      setFormError('Run the live audience preview before submitting.');
      setPreviewStep(false);
      return;
    }
    let idempotencyKey: string | null = null;
    if (!editingId || payload.status === 'PUBLISHED') {
      const intentFingerprint = JSON.stringify({
        campaignId: editingId,
        expectedUpdatedAt: editingUpdatedAt,
        payload,
      });
      if (publishIntent.current?.fingerprint !== intentFingerprint) {
        publishIntent.current = { fingerprint: intentFingerprint, key: crypto.randomUUID() };
      }
      idempotencyKey = publishIntent.current.key;
    }
    retryOperation.current = () => executeSubmission(
      payload,idempotencyKey,editingId,editingUpdatedAt
    );
    await executeSubmission(payload,idempotencyKey,editingId,editingUpdatedAt);
  };

  const openDetails = (id: string) => {
    setDetailId(id);
    detailIdRef.current = id;
    setDetail(null);
    setDetailOwner(null);
    setDetailLoading(true);
    void loadDetail(id);
  };

  const runRowAction = async (id: string, operation: () => Promise<void>) => {
    const expectedUserId = userId;
    if (rowActionId || !expectedUserId
        || activeUserId.current !== expectedUserId || !authorizedRef.current) return;
    setRowActionId(id);
    setPageError('');
    try {
      await operation();
      if (activeUserId.current !== expectedUserId || !authorizedRef.current) return;
      retryOperation.current = null;
      setRetryAvailable(false);
      void refreshData();
    } catch (error) {
      if (activeUserId.current === expectedUserId && authorizedRef.current) {
        setPageError(sanitizedErrorMessage(error));
        setRetryAvailable(true);
        retryOperation.current = () => runRowAction(id, operation);
      }
    } finally {
      setRowActionId(null);
    }
  };

  const duplicateRow = (row: CampaignRow) => runRowAction(row.id, async () => {
    let key = duplicateKeys.current.get(row.id);
    if (!key) {
      key = crypto.randomUUID();
      duplicateKeys.current.set(row.id, key);
    }
    const result = await duplicateCampaign(row.id, key);
    duplicateKeys.current.delete(row.id);
    setBanner(`Created persistent draft copy of "${row.title}".`);
    setPage(1);
    await refreshData();
    if (result.id) openDetails(result.id);
  });

  const confirmCancellation = () => {
    if (!cancelTarget) return;
    const target = cancelTarget;
    void runRowAction(target.id, async () => {
      await cancelCampaign(target.id);
      setBanner(
        target.status === 'PUBLISHED' || target.status === 'EXPANDING'
          ? `Cancelled "${target.title}". Already dispatched Android notifications cannot be recalled.`
          : `Cancelled "${target.title}".`,
      );
      setCancelTarget(null);
    });
  };

  const exportFilteredRows = async () => {
    const expectedUserId = userId;
    if (!expectedUserId || !authorizedRef.current) return;
    setPageError('');
    try {
      const result: CampaignExportResponse = await exportCampaigns(
        debouncedSearch,
        statusFilter,
      );
      if (activeUserId.current !== expectedUserId || !authorizedRef.current) return;
      if (result.truncated) {
        throw new Error(
          `Export contains ${result.total} filtered campaigns, above the ${result.maximumRows || 5000}-row safe limit. Narrow the search or status filter and retry.`,
        );
      }
      downloadCsv(result.rows, 'admin-notification-campaigns.csv');
      setBanner(`Exported ${result.rows.length} authorized campaign records.`);
      setRetryAvailable(false);
    } catch (error) {
      if (activeUserId.current === expectedUserId && authorizedRef.current) {
        setPageError(sanitizedErrorMessage(error));
        setRetryAvailable(true);
        retryOperation.current = exportFilteredRows;
      }
    }
  };

  const remoteTable: AdminDataTableRemoteState = {
    totalCount: visibleTotal,
    page,
    pageSize,
    search,
    sortKey: sortBy,
    sortDir,
    loading: loading && visibleRows.length === 0,
    onSearchChange: (value) => {
      setSearch(value);
      setPage(1);
    },
    onSortChange: (key, direction) => {
      setSortBy(key);
      setSortDir(direction);
    },
    onPageChange: setPage,
    onPageSizeChange: setPageSize,
    onRefresh: () => { void refreshData(); },
    onExport: () => { void exportFilteredRows(); },
  };

  const columns: TableColumn<CampaignRow>[] = [
    {
      key: 'title',
      label: 'Title & Category',
      sortable: true,
      sortValue: (row) => row.title,
      csvValue: (row) => `${row.title} (${categoryForDisplay(row.category)})`,
      render: (row) => (
        <div>
          <div className="font-semibold text-[#111827] dark:text-[#F9FAFB]">{row.title}</div>
          <div className="text-[11px] text-[#64748B]">{categoryForDisplay(row.category)}</div>
        </div>
      ),
    },
    {
      key: 'recipient_count',
      label: 'Audience & Recipients',
      sortable: true,
      sortValue: (row) => row.recipient_count,
      csvValue: (row) => `${campaignAudience(row)} (${row.recipient_count})`,
      render: (row) => (
        <div>
          <div>{campaignAudience(row)}</div>
          <div className="text-[11px] text-[#64748B] font-mono-num">
            {row.recipient_count} recipients · {row.push_queued_recipients} push queued · {row.in_app_read_count} reads
          </div>
        </div>
      ),
    },
    {
      key: 'channels',
      label: 'Channels',
      csvValue: (row) => row.channels.join(', '),
      render: (row) => (
        <span className="text-[11px]">
          {row.channels.map((channel) => channel === 'IN_APP' ? 'In-App' : 'Push').join(' · ')}
        </span>
      ),
    },
    {
      key: 'published_at',
      label: 'Published / Scheduled (IST)',
      sortable: true,
      sortValue: (row) => row.published_at || row.scheduled_at || row.created_at,
      csvValue: (row) => formatIst(row.published_at || row.scheduled_at),
      render: (row) => (
        <span className="font-mono-num text-[11px] text-[#64748B]">
          {row.published_at ? formatIst(row.published_at)
            : row.scheduled_at ? `Scheduled · ${formatIst(row.scheduled_at)}`
            : '—'}
        </span>
      ),
    },
    {
      key: 'status',
      label: 'Status',
      sortable: true,
      sortValue: (row) => row.status,
      csvValue: (row) => statusLabel(row.status),
      render: (row) => <StatusText status={statusLabel(row.status)} />,
    },
    {
      key: 'push_summary',
      label: 'Push Processing',
      render: (row) => (
        <span className="text-[11px] text-[#64748B] font-mono-num">
          {row.devices_expanded} devices · {row.accepted_devices} accepted
          {row.pending_devices + row.processing_devices > 0
            ? ` · ${row.pending_devices + row.processing_devices} processing`
            : ''}
        </span>
      ),
    },
    {
      key: 'actions',
      label: 'Actions',
      align: 'right',
      render: (row) => (
        <div className="flex items-center justify-end gap-1">
          <ActionBtn kind="view" compact onClick={() => openDetails(row.id)} />
          <button
            type="button"
            title="Duplicate notification as a persistent draft"
            disabled={rowActionId === row.id}
            onClick={() => { void duplicateRow(row); }}
            className="p-1.5 rounded-lg border border-[#E2E8F0] dark:border-[#374151] hover:bg-slate-50 dark:hover:bg-slate-800 disabled:opacity-50"
          >
            <Copy className="w-3.5 h-3.5" />
          </button>
          {row.status === 'DRAFT' || row.status === 'SCHEDULED' ? (
            <>
              <button
                type="button"
                title="Edit campaign"
                disabled={rowActionId === row.id}
                onClick={() => { void openEditor(row.id); }}
                className="px-2 py-1 rounded-lg border border-[#E2E8F0] dark:border-[#374151] disabled:opacity-50"
              >
                Edit
              </button>
              <button
                type="button"
                title="Preview and publish now"
                disabled={rowActionId === row.id}
                onClick={() => { void openEditor(row.id, true); }}
                className="px-2 py-1 rounded-lg bg-[#047857] text-white disabled:opacity-50"
              >
                Publish
              </button>
            </>
          ) : null}
          {['DRAFT','SCHEDULED','EXPANDING','PUBLISHED','FAILED'].includes(row.status) ? (
            <button
              type="button"
              title={row.status === 'PUBLISHED' ? 'Withdraw campaign' : 'Cancel campaign'}
              disabled={rowActionId === row.id}
              onClick={() => setCancelTarget(row)}
              className="px-2 py-1 rounded-lg border border-red-300 text-red-700 dark:text-red-300 disabled:opacity-50"
            >
              Cancel
            </button>
          ) : null}
        </div>
      ),
    },
  ];

  if (authLoading || profileLoading) {
    return <p role="status" className="p-6 text-sm text-[#64748B]">Checking Super Admin authorization…</p>;
  }
  if (role !== 'SUPER_ADMIN') {
    return <p role="alert" className="p-6 text-sm text-red-700">An authenticated Super Admin account is required.</p>;
  }
  if (assuranceLevel !== 'aal2') {
    return (
      <div role="alert" className="m-4 p-4 rounded-xl border border-amber-400/40 bg-amber-50 dark:bg-amber-950/30 text-sm">
        Complete MFA verification to reach AAL2, then refresh this page. Campaign management is blocked by the database until AAL2 is confirmed.
      </div>
    );
  }

  return (
    <div className="space-y-5">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <div>
          <h1 className="text-xl font-bold font-display">Platform Notifications &amp; Broadcasts</h1>
          <p className="text-xs text-[#64748B] dark:text-[#9CA3AF] mt-0.5">
            Manage live campaigns, preview eligible audiences, and track in-app and device queue status.
          </p>
        </div>
        <button
          type="button"
          onClick={openNewComposer}
          className="inline-flex items-center gap-1.5 h-9 px-3.5 rounded-xl bg-[#047857] dark:bg-[#34D399] text-white dark:text-[#0B1220] text-xs font-semibold"
        >
          <Plus className="w-3.5 h-3.5" /> Compose Notification
        </button>
      </div>

      <div className="p-3 rounded-xl border border-[#E2E8F0] dark:border-[#374151] bg-white dark:bg-[#111827] flex items-center gap-2 text-xs text-[#64748B] dark:text-[#9CA3AF]">
        <BellRing className="w-4 h-4 text-[#047857] dark:text-[#34D399] shrink-0" />
        <span>Campaign publication and FCM acceptance are not confirmation that a notification was displayed on a device.</span>
      </div>

      {banner && (
        <div className="p-3 rounded-xl border border-[#059669]/30 bg-[#059669]/10 text-[#059669] dark:text-[#34D399] text-xs flex items-center justify-between gap-2">
          <span>{banner}</span>
          <button type="button" onClick={() => setBanner('')} className="font-semibold underline">Dismiss</button>
        </div>
      )}
      {pageError && (
        <div role="alert" className="p-3 rounded-xl border border-red-500/30 bg-red-50 dark:bg-red-950/30 text-red-700 dark:text-red-300 text-xs flex flex-wrap items-center justify-between gap-2">
          <span>{pageError}</span>
          {retryAvailable && (
            <button
              type="button"
              className="font-semibold underline"
              onClick={() => {
                if (retryOperation.current) void retryOperation.current();
                else void refreshData();
              }}
            >
              Retry
            </button>
          )}
        </div>
      )}

      <div className="grid grid-cols-2 sm:grid-cols-3 lg:grid-cols-5 xl:grid-cols-10 gap-3">
        <KpiCard label="Total Campaigns" value={visibleStats?.totalCampaigns ?? '—'} onClick={() => { setTab('all'); setPage(1); }} />
        <KpiCard label="Published" value={visibleStats?.publishedCampaigns ?? '—'} tone="success" onClick={() => { setTab('PUBLISHED'); setPage(1); }} />
        <KpiCard label="Expanding" value={visibleStats?.expandingCampaigns ?? '—'} tone="info" onClick={() => { setTab('EXPANDING'); setPage(1); }} />
        <KpiCard label="Scheduled" value={visibleStats?.scheduledCampaigns ?? '—'} tone="info" onClick={() => { setTab('SCHEDULED'); setPage(1); }} />
        <KpiCard label="Drafts" value={visibleStats?.draftCampaigns ?? '—'} tone="warning" onClick={() => { setTab('DRAFT'); setPage(1); }} />
        <KpiCard label="Cancelled" value={visibleStats?.cancelledCampaigns ?? '—'} onClick={() => { setTab('CANCELLED'); setPage(1); }} />
        <KpiCard label="Failed Push Devices" value={visibleStats?.failedPushDevices ?? '—'} tone="error" />
        <KpiCard label="Invalid Tokens" value={visibleStats?.invalidPushDevices ?? '—'} tone="warning" />
        <KpiCard label="In-App Reads" value={visibleStats?.inAppReads ?? '—'} tone="primary" />
        <KpiCard label="Push Processing" value={visibleStats ? visibleStats.pendingPushDevices + visibleStats.processingPushDevices : '—'} />
      </div>

      <div className="flex items-center gap-1 overflow-x-auto pb-1">
        {STATUS_TABS.map((item) => (
          <button
            key={item.id}
            type="button"
            onClick={() => { setTab(item.id); setPage(1); }}
            className={`px-3 py-1.5 rounded-xl text-xs font-semibold whitespace-nowrap shrink-0 ${
              tab === item.id
                ? 'bg-[#047857] text-white dark:bg-[#34D399] dark:text-[#0B1220]'
                : 'bg-white dark:bg-[#111827] border border-[#E2E8F0] dark:border-[#374151] text-[#64748B]'
            }`}
          >
            {item.label}
          </button>
        ))}
      </div>

      {loading && visibleRows.length === 0 && (
        <p role="status" className="text-xs text-[#64748B]">Loading live campaign records…</p>
      )}
      {!loading && !pageError && visibleStats === null && (
        <p role="status" className="text-xs text-[#64748B]">No live campaign data is available yet.</p>
      )}

      <AdminDataTable
        data={visibleRows}
        columns={columns}
        rowKey={(row) => row.id}
        searchPlaceholder="Search title, message, category, audience filter or IDs..."
        searchExtractor={(row) => `${row.title} ${row.message} ${row.category} ${campaignAudience(row)}`}
        exportFilename="admin-notification-campaigns.csv"
        emptyTitle={pageError ? 'Campaign data could not be loaded' : 'No matching campaigns found'}
        emptySubtitle={pageError ? 'Retry the authorized Supabase request to load campaign records.' : 'Try a different search or campaign status.'}
        remote={remoteTable}
      />

      <ModalSheet
        open={composeOpen}
        onClose={closeComposer}
        title={previewStep ? 'Preview & Confirm Broadcast' : editingId ? 'Edit Campaign' : 'Compose Platform Notification'}
        maxWidth="max-w-3xl"
      >
        {formLoading ? (
          <p role="status" className="text-sm text-[#64748B]">Loading live audience or campaign data…</p>
        ) : !previewStep ? (
          <form
            onSubmit={(event) => {
              event.preventDefault();
              void requestPreview();
            }}
            className="space-y-3 text-xs"
          >
            {formError && (
              <div role="alert" className="p-2.5 rounded-lg bg-red-50 dark:bg-red-950/30 text-red-700 dark:text-red-300">
                <p>{formError}</p>
                {retryAvailable && retryOperation.current && (
                  <button
                    type="button"
                    disabled={submitting}
                    className="mt-1 font-semibold underline disabled:opacity-50"
                    onClick={() => {
                      const retry = retryOperation.current;
                      if (retry) void retry();
                    }}
                  >
                    Retry request
                  </button>
                )}
              </div>
            )}
            <div className="grid grid-cols-1 sm:grid-cols-2 gap-3">
              <div className="sm:col-span-2">
                <label className="block font-medium mb-1">Notification Title *</label>
                <input
                  type="text"
                  required
                  minLength={3}
                  maxLength={160}
                  value={form.title}
                  onChange={(event) => updateForm('title', event.target.value)}
                  placeholder="Clear, concise announcement headline"
                  className="w-full h-9 px-3 rounded-xl border border-[#E2E8F0] dark:border-[#374151] bg-[#F8FAFC] dark:bg-[#1F2937]"
                />
              </div>
              <div>
                <label className="block font-medium mb-1">Category</label>
                <select
                  value={form.category}
                  onChange={(event) => updateForm('category', event.target.value)}
                  className="w-full h-9 px-2.5 rounded-xl border border-[#E2E8F0] dark:border-[#374151] bg-[#F8FAFC] dark:bg-[#1F2937]"
                >
                  {CATEGORIES.map((category) => <option key={category} value={category}>{category}</option>)}
                </select>
              </div>
              <div>
                <label className="block font-medium mb-1">Target Audience</label>
                <select
                  value={form.audienceMode}
                  onChange={(event) => setAudienceMode(event.target.value as AudienceMode)}
                  className="w-full h-9 px-2.5 rounded-xl border border-[#E2E8F0] dark:border-[#374151] bg-[#F8FAFC] dark:bg-[#1F2937]"
                >
                  {AUDIENCE_MODES.map((option) => <option key={option.value} value={option.value}>{option.label}</option>)}
                  <optgroup label="Not available">
                    <option value="UNSUPPORTED_SUBSCRIPTION" disabled>Subscription targeting (not supported)</option>
                  </optgroup>
                </select>
              </div>
            </div>

            {form.audienceMode === 'SPECIFIC_CITY_USERS' && (
              <div>
                <label className="block font-medium mb-1">City</label>
                <input
                  value={form.filterValue}
                  onChange={(event) => updateForm('filterValue', event.target.value)}
                  maxLength={120}
                  placeholder="Enter a city name"
                  className="w-full h-9 px-3 rounded-xl border border-[#E2E8F0] dark:border-[#374151] bg-[#F8FAFC] dark:bg-[#1F2937]"
                />
              </div>
            )}

            {audienceSearchKind && (
              <div className="space-y-2">
                <label className="block font-medium">
                  {form.audienceMode === 'INDIVIDUAL_USER' ? 'Eligible account'
                    : form.audienceMode === 'PROPERTY_OWNERS' ? 'Eligible property'
                    : form.audienceMode === 'PROPERTY_TENANTS' ? 'Property with eligible active tenants'
                    : 'Search eligible accounts or properties'}
                </label>
                <input
                  value={audienceSearchText}
                  onChange={(event) => setAudienceSearchText(event.target.value)}
                  placeholder="Search by name, city, or UUID"
                  className="w-full h-9 px-3 rounded-xl border border-[#E2E8F0] dark:border-[#374151] bg-[#F8FAFC] dark:bg-[#1F2937]"
                />
                {audienceLoading && <p role="status" className="text-[#64748B]">Searching eligible records…</p>}
                {form.audienceMode === 'INDIVIDUAL_USER' ? (
                  <select
                    value={form.filterValue}
                    onChange={(event) => {
                      updateForm('filterValue', event.target.value);
                      setForm((current) => ({ ...current, audienceIds: [] }));
                    }}
                    className="w-full h-9 px-2.5 rounded-xl border border-[#E2E8F0] dark:border-[#374151] bg-[#F8FAFC] dark:bg-[#1F2937]"
                  >
                    <option value="">Select an eligible user</option>
                    {audienceOptions.map((option) => (
                      <option key={option.id} value={option.id}>
                        {option.name} · {option.role} · {option.city || 'City not set'} · {option.id}
                      </option>
                    ))}
                  </select>
                ) : (
                  <div className="max-h-44 overflow-y-auto rounded-xl border border-[#E2E8F0] dark:border-[#374151] divide-y divide-[#E2E8F0] dark:divide-[#374151]">
                    {audienceOptions.map((option) => {
                      const isSelected = form.audienceIds.includes(option.id);
                      const multiple = form.audienceMode === 'SELECTED_USERS' || form.audienceMode === 'SELECTED_PROPERTIES';
                      return (
                        <label key={option.id} className="flex items-start gap-2 p-2.5 cursor-pointer">
                          <input
                            type={multiple ? 'checkbox' : 'radio'}
                            name="notification-audience-option"
                            checked={isSelected}
                            onChange={() => {
                              if (multiple) toggleAudienceId(option.id);
                              else {
                                invalidateRetry();
                                setForm((current) => ({ ...current, audienceIds: [option.id], filterValue: '' }));
                                setPreview(null);
                              }
                            }}
                          />
                          <span>
                            <span className="block font-medium">{option.name}</span>
                            <span className="block text-[10px] text-[#64748B]">
                              {option.role ? `${option.role} · ` : ''}{option.city || 'City not set'} · {option.id}
                            </span>
                          </span>
                        </label>
                      );
                    })}
                    {!audienceLoading && audienceOptions.length === 0 && (
                      <p className="p-3 text-[#64748B]">No eligible records match this search.</p>
                    )}
                  </div>
                )}
                {(form.audienceMode === 'SELECTED_USERS' || form.audienceMode === 'SELECTED_PROPERTIES') && (
                  <div className="space-y-1">
                    <p className="text-[11px] text-[#64748B]">{form.audienceIds.length} selected · maximum 100</p>
                    <div className="flex flex-wrap gap-1.5" aria-label="Selected audience records">
                      {form.audienceIds.map((id) => {
                        const selected = audienceOptions.find((option) => option.id === id);
                        return (
                          <button
                            key={id}
                            type="button"
                            onClick={() => toggleAudienceId(id)}
                            className="max-w-full truncate rounded-lg border border-[#CBD5E1] dark:border-[#4B5563] px-2 py-1 text-[10px]"
                            title={`Remove ${selected?.name || id}`}
                          >
                            {selected?.name || id} ×
                          </button>
                        );
                      })}
                    </div>
                  </div>
                )}
              </div>
            )}

            <div>
              <label className="block font-medium mb-1">Message Body *</label>
              <textarea
                rows={4}
                required
                minLength={3}
                maxLength={4000}
                value={form.message}
                onChange={(event) => updateForm('message', event.target.value)}
                placeholder="Write clear instructions or announcement details..."
                className="w-full p-2.5 rounded-xl border border-[#E2E8F0] dark:border-[#374151] bg-[#F8FAFC] dark:bg-[#1F2937]"
              />
            </div>

            <div className="grid grid-cols-1 sm:grid-cols-2 gap-3">
              <div>
                <label className="block font-medium mb-1">Delivery Channels</label>
                <div className="space-y-2">
                  <label className="flex items-start gap-2 p-2 rounded-lg border border-[#E2E8F0] dark:border-[#374151]">
                    <input type="checkbox" checked={form.channels.includes('IN_APP')} onChange={() => toggleChannel('IN_APP')} />
                    <span><strong>In-App</strong><span className="block text-[11px] text-[#64748B]">Notification appears inside PG Buddy.</span></span>
                  </label>
                  <label className="flex items-start gap-2 p-2 rounded-lg border border-[#E2E8F0] dark:border-[#374151]">
                    <input type="checkbox" checked={form.channels.includes('PUSH')} onChange={() => toggleChannel('PUSH')} />
                    <span><strong>Push</strong><span className="block text-[11px] text-[#64748B]">Android system notification, including supported background and closed-app states.</span></span>
                  </label>
                </div>
                <p className="mt-1 text-[11px] text-[#64748B]">Email is not implemented and is unavailable. At least one supported channel is required.</p>
              </div>
              <div>
                <label className="block font-medium mb-1">Action</label>
                <select
                  value={form.publishMode}
                  onChange={(event) => updateForm('publishMode', event.target.value as PublishMode)}
                  className="w-full h-9 px-2.5 rounded-xl border border-[#E2E8F0] dark:border-[#374151] bg-[#F8FAFC] dark:bg-[#1F2937]"
                >
                  <option value="PUBLISHED">Publish immediately</option>
                  <option value="SCHEDULED">Schedule (Asia/Kolkata)</option>
                  <option value="DRAFT">Save as draft</option>
                </select>
                {form.publishMode === 'SCHEDULED' && (
                  <div className="mt-2">
                    <label className="block font-medium mb-1">Scheduled date &amp; time (Asia/Kolkata)</label>
                    <input
                      type="datetime-local"
                      min={istInputValue(new Date(Date.now() + 2 * 60 * 1000))}
                      required
                      value={form.scheduledAt}
                      onChange={(event) => updateForm('scheduledAt', event.target.value)}
                      className="w-full h-9 px-3 rounded-xl border border-[#E2E8F0] dark:border-[#374151] bg-[#F8FAFC] dark:bg-[#1F2937] font-mono-num"
                    />
                  </div>
                )}
              </div>
            </div>

            <button
              type="submit"
              disabled={formLoading || submitting}
              className="w-full h-10 rounded-xl bg-[#047857] text-white font-semibold disabled:opacity-50"
            >
              {formLoading ? 'Loading live preview…' : 'Continue to Live Preview'}
            </button>
          </form>
        ) : (
          <div className="space-y-4 text-xs">
            {formError && (
              <div role="alert" className="p-2.5 rounded-lg bg-red-50 dark:bg-red-950/30 text-red-700 dark:text-red-300">
                <p>{formError}</p>
                {retryAvailable && retryOperation.current && (
                  <button
                    type="button"
                    disabled={submitting}
                    className="mt-1 underline font-semibold disabled:opacity-50"
                    onClick={() => {
                      const retry = retryOperation.current;
                      if (retry) void retry();
                    }}
                  >
                    Retry request
                  </button>
                )}
              </div>
            )}
            <div className="p-4 rounded-xl border border-[#047857]/30 bg-[#047857]/5 space-y-2">
              <div className="flex items-center justify-between gap-2 text-[#047857] dark:text-[#34D399] font-semibold">
                <span className="inline-flex items-center gap-1.5"><Megaphone className="w-4 h-4" /> {form.category}</span>
                <span>{audienceLabel(form.audienceMode)}</span>
              </div>
              <div className="text-sm font-bold text-[#111827] dark:text-[#F9FAFB]">{form.title}</div>
              <p className="text-[#64748B] dark:text-[#9CA3AF] leading-relaxed whitespace-pre-wrap">{form.message}</p>
              <div className="text-[11px] text-[#64748B] pt-1">
                Channels: {form.channels.map((channel) => channel === 'IN_APP' ? 'In-App' : 'Push').join(', ')}
                {' · '}Mode: {form.publishMode === 'PUBLISHED' ? 'Publish now' : form.publishMode}
                {form.publishMode === 'SCHEDULED' ? ` (${form.scheduledAt} IST)` : ''}
                {form.audienceIds.length > 0 ? ` · UUIDs: ${form.audienceIds.join(', ')}` : ''}
                {form.filterValue ? ` · Filter: ${form.filterValue}` : ''}
              </div>
            </div>

            <div className="grid grid-cols-2 sm:grid-cols-4 gap-2">
              <KpiCard label="Eligible recipients" value={preview?.eligibleRecipients ?? '—'} />
              <KpiCard label="Eligible push recipients" value={preview?.eligiblePushRecipients ?? '—'} />
              <KpiCard label="Eligible registered devices" value={preview?.eligiblePushDevices ?? '—'} />
              <KpiCard label="Users without eligible push device" value={preview?.recipientsWithoutEligiblePushDevice ?? '—'} />
            </div>
            <p className="text-[11px] text-[#64748B]">
              Preview counts are estimates at preview time. Final campaign expansion counts are authoritative.
              {preview?.pushSelected === false ? ' Push figures are zero because Push is not selected.' : ''}
            </p>

            <div className="flex items-center gap-2">
              <button
                type="button"
                onClick={() => { setPreviewStep(false); setPreview(null); }}
                disabled={submitting}
                className="flex-1 h-10 rounded-xl border border-[#E2E8F0] dark:border-[#374151] font-semibold"
              >
                Back to Edit
              </button>
              <button
                type="button"
                onClick={() => { void commitNotification(); }}
                disabled={submitting || formLoading}
                className="flex-1 h-10 rounded-xl bg-[#047857] text-white font-semibold inline-flex items-center justify-center gap-1.5 disabled:opacity-50"
              >
                {submitting ? <RefreshCw className="w-3.5 h-3.5 animate-spin" /> : <Send className="w-3.5 h-3.5" />}
                {submitting ? 'Submitting…'
                  : form.publishMode === 'PUBLISHED' ? 'Confirm & Publish'
                  : form.publishMode === 'SCHEDULED' ? 'Confirm Schedule'
                  : 'Save Draft'}
              </button>
            </div>
          </div>
        )}
      </ModalSheet>

      <ModalSheet
        open={Boolean(detailId)}
        onClose={() => {
          setDetailId(null);
          detailIdRef.current = null;
          setDetail(null);
          setDetailOwner(null);
        }}
        title={visibleDetail?.title || 'Campaign Details'}
        subtitle="Live campaign, in-app and device queue metrics"
        maxWidth="max-w-2xl"
      >
        {detailLoading && !visibleDetail ? (
          <p role="status" className="text-sm text-[#64748B]">Loading authorized campaign details…</p>
        ) : visibleDetail ? (
          <div className="space-y-4 text-xs">
            <div className="flex flex-wrap items-center justify-between gap-2">
              <span>{categoryForDisplay(visibleDetail.category)} · {audienceLabel(visibleDetail.audienceMode)}</span>
              <StatusText status={statusLabel(visibleDetail.status)} />
            </div>
            <p className="p-3 rounded-xl border border-[#E2E8F0] dark:border-[#374151] leading-relaxed whitespace-pre-wrap">
              {visibleDetail.message}
            </p>
            <div className="grid grid-cols-2 sm:grid-cols-3 gap-2">
              <KpiCard label="Eligible / expanded recipients" value={visibleDetail.recipientCount} />
              <KpiCard label="Visible in-app notifications" value={visibleDetail.visibleInAppNotifications} />
              <KpiCard label="In-app reads" value={visibleDetail.inAppReads} />
              <KpiCard label="In-app unread" value={visibleDetail.inAppUnread} />
              <KpiCard label="Recipients with push queued" value={visibleDetail.pushQueuedRecipients} />
              <KpiCard label="Device queue rows" value={visibleDetail.deviceQueueRows} />
              <KpiCard label="Pending devices" value={visibleDetail.pendingDevices} />
              <KpiCard label="Processing devices" value={visibleDetail.processingDevices} />
              <KpiCard label="FCM accepted" value={visibleDetail.fcmAccepted} tone="success" />
              <KpiCard label="Invalid tokens" value={visibleDetail.invalidTokens} tone="warning" />
              <KpiCard label="Failed devices" value={visibleDetail.failedDevices} tone="error" />
              <KpiCard label="Suppressed devices" value={visibleDetail.suppressedDevices} />
              <KpiCard label="Cancelled devices" value={visibleDetail.cancelledDevices} />
              <KpiCard label="Channels" value={visibleDetail.channels.map((channel) => channel === 'IN_APP' ? 'In-App' : 'Push').join(' + ')} />
            </div>
            <div className="space-y-1 text-[#64748B]">
              <p>Scheduled: {formatIst(visibleDetail.scheduledAt)}</p>
              <p>Published: {formatIst(visibleDetail.publishedAt)}</p>
              <p>Audience UUIDs: {visibleDetail.audienceIds.join(', ') || '—'}</p>
              {visibleDetail.filterValue && <p>Audience filter: {visibleDetail.filterValue}</p>}
            </div>
            <p className="p-3 rounded-xl border border-amber-400/30 bg-amber-50 dark:bg-amber-950/20 text-amber-800 dark:text-amber-200">
              FCM accepted means Firebase accepted the message. Actual handset receipt and display remain unconfirmed; current receipt status: {visibleDetail.handsetReceipt}.
            </p>
            <button type="button" onClick={() => { void loadDetail(visibleDetail.id); }} className="inline-flex items-center gap-1.5 underline font-semibold">
              <RefreshCw className="w-3.5 h-3.5" /> Refresh campaign details
            </button>
          </div>
        ) : (
          <div role="alert" className="text-sm text-red-700">
            Campaign details could not be loaded.
            <button type="button" className="ml-2 underline" onClick={() => { if (detailId) void loadDetail(detailId); }}>Retry</button>
          </div>
        )}
      </ModalSheet>

      <ConfirmDialog
        open={Boolean(cancelTarget)}
        onClose={() => setCancelTarget(null)}
        title={cancelTarget?.status === 'PUBLISHED' ? 'Withdraw Campaign' : 'Cancel Campaign'}
        description="This stops future eligible queue processing. Messages already accepted by FCM or dispatched to Android devices cannot be recalled."
        confirmLabel="Cancel Campaign"
        tone="warning"
        onConfirm={confirmCancellation}
      />
    </div>
  );
};
