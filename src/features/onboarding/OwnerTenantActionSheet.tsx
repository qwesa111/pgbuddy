import React, { useEffect, useRef, useState } from 'react';
import { createPortal } from 'react-dom';
import { ArrowLeft, ArrowLeftRight, BedDouble, LoaderCircle, Wallet, X } from 'lucide-react';
import { inr, indianDate, onboardingRpc, refreshOnboarding, Terms } from './onboardingApi';
import { InventoryRow } from '../properties/inventoryApi';
import { transferInventory as inventoryPage, transferRpc, TransferQuote, requestTenantTransfer, refreshTransfers } from '../transfers/transferApi';
import { TransferRequests, TransferTerms } from '../transfers/TransferRequests';
import './ownerTenantManagement.css';

export interface TenantActionPreview {
  action: 'rent' | 'transfer';
  stayId: string | null;
  propertyId: string;
  name: string;
  property: string;
  terms: Terms | null;
}

export function OwnerTenantActionSheet({
  preview,
  onClose,
  onSuccess,
}: {
  preview: TenantActionPreview | null;
  onClose: () => void;
  onSuccess?: (message: string) => void;
}) {
  const content = useRef<HTMLDivElement>(null);
  const close = useRef(onClose);
  const [rent, setRent] = useState('');
  const [effectiveDate, setEffectiveDate] = useState(indianDate);
  const [floorId, setFloorId] = useState('');
  const [roomId, setRoomId] = useState('');
  const [bedId, setBedId] = useState('');
  const [floors, setFloors] = useState<InventoryRow[]>([]);
  const [rooms, setRooms] = useState<InventoryRow[]>([]);
  const [beds, setBeds] = useState<InventoryRow[]>([]);
  const [sharingTypes, setSharingTypes] = useState<InventoryRow[]>([]);
  const [sharingId, setSharingId] = useState('');
  const [reason, setReason] = useState('Tenant Request');
  const [notes, setNotes] = useState('');
  const [rentReason, setRentReason] = useState('Owner rent revision');
  const [idempotencyKey, setIdempotencyKey] = useState('');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const [closing, setClosing] = useState(false);
  const [inventoryLoading, setInventoryLoading] = useState(false);
  const [transferQuote, setTransferQuote] = useState<TransferQuote | null>(null);
  const [confirmTransfer, setConfirmTransfer] = useState(false);
  const [inventoryTotals, setInventoryTotals] = useState({floors: 0, sharing: 0, rooms: 0, beds: 0});
  const [loadingMore, setLoadingMore] = useState(false);
  const inventoryScope = useRef('');
  inventoryScope.current = `${preview?.propertyId || ''}:${floorId}:${sharingId}:${roomId}`;

  close.current = onClose;
  useEffect(() => {
    if (!preview) return;
    setError('');
    setTransferQuote(null);
    setConfirmTransfer(false);
    setRent(preview.terms?.agreedRent || '');
    setEffectiveDate(indianDate());
    setFloorId('');
    setRoomId('');
    setBedId('');
    setSharingId('');
    setClosing(false);
    setReason('Tenant Request');
    setNotes('');
    setRentReason('Owner rent revision');
    setIdempotencyKey(crypto.randomUUID());
  }, [preview]);
  useEffect(() => {
    if (!preview || preview.action !== 'transfer') return;
    let active = true;
    setInventoryLoading(true);
    void Promise.all([
      inventoryPage(preview.propertyId, 'floors', 0, {}, 50),
      inventoryPage(preview.propertyId, 'sharing', 0, floorId ? { floorId } : {}, 50),
    ]).then(([floorResult, sharingResult]) => {
      if (active) {
        setInventoryTotals(current => ({...current, floors: floorResult.totalCount, sharing: sharingResult.totalCount}));
        setFloors(floorResult.items);
        setSharingTypes(sharingResult.items);
      }
    }).catch(error => {
      if (active) { setFloors([]); setSharingTypes([]); setError(error.message); }
    }).finally(() => { if (active) setInventoryLoading(false); });
    return () => { active = false; };
  }, [preview, floorId]);
  useEffect(() => {
    if (!preview || preview.action !== 'transfer' || !floorId || !sharingId) { setRooms([]); return; }
    let active = true;
    void inventoryPage(preview.propertyId, 'rooms', 0, { floorId, sharingId }, 50).then(result => {
      if (active) { setRooms(result.items); setInventoryTotals(current => ({...current, rooms: result.totalCount})); }
    }).catch(error => { if (active) { setRooms([]); setError(error.message); } });
    return () => { active = false; };
  }, [preview, floorId, sharingId]);
  useEffect(() => {
    if (!preview || preview.action !== 'transfer' || !roomId) { setBeds([]); return; }
    let active = true;
    const room = rooms.find(item => item.id === roomId);
    void inventoryPage(preview.propertyId, 'beds', 0, { floorId, roomId, sharingId: room?.sharing_type_id || '' }, 50).then(result => {
      if (active) { setBeds(result.items); setInventoryTotals(current => ({...current, beds: result.totalCount})); }
    }).catch(error => { if (active) { setBeds([]); setError(error.message); } });
    return () => { active = false; };
  }, [preview, floorId, roomId, rooms]);

  useEffect(() => {
    if (!preview) return;
    const previous = document.activeElement as HTMLElement | null;
    const dialog = content.current?.closest('[role="dialog"]');
    const buttons = () => Array.from(dialog?.querySelectorAll<HTMLButtonElement>('button:not(:disabled)') || []);
    buttons()[0]?.focus();
    const handleKey = (event: KeyboardEvent) => {
      if (event.key === 'Escape') { event.preventDefault(); close.current(); }
      if (event.key !== 'Tab') return;
      const available = buttons();
      const first = available[0];
      const last = available[available.length - 1];
      if (event.shiftKey && document.activeElement === first) { event.preventDefault(); last?.focus(); }
      else if (!event.shiftKey && document.activeElement === last) { event.preventDefault(); first?.focus(); }
    };
    document.addEventListener('keydown', handleKey);
    return () => { document.removeEventListener('keydown', handleKey); previous?.focus(); };
  }, [preview]);
  useEffect(() => {
    if (!preview) return;
    const previousOverflow = document.body.style.overflow;
    document.body.style.overflow = 'hidden';
    return () => { document.body.style.overflow = previousOverflow; };
  }, [preview]);
  if (!preview) return null;
  const { action, name, property, terms } = preview;
  const editRent = action === 'rent';
  const closeSidebar = () => {
    if (busy || closing) return;
    setClosing(true);
    window.setTimeout(onClose, 260);
  };
  const currentBase = Number(terms?.baseRent || 0);
  const currentAgreed = Number(terms?.agreedRent || 0);
  const destinationBed = beds.find(row => row.id === bedId);
  const revisedBase = editRent ? currentBase : Number(terms?.stayType === 'DAILY'
    ? (destinationBed?.effective_daily_rent ?? destinationBed?.daily_rent ?? 0)
    : (destinationBed?.effective_monthly_rent ?? destinationBed?.monthly_rent ?? 0));
  const revisedRentNumber = Number(rent || 0);
  const revisedBaseEffective = editRent ? (revisedBase || currentBase) : revisedBase;
  const revisedDiscount = Math.max(0, revisedBaseEffective - revisedRentNumber);
  const revisedDiscountPercent = revisedBaseEffective > 0
    ? (revisedDiscount / revisedBaseEffective) * 100
    : 0;
  const rentDifference = revisedRentNumber - (editRent ? currentAgreed : currentAgreed);
  const selectedFloor = floors.find(row => row.id === floorId);
  const selectedRoom = rooms.find(row => row.id === roomId);
  const selectedBed = beds.find(row => row.id === bedId);
  const selectedSharing = sharingTypes.find(row => row.id === sharingId);
  const loadMoreInventory = async (kind: 'floors' | 'sharing' | 'rooms' | 'beds') => {
    if (loadingMore) return;
    setLoadingMore(true);
    const rows = {floors, sharing: sharingTypes, rooms, beds}[kind];
    const scope = inventoryScope.current;
    const filters: Record<string, string> = kind === 'floors' ? {} : kind === 'sharing' ? {floorId} : kind === 'rooms' ? {floorId, sharingId} : {floorId, sharingId, roomId};
    try {
      const next = await inventoryPage(preview.propertyId, kind, rows.length, filters, 50);
      if (scope !== inventoryScope.current) return;
      const merged = [...rows, ...next.items.filter(item => !rows.some(row => row.id === item.id))];
      ({floors: setFloors, sharing: setSharingTypes, rooms: setRooms, beds: setBeds}[kind])(merged);
      setInventoryTotals(current => ({...current, [kind]: next.totalCount}));
    } catch(e) {setError(e instanceof Error ? e.message : 'Inventory could not be loaded');}
    finally {setLoadingMore(false);}
  };
  const submit = async () => {
    if (!preview.stayId) { setError('Active stay not found. Refresh the record and retry.'); return; }
    setBusy(true);
    setError('');
    try {
      if (editRent) {
        await onboardingRpc('owner_edit_tenant_rent_v1', {
          p_stay_id: preview.stayId,
          p_agreed_rent: Number(rent),
          p_effective_date: effectiveDate,
          p_revision_reason: rentReason,
          p_idempotency_key: idempotencyKey,
        });
        await refreshOnboarding();
      } else {
        if (!bedId) throw new Error('Select a new available bed.');
        if (!confirmTransfer || !transferQuote) {
          setTransferQuote(await transferRpc<TransferQuote>('owner_preview_tenant_transfer_v1', {
            p_stay_id: preview.stayId, p_bed_id: bedId, p_agreed_rent: Number(rent), p_effective_date: indianDate(),
          }));
          setConfirmTransfer(true);
          return;
        }
        await requestTenantTransfer({
          stayId: preview.stayId, bedId, agreedRent: Number(rent),
          effectiveDate: indianDate(), reason, notes,
          idempotencyKey, expectedTerms: transferQuote,
        });
        setConfirmTransfer(false);
        await refreshTransfers();
      }
      onSuccess?.(editRent ? 'Tenant rent revised successfully.' : 'Transfer request sent successfully. Waiting for tenant confirmation.');
      setBusy(false);
      setClosing(true);
      window.setTimeout(onClose, 260);
    } catch (reasonValue) {
      setError(reasonValue instanceof Error ? reasonValue.message : 'The change could not be saved. Please retry.');
    } finally {
      setBusy(false);
    }
  };
  return createPortal(
    <div className={`owner-action-sidebar-backdrop ${editRent ? 'is-rent' : 'is-transfer'} ${closing ? 'is-closing' : ''}`} role="presentation" onMouseDown={event => { if (event.target === event.currentTarget) closeSidebar(); }}>
      <aside ref={content} className={`owner-action-sidebar ${editRent ? 'is-rent' : 'is-transfer'} ${closing ? 'is-closing' : ''}`} role="dialog" aria-modal="true" aria-label={editRent ? 'Edit Tenant Rent' : 'Transfer Tenant'}>
        <header className="owner-action-sidebar-header">
          <button type="button" className="owner-action-sidebar-back" aria-label="Back" onClick={closeSidebar}><ArrowLeft size={20} /></button>
          <h1>{editRent ? 'Edit Tenant Rent' : 'Transfer Tenant'}</h1>
          <button type="button" className="owner-action-sidebar-close" aria-label="Close" onClick={closeSidebar}><X size={20} /></button>
        </header>

        <div className="owner-action-sidebar-body">
          <section className="owner-action-card owner-action-card-green owner-action-tenant-details">
            <h2>Tenant Details</h2>
            <div className="owner-action-card-grid">
              <div><span>Tenant</span><strong>{name || 'Unfinished draft'}</strong></div>
              <div><span>PG</span><strong>{property || 'Property unavailable'}</strong></div>
              {terms && <div><span>Floor</span><strong>{terms.floorName || 'Not available'}</strong></div>}
              {terms && <div><span>Room / Bed</span><strong>{terms.roomNumber} / {terms.bedLabel}</strong></div>}
              {terms && <div><span>Sharing</span><strong>{terms.sharingName || 'Not available'}</strong></div>}
              {terms && <div><span>Joining date</span><strong>{terms.joiningDate || 'Not available'}</strong></div>}
              {terms && <div><span>Stay type</span><strong>{terms.stayType === 'DAILY' ? 'Daily' : 'Monthly'}</strong></div>}
            </div>
          </section>

          {editRent ? <>
            <section className="owner-action-card owner-action-card-blue">
              <h2><Wallet size={18} />Current Rent</h2>
              <dl className="owner-action-stat-grid">
                <div><dt>Base rent</dt><dd>{terms ? inr(terms.baseRent) : 'Not available'}</dd></div>
                <div><dt>Discount</dt><dd>{terms ? inr(terms.discount) : 'Not available'}</dd></div>
                <div><dt>Agreed rent</dt><dd>{terms ? inr(terms.agreedRent) : 'Not available'}</dd></div>
                <div><dt>Billing frequency</dt><dd>{terms?.stayType === 'DAILY' ? 'Daily' : 'Monthly'}</dd></div>
              </dl>
            </section>

            <section className="owner-action-card owner-action-card-purple">
              <h2><Wallet size={18} />Revised Rent</h2>
              <div className="owner-action-fields">
                <label>Revised agreed rent
                  <input type="number" min="0" max={currentBase || undefined} step="0.01" value={rent} onChange={event => setRent(event.target.value)} />
                </label>
                <div className="owner-action-rent-summary">
                  <div><span>Discount amount</span><strong>{inr(revisedDiscount.toFixed(2))}</strong></div>
                  <div><span>Discount percentage</span><strong>{revisedDiscountPercent.toFixed(2)}%</strong></div>
                  <div className="owner-action-final-rent"><span>Final agreed rent</span><strong>{inr(revisedRentNumber.toFixed(2))}</strong></div>
                </div>
                <label>Effective date
                  <input type="date" min={new Date().toLocaleDateString('en-CA', { timeZone: 'Asia/Kolkata' })} max={new Date().toLocaleDateString('en-CA', { timeZone: 'Asia/Kolkata' })} value={effectiveDate} onChange={event => setEffectiveDate(event.target.value)} />
                </label>
                <label>Reason for rent revision
                  <input type="text" maxLength={500} value={rentReason} onChange={event => setRentReason(event.target.value)} />
                </label>
              </div>
            </section>

            <section className="owner-action-card owner-action-comparison">
              <h2>Rent Comparison</h2>
              <div className="owner-action-comparison-grid">
                <div><span>Current rent</span><strong>{inr(terms?.agreedRent)}</strong></div>
                <div><span>Revised rent</span><strong>{inr(revisedRentNumber.toFixed(2))}</strong></div>
              </div>
              {rent && <p className={rentDifference > 0 ? 'owner-action-increase' : rentDifference < 0 ? 'owner-action-decrease' : 'owner-action-same'}>{rentDifference === 0 ? 'No rent change' : `${rentDifference > 0 ? 'Increase' : 'Decrease'} of ${inr(Math.abs(rentDifference).toFixed(2))}`}</p>}
            </section>
          </> : <>
            <section className="owner-action-card owner-action-card-blue owner-action-current-accommodation">
              <h2><BedDouble size={18} />Current Accommodation</h2>
              <dl className="owner-action-stat-grid">
                <div><dt>Floor</dt><dd>{terms?.floorName || 'Not available'}</dd></div>
                <div><dt>Room / Bed</dt><dd>{terms ? `${terms.roomNumber} / ${terms.bedLabel}` : 'Not available'}</dd></div>
                <div><dt>Sharing type</dt><dd>{terms?.sharingName || 'Not available'}</dd></div>
                <div><dt>Base rent</dt><dd>{terms ? inr(terms.baseRent) : 'Not available'}</dd></div>
                <div><dt>Discount</dt><dd>{terms ? inr(terms.discount) : 'Not available'}</dd></div>
                <div><dt>Agreed rent</dt><dd>{terms ? inr(terms.agreedRent) : 'Not available'}</dd></div>
              </dl>
            </section>

            <section className="owner-action-card owner-action-card-green">
              <h2><ArrowLeftRight size={18} />New Accommodation</h2>
              {inventoryLoading ? <div className="owner-action-loading">Loading available inventory…</div> : <div className="owner-action-fields owner-action-inventory-grid">
                <label>Floor<select value={floorId} onChange={event => { setFloorId(event.target.value); setSharingId(''); setRoomId(''); setBedId(''); }}><option value="">Select floor</option>{floors.map(row => <option key={row.id} value={row.id}>{row.name}</option>)}</select></label>
                <label>Sharing type<select value={sharingId} onChange={event => { setSharingId(event.target.value); setRoomId(''); setBedId(''); }}><option value="">Select sharing type</option>{sharingTypes.map(row => <option key={row.id} value={row.id}>{row.name}</option>)}</select></label>
                <label>Room<select value={roomId} disabled={!floorId || !sharingId} onChange={event => { setRoomId(event.target.value); setBedId(''); }}><option value="">Select room</option>{rooms.map(row => <option key={row.id} value={row.id}>{row.room_number}</option>)}</select></label>
                <label>Available bed<select value={bedId} disabled={!roomId} onChange={event => { setBedId(event.target.value); const bed = beds.find(row => row.id === event.target.value); if (bed) { const nextRent = terms?.stayType === 'DAILY' ? (bed.effective_daily_rent ?? bed.daily_rent) : (bed.effective_monthly_rent ?? bed.monthly_rent); setRent(String(nextRent ?? terms?.baseRent ?? '')); } }}><option value="">Select available bed</option>{beds.filter(row => row.id !== terms?.bedId).map(row => <option key={row.id} value={row.id}>{row.label || row.code}</option>)}</select></label>
              </div>}
            </section>

            <div className="on-actions">{(['floors','sharing','rooms','beds'] as const).map(kind => inventoryTotals[kind] > {floors, sharing: sharingTypes, rooms, beds}[kind].length && <button key={kind} type="button" disabled={loadingMore || (kind !== 'floors' && !floorId) || (kind === 'rooms' && !sharingId) || (kind === 'beds' && !roomId)} onClick={() => void loadMoreInventory(kind)}>Load more {kind}</button>)}</div>
            <section className="owner-action-card owner-action-card-purple">
              <h2><Wallet size={18} />New Rent Details</h2>
              <div className="owner-action-fields">
                <div className="owner-action-rent-summary">
                  <div><span>Destination base rent</span><strong>{inr(String(revisedBaseEffective))}</strong></div>
                  <div><span>Discount amount</span><strong>{inr(revisedDiscount.toFixed(2))}</strong></div>
                  <div><span>Discount percentage</span><strong>{revisedDiscountPercent.toFixed(2)}%</strong></div>
                  <div className="owner-action-final-rent"><span>Final rent</span><strong>{inr(revisedRentNumber.toFixed(2))}</strong></div>
                </div>
                <label>Editable agreed rent
                  <input type="number" min="0" max={revisedBaseEffective} step="0.01" value={rent} onChange={event => setRent(event.target.value)} />
                </label>
              </div>
            </section>

            <section className="owner-action-card owner-action-comparison owner-action-transfer-summary">
              <h2>Transfer Summary</h2><p>{rentDifference === 0 ? 'No rent change' : `${rentDifference > 0 ? 'Rent increased' : 'Rent decreased'} by ${inr(Math.abs(rentDifference).toFixed(2))}`}</p>
              <div className="owner-action-transfer-compare">
                <div>
                  <span>Current · {property}</span>
                  <strong>Floor {terms?.floorName || 'Not available'} · Room {terms?.roomNumber || '—'} · Bed {terms?.bedLabel || '—'}</strong>
                  <small>{terms?.sharingName || 'Not available'} · {inr(terms?.agreedRent)}</small>
                </div>
                <ArrowLeftRight size={18} />
                <div>
                  <span>New · {property}</span>
                  <strong>
                    Floor <span className={selectedFloor && selectedFloor.id !== terms?.floorId ? 'is-changed' : undefined}>{selectedFloor?.name || '—'}</span>
                    {' · '}Room <span className={selectedRoom && selectedRoom.id !== terms?.roomId ? 'is-changed' : undefined}>{selectedRoom?.room_number || '—'}</span>
                    {' · '}Bed <span className={selectedBed && selectedBed.id !== terms?.bedId ? 'is-changed' : undefined}>{selectedBed?.label || selectedBed?.code || '—'}</span>
                  </strong>
                  <small>
                    <span className={selectedSharing && selectedSharing.id !== terms?.sharingId ? 'is-changed' : undefined}>{selectedSharing?.name || terms?.sharingName || 'Not available'}</span>
                    {' · '}<span className={terms && rentDifference !== 0 ? 'is-changed' : undefined}>{inr(revisedRentNumber.toFixed(2))}</span>
                  </small>
                </div>
              </div>
            </section>

            <section className="owner-action-card owner-action-card-neutral">
              <h2>Additional Details</h2>
              <div className="owner-action-fields">
                <label>Transfer reason
                  <select value={reason} onChange={event => setReason(event.target.value)}>{['Tenant Request','Room Upgrade','Room Downgrade','Maintenance','Sharing Change','Other'].map(value => <option key={value}>{value}</option>)}</select>
                </label>
                <label>Optional notes
                  <textarea maxLength={2000} value={notes} onChange={event => setNotes(event.target.value)} />
                </label>
              </div>
            </section>
          </>}

          {!editRent && preview.stayId && <TransferRequests owner stayId={preview.stayId} />}
          {error && <p className="on-error owner-action-inline-error" role="alert">{error}</p>}
          <p className="on-notice" role="status">
            {editRent
            ? 'An eligible current-cycle invoice is recalculated from the revised rent. Recorded payments and allocations are preserved. If allocated payments exceed the corrected invoice, the rent revision is blocked for safe credit or refund handling.'
            : 'The tenant must accept this request in My Requests before the accommodation transfer can take effect. Current accommodation and rent remain unchanged while awaiting acceptance. If rent changes, an eligible current-cycle invoice is recalculated after acceptance; historical invoices and recorded payments are preserved.'}
          </p>
        </div>

        {!editRent && confirmTransfer && transferQuote && <div className="transfer-confirm" role="alertdialog" aria-modal="true" aria-labelledby="transfer-confirm-title">
          <section className="transfer-confirm-dialog">
            <header className="transfer-confirm-header">
              <div><h2 id="transfer-confirm-title">Transfer Request</h2><p>{name}<span aria-hidden="true"> · </span>{property}</p></div>
              <button type="button" className="transfer-confirm-close" aria-label="Close transfer request" disabled={busy} onClick={() => setConfirmTransfer(false)}><X size={20}/></button>
            </header>
            <div className="transfer-confirm-body">
              <div className="transfer-comparison transfer-confirm-comparison">
                <TransferTerms title="Current Accommodation" terms={transferQuote.sourceTerms}/>
                <TransferTerms title="Proposed Accommodation" terms={transferQuote.proposedTerms} compareTo={transferQuote.sourceTerms}/>
              </div>
              <section className="transfer-confirm-details" aria-label="Additional details">
                <h3>Additional details</h3>
                <dl><dt>Transfer reason</dt><dd>{reason}</dd><dt>Notes</dt><dd>{notes || 'None'}</dd></dl>
              </section>
              <section className="transfer-confirm-info" aria-label="Transfer information">
                <p><strong>Immediate execution:</strong> The transfer takes effect when the tenant accepts.</p>
                {Number(transferQuote.proposedTerms.agreedRent) === Number(transferQuote.sourceTerms.agreedRent)
                  ? <p className="transfer-confirm-no-rent"><span aria-hidden="true"/>No rent change</p>
                  : <p>Revised rent applies from {transferQuote.rentApplicableDate} (India time). {transferQuote.sourceTerms.stayType === 'MONTHLY'
                    ? 'An eligible current-cycle invoice may be recalculated for its full invoice period using the existing monthly proration rules, including days before the transfer.'
                    : 'Existing issued daily invoices cannot be repriced.'}</p>}
                <p className="transfer-confirm-consent">Tenant acceptance is required. No changes take effect before the tenant accepts.</p>
              </section>
              {error && <p role="alert" className="transfer-error">{error}</p>}
            </div>
            <footer className="transfer-confirm-footer">
              <button type="button" disabled={busy} onClick={() => setConfirmTransfer(false)}>Back</button>
              <button type="button" className="transfer-confirm-submit" disabled={busy} onClick={() => void submit()}>{busy && <LoaderCircle size={16} className="animate-spin"/>}{busy ? 'Sending...' : 'Send Transfer Request'}</button>
            </footer>
          </section>
        </div>}
        <footer className="owner-action-sidebar-footer">
          <button type="button" className="owner-action-cancel" disabled={busy} onClick={closeSidebar}>Cancel</button>
          <button type="button" className="owner-action-primary" disabled={busy || !rent || (!editRent && !bedId)} onClick={() => void submit()}>{busy && <LoaderCircle size={16} className="animate-spin" />}{busy ? 'Saving…' : editRent ? 'Save Changes' : 'Send Transfer Request'}</button>
        </footer>
      </aside>
    </div>,
    document.body
  );
}
