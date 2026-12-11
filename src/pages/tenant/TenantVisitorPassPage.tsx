import { TenantStatusLabel as StatusText } from '../../components/tenant/TenantStates';
import React, { useMemo, useState } from 'react';
import QRCode from 'qrcode';
import { useNavigate } from 'react-router-dom';
import { QrCode, ArrowLeft, Contact, Copy, Download, Send, Share2 } from 'lucide-react';
import { usePGFinder } from '../../context/PGFinderContext';
import { ModalSheet } from '../../components/ui/Primitives';
import { VisitorRelation, VisitorRequest } from '../../types/pgfinder';

export const TenantVisitorPassPage: React.FC = () => {
  const navigate = useNavigate();
  const {
    currentUser, properties, floors, rooms, beds, stays, visitorRequests,
    visitorPolicies, submitVisitorRequest, cancelVisitorRequest,
  } = usePGFinder();
  const [filter, setFilter] = useState('All');
  const [formOpen, setFormOpen] = useState(false);
  const [qrOpen, setQrOpen] = useState<VisitorRequest | null>(null);
  const [qrData, setQrData] = useState('');
  const [error, setError] = useState('');
  const [form, setForm] = useState({
    visitorName: '', visitorMobile: '', relation: 'Family' as VisitorRelation,
    visitorCount: '1', purpose: '', fromDate: new Date().toISOString().slice(0, 10),
    fromTime: '10:00', toDate: new Date().toISOString().slice(0, 10),
    toTime: '18:00', overnightStay: false,
  });

  const stay = stays.find((item) => item.tenantId === currentUser?.id && item.status === 'Active');
  const property = stay ? properties.find((item) => item.id === stay.propertyId) : undefined;
  const floor = stay ? floors.find((item) => item.id === stay.floorId) : undefined;
  const room = stay ? rooms.find((item) => item.id === stay.roomId) : undefined;
  const bed = stay ? beds.find((item) => item.id === stay.bedId) : undefined;
  const policy = stay ? visitorPolicies.find((item) => item.propertyId === stay.propertyId) : undefined;
  const requests = useMemo(
    () => visitorRequests.filter((item) => item.tenantId === currentUser?.id),
    [visitorRequests, currentUser?.id]
  );

  const filtered = requests.filter((request) => {
    if (filter === 'All') return true;
    if (filter === 'Pending') return request.status === 'Pending';
    if (filter === 'Approved') return ['Approved', 'Active'].includes(request.status);
    if (filter === 'Rejected') return request.status === 'Rejected';
    if (filter === 'Completed') return request.status === 'Completed';
    if (filter === 'Expired') return request.status === 'Expired';
    return true;
  });
  const counts = {
    Pending: requests.filter((item) => item.status === 'Pending').length,
    Approved: requests.filter((item) => item.status === 'Approved').length,
    Rejected: requests.filter((item) => item.status === 'Rejected').length,
    Active: requests.filter((item) => item.status === 'Active').length,
  };

  const openQr = async (request: VisitorRequest) => {
    const link = `${window.location.origin}${window.location.pathname}#/visitor-request/${request.id}`;
    setQrOpen(request);
    setQrData(await QRCode.toDataURL(`${request.qrToken}|${link}`, { width: 320, margin: 2 }));
  };
  const shareLink = (request: VisitorRequest) => {
    const link = `${window.location.origin}${window.location.pathname}#/visitor-request/${request.id}`;
    const text = `Visitor pass request ${request.id} for ${request.visitorName}`;
    if (navigator.share) void navigator.share({ title: 'PG Finder Visitor Request', text, url: link });
    else void navigator.clipboard?.writeText(link);
  };

  if (!stay) {
    return (
      <div className="space-y-4">
        <button type="button" onClick={() => navigate(-1)} className="inline-flex h-9 items-center gap-2 text-xs font-semibold"><ArrowLeft className="h-4 w-4" />Back</button>
        <div className="rounded-2xl border border-[#E2E8F0] p-8 text-center dark:border-[#374151]">
          <Contact className="mx-auto h-8 w-8 text-[#047857]" />
          <h1 className="mt-3 text-lg font-bold">Visitor Pass</h1>
          <p className="mt-2 text-sm text-[#64748B]">Visitor passes become available after joining a PG.</p>
          <button type="button" onClick={() => navigate('/tenant/explore')} className="mt-4 rounded-xl bg-[#047857] px-4 py-2 text-xs font-semibold text-white">Find a PG</button>
        </div>
      </div>
    );
  }

  return (
    <div className="space-y-4">
      <section className="tenant-panel text-center"><QrCode size={76} color="#7C3AED" className="mx-auto mb-3"/><h2 className="text-xl font-semibold">Having a visitor?</h2><p className="tenant-muted my-3">Request permission for your guest to enter the PG.</p><button type="button" className="tenant-primary w-full" onClick={()=>{setError('');setFormOpen(true);}}>+ New Guest Pass</button></section>
      <h2 className="text-lg font-semibold">Upcoming / Recent</h2>
      {policy && (
        <div className="rounded-xl border border-[#E2E8F0] p-3 text-xs dark:border-[#374151]">
          Visiting hours {policy.allowedFromTime}–{policy.allowedToTime} · Maximum {policy.maxVisitorsPerRequest} visitors · {policy.overnightAllowed ? 'Overnight stays allowed' : 'No overnight stays'} · Guest meals {policy.guestMealAllowed ? 'allowed' : 'not allowed'}
        </div>
      )}

      <div className="grid grid-cols-2 gap-2 sm:grid-cols-4">
        {Object.entries(counts).map(([label, value]) => (
          <div key={label} className="rounded-xl border border-[#E2E8F0] p-3 dark:border-[#374151]">
            <div className="text-xs text-[#64748B]">{label}</div><div className="mt-1 text-xl font-bold">{value}</div>
          </div>
        ))}
      </div>

      <div className="flex gap-1.5 overflow-x-auto pb-1">
        {['All', 'Pending', 'Approved', 'Rejected', 'Completed', 'Expired'].map((item) => (
          <button key={item} type="button" onClick={() => setFilter(item)} className={`shrink-0 rounded-lg border px-3 py-1.5 text-xs font-semibold ${filter === item ? 'border-[#047857] bg-[#047857] text-white' : 'border-[#E2E8F0] dark:border-[#374151]'}`}>{item}</button>
        ))}
      </div>

      <div className="space-y-2">
        {filtered.length === 0 ? (
          <div className="rounded-2xl border border-dashed border-[#E2E8F0] p-8 text-center text-xs text-[#64748B] dark:border-[#374151]">No visitor requests in this view.</div>
        ) : filtered.map((request) => (
          <div key={request.id} className="rounded-xl border border-[#E2E8F0] p-3 text-xs dark:border-[#374151]">
            <div className="flex items-start justify-between gap-2">
              <div><div className="text-sm font-semibold">{request.visitorName}</div><div className="mt-1 text-[#64748B]">{request.relation} · {request.visitorCount} visitor(s) · {request.fromDate} {request.fromTime}</div></div>
              <StatusText status={request.status} />
            </div>
            {request.rejectionReason && <div className="mt-2 text-[#DC2626]">Reason: {request.rejectionReason}</div>}
            <div className="mt-3 flex flex-wrap gap-2">
              {request.status === 'Approved' || request.status === 'Active' ? <button type="button" onClick={() => void openQr(request)} className="rounded-lg border px-3 py-1.5 font-semibold">View QR</button> : null}
              {request.status === 'Pending' ? <button type="button" onClick={() => cancelVisitorRequest(request.id)} className="rounded-lg border px-3 py-1.5 font-semibold">Cancel</button> : null}
              <button type="button" onClick={() => shareLink(request)} className="inline-flex items-center gap-1 rounded-lg border px-3 py-1.5 font-semibold"><Share2 className="h-3.5 w-3.5" />Share</button>
            </div>
          </div>
        ))}
      </div>

      <ModalSheet open={formOpen} onClose={() => setFormOpen(false)} title="Request Visitor Pass" subtitle={property?.name}>
        <form onSubmit={(event) => {
          event.preventDefault();
          const result = submitVisitorRequest({ ...form, visitorCount: Number(form.visitorCount) });
          setError(result.message);
          if (result.ok) setFormOpen(false);
        }} className="space-y-3 text-xs">
          <div className="grid grid-cols-1 gap-3 sm:grid-cols-2">
            <label>Visitor name<input required value={form.visitorName} onChange={(event) => setForm((current) => ({ ...current, visitorName: event.target.value }))} className="mt-1 h-10 w-full rounded-lg border px-3 dark:border-[#374151] dark:bg-[#111827]" /></label>
            <label>Visitor mobile<input required value={form.visitorMobile} onChange={(event) => setForm((current) => ({ ...current, visitorMobile: event.target.value }))} className="mt-1 h-10 w-full rounded-lg border px-3 dark:border-[#374151] dark:bg-[#111827]" /></label>
            <label>Relation<select value={form.relation} onChange={(event) => setForm((current) => ({ ...current, relation: event.target.value as VisitorRelation }))} className="mt-1 h-10 w-full rounded-lg border px-3 dark:border-[#374151] dark:bg-[#111827]">{['Family', 'Friend', 'Colleague', 'Caregiver', 'Other'].map((item) => <option key={item}>{item}</option>)}</select></label>
            <label>Visitor count<input type="number" min="1" value={form.visitorCount} onChange={(event) => setForm((current) => ({ ...current, visitorCount: event.target.value }))} className="mt-1 h-10 w-full rounded-lg border px-3 dark:border-[#374151] dark:bg-[#111827]" /></label>
            <label>From date<input type="date" value={form.fromDate} onChange={(event) => setForm((current) => ({ ...current, fromDate: event.target.value }))} className="mt-1 h-10 w-full rounded-lg border px-3 dark:border-[#374151] dark:bg-[#111827]" /></label>
            <label>From time<input type="time" value={form.fromTime} onChange={(event) => setForm((current) => ({ ...current, fromTime: event.target.value }))} className="mt-1 h-10 w-full rounded-lg border px-3 dark:border-[#374151] dark:bg-[#111827]" /></label>
            <label>To date<input type="date" value={form.toDate} onChange={(event) => setForm((current) => ({ ...current, toDate: event.target.value }))} className="mt-1 h-10 w-full rounded-lg border px-3 dark:border-[#374151] dark:bg-[#111827]" /></label>
            <label>To time<input type="time" value={form.toTime} onChange={(event) => setForm((current) => ({ ...current, toTime: event.target.value }))} className="mt-1 h-10 w-full rounded-lg border px-3 dark:border-[#374151] dark:bg-[#111827]" /></label>
            <label className="sm:col-span-2">Purpose<textarea required value={form.purpose} onChange={(event) => setForm((current) => ({ ...current, purpose: event.target.value }))} className="mt-1 min-h-20 w-full rounded-lg border p-3 dark:border-[#374151] dark:bg-[#111827]" /></label>
          </div>
          <label className="flex items-center gap-2"><input type="checkbox" checked={form.overnightStay} onChange={(event) => setForm((current) => ({ ...current, overnightStay: event.target.checked }))} /> Request overnight stay</label>
          {error && <div className="font-semibold text-[#DC2626]">{error}</div>}
          <button type="submit" className="h-10 w-full rounded-xl bg-[#047857] font-semibold text-white">Submit Visitor Request</button>
        </form>
      </ModalSheet>

      <ModalSheet open={qrOpen !== null} onClose={() => setQrOpen(null)} title="Visitor QR Pass" subtitle={qrOpen?.visitorName}>
        {qrOpen && <div className="space-y-3 text-center">
          {qrData && <img src={qrData} alt="Visitor QR pass" className="mx-auto h-64 w-64 rounded-xl border p-2 dark:border-[#374151]" />}
          <div className="text-xs"><b>{qrOpen.id}</b><div>{qrOpen.fromDate} {qrOpen.fromTime}–{qrOpen.toTime}</div></div>
          <button type="button" onClick={() => shareLink(qrOpen)} className="inline-flex h-10 w-full items-center justify-center gap-2 rounded-xl border text-xs font-semibold"><Send className="h-4 w-4" />Share secure link</button>
        </div>}
      </ModalSheet>
    </div>
  );
};
