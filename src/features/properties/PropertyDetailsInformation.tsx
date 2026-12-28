import React from 'react';
import { Armchair, ClipboardList, Clock, DoorOpen, House, Sparkles, Wallet } from 'lucide-react';
import type { PublicPropertyRecord, PropertyServiceTiming } from './propertyApi';
import { HomeSection, HomeText } from '../../pages/tenant/tenantHomeMotion';

type Row = { label: string; value: unknown };
const readable = (key: string) => key.replace(/([a-z])([A-Z])/g, '$1 $2').replaceAll('_', ' ').toLowerCase().replace(/^./, letter => letter.toUpperCase());
function display(value: unknown): string {
  if (value == null || value === '') return 'Not specified';
  if (typeof value === 'boolean') return value ? 'Yes' : 'No';
  if (typeof value === 'number') return Number.isFinite(value) ? String(value) : 'Not specified';
  if (typeof value === 'string') return /^[A-Z][A-Z_\d ]*$/.test(value) ? readable(value) : value;
  if (Array.isArray(value)) return value.length ? value.map(display).join('; ') : 'Not specified';
  if (typeof value === 'object') return Object.entries(value).map(([key,item]) => `${readable(key)}: ${display(item)}`).join('; ') || 'Not specified';
  return 'Not specified';
}
const tone = (value: unknown) => {
  const text = display(value).toLowerCase();
  if (['yes','allowed','included'].includes(text)) return 'pg-rule-positive';
  if (['no','not allowed'].includes(text)) return 'pg-rule-negative';
  if (['prior approval','common areas only','allowed with hours','separate'].includes(text)) return 'pg-rule-conditional';
  return text === 'not specified' ? 'pg-muted' : '';
};
const permission = (value: boolean | undefined) => value == null ? null : value ? 'Allowed' : 'Not allowed';
const duration = (value: number | null | undefined, unit: string) => value == null ? null : `${value} ${unit}`;
const timingValue = (timing: PropertyServiceTiming) => {
  if (timing.timingMode === 'AVAILABLE_24_HOURS') return 'Available 24 hours';
  if (timing.timingMode === 'NOT_APPLICABLE') return 'Not applicable';
  if (timing.timingMode === 'FIXED_HOURS') return `${timing.startTime || 'Not specified'} - ${timing.endTime || 'Not specified'}`;
  const entries = Object.entries(timing.schedule || {});
  if (!entries.length) return 'Not specified';
  return entries.map(([day,value]) => {
    const entry = value && typeof value === 'object' && !Array.isArray(value) ? value as Record<string, unknown> : null;
    if (entry?.available === false) return `${readable(day)}: Unavailable`;
    if (entry && ('start' in entry || 'end' in entry)) return `${readable(day)}: ${display(entry.start)} - ${display(entry.end)}`;
    return `${readable(day)}: ${display(value)}`;
  }).join('; ');
};
const policyGroups = [
  { title: 'Entry & Visitor Policies', Icon: DoorOpen, color: 'blue', fields: [['lateNightEntryPolicy','Late-night entry policy'],['nightShiftAccommodation','Night-shift accommodation'],['familyVisitors','Family visitors'],['visitorRegistration','Visitor registration'],['foodDeliveryAllowed','Food delivery permissions']] },
  { title: 'Personal & Room Policies', Icon: Armchair, color: 'purple', fields: [['personalRefrigeratorAllowed','Personal refrigerator'],['loudMusicAllowed','Loud music'],['roomDecorationsAllowed','Room decorations'],['personalAppliancesAllowed','Personal appliances'],['roomSharingChangesAllowed','Room sharing changes'],['roomTransferPolicy','Room transfer policy']] },
  { title: 'Cleanliness & Maintenance Policies', Icon: Sparkles, color: 'teal', fields: [['commonAreaCleanlinessPolicy','Common-area cleanliness'],['wasteDisposalPolicy','Waste disposal']] },
  { title: 'Rent, Deposit & Stay Policies', Icon: Wallet, color: 'amber', fields: [['minimumStay','Minimum stay'],['rentDueDay','Rent due day'],['gracePeriodDays','Grace period'],['electricityChargesMode','Electricity charges'],['waterChargesMode','Water charges'],['maintenanceChargesMode','Maintenance charges'],['depositRefundPeriodDays','Deposit refund period'],['earlyCheckoutPolicy','Early checkout policy'],['rentRefundPolicy','Rent refund policy']] },
] as const;
const timingGroups = [
  ['Property access', ['PROPERTY_ENTRY','MAIN_GATE','LATE_NIGHT_ENTRY','VISITOR']],
  ['Daily facilities', ['HOT_WATER','WASHING_MACHINE','LAUNDRY_COLLECTION','LAUNDRY_DELIVERY','SELF_COOKING_KITCHEN','HOUSEKEEPING']],
  ['Common areas', ['TERRACE_ACCESS','COMMON_TELEVISION','QUIET_HOURS']],
  ['Management & assistance', ['MANAGER_AVAILABILITY','EMERGENCY_ASSISTANCE']],
] as const;
function Rows({ rows }: { rows: Row[] }) {
  return <ul className="pg-rule-list">{rows.map((row,index) => <li key={`${row.label}-${index}`} style={{ '--rule-delay': `${Math.min(index,8)*25}ms` } as React.CSSProperties}><strong>{row.label}: </strong><span className={tone(row.value)}>{display(row.value)}</span></li>)}</ul>;
}
export function PropertyDetailsInformation({ property }: { property: PublicPropertyRecord }) {
  const rules = property.rules;
  const timings = property.serviceTimings || [];
  const raw = (rules || {}) as unknown as Record<string, unknown>;
  const houseFields = ['fullDayAccess','entryTime','exitTime','visitorPolicy','overnightGuestPolicy','outsideFoodPolicy','noticePeriodDays','inRoomCookingAllowed','smokingAllowed','alcoholAllowed','petsAllowed','quietHoursStart','quietHoursEnd','customRules','minimumStayUnit'];
  const covered = new Set<string>([...houseFields,...policyGroups.flatMap(group => group.fields.map(([key]) => key))]);
  const extra = Object.entries(raw).filter(([key]) => !covered.has(key) && !/(^id$|Id$|_id$)/.test(key)).map(([key,value]) => ({ label: readable(key), value }));
  const house: Row[] = rules ? [
    { label: 'Access timings', value: rules.fullDayAccess === true ? 'Available 24 hours' : rules.entryTime || rules.exitTime ? `${rules.entryTime || 'Not specified'} - ${rules.exitTime || 'Not specified'}` : null },
    { label: 'Visitors', value: rules.visitorPolicy }, { label: 'Overnight guests', value: rules.overnightGuestPolicy },
    { label: 'Outside food', value: rules.outsideFoodPolicy }, { label: 'Notice period', value: duration(rules.noticePeriodDays,'days') },
    { label: 'In-room cooking', value: permission(rules.inRoomCookingAllowed) }, { label: 'Smoking', value: permission(rules.smokingAllowed) },
    { label: 'Alcohol', value: permission(rules.alcoholAllowed) }, { label: 'Pets', value: permission(rules.petsAllowed) },
    ...(rules.quietHoursStart || rules.quietHoursEnd ? [{ label: 'Quiet hours', value: `${rules.quietHoursStart || 'Not specified'} - ${rules.quietHoursEnd || 'Not specified'}` }] : []),
  ] : [];
  const formattedPolicy = (key: string) => {
    if (key === 'minimumStay') return rules?.minimumStay == null ? null : `${rules.minimumStay} ${rules.minimumStayUnit ? rules.minimumStayUnit.toLowerCase() : '(unit not specified)'}`;
    if (key === 'gracePeriodDays' || key === 'depositRefundPeriodDays') return duration(raw[key] as number | null,'days');
    if (key === 'rentDueDay') return raw[key] == null ? null : `Day ${raw[key]} of the month`;
    return raw[key];
  };
  const accessConflict = rules?.fullDayAccess === false && Boolean(rules.entryTime || rules.exitTime) && timings.some(item => item.serviceCode === 'PROPERTY_ENTRY' && item.timingMode === 'AVAILABLE_24_HOURS');
  const visitorConflict = rules?.visitorPolicy === 'NOT_ALLOWED' && timings.some(item => item.serviceCode === 'VISITOR' && item.timingMode !== 'NOT_APPLICABLE');
  const knownServices = new Set<string>(timingGroups.flatMap(([,codes]) => [...codes]));
  const otherTimings = timings.filter(item => !knownServices.has(item.serviceCode));
  return <section className="pg-rules"><h2><HomeText>Rules & Policies</HomeText></h2>
    {!rules ? <p className="pg-muted">House rules have not been specified.</p> : <>
      <HomeSection className="pg-rule-section pg-rule-green"><h3><House size={21}/><HomeText>House Rules & Access</HomeText></h3><Rows rows={house}/></HomeSection>
      {policyGroups.map(({ title, Icon, color, fields }) => <HomeSection className={`pg-rule-section pg-rule-${color}`} key={title}><h3><Icon size={21}/><HomeText>{title}</HomeText></h3><Rows rows={fields.map(([key,label]) => ({ label, value: formattedPolicy(key) }))}/></HomeSection>)}
      {(extra.length > 0 || Boolean(rules.customRules?.length)) && <HomeSection className="pg-rule-section pg-rule-indigo"><h3><ClipboardList size={21}/><HomeText>Additional PG Rules</HomeText></h3><Rows rows={[...extra,...(rules.customRules || []).map(rule => ({ label: rule.title || 'Additional rule', value: rule.description }))]}/></HomeSection>}
    </>}
    <HomeSection className="pg-rule-section pg-rule-blue"><h3><Clock size={21}/><HomeText>Property & Facility Timings</HomeText></h3>
      {(accessConflict || visitorConflict) && <p className="pg-rule-conflict">{accessConflict && 'House access hours differ from the property-entry timing. '}{visitorConflict && 'Visitors are not allowed under house rules, but visitor operating hours are listed. '}Both stored values are shown below. Confirm the policy with the property before relying on these timings.</p>}
      {!timings.length && <p className="pg-muted">Operating timings have not been specified.</p>}
      {timingGroups.map(([label,codes]) => {
        const entries = timings.filter(item => (codes as readonly string[]).includes(item.serviceCode));
        return entries.length ? <div className="pg-timing-group" key={label}><h4>{label}</h4><Rows rows={entries.map(item => ({ label: readable(item.serviceCode), value: timingValue(item) }))}/></div> : null;
      })}
      {otherTimings.length > 0 && <div className="pg-timing-group"><h4>Other operating timings</h4><Rows rows={otherTimings.map(item => ({ label: readable(item.serviceCode), value: timingValue(item) }))}/></div>}
    </HomeSection>
  </section>;
}
