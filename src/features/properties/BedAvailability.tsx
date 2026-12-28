import React, { useEffect, useState } from 'react';
import { inventoryPage, type InventoryRow, type UpcomingAvailability } from './inventoryApi';
import { availabilityDate } from './availability';

export function BedAvailability({ bed }: { bed: InventoryRow }) {
  return <div className="mt-3 space-y-1 rounded-lg bg-slate-50 p-3 text-xs dark:bg-slate-800">
    {bed.available_now && <p className="font-semibold text-emerald-700 dark:text-emerald-300">Available Now</p>}
    {bed.occupant_name && <><p className="font-semibold">Current tenant: {bed.occupant_name}</p><p>{bed.occupant_stay_type === 'DAILY' ? 'Daily' : 'Monthly'} stay &middot; Joined {availabilityDate(bed.occupant_joining_date)}</p></>}
    {bed.occupant_stay_type === 'DAILY' && <>
      <p>{bed.occupant_days} stay days &middot; {bed.completed_days} completed &middot; {bed.remaining_days} remaining</p>
      <p>Planned checkout: {availabilityDate(bed.planned_checkout)}</p>
    </>}
    {bed.occupant_stay_type === 'MONTHLY' && <p>Occupied &mdash; Checkout not scheduled</p>}
    {bed.expected_availability_date && <p>Expected availability: {availabilityDate(bed.expected_availability_date)}. Subject to actual checkout.</p>}
    {bed.checkout_due_today && <p className="text-amber-700 dark:text-amber-300">Checkout due today. Still occupied.</p>}
    {(bed.checkout_overdue_days ?? 0) > 0 && <p className="font-semibold text-red-700 dark:text-red-300">Checkout overdue by {bed.checkout_overdue_days} days. Still occupied.</p>}
    {bed.next_reservation_date && <p>Next reservation: {availabilityDate(bed.next_reservation_date)}</p>}
    {bed.reservation_conflict && <p role="status" className="font-semibold text-red-700 dark:text-red-300">Reservation conflict. Resolve occupancy or inventory before joining.</p>}
  </div>;
}

export function UpcomingVacancies({ propertyId, groups }: { propertyId: string; groups: UpcomingAvailability[] }) {
  const [selected, setSelected] = useState<UpcomingAvailability | null>(null);
  const [page, setPage] = useState(0);
  const [rows, setRows] = useState<InventoryRow[]>([]);
  const [total, setTotal] = useState(0);
  const [error, setError] = useState('');
  const [loading, setLoading] = useState(false);
  useEffect(() => {
    let active = true;
    if (!selected) return;
    setLoading(true);setError('');
    void inventoryPage(propertyId, 'beds', page * 24, { sharingId: selected.sharingTypeId || '', expectedDate: selected.date }, 24)
      .then(result => { if (active) { setRows(result.items);setTotal(result.totalCount); } })
      .catch(reason => { if (active) setError(reason instanceof Error ? reason.message : 'Vacancies unavailable'); })
      .finally(() => { if (active) setLoading(false); });
    return () => { active = false; };
  }, [propertyId, selected, page]);
  return <section className="rounded-xl border p-4 dark:border-slate-700">
    <h3 className="font-semibold">Upcoming Vacancies</h3><p className="text-xs text-slate-500">Expected dates are subject to checkout and existing reservations.</p>
    {!groups.length && <p className="mt-2 text-sm">No uncommitted expected vacancies.</p>}
    <div className="mt-2 flex flex-wrap gap-2">{groups.map(group => <button type="button" key={`${group.date}:${group.sharingTypeId}`} className="min-h-11 rounded-lg border px-3 text-left text-sm dark:border-slate-700" onClick={() => {setSelected(group);setPage(0);}}>{availabilityDate(group.date)} &middot; {group.sharingTypeName}: {group.count} expected</button>)}</div>
    {selected && <div className="mt-3 space-y-2"><button type="button" className="min-h-11 underline" onClick={() => setSelected(null)}>Close bed details</button>
      {loading ? <p role="status">Loading relevant beds...</p> : error ? <p role="alert">{error}<button type="button" onClick={() => setSelected({...selected})}>Retry</button></p> : <>
        {rows.map(bed => <article key={bed.id}><strong>{bed.code} &middot; Room {bed.room_number} &middot; {bed.floor_name}</strong><BedAvailability bed={bed}/></article>)}
        {total > 24 && <div className="flex justify-between"><button disabled={page===0} onClick={() => setPage(value => value-1)}>Previous</button><span>{total} beds</span><button disabled={(page+1)*24>=total} onClick={() => setPage(value=>value+1)}>Next</button></div>}
      </>}
    </div>}
  </section>;
}
