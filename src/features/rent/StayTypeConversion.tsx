import { useEffect, useMemo, useRef, useState } from 'react';
import { createPortal } from 'react-dom';
import { Link, useParams } from 'react-router-dom';
import { X } from 'lucide-react';
import { CurrentRentDisplay } from '../../components/ui/CurrentRentDisplay';
import { refreshOnboarding } from '../onboarding/onboardingApi';
import {
  cancelStayTypeConversion,
  configuredStayConversionRent,
  getStayTypeConversion,
  listStayTypeConversions,
  previewStayTypeConversion,
  rentTenantDetails,
  requestStayTypeConversion,
  acceptStayTypeConversion,
  rejectStayTypeConversion,
} from './rentApi';
import type {
  StayConversionListItem,
  StayConversionPreview,
  StayConversionRequest,
  StayConversionTerms,
  TenantDetails,
  StayType,
} from './rentApi';
import './stayTypeConversion.css';
import { conversionBusinessDate, conversionCollectionDate, conversionDateOffset, conversionStatus } from './conversionDates';

const money = (value: unknown) => {
  if (value === null || value === undefined || value === '') return 'Not available';
  const amount = Number(value);
  return Number.isFinite(amount)
    ? new Intl.NumberFormat('en-IN', { style: 'currency', currency: 'INR' }).format(amount)
    : 'Not available';
};

const dateLabel = (value: unknown) => {
  if (typeof value !== 'string' || !value) return 'Not set';
  const date = new Date(/^\d{4}-\d{2}-\d{2}$/.test(value) ? `${value}T12:00:00+05:30` : value);
  return Number.isNaN(date.getTime())
    ? value
    : date.toLocaleDateString('en-IN', { timeZone: 'Asia/Kolkata', day: '2-digit', month: 'short', year: 'numeric' });
};

const typeLabel = (value: unknown) => value === 'DAILY' ? 'Daily' : value === 'MONTHLY' ? 'Monthly' : 'Not available';
const billingModelLabel = (value: unknown) => ({
  DAILY: 'Daily',
  MONTHLY_JOINING_DATE: 'Monthly · joining-date cycle',
  MONTHLY_FIXED_DATE: 'Monthly · fixed-date cycle',
}[String(value)] || 'Not available');
const showError = (reason: unknown) => reason instanceof Error ? reason.message : 'The request could not be completed.';
const textValue = (value: unknown) => typeof value === 'string' || typeof value === 'number' ? String(value) : '';
const numericValue = (value: unknown) => {
  if (value === null || value === undefined || value === '') return null;
  const number = Number(value);
  return Number.isFinite(number) ? number : null;
};

function TermRows({ terms, current = false }: { terms?: Record<string, unknown>; current?: boolean }) {
  if (!terms) return null;
  const period = (current ? terms.currentBillingPeriod : terms.monthlyBillingPeriod) as Record<string, unknown> | undefined;
  const daily = terms.stayType === 'DAILY';
  const rows: Array<[string, unknown]> = [
    ['Stay type', typeLabel(terms.stayType)],
    ['Billing model', billingModelLabel(terms.billingModel)],
    ...(terms.billingStartDate ? [['Billing start date', dateLabel(terms.billingStartDate)]] as Array<[string, unknown]> : []),
    [current ? 'Original joining date' : 'Conversion effective date', dateLabel(current ? terms.joiningDate : terms.effectiveDate)],
    ['Room / bed', [terms.room, terms.bed].filter(Boolean).join(' / ')],
    ['Configured rent', money(terms.baseRent)], ['Discount', money(terms.discount)], ['Agreed rent', money(terms.agreedRent)],
    ['Security deposit', money(terms.securityDeposit)],
    ...(daily ? [['Stay duration (days)', terms.dailyDurationDays ?? terms.days], ['Planned checkout', dateLabel(terms.plannedCheckout)]] as Array<[string, unknown]> : []),
    ...(period ? [['Billing period', dateLabel(period.periodStart) + ' – ' + dateLabel(period.periodEnd) + ' (end exclusive)']] as Array<[string, unknown]> : []),
    ['Rent collection date', dateLabel(current ? period?.originalDueDate : terms.originalDueDate || terms.deadlineDate)],
    ...(terms.collectionDay != null ? [['Monthly collection day', terms.collectionDay]] as Array<[string, unknown]> : []),
    ...(terms.prorationMethod ? [['Proration method', terms.prorationMethod]] as Array<[string, unknown]> : []),
    ...(terms.deadlinePolicy ? [['Daily deadline policy', terms.deadlinePolicy]] as Array<[string, unknown]> : []),
    ...(terms.deadlineDate ? [['Configured daily deadline', dateLabel(terms.deadlineDate)]] as Array<[string, unknown]> : []),
    ['Grace period (days)', terms.graceDays],
    ['Final payment deadline', dateLabel(current ? period?.finalPaymentDeadline : terms.finalPaymentDeadline)],
    ...(current ? [['Previous invoice amount', money(period?.invoiceAmount)], ['Allocated this period', money(period?.amountPaid)], ['Outstanding balance', money(terms.outstandingBalance)]] as Array<[string, unknown]> : [['Conversion reason', terms.ownerNotes]] as Array<[string, unknown]>),
  ];
  return <dl className="stay-conversion-terms">{rows.map(([label, value]) => <div key={label}><dt>{label}</dt><dd>{value == null ? 'Not set' : String(value)}</dd></div>)}</dl>;
}

