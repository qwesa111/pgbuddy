import React, { lazy, Suspense } from 'react';
import type { ComponentProps } from 'react';
import type { PropertyMap as MapComponent } from './PropertyMap';

const Map = lazy(() => import('./PropertyMap').then((module) => ({ default: module.PropertyMap })));
export function PropertyMap(props: ComponentProps<typeof MapComponent>) {
  return <Suspense fallback={<div role="status" className="h-64 rounded-xl bg-slate-100 p-4 dark:bg-slate-800">Loading map…</div>}><Map {...props} /></Suspense>;
}
