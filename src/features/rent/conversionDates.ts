/** Calendar dates use the property's business timezone, independent of the device. */
export function conversionBusinessDate(now = new Date()): string {
  const parts = new Intl.DateTimeFormat('en-CA', {
    timeZone: 'Asia/Kolkata', year: 'numeric', month: '2-digit', day: '2-digit',
  }).formatToParts(now);
  const get = (type: string) => parts.find(part => part.type === type)?.value;
  return `${get('year')}-${get('month')}-${get('day')}`;
}

export function conversionDateOffset(value: string, days: number): string {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(value) || !Number.isInteger(days)) return '';
  const [year, month, day] = value.split('-').map(Number);
  // UTC is used only for date-only calendar arithmetic, never to derive today.
  const date = new Date(Date.UTC(year, month - 1, day + days));
  return `${date.getUTCFullYear()}-${String(date.getUTCMonth() + 1).padStart(2, '0')}-${String(date.getUTCDate()).padStart(2, '0')}`;
}

export function conversionCollectionDate(effectiveDate: string, collectionDay: number): string {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(effectiveDate) || !Number.isInteger(collectionDay) || collectionDay < 1 || collectionDay > 31) return '';
  const [year, month, day] = effectiveDate.split('-').map(Number);
  const effective = new Date(Date.UTC(year, month - 1, day));
  if (effective.getUTCFullYear() !== year || effective.getUTCMonth() !== month - 1 || effective.getUTCDate() !== day) return '';

  const dateForAnchor = (targetYear: number, targetMonth: number) => {
    const lastDay = new Date(Date.UTC(targetYear, targetMonth, 0)).getUTCDate();
    return new Date(Date.UTC(targetYear, targetMonth - 1, Math.min(collectionDay, lastDay)));
  };
  const currentMonthAnchor = dateForAnchor(year, month);
  let anchor = currentMonthAnchor;
  if (anchor < effective) {
    const nextMonth = new Date(Date.UTC(year, month, 1));
    anchor = dateForAnchor(nextMonth.getUTCFullYear(), nextMonth.getUTCMonth() + 1);
  }
  return `${anchor.getUTCFullYear()}-${String(anchor.getUTCMonth() + 1).padStart(2, '0')}-${String(anchor.getUTCDate()).padStart(2, '0')}`;
}

export function conversionStatus(status: string, effectiveDate: string): string {
  if (status === 'PENDING_TENANT' && effectiveDate < conversionBusinessDate()) return 'Expired';
  if (status === 'ACCEPTED') return effectiveDate > conversionBusinessDate() ? 'Scheduled' : 'Accepted';
  return ({
    PENDING_TENANT: 'Pending tenant approval',
    EXECUTED: 'Completed',
    REJECTED: 'Rejected',
    CANCELLED: 'Cancelled',
    BLOCKED: 'Blocked',
    SUPERSEDED: 'Superseded',
  } as Record<string, string>)[status] || status.replaceAll('_', ' ');
}

export function collectionCountdown(due: string, deadline: string, paid: boolean, today = conversionBusinessDate()): string {
  if (paid) return 'Paid';
  const days = (end: string) => Math.round((Date.parse(`${end}T00:00:00Z`) - Date.parse(`${today}T00:00:00Z`)) / 86400000);
  if (!due || !deadline || !Number.isFinite(days(due)) || !Number.isFinite(days(deadline))) return 'Collection date unavailable';
  if (today < due) return `${days(due)} days remaining`;
  if (today === deadline) return 'Final deadline today';
  if (today === due) return 'Due today';
  if (today < deadline) return `Grace period · ${days(deadline)} days remaining`;
  return 'Overdue';
}
