// Work in UTC calendar arithmetic on an IST-shifted instant; independent of host TZ.
export function auditDatePreset(preset: string, now = new Date()) {
  if (preset === 'ALL' || preset === 'CUSTOM') return { from: '', to: '' };
  const offset = 330 * 60_000;
  const shifted = new Date(now.getTime() + offset);
  const start = new Date(Date.UTC(shifted.getUTCFullYear(), shifted.getUTCMonth(), shifted.getUTCDate()));
  const end = new Date(start); end.setUTCDate(end.getUTCDate() + 1);
  if (preset === 'YESTERDAY') { start.setUTCDate(start.getUTCDate() - 1); end.setUTCDate(end.getUTCDate() - 1); }
  if (preset === 'LAST_7') start.setUTCDate(start.getUTCDate() - 6);
  if (preset === 'LAST_30') start.setUTCDate(start.getUTCDate() - 29);
  if (preset === 'THIS_MONTH' || preset === 'LAST_MONTH') {
    start.setUTCDate(1);
    if (preset === 'LAST_MONTH') start.setUTCMonth(start.getUTCMonth() - 1);
    end.setTime(start.getTime()); end.setUTCMonth(end.getUTCMonth() + 1);
  }
  return { from: new Date(start.getTime() - offset).toISOString(), to: new Date(end.getTime() - offset).toISOString() };
}
export const customIst = (value: string) => value ? new Date(`${value}+05:30`).toISOString() : '';
