import React, { useEffect, useState } from 'react';
import { propertyDialogButton } from './PropertyDialog';
import { FullScreenActionPage } from '../../components/ui/FullScreenActionPage';
import { InventoryPicker } from './InventoryPicker';
import { inventoryWrite, moneyInput, friendlyInventoryError } from './inventoryApi';
import type { InventoryKind, InventoryRow } from './inventoryApi';

export type InventoryEditKind = InventoryKind | 'rent' | 'addBeds';

const FACILITIES = [
  'attached_bathroom', 'balcony', 'window', 'ventilation', 'wifi',
  'wardrobe', 'study_table', 'chair', 'charging_socket', 'hot_water',
];

const FLOOR_PRESETS = [
  { label: 'Basement', floor_number: -1, display_order: -1 },
  { label: 'Ground Floor', floor_number: 0, display_order: 0 },
  { label: 'First Floor', floor_number: 1, display_order: 1 },
  { label: 'Second Floor', floor_number: 2, display_order: 2 },
  { label: 'Third Floor', floor_number: 3, display_order: 3 },
  { label: 'Fourth Floor', floor_number: 4, display_order: 4 },
  { label: 'Fifth Floor', floor_number: 5, display_order: 5 },
  { label: 'Terrace', floor_number: 99, display_order: 99 },
];

const SHARING_PRESETS = [
  { label: 'Single Sharing', capacity: 1 },
  { label: 'Double Sharing', capacity: 2 },
  { label: 'Triple Sharing', capacity: 3 },
  { label: 'Four Sharing', capacity: 4 },
  { label: 'Five Sharing', capacity: 5 },
  { label: 'Six Sharing', capacity: 6 },
  { label: 'Seven Sharing', capacity: 7 },
  { label: 'Eight Sharing', capacity: 8 },
];

const label = (value: string) => value.replaceAll('_', ' ');

