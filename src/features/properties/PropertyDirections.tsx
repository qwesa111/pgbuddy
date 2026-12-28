import React from 'react';
import { MapPin, Navigation } from 'lucide-react';
import type { PublicPropertyRecord } from './propertyApi';
import { HomeSection } from '../../pages/tenant/tenantHomeMotion';

export function PropertyDirections({ property }: { property: PublicPropertyRecord }) {
  const location = property.location;
  const latitude = location?.latitude;
  const longitude = location?.longitude;
  const valid = typeof latitude === 'number' && Number.isFinite(latitude) && latitude >= -90 && latitude <= 90
    && typeof longitude === 'number' && Number.isFinite(longitude) && longitude >= -180 && longitude <= 180;
  const address = [location?.completeAddress, location?.locality, location?.city, location?.state, location?.pinCode]
    .filter(Boolean).join(', ');
  return <HomeSection className="pg-card pg-directions"><MapPin size={22} aria-hidden="true"/><div><p>{address || 'Location unavailable'}</p>
    {location?.landmark && <p className="pg-muted">Landmark: {location.landmark}</p>}
    {valid ? <a className="pg-primary" href={`https://www.google.com/maps/dir/?api=1&destination=${encodeURIComponent(`${latitude},${longitude}`)}`} target="_blank" rel="noopener noreferrer"><Navigation size={16}/>Get Directions</a>
      : <><button type="button" className="pg-primary" disabled><Navigation size={16}/>Get Directions</button><p className="pg-muted">Location unavailable</p></>}
  </div></HomeSection>;
}
