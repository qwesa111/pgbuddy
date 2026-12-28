import React, { useEffect, useState } from 'react';
import { InventoryOption, Page, Terms, TermsInput, inr, onboardingError, onboardingRpc } from './onboardingApi';

function InventorySelect({ id, kind, filters, value, onChange, disabled, title, ownerQr, terms }: {
  id: string; kind: string; filters: Record<string,string>; value: string;
  onChange: (id: string) => void; disabled?: boolean; title: string;
  ownerQr?: boolean; terms?: TermsInput;
}) {
  const [page, setPage] = useState(0); const [result, setResult] = useState<Page<InventoryOption>>({ items: [], total: 0 }); const [loading, setLoading] = useState(false); const [error, setError] = useState(''); const [retry, setRetry] = useState(0);
  const key = JSON.stringify(filters);
  const termsKey = ownerQr && terms
    ? JSON.stringify({ joiningDate: terms.joiningDate, stayType: terms.stayType, days: terms.days })
    : '';
  useEffect(() => setPage(0), [key, termsKey, id]);
  useEffect(() => {
    let active = true; if (disabled) { setResult({ items: [], total: 0 }); return; } setLoading(true); setError('');
    const request = ownerQr
      ? termsKey
        ? onboardingRpc<Page<InventoryOption>>('owner_joining_inventory_v1', {
          p_id: id, p_kind: kind, p_terms: JSON.parse(termsKey), p_filters: JSON.parse(key), p_offset: page * 30, p_limit: 30,
        })
        : Promise.reject(new Error('Joining dates and stay terms are required to check bed availability.'))
      : onboardingRpc<Page<InventoryOption>>('tenant_onboarding_inventory_v1', {
        p_id: id, p_kind: kind, p_filters: JSON.parse(key), p_offset: page * 30, p_limit: 30,
      });
    void request.then((data) => { if (active) setResult(data); }).catch((reason) => { if (active) setError(onboardingError(reason)); }).finally(() => { if (active) setLoading(false); });
    return () => { active = false; };
  }, [id, kind, key, page, disabled, retry, ownerQr, termsKey]);
  return <label>{title}<select value={value} disabled={disabled || loading || !!error} onChange={(event) => onChange(event.target.value)}><option value="">{loading ? 'Checking eligible inventory...' : `Select ${title.toLowerCase()}`}</option>{value && !result.items.some((row) => row.id === value) && <option value={value} disabled={ownerQr}>Previously selected (availability will be checked)</option>}{result.items.map((row) => <option key={row.id} value={row.id} disabled={ownerQr && row.eligible === false}>{row.label}{row.capacity ? ` · ${row.capacity} sharing` : ''}{row.available != null ? ` · ${row.available} beds · ${row.ac ? 'AC' : 'Non-AC'}` : ''}{kind === 'beds' ? ` · Monthly ${inr(row.monthly)} / Daily ${inr(row.daily)}` : ''}{ownerQr && row.availabilityLabel ? ` · ${row.availabilityLabel}` : ''}</option>)}</select>{error && <span role="alert">{error} <button type="button" onClick={() => setRetry((n) => n + 1)}>Retry</button></span>}{!loading && !disabled && !error && !result.total && <small>{ownerQr ? 'No matching inventory found.' : `No available ${title.toLowerCase()} found.`}</small>}{result.total>30 && <span className="on-pager"><button type="button" disabled={!page} onClick={() => setPage(page-1)}>Previous</button><span>Page {page+1}</span><button type="button" disabled={(page+1)*30>=result.total} onClick={() => setPage(page+1)}>Next</button></span>}</label>;
}
export function RoomRentFields({ id, owner, initial, input, setInput, onQuote, ownerQr = false }: {
  id: string; owner: boolean; initial?: Terms | null; input: TermsInput;
  setInput: (value: TermsInput) => void; onQuote: (value: Terms | null) => void;
  ownerQr?: boolean;
}) {
  const [sharing, setSharing] = useState(initial?.sharingId || ''); const [floor, setFloor] = useState(initial?.floorId || ''); const [room, setRoom] = useState(initial?.roomId || ''); const [bed, setBed] = useState(initial?.bedId || '');
  const [discount, setDiscount] = useState(Boolean(initial && initial.baseRent !== initial.agreedRent && owner)); const [quote, setQuote] = useState<Terms | null>(null); const [error, setError] = useState(''); const [loading, setLoading] = useState(false); const [retry,setRetry]=useState(0);
  const key = JSON.stringify({ ...input, agreedRent: owner && discount ? input.agreedRent : undefined });
  const requestedPeriod = `${input.joiningDate}:${input.stayType}:${input.stayType === 'DAILY' ? input.days ?? 1 : ''}`;
  useEffect(() => {
    if (ownerQr) { setBed(''); setQuote(null); onQuote(null); }
  }, [ownerQr, requestedPeriod, onQuote]);
  useEffect(() => {
    let active = true; setQuote(null); onQuote(null); setError(''); if (!bed) return;
    setLoading(true); const timer = window.setTimeout(() => {
      void onboardingRpc<Terms>('tenant_onboarding_quote_v1', { p_id: id, p_bed: bed, p_terms: JSON.parse(key) }).then((value) => { if (active) { setQuote(value); onQuote(value); } }).catch((reason) => { if (active) setError(onboardingError(reason)); }).finally(() => { if (active) setLoading(false); });
    }, 250);
    return () => { active = false; window.clearTimeout(timer); };
  }, [id, bed, key, retry, onQuote]);
  const reset = () => { setFloor(''); setRoom(''); setBed(''); };
  return <div className="on-fields"><label>Joining Date<input required type="date" value={input.joiningDate} onChange={(e) => setInput({ ...input, joiningDate: e.target.value })} /></label><label>Stay Type<select value={input.stayType} onChange={(e) => setInput({ ...input, stayType: e.target.value as TermsInput['stayType'], agreedRent: undefined })}><option value="MONTHLY">Monthly</option><option value="DAILY">Daily</option></select></label>{input.stayType==='DAILY' && <><label>Number of Days<input type="number" min="1" max="3650" step="1" required value={input.days ?? 1} onChange={(e) => setInput({ ...input, days: Number(e.target.value) })} /></label><small>Checkout is the joining date plus the number of nights. It is a planned date; it does not release the bed automatically.</small></>}
    <InventorySelect id={id} kind="sharing" filters={{}} title="Sharing Type" value={sharing} ownerQr={ownerQr} terms={input} onChange={(value) => { setSharing(value); reset(); }} />
    <InventorySelect id={id} kind="floors" filters={{ sharingId: sharing }} title="Floor" value={floor} ownerQr={ownerQr} terms={input} disabled={!sharing} onChange={(value) => { setFloor(value); setRoom(''); setBed(''); }} />
    <InventorySelect id={id} kind="rooms" filters={{ sharingId: sharing, floorId: floor }} title="Room" value={room} ownerQr={ownerQr} terms={input} disabled={!floor} onChange={(value) => { setRoom(value); setBed(''); }} />
    <InventorySelect id={id} kind="beds" filters={{ sharingId: sharing, floorId: floor, roomId: room }} title="Bed" value={bed} ownerQr={ownerQr} terms={input} disabled={!room} onChange={setBed} />
    {owner && <><label className="on-check"><input type="checkbox" checked={discount} onChange={(e) => { setDiscount(e.target.checked); setInput({ ...input, agreedRent: undefined }); }} /> Apply Rent Discount</label>{discount && <label>After Discount Price (₹)<input type="number" min="0" step="0.01" max={quote?.baseRent} value={input.agreedRent ?? ''} onChange={(e) => setInput({ ...input, agreedRent: e.target.value })} /></label>}</>}
    {loading && <p role="status">Checking current price and availability...</p>}{error && <p role="alert">{error} <button type="button" onClick={()=>setRetry(n=>n+1)}>Refresh availability</button></p>}
    {quote && <TermsSummary terms={quote} />}{!owner && <p className="on-notice">Your selection is a preference. No bed is reserved or occupied until the owner approves your request.</p>}
  </div>;
}
export function TermsSummary({ terms, detailed = false }: { terms: Terms; detailed?: boolean }) {
 return <dl className="on-summary">{detailed && <><div><dt>Floor</dt><dd>{terms.floorName}</dd></div><div><dt>Room</dt><dd>{terms.roomNumber}</dd></div><div><dt>Bed</dt><dd>{terms.bedLabel}</dd></div></>}{!detailed && <div><dt>Room & Bed</dt><dd>{terms.floorName} · {terms.roomNumber} · {terms.bedLabel}</dd></div>}<div><dt>Sharing</dt><dd>{terms.sharingName}</dd></div><div><dt>Joining date</dt><dd>{terms.joiningDate}</dd></div><div><dt>Stay</dt><dd>{terms.stayType}{terms.days ? ` · ${terms.days} days` : ''}</dd></div><div><dt>Original rent ({terms.pricingSource.toLowerCase()})</dt><dd>{inr(terms.baseRent)}</dd></div><div><dt>Discount</dt><dd>{inr(terms.discount)} ({terms.discountPercent}%)</dd></div><div className="on-final-rent"><dt>Final {terms.stayType==='DAILY'?'daily':'monthly'} rent</dt><dd>{inr(terms.agreedRent)}</dd></div>{terms.stayType==='DAILY' && <><div><dt>Total agreed stay rent</dt><dd>{inr(terms.totalRent)}</dd></div><div><dt>Planned checkout</dt><dd>{terms.plannedCheckout}</dd></div></>}<div><dt>Security deposit (not a payment)</dt><dd>{inr(terms.deposit)}</dd></div></dl>;
}
