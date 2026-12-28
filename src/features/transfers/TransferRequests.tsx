import React, { useEffect, useState } from 'react';
import { Link, useNavigate, useParams } from 'react-router-dom';
import { ArrowLeftRight, Check, Loader2, X } from 'lucide-react';
import { FullScreenActionPage } from '../../components/ui/FullScreenActionPage';
import { HomeSection, HomeText } from '../../pages/tenant/tenantHomeMotion';
import { inr, indianDate, Terms } from '../onboarding/onboardingApi';
import { refreshTransfers, transferRpc, TransferRequest, respondToTenantTransfer } from './transferApi';
import './transfers.css';

export const transferStatus = (r: TransferRequest) => r.status === 'PENDING_TENANT' && new Date(r.expires_at).getTime() <= Date.now() ? 'Expired' : r.status.replaceAll('_', ' ');
export function TransferTerms({ terms, title, compareTo }: { terms: Terms; title: string; compareTo?: Terms }) {
 const rows = [
  {label: 'Floor', value: terms.floorName, changed: !!compareTo && terms.floorName !== compareTo.floorName},
  {label: 'Room / Bed', value: `${terms.roomNumber} / ${terms.bedLabel}`, changed: !!compareTo && (terms.roomNumber !== compareTo.roomNumber || terms.bedLabel !== compareTo.bedLabel)},
  {label: 'Sharing', value: terms.sharingName, changed: !!compareTo && terms.sharingName !== compareTo.sharingName},
  {label: 'Base rent', value: inr(terms.baseRent), changed: !!compareTo && Number(terms.baseRent) !== Number(compareTo.baseRent)},
  {label: 'Discount', value: inr(terms.discount), changed: !!compareTo && Number(terms.discount) !== Number(compareTo.discount)},
  {label: 'Discount percentage', value: `${terms.discountPercent}%`, changed: !!compareTo && Number(terms.discountPercent) !== Number(compareTo.discountPercent)},
  {label: 'Agreed rent', value: inr(terms.agreedRent), changed: !!compareTo && Number(terms.agreedRent) !== Number(compareTo.agreedRent), prominent: true},
 ];
 return <section className="transfer-card transfer-confirm-card"><h3>{title}</h3><dl>{rows.map(({label, value, changed, prominent}) => <React.Fragment key={label}>
  <dt className={prominent ? 'transfer-term-prominent' : undefined}>{label}</dt>
  <dd className={`${changed ? 'transfer-term-changed' : ''} ${prominent ? 'transfer-term-prominent' : ''}`.trim()}>{value}</dd>
 </React.Fragment>)}</dl></section>;
}
export function TransferRequests({ owner = false, stayId }: { owner?: boolean; stayId?: string }) {
 const [page, setPage] = useState(0); const [refresh, setRefresh] = useState(0);
 const [result, setResult] = useState<{items: TransferRequest[]; total: number}>({items: [], total: 0});
 const [error, setError] = useState(''); const [loading, setLoading] = useState(true);
 useEffect(() => { const update = () => setRefresh(n => n + 1); window.addEventListener('tenant-transfer-updated', update); return () => window.removeEventListener('tenant-transfer-updated', update); }, []);
 useEffect(() => { let active = true; setLoading(true); setError('');
  void transferRpc<typeof result>('tenant_transfer_list_v1', {p_owner: owner, p_stay_id: stayId || null, p_offset: page * 20, p_limit: 20})
   .then(data => { if (active) setResult(data); }).catch(e => { if (active) setError(e.message); }).finally(() => { if (active) setLoading(false); });
  return () => { active = false; };
 }, [owner, stayId, page, refresh]);
 return <section className="transfers"><h2><ArrowLeftRight size={20} />Accommodation Transfer Requests</h2>
  {loading ? <div className="on-skeleton" role="status">Loading transfer requests...</div> : error ? <div className="transfer-error" role="alert">{error}<button onClick={() => setRefresh(n => n + 1)}>Retry</button></div> : <>
   {!result.items.length && <p>No accommodation transfer requests.</p>}
   {result.items.map(r => <HomeSection className="transfer-card" key={r.id}><header><h3>{r.propertyName} {owner && `· ${r.tenantName}`}</h3><span className={`transfer-status status-${r.status}`}>{transferStatus(r)}</span></header>
    <p>Room {r.source_terms.roomNumber} / {r.source_terms.bedLabel} → Room {r.proposed_terms.roomNumber} / {r.proposed_terms.bedLabel}</p>
    <p>{inr(r.source_terms.agreedRent)} → {inr(r.proposed_terms.agreedRent)}</p>
    <p>Executes immediately on acceptance · Requested: {new Date(r.created_at).toLocaleDateString('en-IN', {timeZone:'Asia/Kolkata'})}</p>
    <Link to={`${owner ? '/owner/tenant-transfers' : '/tenant/requests/transfers'}/${r.id}`}>View Details</Link>
   </HomeSection>)}
   {result.total > 20 && <nav><button disabled={!page} onClick={() => setPage(page - 1)}>Previous</button><span>Page {page + 1}</span><button disabled={(page + 1) * 20 >= result.total} onClick={() => setPage(page + 1)}>Next</button></nav>}
  </>}
 </section>;
}
export function TransferRequestDetail({ owner = false }: { owner?: boolean }) {
 const {requestId} = useParams(); const navigate = useNavigate();
 const [r, setR] = useState<TransferRequest | null>(null); const [error, setError] = useState('');
 const [success, setSuccess] = useState('');
 const [consent, setConsent] = useState(false); const [reason, setReason] = useState(''); const [busy, setBusy] = useState(false);
 const [confirm, setConfirm] = useState<'accept' | 'reject' | 'cancel' | null>(null);
 useEffect(() => { let active = true; setR(null); setConsent(false); setError(''); setSuccess('');
  void transferRpc<TransferRequest>('tenant_transfer_detail_v1', {p_request_id: requestId}).then(v => {if(active) setR(v);}).catch(e => {if(active) setError(e.message);});
  return () => {active = false;};
 }, [requestId]);
 const back = () => navigate(owner ? '/owner/tenant-transfers' : '/tenant/requests');
 const act = async () => {
  if (!r || !confirm || busy || (confirm === 'accept' && !consent)) return;
  const action = confirm;
  setBusy(true); setError(''); setSuccess('');
  try {
   const response = owner
    ? await transferRpc<TransferRequest>('owner_cancel_tenant_transfer_v1', {p_request_id: r.id})
    : await respondToTenantTransfer({requestId: r.id, version: r.request_version, accept: confirm === 'accept', reason: reason || null});
   if (!owner && action === 'accept' && response.status === 'BLOCKED') {
    setR(response); setConsent(false);
    const message = response.execution_result?.message || 'The transfer was blocked and was not completed.';
    setError(message);
    try { await refreshTransfers(); } catch(refreshError) {
     setError(`${message} Request and accommodation refresh failed: ${refreshError instanceof Error ? refreshError.message : 'Refresh failed.'}`);
    }
    return;
   }
   const updated = await transferRpc<TransferRequest>('tenant_transfer_detail_v1', {p_request_id:r.id});
   setR(updated); setConsent(false);
   if (!owner && action === 'accept' && updated.status !== 'COMPLETED') {
    const message = updated.execution_result?.message
     || (updated.status === 'BLOCKED' ? 'The transfer was blocked and was not completed.' : `Transfer execution did not complete (status: ${updated.status}).`);
    setError(message);
    try { await refreshTransfers(); } catch(refreshError) {
     setError(`${message} Request and accommodation refresh failed: ${refreshError instanceof Error ? refreshError.message : 'Refresh failed.'}`);
    }
    return;
   }
   setConfirm(null);
   if (!owner && action === 'accept') setSuccess('Transfer completed. Your request status and accommodation details have been refreshed.');
   else if (!owner && action === 'reject') setSuccess('Transfer request rejected.');
   try { await refreshTransfers(); } catch(refreshError) {
    setError(`The request was updated, but refreshing the latest details failed: ${refreshError instanceof Error ? refreshError.message : 'Refresh failed.'}`);
   }
  } catch(e) { setError(e instanceof Error ? e.message : 'Request failed'); } finally {setBusy(false);}
 };
 const pending = r?.status === 'PENDING_TENANT' && new Date(r.expires_at).getTime() > Date.now();
 const rentDifference = r ? Number(r.proposed_terms.agreedRent) - Number(r.source_terms.agreedRent) : 0;
 return <FullScreenActionPage title="Accommodation Transfer Request" onClose={back} closeDisabled={busy} footer={r ? <>
   {owner ? <button disabled={busy || !['PENDING_TENANT','ACCEPTED','BLOCKED'].includes(r.status)} onClick={() => setConfirm('cancel')}>Cancel Request</button> : <button disabled={busy || !pending} onClick={() => setConfirm('reject')}><X size={16} />Reject</button>}
   {!owner && <button disabled={busy || !pending || !consent} onClick={() => {setError(''); setSuccess(''); setConfirm('accept');}}><Check size={16} />Accept Transfer</button>}
  </> : undefined}>
  <div className="transfers">{error && !confirm && <p role="alert" className="transfer-error">{error}</p>}{success && <p role="status" className="transfer-success">{success}</p>}{!r ? <p>Loading request...</p> : <>
   <HomeSection><h2><HomeText>{r.propertyName}</HomeText></h2><span className={`transfer-status status-${r.status}`}>{transferStatus(r)}</span></HomeSection>
   <div className="transfer-comparison"><TransferTerms title="Current accommodation at proposal" terms={r.source_terms}/><TransferTerms title="Proposed accommodation" terms={r.proposed_terms}/></div>
   <HomeSection className="transfer-card"><dl>{[
    ['Rent difference', Number(r.proposed_terms.agreedRent) === Number(r.source_terms.agreedRent) ? 'No rent change' : `${Number(r.proposed_terms.agreedRent) > Number(r.source_terms.agreedRent) ? 'Rent increased' : 'Rent decreased'} by ${inr(String(Math.abs(Number(r.proposed_terms.agreedRent)-Number(r.source_terms.agreedRent))))}`],
    ['Original joining date', r.source_terms.joiningDate], ['Stay type', r.source_terms.stayType], ['Execution', 'Immediately upon tenant acceptance'],
    ['Rent applicability', Number(r.proposed_terms.agreedRent) === Number(r.source_terms.agreedRent) ? 'No rent change' : `${r.rent_applicable_date} (India time); ${r.source_terms.stayType === 'MONTHLY' ? 'the full eligible current-cycle invoice may be recalculated using existing monthly proration rules' : 'issued daily invoices cannot be repriced'}`],
    ['Reason', r.reason], ['Owner notes', r.notes || 'None'],
    ['Requested', new Date(r.created_at).toLocaleString('en-IN',{timeZone:'Asia/Kolkata'})], ['Proposal version', String(r.request_version)],
    ['Acceptance deadline', new Date(r.expires_at).toLocaleString('en-IN',{timeZone:'Asia/Kolkata'})],
   ].map(([label,value]) => <React.Fragment key={label}><dt>{label}</dt><dd>{value}</dd></React.Fragment>)}</dl></HomeSection>
   <p>Your original joining date, registration, payment history and security deposit remain unchanged. If rent changes, only an eligible current-cycle invoice is recalculated; historical invoices are preserved.</p>
   {r.status === 'ACCEPTED' && <p>The transfer has been accepted and is being applied immediately.</p>}
   {r.status === 'BLOCKED' && <p role="status">{r.execution_result.message} The owner must cancel this request and send a revised proposal for fresh acceptance.</p>}
   {r.rejection_reason && <p>Rejection reason: {r.rejection_reason}</p>}
   {owner && <p>To revise material terms, cancel this request and reopen Transfer Tenant from the tenant details. The new proposal requires fresh tenant acceptance.</p>}
   {!owner && pending && <section className="transfer-card"><label className="transfer-consent"><input type="checkbox" checked={consent} onChange={e=>setConsent(e.target.checked)}/>I have reviewed and accept the proposed accommodation, rent applicability date and current-cycle invoice impact.</label><label>Optional rejection reason<textarea maxLength={1000} value={reason} onChange={e=>setReason(e.target.value)}/></label></section>}
   {confirm === 'accept' && <div className="transfer-confirm transfer-confirm-accept" role="alertdialog" aria-modal="true" aria-labelledby="transfer-accept-title">
    <section className="transfer-confirm-dialog">
     <header className="transfer-confirm-header">
      <div><h2 id="transfer-accept-title">Confirm accommodation transfer</h2><p>{r.tenantName || 'Tenant'}<span aria-hidden="true"> · </span>{r.propertyName}</p></div>
      <button type="button" className="transfer-confirm-close" aria-label="Cancel acceptance" disabled={busy} onClick={() => setConfirm(null)}><X size={20}/></button>
     </header>
     <div className="transfer-confirm-body">
      <div className="transfer-comparison transfer-confirm-comparison">
       <TransferTerms title="Current accommodation" terms={r.source_terms}/>
       <TransferTerms title="Proposed accommodation" terms={r.proposed_terms} compareTo={r.source_terms}/>
      </div>
      <section className="transfer-accept-details">
       <h3>Rent and request details</h3>
       <dl>
        <dt>Destination base rent</dt><dd>{inr(r.proposed_terms.baseRent)}</dd>
        <dt>Discount amount</dt><dd>{inr(r.proposed_terms.discount)}</dd>
        <dt>Discount percentage</dt><dd>{r.proposed_terms.discountPercent}%</dd>
        <dt>Rent difference</dt><dd className={rentDifference === 0 ? 'transfer-term-same' : 'transfer-term-changed'}>
         {rentDifference === 0 ? 'No rent change' : `${rentDifference > 0 ? 'Increase' : 'Decrease'} of ${inr(String(Math.abs(rentDifference)))}`}
        </dd>
        <dt>Transfer reason</dt><dd>{r.reason}</dd>
        <dt>Notes</dt><dd>{r.notes || 'None'}</dd>
       </dl>
      </section>
      <p className="transfer-accept-disclaimer">By accepting this request, your accommodation will be transferred immediately. {rentDifference === 0
       ? 'There is no rent change.'
       : <>Revised rent applies from {r.rent_applicable_date} (India time). {r.source_terms.stayType === 'MONTHLY'
        ? 'An eligible current-cycle invoice may be recalculated for its full invoice period using existing monthly proration rules, including days before the transfer.'
        : 'Existing issued daily invoices cannot be repriced.'}</>}
       {' '}Completed billing periods, existing payments and allocations, payment proofs, receipts and security deposit remain unchanged.</p>
      {error && <p role="alert" className="transfer-error">{error}</p>}
     </div>
     <footer className="transfer-confirm-footer">
      <button type="button" disabled={busy} onClick={() => setConfirm(null)}>Cancel</button>
      <button type="button" className="transfer-confirm-submit" disabled={busy || !pending || !consent} onClick={() => void act()}>
       {busy && <Loader2 className="animate-spin" size={16}/>} {busy ? 'Confirming...' : 'Confirm & Accept Transfer'}
      </button>
     </footer>
    </section>
   </div>}
   {confirm && confirm !== 'accept' && <section className="transfer-confirm" role="alertdialog" aria-label="Confirm transfer response">
    <h3>{confirm === 'reject' ? 'Reject this proposal?' : 'Cancel this request?'}</h3>
    <p>Version {r.request_version} · Room {r.proposed_terms.roomNumber} / {r.proposed_terms.bedLabel} · {inr(r.proposed_terms.agreedRent)}</p>
    {error && <p role="alert" className="transfer-error">{error}</p>}
    <div><button disabled={busy} onClick={()=>setConfirm(null)}>Back</button><button disabled={busy} onClick={()=>void act()}>{busy ? <Loader2 className="animate-spin" size={16}/> : 'Confirm'}</button></div>
   </section>}
  </>}</div>
 </FullScreenActionPage>;
}