function FinancialSummary({ terms }: { terms?: StayConversionTerms }) {
  const settlement = terms?.settlement;
  if (!settlement) return null;
  return <section className="stay-conversion-financial"><h3>Settlement details</h3>
    <p>{terms?.estimated ? 'Estimated future balance. Payments received before execution are preserved and balances are checked again.' : 'Server-calculated charges. Payments and payment proofs are preserved.'}</p>
    {settlement.invoices.map(invoice => <dl className="stay-conversion-terms" key={invoice.invoiceId}>
      <div><dt>Previous billing period</dt><dd>{dateLabel(invoice.periodStart)} – {dateLabel(invoice.periodEnd)} (end exclusive)</dd></div>
      <div><dt>Previous invoice amount</dt><dd>{money(invoice.previousAmount)}</dd></div>
      <div><dt>Chargeable days before conversion</dt><dd>{invoice.chargeableDays}</dd></div>
      <div><dt>Revised previous-period charge</dt><dd>{money(invoice.revisedAmount)}</dd></div>
      <div><dt>Previous-period charge reduction</dt><dd>{money(invoice.previousAmount - invoice.revisedAmount)}</dd></div>
      <div><dt>Active allocations on this invoice</dt><dd>{money(invoice.activeAllocations)}</dd></div>
    </dl>)}
    {!settlement.invoices.length && <p>No issued invoice needs adjustment at this boundary.</p>}
    <dl className="stay-conversion-terms">
      <div><dt>Actual payments received</dt><dd>{money(settlement.actualPayments)}</dd></div>
      <div><dt>Existing active allocations</dt><dd>{money(settlement.activeAllocations)}</dd></div>
      <div><dt>Available unallocated credit</dt><dd>{money(settlement.availableCredit)}</dd></div>
      <div><dt>Existing outstanding balance</dt><dd>{money(settlement.outstandingBefore)}</dd></div>
      <div><dt>Outstanding after old-period settlement</dt><dd>{money(settlement.outstandingAfterSettlement)}</dd></div>
      <div><dt>New billing period</dt><dd>{dateLabel(terms?.effectiveDate)} – {dateLabel(terms?.plannedCheckout || terms?.monthlyBillingPeriod?.periodEnd)} (end exclusive)</dd></div>
      <div><dt>New chargeable days</dt><dd>{terms?.dailyDurationDays ?? terms?.monthlyBillingPeriod?.chargeableDays}</dd></div>
      <div><dt>New invoice amount</dt><dd>{money(terms?.newInvoiceAmount)}</dd></div>
      <div><dt>Rent collection date</dt><dd>{dateLabel(terms?.originalDueDate)}</dd></div>
      <div><dt>Final payment deadline</dt><dd>{dateLabel(terms?.finalPaymentDeadline)}</dd></div>
      <div><dt>Expected total outstanding</dt><dd>{money(terms?.expectedOutstanding)}</dd></div>
    </dl>
  </section>;
}

function CurrentStaySummary({ details, terms }: {
  details: TenantDetails;
  terms?: StayConversionPreview['currentStay'];
}) {
  const card = details.card;
  const stayType = textValue(details.stay.stay_type) || card?.stay_type;
  const baseRent = numericValue(details.stay.base_rent) ?? card?.base_rent;
  const agreedRent = numericValue(details.stay.agreed_rent) ?? card?.agreed_rent;
  const joiningDate = textValue(details.stay.joining_date) || card?.joining_date;
  const plannedCheckout = textValue(details.stay.planned_checkout) || card?.planned_checkout;
  const durationDays = numericValue(details.stay.days) ?? card?.stay_days;
  const room = textValue(details.room?.room_number) || card?.room_number;
  const bed = textValue(details.bed?.label) || textValue(details.bed?.code) || card?.bed_label;
  const billingModel = textValue(details.agreement?.billing_model) || card?.billing_model;
  const graceDays = numericValue(details.agreement?.grace_days) ?? card?.grace_days;
  const currentPeriod = terms?.currentBillingPeriod;
  const invoiceAmount = numericValue(currentPeriod?.invoiceAmount) ?? numericValue(card?.invoice_amount);
  const invoicePaid = numericValue(currentPeriod?.amountPaid) ?? numericValue(card?.invoice_paid_amount);
  const periodOutstanding = numericValue(currentPeriod?.outstandingAmount) ?? numericValue(card?.period_outstanding);
  const totalOutstanding = numericValue(card?.total_outstanding) ?? numericValue(terms?.outstandingBalance);
  return <section className="stay-conversion-current">
    <h3>Current stay</h3>
    <p>{typeLabel(stayType)} stay</p>
    <CurrentRentDisplay baseRent={baseRent} agreedRent={agreedRent} stayType={stayType} />
    <dl className="stay-conversion-terms">
      <div><dt>Room / bed</dt><dd>{[room, bed].filter(Boolean).join(' / ') || 'Not available'}</dd></div>
      <div><dt>Original joining date</dt><dd>{dateLabel(joiningDate)}</dd></div>
      {terms?.collectionDay != null && <div><dt>Monthly collection day</dt><dd>{String(terms.collectionDay)}</dd></div>}
      <div><dt>Billing model</dt><dd>{billingModelLabel(billingModel)}</dd></div>
      <div><dt>Grace period</dt><dd>{graceDays == null ? 'Not available' : `${graceDays} days`}</dd></div>
      {stayType === 'DAILY' && <>
        <div><dt>Current duration</dt><dd>{durationDays == null ? 'Not available' : `${durationDays} days`}</dd></div>
        <div><dt>Planned checkout</dt><dd>{dateLabel(plannedCheckout)}</dd></div>
      </>}
      <div><dt>Current collection date</dt><dd>{dateLabel(card?.original_due_date || card?.next_billing_date)}</dd></div>
      <div><dt>Current final deadline</dt><dd>{dateLabel(card?.final_payment_deadline || card?.oldest_unpaid_deadline)}</dd></div>
      <div><dt>Current invoice amount</dt><dd>{money(invoiceAmount)}</dd></div>
      <div><dt>Payments allocated to current invoice</dt><dd>{money(invoicePaid)}</dd></div>
      <div><dt>Outstanding in selected billing period</dt><dd>{money(periodOutstanding)}</dd></div>
      <div><dt>Total outstanding balance</dt><dd>{money(totalOutstanding)}</dd></div>
    </dl>
  </section>;
}

