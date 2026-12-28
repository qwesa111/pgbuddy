import type { RentCardV2 } from './rentApi';

// Primary buckets are exclusive; payment progress remains separate from urgency.
export function primaryRentStatus(card: RentCardV2): string {
  if (card.primary_status) return card.primary_status;
  if (card.payment_state === 'PAID' && card.total_outstanding <= 0) return 'PAID';
  if (card.total_outstanding > 0 && card.deadline_state === 'OVERDUE') return 'OVERDUE';
  if (card.total_outstanding > 0 && ['DUE_SOON', 'DUE_TODAY', 'WITHIN_GRACE_PERIOD', 'DEADLINE_TODAY'].includes(card.deadline_state || '')) return 'DUE';
  return card.payment_state;
}

export function rentDeadlineText(card: RentCardV2): string {
  const days = (n: number) => `${n} day${n === 1 ? '' : 's'}`;
  // The existing date is stay-wide, not a proven invoice settlement date.
  if (card.total_outstanding <= 0) {
    if (card.billing_state) return 'Rent not issued';
    return card.last_payment_date ? `Last payment: ${rentDate(card.last_payment_date)}` : 'Paid';
  }
  let message = 'Deadline unavailable';
  if (card.deadline_state === 'OVERDUE') message = `Overdue by ${days(card.overdue_days)}`;
  else if (card.deadline_state === 'DEADLINE_TODAY') message = 'Final deadline today';
  else if (card.deadline_state === 'DUE_TODAY') message = 'Due today';
  else if (card.deadline_state === 'WITHIN_GRACE_PERIOD') message = `${days(card.grace_days_remaining)} left in grace period`;
  else if (card.days_until_due !== null && card.days_until_due > 0) message = `Due in ${days(card.days_until_due)}`;
  return card.payment_state === 'PARTIAL' ? `Partially paid \u2014 ${message.toLowerCase()}` : message;
}

export function rentDate(value: string | null | undefined): string {
  if (!value) return '\u2014';
  return new Intl.DateTimeFormat('en-IN', { day: '2-digit', month: 'short', year: 'numeric', timeZone: 'UTC' }).format(new Date(`${value.slice(0, 10)}T00:00:00Z`));
}
