import React, { useEffect, useRef, useState } from 'react';
import { Loader2 } from 'lucide-react';
import { adminPropertyDeletionPreview, type PropertyDeletionPreview, type PropertyRecord } from './propertyApi';
import { PropertyDialog, propertyDialogButton } from './PropertyDialog';

export function PropertySummary({ property }: { property: PropertyRecord }) {
  return <dl className="grid min-w-0 grid-cols-1 gap-3 rounded-xl border border-slate-200 bg-slate-50 p-4 text-sm dark:border-slate-700 dark:bg-slate-900 sm:grid-cols-2">
    {Object.entries({ Property: property.propertyName, 'Property code': property.propertyCode, Owner: property.ownerName, Status: property.approvalStatus.replaceAll('_', ' ') }).map(([label, value]) =>
      <div key={label} className="min-w-0"><dt className="text-xs text-slate-500 dark:text-slate-400">{label}</dt><dd className="mt-1 break-words font-medium">{value || 'Not provided'}</dd></div>)}
  </dl>;
}

export type PropertyAction = 'DELETE' | 'RESTORE' | 'ARCHIVE' | 'APPROVE' | 'REJECTED' | 'CORRECTIONS_REQUIRED' | 'SUSPENDED' | 'UNDER_REVIEW';
const titles: Record<PropertyAction, string> = { DELETE: 'Permanently delete property', RESTORE: 'Restore property', ARCHIVE: 'Archive property', APPROVE: 'Approve and verify location', REJECTED: 'Reject property', CORRECTIONS_REQUIRED: 'Request corrections', SUSPENDED: 'Suspend property', UNDER_REVIEW: 'Mark under review' };
export function PropertyActionDialog({ property, action, onClose, onSubmit }: {
  property: PropertyRecord; action: PropertyAction; onClose: () => void; onSubmit: (reason: string, code: string, confirmed: boolean) => Promise<void>;
}) {
  const [reason, setReason] = useState('');
  const [code, setCode] = useState('');
  const [confirmed, setConfirmed] = useState(false);
  const [preview, setPreview] = useState<PropertyDeletionPreview | null>(null);
  const [previewError, setPreviewError] = useState('');
  useEffect(() => {
    if (action !== 'DELETE') return;
    let active = true;
    void adminPropertyDeletionPreview(property.id).then((value) => { if (active) setPreview(value); })
      .catch((failure: unknown) => { if (active) setPreviewError(failure instanceof Error ? failure.message : 'Unable to load deletion impact. Close and retry.'); });
    return () => { active = false; };
  }, [action, property.id]);
  const [error, setError] = useState('');
  const [busy, setBusy] = useState(false);
  const lock = useRef(false);
  const destructive = ['DELETE', 'REJECTED', 'SUSPENDED'].includes(action);
  const reasonRequired = !['APPROVE', 'UNDER_REVIEW'].includes(action);
  const minReason = ['DELETE', 'ARCHIVE', 'RESTORE'].includes(action) ? 10 : 1;
  const reasonValid = !reasonRequired || reason.trim().length >= minReason && reason.trim().length <= 2000;
  const codeValid = action !== 'DELETE' || Boolean(preview && code === preview.propertyCode && confirmed);
  const submit = async () => {
    if (lock.current || !reasonValid || !codeValid) return;
    lock.current = true; setBusy(true); setError('');
    try { await onSubmit(reason.trim(), code, confirmed); onClose(); }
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
      {action === 'DELETE' ? <div className="space-y-3 text-sm">
        <div className="rounded-lg bg-red-50 p-3 text-red-800 dark:bg-red-950/30 dark:text-red-200">
          <p className="font-semibold">This property will be permanently removed from operational access and the marketplace. This action cannot be undone.</p>
          <ul className="mt-2 list-disc space-y-1 pl-5">
            <li>All active tenants will be automatically checked out; pending joining requests and reservations will be cancelled.</li>
            <li>Future rent billing will stop. Tenant and owner accounts will remain active.</li>
            <li>Financial records, payment proofs and historical stays will be preserved.</li>
            <li>Historical records will be securely backed up.</li>
            <li>Eligible property photographs and QR media will be removed. Failed media cleanup can be retried from Deleted Properties History.</li>
          </ul>
        </div>
        {previewError ? <p role="alert">{previewError}</p> : !preview ? <p role="status">Loading current deletion impact...</p> : <>
          <dl className="grid grid-cols-2 gap-3">{Object.entries({ Property: preview.propertyName, Code: preview.propertyCode, Owner: preview.ownerName,
            'Active tenants': preview.activeTenants, 'Historical tenants': preview.historicalTenants, Floors: preview.floors, Rooms: preview.rooms, Beds: preview.beds,
            'Pending joining requests': preview.pendingJoiningRequests, 'Future reservations': preview.futureReservations,
            'Financial records preserved': preview.financialRecords, 'Outstanding rent (INR)': preview.outstandingRent,
            'Recorded security deposits (INR)': preview.recordedSecurityDeposits, 'Unsettled deposits': preview.unsettledSecurityDeposits ?? 'Not reconciled' }).map(([label, value]) =>
            <div key={label}><dt className="text-xs text-slate-500">{label}</dt><dd className="break-words font-medium">{value}</dd></div>)}</dl>
          <p className="text-xs text-slate-500">{preview.depositNote}</p>
        </>}
        <label className="flex items-start gap-2"><input type="checkbox" checked={confirmed} disabled={busy || !preview} onChange={(event) => setConfirmed(event.target.checked)} />I confirm permanent removal and automatic closure of all active stays.</label>
      </div>
        : <p className="text-sm text-slate-600 dark:text-slate-300">{action === 'ARCHIVE' ? 'Remove this property from the marketplace and prevent new joining and reservations. Existing tenants, rent collection, billing and checkout remain available.'
          : action === 'RESTORE' ? 'Restore new joining and reservations. Marketplace visibility will resume only if existing approval, publication, owner and location requirements are satisfied.'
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
      {busy && <p role="status" className="rounded-lg bg-slate-100 p-3 text-sm dark:bg-slate-800">{action === 'DELETE' ? 'Creating the private backup, closing active stays and removing the property, then cleaning up media. Please keep this dialog open; closing the page does not cancel server work.' : 'Submitting the change. Please wait for confirmation.'}</p>}
      {error && <p role="alert" className="rounded-lg bg-red-50 p-3 text-sm text-red-700 dark:bg-red-950/30 dark:text-red-300">{error}</p>}
    </div>
  </PropertyDialog>;
}
