import React, { useEffect, useMemo, useState } from 'react';
import QRCode from 'qrcode';
import { useNavigate, useSearchParams } from 'react-router-dom';
import {
  ChevronLeft,
  Download,
  Link,
  Plus,
  Printer,
  Search,
  Share2,
  UserRoundPlus,
  Users,
} from 'lucide-react';
import { usePGFinder } from '../../context/PGFinderContext';
import { ActionBtn, ModalSheet, StatusText } from '../../components/ui/Primitives';
import { formatINR } from '../../utils/formatters';
import { SharingOption } from '../../types/pgfinder';

export const TenantOnboardingPage: React.FC = () => {
  const navigate = useNavigate();
  const [searchParams] = useSearchParams();
  const {
    currentUser,
    properties,
    floors,
    rooms,
    beds,
    stays,
    joiningRequests,
    assignBedAndActivateStay,
    rejectJoiningRequest,
    createManualTenantOnboarding,
    resetDemoOnboardingData,
  } = usePGFinder();

  const [tab, setTab] = useState<'qr' | 'requests'>(
    searchParams.get('tab') === 'requests' ? 'requests' : 'qr'
  );
  const [expandedQr, setExpandedQr] = useState<string | null>(null);
  const [qrData, setQrData] = useState<Record<string, string>>({});
  const [requestSearch, setRequestSearch] = useState('');
  const [statusFilter, setStatusFilter] = useState('ALL');
  const [selectedRequestId, setSelectedRequestId] = useState<string | null>(null);
  const [approveRequestId, setApproveRequestId] = useState<string | null>(null);
  const [rejectRequestId, setRejectRequestId] = useState<string | null>(null);
  const [rejectReason, setRejectReason] = useState('No rooms available');
  const [rejectExplanation, setRejectExplanation] = useState('');
  const [allocationPropId, setAllocationPropId] = useState('');
  const [allocationSharing, setAllocationSharing] = useState<SharingOption>('Double');
  const [allocationFloorId, setAllocationFloorId] = useState('');
  const [allocationRoomId, setAllocationRoomId] = useState('');
  const [allocationBedId, setAllocationBedId] = useState('');
  const [agreedRent, setAgreedRent] = useState('');
  const [agreedDeposit, setAgreedDeposit] = useState('');
  const [allocationStayType, setAllocationStayType] = useState<'Monthly' | 'Daily'>('Monthly');
  const [allocationDays, setAllocationDays] = useState('7');
  const [allocationError, setAllocationError] = useState('');
  const [manualOpen, setManualOpen] = useState(false);
  const [manualStep, setManualStep] = useState(1);
  const [manualName, setManualName] = useState('');
  const [manualEmail, setManualEmail] = useState('');
  const [manualMobile, setManualMobile] = useState('');
  const [manualPropertyId, setManualPropertyId] = useState('');
  const [manualJoiningDate, setManualJoiningDate] = useState(new Date().toISOString().slice(0, 10));
  const [manualSharing, setManualSharing] = useState<SharingOption>('Double');
  const [manualFloorId, setManualFloorId] = useState('');
  const [manualRoomId, setManualRoomId] = useState('');
  const [manualBedId, setManualBedId] = useState('');
  const [manualConsent, setManualConsent] = useState(false);
  const [manualError, setManualError] = useState('');
  const [manualStayType, setManualStayType] = useState<'Monthly' | 'Daily'>('Monthly');
  const [manualNumberOfDays, setManualNumberOfDays] = useState('7');

  useEffect(() => {
    if (searchParams.get('manual') !== '1') return;
    const propertyId = searchParams.get('propertyId');
    const floorId = searchParams.get('floorId');
    const roomId = searchParams.get('roomId');
    const bedId = searchParams.get('bedId');
    const preselectedRoom = rooms.find((room) => room.id === roomId);
    if (propertyId) setManualPropertyId(propertyId);
    if (floorId) setManualFloorId(floorId);
    if (roomId) setManualRoomId(roomId);
    if (bedId) setManualBedId(bedId);
    if (preselectedRoom) setManualSharing(preselectedRoom.sharing);
    setManualStep(1);
    setManualOpen(true);
  }, [searchParams, rooms]);

  const ownerProps = useMemo(
    () => properties.filter((property) =>
      property.ownerId === (currentUser?.id || 'usr-owner-1') &&
      !property.archived &&
      property.approvalStatus === 'APPROVED'
    ),
    [properties, currentUser]
  );
  const ownerPropIds = ownerProps.map((property) => property.id);
  const ownerRequests = useMemo(
    () => joiningRequests.filter((request) => ownerPropIds.includes(request.propertyId)),
    [joiningRequests, ownerPropIds.join('|')]
  );
  const pendingCount = ownerRequests.filter((request) => ['New', 'Under Review', 'Awaiting Bed Assignment'].includes(request.status)).length;
  const approvedCount = ownerRequests.filter((request) =>
    ['Approved', 'Accepted', 'Active Stay', 'Awaiting Documents', 'Awaiting Agreement', 'Awaiting Bed Assignment'].includes(request.status)
  ).length;
  const rejectedCount = ownerRequests.filter((request) => request.status === 'Rejected').length;

  const joiningUrl = (propertyId: string) => {
    const base = window.location.pathname + window.location.search;
    return `${window.location.origin}${base}#/join/${propertyId}`;
  };

  const openQr = async (propertyId: string) => {
    if (expandedQr === propertyId) {
      setExpandedQr(null);
      return;
    }
    setExpandedQr(propertyId);
    if (!qrData[propertyId]) {
      const url = joiningUrl(propertyId);
      const image = await QRCode.toDataURL(url, { width: 360, margin: 2, color: { dark: '#111827', light: '#FFFFFF' } });
      setQrData((current) => ({ ...current, [propertyId]: image }));
    }
  };

  const filteredRequests = ownerRequests.filter((request) => {
    if (statusFilter !== 'ALL' && statusFilter === 'Pending' && !['New', 'Under Review', 'Awaiting Bed Assignment'].includes(request.status)) return false;
    if (statusFilter !== 'ALL' && statusFilter === 'Approved' && !['Approved', 'Accepted', 'Active Stay', 'Awaiting Documents', 'Awaiting Agreement', 'Awaiting Bed Assignment'].includes(request.status)) return false;
    if (statusFilter !== 'ALL' && statusFilter === 'Rejected' && request.status !== 'Rejected') return false;
    const normalized = requestSearch.trim().toLowerCase();
    if (!normalized) return true;
    return [request.id, request.tenantName, request.tenantMobile, request.tenantEmail]
      .some((value) => value.toLowerCase().includes(normalized));
  });

  const openApprove = (requestId: string) => {
    const request = ownerRequests.find((item) => item.id === requestId);
    if (!request) return;
    const propertyRooms = rooms.filter((room) => room.propertyId === request.propertyId);
    const sharing = propertyRooms.some((room) => room.sharing === request.preferredSharing)
      ? request.preferredSharing
      : propertyRooms[0]?.sharing || 'Double';
    const eligibleRooms = propertyRooms.filter((room) => room.sharing === sharing);
    const eligibleRoom = eligibleRooms.find((room) =>
      beds.some((bed) => bed.roomId === room.id && bed.status === 'Available')
    );
    const floorId = eligibleRoom?.floorId || '';
    const roomId = eligibleRoom?.id || '';
    const bed = eligibleRoom
      ? beds.find((item) => item.roomId === eligibleRoom.id && item.status === 'Available')
      : undefined;
    setApproveRequestId(requestId);
    setAllocationPropId(request.propertyId);
    setAllocationSharing(sharing);
    setAllocationFloorId(floorId);
    setAllocationRoomId(roomId);
    setAllocationBedId(bed?.id || '');
    setAgreedRent(String(eligibleRoom?.monthlyRent || 10000));
    setAgreedDeposit(String(eligibleRoom?.securityDeposit || 20000));
    setAllocationStayType(request.stayType || 'Monthly');
    setAllocationDays(String(request.numberOfDays || 7));
    setAllocationError('');
  };

  const selectedAllocationPropertyRooms = rooms.filter((room) => room.propertyId === allocationPropId);
  const allocationSharingRooms = selectedAllocationPropertyRooms.filter((room) => room.sharing === allocationSharing);
  const allocationFloors = floors.filter((floor) =>
    floor.propertyId === allocationPropId &&
    allocationSharingRooms.some((room) => room.floorId === floor.id)
  );
  const allocationRooms = allocationSharingRooms.filter((room) =>
    (!allocationFloorId || room.floorId === allocationFloorId) &&
    beds.some((bed) => bed.roomId === room.id && bed.status === 'Available')
  );

  const manualEligibleRooms = rooms.filter((room) =>
    room.propertyId === manualPropertyId &&
    room.sharing === manualSharing &&
    room.available
  );
  const manualFloors = floors.filter((floor) =>
    floor.propertyId === manualPropertyId &&
    manualEligibleRooms.some((room) =>
      room.floorId === floor.id &&
      beds.some((bed) => bed.roomId === room.id && bed.status === 'Available')
    )
  );
  const manualRooms = manualEligibleRooms.filter((room) =>
    (!manualFloorId || room.floorId === manualFloorId) &&
    beds.some((bed) => bed.roomId === room.id && bed.status === 'Available')
  );
  const manualBeds = beds.filter((bed) => bed.roomId === manualRoomId);

  const selectedRequest = ownerRequests.find((request) => request.id === selectedRequestId);
  const approveRequest = ownerRequests.find((request) => request.id === approveRequestId);
  const rejectRequest = ownerRequests.find((request) => request.id === rejectRequestId);

  const submitManual = () => {
    setManualError('');
    if (!manualConsent) {
      setManualError('Confirm tenant consent and accommodation terms before submission.');
      return;
    }
    const room = rooms.find((item) => item.id === manualRoomId);
    const days = manualStayType === 'Daily' ? Number(manualNumberOfDays) : undefined;
    if (manualStayType === 'Daily' && (!days || days < 1)) {
      setManualError('Enter a positive whole number of stay days.');
      return;
    }
    const result = createManualTenantOnboarding({
      tenantName: manualName,
      tenantMobile: manualMobile,
      tenantEmail: manualEmail,
      propertyId: manualPropertyId,
      roomId: manualRoomId,
      bedId: manualBedId,
      joiningDate: manualJoiningDate,
      monthlyRent: manualStayType === 'Daily' ? (room?.dailyRent || 300) * (days || 1) : (room?.monthlyRent || 10000),
      securityDeposit: room?.securityDeposit || 20000,
      stayType: manualStayType,
      numberOfDays: days,
    });
    if (!result.ok) {
      setManualError(result.message);
      return;
    }
    setManualOpen(false);
    setManualStep(1);
    setManualName('');
    setManualEmail('');
    setManualMobile('');
  };

  return (
    <div className="space-y-5">
      <div className="flex flex-col gap-3 sm:flex-row sm:items-start sm:justify-between">
        <div className="flex items-start gap-2">
          <button type="button" onClick={() => navigate(-1)} aria-label="Back" className="flex h-10 w-10 shrink-0 items-center justify-center rounded-lg border border-[#E2E8F0] dark:border-[#374151]">
            <ChevronLeft className="h-5 w-5" />
          </button>
          <div>
            <h1 className="font-display text-xl font-bold">Tenant Onboarding</h1>
            <p className="mt-0.5 text-xs text-[#64748B] dark:text-[#9CA3AF]">
              Manage QR registrations, joining requests and manual tenant onboarding.
            </p>
          </div>
        </div>
        <div className="flex flex-wrap gap-2">
          <span className="inline-flex h-10 items-center rounded-xl border border-dashed border-[#047857]/40 px-3 text-[11px] font-semibold text-[#047857] dark:border-[#34D399]/40 dark:text-[#34D399]">DEMO DATA</span>
          <button type="button" onClick={() => {
            if (window.confirm('Reset all demonstration onboarding records and inventory?')) resetDemoOnboardingData();
          }} className="h-10 rounded-xl border border-[#E2E8F0] px-3 text-xs font-semibold dark:border-[#374151]">Reset Demo</button>
          <button type="button" onClick={() => { setManualOpen(true); setManualStep(1); setManualError(''); setManualPropertyId(ownerProps[0]?.id || ''); }} className="inline-flex h-10 items-center justify-center gap-2 rounded-xl bg-[#047857] px-4 text-xs font-semibold text-white dark:bg-[#34D399] dark:text-[#0B1220]">
            <Plus className="h-4 w-4" /> Add Tenant
          </button>
        </div>
      </div>

      <div className="grid grid-cols-1 gap-3 sm:grid-cols-3">
        {[
          { label: 'Pending requests', value: pendingCount, icon: <UserRoundPlus className="h-4 w-4" /> },
          { label: 'Approved', value: approvedCount, icon: <Users className="h-4 w-4" /> },
          { label: 'Rejected', value: rejectedCount, icon: <Users className="h-4 w-4" /> },
        ].map((card) => (
          <div key={card.label} className="rounded-2xl border border-[#E2E8F0] bg-white p-4 dark:border-[#374151] dark:bg-[#111827]">
            <div className="flex items-center justify-between text-[#64748B] dark:text-[#9CA3AF]"><span className="text-xs">{card.label}</span>{card.icon}</div>
            <div className="mt-2 text-2xl font-bold">{card.value}</div>
          </div>
        ))}
      </div>

      <div className="flex w-fit max-w-full overflow-x-auto rounded-xl border border-[#E2E8F0] bg-white p-1 dark:border-[#374151] dark:bg-[#111827]">
        {[
          { id: 'qr', label: 'QR Onboarding' },
          { id: 'requests', label: `Joining Requests (${pendingCount})` },
        ].map((item) => (
          <button key={item.id} type="button" onClick={() => setTab(item.id as 'qr' | 'requests')} className={`shrink-0 rounded-lg px-4 py-2 text-xs font-semibold ${tab === item.id ? 'bg-[#047857] text-white dark:bg-[#34D399] dark:text-[#0B1220]' : 'text-[#64748B] dark:text-[#9CA3AF]'}`}>
            {item.label}
          </button>
        ))}
      </div>

      {tab === 'qr' ? (
        <div className="grid grid-cols-1 gap-3 lg:grid-cols-2">
          {ownerProps.map((property) => (
            <div key={property.id} className="overflow-hidden rounded-2xl border border-[#E2E8F0] bg-white dark:border-[#374151] dark:bg-[#111827]">
              <div className="flex items-center justify-between gap-3 p-4">
                <div className="min-w-0">
                  <div className="font-semibold">{property.name}</div>
                  <div className="mt-1 text-xs text-[#64748B] dark:text-[#9CA3AF]">{property.id} · {property.locality}, {property.city}</div>
                  <StatusText status={property.qrEnabled ? 'QR Enabled' : 'QR Disabled'} />
                </div>
                <button type="button" onClick={() => openQr(property.id)} className="h-9 shrink-0 rounded-lg border border-[#047857] px-3 text-xs font-semibold text-[#047857] dark:border-[#34D399] dark:text-[#34D399]">
                  {expandedQr === property.id ? 'Hide QR' : 'View QR'}
                </button>
              </div>
              {expandedQr === property.id && (
                <div className="border-t border-[#E2E8F0] p-4 text-center dark:border-[#374151]">
                  {qrData[property.id] ? (
                    <img src={qrData[property.id]} alt={`QR code for ${property.name}`} className="mx-auto h-52 w-52 rounded-xl bg-white p-2" />
                  ) : (
                    <div className="mx-auto h-52 w-52 animate-pulse rounded-xl bg-slate-200 dark:bg-slate-700" />
                  )}
                  <div className="mt-3 text-sm font-semibold">Scan this QR code to submit a joining request for {property.name}</div>
                  <div className="mt-1 text-xs text-[#64748B] dark:text-[#9CA3AF]">{property.id}</div>
                  <div className="mt-3 flex flex-wrap justify-center gap-2">
                    <button type="button" onClick={() => {
                      if (!qrData[property.id]) return;
                      const link = document.createElement('a');
                      link.href = qrData[property.id];
                      link.download = `${property.name.replace(/\s+/g, '-')}-joining-qr.png`;
                      link.click();
                    }} className="inline-flex h-9 items-center gap-1.5 rounded-lg border px-3 text-xs font-semibold dark:border-[#374151]"><Download className="h-3.5 w-3.5" /> Download</button>
                    <button type="button" onClick={() => navigator.clipboard?.writeText(joiningUrl(property.id))} className="inline-flex h-9 items-center gap-1.5 rounded-lg border px-3 text-xs font-semibold dark:border-[#374151]"><Link className="h-3.5 w-3.5" /> Copy Link</button>
                    <button type="button" onClick={() => window.print()} className="inline-flex h-9 items-center gap-1.5 rounded-lg border px-3 text-xs font-semibold dark:border-[#374151]"><Printer className="h-3.5 w-3.5" /> Print</button>
                    {navigator.share && <button type="button" onClick={() => navigator.share({ title: property.name, text: 'Submit a PG joining request', url: joiningUrl(property.id) })} className="inline-flex h-9 items-center gap-1.5 rounded-lg border px-3 text-xs font-semibold dark:border-[#374151]"><Share2 className="h-3.5 w-3.5" /> Share</button>}
                  </div>
                </div>
              )}
            </div>
          ))}
        </div>
      ) : (
        <div className="space-y-3">
          <div className="flex flex-wrap items-center gap-2">
            <div className="relative min-w-[220px] flex-1">
              <Search className="absolute left-3 top-1/2 h-4 w-4 -translate-y-1/2 text-[#64748B]" />
              <input value={requestSearch} onChange={(event) => setRequestSearch(event.target.value)} placeholder="Search tenant, mobile or request ID..." className="h-10 w-full rounded-xl border border-[#E2E8F0] bg-white pl-9 pr-3 text-xs dark:border-[#374151] dark:bg-[#111827]" />
            </div>
            <select value={statusFilter} onChange={(event) => setStatusFilter(event.target.value)} className="h-10 rounded-xl border border-[#E2E8F0] bg-white px-3 text-xs dark:border-[#374151] dark:bg-[#111827]">
              {['ALL', 'Pending', 'Approved', 'Rejected'].map((status) => <option key={status} value={status}>{status}</option>)}
            </select>
          </div>
          <div className="overflow-x-auto rounded-2xl border border-[#E2E8F0] bg-white dark:border-[#374151] dark:bg-[#111827]">
            <table className="w-full min-w-[980px] text-left text-xs">
              <thead><tr className="border-b border-[#E2E8F0] text-[#64748B] dark:border-[#374151]"><th className="p-3">Request</th><th className="p-3">Tenant</th><th className="p-3">PG</th><th className="p-3">Sharing</th><th className="p-3">Join date</th><th className="p-3">Source</th><th className="p-3">Status</th><th className="p-3 text-right">Actions</th></tr></thead>
              <tbody className="divide-y divide-[#E2E8F0] dark:divide-[#374151]">
                {filteredRequests.map((request) => (
                  <tr key={request.id}>
                    <td className="p-3 font-mono-num">{request.id}</td>
                    <td className="p-3"><div className="font-semibold">{request.tenantName}</div><div className="text-[#64748B]">{request.tenantMobile}</div></td>
                    <td className="p-3">{properties.find((property) => property.id === request.propertyId)?.name}</td>
                    <td className="p-3">{request.preferredSharing}</td>
                    <td className="p-3">{request.moveInDate}</td>
                    <td className="p-3">{request.source}</td>
                    <td className="p-3"><StatusText status={request.status} /></td>
                    <td className="p-3">
                      <div className="flex justify-end gap-1.5">
                        <ActionBtn kind="view" onClick={() => setSelectedRequestId(request.id)} />
                        {['New', 'Under Review', 'Awaiting Bed Assignment'].includes(request.status) && (
                          <>
                            <ActionBtn kind="approve" label="Approve" onClick={() => openApprove(request.id)} />
                            <ActionBtn kind="reject" label="Reject" onClick={() => setRejectRequestId(request.id)} />
                          </>
                        )}
                      </div>
                    </td>
                  </tr>
                ))}
                {filteredRequests.length === 0 && <tr><td colSpan={8} className="p-8 text-center text-[#64748B]">No matching joining requests.</td></tr>}
              </tbody>
            </table>
          </div>
        </div>
      )}

      <ModalSheet open={selectedRequest !== undefined} onClose={() => setSelectedRequestId(null)} title={`Joining Request — ${selectedRequest?.tenantName || ''}`} subtitle={selectedRequest?.id}>
        {selectedRequest && (
          <div className="space-y-3 text-xs">
            <div className="grid grid-cols-1 gap-2 rounded-xl border border-[#E2E8F0] p-3 sm:grid-cols-2 dark:border-[#374151]">
              <div>Mobile: {selectedRequest.tenantMobile}</div><div>Email: {selectedRequest.tenantEmail}</div>
              <div>Property: {properties.find((property) => property.id === selectedRequest.propertyId)?.name}</div>
              <div>Sharing: {selectedRequest.preferredSharing}</div>
              <div>Joining date: {selectedRequest.moveInDate}</div><div>Status: <StatusText status={selectedRequest.status} /></div>
              {selectedRequest.rejectionReason && <div className="sm:col-span-2">Rejection reason: {selectedRequest.rejectionReason}</div>}
              {selectedRequest.rejectionExplanation && <div className="sm:col-span-2">{selectedRequest.rejectionExplanation}</div>}
            </div>
            {selectedRequest.notes && <div className="rounded-xl bg-[#F8FAFC] p-3 dark:bg-[#1F2937]/60">{selectedRequest.notes}</div>}
          </div>
        )}
      </ModalSheet>

      <ModalSheet open={approveRequest !== undefined} onClose={() => setApproveRequestId(null)} title="Approve & Assign Bed" subtitle={approveRequest?.tenantName}>
        {approveRequest && (
          <div className="space-y-3 text-xs">
            <div className="grid grid-cols-1 gap-3 sm:grid-cols-2">
              <div className="sm:col-span-2 flex gap-2">
                {(['Monthly', 'Daily'] as const).map((type) => (
                  <button key={type} type="button" onClick={() => setAllocationStayType(type)} className={`h-9 flex-1 rounded-lg border text-xs font-semibold ${allocationStayType === type ? 'border-[#047857] bg-[#047857]/10 text-[#047857] dark:border-[#34D399] dark:text-[#34D399]' : 'border-[#E2E8F0] dark:border-[#374151]'}`}>{type} Stay</button>
                ))}
              </div>
              <label>Sharing<select value={allocationSharing} onChange={(event) => { setAllocationSharing(event.target.value as SharingOption); setAllocationFloorId(''); setAllocationRoomId(''); setAllocationBedId(''); }} className="mt-1 h-10 w-full rounded-lg border border-[#E2E8F0] bg-white px-3 dark:border-[#374151] dark:bg-[#111827]">{Array.from(new Set(selectedAllocationPropertyRooms.map((room) => room.sharing))).map((sharing) => <option key={sharing}>{sharing}</option>)}</select></label>
              <label>Floor<select value={allocationFloorId} onChange={(event) => { setAllocationFloorId(event.target.value); setAllocationRoomId(''); setAllocationBedId(''); }} className="mt-1 h-10 w-full rounded-lg border border-[#E2E8F0] bg-white px-3 dark:border-[#374151] dark:bg-[#111827]"><option value="">Select floor</option>{allocationFloors.map((floor) => <option key={floor.id} value={floor.id}>{floor.name}</option>)}</select></label>
              <label>Room<select value={allocationRoomId} onChange={(event) => { setAllocationRoomId(event.target.value); setAllocationBedId(''); const room = rooms.find((item) => item.id === event.target.value); if (room) { setAgreedRent(String(room.monthlyRent)); setAgreedDeposit(String(room.securityDeposit)); } }} className="mt-1 h-10 w-full rounded-lg border border-[#E2E8F0] bg-white px-3 dark:border-[#374151] dark:bg-[#111827]"><option value="">Select room</option>{allocationRooms.map((room) => <option key={room.id} value={room.id}>Room {room.roomNumber}</option>)}</select></label>
              <label>Available bed<select value={allocationBedId} onChange={(event) => setAllocationBedId(event.target.value)} className="mt-1 h-10 w-full rounded-lg border border-[#E2E8F0] bg-white px-3 dark:border-[#374151] dark:bg-[#111827]"><option value="">Select bed</option>{beds.filter((bed) => bed.roomId === allocationRoomId).map((bed) => <option key={bed.id} value={bed.id} disabled={bed.status !== 'Available'}>{bed.bedCode} · {bed.status}</option>)}</select></label>
              {allocationStayType === 'Daily' && <label>Number of days<input type="number" min={1} step={1} value={allocationDays} onChange={(event) => setAllocationDays(event.target.value)} className="mt-1 h-10 w-full rounded-lg border px-3 dark:border-[#374151] dark:bg-[#111827]" /></label>}
              <label>Monthly rent<input type="number" value={agreedRent} onChange={(event) => setAgreedRent(event.target.value)} className="mt-1 h-10 w-full rounded-lg border px-3 dark:border-[#374151] dark:bg-[#111827]" /></label>
              <label>Security deposit<input type="number" value={agreedDeposit} onChange={(event) => setAgreedDeposit(event.target.value)} className="mt-1 h-10 w-full rounded-lg border px-3 dark:border-[#374151] dark:bg-[#111827]" /></label>
            </div>
            {allocationError && <div className="font-medium text-[#DC2626]">{allocationError}</div>}
            <button type="button" disabled={!allocationRoomId || !allocationBedId} onClick={() => {
              const result = assignBedAndActivateStay(
                approveRequest.id,
                allocationRoomId,
                allocationBedId,
                Number(agreedRent),
                Number(agreedDeposit),
                allocationStayType,
                allocationStayType === 'Daily' ? Number(allocationDays) : undefined
              );
              if (result.ok) setApproveRequestId(null);
              else setAllocationError(result.message);
            }} className="h-10 w-full rounded-xl bg-[#047857] text-xs font-semibold text-white disabled:opacity-50 dark:bg-[#34D399] dark:text-[#0B1220]">Confirm & Approve</button>
          </div>
        )}
      </ModalSheet>

      <ModalSheet open={rejectRequest !== undefined} onClose={() => setRejectRequestId(null)} title="Reject Joining Request" subtitle={rejectRequest?.tenantName}>
        {rejectRequest && (
          <div className="space-y-3 text-xs">
            <label className="block">Reason<select value={rejectReason} onChange={(event) => setRejectReason(event.target.value)} className="mt-1 h-10 w-full rounded-lg border border-[#E2E8F0] bg-white px-3 dark:border-[#374151] dark:bg-[#111827]"><option>No rooms available</option><option>Requested sharing unavailable</option><option>Joining dates unavailable</option><option>Required documents incomplete</option><option>Duplicate joining request</option><option>Other</option></select></label>
            <label className="block">Explanation<textarea required={rejectReason === 'Other'} value={rejectExplanation} onChange={(event) => setRejectExplanation(event.target.value)} className="mt-1 min-h-24 w-full rounded-lg border border-[#E2E8F0] bg-white p-3 dark:border-[#374151] dark:bg-[#111827]" /></label>
            <div className="grid grid-cols-2 gap-2"><button type="button" onClick={() => setRejectRequestId(null)} className="h-10 rounded-xl border text-xs font-semibold dark:border-[#374151]">Cancel</button><button type="button" disabled={!rejectExplanation.trim() && rejectReason === 'Other'} onClick={() => { rejectJoiningRequest(rejectRequest.id, rejectReason, rejectExplanation); setRejectRequestId(null); }} className="h-10 rounded-xl bg-[#DC2626] text-xs font-semibold text-white disabled:opacity-50">Reject Request</button></div>
          </div>
        )}
      </ModalSheet>

      <ModalSheet open={manualOpen} onClose={() => setManualOpen(false)} title="Add Tenant" subtitle={`Step ${manualStep} of 4`} maxWidth="max-w-3xl">
        <div className="space-y-4 text-xs">
          <div className="grid grid-cols-4 gap-2">{[1, 2, 3, 4].map((step) => <div key={step} className={`h-1.5 rounded-full ${step <= manualStep ? 'bg-[#047857] dark:bg-[#34D399]' : 'bg-[#E2E8F0] dark:bg-[#374151]'}`} />)}</div>
          {manualStep === 1 && (
            <div className="space-y-3">
              <button type="button" onClick={() => { setManualName('Vishal Kumar'); setManualEmail('vishal.kumar@example.com'); setManualMobile('+91 DEMO 000021'); setManualPropertyId('PG001'); setManualSharing('Double'); }} className="h-9 rounded-lg border px-3 text-xs font-semibold dark:border-[#374151]">Fill Sample Data</button>
              <div className="grid grid-cols-1 gap-3 sm:grid-cols-2">
                <label>Full name<input value={manualName} onChange={(event) => setManualName(event.target.value)} className="mt-1 h-10 w-full rounded-lg border px-3 dark:border-[#374151] dark:bg-[#111827]" /></label>
                <label>Email<input type="email" value={manualEmail} onChange={(event) => setManualEmail(event.target.value)} className="mt-1 h-10 w-full rounded-lg border px-3 dark:border-[#374151] dark:bg-[#111827]" /></label>
                <label>Mobile (+91)<input value={manualMobile} onChange={(event) => setManualMobile(event.target.value)} inputMode="tel" className="mt-1 h-10 w-full rounded-lg border px-3 dark:border-[#374151] dark:bg-[#111827]" /></label>
              </div>
            </div>
          )}
          {manualStep === 2 && (
            <div className="grid grid-cols-1 gap-3 sm:grid-cols-2">
              <div className="sm:col-span-2 flex gap-2">
                {(['Monthly', 'Daily'] as const).map((type) => (
                  <button key={type} type="button" onClick={() => setManualStayType(type)} className={`h-9 flex-1 rounded-lg border text-xs font-semibold ${manualStayType === type ? 'border-[#047857] bg-[#047857]/10 text-[#047857] dark:border-[#34D399] dark:text-[#34D399]' : 'border-[#E2E8F0] dark:border-[#374151]'}`}>{type} Stay</button>
                ))}
              </div>
              {manualStayType === 'Daily' && (
                <label>Number of days<input type="number" min={1} step={1} value={manualNumberOfDays} onChange={(event) => setManualNumberOfDays(event.target.value)} className="mt-1 h-10 w-full rounded-lg border px-3 dark:border-[#374151] dark:bg-[#111827]" /></label>
              )}
              <label>Property<select value={manualPropertyId} onChange={(event) => { setManualPropertyId(event.target.value); setManualFloorId(''); setManualRoomId(''); setManualBedId(''); }} className="mt-1 h-10 w-full rounded-lg border px-3 dark:border-[#374151] dark:bg-[#111827]">{ownerProps.map((property) => <option key={property.id} value={property.id}>{property.name}</option>)}</select></label>
              <label>Joining date<input type="date" value={manualJoiningDate} onChange={(event) => setManualJoiningDate(event.target.value)} className="mt-1 h-10 w-full rounded-lg border px-3 dark:border-[#374151] dark:bg-[#111827]" /></label>
              <label>Sharing<select value={manualSharing} onChange={(event) => { setManualSharing(event.target.value as SharingOption); setManualFloorId(''); setManualRoomId(''); setManualBedId(''); }} className="mt-1 h-10 w-full rounded-lg border px-3 dark:border-[#374151] dark:bg-[#111827]">{Array.from(new Set(rooms.filter((room) => room.propertyId === manualPropertyId).map((room) => room.sharing))).map((sharing) => <option key={sharing}>{sharing}</option>)}</select></label>
              <label>Floor<select value={manualFloorId} onChange={(event) => { setManualFloorId(event.target.value); setManualRoomId(''); setManualBedId(''); }} className="mt-1 h-10 w-full rounded-lg border px-3 dark:border-[#374151] dark:bg-[#111827]"><option value="">Select floor</option>{manualFloors.map((floor) => <option key={floor.id} value={floor.id}>{floor.name}</option>)}</select></label>
              <label>Room<select value={manualRoomId} onChange={(event) => { setManualRoomId(event.target.value); setManualBedId(''); }} className="mt-1 h-10 w-full rounded-lg border px-3 dark:border-[#374151] dark:bg-[#111827]"><option value="">Select room</option>{manualRooms.map((room) => <option key={room.id} value={room.id}>Room {room.roomNumber} · {formatINR(room.monthlyRent)}</option>)}</select></label>
              <label>Bed<select value={manualBedId} onChange={(event) => setManualBedId(event.target.value)} className="mt-1 h-10 w-full rounded-lg border px-3 dark:border-[#374151] dark:bg-[#111827]"><option value="">Select bed</option>{manualBeds.map((bed) => <option key={bed.id} value={bed.id} disabled={bed.status !== 'Available'}>{bed.bedCode} · {bed.status}</option>)}</select></label>
            </div>
          )}
          {manualStep === 3 && (
            <div className="space-y-3">
              <div className="rounded-xl border border-dashed border-[#E2E8F0] p-4 text-center dark:border-[#374151]"><input type="file" accept="image/*" onChange={(event) => event.target.files?.[0] && setManualError('Photo selected. Upload processing is demonstration-only.')} className="block w-full text-xs" /><p className="mt-2 text-[#64748B]">Browser camera/photo upload placeholder; private production storage is not configured.</p></div>
              <label>Identity document<select className="mt-1 h-10 w-full rounded-lg border px-3 dark:border-[#374151] dark:bg-[#111827]"><option>Masked Aadhaar</option><option>Voter ID</option><option>Driving licence</option><option>Passport</option><option>Student ID</option><option>Employee ID</option></select></label>
            </div>
          )}
          {manualStep === 4 && (
            <div className="space-y-3">
              <div className="grid grid-cols-1 gap-2 rounded-xl border border-[#E2E8F0] p-3 sm:grid-cols-2 dark:border-[#374151]"><div>Name: {manualName}</div><div>Email: {manualEmail}</div><div>Mobile: {manualMobile}</div><div>Property: {ownerProps.find((property) => property.id === manualPropertyId)?.name}</div><div>Join date: {manualJoiningDate}</div><div>Room: {rooms.find((room) => room.id === manualRoomId)?.roomNumber || '—'}</div><div>Bed: {beds.find((bed) => bed.id === manualBedId)?.bedCode || '—'}</div></div>
              <label className="flex items-start gap-2"><input type="checkbox" checked={manualConsent} onChange={(event) => setManualConsent(event.target.checked)} className="mt-0.5 accent-[#047857]" /><span>I confirm the tenant authorized collection of required information and has been informed of the accommodation terms.</span></label>
            </div>
          )}
          {manualError && <div className="font-medium text-[#DC2626]">{manualError}</div>}
          <div className="flex justify-between gap-2">
            <button type="button" disabled={manualStep === 1} onClick={() => setManualStep((step) => Math.max(1, step - 1))} className="h-10 rounded-xl border px-4 font-semibold disabled:opacity-40 dark:border-[#374151]">Back</button>
            {manualStep < 4 ? (
              <button type="button" onClick={() => {
                if (manualStep === 1 && (!manualName.trim() || !manualEmail.includes('@') || !manualMobile.trim())) { setManualError('Enter valid tenant name, email and mobile number.'); return; }
                if (manualStep === 2 && (!manualPropertyId || !manualRoomId || !manualBedId)) { setManualError('Select a property, room and available bed.'); return; }
                setManualError('');
                setManualStep((step) => step + 1);
              }} className="h-10 rounded-xl bg-[#047857] px-5 font-semibold text-white dark:bg-[#34D399] dark:text-[#0B1220]">Next</button>
            ) : (
              <button type="button" onClick={submitManual} className="h-10 rounded-xl bg-[#047857] px-5 font-semibold text-white dark:bg-[#34D399] dark:text-[#0B1220]">Submit & Onboard</button>
            )}
          </div>
        </div>
      </ModalSheet>
    </div>
  );
};