export function InventoryEditor({
  propertyId, kind, row, defaults, stackLevel = 0, closing = false, onSaved, onClose,
}: {
  propertyId: string;
  kind: InventoryEditKind;
  row?: InventoryRow;
  defaults?: Record<string, unknown>;
  stackLevel?: number;
  closing?: boolean;
  onSaved: (newId?: string) => void;
  onClose: () => void;
}) {
  const [form, setForm] = useState<Record<string, unknown>>({
    active: true,
    status: kind === 'beds' ? 'AVAILABLE' : 'ACTIVE',
    capacity: 1,
    bed_type: 'SINGLE',
    floor_number: 0,
    display_order: 0,
    count: 1,
    facilities: {},
    ...defaults,
    ...row,
  });
  const [autoBeds, setAutoBeds] = useState(true);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  // Track whether active floors/sharing exist for room creation dependency guard
  const [hasActiveFloors, setHasActiveFloors] = useState<boolean | null>(null);
  const [hasActiveSharing, setHasActiveSharing] = useState<boolean | null>(null);

  const update = (key: string, value: unknown) =>
    setForm((current) => ({ ...current, [key]: value }));

  const field = (key: string, title: string, type = 'text', required = false) => (
    <label key={key} className="block min-w-0 text-sm font-medium">
      {title}
      <input
        type={type}
        required={required}
        value={String(form[key] ?? '')}
        onChange={(e) => update(key, e.target.value)}
        maxLength={type === 'text' ? 2000 : undefined}
        step={type === 'number' ? 1 : undefined}
        className="mt-1 min-h-11 w-full rounded-lg border bg-transparent px-3"
      />
    </label>
  );

  const rentField = (key: string, title: string, inheritedValue?: string | null, source?: string) => (
    <div key={key} className="space-y-1">
      <label className="block text-sm font-medium">
        {title}
        <input
          type="text"
          inputMode="decimal"
          value={String(form[key] ?? '')}
          onChange={(e) => update(key, e.target.value)}
          placeholder={inheritedValue ? `Inherited: ₹${inheritedValue}` : 'Leave blank to inherit'}
          className="mt-1 min-h-11 w-full rounded-lg border bg-transparent px-3"
        />
      </label>
      {inheritedValue && !form[key] && (
        <p className="text-xs text-slate-500">
          Effective: ₹{inheritedValue}
          {source ? ` (from ${source.toLowerCase()})` : ''}
        </p>
      )}
      {Boolean(form[key]) && (
        <button
          type="button"
          onClick={() => update(key, '')}
          className="text-xs text-emerald-700 underline dark:text-emerald-300"
        >
          Reset to inherited
        </button>
      )}
    </div>
  );

  const save = async (e: React.FormEvent) => {
    e.preventDefault();
    setBusy(true);
    setError('');
    try {
      if (kind === 'addBeds') {
        if (!form.room_id) throw new Error('Select a room.');
        const result = await inventoryWrite(propertyId, 'owner_create_inventory_beds_v1', {
          p_room_id: form.room_id,
          p_count: Number(form.count),
          p_label_prefix: form.label_prefix || null,
        });
        onSaved(typeof result === 'string' ? result : undefined);
        return;
      }

      const keys =
        kind === 'floors'
          ? ['name', 'floor_number', 'display_order', 'description', 'active']
          : kind === 'sharing'
            ? ['name', 'capacity', 'active', 'monthly_rent', 'daily_rent', 'security_deposit']
            : kind === 'rooms'
              ? ['floor_id', 'sharing_type_id', 'room_number', 'name', 'description', 'capacity', 'ac', 'facilities', 'status', 'monthly_rent', 'daily_rent', 'security_deposit']
              : kind === 'beds'
                ? ['label', 'bed_type', 'status', 'notes', 'monthly_rent', 'daily_rent', 'security_deposit']
                : ['monthly_rent', 'daily_rent', 'security_deposit'];

      const patch: Record<string, unknown> = {};
      for (const key of keys) {
        if (['monthly_rent', 'daily_rent', 'security_deposit'].includes(key)) {
          patch[key] = moneyInput(form[key]);
        } else if (['capacity', 'floor_number', 'display_order'].includes(key)) {
          const n = Number(form[key]);
          if (!Number.isInteger(n)) throw new Error(`${label(key)} must be a whole number`);
          patch[key] = n;
        } else if (['active', 'ac'].includes(key)) {
          patch[key] = form[key] === true;
        } else if (key === 'facilities') {
          patch[key] = form[key] ?? {};
        } else {
          patch[key] = form[key] ?? null;
        }
      }

      // Validate room dependencies before submitting
      if (kind === 'rooms' && !row) {
        if (!patch.floor_id) throw new Error('Select an active floor before creating a room.');
        if (!patch.sharing_type_id) throw new Error('Select an active sharing type before creating a room.');
      }

      let newId: string | undefined;
      if (kind === 'rent') {
        await inventoryWrite(propertyId, 'owner_save_inventory_rent_v1', { p_patch: patch });
      } else if (kind === 'rooms' && !row) {
        const result = await inventoryWrite(propertyId, 'owner_create_inventory_room_v1', {
          p_patch: patch,
          p_create_beds: autoBeds,
        });
        newId = typeof result === 'string' ? result : undefined;
      } else {
        const kindMap: Record<string, string> = {
          floors: 'floor', sharing: 'sharing', rooms: 'room', beds: 'bed',
        };
        const result = await inventoryWrite(
          propertyId,
          `owner_save_inventory_${kindMap[kind]}_v1`,
          { p_id: row?.id ?? null, p_patch: patch },
        );
        newId = typeof result === 'string' ? result : undefined;
      }
      onSaved(newId);
    } catch (reason) {
      const msg = reason instanceof Error ? reason.message : 'Save failed';
      setError(friendlyInventoryError(msg));
    } finally {
      setBusy(false);
    }
  };

  const isRoomCreate = kind === 'rooms' && !row;
  const canSubmitRoom = !isRoomCreate || (
    Boolean(form.floor_id) && Boolean(form.sharing_type_id)
  );

  const title = `${row ? 'Edit' : 'Add'} ${kind === 'addBeds' ? 'Beds' : kind === 'rent' ? 'Rent Settings' : kind.charAt(0).toUpperCase() + kind.slice(1)}`;

  return (
    <FullScreenActionPage
      title={title}
      description="Operational inventory is saved immediately and does not affect property approval."
      stackLevel={stackLevel}
      closing={closing}
      closeDisabled={busy || closing}
      footer={(closePage) => (
        <>
          <button type="button" disabled={busy || closing} onClick={closePage}>
            Cancel
          </button>
          <button
            type="submit"
            form="inventory-editor-form"
            disabled={busy || closing || (isRoomCreate && !canSubmitRoom)}
          >
            {busy ? 'Saving…' : 'Save'}
          </button>
        </>
      )}
      onClose={onClose}
    >
      <form id="inventory-editor-form" onSubmit={(e) => void save(e)} className="space-y-4">

        {/* Floor presets */}
        {kind === 'floors' && !row && (
          <div>
            <p className="mb-2 text-sm font-medium">Quick presets</p>
            <div className="flex flex-wrap gap-2">
              {FLOOR_PRESETS.map((preset) => (
                <button
                  key={preset.label}
                  type="button"
                  onClick={() => setForm((f) => ({
                    ...f,
                    name: preset.label,
                    floor_number: preset.floor_number,
                    display_order: preset.display_order,
                  }))}
                  className={propertyDialogButton}
                >
                  {preset.label}
                </button>
              ))}
            </div>
          </div>
        )}

        {/* Sharing presets */}
        {kind === 'sharing' && !row && (
          <div>
            <p className="mb-2 text-sm font-medium">Quick presets</p>
            <div className="flex flex-wrap gap-2">
              {SHARING_PRESETS.map((preset) => (
                <button
                  key={preset.label}
                  type="button"
                  onClick={() => setForm((f) => ({
                    ...f,
                    name: preset.label,
                    capacity: preset.capacity,
                  }))}
                  className={propertyDialogButton}
                >
                  {preset.label}
                </button>
              ))}
              <button
                type="button"
                onClick={() => setForm((f) => ({ ...f, name: 'Custom Sharing', capacity: 1 }))}
                className={propertyDialogButton}
              >
                Custom
              </button>
            </div>
          </div>
        )}

        {/* Name field */}
        {(kind === 'floors' || kind === 'sharing') && field('name', 'Name', 'text', true)}

        {/* Floor-specific fields */}
        {kind === 'floors' && (
          <>
            <div className="grid gap-3 sm:grid-cols-2">
              {field('floor_number', 'Floor number (negative for basement)', 'number', true)}
              {field('display_order', 'Display order', 'number', true)}
            </div>
            <p className="text-xs text-slate-500">
              Ground Floor = 0, Basement = -1. Display order controls sort position.
            </p>
            {field('description', 'Description (optional)')}
            <label className="flex min-h-11 items-center gap-2">
              <input
                type="checkbox"
                checked={form.active === true}
                onChange={(e) => update('active', e.target.checked)}
              />
              Active (inactive floors cannot have active rooms)
            </label>
          </>
        )}

        {/* Sharing-specific fields */}
        {kind === 'sharing' && (
          <>
            {field('capacity', 'Bed capacity (1–1000)', 'number', true)}
            <p className="text-xs text-slate-500">
              Room capacity cannot exceed sharing capacity. Reduce capacity only after archiving excess rooms.
            </p>
            <label className="flex min-h-11 items-center gap-2">
              <input
                type="checkbox"
                checked={form.active === true}
                onChange={(e) => update('active', e.target.checked)}
              />
              Active (inactive sharing types cannot be used for new rooms)
            </label>
          </>
        )}

        {/* Room fields */}
        {kind === 'rooms' && (
          <>
            {/* Floor picker — activeOnly required by M26 guard */}
            {!row && (
              <InventoryPicker
                propertyId={propertyId}
                kind="floors"
                label="Floor *"
                value={String(form.floor_id ?? '')}
                activeOnly
                onCountChange={(count) => setHasActiveFloors(count > 0)}
                onChange={(id) => update('floor_id', id)}
                emptyAction={
                  <p className="rounded-lg bg-amber-50 p-3 text-sm text-amber-800 dark:bg-amber-950/30 dark:text-amber-200">
                    No active floors found. Create a floor first before adding a room.
                  </p>
                }
              />
            )}

            {/* Sharing type picker — activeOnly required by M26 guard */}
            <InventoryPicker
              propertyId={propertyId}
              kind="sharing"
              label="Sharing type *"
              value={String(form.sharing_type_id ?? '')}
              activeOnly
              onCountChange={(count) => setHasActiveSharing(count > 0)}
              onChange={(id, selected) =>
                setForm((f) => ({
                  ...f,
                  sharing_type_id: id,
                  ...(!row && selected ? { capacity: selected.capacity } : {}),
                }))
              }
              emptyAction={
                <p className="rounded-lg bg-amber-50 p-3 text-sm text-amber-800 dark:bg-amber-950/30 dark:text-amber-200">
                  No active sharing types found. Create a sharing type first before adding a room.
                </p>
              }
            />

            {field('room_number', 'Room number', 'text', true)}
            {field('name', 'Room name (optional)')}
            {field('description', 'Description (optional)')}
            {field('capacity', 'Bed capacity (1–1000)', 'number', true)}
            <p className="text-xs text-slate-500">
              Capacity cannot exceed the selected sharing type capacity.
            </p>

            <label className="flex min-h-11 items-center gap-2">
              <input
                type="checkbox"
                checked={form.ac === true}
                onChange={(e) => update('ac', e.target.checked)}
              />
              AC room (unchecked = Non-AC)
            </label>

            <fieldset>
              <legend className="text-sm font-semibold">Room facilities</legend>
              <div className="mt-2 grid grid-cols-2 gap-2">
                {FACILITIES.map((key) => (
                  <label key={key} className="flex min-h-11 items-center gap-2 text-sm">
                    <input
                      type="checkbox"
                      checked={(form.facilities as Record<string, boolean>)?.[key] === true}
                      onChange={(e) =>
                        update('facilities', {
                          ...(form.facilities as object),
                          [key]: e.target.checked,
                        })
                      }
                    />
                    {label(key)}
                  </label>
                ))}
              </div>
            </fieldset>

            <label className="block text-sm font-medium">
              Room status
              <select
                value={String(form.status ?? 'ACTIVE')}
                onChange={(e) => update('status', e.target.value)}
                className="mt-1 min-h-11 w-full rounded-lg border bg-white px-3 dark:bg-slate-900"
              >
                <option value="ACTIVE">ACTIVE</option>
                <option value="INACTIVE">INACTIVE</option>
                <option value="MAINTENANCE">MAINTENANCE</option>
              </select>
            </label>

            {!row && (
              <label className="flex min-h-11 items-center gap-2">
                <input
                  type="checkbox"
                  checked={autoBeds}
                  onChange={(e) => setAutoBeds(e.target.checked)}
                />
                Automatically create beds to capacity
              </label>
            )}
          </>
        )}

        {/* Bed fields */}
        {kind === 'beds' && (
          <>
            <p className="break-all text-xs text-slate-500">Permanent bed code: {row?.code}</p>
            {field('label', 'Bed label', 'text', true)}
            <label className="block text-sm font-medium">
              Bed type
              <select
                value={String(form.bed_type ?? 'SINGLE')}
                onChange={(e) => update('bed_type', e.target.value)}
                className="mt-1 min-h-11 w-full rounded-lg border bg-white px-3 dark:bg-slate-900"
              >
                <option value="SINGLE">Single</option>
                <option value="BUNK_UPPER">Bunk Upper</option>
                <option value="BUNK_LOWER">Bunk Lower</option>
                <option value="CUSTOM">Custom</option>
              </select>
            </label>
            <label className="block text-sm font-medium">
              Operational status
              <select
                value={String(form.status ?? 'AVAILABLE')}
                onChange={(e) => update('status', e.target.value)}
                className="mt-1 min-h-11 w-full rounded-lg border bg-white px-3 dark:bg-slate-900"
              >
                {row?.status === 'RESERVED' && (
                  <option value="RESERVED" disabled>RESERVED (legacy — release only)</option>
                )}
                <option value="AVAILABLE">AVAILABLE</option>
                <option value="MAINTENANCE">MAINTENANCE</option>
                <option value="INACTIVE">INACTIVE</option>
              </select>
            </label>
            <p className="text-xs text-slate-500">
              Occupied status requires a tenant assignment. RESERVED cannot be manually assigned.
            </p>
            {field('notes', 'Private owner notes')}
          </>
        )}

        {/* Add beds */}
        {kind === 'addBeds' && (
          <>
            <InventoryPicker
              propertyId={propertyId}
              kind="rooms"
              label="Room"
              value={String(form.room_id ?? '')}
              onChange={(id) => update('room_id', id)}
            />
            {field('count', 'Number of beds to create (1–1000)', 'number', true)}
            {field('label_prefix', 'Label prefix (optional, defaults to room number)')}
            <p className="text-xs text-slate-500">
              Beds start as AVAILABLE. The entire batch is rejected if it exceeds room capacity.
            </p>
          </>
        )}

        {/* INR pricing */}
        {['sharing', 'rooms', 'beds', 'rent'].includes(kind) && (
          <fieldset className="space-y-3">
            <legend className="font-semibold">INR pricing (per bed)</legend>
            <p className="text-xs text-slate-500">
              Blank = inherit from parent. 0 is an explicit zero. Inheritance: bed → room → sharing → property.
            </p>
            {rentField(
              'monthly_rent',
              'Monthly rent per bed (₹)',
              kind === 'beds' ? String(row?.effective_monthly_rent ?? '') : undefined,
              kind === 'beds' ? row?.monthly_source : undefined,
            )}
            {rentField(
              'daily_rent',
              'Daily rent per bed (₹)',
              kind === 'beds' ? String(row?.effective_daily_rent ?? '') : undefined,
              kind === 'beds' ? row?.daily_source : undefined,
            )}
            {rentField(
              'security_deposit',
              'Security deposit (₹)',
              kind === 'beds' ? String(row?.effective_security_deposit ?? '') : undefined,
              kind === 'beds' ? row?.deposit_source : undefined,
            )}
          </fieldset>
        )}

        {/* Dependency warning for room creation */}
        {isRoomCreate && hasActiveFloors === false && (
          <p role="alert" className="rounded-lg bg-amber-50 p-3 text-sm text-amber-800 dark:bg-amber-950/30 dark:text-amber-200">
            Create at least one active floor before adding a room.
          </p>
        )}
        {isRoomCreate && hasActiveSharing === false && (
          <p role="alert" className="rounded-lg bg-amber-50 p-3 text-sm text-amber-800 dark:bg-amber-950/30 dark:text-amber-200">
            Create at least one active sharing type before adding a room.
          </p>
        )}

        {error && (
          <p role="alert" className="rounded-lg bg-red-50 p-3 text-sm text-red-700 dark:bg-red-950/30 dark:text-red-300">
            {error}
          </p>
        )}

      </form>
    </FullScreenActionPage>
  );
}
