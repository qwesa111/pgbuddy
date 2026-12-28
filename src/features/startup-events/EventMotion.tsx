import React, { createContext, useContext } from 'react';
import { HomeSection } from '../../pages/tenant/tenantHomeMotion';

// Keep admin previews unchanged; tenant event sections reuse Home's observer.
export const EventMotionEnabled = createContext(false);
export function EventSection({ delay, children, ...props }: React.ComponentProps<typeof HomeSection>) {
  const enabled = useContext(EventMotionEnabled);
  return enabled ? <HomeSection delay={delay} {...props}>{children}</HomeSection> : <section {...props}>{children}</section>;
}
