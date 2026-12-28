import React, { useEffect, useState } from 'react';
import { BedDouble, Users } from 'lucide-react';
import { publicInventory, type PublicInventory } from './inventoryApi';
import { availabilityDate, useAvailabilityRefresh } from './availability';
import { HomeSection, HomeText } from '../../pages/tenant/tenantHomeMotion';

function rentRange(min: string | null, max: string | null) {
  if (min == null || max == null || min === '' || max === '') return 'Rent not configured';
  if (!Number.isFinite(Number(min)) || !Number.isFinite(Number(max))) return 'Rent not configured';
  const currency = new Intl.NumberFormat('en-IN', { style: 'currency', currency: 'INR', maximumFractionDigits: 2 });
  return Number(min) === Number(max) ? currency.format(Number(min)) : `${currency.format(Number(min))} – ${currency.format(Number(max))}`;
}
export function PublicInventorySummary({propertyId}:{propertyId:string}){
  const availabilityRevision=useAvailabilityRefresh();
  const [data,setData]=useState<PublicInventory|null>(null);const [loading,setLoading]=useState(true);const [error,setError]=useState('');const [refresh,setRefresh]=useState(0);
  useEffect(()=>{let active=true;setLoading(true);void publicInventory(propertyId).then(result=>{if(active){setData(result);setError('');}}).catch((reason:unknown)=>{if(active)setError(reason instanceof Error?reason.message:'Availability unavailable');}).finally(()=>{if(active)setLoading(false);});return()=>{active=false;};},[propertyId,refresh,availabilityRevision]);
  return <section className="pg-sharing">
    <div className="pg-section-title"><h2>Sharing, Rent &amp; Availability</h2>{data && !loading && !error && <span className={data.availableBeds > 0 ? 'pg-badge' : 'pg-badge is-neutral'}>{data.availableBeds > 0 ? `${data.availableBeds} beds available` : 'No beds available now'}</span>}</div>
    {loading ? <div className="tenant-home-loading" role="status" aria-label="Loading availability"><span/><span/><span/></div>
      : error ? <p role="alert">Availability is temporarily unavailable. <button type="button" onClick={()=>setRefresh(v=>v+1)} className="pg-text-button">Retry</button></p>
      : !data ? <p>This PG is currently unavailable.</p> : <>
        {!data.sharingTypes.length && <p className="pg-muted">Room and rent details have not been configured.</p>}
        <div className="pg-sharing-grid">{data.sharingTypes.map((sharing, index) => <HomeSection key={`${sharing.name}-${index}`} className="pg-card pg-sharing-card">
          <div className="pg-section-title"><h3><BedDouble size={22}/><HomeText>{sharing.name || 'Sharing type unavailable'}</HomeText></h3><span className={sharing.availableBeds > 0 ? 'pg-badge' : 'pg-badge is-neutral'}>{sharing.availableBeds} available now</span></div>
          <p className="pg-muted pg-inline"><Users size={14}/>Capacity: {sharing.capacity}</p>
          <div className="pg-price-grid"><p><span>Monthly / bed</span><strong>{rentRange(sharing.minRent, sharing.maxRent)}</strong></p><p><span>Daily / bed</span><strong>{rentRange(sharing.dailyMinRent, sharing.dailyMaxRent)}</strong></p></div>
          <p className="pg-muted">Daily (one night): {sharing.dailyAvailableNow ?? sharing.availableBeds} available to join today &middot; Monthly (no future reservation): {sharing.monthlyAvailableNow ?? sharing.availableBeds} available now</p>
          {sharing.availableBeds > 0 && <p className="pg-muted">Available for immediate joining. Contact owner to confirm.</p>}
          {sharing.upcomingAvailability?.map(item => <p key={item.date} className="pg-muted">Expected availability: {item.count} {item.count === 1 ? 'bed' : 'beds'} from {availabilityDate(item.date)}. Subject to checkout and existing reservations.</p>)}
          <div className="pg-chips">{sharing.acAvailable && <span>AC</span>}{sharing.facilities.slice(0,4).map(facility => <span key={facility}>{facility.replaceAll('_',' ')}</span>)}</div>
          {sharing.facilities.length > 4 && <details className="pg-more"><summary>+{sharing.facilities.length - 4} more</summary><div className="pg-chips">{sharing.facilities.slice(4).map(facility => <span key={facility}>{facility.replaceAll('_',' ')}</span>)}</div></details>}
        </HomeSection>)}</div>
        <p className="pg-disclaimer">Availability is based on current operational inventory and may change. Daily availability reflects a one-night stay starting today; longer stays are checked against the selected dates. Monthly availability excludes beds with future reservations. Expected future availability is subject to actual checkout and existing reservations. Contact the PG owner to confirm joining. Booking and tenant assignments are not available here.</p>
      </>}
  </section>;
}
