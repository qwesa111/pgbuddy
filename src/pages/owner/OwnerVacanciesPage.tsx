import React, { useEffect, useMemo, useState } from 'react';
import { useNavigate, useParams, useSearchParams } from 'react-router-dom';
import {
  ArrowLeftRight,
  BedSingle,
  BedDouble,
  Building2,
  CalendarClock,
  ChevronDown,
  ChevronRight,
  DoorOpen,
  Layers,
  Lock,
  Plus,
  Search,
  SlidersHorizontal,
  X,
  UserCheck,
  Wrench,
} from 'lucide-react';
import { usePGFinder } from '../../context/PGFinderContext';
import { ActionBtn, KpiCard, ModalSheet, StatusText } from '../../components/ui/Primitives';
import { formatINR } from '../../utils/formatters';
import { BedStatus, Floor, Room, SharingOption, TenantStay, TenantTransferRecord } from '../../types/pgfinder';
import { IMG_DOUBLE, IMG_SINGLE } from '../../data/demoData';

export const OwnerVacanciesPage: React.FC = () => {
  const {
    currentUser,
    properties,
    floors,
    rooms,
    beds,
    stays,
    ownerSelectedPropertyId,
    setOwnerSelectedPropertyId,
    addFloor,
    editFloor,
    deleteOrDeactivateFloor,
    addRoom,
    editRoom,
    deleteOrDeactivateRoom,
    addBedToRoom,
    updateBedStatus,
    transferTenantBed,
  } = usePGFinder();

  const navigate = useNavigate();
  const [searchParams, setSearchParams] = useSearchParams();
  const routeParams = useParams();

  useEffect(() => {
    const pid = routeParams.propertyId || searchParams.get('propertyId');
    if (pid) setOwnerSelectedPropertyId(pid);
  }, [routeParams.propertyId, searchParams, setOwnerSelectedPropertyId]);

  const ownerProps = useMemo(
    () => properties.filter((p) => p.ownerId === (currentUser?.id || 'usr-owner-1') && !p.archived),
    [properties, currentUser]
  );

  const activeProp = useMemo(() => {
    if (ownerSelectedPropertyId !== 'ALL') {
      return ownerProps.find((p) => p.id === ownerSelectedPropertyId) || ownerProps[0];
    }
    return ownerProps.find((p) => p.approvalStatus === 'APPROVED') || ownerProps[0];
  }, [ownerProps, ownerSelectedPropertyId]);

  const unlocked =
    activeProp &&
    activeProp.approvalStatus === 'APPROVED' &&
    activeProp.locationVerificationStatus === 'VERIFIED';

  const propFloors = useMemo(
    () =>
      floors
        .filter((f) => activeProp && f.propertyId === activeProp.id)
        .sort((a, b) => a.floorNumber - b.floorNumber),
    [floors, activeProp]
  );

  const propRooms = useMemo(
    () => rooms.filter((r) => activeProp && r.propertyId === activeProp.id),
    [rooms, activeProp]
  );

  const propBeds = useMemo(
    () => beds.filter((b) => activeProp && b.propertyId === activeProp.id),
    [beds, activeProp]
  );

  const occupiedCount = propBeds.filter((b) => b.status === 'Occupied').length;
  const availableCount = propBeds.filter((b) => b.status === 'Available').length;
  const reservedCount = propBeds.filter((b) => b.status === 'Reserved').length;
  const maintenanceCount = propBeds.filter((b) => b.status === 'Under Maintenance').length;
  const occRate = propBeds.length > 0 ? Math.round((occupiedCount / propBeds.length) * 100) : 0;

  const [expandedFloorIds, setExpandedFloorIds] = useState<Record<string, boolean>>({});
  const [expandedRoomIds, setExpandedRoomIds] = useState<Record<string, boolean>>({});
  const [statusFilter, setStatusFilter] = useState<'ALL' | BedStatus>('ALL');
  const [roomSearch, setRoomSearch] = useState('');
  const [sharingFilter, setSharingFilter] = useState<'ALL' | SharingOption>('ALL');
  const [floorFilter, setFloorFilter] = useState<'ALL' | string>('ALL');
  const [roomTypeFilter, setRoomTypeFilter] = useState<'ALL' | 'AC' | 'Non-AC'>('ALL');
  const [bathroomFilter, setBathroomFilter] = useState<'ALL' | 'Attached' | 'Shared' | 'Common Floor'>('ALL');
  const [rentMin, setRentMin] = useState('');
  const [rentMax, setRentMax] = useState('');
  const [filterModalOpen, setFilterModalOpen] = useState(false);
  const [draftFilters, setDraftFilters] = useState({
    floor: 'ALL',
    status: 'ALL',
    sharing: 'ALL',
    roomType: 'ALL',
    bathroom: 'ALL',
    rentMin: '',
    rentMax: '',
  });
  const [banner, setBanner] = useState<{ ok: boolean; text: string } | null>(null);

  useEffect(() => {
    const requestedStatus = searchParams.get('status');
    const validStatuses: BedStatus[] = ['Available', 'Occupied', 'Reserved', 'Under Maintenance', 'Inactive'];
    const matchedStatus = validStatuses.find((status) => status === requestedStatus);
    if (matchedStatus) setStatusFilter(matchedStatus);
  }, [searchParams]);

  // Add / Edit Floor Modal
  const [floorModal, setFloorModal] = useState<{ mode: 'add' | 'edit'; floor?: Floor } | null>(null);
  const [fName, setFName] = useState('');
  const [fNumber, setFNumber] = useState('1');
  const [fDesc, setFDesc] = useState('');
  const [fOperational, setFOperational] = useState(true);

  // Add / Edit Room Modal
  const [roomModal, setRoomModal] = useState<{ mode: 'add' | 'edit'; floorId: string; room?: Room } | null>(null);
  const [rNumber, setRNumber] = useState('');
  const [rSharing, setRSharing] = useState<SharingOption>('Double');
  const [rCapacity, setRCapacity] = useState('2');
  const [rIsAc, setRIsAc] = useState(true);
  const [rBath, setRBath] = useState<'Attached' | 'Shared' | 'Common Floor'>('Attached');
  const [rRent, setRRent] = useState('12000');
  const [rDeposit, setRDeposit] = useState('24000');

  const [bedModalRoomId, setBedModalRoomId] = useState<string>('');
  const [bedCode, setBedCode] = useState('');
  const [bedRentOverride, setBedRentOverride] = useState('');
  const [bedInitialStatus, setBedInitialStatus] = useState<BedStatus>('Available');

  // Transfer Tenant Modal
  const [transferModalOpen, setTransferModalOpen] = useState(searchParams.get('transfer') === '1');
  const [transferStayId, setTransferStayId] = useState<string>('');
  const [toPropertyId, setToPropertyId] = useState<string>('');
  const [toFloorId, setToFloorId] = useState<string>('');
  const [toRoomId, setToRoomId] = useState<string>('');
  const [toBedId, setToBedId] = useState<string>('');
  const [transferDate, setTransferDate] = useState(new Date().toISOString().slice(0, 10));
  const [transferReason, setTransferReason] = useState<TenantTransferRecord['reason']>('Room Upgrade');
  const [transferNewRent, setTransferNewRent] = useState('');
  const [transferNotes, setTransferNotes] = useState('');

  const activeStays = stays.filter(
    (s) => s.status === 'Active' && ownerProps.some((p) => p.id === s.propertyId)
  );
  const selectedTransferStay: TenantStay | undefined =
    activeStays.find((s) => s.id === transferStayId) || activeStays[0];

  const detailFloor = routeParams.floorId ? propFloors.find((floor) => floor.id === routeParams.floorId) : undefined;
  const detailRoom = routeParams.roomId ? propRooms.find((room) => room.id === routeParams.roomId) : undefined;
  const detailBed = searchParams.get('bedId') ? propBeds.find((bed) => bed.id === searchParams.get('bedId')) : undefined;

  const openTransferForStay = (stay: TenantStay) => {
    setTransferStayId(stay.id);
    const eligibleProp = ownerProps.find(
      (p) => p.id === stay.propertyId && p.approvalStatus === 'APPROVED' && p.locationVerificationStatus === 'VERIFIED'
    ) || ownerProps.find((p) => p.approvalStatus === 'APPROVED');
    const pid = eligibleProp?.id || stay.propertyId;
    setToPropertyId(pid);
    const fls = floors.filter((f) => f.propertyId === pid);
    const firstFl = fls[0]?.id || '';
    setToFloorId(firstFl);
    const rms = rooms.filter((r) => r.propertyId === pid && r.floorId === firstFl);
    const firstRm = rms[0];
    setToRoomId(firstRm?.id || '');
    const availBed = beds.find((b) => b.roomId === firstRm?.id && b.status === 'Available');
    setToBedId(availBed?.id || '');
    setTransferNewRent(String(firstRm?.monthlyRent || stay.monthlyRent));
    setTransferNotes('');
    setTransferModalOpen(true);
  };

  const openAddBedModal = (room: Room) => {
    const count = beds.filter((bed) => bed.roomId === room.id).length;
    setBedModalRoomId(room.id);
    setBedCode(`B${count + 1}`);
    setBedRentOverride('');
    setBedInitialStatus('Available');
  };

  if (detailBed && detailRoom) {
    const bedStay = stays.find((stay) => stay.bedId === detailBed.id && stay.status === 'Active');
    const tone = detailBed.status === 'Occupied' ? 'occupied' : detailBed.status === 'Available' ? 'available' : detailBed.status === 'Reserved' ? 'reserved' : detailBed.status === 'Under Maintenance' ? 'maintenance' : 'inactive';
    return (
      <div className="owner-bed-detail-page">
        <section className={`owner-bed-detail-hero owner-floor-bed-${tone}`}><BedSingle/><h1>Bed {detailBed.bedCode}</h1><strong>{detailBed.status}</strong><p>Room {detailRoom.roomNumber} · {detailFloor?.name || 'Floor'}</p></section>
        <section className="owner-card owner-bed-info"><h2>Bed Information</h2><dl><div><dt>Property</dt><dd>{activeProp?.name}</dd></div><div><dt>Floor</dt><dd>{detailFloor?.name || '—'}</dd></div><div><dt>Room</dt><dd>{detailRoom.roomNumber}</dd></div><div><dt>Sharing</dt><dd>{detailRoom.sharing}</dd></div><div><dt>Rent</dt><dd>{formatINR(detailBed.rentOverride || detailRoom.monthlyRent)}</dd></div><div><dt>Status</dt><dd>{detailBed.status}</dd></div></dl></section>
        {bedStay ? (
          <section className="owner-card owner-bed-info"><h2>Current Tenant</h2><div className="owner-bed-tenant"><span>{bedStay.tenantName.split(' ').map((part)=>part[0]).join('').slice(0,2)}</span><div><strong>{bedStay.tenantName}</strong><p>Joined {bedStay.joiningDate}</p><small>{bedStay.status}</small></div></div><div className="owner-bed-detail-actions"><button type="button" onClick={()=>navigate(`/owner/tenants?propertyId=${activeProp?.id}`)}>View Tenant</button><button type="button" onClick={()=>navigate(`/owner/floors-beds?transfer=1&propertyId=${activeProp?.id}`)}>Change Room</button></div></section>
        ) : (
          <section className="owner-card owner-bed-info"><h2>Bed Actions</h2><div className="owner-bed-detail-actions">{detailBed.status==='Available'&&<button type="button" onClick={()=>navigate(`/owner/tenant-onboarding?manual=1&propertyId=${activeProp?.id}&floorId=${detailFloor?.id}&roomId=${detailRoom.id}&bedId=${detailBed.id}`)}>Assign Tenant</button>}<button type="button" onClick={()=>navigate(`/owner/maintenance?tab=requests&propertyId=${activeProp?.id}`)}>Maintenance</button></div></section>
        )}
      </div>
    );
  }

  if (detailRoom) {
    const detailRoomsBeds = propBeds.filter((bed) => bed.roomId === detailRoom.id);
    const roomOccupied=detailRoomsBeds.filter((bed)=>bed.status==='Occupied').length;
    const roomAvailable=detailRoomsBeds.filter((bed)=>bed.status==='Available').length;
    const roomReserved=detailRoomsBeds.filter((bed)=>bed.status==='Reserved').length;
    const roomMaintenance=detailRoomsBeds.filter((bed)=>bed.status==='Under Maintenance').length;
    const roomInactive=detailRoomsBeds.filter((bed)=>bed.status==='Inactive').length;
    return (
      <div className="owner-room-detail-page">
        <section className="owner-card owner-room-detail-summary"><p className="owner-eyebrow">{activeProp?.name} · {detailFloor?.name}</p><div className="owner-room-identity-row"><span className="owner-room-identity-icon"><DoorOpen/></span><div><h1>Room {detailRoom.roomNumber}</h1><p>{detailFloor?.name} · {detailRoom.sharing} Sharing</p></div><button type="button" onClick={()=>{setRNumber(detailRoom.roomNumber);setRSharing(detailRoom.sharing);setRCapacity(String(detailRoom.capacity));setRIsAc(detailRoom.isAc);setRBath(detailRoom.bathroomType);setRRent(String(detailRoom.monthlyRent));setRDeposit(String(detailRoom.securityDeposit));setRoomModal({mode:'edit',floorId:detailRoom.floorId,room:detailRoom});}}>Edit Room</button></div></section>
        <section className="owner-room-information-card"><h2>Room Information</h2><dl><div><dt>Sharing Type</dt><dd>{detailRoom.sharing} Sharing</dd></div><div><dt>Room Capacity</dt><dd>{detailRoom.capacity} Beds</dd></div><div><dt>Monthly Rent</dt><dd>{formatINR(detailRoom.monthlyRent)} / bed</dd></div><div><dt>Room Type</dt><dd>{detailRoom.isAc?'AC':'Non-AC'}</dd></div><div><dt>Bathroom</dt><dd>{detailRoom.bathroomType}</dd></div><div><dt>Floor</dt><dd>{detailFloor?.name}</dd></div></dl></section>
        <div className="owner-floor-status-grid">
          {[['Occupied',roomOccupied,UserCheck,'occupied'],['Available',roomAvailable,BedSingle,'available'],['Reserved',roomReserved,CalendarClock,'reserved'],['Maintenance',roomMaintenance,Wrench,'maintenance']].map(([label,count,Icon,tone])=>{const IconComponent=Icon as React.ComponentType<{className?:string}>;return <div key={String(label)} className={`owner-floor-status-card owner-floor-status-${tone}`}><span><IconComponent/></span><div><strong>{String(count)}</strong><small>{String(label)}</small></div></div>;})}
        </div>
        {roomInactive>0&&<div className="owner-floor-inactive">Inactive beds <strong>{roomInactive}</strong></div>}
        <section className="owner-card owner-room-beds"><div className="owner-floor-room-heading"><h2>Beds</h2><button type="button" onClick={()=>openAddBedModal(detailRoom)}><Plus/> Add Bed</button></div><div className={`owner-floor-bed-grid owner-floor-bed-grid-${detailRoom.capacity}`}>{detailRoomsBeds.map((bed)=>{const tone=bed.status==='Occupied'?'occupied':bed.status==='Available'?'available':bed.status==='Reserved'?'reserved':bed.status==='Under Maintenance'?'maintenance':'inactive';return <button key={bed.id} type="button" className={`owner-floor-bed owner-floor-bed-${tone}`} onClick={()=>navigate(`/owner/floors-beds/${activeProp?.id}/${detailFloor?.id}/${detailRoom.id}?bedId=${bed.id}`)}><BedSingle/><strong>{bed.bedCode}</strong><span>{bed.status==='Under Maintenance'?'Maintenance':bed.status}</span></button>;})}</div></section>
        <div className="owner-room-detail-actions"><button type="button" onClick={()=>{setRNumber(detailRoom.roomNumber);setRSharing(detailRoom.sharing);setRCapacity(String(detailRoom.capacity));setRIsAc(detailRoom.isAc);setRBath(detailRoom.bathroomType);setRRent(String(detailRoom.monthlyRent));setRDeposit(String(detailRoom.securityDeposit));setRoomModal({mode:'edit',floorId:detailRoom.floorId,room:detailRoom});}}>Edit Room</button><button type="button" onClick={()=>openAddBedModal(detailRoom)}>Add Bed</button></div>
        {roomModal&&<ModalSheet open onClose={()=>setRoomModal(null)} title={`Edit Room ${detailRoom.roomNumber}`} subtitle={activeProp?.name}><form className="space-y-3" onSubmit={(event)=>{event.preventDefault();const result=editRoom(detailRoom.id,{roomNumber:rNumber.trim(),sharing:rSharing,capacity:Math.max(1,Number(rCapacity)||1),isAc:rIsAc,bathroomType:rBath,monthlyRent:Number(rRent)||detailRoom.monthlyRent,securityDeposit:Number(rDeposit)||detailRoom.securityDeposit});setBanner({ok:result.ok,text:result.message});setRoomModal(null);}}><div className="grid grid-cols-2 gap-3"><label className="tenant-field">Room Number<input required value={rNumber} onChange={(event)=>setRNumber(event.target.value)}/></label><label className="tenant-field">Sharing<select value={rSharing} onChange={(event)=>setRSharing(event.target.value as SharingOption)}>{['Single','Double','Triple','Four','Five','Six','Custom'].map((value)=><option key={value}>{value}</option>)}</select></label></div><label className="tenant-field">Capacity<input type="number" min={1} value={rCapacity} onChange={(event)=>setRCapacity(event.target.value)}/></label><div className="grid grid-cols-2 gap-3"><label className="tenant-field">Monthly Rent<input type="number" value={rRent} onChange={(event)=>setRRent(event.target.value)}/></label><label className="tenant-field">Security Deposit<input type="number" value={rDeposit} onChange={(event)=>setRDeposit(event.target.value)}/></label></div><div className="grid grid-cols-2 gap-2"><button type="button" onClick={()=>setRoomModal(null)} className="h-11 rounded-xl border">Cancel</button><button type="submit" className="h-11 rounded-xl bg-[#047857] text-white font-semibold">Save Room</button></div></form></ModalSheet>}
        {bedModalRoomId&&<ModalSheet open onClose={()=>setBedModalRoomId('')} title="Add Bed" subtitle={`Room ${detailRoom.roomNumber}`}><form className="space-y-3" onSubmit={(event)=>{event.preventDefault();if(!bedCode.trim())return;addBedToRoom(detailRoom.id,{bedCode:bedCode.trim(),rentOverride:bedRentOverride.trim()?Number(bedRentOverride):undefined,status:bedInitialStatus});setBedModalRoomId('');setBanner({ok:true,text:`Added bed ${bedCode.trim()}.`});}}><label className="tenant-field">Bed Number<input required value={bedCode} onChange={(event)=>setBedCode(event.target.value)}/></label><label className="tenant-field">Pricing Override (optional)<input type="number" min={0} value={bedRentOverride} onChange={(event)=>setBedRentOverride(event.target.value)} placeholder={String(detailRoom.monthlyRent)}/></label><label className="tenant-field">Initial Status<select value={bedInitialStatus} onChange={(event)=>setBedInitialStatus(event.target.value as BedStatus)}><option value="Available">Available</option><option value="Reserved">Reserved</option><option value="Under Maintenance">Maintenance</option><option value="Inactive">Inactive</option></select></label><div className="grid grid-cols-2 gap-2"><button type="button" onClick={()=>setBedModalRoomId('')} className="h-11 rounded-xl border">Cancel</button><button type="submit" className="h-11 rounded-xl bg-[#047857] text-white font-semibold">Save Bed</button></div></form></ModalSheet>}
      </div>
    );
  }

  if (detailFloor) {
    const floorRooms = propRooms.filter((room) => room.floorId === detailFloor.id);
    const floorBeds = propBeds.filter((bed) => floorRooms.some((room) => room.id === bed.roomId));
    const floorOccupied = floorBeds.filter((bed) => bed.status === 'Occupied').length;
    const floorAvailable = floorBeds.filter((bed) => bed.status === 'Available').length;
    const floorReserved = floorBeds.filter((bed) => bed.status === 'Reserved').length;
    const floorMaintenance = floorBeds.filter((bed) => bed.status === 'Under Maintenance').length;
    const floorInactive = floorBeds.filter((bed) => bed.status === 'Inactive').length;
    const visibleRooms = floorRooms.filter((room) => {
      if (statusFilter === 'ALL') return true;
      return propBeds.some((bed) => bed.roomId === room.id && bed.status === statusFilter);
    });
    return (
      <div className="owner-floor-details-page">
        <section className="owner-floor-property-line"><Building2/><div><strong>{activeProp?.name}</strong><span>{activeProp?.city}</span></div></section>
        <section className="owner-floor-identity"><span className="owner-floor-identity-icon"><Layers/></span><div><h1>{detailFloor.name}</h1><p>{floorRooms.length} rooms · {floorBeds.length} beds</p></div><button type="button" onClick={() => { setFName(detailFloor.name); setFNumber(String(detailFloor.floorNumber)); setFDesc(detailFloor.description || ''); setFOperational(detailFloor.operational); setFloorModal({mode:'edit',floor:detailFloor}); }}>Edit</button></section>
        <div className="owner-floor-status-grid">
          {[
            ['Occupied',floorOccupied,UserCheck,'occupied'],
            ['Available',floorAvailable,BedSingle,'available'],
            ['Reserved',floorReserved,CalendarClock,'reserved'],
            ['Maintenance',floorMaintenance,Wrench,'maintenance'],
          ].map(([label,count,Icon,tone])=>{
            const IconComponent=Icon as React.ComponentType<{className?:string}>;
            return <div key={String(label)} className={`owner-floor-status-card owner-floor-status-${tone}`}><span><IconComponent/></span><div><strong>{String(count)}</strong><small>{String(label)}</small></div></div>;
          })}
        </div>
        {floorInactive>0&&<div className="owner-floor-inactive">Inactive beds <strong>{floorInactive}</strong></div>}
        <div className="owner-floor-room-heading"><h2>Rooms</h2><button type="button" onClick={() => { setRNumber(`${detailFloor.floorNumber}0${floorRooms.length+1}`); setRSharing('Double'); setRCapacity('2'); setRIsAc(true); setRBath('Attached'); setRRent(String(activeProp?.defaultRent||12000)); setRDeposit(String(activeProp?.defaultDeposit||24000)); setRoomModal({mode:'add',floorId:detailFloor.id}); }}><Plus/> Add Room</button></div>
        <div className="owner-floor-filter-row">
          {(['ALL','Available','Occupied','Reserved','Under Maintenance'] as const).map((filter)=><button key={filter} type="button" onClick={()=>setStatusFilter(filter)} className={statusFilter===filter?'active':''}>{filter==='ALL'?'All':filter==='Under Maintenance'?'Maintenance':filter}</button>)}
        </div>
        <div className="owner-floor-room-list">
          {visibleRooms.length===0?<div className="owner-inventory-empty"><DoorOpen/><h3>{floorRooms.length?'No rooms match this filter':'Add your first room'}</h3>{floorRooms.length===0&&<button type="button" onClick={() => setRoomModal({mode:'add',floorId:detailFloor.id})}><Plus/> Add Room</button>}</div>:visibleRooms.map((room)=>{
            const roomBeds=propBeds.filter((bed)=>bed.roomId===room.id);
            const available=roomBeds.filter((bed)=>bed.status==='Available').length;
            const rentValues=roomBeds.map((bed)=>bed.rentOverride||room.monthlyRent);
            const minRent=rentValues.length?Math.min(...rentValues):room.monthlyRent;
            const maxRent=rentValues.length?Math.max(...rentValues):room.monthlyRent;
            return <article key={room.id} className="owner-floor-room-card">
              <button type="button" className="owner-floor-room-heading" onClick={()=>navigate(`/owner/floors-beds/${activeProp?.id}/${detailFloor.id}/${room.id}`)}><span><strong>Room {room.roomNumber}</strong><small>{room.sharing} Sharing · {room.isAc?'AC':'Non-AC'}</small></span><ChevronRight/></button>
              <div className={`owner-floor-bed-grid owner-floor-bed-grid-${room.capacity}`}>{roomBeds.map((bed)=>{
                const tone=bed.status==='Occupied'?'occupied':bed.status==='Available'?'available':bed.status==='Reserved'?'reserved':bed.status==='Under Maintenance'?'maintenance':'inactive';
                return <button key={bed.id} type="button" className={`owner-floor-bed owner-floor-bed-${tone}`} onClick={()=>navigate(`/owner/floors-beds/${activeProp?.id}/${detailFloor.id}/${room.id}?bedId=${bed.id}`)}><BedSingle/><strong>{bed.bedCode}</strong><span>{bed.status==='Under Maintenance'?'Maintenance':bed.status}</span></button>;
              })}</div>
              <div className="owner-floor-room-footer"><strong>{minRent===maxRent?formatINR(minRent):`${formatINR(minRent)}–${formatINR(maxRent)}`} <span>/ bed</span></strong><span>{available>0?`${available} available`:available===0?'Full':'No beds available'}</span></div>
            </article>;
          })}
        </div>
        {floorModal&&<ModalSheet open onClose={()=>setFloorModal(null)} title={floorModal.mode==='edit'?'Edit Floor':'Add Floor'} subtitle={activeProp?.name}><form className="space-y-3" onSubmit={(event)=>{event.preventDefault();if(!fName.trim())return;const duplicateNumber=propFloors.some((floor)=>floor.id!==floorModal.floor?.id&&floor.floorNumber===Number(fNumber));const duplicateName=propFloors.some((floor)=>floor.id!==floorModal.floor?.id&&floor.name.trim().toLowerCase()===fName.trim().toLowerCase());if(duplicateNumber||duplicateName){setBanner({ok:false,text:'A floor with this name or number already exists.'});return;}if(floorModal.mode==='edit'&&floorModal.floor){editFloor(floorModal.floor.id,{name:fName.trim(),floorNumber:Number(fNumber)||0,description:fDesc.trim(),operational:fOperational});}else{addFloor({propertyId:activeProp!.id,name:fName.trim(),floorNumber:Number(fNumber)||0,description:fDesc.trim(),operational:fOperational});}setFloorModal(null);}}><label className="tenant-field">Floor Name<input required value={fName} onChange={(event)=>setFName(event.target.value)}/></label><label className="tenant-field">Floor Number<input type="number" value={fNumber} onChange={(event)=>setFNumber(event.target.value)}/></label><label className="tenant-field">Description<input value={fDesc} onChange={(event)=>setFDesc(event.target.value)}/></label><label className="flex items-center gap-2"><input type="checkbox" checked={fOperational} onChange={(event)=>setFOperational(event.target.checked)}/> Floor operational</label><div className="grid grid-cols-2 gap-2"><button type="button" onClick={()=>setFloorModal(null)} className="h-11 rounded-xl border">Cancel</button><button type="submit" className="h-11 rounded-xl bg-[#047857] text-white font-semibold">Save Floor</button></div></form></ModalSheet>}
        {roomModal&&<ModalSheet open onClose={()=>setRoomModal(null)} title={roomModal.mode==='edit'?`Edit Room ${roomModal.room?.roomNumber}`:'Add Room'} subtitle={detailFloor.name}>
          <form className="space-y-3" onSubmit={(event)=>{event.preventDefault();const cap=Math.max(1,Number(rCapacity)||1);if(roomModal.mode==='add'){const duplicate=propRooms.some((room)=>room.floorId===roomModal.floorId&&room.roomNumber.trim().toLowerCase()===rNumber.trim().toLowerCase());if(duplicate){setBanner({ok:false,text:'A room with this number already exists.'});return;}addRoom({propertyId:activeProp!.id,floorId:roomModal.floorId,roomNumber:rNumber.trim(),sharing:rSharing,capacity:cap,isAc:rIsAc,bathroomType:rBath,geyserAvailable:true,monthlyRent:Number(rRent)||10000,securityDeposit:Number(rDeposit)||20000,amenities:['Wardrobe','Study Table'],imageUrl:rSharing==='Single'?IMG_SINGLE:IMG_DOUBLE,available:true});}else if(roomModal.room){editRoom(roomModal.room.id,{roomNumber:rNumber.trim(),sharing:rSharing,capacity:cap,isAc:rIsAc,bathroomType:rBath,monthlyRent:Number(rRent)||roomModal.room.monthlyRent,securityDeposit:Number(rDeposit)||roomModal.room.securityDeposit});}setRoomModal(null);}}>
            <div className="grid grid-cols-2 gap-3"><label className="tenant-field">Room Number<input required value={rNumber} onChange={(event)=>setRNumber(event.target.value)}/></label><label className="tenant-field">Sharing<select value={rSharing} onChange={(event)=>{const sharing=event.target.value as SharingOption;setRSharing(sharing);const map={Single:1,Double:2,Triple:3,Four:4,Five:5,Six:6,Custom:Number(rCapacity)||2};setRCapacity(String(map[sharing]));}}>{['Single','Double','Triple','Four','Five','Six','Custom'].map((sharing)=><option key={sharing}>{sharing}</option>)}</select></label></div>
            <label className="tenant-field">Bed Capacity<input type="number" min={1} value={rCapacity} onChange={(event)=>setRCapacity(event.target.value)}/></label>
            <div className="grid grid-cols-2 gap-3"><label className="tenant-field">Monthly Rent<input type="number" value={rRent} onChange={(event)=>setRRent(event.target.value)}/></label><label className="tenant-field">Security Deposit<input type="number" value={rDeposit} onChange={(event)=>setRDeposit(event.target.value)}/></label></div>
            <div className="grid grid-cols-2 gap-3"><label className="tenant-field">Room Type<select value={rIsAc?'AC':'Non-AC'} onChange={(event)=>setRIsAc(event.target.value==='AC')}><option>AC</option><option>Non-AC</option></select></label><label className="tenant-field">Bathroom<select value={rBath} onChange={(event)=>setRBath(event.target.value as typeof rBath)}><option>Attached</option><option>Shared</option><option>Common Floor</option></select></label></div>
            <div className="grid grid-cols-2 gap-2"><button type="button" onClick={()=>setRoomModal(null)} className="h-11 rounded-xl border">Cancel</button><button type="submit" className="h-11 rounded-xl bg-[#047857] text-white font-semibold">Save Room</button></div>
          </form>
        </ModalSheet>}
      </div>
    );
  }

  const activeSearchOrFilter =
    roomSearch.trim() !== '' ||
    statusFilter !== 'ALL' ||
    floorFilter !== 'ALL' ||
    sharingFilter !== 'ALL' ||
    roomTypeFilter !== 'ALL' ||
    bathroomFilter !== 'ALL' ||
    rentMin !== '' ||
    rentMax !== '';

  const advancedFilterCount =
    (floorFilter !== 'ALL' ? 1 : 0) +
    (statusFilter !== 'ALL' ? 1 : 0) +
    (sharingFilter !== 'ALL' ? 1 : 0) +
    (roomTypeFilter !== 'ALL' ? 1 : 0) +
    (bathroomFilter !== 'ALL' ? 1 : 0) +
    (rentMin !== '' || rentMax !== '' ? 1 : 0);

  const filteredRooms = (() => {
    const query = roomSearch.trim().toLowerCase();
    return propRooms.filter((room) => {
      const floor = propFloors.find((item) => item.id === room.floorId);
      const roomBeds = propBeds.filter((bed) => bed.roomId === room.id);
      const tenantNames = roomBeds
        .map((bed) => stays.find((stay) => stay.bedId === bed.id && stay.status === 'Active')?.tenantName || '')
        .join(' ');
      if (floorFilter !== 'ALL' && room.floorId !== floorFilter) return false;
      if (sharingFilter !== 'ALL' && room.sharing !== sharingFilter) return false;
      if (roomTypeFilter !== 'ALL' && (roomTypeFilter === 'AC') !== room.isAc) return false;
      if (bathroomFilter !== 'ALL' && room.bathroomType !== bathroomFilter) return false;
      if (rentMin && room.monthlyRent < Number(rentMin)) return false;
      if (rentMax && room.monthlyRent > Number(rentMax)) return false;
      if (statusFilter !== 'ALL' && !roomBeds.some((bed) => bed.status === statusFilter)) return false;
      if (query) {
        const searchable = [
          room.roomNumber,
          room.roomName || '',
          floor?.name || '',
          room.sharing,
          tenantNames,
          ...roomBeds.map((bed) => bed.bedCode),
        ].join(' ').toLowerCase();
        if (!searchable.includes(query)) return false;
      }
      return true;
    });
  })();

  return (
    <div className="space-y-5">
      <div className="flex flex-col sm:flex-row sm:items-center justify-between gap-3">
        <div>
          <h1 className="text-xl font-bold font-display">Floors &amp; Beds</h1>
          <p className="text-xs text-[#64748B] dark:text-[#9CA3AF] mt-0.5">
            Manage your floors, rooms and bed availability in one place.
          </p>
        </div>

        <div className="flex flex-wrap items-center gap-2">
          <div className="owner-inventory-property-selector">
            <Building2/>
            <span><select value={activeProp?.id || ''} onChange={(e)=>{setOwnerSelectedPropertyId(e.target.value);setSearchParams({propertyId:e.target.value});}} aria-label="Select property">{ownerProps.map((p)=><option key={p.id} value={p.id}>{p.name}</option>)}</select><small>{activeProp?.locality||activeProp?.city}</small></span>
            <ChevronDown/>
          </div>
          {unlocked && (
            <>
              <ActionBtn
                kind="transfer"
                label="Transfer Tenant"
                onClick={() => {
                  if (activeStays[0]) openTransferForStay(activeStays[0]);
                }}
                disabled={activeStays.length === 0}
              />
              <ActionBtn
                kind="add"
                label="Add Floor"
                onClick={() => {
                  setFName(`Floor ${propFloors.length}`);
                  setFNumber(String(propFloors.length));
                  setFDesc('');
                  setFOperational(true);
                  setFloorModal({ mode: 'add' });
                }}
              />
            </>
          )}
        </div>
      </div>

      {banner && (
        <div
          className={`p-3 rounded-xl border text-xs flex items-center justify-between ${
            banner.ok
              ? 'border-[#059669]/30 bg-[#059669]/10 text-[#059669] dark:text-[#34D399]'
              : 'border-[#DC2626]/30 bg-[#DC2626]/10 text-[#DC2626] dark:text-[#F87171]'
          }`}
        >
          <span>{banner.text}</span>
          <button type="button" onClick={() => setBanner(null)} className="font-semibold underline">
            Dismiss
          </button>
        </div>
      )}

      <section className="owner-inventory-total-card">
        <div><span>Total Beds</span><strong>{propBeds.length}</strong></div>
        <BedDouble />
        <footer><span>{propFloors.length} Floors</span><span>{propRooms.length} Rooms</span></footer>
      </section>
      <div className="owner-inventory-status-grid">
        {[
          ['Occupied',occupiedCount,UserCheck,'occupied','Occupied'],
          ['Available',availableCount,BedSingle,'available','Available'],
          ['Reserved',reservedCount,CalendarClock,'reserved','Reserved'],
          ['Maintenance',maintenanceCount,Wrench,'maintenance','Under Maintenance'],
        ].map(([label,count,Icon,tone,status])=>{
          const IconComponent=Icon as React.ComponentType<{className?:string}>;
          const isSelected = statusFilter === status;
          return <button
            type="button"
            key={String(label)}
            aria-pressed={isSelected}
            onClick={() => setStatusFilter(isSelected ? 'ALL' : (status as BedStatus))}
            className={`owner-inventory-status-card owner-inventory-status-${tone}${isSelected ? ' owner-inventory-status-selected' : ''}`}
          ><span><IconComponent/></span><strong>{String(count)}</strong><small>{String(label)}</small></button>;
        })}
      </div>

      {unlocked && (
        <div className="owner-inventory-search-tools">
          <div className="owner-inventory-search-row">
            <label className="owner-inventory-search">
              <Search />
              <input
                value={roomSearch}
                onChange={(event) => setRoomSearch(event.target.value)}
                placeholder="Search room, bed or tenant..."
                aria-label="Search room, bed or tenant"
              />
              {roomSearch && (
                <button type="button" aria-label="Clear search" onClick={() => setRoomSearch('')}>
                  <X />
                </button>
              )}
            </label>
            <button
              type="button"
              className="owner-inventory-filter-button"
              onClick={() => {
                setDraftFilters({
                  floor: floorFilter,
                  status: statusFilter,
                  sharing: sharingFilter,
                  roomType: roomTypeFilter,
                  bathroom: bathroomFilter,
                  rentMin,
                  rentMax,
                });
                setFilterModalOpen(true);
              }}
            >
              <SlidersHorizontal />
              <span>Filter</span>
              {advancedFilterCount > 0 && <b>{advancedFilterCount}</b>}
            </button>
          </div>
          {(activeSearchOrFilter) && (
            <div className="owner-inventory-active-row">
              <div className="owner-inventory-chips">
                {roomSearch && <button type="button" onClick={() => setRoomSearch('')}>Search: {roomSearch} <X /></button>}
                {statusFilter !== 'ALL' && <button type="button" onClick={() => setStatusFilter('ALL')}>{statusFilter === 'Under Maintenance' ? 'Maintenance' : statusFilter} <X /></button>}
                {floorFilter !== 'ALL' && <button type="button" onClick={() => setFloorFilter('ALL')}>{propFloors.find((floor) => floor.id === floorFilter)?.name || 'Floor'} <X /></button>}
                {sharingFilter !== 'ALL' && <button type="button" onClick={() => setSharingFilter('ALL')}>{sharingFilter} sharing <X /></button>}
                {roomTypeFilter !== 'ALL' && <button type="button" onClick={() => setRoomTypeFilter('ALL')}>{roomTypeFilter} <X /></button>}
                {bathroomFilter !== 'ALL' && <button type="button" onClick={() => setBathroomFilter('ALL')}>{bathroomFilter} <X /></button>}
              </div>
              <span className="owner-inventory-results-count">{filteredRooms.length} room{filteredRooms.length === 1 ? '' : 's'} found</span>
              <button
                type="button"
                className="owner-inventory-clear"
                onClick={() => {
                  setRoomSearch('');
                  setStatusFilter('ALL');
                  setFloorFilter('ALL');
                  setSharingFilter('ALL');
                  setRoomTypeFilter('ALL');
                  setBathroomFilter('ALL');
                  setRentMin('');
                  setRentMax('');
                }}
              >
                Clear filters
              </button>
            </div>
          )}
        </div>
      )}

      {!unlocked ? (
        <div className="rounded-2xl border border-[#E2E8F0] dark:border-[#374151] bg-white dark:bg-[#111827] p-6 text-xs space-y-2">
          <div className="flex items-center gap-2 font-semibold text-sm">
            <Lock className="w-4 h-4 text-[#D97706]" />
            <span>Inventory Locked Until Property Approval &amp; GPS Verification</span>
          </div>
          <p className="text-[#64748B] dark:text-[#9CA3AF]">
            {activeProp?.name} currently has approval status &quot;{activeProp?.approvalStatus.replace(/_/g, ' ')}&quot; and location status &quot;{activeProp?.locationVerificationStatus.replace(/_/g, ' ')}&quot;. Floors, rooms, and beds unlock once approved.
          </p>
        </div>
      ) : (
        <div className={`space-y-3 owner-vacancy-page-content${activeSearchOrFilter ? ' owner-inventory-filtered-active' : ''}`}>
          {activeSearchOrFilter && (
            <section className="owner-inventory-filtered-results">
              <div className="owner-floor-room-heading"><h2>Matching rooms</h2><span>{filteredRooms.length} found</span></div>
              {filteredRooms.length === 0 ? (
                <div className="owner-inventory-empty">
                  <Search />
                  <h3>No matching results</h3>
                  <p>Try clearing filters or changing your search.</p>
                  <button type="button" onClick={() => {
                    setRoomSearch(''); setStatusFilter('ALL'); setFloorFilter('ALL'); setSharingFilter('ALL');
                    setRoomTypeFilter('ALL'); setBathroomFilter('ALL'); setRentMin(''); setRentMax('');
                  }}>Clear search and filters</button>
                </div>
              ) : (
                <div className="owner-inventory-filtered-floors">
                  {propFloors.map((floor) => {
                    const floorRooms = filteredRooms.filter((room) => room.floorId === floor.id);
                    if (floorRooms.length === 0) return null;
                    return (
                      <section key={floor.id} className="owner-inventory-filtered-floor">
                        <h3><Layers /> {floor.name}</h3>
                        <div className="owner-mobile-room-list">
                          {floorRooms.map((room) => {
                            const roomBeds = propBeds.filter((bed) => bed.roomId === room.id);
                            return (
                              <article className="owner-mobile-room-card" key={room.id}>
                                <button type="button" className="owner-mobile-room-heading" onClick={() => navigate(`/owner/floors-beds/${activeProp?.id}/${floor.id}/${room.id}`)}>
                                  <span><strong>Room {room.roomNumber}</strong><small>{room.sharing} Sharing · {room.isAc ? 'AC' : 'Non-AC'} · {room.bathroomType}</small></span><ChevronRight />
                                </button>
                                <div className={`owner-floor-bed-grid owner-floor-bed-grid-${room.capacity}`}>
                                  {roomBeds.map((bed) => {
                                    const stay = stays.find((item) => item.bedId === bed.id && item.status === 'Active');
                                    const tone = bed.status === 'Occupied' ? 'occupied' : bed.status === 'Available' ? 'available' : bed.status === 'Reserved' ? 'reserved' : bed.status === 'Under Maintenance' ? 'maintenance' : 'inactive';
                                    const matchingBed = statusFilter !== 'ALL' && bed.status === statusFilter;
                                    return (
                                      <button key={bed.id} type="button" className={`owner-floor-bed owner-floor-bed-${tone}${matchingBed ? ' owner-floor-bed-match' : ''}`} onClick={() => navigate(`/owner/floors-beds/${activeProp?.id}/${floor.id}/${room.id}?bedId=${bed.id}`)}>
                                        <BedSingle /><strong>{bed.bedCode}</strong><span>{bed.status === 'Under Maintenance' ? 'Maintenance' : bed.status}</span>
                                        {stay && <small>{stay.tenantName}</small>}
                                      </button>
                                    );
                                  })}
                                </div>
                                <div className="owner-mobile-room-footer"><strong>{formatINR(room.monthlyRent)} <small>/ bed</small></strong><small>{roomBeds.filter((bed) => bed.status === 'Available').length} available</small></div>
                              </article>
                            );
                          })}
                        </div>
                      </section>
                    );
                  })}
                </div>
              )}
            </section>
          )}
          <div className="owner-floor-section-heading"><h2>Floors</h2><button type="button" onClick={() => { setFName(`Floor ${propFloors.length}`); setFNumber(String(propFloors.length)); setFDesc(''); setFOperational(true); setFloorModal({mode:'add'}); }}><Plus/> Add Floor</button></div>
          {propFloors.length===0?<div className="owner-inventory-empty"><Layers/><h3>Add your first floor</h3><p>Create a floor to begin adding rooms and beds.</p></div>:<div className="owner-floor-card-list">{propFloors.map((floor)=>{
            const floorRooms=propRooms.filter((room)=>room.floorId===floor.id);
            const floorBeds=propBeds.filter((bed)=>floorRooms.some((room)=>room.id===bed.roomId));
            const occupied=floorBeds.filter((bed)=>bed.status==='Occupied').length;
            const available=floorBeds.filter((bed)=>bed.status==='Available').length;
            const reserved=floorBeds.filter((bed)=>bed.status==='Reserved').length;
            const maintenance=floorBeds.filter((bed)=>bed.status==='Under Maintenance').length;
            const inactive=floorBeds.filter((bed)=>bed.status==='Inactive').length;
            return <button type="button" key={floor.id} className="owner-floor-card" onClick={()=>navigate(`/owner/floors-beds/${activeProp?.id}/${floor.id}`)}>
              <span className="owner-floor-card-row"><span className="owner-floor-card-icon"><Layers/></span><span className="owner-floor-card-copy"><strong>{floor.name}</strong><small>{floorRooms.length} rooms · {floorBeds.length} beds</small></span><ChevronRight/></span>
              <span className="owner-floor-card-statuses"><b>{occupied} occupied</b><b>{available} available</b>{reserved>0&&<b>{reserved} reserved</b>}{maintenance>0&&<b>{maintenance} maintenance</b>}{inactive>0&&<b>{inactive} inactive</b>}</span>
              <span className="owner-floor-card-progress">{floorBeds.length>0&&<>{<span style={{width:`${occupied/floorBeds.length*100}%`,background:'#059669'}}/>}<span style={{width:`${available/floorBeds.length*100}%`,background:'#60A5FA'}}/><span style={{width:`${reserved/floorBeds.length*100}%`,background:'#F59E0B'}}/><span style={{width:`${maintenance/floorBeds.length*100}%`,background:'#DC2626'}}/><span style={{width:`${inactive/floorBeds.length*100}%`,background:'#94A3B8'}}/></>}</span>
            </button>;
          })}</div>}
          {/* Quick Bed Filter */}
          <div className="owner-old-inventory-layout flex flex-col md:flex-row md:items-center justify-between gap-2 text-xs">
            <div className="flex flex-wrap items-center gap-1.5">
              {(['ALL', 'Available', 'Occupied', 'Reserved', 'Under Maintenance', 'Inactive'] as const).map((f) => (
                <button
                  key={f}
                  type="button"
                  onClick={() => setStatusFilter(f)}
                  className={`px-3 py-1.5 rounded-lg font-medium border ${
                    statusFilter === f
                      ? 'bg-[#047857] text-white border-[#047857] dark:bg-[#34D399] dark:text-[#0B1220]'
                      : 'border-[#E2E8F0] dark:border-[#374151] bg-white dark:bg-[#111827] text-[#64748B]'
                  }`}
                >
                  {f === 'ALL' ? 'All Rooms' : `${f} Only`}
                </button>
              ))}
            </div>
            <div className="flex flex-wrap items-center gap-2">
              <input
                value={roomSearch}
                onChange={(event) => setRoomSearch(event.target.value)}
                placeholder="Search room number..."
                aria-label="Search room number"
                className="h-9 min-w-[170px] flex-1 rounded-lg border border-[#E2E8F0] bg-white px-3 dark:border-[#374151] dark:bg-[#111827]"
              />
              <select
                value={sharingFilter}
                onChange={(event) => setSharingFilter(event.target.value as 'ALL' | SharingOption)}
                aria-label="Filter by sharing type"
                className="h-9 rounded-lg border border-[#E2E8F0] bg-white px-3 dark:border-[#374151] dark:bg-[#111827]"
              >
                <option value="ALL">All Sharing Types</option>
                {Array.from(new Set(propRooms.map((room) => room.sharing))).map((sharing) => (
                  <option key={sharing} value={sharing}>{sharing} Sharing</option>
                ))}
              </select>
            </div>
            <button
              type="button"
              onClick={() => {
                const nextState: Record<string, boolean> = {};
                propFloors.forEach((f) => {
                  nextState[f.id] = true;
                });
                setExpandedFloorIds(nextState);
              }}
              className="text-[#047857] dark:text-[#34D399] font-medium"
            >
              Expand All Floors
            </button>
          </div>

          {propFloors.map((fl) => {
            const flRooms = propRooms.filter((r) => {
              if (r.floorId !== fl.id) return false;
              if (sharingFilter !== 'ALL' && r.sharing !== sharingFilter) return false;
              if (roomSearch.trim()) {
                const query = roomSearch.trim().toLowerCase();
                if (!r.roomNumber.toLowerCase().includes(query) && !(r.roomName || '').toLowerCase().includes(query))
                  return false;
              }
              if (statusFilter === 'ALL') return true;
              const rBeds = propBeds.filter((b) => b.roomId === r.id);
              return rBeds.some((b) => b.status === statusFilter);
            });
            const flBeds = propBeds.filter((b) => flRooms.some((r) => r.id === b.roomId));
            const flAvail = flBeds.filter((b) => b.status === 'Available').length;
            const isOpen = expandedFloorIds[fl.id] ?? true;

            return (
              <div
                key={fl.id}
                className="owner-old-floor-layout rounded-2xl border border-[#E2E8F0] dark:border-[#374151] bg-white dark:bg-[#111827] overflow-hidden"
              >
                {/* Floor Header */}
                <div className="px-4 py-3 bg-[#F8FAFC] dark:bg-[#1F2937]/40 flex flex-wrap items-center justify-between gap-2 text-xs">
                  <button
                    type="button"
                    onClick={() => setExpandedFloorIds((p) => ({ ...p, [fl.id]: !isOpen }))}
                    className="flex items-center gap-2 text-left font-semibold text-sm"
                  >
                    {isOpen ? <ChevronDown className="w-4 h-4" /> : <ChevronRight className="w-4 h-4" />}
                    <span>{fl.name}</span>
                    <span className="text-xs font-normal text-[#64748B] dark:text-[#9CA3AF] font-mono-num">
                      · {flRooms.length} rooms · {flAvail}/{flBeds.length} available
                    </span>
                    {!fl.operational && <StatusText status="Inactive" />}
                  </button>

                  <div className="flex flex-wrap items-center gap-1.5">
                    <ActionBtn
                      kind="edit"
                      label="Edit Floor"
                      onClick={() => {
                        setFName(fl.name);
                        setFNumber(String(fl.floorNumber));
                        setFDesc(fl.description || '');
                        setFOperational(fl.operational);
                        setFloorModal({ mode: 'edit', floor: fl });
                      }}
                    />
                    <ActionBtn
                      kind="delete"
                      label={flRooms.length > 0 ? (fl.operational ? 'Deactivate' : 'Activate') : 'Delete'}
                      onClick={() => {
                        const res = deleteOrDeactivateFloor(fl.id);
                        setBanner({ ok: res.ok, text: res.message });
                      }}
                    />
                    <ActionBtn
                      kind="add"
                      label="Add Room"
                      onClick={() => {
                        setRNumber(`${fl.floorNumber}0${flRooms.length + 1}`);
                        setRSharing('Double');
                        setRCapacity('2');
                        setRIsAc(true);
                        setRBath('Attached');
                        setRRent(String(activeProp?.defaultRent || 12000));
                        setRDeposit(String(activeProp?.defaultDeposit || 24000));
                        setRoomModal({ mode: 'add', floorId: fl.id });
                      }}
                    />
                  </div>
                </div>

                {/* Rooms Table Inside Floor */}
                {isOpen && (
                  <div className="p-4 overflow-x-auto">
                    {flRooms.length === 0 ? (
                      <div className="text-xs text-[#64748B] py-4 text-center">
                        No rooms match on this floor. Click &quot;Add Room&quot; to create rooms and auto-generate beds.
                      </div>
                    ) : (
                      <>
                      <div className="owner-mobile-room-list">
                        {flRooms.map((rm)=>{
                          const rmBeds=beds.filter((b)=>b.roomId===rm.id);
                          const rOcc=rmBeds.filter((b)=>b.status==='Occupied').length;
                          const rAvail=rmBeds.filter((b)=>b.status==='Available').length;
                          const rRes=rmBeds.filter((b)=>b.status==='Reserved').length;
                          const rMaint=rmBeds.filter((b)=>b.status==='Under Maintenance').length;
                          return <article className="owner-mobile-room-card" key={rm.id}>
                            <button type="button" className="owner-mobile-room-heading" onClick={()=>navigate(`/owner/floors-beds/${activeProp?.id}/${fl.id}/${rm.id}`)}>
                              <span><strong>Room {rm.roomNumber}</strong><small>{rm.sharing} Sharing · {rm.isAc?'AC':'Non-AC'}</small></span><ChevronRight/>
                            </button>
                            <div className="owner-mobile-bed-grid">
                              {rmBeds.map((bed)=>{
                                const tone=bed.status==='Occupied'?'occupied':bed.status==='Available'?'available':bed.status==='Reserved'?'reserved':bed.status==='Under Maintenance'?'maintenance':'inactive';
                                return <button key={bed.id} type="button" className={`owner-mobile-bed owner-mobile-bed-${tone}`} onClick={()=>navigate(`/owner/floors-beds/${activeProp?.id}/${fl.id}/${rm.id}?bedId=${bed.id}`)}>
                                  <BedDouble/><strong>{bed.bedCode}</strong><span>{bed.status==='Under Maintenance'?'Maintenance':bed.status}</span>
                                </button>;
                              })}
                            </div>
                            <div className="owner-mobile-room-footer"><span>{formatINR(rm.monthlyRent)} / bed</span><small>{rOcc} occupied · {rAvail} available · {rRes} reserved{rMaint?` · ${rMaint} maintenance`:''}</small></div>
                          </article>;
                        })}
                      </div>
                      <table className="owner-desktop-room-table w-full text-xs text-left border-collapse">
                        <thead>
                          <tr className="border-b border-[#E2E8F0] dark:border-[#374151] text-[#64748B] dark:text-[#9CA3AF]">
                            <th className="py-2 pr-3 font-medium">Room #</th>
                            <th className="py-2 pr-3 font-medium">Sharing</th>
                            <th className="py-2 pr-3 font-medium font-mono-num">Total</th>
                            <th className="py-2 pr-3 font-medium font-mono-num">Occ</th>
                            <th className="py-2 pr-3 font-medium font-mono-num">Avail</th>
                            <th className="py-2 pr-3 font-medium font-mono-num">Res</th>
                            <th className="py-2 pr-3 font-medium">AC &amp; Bath</th>
                            <th className="py-2 pr-3 font-medium font-mono-num">Monthly Rent</th>
                            <th className="py-2 pr-3 font-medium">Status</th>
                            <th className="py-2 font-medium text-right">Actions</th>
                          </tr>
                        </thead>
                        <tbody className="divide-y divide-[#E2E8F0] dark:divide-[#374151]">
                          {flRooms.map((rm) => {
                            const rmBeds = beds.filter((b) => b.roomId === rm.id);
                            const rOcc = rmBeds.filter((b) => b.status === 'Occupied').length;
                            const rAvail = rmBeds.filter((b) => b.status === 'Available').length;
                            const rRes = rmBeds.filter((b) => b.status === 'Reserved').length;
                            const bedsExpanded = expandedRoomIds[rm.id] ?? true;

                            return (
                              <React.Fragment key={rm.id}>
                                <tr className="hover:bg-[#F8FAFC] dark:hover:bg-[#1F2937]/30">
                                  <td className="py-2.5 pr-3 font-semibold font-mono-num">
                                    Room {rm.roomNumber}
                                  </td>
                                  <td className="py-2.5 pr-3">{rm.sharing}</td>
                                  <td className="py-2.5 pr-3 font-mono-num">{rmBeds.length}</td>
                                  <td className="py-2.5 pr-3 font-mono-num text-[#2563EB] dark:text-[#60A5FA]">{rOcc}</td>
                                  <td className="py-2.5 pr-3 font-mono-num text-[#059669] dark:text-[#34D399] font-semibold">{rAvail}</td>
                                  <td className="py-2.5 pr-3 font-mono-num">{rRes}</td>
                                  <td className="py-2.5 pr-3 whitespace-nowrap">
                                    {rm.isAc ? 'AC' : 'Non-AC'} · {rm.bathroomType}
                                  </td>
                                  <td className="py-2.5 pr-3 font-mono-num font-semibold">
                                    {formatINR(rm.monthlyRent)}
                                  </td>
                                  <td className="py-2.5 pr-3">
                                    <StatusText status={rm.available ? (rAvail > 0 ? 'Available' : 'Occupied') : 'Inactive'} />
                                  </td>
                                  <td className="py-2.5 text-right">
                                    <div className="flex flex-wrap items-center justify-end gap-1.5">
                                      <ActionBtn
                                        kind="view"
                                        label={bedsExpanded ? 'Hide Beds' : 'Expand Beds'}
                                        onClick={() =>
                                          setExpandedRoomIds((p) => ({ ...p, [rm.id]: !bedsExpanded }))
                                        }
                                      />
                                      <ActionBtn
                                        kind="edit"
                                        onClick={() => {
                                          setRNumber(rm.roomNumber);
                                          setRSharing(rm.sharing);
                                          setRCapacity(String(rm.capacity));
                                          setRIsAc(rm.isAc);
                                          setRBath(rm.bathroomType);
                                          setRRent(String(rm.monthlyRent));
                                          setRDeposit(String(rm.securityDeposit));
                                          setRoomModal({ mode: 'edit', floorId: rm.floorId, room: rm });
                                        }}
                                      />
                                      <ActionBtn
                                        kind="add"
                                        label="Bed"
                                        onClick={() => addBedToRoom(rm.id)}
                                      />
                                      <ActionBtn
                                        kind="delete"
                                        label={rOcc > 0 ? 'Delete' : 'Remove'}
                                        onClick={() => {
                                          const res = deleteOrDeactivateRoom(rm.id);
                                          setBanner({ ok: res.ok, text: res.message });
                                        }}
                                      />
                                    </div>
                                  </td>
                                </tr>

                                {bedsExpanded && (
                                  <tr>
                                    <td colSpan={10} className="pb-3 pt-1 pl-4 bg-[#F8FAFC]/70 dark:bg-[#0B1220]/30">
                                      <div className="rounded-xl border border-[#E2E8F0] dark:border-[#374151] bg-white dark:bg-[#111827] overflow-x-auto">
                                        <table className="w-full text-[11px] text-left">
                                          <thead>
                                            <tr className="border-b border-[#E2E8F0] dark:border-[#374151] text-[#64748B] dark:text-[#9CA3AF]">
                                              <th className="py-1.5 px-3 font-medium">Bed</th>
                                              <th className="py-1.5 px-3 font-medium">Status</th>
                                              <th className="py-1.5 px-3 font-medium">Tenant Name</th>
                                              <th className="py-1.5 px-3 font-medium">Mobile</th>
                                              <th className="py-1.5 px-3 font-medium">Joined Date</th>
                                              <th className="py-1.5 px-3 font-medium font-mono-num">Rent</th>
                                              <th className="py-1.5 px-3 font-medium text-right">Actions</th>
                                            </tr>
                                          </thead>
                                          <tbody className="divide-y divide-[#E2E8F0] dark:divide-[#374151]">
                                            {rmBeds.map((b) => {
                                              const occStay = stays.find(
                                                (s) => s.bedId === b.id && s.status === 'Active'
                                              );
                                              return (
                                                <tr key={b.id}>
                                                  <td className="py-2 px-3 font-mono-num font-semibold flex items-center gap-1.5">
                                                    <BedDouble className="w-3.5 h-3.5 text-[#047857] dark:text-[#34D399]" />
                                                    <span>{b.bedCode}</span>
                                                  </td>
                                                  <td className="py-2 px-3">
                                                    <StatusText status={b.status} />
                                                  </td>
                                                  <td className="py-2 px-3 font-medium">
                                                    {occStay ? occStay.tenantName : '—'}
                                                  </td>
                                                  <td className="py-2 px-3 font-mono-num text-[#64748B]">
                                                    {occStay ? occStay.tenantMobile : '—'}
                                                  </td>
                                                  <td className="py-2 px-3 font-mono-num text-[#64748B]">
                                                    {occStay ? occStay.joiningDate : '—'}
                                                  </td>
                                                  <td className="py-2 px-3 font-mono-num">
                                                    {formatINR(occStay ? occStay.monthlyRent : b.rentOverride || rm.monthlyRent)}
                                                  </td>
                                                  <td className="py-2 px-3 text-right">
                                                    <div className="flex flex-wrap items-center justify-end gap-1.5">
                                                      {occStay ? (
                                                        <>
                                                          <ActionBtn
                                                            kind="view"
                                                            label="View Tenant"
                                                            onClick={() =>
                                                              navigate(`/owner/tenants?propertyId=${activeProp?.id}`)
                                                            }
                                                          />
                                                          <ActionBtn
                                                            kind="transfer"
                                                            label="Transfer Tenant"
                                                            onClick={() => openTransferForStay(occStay)}
                                                          />
                                                          <ActionBtn
                                                            kind="edit"
                                                            label="Checkout"
                                                            onClick={() =>
                                                              navigate(`/owner/tenants?tab=checkouts&propertyId=${activeProp?.id}`)
                                                            }
                                                          />
                                                        </>
                                                      ) : (
                                                        <>
                                                          <select
                                                            value={b.status}
                                                            onChange={(e) => {
                                                              const res = updateBedStatus(b.id, e.target.value as BedStatus);
                                                              setBanner({ ok: res.ok, text: res.message });
                                                            }}
                                                            aria-label={`Change status for ${b.bedCode}`}
                                                            className="h-8 px-2 rounded-lg border border-[#E2E8F0] dark:border-[#374151] bg-[#F8FAFC] dark:bg-[#1F2937] text-[11px]"
                                                          >
                                                            <option value="Available">Available</option>
                                                            <option value="Reserved">Reserved</option>
                                                            <option value="Under Maintenance">Under Maintenance</option>
                                                            <option value="Inactive">Inactive</option>
                                                          </select>
                                                          {b.status === 'Available' && (
                                                            <ActionBtn
                                                              kind="add"
                                                              label="Assign Tenant"
                                                              onClick={() =>
                                                                navigate(`/owner/tenant-onboarding?manual=1&propertyId=${activeProp?.id}&floorId=${fl.id}&roomId=${rm.id}&bedId=${b.id}`)
                                                              }
                                                            />
                                                          )}
                                                        </>
                                                      )}
                                                    </div>
                                                  </td>
                                                </tr>
                                              );
                                            })}
                                          </tbody>
                                        </table>
                                      </div>
                                    </td>
                                  </tr>
                                )}
                              </React.Fragment>
                            );
                          })}
                        </tbody>
                      </table>
                      </>
                    )}
                  </div>
                )}
              </div>
            );
          })}
        </div>
      )}

      <ModalSheet
        open={filterModalOpen}
        onClose={() => setFilterModalOpen(false)}
        title="Filter rooms"
        subtitle={`${advancedFilterCount} selected filter${advancedFilterCount === 1 ? '' : 's'}`}
      >
        <div className="owner-inventory-filter-panel space-y-3">
          <div className="grid grid-cols-2 gap-3">
            <label className="tenant-field">Floor
              <select value={draftFilters.floor} onChange={(event) => setDraftFilters((draft) => ({ ...draft, floor: event.target.value }))}>
                <option value="ALL">All floors</option>
                {propFloors.map((floor) => <option key={floor.id} value={floor.id}>{floor.name}</option>)}
              </select>
            </label>
            <label className="tenant-field">Bed status
              <select value={draftFilters.status} onChange={(event) => setDraftFilters((draft) => ({ ...draft, status: event.target.value }))}>
                <option value="ALL">All statuses</option>
                <option value="Available">Available</option>
                <option value="Occupied">Occupied</option>
                <option value="Reserved">Reserved</option>
                <option value="Under Maintenance">Maintenance</option>
              </select>
            </label>
          </div>
          <div className="grid grid-cols-2 gap-3">
            <label className="tenant-field">Sharing
              <select value={draftFilters.sharing} onChange={(event) => setDraftFilters((draft) => ({ ...draft, sharing: event.target.value }))}>
                <option value="ALL">All sharing types</option>
                {['Single','Double','Triple','Four','Five','Six'].map((sharing) => <option key={sharing} value={sharing}>{sharing}</option>)}
              </select>
            </label>
            <label className="tenant-field">Room type
              <select value={draftFilters.roomType} onChange={(event) => setDraftFilters((draft) => ({ ...draft, roomType: event.target.value }))}>
                <option value="ALL">All types</option><option value="AC">AC</option><option value="Non-AC">Non-AC</option>
              </select>
            </label>
          </div>
          <label className="tenant-field">Bathroom
            <select value={draftFilters.bathroom} onChange={(event) => setDraftFilters((draft) => ({ ...draft, bathroom: event.target.value }))}>
              <option value="ALL">All bathrooms</option>
              {['Attached','Shared','Common Floor'].map((bathroom) => <option key={bathroom} value={bathroom}>{bathroom}</option>)}
            </select>
          </label>
          <div className="grid grid-cols-2 gap-3">
            <label className="tenant-field">Minimum rent
              <input type="number" min="0" value={draftFilters.rentMin} onChange={(event) => setDraftFilters((draft) => ({ ...draft, rentMin: event.target.value }))} />
            </label>
            <label className="tenant-field">Maximum rent
              <input type="number" min="0" value={draftFilters.rentMax} onChange={(event) => setDraftFilters((draft) => ({ ...draft, rentMax: event.target.value }))} />
            </label>
          </div>
          <div className="owner-inventory-filter-actions">
            <button type="button" onClick={() => setDraftFilters({ floor:'ALL', status:'ALL', sharing:'ALL', roomType:'ALL', bathroom:'ALL', rentMin:'', rentMax:'' })}>Clear All</button>
            <button type="button" onClick={() => setFilterModalOpen(false)}>Close</button>
            <button type="button" className="owner-inventory-apply" onClick={() => {
              setFloorFilter(draftFilters.floor);
              setStatusFilter(draftFilters.status as 'ALL' | BedStatus);
              setSharingFilter(draftFilters.sharing as 'ALL' | SharingOption);
              setRoomTypeFilter(draftFilters.roomType as 'ALL' | 'AC' | 'Non-AC');
              setBathroomFilter(draftFilters.bathroom as 'ALL' | 'Attached' | 'Shared' | 'Common Floor');
              setRentMin(draftFilters.rentMin);
              setRentMax(draftFilters.rentMax);
              setFilterModalOpen(false);
            }}>Apply Filters</button>
          </div>
        </div>
      </ModalSheet>

      {/* Add / Edit Floor Modal */}
      <ModalSheet
        open={floorModal !== null}
        onClose={() => setFloorModal(null)}
        title={floorModal?.mode === 'edit' ? 'Edit Floor' : 'Add New Floor'}
        subtitle={activeProp?.name}
      >
        {floorModal && activeProp && (
          <form
            onSubmit={(e) => {
              e.preventDefault();
              if (!fName.trim()) return;
              if (floorModal.mode === 'add') {
                const duplicateNumber = propFloors.some((floor) => floor.floorNumber === Number(fNumber));
                const duplicateName = propFloors.some((floor) => floor.name.trim().toLowerCase() === fName.trim().toLowerCase());
                if (duplicateNumber || duplicateName) {
                  setBanner({ ok: false, text: 'A floor with this name or floor number already exists on this property.' });
                  return;
                }
                addFloor({
                  propertyId: activeProp.id,
                  name: fName.trim(),
                  floorNumber: Number(fNumber) || 0,
                  description: fDesc.trim(),
                  operational: fOperational,
                });
                setBanner({ ok: true, text: `Added floor "${fName.trim()}".` });
              } else if (floorModal.floor) {
                const duplicateNumber = propFloors.some((floor) => floor.id !== floorModal.floor?.id && floor.floorNumber === Number(fNumber));
                const duplicateName = propFloors.some((floor) => floor.id !== floorModal.floor?.id && floor.name.trim().toLowerCase() === fName.trim().toLowerCase());
                if (duplicateNumber || duplicateName) {
                  setBanner({ ok: false, text: 'Another floor already uses this name or floor number.' });
                  return;
                }
                editFloor(floorModal.floor.id, {
                  name: fName.trim(),
                  floorNumber: Number(fNumber) || 0,
                  description: fDesc.trim(),
                  operational: fOperational,
                });
                setBanner({ ok: true, text: `Updated floor "${fName.trim()}".` });
              }
              setFloorModal(null);
            }}
            className="space-y-3 text-xs"
          >
            <div className="grid grid-cols-3 gap-3">
              <div className="col-span-2">
                <label className="block font-medium mb-1">Floor Name</label>
                <input
                  type="text"
                  required
                  value={fName}
                  onChange={(e) => setFName(e.target.value)}
                  placeholder="e.g., Third Floor"
                  className="w-full h-10 px-3 rounded-xl border border-[#E2E8F0] dark:border-[#374151] bg-[#F8FAFC] dark:bg-[#1F2937]"
                />
              </div>
              <div>
                <label className="block font-medium mb-1">Floor Number</label>
                <input
                  type="number"
                  value={fNumber}
                  onChange={(e) => setFNumber(e.target.value)}
                  className="w-full h-10 px-3 rounded-xl border border-[#E2E8F0] dark:border-[#374151] bg-[#F8FAFC] dark:bg-[#1F2937] font-mono-num"
                />
              </div>
            </div>
            <div>
              <label className="block font-medium mb-1">Notes / Description (optional)</label>
              <input
                type="text"
                value={fDesc}
                onChange={(e) => setFDesc(e.target.value)}
                className="w-full h-10 px-3 rounded-xl border border-[#E2E8F0] dark:border-[#374151] bg-[#F8FAFC] dark:bg-[#1F2937]"
              />
            </div>
            <label className="flex items-center gap-2">
              <input
                type="checkbox"
                checked={fOperational}
                onChange={(e) => setFOperational(e.target.checked)}
                className="accent-[#047857]"
              />
              <span>Floor Operational</span>
            </label>
            <button type="submit" className="w-full h-10 rounded-xl bg-[#047857] text-white font-semibold">
              {floorModal.mode === 'edit' ? 'Save Floor Changes' : 'Create Floor'}
            </button>
          </form>
        )}
      </ModalSheet>

      {/* Add / Edit Room Modal */}
      <ModalSheet
        open={roomModal !== null}
        onClose={() => setRoomModal(null)}
        title={roomModal?.mode === 'edit' ? `Edit Room ${roomModal.room?.roomNumber}` : 'Add New Room'}
        subtitle="Beds are generated automatically based on sharing capacity"
      >
        {roomModal && activeProp && (
          <form
            onSubmit={(e) => {
              e.preventDefault();
              if (!rNumber.trim()) return;
              const cap = Math.max(1, Number(rCapacity) || 1);
              if (Number(rRent) < 0 || Number(rDeposit) < 0) {
                setBanner({ ok: false, text: 'Rent and security deposit cannot be negative.' });
                return;
              }
              if (roomModal.mode === 'add') {
                const duplicateRoom = propRooms.some((room) =>
                  room.floorId === roomModal.floorId &&
                  room.roomNumber.trim().toLowerCase() === rNumber.trim().toLowerCase()
                );
                if (duplicateRoom) {
                  setBanner({ ok: false, text: 'A room with this number already exists on the selected floor.' });
                  return;
                }
                addRoom({
                  propertyId: activeProp.id,
                  floorId: roomModal.floorId,
                  roomNumber: rNumber.trim(),
                  sharing: rSharing,
                  capacity: cap,
                  isAc: rIsAc,
                  bathroomType: rBath,
                  geyserAvailable: true,
                  monthlyRent: Number(rRent) || 10000,
                  securityDeposit: Number(rDeposit) || 20000,
                  amenities: ['Wardrobe', 'Study Table'],
                  imageUrl: rSharing === 'Single' ? IMG_SINGLE : IMG_DOUBLE,
                  available: true,
                });
                setBanner({ ok: true, text: `Added Room ${rNumber.trim()} with ${cap} bed(s).` });
              } else if (roomModal.room) {
                const res = editRoom(roomModal.room.id, {
                  roomNumber: rNumber.trim(),
                  sharing: rSharing,
                  capacity: cap,
                  isAc: rIsAc,
                  bathroomType: rBath,
                  monthlyRent: Number(rRent) || roomModal.room.monthlyRent,
                  securityDeposit: Number(rDeposit) || roomModal.room.securityDeposit,
                });
                setBanner({ ok: res.ok, text: res.message });
              }
              setRoomModal(null);
            }}
            className="space-y-3 text-xs"
          >
            <div className="grid grid-cols-3 gap-3">
              <div>
                <label className="block font-medium mb-1">Room Number</label>
                <input
                  type="text"
                  required
                  value={rNumber}
                  onChange={(e) => setRNumber(e.target.value)}
                  className="w-full h-10 px-3 rounded-xl border border-[#E2E8F0] dark:border-[#374151] bg-[#F8FAFC] dark:bg-[#1F2937] font-mono-num"
                />
              </div>
              <div>
                <label className="block font-medium mb-1">Sharing Type</label>
                <select
                  value={rSharing}
                  onChange={(e) => {
                    const s = e.target.value as SharingOption;
                    setRSharing(s);
                    const mapCap: Record<SharingOption, number> = {
                      Single: 1,
                      Double: 2,
                      Triple: 3,
                      Four: 4,
                      Five: 5,
                      Six: 6,
                      Custom: Number(rCapacity) || 2,
                    };
                    setRCapacity(String(mapCap[s]));
                  }}
                  className="w-full h-10 px-3 rounded-xl border border-[#E2E8F0] dark:border-[#374151] bg-[#F8FAFC] dark:bg-[#1F2937]"
                >
                  {['Single', 'Double', 'Triple', 'Four', 'Five', 'Six', 'Custom'].map((opt) => (
                    <option key={opt} value={opt}>
                      {opt}
                    </option>
                  ))}
                </select>
              </div>
              <div>
                <label className="block font-medium mb-1">Total Beds</label>
                <input
                  type="number"
                  min={1}
                  max={10}
                  value={rCapacity}
                  onChange={(e) => setRCapacity(e.target.value)}
                  className="w-full h-10 px-3 rounded-xl border border-[#E2E8F0] dark:border-[#374151] bg-[#F8FAFC] dark:bg-[#1F2937] font-mono-num"
                />
              </div>
            </div>
            <div className="grid grid-cols-3 gap-3">
              <div>
                <label className="block font-medium mb-1">Bathroom</label>
                <select
                  value={rBath}
                  onChange={(e) => setRBath(e.target.value as typeof rBath)}
                  className="w-full h-10 px-3 rounded-xl border border-[#E2E8F0] dark:border-[#374151] bg-[#F8FAFC] dark:bg-[#1F2937]"
                >
                  <option value="Attached">Attached</option>
                  <option value="Shared">Shared</option>
                  <option value="Common Floor">Common Floor</option>
                </select>
              </div>
              <div>
                <label className="block font-medium mb-1">Monthly Rent (₹)</label>
                <input
                  type="number"
                  value={rRent}
                  onChange={(e) => setRRent(e.target.value)}
                  className="w-full h-10 px-3 rounded-xl border border-[#E2E8F0] dark:border-[#374151] bg-[#F8FAFC] dark:bg-[#1F2937] font-mono-num"
                />
              </div>
              <div>
                <label className="block font-medium mb-1">Security Deposit (₹)</label>
                <input
                  type="number"
                  value={rDeposit}
                  onChange={(e) => setRDeposit(e.target.value)}
                  className="w-full h-10 px-3 rounded-xl border border-[#E2E8F0] dark:border-[#374151] bg-[#F8FAFC] dark:bg-[#1F2937] font-mono-num"
                />
              </div>
            </div>
            <label className="flex items-center gap-2">
              <input type="checkbox" checked={rIsAc} onChange={(e) => setRIsAc(e.target.checked)} className="accent-[#047857]" />
              <span>Air Conditioned (AC)</span>
            </label>
            <button type="submit" className="w-full h-10 rounded-xl bg-[#047857] text-white font-semibold">
              {roomModal.mode === 'edit' ? 'Update Room Configuration' : 'Create Room & Generate Beds'}
            </button>
          </form>
        )}
      </ModalSheet>

      {/* Full Transfer Tenant Modal */}
      <ModalSheet
        open={transferModalOpen}
        onClose={() => setTransferModalOpen(false)}
        title="Transfer Tenant to Another Room or PG"
        subtitle="Automatically releases previous bed, updates room occupancy, and records transfer history"
        maxWidth="max-w-2xl"
      >
        <form
          onSubmit={(e) => {
            e.preventDefault();
            if (!selectedTransferStay) return;
            const res = transferTenantBed({
              stayId: selectedTransferStay.id,
              toPropertyId: toPropertyId || selectedTransferStay.propertyId,
              toRoomId,
              toBedId,
              transferDate,
              reason: transferReason,
              newRent: Number(transferNewRent) || selectedTransferStay.monthlyRent,
              notes: transferNotes,
            });
            setBanner({ ok: res.ok, text: res.message });
            if (res.ok) setTransferModalOpen(false);
          }}
          className="space-y-3.5 text-xs"
        >
          <div>
            <label className="block font-medium mb-1">Select Active Tenant</label>
            <select
              value={selectedTransferStay?.id || ''}
              onChange={(e) => {
                const st = activeStays.find((x) => x.id === e.target.value);
                if (st) openTransferForStay(st);
              }}
              className="w-full h-10 px-3 rounded-xl border border-[#E2E8F0] dark:border-[#374151] bg-[#F8FAFC] dark:bg-[#1F2937]"
            >
              {activeStays.map((s) => (
                <option key={s.id} value={s.id}>
                  {s.tenantName} — Room {rooms.find((r) => r.id === s.roomId)?.roomNumber} ({beds.find((b) => b.id === s.bedId)?.bedCode})
                </option>
              ))}
            </select>
          </div>

          {selectedTransferStay && (
            <div className="p-3 rounded-xl border border-[#E2E8F0] dark:border-[#374151] bg-[#F8FAFC] dark:bg-[#1F2937]/40 grid grid-cols-2 sm:grid-cols-4 gap-2">
              <div>
                <div className="text-[#64748B]">Current PG</div>
                <div className="font-semibold">{properties.find((p) => p.id === selectedTransferStay.propertyId)?.name}</div>
              </div>
              <div>
                <div className="text-[#64748B]">Current Room / Bed</div>
                <div className="font-semibold font-mono-num">
                  Room {rooms.find((r) => r.id === selectedTransferStay.roomId)?.roomNumber} · {beds.find((b) => b.id === selectedTransferStay.bedId)?.bedCode}
                </div>
              </div>
              <div>
                <div className="text-[#64748B]">Current Rent</div>
                <div className="font-semibold font-mono-num">{formatINR(selectedTransferStay.monthlyRent)}</div>
              </div>
              <div>
                <div className="text-[#64748B]">Deposit Paid</div>
                <div className="font-semibold font-mono-num">{formatINR(selectedTransferStay.depositPaid)}</div>
              </div>
            </div>
          )}

          <div className="grid grid-cols-1 sm:grid-cols-2 gap-3">
            <div>
              <label className="block font-medium mb-1">Destination PG</label>
              <select
                value={toPropertyId}
                onChange={(e) => {
                  const pid = e.target.value;
                  setToPropertyId(pid);
                  const fls = floors.filter((f) => f.propertyId === pid);
                  const fl = fls[0]?.id || '';
                  setToFloorId(fl);
                  const rms = rooms.filter((r) => r.floorId === fl);
                  setToRoomId(rms[0]?.id || '');
                  const av = beds.find((b) => b.roomId === rms[0]?.id && b.status === 'Available');
                  setToBedId(av?.id || '');
                  if (rms[0]) setTransferNewRent(String(rms[0].monthlyRent));
                }}
                className="w-full h-10 px-3 rounded-xl border border-[#E2E8F0] dark:border-[#374151] bg-[#F8FAFC] dark:bg-[#1F2937]"
              >
                {ownerProps
                  .filter((p) => p.approvalStatus === 'APPROVED' && p.locationVerificationStatus === 'VERIFIED')
                  .map((p) => (
                    <option key={p.id} value={p.id}>
                      {p.name}
                    </option>
                  ))}
              </select>
            </div>
            <div>
              <label className="block font-medium mb-1">Destination Floor</label>
              <select
                value={toFloorId}
                onChange={(e) => {
                  const fid = e.target.value;
                  setToFloorId(fid);
                  const rms = rooms.filter((r) => r.floorId === fid);
                  setToRoomId(rms[0]?.id || '');
                  const av = beds.find((b) => b.roomId === rms[0]?.id && b.status === 'Available');
                  setToBedId(av?.id || '');
                }}
                className="w-full h-10 px-3 rounded-xl border border-[#E2E8F0] dark:border-[#374151] bg-[#F8FAFC] dark:bg-[#1F2937]"
              >
                {floors
                  .filter((f) => f.propertyId === toPropertyId)
                  .map((f) => (
                    <option key={f.id} value={f.id}>
                      {f.name}
                    </option>
                  ))}
              </select>
            </div>
          </div>

          <div className="grid grid-cols-1 sm:grid-cols-2 gap-3">
            <div>
              <label className="block font-medium mb-1">Destination Room</label>
              <select
                value={toRoomId}
                onChange={(e) => {
                  const rid = e.target.value;
                  setToRoomId(rid);
                  const rm = rooms.find((r) => r.id === rid);
                  const av = beds.find((b) => b.roomId === rid && b.status === 'Available');
                  setToBedId(av?.id || '');
                  if (rm) setTransferNewRent(String(rm.monthlyRent));
                }}
                className="w-full h-10 px-3 rounded-xl border border-[#E2E8F0] dark:border-[#374151] bg-[#F8FAFC] dark:bg-[#1F2937]"
              >
                {rooms
                  .filter((r) => r.floorId === toFloorId)
                  .map((r) => (
                    <option key={r.id} value={r.id}>
                      Room {r.roomNumber} · {r.sharing} ({formatINR(r.monthlyRent)})
                    </option>
                  ))}
              </select>
            </div>
            <div>
              <label className="block font-medium mb-1">Destination Available Bed</label>
              <select
                value={toBedId}
                onChange={(e) => setToBedId(e.target.value)}
                required
                className="w-full h-10 px-3 rounded-xl border border-[#E2E8F0] dark:border-[#374151] bg-[#F8FAFC] dark:bg-[#1F2937]"
              >
                <option value="">Select available bed</option>
                {beds
                  .filter((b) => b.roomId === toRoomId && b.status === 'Available')
                  .map((b) => (
                    <option key={b.id} value={b.id}>
                      {b.bedCode} (Available)
                    </option>
                  ))}
              </select>
            </div>
          </div>

          <div className="grid grid-cols-1 sm:grid-cols-3 gap-3">
            <div>
              <label className="block font-medium mb-1">Transfer Date</label>
              <input
                type="date"
                value={transferDate}
                onChange={(e) => setTransferDate(e.target.value)}
                className="w-full h-10 px-3 rounded-xl border border-[#E2E8F0] dark:border-[#374151] bg-[#F8FAFC] dark:bg-[#1F2937] font-mono-num"
              />
            </div>
            <div>
              <label className="block font-medium mb-1">Reason for Transfer</label>
              <select
                value={transferReason}
                onChange={(e) => setTransferReason(e.target.value as TenantTransferRecord['reason'])}
                className="w-full h-10 px-3 rounded-xl border border-[#E2E8F0] dark:border-[#374151] bg-[#F8FAFC] dark:bg-[#1F2937]"
              >
                {['Tenant Request', 'Room Upgrade', 'Room Downgrade', 'Maintenance', 'Sharing Change', 'Property Transfer', 'Other'].map((r) => (
                  <option key={r} value={r}>
                    {r}
                  </option>
                ))}
              </select>
            </div>
            <div>
              <label className="block font-medium mb-1">New Monthly Rent (₹)</label>
              <input
                type="number"
                value={transferNewRent}
                onChange={(e) => setTransferNewRent(e.target.value)}
                className="w-full h-10 px-3 rounded-xl border border-[#E2E8F0] dark:border-[#374151] bg-[#F8FAFC] dark:bg-[#1F2937] font-mono-num"
              />
            </div>
          </div>

          <div>
            <label className="block font-medium mb-1">Notes</label>
            <input
              type="text"
              value={transferNotes}
              onChange={(e) => setTransferNotes(e.target.value)}
              placeholder="Optional note for tenant stay history"
              className="w-full h-10 px-3 rounded-xl border border-[#E2E8F0] dark:border-[#374151] bg-[#F8FAFC] dark:bg-[#1F2937]"
            />
          </div>

          <button
            type="submit"
            disabled={!toBedId}
            className="w-full h-10 rounded-xl bg-[#047857] text-white font-semibold disabled:opacity-40 inline-flex items-center justify-center gap-1.5"
          >
            <ArrowLeftRight className="w-4 h-4" /> Confirm Tenant Transfer
          </button>
        </form>
      </ModalSheet>
    </div>
  );
};
