import { cachedRpc } from './propertyApi';
import { supabase } from '../../lib/supabase';
import { queryClient } from '../../lib/queryClient';

export type InventoryKind = 'floors' | 'sharing' | 'rooms' | 'beds';
export interface UpcomingAvailability { date: string; count: number; sharingTypeId?: string; sharingTypeName?: string }
export type InventoryRow = {
  occupancy_status?: string; available_now?: boolean; occupant_name?: string | null;
  occupant_stay_type?: string | null; occupant_joining_date?: string | null; occupant_days?: number | null;
  planned_checkout?: string | null; expected_availability_date?: string | null; next_reservation_date?: string | null;
  checkout_overdue_days?: number; checkout_due_today?: boolean; completed_days?: number | null; remaining_days?: number | null;
  reservation_conflict?: boolean; reservation_count?: number;
  id: string; property_id: string; name?: string; floor_number?: number; display_order?: number;
  description?: string | null; active?: boolean; archived_at?: string | null; capacity?: number;
  room_number?: string; floor_id?: string; room_id?: string; sharing_type_id?: string; ac?: boolean;
  facilities?: Record<string, boolean>; status?: string; effective_status?: string; code?: string;
  label?: string; bed_type?: string; notes?: string | null;
  monthly_rent?: string | number | null; daily_rent?: string | number | null;
  security_deposit?: string | number | null;
  effective_monthly_rent?: string | null; effective_daily_rent?: string | null;
  effective_security_deposit?: string | null;
  monthly_source?: string; daily_source?: string; deposit_source?: string;
  floor_name?: string; sharing_name?: string;
  totalRooms?: number; totalBeds?: number; availableBeds?: number; occupiedBeds?: number;
  reservedBeds?: number; maintenanceBeds?: number; inactiveBeds?: number; occupancyPercent?: number;
};
export interface InventorySummary {
  totalOperationalBeds?: number; futureReservedBeds?: number; upcomingVacancies?: number;
  checkoutOverdue?: number; checkoutDueToday?: number; reservationConflicts?: number;
  upcomingAvailability?: UpcomingAvailability[]; availabilityAsOf?: string;
  totalFloors: number; totalRooms: number; totalBeds: number; availableBeds: number;
  occupiedBeds: number; reservedBeds: number; maintenanceBeds: number; inactiveBeds: number;
  occupancyPercent: number;
  rentSettings: Pick<InventoryRow, 'monthly_rent' | 'daily_rent' | 'security_deposit'> | null;
  minRent: string | null; maxRent: string | null;
}
export interface PublicInventory {
  dailyAvailableNow?: number; monthlyAvailableNow?: number; availabilityAsOf?: string;
  nextExpectedAvailabilityDate?: string | null;
  availableBeds: number;
  sharingTypes: {
    name: string; capacity: number; availableBeds: number;
    sharingTypeId?: string; totalOperationalBeds?: number; dailyAvailableNow?: number; monthlyAvailableNow?: number;
    nextExpectedAvailabilityDate?: string | null; upcomingAvailability?: UpcomingAvailability[];
    minRent: string | null; maxRent: string | null;
    dailyMinRent: string | null; dailyMaxRent: string | null;
    acAvailable: boolean; facilities: string[];
  }[];
}

export const inventorySummary = (propertyId: string) =>
  cachedRpc<InventorySummary>('get_property_inventory_summary_v1', { p_property_id: propertyId }, 0);

export const inventoryPage = (
  propertyId: string,
  kind: InventoryKind,
  offset = 0,
  filters: Record<string, string> = {},
  limit = 24,
) =>
  cachedRpc<{ items: InventoryRow[]; totalCount: number }>('list_property_inventory_v1', {
    p_property_id: propertyId,
    p_kind: kind,
    p_limit: limit,
    p_offset: offset,
    p_filters: filters,
  }, 0);

export const publicInventory = (propertyId: string) =>
  cachedRpc<PublicInventory | null>('get_public_property_inventory_v2', {
    p_property_id: propertyId,
  }, 0);

export const publicInventoryBatch = (propertyIds: string[]) =>
  cachedRpc<Record<string, PublicInventory | null>>('get_public_property_availability_batch_v1', {
    p_property_ids: [...new Set(propertyIds)].slice(0, 50),
  }, 0);

export async function invalidateInventory(propertyId: string): Promise<void> {
  await queryClient.invalidateQueries({
    predicate: (query) => {
      const args = query.queryKey[3] as Record<string, unknown> | undefined;
      return query.queryKey[0] === 'property' && (args?.p_property_id === propertyId ||
        (Array.isArray(args?.p_property_ids) && args.p_property_ids.includes(propertyId)));
    },
  });
  window.dispatchEvent(new Event('inventory-updated'));
}

