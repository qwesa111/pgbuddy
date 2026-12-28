// Isolated browser fixture. All API requests are intercepted by the test runner.
import React from 'react';
import {createRoot} from 'react-dom/client';
import {MemoryRouter} from 'react-router-dom';
import {AuthProvider} from '../../src/auth/AuthContext';
import {LocationProvider} from '../../src/context/LocationContext';
import {TenantFoodMenuPage} from '../../src/features/tenant-dashboard/TenantFoodMenuPage';
import {TenantRentPage} from '../../src/features/tenant-dashboard/TenantRentPage';
import {ComplaintsPage} from '../../src/features/tenant-dashboard/ComplaintsPage';
import {EventDiscovery} from '../../src/features/startup-events/EventDiscovery';
import '../../src/index.css';
import '../../src/tenant.css';
const params=new URLSearchParams(location.search);
document.documentElement.classList.toggle('dark',params.get('theme')==='dark');
const screen=params.get('screen');
createRoot(document.getElementById('root')!).render(<AuthProvider><MemoryRouter initialEntries={['/tenant/test']}><LocationProvider><main className="tenant-app" style={{padding:16,maxWidth:1100,margin:'auto'}}>{screen==='food'?<TenantFoodMenuPage/>:screen==='rent'?<TenantRentPage/>:screen==='events'?<EventDiscovery heading="Connects" subtitle="Startup Events & Community"/>:<ComplaintsPage owner={screen==='owner-complaints'}/>}</main></LocationProvider></MemoryRouter></AuthProvider>);
