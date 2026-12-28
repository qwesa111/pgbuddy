import React, { useCallback, useEffect, useRef, useState } from 'react';
import { AlertTriangle, RefreshCw, ShieldCheck } from 'lucide-react';
import { ModalSheet } from '../../components/ui/Primitives';
import {
  listAdminCheckoutDisputes,
  resolveCheckoutDispute,
} from '../../features/checkout/checkoutApi';
import type { AdminCheckoutDisputeRow } from '../../features/checkout/checkoutApi';
import { indianDate } from '../../features/onboarding/onboardingApi';

type Resolution = 'APPROVE' | 'REJECT';

function displayDate(value: string | null | undefined) {
  if (!value) return 'Unavailable';
  const date = new Date(value);
  return Number.isNaN(date.getTime())
    ? value
    : new Intl.DateTimeFormat('en-IN', { dateStyle: 'medium', timeZone: 'Asia/Kolkata' }).format(date);
}

export const AdminCheckoutDisputesPage: React.FC = () => {
  const [rows, setRows] = useState<AdminCheckoutDisputeRow[]>([]);
  const [selected, setSelected] = useState<AdminCheckoutDisputeRow | null>(null);
  const [resolution, setResolution] = useState<Resolution | null>(null);
  const [resolutionReason, setResolutionReason] = useState('');
  const [actualCheckoutDate, setActualCheckoutDate] = useState(indianDate);
  const [loading, setLoading] = useState(true);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const [notice, setNotice] = useState('');
  const [page, setPage] = useState(0);
  const [totalCount, setTotalCount] = useState(0);
  const [retry, setRetry] = useState(0);
  const idempotencyKey = useRef('');
  const pageSize = 20;

  const load = useCallback(async () => {
    setLoading(true);
    setError('');
    try {
      const result = await listAdminCheckoutDisputes(page * pageSize, pageSize);
      setRows(result.items);
      setTotalCount(result.totalCount);
    } catch (reason) {
      setError(reason instanceof Error ? reason.message : 'Checkout disputes could not be loaded.');
    } finally {
      setLoading(false);
    }
  }, [page]);

  useEffect(() => {
    void load();
  }, [load, retry]);

  const openResolution = (decision: Resolution) => {
    setResolution(decision);
    setResolutionReason('');
    setActualCheckoutDate(indianDate());
    idempotencyKey.current = crypto.randomUUID();
    setError('');
  };

  const closeResolution = () => {
    if (busy) return;
    setResolution(null);
    idempotencyKey.current = '';
  };

  const confirmResolution = async () => {
    if (!selected || !resolution || resolutionReason.trim().length < 3) return;
    setBusy(true);
    setError('');
    setNotice('');
    try {
      const result = await resolveCheckoutDispute({
        requestId: selected.id,
        resolution,
        reason: resolutionReason.trim(),
        actualCheckoutDate: resolution === 'APPROVE' ? actualCheckoutDate : undefined,
        idempotencyKey: idempotencyKey.current,
      });
      if (result.status !== (resolution === 'APPROVE' ? 'APPROVED' : 'REJECTED')
        || result.resolvedByAdministrator !== true
        || (resolution === 'APPROVE' && result.bedReleased !== true)
        || (resolution === 'REJECT' && result.bedReleased !== false)) {
        throw new Error('The server did not confirm the requested checkout resolution.');
      }
      setNotice(`Dispute ${resolution === 'APPROVE' ? 'approved' : 'rejected'} successfully.`);
      setSelected(null);
      setResolution(null);
      idempotencyKey.current = '';
      setPage(0);
      setRetry((value) => value + 1);
    } catch (reason) {
      setError(reason instanceof Error ? reason.message : 'Checkout dispute could not be resolved.');
    } finally {
      setBusy(false);
    }
  };

  const maxPage = Math.max(0, Math.ceil(totalCount / pageSize) - 1);

  return (
    <main className="space-y-5 p-4 sm:p-6">
      <header className="flex flex-wrap items-start justify-between gap-3">
        <div>
          <p className="text-xs font-semibold uppercase tracking-wide text-amber-700">Super Admin · AAL2 required</p>
          <h1 className="mt-1 text-2xl font-bold">Checkout Disputes</h1>
          <p className="mt-1 max-w-2xl text-sm text-slate-600 dark:text-slate-300">
            Review tenant-escalated requests, including requests routed here when the owner account is unavailable. Decisions are recorded with immutable audit history.
          </p>
        </div>
        <button type="button" onClick={() => setRetry((value) => value + 1)} disabled={loading}
          className="inline-flex min-h-10 items-center gap-2 rounded-xl border px-3 text-sm font-semibold disabled:opacity-60">
          <RefreshCw size={16} /> Refresh
        </button>
      </header>

      {notice && <p role="status" className="rounded-xl border border-emerald-200 bg-emerald-50 p-3 text-sm text-emerald-800">{notice}</p>}
      {error && <div role="alert" className="rounded-xl border border-red-200 bg-red-50 p-3 text-sm text-red-800">
        {error} <button type="button" className="ml-2 underline" onClick={() => setRetry((value) => value + 1)}>Retry</button>
      </div>}
      {loading ? <p role="status" className="rounded-2xl border p-5 text-sm text-slate-600">Loading checkout disputes…</p>
        : rows.length === 0 ? <div className="rounded-2xl border p-6 text-sm text-slate-600">No eligible checkout disputes are awaiting review.</div>
          : <div className="space-y-3">
            {rows.map((row) => <article key={row.id} className="rounded-2xl border border-slate-200 bg-white p-4 shadow-sm dark:border-slate-700 dark:bg-slate-900">
              <div className="flex flex-wrap items-start justify-between gap-3">
                <div>
                  <div className="flex flex-wrap items-center gap-2">
                    <h2 className="font-semibold">{row.tenant_name || 'Tenant name unavailable'} · {row.property_name}</h2>
                    <span className="rounded-full bg-amber-100 px-2 py-1 text-xs font-semibold text-amber-800">{row.dispute_previous_status}</span>
                  </div>
                  <p className="mt-1 text-sm text-slate-600 dark:text-slate-300">
                    Owner: {row.owner_name || 'Unavailable'} · Disputed {displayDate(row.disputed_at)}
                  </p>
                </div>
                <button type="button" onClick={() => { setSelected(row); setError(''); }}
                  className="min-h-10 rounded-xl border px-3 text-sm font-semibold">Review record</button>
              </div>
              <p className="mt-3 text-sm"><strong>Tenant dispute:</strong> {row.tenant_dispute_reason}</p>
              {row.rejection_reason && <p className="mt-1 text-sm"><strong>Owner rejection:</strong> {row.rejection_reason}</p>}
            </article>)}
          </div>}

      {!loading && totalCount > 0 && <div className="flex items-center justify-between text-sm">
        <span>{totalCount} dispute{totalCount === 1 ? '' : 's'}</span>
        <div className="flex gap-2">
          <button type="button" disabled={page === 0} onClick={() => setPage((value) => value - 1)} className="rounded-lg border px-3 py-2 disabled:opacity-50">Previous</button>
          <span className="px-2 py-2">Page {page + 1} of {maxPage + 1}</span>
          <button type="button" disabled={page >= maxPage} onClick={() => setPage((value) => value + 1)} className="rounded-lg border px-3 py-2 disabled:opacity-50">Next</button>
        </div>
      </div>}

      <ModalSheet open={Boolean(selected)} onClose={() => setSelected(null)} title="Checkout dispute details">
        {selected && <div className="max-h-[70vh] space-y-3 overflow-y-auto text-sm">
          <p><strong>Tenant:</strong> {selected.tenant_name || 'Unavailable'} · {selected.tenant_mobile || 'Mobile unavailable'}</p>
          <p><strong>Owner:</strong> {selected.owner_name || 'Unavailable'} · {selected.owner_reviewer_name || 'No owner reviewer recorded'}</p>
          <p><strong>Property:</strong> {selected.property_name}</p>
          <p><strong>Room / floor / bed:</strong> {selected.room_number || 'Unavailable'} / {selected.floor_name || 'Unavailable'} / {selected.bed_code || 'Unavailable'}</p>
          <p><strong>Joining date:</strong> {displayDate(selected.joining_date)} · <strong>Requested checkout:</strong> {displayDate(selected.requested_checkout_date)}</p>
          <p><strong>Agreed rent:</strong> ₹{Number(selected.agreed_rent || 0).toLocaleString('en-IN')} · <strong>Security deposit:</strong> {selected.security_deposit == null ? 'Unavailable' : `₹${Number(selected.security_deposit).toLocaleString('en-IN')}`}</p>
          <p><strong>Outstanding rent:</strong> ₹{Number(selected.outstanding_rent || 0).toLocaleString('en-IN')}</p>
          <p><strong>Tenant reason:</strong> {selected.checkout_reason}</p>
          {selected.additional_notes && <p><strong>Tenant notes:</strong> {selected.additional_notes}</p>}
          {selected.rejection_reason && <p className="text-red-700"><strong>Original owner rejection:</strong> {selected.rejection_reason}</p>}
          {selected.owner_remarks && <p><strong>Original owner remarks:</strong> {selected.owner_remarks}</p>}
          {selected.dispute_previous_status === 'REJECTED' && <p><strong>Owner review:</strong> {selected.owner_reviewer_name || 'Unavailable'} · {displayDate(selected.reviewed_at)}</p>}
          {selected.audit_history.some((event) => event.event === 'REQUESTED' && event.detail.administratorAssisted === true)
            && <p className="rounded-lg bg-amber-50 p-3 text-amber-900">The owner account was unavailable when the tenant submitted this request.</p>}
          <div className="rounded-xl border p-3">
            <h3 className="mb-2 font-semibold">Immutable review history</h3>
            {selected.audit_history.length ? selected.audit_history.map((event, index) => <div key={`${event.createdAt}-${index}`} className="border-t py-2 first:border-0">
              <p className="font-medium">{event.event} · {displayDate(event.createdAt)}</p>
              <p className="text-slate-600">{event.previousStatus || '—'} → {event.newStatus || '—'}</p>
              {typeof event.detail.reason === 'string' && <p>{event.detail.reason}</p>}
              {typeof event.detail.ownerRejectionReason === 'string' && <p>Original rejection: {event.detail.ownerRejectionReason}</p>}
            </div>) : <p>No audit details were returned.</p>}
          </div>
          <div className="flex flex-wrap gap-2 border-t pt-3">
            <button type="button" onClick={() => openResolution('APPROVE')} className="inline-flex min-h-10 items-center gap-2 rounded-xl bg-emerald-700 px-3 text-white"><ShieldCheck size={16} /> Approve checkout</button>
            <button type="button" onClick={() => openResolution('REJECT')} className="inline-flex min-h-10 items-center gap-2 rounded-xl border border-red-300 px-3 text-red-700"><AlertTriangle size={16} /> Reject dispute</button>
          </div>
        </div>}
      </ModalSheet>

      <ModalSheet open={Boolean(resolution)} onClose={closeResolution}
        title={resolution === 'APPROVE' ? 'Confirm checkout approval' : 'Confirm dispute rejection'}
        subtitle="This decision is transactional, auditable and not reversible from this screen.">
        <div className="space-y-3">
          {resolution === 'APPROVE' && <label className="block space-y-1">
            <span className="text-sm font-medium">Actual checkout date (India business date)</span>
            <input type="date" min={selected?.joining_date} max={indianDate()} value={actualCheckoutDate}
              onChange={(event) => setActualCheckoutDate(event.target.value)} className="min-h-10 w-full rounded-lg border px-3" />
          </label>}
          {resolution === 'APPROVE' && <p className="rounded-lg bg-amber-50 p-3 text-sm text-amber-900">
            Approval ends the active stay, closes future billing and releases the bed now. Previously issued invoices, allocations, payments and receipts remain unchanged; a backdated date does not recalculate them. Final-period proration and deposit settlement are separate decisions.
          </p>}
          <label className="block space-y-1">
            <span className="text-sm font-medium">{resolution === 'APPROVE' ? 'Administrator resolution reason' : 'Mandatory rejection reason'}</span>
            <textarea required minLength={3} maxLength={2000} value={resolutionReason}
              onChange={(event) => setResolutionReason(event.target.value)} className="min-h-24 w-full rounded-lg border p-3" />
          </label>
          {error && <p role="alert" className="text-sm text-red-700">{error}</p>}
          <div className="flex justify-end gap-2">
            <button type="button" disabled={busy} onClick={closeResolution} className="min-h-10 rounded-xl border px-3">Cancel</button>
            <button type="button" disabled={busy || resolutionReason.trim().length < 3 || (resolution === 'APPROVE' && !actualCheckoutDate)}
              onClick={() => void confirmResolution()} className="min-h-10 rounded-xl bg-slate-900 px-4 font-semibold text-white disabled:opacity-50">
              {busy ? 'Saving…' : 'Confirm decision'}
            </button>
          </div>
        </div>
      </ModalSheet>
    </main>
  );
};
