import React, { useRef, useState } from 'react';
import { Loader2 } from 'lucide-react';
import type { PropertyRecord } from './propertyApi';
import { PropertyDialog, propertyDialogButton } from './PropertyDialog';

export function PropertySummary({ property }: { property: PropertyRecord }) {
  return <dl className="grid min-w-0 grid-cols-1 gap-3 rounded-xl border border-slate-200 bg-slate-50 p-4 text-sm dark:border-slate-700 dark:bg-slate-900 sm:grid-cols-2">
    {Object.entries({ Property: property.propertyName, 'Property code': property.propertyCode, Owner: property.ownerName, Status: property.approvalStatus.replaceAll('_', ' ') }).map(([label, value]) =>
      <div key={label} className="min-w-0"><dt className="text-xs text-slate-500 dark:text-slate-400">{label}</dt><dd className="mt-1 break-words font-medium">{value || 'Not provided'}</dd></div>)}
  </dl>;
}

export type PropertyAction = 'DELETE' | 'ARCHIVE' | 'APPROVE' | 'REJECTED' | 'CORRECTIONS_REQUIRED' | 'SUSPENDED' | 'UNDER_REVIEW';
const titles: Record<PropertyAction, string> = { DELETE: 'Permanently delete property', ARCHIVE: 'Archive property', APPROVE: 'Approve and verify location', REJECTED: 'Reject property', CORRECTIONS_REQUIRED: 'Request corrections', SUSPENDED: 'Suspend property', UNDER_REVIEW: 'Mark under review' };
export function PropertyActionDialog({ property, action, onClose, onSubmit }: {
  property: PropertyRecord; action: PropertyAction; onClose: () => void; onSubmit: (reason: string) => Promise<void>;
}) {
  const [reason, setReason] = useState('');
  const [code, setCode] = useState('');
  const [error, setError] = useState('');
  const [busy, setBusy] = useState(false);
  const lock = useRef(false);
  const destructive = ['DELETE', 'REJECTED', 'SUSPENDED'].includes(action);
  const reasonRequired = !['APPROVE', 'UNDER_REVIEW'].includes(action);
  const minReason = ['DELETE', 'ARCHIVE'].includes(action) ? 10 : 1;
  const reasonValid = !reasonRequired || reason.trim().length >= minReason && reason.trim().length <= 2000;
  const codeValid = action !== 'DELETE' || code === property.propertyCode;
  const submit = async () => {
    if (lock.current || !reasonValid || !codeValid) return;
    lock.current = true; setBusy(true); setError('');
    try { await onSubmit(reason.trim()); onClose(); }
    catch (failure) { setError(failure instanceof Error ? failure.message : 'The operation could not finish. Retry safely.'); }
    finally { lock.current = false; setBusy(false); }
  };
  return <PropertyDialog title={titles[action]} description={action === 'DELETE' ? 'This action cannot be undone.' : 'Confirm this change to the property.'}
    onClose={onClose} busy={busy} footer={<>
      <button type="button" disabled={busy} onClick={onClose} className={propertyDialogButton}>Cancel</button>
      <button type="button" disabled={busy || !reasonValid || !codeValid} onClick={() => void submit()}
        className={`${propertyDialogButton} inline-flex items-center justify-center gap-2 border-transparent text-white ${destructive ? 'bg-red-600' : 'bg-[#047857]'}`}>
        {busy && <Loader2 className="size-4 animate-spin motion-reduce:animate-none" />}{busy ? 'Processing…' : titles[action]}</button>
    </>}>
    <div className="space-y-5"><PropertySummary property={property} />
      {action === 'DELETE' ? <div className="space-y-2 text-sm"><h3 className="font-semibold">What will happen?</h3>
        <ul className="list-disc space-y-1 pl-5 text-slate-600 dark:text-slate-300"><li>The property will first be archived if necessary and removed from the marketplace.</li><li>Property-owned photographs will be removed.</li><li>Eligible property records will then be permanently deleted.</li></ul>
        <p className="rounded-lg bg-red-50 p-3 text-red-800 dark:bg-red-950/30 dark:text-red-200">Protected tenant, occupancy, financial or legal records block deletion. If cleanup fails, the property stays archived and you can retry safely.</p></div>
        : <p className="text-sm text-slate-600 dark:text-slate-300">{action === 'ARCHIVE' ? 'Remove this property from the owner dashboard and public marketplace. Photographs, revisions and history will be retained.'
          : action === 'APPROVE' ? 'Confirm that the submitted details and GPS location are verified. Publication completes only after the approved photographs are ready.'
          : action === 'SUSPENDED' ? 'Remove this property from public listings and suspend its publication.'
          : action === 'CORRECTIONS_REQUIRED' ? 'Describe the changes the owner must make before approval.'
          : action === 'REJECTED' ? 'Explain why this submission cannot be approved.' : 'Mark this submission as under review.'}</p>}
      {reasonRequired && <label className="block text-sm font-medium">{action === 'CORRECTIONS_REQUIRED' ? 'Correction notes' : 'Reason'} *
        <textarea rows={4} maxLength={2000} disabled={busy} value={reason} aria-describedby="property-action-reason-help"
          onChange={(event) => setReason(event.target.value)} className="mt-2 w-full rounded-lg border border-slate-300 bg-transparent p-3 dark:border-slate-600" />
        <span id="property-action-reason-help" className="mt-1 block text-xs font-normal text-slate-500 dark:text-slate-400">{minReason}–2000 characters. {reason.trim().length}/2000</span>
        {reason.length > 0 && !reasonValid && <span className="mt-1 block text-xs text-red-600 dark:text-red-400">Enter at least {minReason} characters.</span>}
      </label>}
      {action === 'DELETE' && <label className="block text-sm font-medium">Type the exact property code to confirm *
        <span className="mt-1 block break-all font-mono text-xs">{property.propertyCode}</span>
        <input value={code} disabled={busy} autoComplete="off" spellCheck={false} onChange={(event) => setCode(event.target.value)}
          className="mt-2 min-h-11 w-full rounded-lg border border-slate-300 bg-transparent px-3 dark:border-slate-600" />
        {code.length > 0 && !codeValid && <span className="mt-1 block text-xs text-red-600 dark:text-red-400">The property code must match exactly.</span>}
      </label>}
      {busy && <p role="status" className="rounded-lg bg-slate-100 p-3 text-sm dark:bg-slate-800">{action === 'DELETE' ? 'Processing archive, media cleanup and database deletion. Please keep this dialog open; closing the page does not cancel server work.' : 'Submitting the change. Please wait for confirmation.'}</p>}
      {error && <p role="alert" className="rounded-lg bg-red-50 p-3 text-sm text-red-700 dark:bg-red-950/30 dark:text-red-300">{error}</p>}
    </div>
  </PropertyDialog>;
}
