import React, { useMemo, useState } from 'react';
import QRCode from 'qrcode';
import { useNavigate, useParams } from 'react-router-dom';
import { CheckCircle2, ShieldAlert } from 'lucide-react';
import { usePGFinder } from '../../context/PGFinderContext';
import { StatusText } from '../../components/ui/Primitives';
import { publicAppUrl } from '../../lib/appUrl';

export const VisitorRequestPage: React.FC = () => {
  const { requestId } = useParams();
  const navigate = useNavigate();
  const { currentUser, properties, visitorRequests, reviewVisitorRequest } = usePGFinder();
  const [qrData, setQrData] = useState('');
  const [error, setError] = useState('');
  const [rejectOpen, setRejectOpen] = useState(false);
  const [reason, setReason] = useState('');
  const [explanation, setExplanation] = useState('');

  const request = visitorRequests.find((item) => item.id === requestId);
  const property = request ? properties.find((item) => item.id === request.propertyId) : undefined;
  const authorizedOwner = Boolean(property && (property.ownerId === currentUser?.id || currentUser?.role === 'SUPER_ADMIN'));

  useMemo(() => {
    if (request && request.status === 'Approved') {
      const link = publicAppUrl(`/visitor-request/${request.id}`);
      void QRCode.toDataURL(`${request.qrToken}|${link}`, { width: 280, margin: 2 }).then(setQrData);
    }
  }, [request?.id, request?.status, request?.qrToken]);

  if (!request) {
    return <div className="mx-auto max-w-lg p-5"><div className="rounded-2xl border p-8 text-center dark:border-[#374151]"><ShieldAlert className="mx-auto h-8 w-8 text-[#DC2626]" /><h1 className="mt-3 text-lg font-bold">Invalid visitor request</h1><p className="mt-2 text-sm text-[#64748B]">This QR request link or token could not be found.</p></div></div>;
  }

  if (!authorizedOwner) {
    return <div className="mx-auto max-w-lg p-5"><div className="rounded-2xl border p-8 text-center dark:border-[#374151]"><ShieldAlert className="mx-auto h-8 w-8 text-[#D97706]" /><h1 className="mt-3 text-lg font-bold">Owner approval required</h1><p className="mt-2 text-sm text-[#64748B]">Sign in with the authorized PG owner account to review this request.</p><button type="button" onClick={() => navigate('/auth')} className="mt-4 h-10 rounded-xl bg-[#047857] px-4 text-xs font-semibold text-white">Go to Login</button></div></div>;
  }

  return (
    <div className="mx-auto max-w-lg space-y-4 p-4 sm:p-6">
      <div className="rounded-2xl border border-[#E2E8F0] p-4 dark:border-[#374151] dark:bg-[#111827]">
        <div className="flex items-start justify-between gap-3"><div><h1 className="text-xl font-bold">Visitor Request</h1><p className="mt-1 text-xs text-[#64748B]">{property?.name}</p></div><StatusText status={request.status} /></div>
        <div className="mt-4 grid grid-cols-2 gap-3 text-xs"><div><span className="text-[#64748B]">Visitor</span><div className="mt-0.5 font-semibold">{request.visitorName}</div></div><div><span className="text-[#64748B]">Tenant</span><div className="mt-0.5 font-semibold">{request.tenantName}</div></div><div><span className="text-[#64748B]">Relation</span><div className="mt-0.5 font-semibold">{request.relation}</div></div><div><span className="text-[#64748B]">Visitors</span><div className="mt-0.5 font-semibold">{request.visitorCount}</div></div><div className="col-span-2"><span className="text-[#64748B]">Visit period</span><div className="mt-0.5 font-semibold">{request.fromDate} {request.fromTime}–{request.toDate} {request.toTime}</div></div><div className="col-span-2"><span className="text-[#64748B]">Purpose</span><div className="mt-0.5 font-semibold">{request.purpose}</div></div></div>
        {request.status === 'Approved' && qrData && <div className="mt-4 text-center"><img src={qrData} alt="Approved visitor QR" className="mx-auto h-64 w-64 rounded-xl border p-2 dark:border-[#374151]" /><div className="mt-2 inline-flex items-center gap-1 text-xs font-semibold text-[#059669]"><CheckCircle2 className="h-4 w-4" />Approved visitor pass</div></div>}
        {request.status === 'Rejected' && <div className="mt-4 rounded-xl bg-[#DC2626]/10 p-3 text-xs font-semibold text-[#DC2626]">Rejected: {request.rejectionReason}{request.rejectionExplanation ? ` — ${request.rejectionExplanation}` : ''}</div>}
      </div>

      {request.status === 'Pending' && <div className="grid grid-cols-2 gap-2">
        <button type="button" onClick={() => { const result = reviewVisitorRequest(request.id, 'Approved'); setError(result.message); }} className="h-11 rounded-xl bg-[#047857] text-xs font-semibold text-white">Approve Request</button>
        <button type="button" onClick={() => setRejectOpen(true)} className="h-11 rounded-xl border text-xs font-semibold text-[#DC2626] dark:border-[#374151]">Reject Request</button>
      </div>}
      {error && <div className="text-center text-xs font-semibold text-[#047857]">{error}</div>}

      {rejectOpen && <div className="rounded-2xl border p-4 text-xs dark:border-[#374151]">
        <h2 className="mb-3 font-semibold">Reject visitor request</h2>
        <label>Reason<select value={reason} onChange={(event) => setReason(event.target.value)} className="mt-1 h-10 w-full rounded-lg border px-3 dark:border-[#374151] dark:bg-[#111827]"><option value="">Select reason</option><option>Visitor policy conflict</option><option>Outside visiting hours</option><option>Overnight stay not allowed</option><option>Information incomplete</option><option>Other</option></select></label>
        {reason === 'Other' && <label className="mt-3 block">Explanation<textarea value={explanation} onChange={(event) => setExplanation(event.target.value)} className="mt-1 min-h-20 w-full rounded-lg border p-3 dark:border-[#374151] dark:bg-[#111827]" /></label>}
        <button type="button" onClick={() => { const result = reviewVisitorRequest(request.id, 'Rejected', reason, explanation); setError(result.message); if (result.ok) setRejectOpen(false); }} className="mt-3 h-10 w-full rounded-xl bg-[#DC2626] font-semibold text-white">Confirm Rejection</button>
      </div>}
    </div>
  );
};
