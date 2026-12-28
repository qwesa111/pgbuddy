import React from 'react';
import {
  Building2,
  Clock3,
  CookingPot,
  DoorOpen,
  Droplets,
  Dumbbell,
  LifeBuoy,
  Moon,
  Package,
  Sparkles,
  Sun,
  Truck,
  Tv,
  UserRound,
  Users,
  VolumeX,
  WashingMachine,
} from 'lucide-react';
import type { LucideIcon } from 'lucide-react';
import { HomeSection, HomeText } from '../../pages/tenant/tenantHomeMotion';
import type { PropertyServiceTiming } from './propertyApi';

const days = [
  ['mon', 'Monday'],
  ['tue', 'Tuesday'],
  ['wed', 'Wednesday'],
  ['thu', 'Thursday'],
  ['fri', 'Friday'],
  ['sat', 'Saturday'],
  ['sun', 'Sunday'],
] as const;

const serviceIcons: Record<string, LucideIcon> = {
  PROPERTY_ENTRY: Building2,
  MAIN_GATE: DoorOpen,
  LATE_NIGHT_ENTRY: Moon,
  VISITOR: Users,
  HOT_WATER: Droplets,
  WASHING_MACHINE: WashingMachine,
  LAUNDRY_COLLECTION: Package,
  LAUNDRY_DELIVERY: Truck,
  SELF_COOKING_KITCHEN: CookingPot,
  HOUSEKEEPING: Sparkles,
  GYM: Dumbbell,
  COMMON_TELEVISION: Tv,
  TERRACE_ACCESS: Sun,
  QUIET_HOURS: VolumeX,
  MANAGER_AVAILABILITY: UserRound,
  EMERGENCY_ASSISTANCE: LifeBuoy,
};

type CustomDayTiming = {
  available?: boolean;
  start?: string | null;
  end?: string | null;
};

export function ServiceTimingEditor({
  options,
  timings,
  onChange,
}: {
  options: ReadonlyArray<readonly [string, string]>;
  timings: PropertyServiceTiming[];
  onChange: (code: string, patch: Partial<PropertyServiceTiming>) => void;
}) {
  return (
    <div className="op-service-timings">
      {options.map(([code, title], index) => {
        const timing = timings.find((item) => item.serviceCode === code);
        const mode = timing?.timingMode ?? 'NOT_APPLICABLE';
        const enabled = mode !== 'NOT_APPLICABLE';
        const ServiceIcon = serviceIcons[code] ?? Clock3;

        return (
          <HomeSection key={code} className={`op-service-card ${enabled ? 'is-enabled' : ''}`} delay={40 + index * 25}>
            <div className="op-service-row">
              <span className="op-service-icon"><ServiceIcon size={18} aria-hidden="true" /></span>
              <span className="op-service-title"><HomeText>{title}</HomeText></span>
              <button
                type="button"
                role="switch"
                aria-checked={enabled}
                aria-label={`${enabled ? 'Disable' : 'Enable'} ${title}`}
                className={`op-service-toggle ${enabled ? 'is-on' : ''}`}
                onClick={() => onChange(code, {
                  timingMode: enabled ? 'NOT_APPLICABLE' : 'FIXED_HOURS',
                })}
              >
                <span />
              </button>
            </div>
            <div className={`op-service-expanded ${enabled ? 'is-open' : ''}`} aria-hidden={!enabled} inert={!enabled}>
              <div>
                <div className="op-service-fields">
                  <label className="op-service-mode">Timing mode
                    <select
                      aria-label={`${title} timing mode`}
                      value={mode}
                      onChange={(event) => onChange(code, {
                        timingMode: event.target.value as PropertyServiceTiming['timingMode'],
                      })}
                    >
                      <option value="AVAILABLE_24_HOURS">Available 24 hours</option>
                      <option value="FIXED_HOURS">Fixed hours</option>
                      <option value="CUSTOM">Day-specific timings</option>
                    </select>
                  </label>

                  {mode === 'FIXED_HOURS' && (
                    <div className="op-service-time-range">
                      {(['startTime', 'endTime'] as const).map((key) => (
                        <label key={key}>{key === 'startTime' ? 'From' : 'To'}
                          <input
                            type="time"
                            value={timing?.[key] ?? ''}
                            onChange={(event) => onChange(code, { [key]: event.target.value || null })}
                          />
                        </label>
                      ))}
                    </div>
                  )}

                  {mode === 'AVAILABLE_24_HOURS' && (
                    <p className="op-service-all-day"><Clock3 size={15} aria-hidden="true" />Available 24 hours</p>
                  )}

                  {mode === 'CUSTOM' && (
                    <div className="op-service-custom-days">
                      {days.map(([day, dayLabel]) => {
                        const raw = timing?.schedule?.[day];
                        const entry: CustomDayTiming = raw && typeof raw === 'object'
                          ? raw as CustomDayTiming
                          : {};
                        const update = (patch: Partial<CustomDayTiming>) => onChange(code, {
                          schedule: {
                            ...timing?.schedule,
                            [day]: { available: false, start: null, end: null, ...entry, ...patch },
                          },
                        });
                        return (
                          <div key={day} className="op-service-custom-day">
                            <label className="op-service-day-toggle">
                              <input
                                type="checkbox"
                                checked={entry.available === true}
                                onChange={(event) => update({
                                  available: event.target.checked,
                                  ...(!event.target.checked ? { start: null, end: null } : {}),
                                })}
                              />
                              <span><HomeText>{dayLabel}</HomeText></span>
                            </label>
                            {entry.available && (
                              <div className="op-service-time-range">
                                {(['start', 'end'] as const).map((key) => (
                                  <label key={key}>{key === 'start' ? 'From' : 'To'}
                                    <input
                                      type="time"
                                      value={entry[key] ?? ''}
                                      onChange={(event) => update({ [key]: event.target.value || null })}
                                    />
                                  </label>
                                ))}
                              </div>
                            )}
                          </div>
                        );
                      })}
                    </div>
                  )}
                </div>
              </div>
            </div>
          </HomeSection>
        );
      })}
    </div>
  );
}
