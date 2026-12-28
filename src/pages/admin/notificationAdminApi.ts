import { supabase } from '../../lib/supabase';

export type NotificationChannel = 'IN_APP' | 'PUSH';
export type CampaignStatus =
  | 'DRAFT'
  | 'SCHEDULED'
  | 'EXPANDING'
  | 'PUBLISHED'
  | 'CANCELLED'
  | 'WITHDRAWN'
  | 'FAILED';

export type AudienceMode =
  | 'ALL_ELIGIBLE_USERS'
  | 'ALL_OWNERS'
  | 'ALL_TENANTS'
  | 'SPECIFIC_CITY_USERS'
  | 'PROPERTY_OWNERS'
  | 'PROPERTY_TENANTS'
  | 'INDIVIDUAL_USER'
  | 'SELECTED_USERS'
  | 'SELECTED_PROPERTIES';

export interface CampaignRow {
  id: string;
  title: string;
  message: string;
  category: string;
  audience_mode: AudienceMode;
  audience_ids: string[];
  filter_value: string | null;
  channels: NotificationChannel[];
  status: CampaignStatus;
  scheduled_at: string | null;
  published_at: string | null;
  created_at: string;
  updated_at: string;
  recipient_count: number;
  devices_expanded: number;
  processing_started_at: string | null;
  processing_lease_until: string | null;
  push_queued_recipients: number;
  visible_in_app_count: number;
  in_app_read_count: number;
  pending_devices: number;
  processing_devices: number;
  accepted_devices: number;
  invalid_devices: number;
  failed_devices: number;
  suppressed_devices: number;
  cancelled_devices: number;
  last_queue_update: string | null;
}

export interface CampaignPage {
  items: CampaignRow[];
  total: number;
  page: number;
  pageSize: number;
}

export interface CampaignStats {
  totalCampaigns: number;
  publishedCampaigns: number;
  expandingCampaigns: number;
  scheduledCampaigns: number;
  draftCampaigns: number;
  cancelledCampaigns: number;
  failedCampaigns: number;
  failedPushDevices: number;
  invalidPushDevices: number;
  pendingPushDevices: number;
  processingPushDevices: number;
  inAppReads: number;
}

export interface AudienceOption {
  id: string;
  name: string;
  role?: 'OWNER' | 'TENANT';
  city: string | null;
}

export interface AudiencePreview {
  eligibleRecipients: number;
  eligiblePushRecipients: number;
  eligiblePushDevices: number;
  recipientsWithoutEligiblePushDevice: number;
  pushSelected: boolean;
  previewIsEstimate: boolean;
}

export interface CampaignDetail {
  id: string;
  title: string;
  message: string;
  category: string;
  audienceMode: AudienceMode;
  audienceIds: string[];
  filterValue: string | null;
  channels: NotificationChannel[];
  status: CampaignStatus;
  scheduledAt: string | null;
  publishedAt: string | null;
  createdAt: string;
  updatedAt: string;
  recipientCount: number;
  visibleInAppNotifications: number;
  inAppReads: number;
  inAppUnread: number;
  pushQueuedRecipients: number;
  deviceQueueRows: number;
  pendingDevices: number;
  processingDevices: number;
  fcmAccepted: number;
  invalidTokens: number;
  failedDevices: number;
  suppressedDevices: number;
  cancelledDevices: number;
  handsetReceipt: 'UNCONFIRMED';
}

export interface CampaignExportResponse {
  rows: Array<Record<string, unknown>>;
  total: number;
  truncated: boolean;
  maximumRows?: number;
}

async function rpc<T>(name: string, args?: Record<string, unknown>): Promise<T> {
  const { data, error } = await supabase.rpc(name, args);
  if (error) throw error;
  if (data === null || data === undefined) {
    throw new Error(`The ${name} request returned no data.`);
  }
  return data as T;
}

