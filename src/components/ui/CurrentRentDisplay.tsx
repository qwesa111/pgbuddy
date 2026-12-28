import { formatINR, getCurrentRentDiscount } from '../../utils/formatters';

export function CurrentRentDisplay({
  baseRent,
  agreedRent,
  stayType,
  className = '',
}: {
  baseRent: number | null | undefined;
  agreedRent: number | null | undefined;
  stayType: string | null | undefined;
  className?: string;
}) {
  if (agreedRent === null || agreedRent === undefined || !Number.isFinite(agreedRent)) {
    return <span className={`current-rent-display ${className}`.trim()}>Rent unavailable</span>;
  }

  const discount = baseRent === null || baseRent === undefined || !Number.isFinite(baseRent)
    ? { amount: 0, percentage: 0 }
    : getCurrentRentDiscount(baseRent, agreedRent);
  const unit = stayType === 'DAILY' ? 'day' : 'month';

  return (
    <span className={`current-rent-display inline-flex flex-wrap items-baseline gap-x-2 gap-y-0.5 ${className}`.trim()}>
      {discount.amount > 0 && <s className="text-xs font-normal text-slate-500 dark:text-slate-400">{formatINR(baseRent!)}</s>}
      <strong className="font-bold text-emerald-700 dark:text-emerald-300">
        {formatINR(agreedRent)} <small className="text-xs font-medium text-slate-500 dark:text-slate-400">/{unit}</small>
      </strong>
      {discount.amount > 0 && (
        <small className="text-xs font-medium text-emerald-700 dark:text-emerald-300">
          Discount: {formatINR(discount.amount)} ({new Intl.NumberFormat('en-IN', { maximumFractionDigits: 2 }).format(discount.percentage)}%)
        </small>
      )}
    </span>
  );
}
