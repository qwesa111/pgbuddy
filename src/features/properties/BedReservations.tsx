import React, { useEffect, useState } from 'react';
import { Link } from 'react-router-dom';
import { onboardingRpc, refreshOnboarding, indianDate } from '../onboarding/onboardingApi';
import { availabilityDate, useAvailabilityRefresh } from './availability';
interface Reservation { id: string; onboarding_id: string; bed_code: string; joining_date: string; checkout_date: string | null; stay_type: string; status: string; activation_blocked: boolean }
export function BedReservations({ propertyId, onboardingId, onChange }: {
  propertyId: string; onboardingId?: string; onChange?: (action: 'cancel' | 'activate') => void;
}) {
  const revision=useAvailabilityRefresh();
  const [page,setPage]=useState(0);const [rows,setRows]=useState<Reservation[]>([]);const [total,setTotal]=useState(0);
  const [loading,setLoading]=useState(true);const [error,setError]=useState('');const [busy,setBusy]=useState(false);const [retry,setRetry]=useState(0);
  useEffect(()=>{let active=true;setLoading(true);setError('');void onboardingRpc<{items:Reservation[];total:number}>('owner_bed_reservations_v1',{p_property_id:propertyId,p_onboarding_id:onboardingId||null,p_offset:page*20,p_limit:20}).then(result=>{if(active){setRows(result.items);setTotal(result.total);}}).catch(reason=>{if(active)setError(reason instanceof Error?reason.message:'Reservations unavailable');}).finally(()=>{if(active)setLoading(false);});return()=>{active=false;};},[propertyId,onboardingId,page,revision,retry]);
  const act=async(row:Reservation,action:'cancel'|'activate')=>{setBusy(true);setError('');try{await onboardingRpc(`owner_${action}_bed_reservation_v1`,{p_id:row.id});await refreshOnboarding();onChange?.(action);}catch(reason){setError(reason instanceof Error?reason.message:'Reservation action failed');}finally{setBusy(false);}};
  return <section className="on-panel rounded-xl border p-4 dark:border-slate-700"><h3 className="font-semibold">Bed Reservations</h3>
    <p className="text-xs text-slate-500">Reservations do not create occupancy or billing. A bed may have multiple reservations when their date ranges do not overlap. A reservation behind an occupied daily stay must begin on or after its planned checkout, and the incoming tenant cannot be activated until actual checkout. Conflicting stay extensions or stay-type changes are blocked; resolve the conflict through Transfer Tenant or cancel the reservation.</p>
    {loading?<p role="status">Loading reservations...</p>:error?<p role="alert">{error}<button type="button" className="min-h-11 px-3 underline" onClick={()=>setRetry(value=>value+1)}>Retry</button></p>:<>
    {!rows.length&&<p className="mt-2 text-sm">No reservations.</p>}
    {rows.map(row=><article key={row.id} className="mt-3 rounded-lg border p-3 text-sm dark:border-slate-700"><strong>{row.bed_code}</strong><p>{row.status} &middot; {row.stay_type}</p><p>Joining: {availabilityDate(row.joining_date)} &middot; Checkout: {row.checkout_date?availabilityDate(row.checkout_date):'Open-ended'}</p>
      {row.activation_blocked&&row.status==='RESERVED'&&<p className="text-amber-700 dark:text-amber-300">Activation requires actual checkout and no overlapping reservation or transfer commitment.</p>}
      <div className="mt-2 flex flex-wrap gap-2">{!onboardingId&&<Link className="min-h-11 rounded-lg border px-3 py-2" to={`/owner/tenant-onboarding/${row.onboarding_id}`}>Joining request</Link>}
      {row.status==='RESERVED'&&<><button type="button" disabled={busy||row.joining_date>indianDate()||row.activation_blocked} className="min-h-11 rounded-lg bg-emerald-700 px-3 text-white disabled:opacity-50" onClick={()=>void act(row,'activate')}>Confirm actual joining</button><button type="button" disabled={busy} className="min-h-11 rounded-lg border px-3" onClick={()=>void act(row,'cancel')}>Cancel reservation</button></>}</div>
    </article>)}
    {total>20&&<div className="mt-3 flex justify-between"><button disabled={!page||busy} onClick={()=>setPage(value=>value-1)}>Previous</button><span>{total} reservations</span><button disabled={(page+1)*20>=total||busy} onClick={()=>setPage(value=>value+1)}>Next</button></div>}
    </>}
  </section>;
}
