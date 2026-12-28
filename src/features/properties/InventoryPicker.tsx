import React, { useEffect, useState } from 'react';
import { inventoryPage } from './inventoryApi';
import type { InventoryKind, InventoryRow } from './inventoryApi';

/**
 * Bounded searchable selector for floors, sharing types, rooms or beds.
 * Pass activeOnly=true to restrict to active, non-archived records (required
 * for room/bed creation dependency selectors per the M26 guard contract).
 * Pass onCountChange to receive the count of available options (used to show
 * dependency warnings when no active floors or sharing types exist).
 */
export function InventoryPicker({
  propertyId,
  kind,
  value,
  onChange,
  label,
  floorId,
  activeOnly = false,
  placeholder,
  onCountChange,
  emptyAction,
}: {
  propertyId: string;
  kind: InventoryKind;
  value: string;
  onChange: (id: string, row?: InventoryRow) => void;
  label: string;
  floorId?: string;
  activeOnly?: boolean;
  placeholder?: string;
  onCountChange?: (count: number) => void;
  emptyAction?: React.ReactNode;
}) {
  const [rows, setRows] = useState<InventoryRow[]>([]);
  const [search, setSearch] = useState('');
  const [page, setPage] = useState(0);
  const [total, setTotal] = useState(0);
  const [error, setError] = useState('');
  const [loading, setLoading] = useState(false);

  useEffect(() => {
    let active = true;
    setLoading(true);
    const timer = window.setTimeout(() => {
      void inventoryPage(
        propertyId,
        kind,
        page * 50,
        { search, ...(floorId ? { floorId } : {}) },
        50,
      )
        .then((result) => {
          if (!active) return;
          const items = activeOnly
            ? result.items.filter(
                (r) => r.archived_at == null && r.active !== false,
              )
            : result.items;
          setRows(items);
          setTotal(result.totalCount);
          setError('');
          onCountChange?.(items.length);
        })
        .catch((reason: unknown) => {
          if (active) setError(reason instanceof Error ? reason.message : 'Options unavailable');
        })
        .finally(() => {
          if (active) setLoading(false);
        });
    }, 250);
    return () => {
      active = false;
      window.clearTimeout(timer);
    };
  }, [propertyId, kind, page, search, floorId, activeOnly]); // eslint-disable-line react-hooks/exhaustive-deps

  const selectedRow = rows.find((r) => r.id === value);

  return (
    <fieldset className="min-w-0 space-y-1">
      <legend className="text-sm font-medium">{label}</legend>
      <input
        aria-label={`Search ${label}`}
        placeholder={`Search ${label}`}
        value={search}
        onChange={(e) => {
          setSearch(e.target.value);
          setPage(0);
        }}
        className="min-h-11 w-full rounded-lg border bg-transparent px-2"
      />
      <select
        aria-label={label}
        value={value}
        onChange={(e) => onChange(e.target.value, rows.find((r) => r.id === e.target.value))}
        className="min-h-11 w-full rounded-lg border bg-white px-2 dark:bg-slate-900"
      >
        <option value="">{placeholder ?? `Select ${label}`}</option>
        {value && !selectedRow && <option value={value}>Current selection</option>}
        {rows.map((r) => (
          <option key={r.id} value={r.id}>
            {r.name || r.room_number || r.label}
            {r.capacity != null ? ` (capacity ${r.capacity})` : ''}
            {kind === 'floors' && r.floor_number != null ? ` — floor ${r.floor_number}` : ''}
          </option>
        ))}
      </select>
      {loading && <p role="status" className="text-xs text-slate-500">Loading…</p>}
      {error && <p role="alert" className="text-xs text-red-600">{error}</p>}
      {!loading && !error && rows.length === 0 && value === '' && (
        emptyAction ?? (
          <p className="text-xs text-amber-600 dark:text-amber-400">
            No {activeOnly ? 'active ' : ''}{kind} found for this property.
          </p>
        )
      )}
      {total > 50 && (
        <div className="flex justify-between text-xs">
          <button
            type="button"
            disabled={!page}
            onClick={() => setPage((v) => v - 1)}
            className="min-h-11 disabled:opacity-40"
          >
            Previous options
          </button>
          <button
            type="button"
            disabled={(page + 1) * 50 >= total}
            onClick={() => setPage((v) => v + 1)}
            className="min-h-11 disabled:opacity-40"
          >
            More options
          </button>
        </div>
      )}
    </fieldset>
  );
}