export function StayTypeConversionDialog({ propertyId, stayId, onClose, onCreated }: {
  propertyId: string; stayId: string; onClose: () => void; onCreated: (requestId: string) => void;
}) {
  const [currentDetails, setCurrentDetails] = useState<TenantDetails | null>(null);
  const [detailsLoading, setDetailsLoading] = useState(true);
  const [detailsError, setDetailsError] = useState('');
  const [detailsRetry, setDetailsRetry] = useState(0);
  const [preview, setPreview] = useState<StayConversionPreview | null>(null);
  const [configuredRent, setConfiguredRent] = useState<{ stayType: StayType; baseRent: number; pricingSource: string | null } | null>(null);
  const [pricingLoading, setPricingLoading] = useState(true);
  const [pricingError, setPricingError] = useState('');
  const [pricingRetry, setPricingRetry] = useState(0);
  const [effectiveDate, setEffectiveDate] = useState(conversionBusinessDate);
  const [days, setDays] = useState(1);
  const [rent, setRent] = useState('');
  const [collectionDate, setCollectionDate] = useState(conversionBusinessDate);
  const [collectionDay, setCollectionDay] = useState<number | null>(null);
  const [grace, setGrace] = useState<number | null>(null);
  const [reason, setReason] = useState('');
  const [previewLoading, setPreviewLoading] = useState(true);
  const [busy, setBusy] = useState(false);
  const [previewError, setPreviewError] = useState('');
  const [actionError, setActionError] = useState('');
  const [review, setReview] = useState(false);
  const [retry, setRetry] = useState(0);
  const [readyKey, setReadyKey] = useState('');
  const dialog = useRef<HTMLElement>(null);
  const close = useRef(onClose); close.current = onClose;
  const busyRef = useRef(busy); busyRef.current = busy;
  const attempt = useRef({ payload: '', key: crypto.randomUUID() });
  const sourceStayType = preview?.sourceStayType || textValue(currentDetails?.stay.stay_type) || currentDetails?.card?.stay_type;
  const targetStayType = preview?.targetStayType
    || (sourceStayType === 'MONTHLY' ? 'DAILY' : sourceStayType === 'DAILY' ? 'MONTHLY' : null);
  const daily = targetStayType === 'DAILY';
  const checkout = conversionDateOffset(effectiveDate, days);
  const currentCheckout = preview?.currentStay.plannedCheckout
    || textValue(currentDetails?.stay.planned_checkout)
    || currentDetails?.card?.planned_checkout;
  const base = configuredRent?.stayType === targetStayType ? configuredRent.baseRent : null;
  const estimatedAgreedRent = numericValue(rent);
  const discount = base === null || estimatedAgreedRent === null
    ? 0 : Math.round((base - estimatedAgreedRent) * 100) / 100;
  const estimatedDailyTotal = daily && estimatedAgreedRent !== null && Number.isInteger(days)
    ? Math.round(estimatedAgreedRent * days * 100) / 100 : null;
  const estimatedCollectionDay = collectionDay
    ?? numericValue(currentDetails?.billing_settings?.fixed_billing_day)
    ?? Number(effectiveDate.slice(8));
  const estimatedCollectionDate = daily
    ? collectionDate : conversionCollectionDate(effectiveDate, estimatedCollectionDay);
  const estimatedGrace = grace
    ?? numericValue(currentDetails?.billing_settings?.grace_days)
    ?? numericValue(currentDetails?.agreement?.grace_days)
    ?? 5;
  const inputKey = JSON.stringify({ effectiveDate, days, rent, collectionDate, collectionDay, grace, reason, base });
  const previewIsCurrent = Boolean(preview && !previewLoading && readyKey === inputKey);
  const previewPricingMismatch = Boolean(preview && base !== null
    && Number(preview.proposedStay.baseRent) !== base);
  const finalPaymentDeadline = previewIsCurrent
    ? preview?.proposedStay.finalPaymentDeadline
    : conversionDateOffset(estimatedCollectionDate, estimatedGrace);
  const today = conversionBusinessDate();
  const refreshPreview = () => {
    setReadyKey('');
    setPreviewLoading(true);
    setRetry(value => value + 1);
  };

  useEffect(() => {
    let active = true;
    setCurrentDetails(null);
    setDetailsError('');
    setDetailsLoading(true);
    if (!propertyId) {
      setDetailsError('Property details are unavailable; refresh the tenant record and retry.');
      setDetailsLoading(false);
      return;
    }
    void rentTenantDetails(propertyId, stayId).then(result => {
      if (active) setCurrentDetails(result);
    }).catch(cause => {
      if (active) setDetailsError(showError(cause));
    }).finally(() => {
      if (active) setDetailsLoading(false);
    });
    return () => { active = false; };
  }, [propertyId, stayId, detailsRetry]);

  useEffect(() => {
    let active = true;
    setConfiguredRent(null);
    setPricingError('');
    if (!currentDetails || !targetStayType) {
      setPricingLoading(detailsLoading);
      return () => { active = false; };
    }
    const bedId = textValue(currentDetails.bed?.id) || textValue(currentDetails.card?.bed_id);
    const roomId = textValue(currentDetails.room?.id) || textValue(currentDetails.card?.room_id) || null;
    const bedCode = textValue(currentDetails.bed?.code) || textValue(currentDetails.card?.bed_code) || null;
    if (!bedId) {
      setPricingError('The assigned bed ID is not available in tenant details.');
      setPricingLoading(false);
      return () => { active = false; };
    }
    setPricingLoading(true);
    void configuredStayConversionRent(propertyId, bedId, roomId, bedCode, targetStayType, pricingRetry > 0)
      .then(result => {
        if (!active) return;
        setConfiguredRent({ stayType: targetStayType, ...result });
        setRent(current => current === '' ? String(result.baseRent) : current);
      })
      .catch(cause => {
        if (active) setPricingError(showError(cause));
      })
      .finally(() => {
        if (active) setPricingLoading(false);
      });
    return () => { active = false; };
  }, [currentDetails, detailsLoading, propertyId, targetStayType, pricingRetry]);

  useEffect(() => {
    const previous = document.activeElement as HTMLElement | null;
    const body = document.body;
    const originalStyle = {
      overflow: body.style.overflow,
      position: body.style.position,
      top: body.style.top,
      left: body.style.left,
      right: body.style.right,
      width: body.style.width,
    };
    const scrollX = window.scrollX;
    const scrollY = window.scrollY;
    body.style.overflow = 'hidden';
    body.style.position = 'fixed';
    body.style.top = `-${scrollY}px`;
    body.style.left = `-${scrollX}px`;
    body.style.right = '0';
    body.style.width = '100%';
    dialog.current?.querySelector<HTMLButtonElement>('button')?.focus();
    const keydown = (event: KeyboardEvent) => {
      if (event.key === 'Escape' && !busyRef.current) { event.preventDefault(); close.current(); }
      if (event.key !== 'Tab') return;
      const fields = Array.from(dialog.current?.querySelectorAll<HTMLElement>('button:not(:disabled),input:not(:disabled),textarea:not(:disabled),select:not(:disabled)') || []);
      const first = fields[0], last = fields.at(-1);
      if (event.shiftKey && document.activeElement === first) { event.preventDefault(); last?.focus(); }
      else if (!event.shiftKey && document.activeElement === last) { event.preventDefault(); first?.focus(); }
    };
    document.addEventListener('keydown', keydown);
    return () => {
      body.style.overflow = originalStyle.overflow;
      body.style.position = originalStyle.position;
      body.style.top = originalStyle.top;
      body.style.left = originalStyle.left;
      body.style.right = originalStyle.right;
      body.style.width = originalStyle.width;
      if (originalStyle.position !== 'fixed') window.scrollTo(scrollX, scrollY);
      document.removeEventListener('keydown', keydown);
      previous?.focus();
    };
  }, []);

  useEffect(() => {
    let active = true;
    setPreviewLoading(true); setPreviewError(''); setReadyKey(''); setReview(false);
    const timer = window.setTimeout(() => {
      void previewStayTypeConversion(stayId, { effectiveDate, dailyStayDays: days,
        targetDiscount: discount, dailyDeadlinePolicy: 'CUSTOM_DATE', dailyDeadlineDate: collectionDate,
        graceDays: grace, collectionDay, ownerNotes: reason,
      }).then(result => {
        if (!active) return;
        setPreview(result); setPreviewError(''); setReadyKey(inputKey);
        if (grace === null) setGrace(result.proposedStay.graceDays);
        if (collectionDay === null) setCollectionDay(Number(result.proposedStay.collectionDay || effectiveDate.slice(8)));
      }).catch((cause: unknown) => { if (active) setPreviewError(showError(cause)); })
        .finally(() => { if (active) setPreviewLoading(false); });
    }, 250);
    return () => { active = false; window.clearTimeout(timer); };
  }, [stayId, inputKey, effectiveDate, days, discount, collectionDate, grace, collectionDay, reason, rent, retry]);

  const numericRent = Number(rent);
  const valid = Boolean(preview && !previewLoading && !pricingLoading && readyKey === inputKey
    && configuredRent?.stayType === targetStayType && !pricingError && !previewPricingMismatch
    && /^\d{4}-\d{2}-\d{2}$/.test(effectiveDate)
    && effectiveDate >= today
    && Number.isFinite(Number(base)) && Number.isFinite(numericRent)
    && rent.trim().length > 0 && numericRent >= 0 && base != null && numericRent <= Number(base)
    && grace !== null && Number.isInteger(grace) && grace >= 0 && grace <= 31
    && reason.trim().length > 0 && reason.length <= 2000
    && (daily
      ? Number.isInteger(days) && days >= 1 && days <= 3650
        && /^\d{4}-\d{2}-\d{2}$/.test(collectionDate)
        && collectionDate >= effectiveDate && collectionDate <= checkout
      : collectionDay !== null && Number.isInteger(collectionDay)
        && collectionDay >= 1 && collectionDay <= 31));
  const submit = async () => {
    if (!valid || !preview || grace === null) return;
    if (!review) { setReview(true); return; }
    const input = { stayId, effectiveDate, dailyStayDays: days, targetDiscount: discount,
      dailyDeadlinePolicy: 'CUSTOM_DATE', dailyDeadlineDate: collectionDate,
      ownerNotes: reason.trim(), graceDays: grace, collectionDay,
      expectedTerms: preview.proposedStay };
    const payload = JSON.stringify(input);
    if (attempt.current.payload !== payload) attempt.current = { payload, key: crypto.randomUUID() };
    setBusy(true); setActionError('');
    try {
      const result = await requestStayTypeConversion({ ...input, idempotencyKey: attempt.current.key });
      await refreshOnboarding();
      onCreated(result.requestId);
    } catch (cause) { setActionError(showError(cause)); }
    finally { setBusy(false); }
  };

  return createPortal(<div className="stay-conversion-backdrop" onMouseDown={event => {
    if (event.target === event.currentTarget && !busy) onClose();
  }}>
    <section ref={dialog} className="stay-conversion-dialog" role="dialog" aria-modal="true" aria-labelledby="stay-conversion-title">
      <header className="stay-conversion-heading"><div><h2 id="stay-conversion-title">Change Stay Type</h2>
        <p>{currentDetails
          ? `${textValue(currentDetails.tenant.full_name) || preview?.tenantName || 'Tenant'} · ${textValue(currentDetails.property.property_name) || preview?.propertyName || 'Property'}`
          : preview ? `${preview.tenantName} · ${preview.propertyName}`
            : detailsLoading ? 'Loading tenant and current rent…' : 'Current stay details unavailable'}</p></div>
        <button type="button" aria-label="Close Change Stay Type" title="Close" disabled={busy} onClick={onClose}><X size={22} aria-hidden="true" /></button></header>
      <div className="stay-conversion-body">
        {currentDetails && <CurrentStaySummary details={currentDetails} terms={preview?.currentStay} />}
        {detailsLoading && <p role="status">Loading current stay details…</p>}
        {detailsError && <p role="alert" className="stay-conversion-error">{detailsError} <button type="button" disabled={busy} onClick={() => setDetailsRetry(value => value + 1)}>Retry current details</button></p>}
        {sourceStayType && targetStayType && <p className="stay-conversion-direction">
          <strong>Conversion direction</strong>
          <span>{typeLabel(sourceStayType)} → {typeLabel(targetStayType)}</span>
        </p>}
        {actionError && <p role="alert" className="stay-conversion-error">{actionError}</p>}
        <fieldset disabled={busy} className="stay-conversion-editor">
          <label>Effective date<input type="date" min={today} value={effectiveDate}
            max={sourceStayType === 'DAILY' ? String(currentCheckout || '') : undefined}
            onChange={event => { setEffectiveDate(event.target.value); if (collectionDate < event.target.value) setCollectionDate(event.target.value); }} /></label>
          <label>Configured {daily ? 'daily' : 'monthly'} rent<input readOnly value={base == null ? '' : money(base)} /><small>{pricingLoading || detailsLoading
            ? 'Loading the configured rate from authorized property inventory…'
            : configuredRent?.stayType === targetStayType
              ? `Configured rate from assigned-bed inventory${configuredRent.pricingSource ? ` · ${configuredRent.pricingSource.toLowerCase()} pricing` : ''}.`
              : 'Configured rate is unavailable; the request remains blocked until it loads.'}</small></label>
          {pricingError && <p role="alert" className="stay-conversion-error stay-conversion-pricing-error">
            {pricingError} <button type="button" disabled={busy || pricingLoading} onClick={() => setPricingRetry(value => value + 1)}>Retry configured rent</button>
          </p>}
          {!currentDetails && !detailsLoading && !pricingError && <p role="alert" className="stay-conversion-error stay-conversion-pricing-error">
            Current tenant details do not expose the assigned bed needed to load configured target pricing.
          </p>}
          {previewPricingMismatch && <p role="alert" className="stay-conversion-error stay-conversion-pricing-error">
            The configured rate differs from the current financial preview. Refresh both before sending.
            <button type="button" disabled={busy || pricingLoading} onClick={() => setPricingRetry(value => value + 1)}>Refresh configured rent</button>
            <button type="button" disabled={busy || previewLoading} onClick={refreshPreview}>Refresh preview</button>
          </p>}
          <label>Agreed {daily ? 'daily' : 'monthly'} rent<input type="number" min={0} max={base ?? undefined} step="0.01" value={rent} onChange={event => setRent(event.target.value)} /><small>Estimated agreed rate: {estimatedAgreedRent === null ? 'Not available' : `${money(estimatedAgreedRent)} /${daily ? 'day' : 'month'}`}. This is a rental-rate estimate, not the financial settlement.</small></label>
          <label>Discount<input type="number" min={0} max={base ?? undefined} step="0.01" value={discount}
            onChange={event => {
              if (base == null) return;
              const value = Number(event.target.value);
              if (Number.isFinite(value)) setRent(String(Math.max(0, Number(base) - value)));
            }} /><small>Estimated agreed rate after discount: {estimatedAgreedRent === null ? 'Not available' : money(estimatedAgreedRent)}.</small></label>
          {daily ? <>
            <label>Number of stay days<input type="number" min={1} max={3650} step={1} value={days} onChange={event => setDays(Number(event.target.value))} /></label>
            <label>Planned checkout<input type="date" value={checkout} readOnly /></label>
            <div className="stay-conversion-estimate"><strong>Estimated total daily stay charge</strong><span>{money(estimatedDailyTotal)}</span></div>
            <label>Rent collection date<input type="date" min={effectiveDate} max={checkout} value={collectionDate} onChange={event => setCollectionDate(event.target.value)} /><small>Collection date does not change chargeable stay days.</small></label>
          </> : <label>Monthly collection day<select value={collectionDay ?? estimatedCollectionDay} onChange={event => setCollectionDay(event.target.value ? Number(event.target.value) : null)}><option value="">Select a collection day</option>{Array.from({ length: 31 }, (_, index) => <option key={index + 1} value={index + 1}>{index + 1}</option>)}</select><small>Estimated rent collection date: {dateLabel(estimatedCollectionDate)}. Uses the last day in shorter months.</small></label>}
          <label>Grace period (days)<input type="number" min={0} max={31} step={1} value={grace ?? estimatedGrace} onChange={event => setGrace(event.target.value ? Number(event.target.value) : null)} /></label>
          <div className="stay-conversion-estimate"><strong>{previewIsCurrent ? 'Final payment deadline · authoritative preview' : 'Estimated final payment deadline'}</strong><span>{dateLabel(finalPaymentDeadline)}</span>{!previewIsCurrent && <small>Calculated from the collection date and grace period; the financial preview is authoritative.</small>}</div>
          <label>Conversion reason<textarea required maxLength={2000} value={reason} onChange={event => setReason(event.target.value)} /></label>
        </fieldset>
        <section className="stay-conversion-settlement" aria-live="polite">
          <div className="stay-conversion-settlement-heading"><h3>Financial Settlement</h3>
            <button type="button" disabled={busy || previewLoading} onClick={refreshPreview}>Refresh Preview</button>
          </div>
          {previewLoading && <p role="status">Calculating authoritative financial settlement…</p>}
          {previewError && <p role="alert" className="stay-conversion-error">{previewError}</p>}
          {previewIsCurrent && preview
            ? <FinancialSummary terms={preview.proposedStay} />
            : !previewLoading && !previewError && <p role="status">The financial settlement preview is stale or unavailable. Refresh it before sending the request.</p>}
        </section>
        <p className="stay-conversion-consent-note">The tenant must accept the proposed financial terms. The current stay changes only after acceptance and on the effective date.</p>
        {review && <p role="status">Review the settlement above, then send it to the tenant for approval.</p>}
      </div>
      <footer className="stay-conversion-actions">
        <button type="button" className="stay-conversion-secondary" disabled={busy} onClick={onClose}>Cancel</button>
        <button type="button" className="stay-conversion-primary" disabled={busy || !valid} onClick={() => void submit()}>{busy ? 'Sending…' : review ? 'Send Request' : 'Review & Send Request'}</button>
      </footer>
    </section>
  </div>, document.body);
}