export async function inventoryWrite(
  propertyId: string,
  name: string,
  args: Record<string, unknown>,
): Promise<unknown> {
  const { data, error } = await supabase.rpc(name, { p_property_id: propertyId, ...args });
  if (error) throw new Error(error.message);
  await invalidateInventory(propertyId);
  return data;
}

/** Decimal strings go unchanged to PostgreSQL NUMERIC. No floating-point money arithmetic. */
export function moneyInput(value: unknown): string | null {
  if (value === '' || value == null) return null;
  const text = String(value).trim();
  if (!/^\d{1,10}(\.\d{1,2})?$/.test(text))
    throw new Error(
      'Use a non-negative INR amount with at most two decimal places. Leave blank to inherit.',
    );
  return text;
}

export const moneyDisplay = (value: unknown): string =>
  value == null || value === '' ? '—' : `₹${String(value)}`;

export const moneyDisplayFull = (value: unknown, source?: string): string => {
  if (value == null || value === '') return 'Not configured (inherit)';
  const sourceLabel =
    source === 'BED'
      ? ' (bed override)'
      : source === 'ROOM'
        ? ' (room override)'
        : source === 'SHARING'
          ? ' (sharing override)'
          : source === 'PROPERTY'
            ? ' (property default)'
            : '';
  return `₹${String(value)}${sourceLabel}`;
};

export function friendlyInventoryError(message: string): string {
  if (message.includes('Floor/sharing configuration does not belong'))
    return 'The selected floor or sharing type is inactive or does not belong to this property. Ensure both are active before creating a room.';
  if (message.includes('Room capacity exceeded'))
    return 'This room has reached its maximum bed capacity.';
  if (message.includes('bed with this label') || message.includes('A bed with this label'))
    return 'A bed with this label already exists in this room. Use a different label.';
  if (message.includes('Room capacity cannot exceed sharing'))
    return 'Room capacity cannot exceed the selected sharing type capacity.';
  if (message.includes('Capacity is below the existing bed'))
    return 'Cannot reduce capacity below the number of existing beds. Archive beds first.';
  if (message.includes('Sharing capacity cannot be below'))
    return 'Sharing capacity cannot be reduced below the capacity of existing rooms. Edit or archive rooms first.';
  if (message.includes('Archive all beds in this room'))
    return 'Archive all beds in this room before archiving the room.';
  if (message.includes('Archive all rooms on this floor'))
    return 'Archive all rooms on this floor before archiving the floor.';
  if (message.includes('Archive all rooms using this sharing'))
    return 'Archive all rooms using this sharing type before archiving it.';
  if (message.includes('Occupied or reserved beds cannot be archived'))
    return 'This bed is occupied or reserved and cannot be archived.';
  if (message.includes('Occupied status requires'))
    return 'Occupied status is managed by the tenant assignment workflow.';
  if (message.includes('Active owner and eligible approved'))
    return 'You do not have permission to manage this property.';
  if (message.includes('duplicate') || message.includes('unique'))
    return 'A record with this name or number already exists. Use a different value.';
  if (message.includes('New beds require an active room and floor'))
    return 'New beds require an active room on an active floor.';
  if (message.includes('Cannot reactivate a bed'))
    return 'Cannot reactivate a bed while its room or floor is inactive or archived.';
  if (message.includes('Inactive rooms cannot retain'))
    return 'Deactivate or archive the beds in this room before deactivating the room.';
  if (message.includes('Sharing type is used by existing rooms'))
    return 'Archive all rooms using this sharing type before archiving or deactivating it.';
  if (message.includes('Inactive or archived floors cannot retain active rooms'))
    return 'Deactivate or archive all active rooms on this floor before deactivating it.';
  if (message.includes('Inactive or archived floors cannot retain active beds'))
    return 'Deactivate all active beds on this floor before deactivating it.';
  if (message.includes('Room has occupied or reserved beds'))
    return 'This room has occupied or reserved beds. Release them before changing room status.';
  if (message.includes('Room floor cannot change'))
    return 'A room cannot be moved to a different floor.';
  if (message.includes('Inventory record not found'))
    return 'This inventory record was not found or you do not have access.';
  if (message.includes('Room not found'))
    return 'The selected room was not found. Refresh and try again.';
  if (message.includes('Invalid floor fields') || message.includes('Invalid sharing fields') ||
      message.includes('Invalid room fields') || message.includes('Invalid bed fields'))
    return 'Some fields contain invalid values. Check your input and try again.';
  return message;
}