export function listCampaigns(args: {
  page: number;
  pageSize: number;
  search: string;
  status: string | null;
  sortBy: string;
  sortDir: 'asc' | 'desc';
}) {
  return rpc<CampaignPage>('admin_notification_live_list_v1', {
    p_page: args.page,
    p_page_size: args.pageSize,
    p_search: args.search || null,
    p_status: args.status,
    p_sort_by: args.sortBy,
    p_sort_dir: args.sortDir,
  });
}

export function loadCampaignStats() {
  return rpc<CampaignStats>('admin_notification_live_stats_v1');
}

export function searchAudience(kind: string, search: string) {
  return rpc<AudienceOption[]>('admin_notification_audience_search_v1', {
    p_kind: kind,
    p_search: search || null,
    p_limit: 30,
  });
}

export function previewAudience(args: {
  title: string;
  message: string;
  audienceMode: AudienceMode;
  audienceIds: string[];
  filterValue: string | null;
  category: string;
  channels: NotificationChannel[];
}) {
  return rpc<AudiencePreview>('admin_notification_live_preview_v1', {
    p_title: args.title,
    p_message: args.message,
    p_audience_mode: args.audienceMode,
    p_audience_ids: args.audienceIds,
    p_filter_value: args.filterValue,
    p_category: args.category,
    p_channels: args.channels,
  });
}

export function loadCampaignDetail(id: string) {
  return rpc<CampaignDetail>('admin_notification_live_detail_v1', {
    p_campaign_id: id,
  });
}

export function createCampaign(args: {
  title: string;
  message: string;
  category: string;
  audienceMode: AudienceMode;
  audienceIds: string[];
  filterValue: string | null;
  channels: NotificationChannel[];
  status: 'DRAFT' | 'SCHEDULED' | 'PUBLISHED';
  scheduledAt: string | null;
  idempotencyKey: string;
}) {
  return rpc<{ id: string; status?: CampaignStatus; duplicate?: boolean }>(
    'admin_notification_publish_v1',
    {
      p_title: args.title,
      p_message: args.message,
      p_category: args.category,
      p_audience_mode: args.audienceMode,
      p_audience_ids: args.audienceIds,
      p_filter_value: args.filterValue,
      p_channels: args.channels,
      p_status: args.status,
      p_scheduled_at: args.scheduledAt,
      p_idempotency_key: args.idempotencyKey,
    },
  );
}

export function updateCampaignDraft(args: {
  id: string;
  expectedUpdatedAt: string;
  title: string;
  message: string;
  category: string;
  audienceMode: AudienceMode;
  audienceIds: string[];
  filterValue: string | null;
  channels: NotificationChannel[];
  status: 'DRAFT' | 'SCHEDULED' | 'PUBLISHED';
  scheduledAt: string | null;
  idempotencyKey: string | null;
}) {
  return rpc<{
    id: string;
    status: CampaignStatus;
    updatedAt: string;
    duplicate: boolean;
  }>('admin_notification_draft_update_v1', {
    p_campaign_id: args.id,
    p_expected_updated_at: args.expectedUpdatedAt,
    p_title: args.title,
    p_message: args.message,
    p_category: args.category,
    p_audience_mode: args.audienceMode,
    p_audience_ids: args.audienceIds,
    p_filter_value: args.filterValue,
    p_channels: args.channels,
    p_status: args.status,
    p_scheduled_at: args.scheduledAt,
    p_idempotency_key: args.idempotencyKey,
  });
}

export function duplicateCampaign(id: string, idempotencyKey: string) {
  return rpc<{ id: string; status: CampaignStatus; duplicate?: boolean }>(
    'admin_notification_duplicate_v1',
    { p_campaign_id: id, p_idempotency_key: idempotencyKey },
  );
}

export function cancelCampaign(id: string) {
  return rpc<{ id: string; status: CampaignStatus; cancelledDevices?: number }>(
    'admin_notification_cancel_v2',
    { p_campaign_id: id },
  );
}

export function exportCampaigns(search: string, status: string | null) {
  return rpc<CampaignExportResponse>('admin_notification_export_v1', {
    p_search: search || null,
    p_status: status,
    p_limit: 5000,
  });
}