export function StayTypeConversionRequestsPage({ owner }: { owner: boolean }) {
  const [page, setPage] = useState(0);
  const [total, setTotal] = useState(0);
  const [items, setItems] = useState<StayConversionListItem[]>([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState('');
  const [refresh, setRefresh] = useState(0);
  useEffect(() => {
    const reload = () => setRefresh(value => value + 1);
    const onVisibilityChange = () => { if (document.visibilityState === 'visible') reload(); };
    window.addEventListener('tenant-allocation-updated', reload);
    window.addEventListener('focus', reload);
    document.addEventListener('visibilitychange', onVisibilityChange);
    return () => {
      window.removeEventListener('tenant-allocation-updated', reload);
      window.removeEventListener('focus', reload);
      document.removeEventListener('visibilitychange', onVisibilityChange);
    };
  }, []);
  useEffect(() => {
    let active = true;
    setLoading(true);
    setError('');
    void listStayTypeConversions(owner, 20, page * 20).then((result) => {
      if (active) { setItems(result.items); setTotal(result.total); }
    }).catch((reason: unknown) => {
      if (active) setError(showError(reason));
    }).finally(() => {
      if (active) setLoading(false);
    });
    return () => { active = false; };
  }, [owner, refresh, page]);

  return (
    <main className="stay-conversion-page">
      <header className="stay-conversion-page-heading">
        <div><p>{owner ? 'Owner Dashboard' : 'Tenant Dashboard'}</p><h1>{owner ? 'Stay Type Change Requests' : 'My Requests'}</h1></div>
        <Link to={owner ? '/owner/tenants' : '/tenant/requests'}>Back to {owner ? 'All Tenants' : 'Requests'}</Link>
      </header>
      {error && <p className="stay-conversion-error" role="alert">{error}<button type="button" onClick={() => setRefresh((value) => value + 1)}>Retry</button></p>}
      {loading ? <p role="status">Loading stay type change requests…</p>
        : !items.length ? <section className="stay-conversion-empty">No stay type change requests yet.</section>
          : <div className="stay-conversion-list">{items.map((item) => (
            <article key={item.id} className="stay-conversion-list-card">
              <div><strong>{item.propertyName}</strong><span className={`stay-conversion-status status-${item.status.toLowerCase()}`}>{conversionStatus(item.status, item.effectiveDate)}</span></div>
              <p>{item.tenantName} · {typeLabel(item.sourceStayType)} → {typeLabel(item.targetStayType)}</p>
              <ConversionRequestSummary item={item} />
              <small>Effective {dateLabel(item.effectiveDate)} · Version {item.requestVersion}</small>
              <Link to={owner ? `/owner/stay-conversions/${item.id}` : `/tenant/requests/stay-conversion/${item.id}`}>
                View Details
              </Link>
            </article>
          ))}</div>}
      <nav className="stay-conversion-actions" aria-label="Request pages">
        <button disabled={loading || page === 0} onClick={() => setPage(value => value - 1)}>Previous</button>
        <span>Page {page + 1}</span>
        <button disabled={loading || (page + 1) * 20 >= total} onClick={() => setPage(value => value + 1)}>Next</button>
      </nav>
    </main>
  );
}

function ConversionRequestSummary({ item }: { item: StayConversionListItem }) {
  const terms = item.financialPreview;
  const settlement = terms?.settlement;
  return <div className="stay-conversion-request-summary">
    <dl className="stay-conversion-terms">
      <div><dt>Current rent</dt><dd>{money(item.oldAgreedRent)} /{item.sourceStayType === 'DAILY' ? 'day' : 'month'} · configured {money(item.oldBaseRent)}</dd></div>
      <div><dt>Current discount</dt><dd>{money(item.oldBaseRent - item.oldAgreedRent)}</dd></div>
      <div><dt>Proposed rent</dt><dd>{money(item.newAgreedRent)} /{item.targetStayType === 'DAILY' ? 'day' : 'month'} · configured {money(item.newBaseRent)}</dd></div>
      <div><dt>Proposed discount</dt><dd>{money(item.newBaseRent - item.newAgreedRent)}</dd></div>
      <div><dt>Effective date</dt><dd>{dateLabel(item.effectiveDate)}</dd></div>
      <div><dt>Rent collection date</dt><dd>{dateLabel(item.collectionDate)}</dd></div>
      {item.collectionDay != null && <div><dt>Monthly collection day</dt><dd>{item.collectionDay}</dd></div>}
      {item.dailyStayDuration != null && <>
        <div><dt>Daily stay duration</dt><dd>{item.dailyStayDuration} days</dd></div>
        <div><dt>Planned checkout</dt><dd>{dateLabel(item.plannedCheckout)}</dd></div>
      </>}
      <div><dt>Final payment deadline</dt><dd>{dateLabel(terms?.finalPaymentDeadline)}</dd></div>
      <div><dt>Grace period</dt><dd>{terms?.graceDays ?? 'Not available'} days</dd></div>
      <div><dt>New invoice amount</dt><dd>{money(terms?.newInvoiceAmount)}</dd></div>
      <div><dt>Expected outstanding</dt><dd>{money(terms?.expectedOutstanding)}</dd></div>
      <div><dt>Security deposit</dt><dd>{money(terms?.securityDeposit)}</dd></div>
      {terms?.ownerNotes && <div><dt>Owner reason</dt><dd>{terms.ownerNotes}</dd></div>}
    </dl>
    {settlement && <p>
      Previous-period settlement: {money(settlement.reduction)} charge reduction ·
      {' '}{money(settlement.actualPayments)} payments received ·
      {' '}{money(settlement.outstandingAfterSettlement)} outstanding after settlement.
    </p>}
  </div>;
}

export function TenantStayConversionRequests() {
  const [items, setItems] = useState<StayConversionListItem[]>([]);
  const [error, setError] = useState('');
  const [unavailable, setUnavailable] = useState(false);
  const [refresh, setRefresh] = useState(0);
  useEffect(() => {
    const reload = () => setRefresh(value => value + 1);
    const onVisibilityChange = () => { if (document.visibilityState === 'visible') reload(); };
    window.addEventListener('tenant-allocation-updated', reload);
    window.addEventListener('focus', reload);
    document.addEventListener('visibilitychange', onVisibilityChange);
    return () => {
      window.removeEventListener('tenant-allocation-updated', reload);
      window.removeEventListener('focus', reload);
      document.removeEventListener('visibilitychange', onVisibilityChange);
    };
  }, []);
  useEffect(() => {
    let active = true;
    setError('');
    setUnavailable(false);
    void listStayTypeConversions(false, 20, 0).then((result) => {
      if (active) setItems(result.items);
    }).catch((reason: unknown) => {
      if (!active) return;
      const message = showError(reason);
      if (/tenant_stay_conversion_list_v1/i.test(message) && /(404|not found|could not find|schema cache|does not exist)/i.test(message)) {
        setUnavailable(true);
        return;
      }
      setError(message);
    });
    return () => { active = false; };
  }, [refresh]);
  if (unavailable) return null;
  return (
    <section className="stay-conversion-inbox">
      <div className="stay-conversion-inbox-heading"><h2>Stay Type Change Requests</h2><button type="button" onClick={() => setRefresh((value) => value + 1)}>Refresh</button></div>
      {error && <p role="alert" className="stay-conversion-error">{error}</p>}
      {!error && !items.length && <p>No stay type change requests.</p>}
      {items.map((item) => (
        <article key={item.id}>
          <div><strong>{item.propertyName}</strong><span className={`stay-conversion-status status-${item.status.toLowerCase()}`}>{conversionStatus(item.status, item.effectiveDate)}</span></div>
          <p>{typeLabel(item.sourceStayType)} → {typeLabel(item.targetStayType)} · Effective {dateLabel(item.effectiveDate)}</p>
          <ConversionRequestSummary item={item} />
          <Link to={`/tenant/requests/stay-conversion/${item.id}`}>View Details</Link>
        </article>
      ))}
      <Link to="/tenant/requests/stay-conversion">View all Stay Type Change Requests</Link>
    </section>
  );
}

export function StayTypeConversionDetailPage({ owner }: { owner: boolean }) {
  const [consented, setConsented] = useState(false);
  const { requestId = '' } = useParams();
  const [request, setRequest] = useState<StayConversionRequest | null>(null);
  const [loading, setLoading] = useState(true);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const [notice, setNotice] = useState('');
  const [reason, setReason] = useState('');
  const [refresh, setRefresh] = useState(0);
  const canReview = !owner && request?.status === 'PENDING_TENANT';
  useEffect(() => {
    let active = true;
    setLoading(true);
    setError('');
    void getStayTypeConversion(requestId).then((result) => {
      if (active) setRequest(result);
    }).catch((cause: unknown) => {
      if (active) setError(showError(cause));
    }).finally(() => {
      if (active) setLoading(false);
    });
    return () => { active = false; };
  }, [requestId, refresh]);
  useEffect(() => {
    const reload = () => setRefresh(value => value + 1);
    const onVisibilityChange = () => { if (document.visibilityState === 'visible') reload(); };
    window.addEventListener('tenant-allocation-updated', reload);
    window.addEventListener('focus', reload);
    document.addEventListener('visibilitychange', onVisibilityChange);
    return () => {
      window.removeEventListener('tenant-allocation-updated', reload);
      window.removeEventListener('focus', reload);
      document.removeEventListener('visibilitychange', onVisibilityChange);
    };
  }, []);

  const terms = request?.proposed_terms_snapshot;
  const currentTerms = request?.source_terms_snapshot;
  const canAccept = !owner && request?.status === 'PENDING_TENANT' && request.effective_date >= conversionBusinessDate();
  const canCancel = owner && ['PENDING_TENANT', 'ACCEPTED'].includes(request?.status || '');
  const backPath = owner ? '/owner/stay-conversions' : '/tenant/requests';
  const direction = useMemo(() => request
    ? `${typeLabel(request.source_stay_type)} → ${typeLabel(request.target_stay_type)}`
    : '', [request]);

  const decide = async (action: 'accept' | 'reject' | 'cancel') => {
    if (!request) return;
    setBusy(true);
    setError('');
    setNotice('');
    try {
      if (action === 'accept') {
        if (!consented) return;
        const result = await acceptStayTypeConversion(request.id, request.request_version);
        setConsented(false);
        if (result.status === 'EXECUTED') setNotice('Your stay type change is complete.');
        else setNotice('Your consent is recorded for this request version. The conversion will execute on its effective date.');
      } else if (action === 'reject') {
        await rejectStayTypeConversion(request.id, reason.trim() || null);
        setNotice('You rejected this stay type change request.');
      } else {
        await cancelStayTypeConversion(request.id, reason.trim() || null);
        setNotice('The stay type change request was cancelled.');
      }
      await refreshOnboarding();
    } catch (cause) {
      setError(showError(cause));
    } finally {
      setBusy(false);
    }
  };

  if (loading) return <main className="stay-conversion-page"><p role="status">Loading request details…</p></main>;
  if (!request) return <main className="stay-conversion-page"><p className="stay-conversion-error" role="alert">{error || 'Request is unavailable.'}</p><Link to={backPath}>Back</Link></main>;

  return (
    <main className="stay-conversion-page">
      <Link className="stay-conversion-back" to={backPath}>← Back to {owner ? 'Stay Type Change Requests' : 'My Requests'}</Link>
      <header className="stay-conversion-page-heading">
        <div><p>Stay Type Change Request · Version {request.request_version}</p><h1>{direction}</h1></div>
        <span className={`stay-conversion-status status-${request.status.toLowerCase()}`}>{conversionStatus(request.status, request.effective_date)}</span>
      </header>
      <p className="stay-conversion-property">{request.propertyName}{request.tenantName ? ` · ${request.tenantName}` : ''}</p>
      {request.ownerName && <p className="stay-conversion-property">Proposed by {request.ownerName}</p>}
      {error && <p role="alert" className="stay-conversion-error">{error}</p>}
      {notice && <p role="status" className="stay-conversion-notice">{notice}</p>}
      <section className="stay-conversion-columns stay-conversion-detail-columns">
        <article><h2>Existing stay terms</h2><TermRows terms={currentTerms} current /></article>
        <article><h2>Proposed stay terms</h2><TermRows terms={terms} /></article>
      </section>
      {request.tenant_consented_at && <p className="stay-conversion-consent-note">Tenant consent recorded for version {request.consent_version} on {dateLabel(request.tenant_consented_at)}.</p>}
      {request.status === 'BLOCKED' && <p role="alert" className="stay-conversion-error">
        The conversion could not be completed. Your existing rent remains unchanged.
        {typeof request.execution_details.error === 'string' ? ` ${request.execution_details.error}` : ''}
      </p>}
      {request.status === 'EXECUTED' && <p className="stay-conversion-notice">
        Conversion completed{typeof request.execution_details.invoiceNumber === 'string' ? ` · new invoice ${request.execution_details.invoiceNumber}` : ''}.
        {request.execution_details.invoiceAmount != null ? ` Amount ${money(request.execution_details.invoiceAmount)}.` : ''}
      </p>}
      <FinancialSummary terms={terms} />
      {canReview && (
        <section className="stay-conversion-decision">
          {canAccept
            ? <label className="stay-conversion-consent"><input type="checkbox" checked={consented} onChange={event => setConsented(event.target.checked)} />I accept the proposed rent, invoice settlement, collection dates and billing terms.</label>
            : <p>This proposal has expired. You can reject it; ask the owner to send current terms if you still want to proceed.</p>}
          <p>Review both sets of terms and confirm only if you agree. Your consent applies to version {request.request_version}.</p>
          <label>Reason (optional)<textarea maxLength={1000} value={reason} onChange={(event) => setReason(event.target.value)} /></label>
          <div className="stay-conversion-actions">
            <button type="button" className="stay-conversion-secondary" disabled={busy} onClick={() => void decide('reject')}>Reject Request</button>
            {canAccept && <button type="button" className="stay-conversion-primary" disabled={busy || !consented} onClick={() => void decide('accept')}>Accept &amp; Confirm</button>}
          </div>
        </section>
      )}
      {canCancel && (
        <section className="stay-conversion-decision">
          <label>Cancellation reason (optional)<textarea maxLength={1000} value={reason} onChange={(event) => setReason(event.target.value)} /></label>
          <button type="button" className="stay-conversion-secondary" disabled={busy}
            onClick={() => void decide('cancel')}>{busy ? 'Cancelling…' : 'Cancel Request'}</button>
        </section>
      )}
      {request.events.length > 0 && (
        <section className="stay-conversion-history"><h2>Conversion history</h2>
          <ol>{request.events.map((event, index) => (
            <li key={`${event.event}-${event.createdAt}-${index}`}><strong>{event.event.replaceAll('_', ' ')}</strong><time>{new Date(event.createdAt).toLocaleString('en-IN', { timeZone: 'Asia/Kolkata' })}</time></li>
          ))}</ol>
        </section>
      )}
    </main>
  );
}
