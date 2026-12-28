import React, { lazy, Suspense, useRef } from 'react';
import { useLocation, useSearchParams } from 'react-router-dom';
import { EventDiscovery } from './EventDiscovery';
import { ExploreHeader, ExploreNavigation } from '../properties/ExploreChrome';
import { HomeEntranceContext } from '../../pages/tenant/tenantHomeMotion';
import '../../pages/tenant/tenantHome.css';
import '../properties/tenantExplore.css';
import './events.css';

const Properties = lazy(() => import('../properties/TenantExplorePage').then(module => ({ default: module.TenantExplorePage })));
const TenantProperties = lazy(() => import('../properties/TenantExploreRedesign').then(module => ({ default: module.TenantExplorePage })));
const Local = lazy(() => import('../../pages/shared/LocalServicesPage').then(module => ({ default: module.LocalServicesPage })));

export function EventsExplore() {
  const [params, setParams] = useSearchParams();
  const tab = params.get('tab') || 'pgs';
  const route = useLocation();
  const enteredAt = useRef(performance.now()).current;
  if (route.pathname.startsWith('/tenant/')) {
    return <HomeEntranceContext.Provider value={enteredAt}><div className="tenant-home-page tenant-explore-page">
      <ExploreHeader />
      <div className="explore-content">
        <ExploreNavigation activeTab={tab === 'local' || tab === 'events' ? tab : 'pgs'} />
        <div className="explore-tab-content" key={tab}>
          <Suspense fallback={<p>Loading Explore...</p>}>
            {tab === 'events'
              ? <EventDiscovery surface="explore" hideHeader />
              : tab === 'local'
                ? <Local />
                : <TenantProperties showChrome={false} />}
          </Suspense>
        </div>
      </div>
    </div></HomeEntranceContext.Provider>;
  }
  return <div className="space-y-4">
    <nav className="startup" aria-label="Explore"><div className="event-tabs">
      {[['pgs', 'Explore PGs'], ['local', 'Local Services'], ['events', 'Startup Events']].map(([id, label]) =>
        <button key={id} aria-current={tab === id ? 'page' : undefined} onClick={() => setParams({ tab: id })}>{label}</button>)}
    </div></nav>
    <Suspense fallback={<p>Loading Explore...</p>}>
      {tab === 'events' ? <EventDiscovery surface="explore" /> : tab === 'local' ? <Local /> : <Properties />}
    </Suspense>
  </div>;
}
