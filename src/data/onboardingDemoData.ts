import {
  Bed,
  Floor,
  JoiningRequest,
  PGProperty,
  RentInvoice,
  Room,
  SharingOption,
  TenantStay,
  UserAccount,
} from '../types/pgfinder';
import { IMG_DOUBLE, IMG_HERO, IMG_SINGLE } from './demoData';

export type DemoPropertyConfig = {
  id: string;
  name: string;
  city: string;
  locality: string;
  floors: number;
  rooms: number;
  occupied: number;
  reserved: number;
  ownerId: string;
};

export const DEMO_PROPERTY_CONFIGS: DemoPropertyConfig[] = [
  { id: 'PG001', name: 'Sri Sai Premium PG', city: 'Rajahmundry', locality: 'Danavaipeta', floors: 3, rooms: 12, occupied: 24, reserved: 2, ownerId: 'usr-owner-1' },
  { id: 'PG002', name: 'Green Stay PG', city: 'Kakinada', locality: 'Jagannaickpur', floors: 2, rooms: 8, occupied: 15, reserved: 1, ownerId: 'usr-owner-1' },
  { id: 'PG003', name: 'Comfort Living PG', city: 'Visakhapatnam', locality: 'Madhurawada', floors: 4, rooms: 16, occupied: 32, reserved: 3, ownerId: 'usr-owner-1' },
];

const propertyFloorCount = DEMO_PROPERTY_CONFIGS.map((property) => ({
  id: property.id,
  count: property.floors,
}));

export const DEMO_FLOORS: Floor[] = DEMO_PROPERTY_CONFIGS.flatMap((property) =>
  Array.from({ length: property.floors }, (_, floorIndex) => ({
    id: `${property.id}-FL${floorIndex + 1}`,
    propertyId: property.id,
    name: floorIndex === 0 ? 'Ground Floor' : `${floorIndex === 1 ? 'First' : floorIndex === 2 ? 'Second' : 'Third'} Floor`,
    floorNumber: floorIndex,
    description: 'Demonstration accommodation floor',
    operational: true,
  }))
);

const sharingCycle: SharingOption[] = ['Double', 'Triple', 'Four', 'Single', 'Double', 'Five', 'Triple', 'Six'];
const floorShareLabels: Record<SharingOption, [number, number]> = {
  Single: [9000, 600],
  Double: [6000, 400],
  Triple: [4500, 300],
  Four: [3800, 250],
  Five: [3200, 220],
  Six: [2800, 200],
  Custom: [5000, 350],
};

export const DEMO_ROOMS: Room[] = DEMO_PROPERTY_CONFIGS.flatMap((property) => {
  const roomsPerFloor = Math.ceil(property.rooms / property.floors);
  return Array.from({ length: property.rooms }, (_, roomIndex) => {
    const floorIndex = Math.min(property.floors - 1, Math.floor(roomIndex / roomsPerFloor));
    const floor = DEMO_FLOORS.find((item) => item.propertyId === property.id && item.floorNumber === floorIndex)!;
    const sharing = sharingCycle[(roomIndex + floorIndex) % sharingCycle.length];
    const [monthlyRent, dailyRent] = floorShareLabels[sharing];
    const capacity = sharing === 'Single' ? 1 : sharing === 'Double' ? 2 : sharing === 'Triple' ? 3 : sharing === 'Four' ? 4 : sharing === 'Five' ? 5 : 6;
    return {
      id: `${property.id}-RM${roomIndex + 101}`,
      propertyId: property.id,
      floorId: floor.id,
      roomNumber: `${floorIndex === 0 ? 'G' : floorIndex}${roomIndex - floorIndex * roomsPerFloor + 101}`,
      roomName: `${sharing} sharing room`,
      sharing,
      capacity,
      isAc: roomIndex % 3 !== 0,
      bathroomType: roomIndex % 2 === 0 ? 'Attached' : 'Shared',
      geyserAvailable: true,
      monthlyRent: sharing === 'Double' && property.id !== 'PG001' ? monthlyRent - 500 : monthlyRent,
      dailyRent,
      securityDeposit: 2000,
      amenities: ['Study Table', 'Wardrobe', 'Cupboard'],
      imageUrl: roomIndex % 2 === 0 ? IMG_DOUBLE : IMG_SINGLE,
      available: true,
    } satisfies Room;
  });
});

export let DEMO_BEDS: Bed[] = (() => {
  const beds = DEMO_PROPERTY_CONFIGS.flatMap((property) => {
  const propertyRooms = DEMO_ROOMS.filter((room) => room.propertyId === property.id);
  let occupiedLeft = property.occupied;
  let reservedLeft = property.reserved;
  const beds: Bed[] = [];
  propertyRooms.forEach((room) => {
    for (let bedIndex = 0; bedIndex < room.capacity; bedIndex++) {
      let status: Bed['status'] = 'Available';
      let tenantId: string | undefined;
      if (occupiedLeft > 0) {
        status = 'Occupied';
        tenantId = `demo-tenant-${beds.length + 1}`;
        occupiedLeft--;
      } else if (reservedLeft > 0) {
        status = 'Reserved';
        reservedLeft--;
      } else if (beds.length === 8) {
        status = 'Under Maintenance';
      }
      beds.push({
        id: `${property.id}-B${beds.length + 1}`,
        propertyId: property.id,
        roomId: room.id,
        bedCode: `B${bedIndex + 1}`,
        status,
        tenantId,
      });
    }
  });
    return beds;
  });
  return beds;
})();

export const DEMO_TENANTS: UserAccount[] = [
  { id: 'demo-tenant-arjun', name: 'Arjun Kumar', email: 'arjun.kumar@example.com', mobile: '+91 DEMO 000001', role: 'TENANT', status: 'Active', city: 'Rajahmundry', registeredAt: '2026-12-01', avatarInitials: 'AK' },
  { id: 'demo-tenant-rahul', name: 'Rahul Sharma', email: 'rahul.sharma@example.com', mobile: '+91 DEMO 000002', role: 'TENANT', status: 'Active', city: 'Kakinada', registeredAt: '2026-12-01', avatarInitials: 'RS' },
  { id: 'demo-tenant-karthik', name: 'Karthik Reddy', email: 'karthik.reddy@example.com', mobile: '+91 DEMO 000003', role: 'TENANT', status: 'Active', city: 'Visakhapatnam', registeredAt: '2026-12-01', avatarInitials: 'KR' },
  { id: 'demo-tenant-naveen', name: 'Naveen Kumar', email: 'naveen.kumar@example.com', mobile: '+91 DEMO 000004', role: 'TENANT', status: 'Active', city: 'Rajahmundry', registeredAt: '2026-12-01', avatarInitials: 'NK' },
  { id: 'demo-tenant-sandeep', name: 'Sandeep Rao', email: 'sandeep.rao@example.com', mobile: '+91 DEMO 000005', role: 'TENANT', status: 'Active', city: 'Kakinada', registeredAt: '2026-12-01', avatarInitials: 'SR' },
  { id: 'demo-tenant-praveen', name: 'Praveen Kumar', email: 'praveen.kumar@example.com', mobile: '+91 DEMO 000006', role: 'TENANT', status: 'Active', city: 'Visakhapatnam', registeredAt: '2026-12-01', avatarInitials: 'PK' },
  { id: 'demo-tenant-rohit', name: 'Rohit Varma', email: 'rohit.varma@example.com', mobile: '+91 DEMO 000007', role: 'TENANT', status: 'Active', city: 'Rajahmundry', registeredAt: '2026-12-01', avatarInitials: 'RV' },
  { id: 'demo-tenant-akash', name: 'Akash Reddy', email: 'akash.reddy@example.com', mobile: '+91 DEMO 000008', role: 'TENANT', status: 'Active', city: 'Kakinada', registeredAt: '2026-12-01', avatarInitials: 'AR' },
  { id: 'demo-approved-1', name: 'Mohan Das', email: 'mohan.das@example.com', mobile: '+91 DEMO 100001', role: 'TENANT', status: 'Active', city: 'Rajahmundry', registeredAt: '2026-12-01', avatarInitials: 'MD' },
  { id: 'demo-approved-2', name: 'Divya Menon', email: 'divya.menon@example.com', mobile: '+91 DEMO 100002', role: 'TENANT', status: 'Active', city: 'Kakinada', registeredAt: '2026-12-01', avatarInitials: 'DM' },
  { id: 'demo-approved-3', name: 'Lokesh Babu', email: 'lokesh.babu@example.com', mobile: '+91 DEMO 100003', role: 'TENANT', status: 'Active', city: 'Visakhapatnam', registeredAt: '2026-12-01', avatarInitials: 'LB' },
  { id: 'demo-approved-4', name: 'Sneha Rani', email: 'sneha.rani@example.com', mobile: '+91 DEMO 100004', role: 'TENANT', status: 'Active', city: 'Rajahmundry', registeredAt: '2026-12-01', avatarInitials: 'SR' },
  { id: 'demo-approved-5', name: 'Abhi Reddy', email: 'abhi.reddy@example.com', mobile: '+91 DEMO 100005', role: 'TENANT', status: 'Active', city: 'Kakinada', registeredAt: '2026-12-01', avatarInitials: 'AR' },
  { id: 'demo-approved-6', name: 'Keerthi Rao', email: 'keerthi.rao@example.com', mobile: '+91 DEMO 100006', role: 'TENANT', status: 'Active', city: 'Visakhapatnam', registeredAt: '2026-12-01', avatarInitials: 'KR' },
  { id: 'demo-approved-7', name: 'Harish Kumar', email: 'harish.kumar@example.com', mobile: '+91 DEMO 100007', role: 'TENANT', status: 'Active', city: 'Rajahmundry', registeredAt: '2026-12-01', avatarInitials: 'HK' },
  { id: 'demo-approved-8', name: 'Pavani Sri', email: 'pavani.sri@example.com', mobile: '+91 DEMO 100008', role: 'TENANT', status: 'Active', city: 'Kakinada', registeredAt: '2026-12-01', avatarInitials: 'PS' },
  { id: 'demo-approved-9', name: 'Vikram Varma', email: 'vikram.varma@example.com', mobile: '+91 DEMO 100009', role: 'TENANT', status: 'Active', city: 'Visakhapatnam', registeredAt: '2026-12-01', avatarInitials: 'VV' },
];

const approvedTenants = [
  ['demo-approved-1', 'Mohan Das', 'mohan.das@example.com', '+91 DEMO 100001'],
  ['demo-approved-2', 'Divya Menon', 'divya.menon@example.com', '+91 DEMO 100002'],
  ['demo-approved-3', 'Lokesh Babu', 'lokesh.babu@example.com', '+91 DEMO 100003'],
  ['demo-approved-4', 'Sneha Rani', 'sneha.rani@example.com', '+91 DEMO 100004'],
  ['demo-approved-5', 'Abhi Reddy', 'abhi.reddy@example.com', '+91 DEMO 100005'],
  ['demo-approved-6', 'Keerthi Rao', 'keerthi.rao@example.com', '+91 DEMO 100006'],
  ['demo-approved-7', 'Harish Kumar', 'harish.kumar@example.com', '+91 DEMO 100007'],
  ['demo-approved-8', 'Pavani Sri', 'pavani.sri@example.com', '+91 DEMO 100008'],
  ['demo-approved-9', 'Vikram Varma', 'vikram.varma@example.com', '+91 DEMO 100009'],
] as const;

const requestDetails = [
  ['JR001', 'Arjun Kumar', 'PG001', 'Double', 'Monthly', '2026-12-10', '2', 'demo-tenant-arjun'],
  ['JR002', 'Rahul Sharma', 'PG002', 'Triple', 'Daily', '2026-12-08', '7', 'demo-tenant-rahul'],
  ['JR003', 'Karthik Reddy', 'PG003', 'Single', 'Monthly', '2026-12-12', '1', 'demo-tenant-karthik'],
  ['JR004', 'Naveen Kumar', 'PG001', 'Four', 'Daily', '2026-12-11', '15', 'demo-tenant-naveen'],
  ['JR005', 'Sandeep Rao', 'PG002', 'Double', 'Monthly', '2026-12-15', '1', 'demo-tenant-sandeep'],
  ['JR006', 'Praveen Kumar', 'PG003', 'Triple', 'Daily', '2026-12-09', '10', 'demo-tenant-praveen'],
  ['JR007', 'Rohit Varma', 'PG001', 'Single', 'Monthly', '2026-12-14', '1', 'demo-tenant-rohit'],
  ['JR008', 'Akash Reddy', 'PG002', 'Four', 'Daily', '2026-12-13', '5', 'demo-tenant-akash'],
] as const;

const pendingRequests: JoiningRequest[] = [
  ...requestDetails.map((item, index) => ({
    id: item[0],
    propertyId: item[2],
    tenantId: item[7],
    tenantName: item[1],
    tenantMobile: `+91 DEMO 00000${index + 1}`,
    tenantEmail: `${item[1].toLowerCase().replace(' ', '.')}@example.com`,
    alternateMobile: '+91 DEMO ALT001',
    preferredSharing: item[3] as SharingOption,
    moveInDate: item[5],
    stayType: item[4] === 'Daily' ? 'Daily' as const : 'Monthly' as const,
    numberOfDays: item[4] === 'Daily' ? Number(item[6]) : undefined,
    expectedCheckoutDate: item[4] === 'Daily' ? '2026-12-' + String(8 + Number(item[6])).padStart(2, '0') : undefined,
    source: index % 2 === 0 ? 'QR' as const : 'EXPLORE' as const,
    status: 'New' as const,
    createdAt: '2026-12-01',
    notes: 'Synthetic demonstration request.',
    documentMetadata: [
      { name: 'SAMPLE-STUDENT-ID.png', type: 'Student ID', status: 'Uploaded' as const, uploadDate: '2026-12-01' },
    ],
  })),
];

const approvedAllocations = [
  { id: 'JR009', tenant: approvedTenants[0], propertyId: 'PG001', roomId: 'PG001-RM101', bedId: 'PG001-B1', floorId: 'PG001-FL1', sharing: 'Double', rent: 6000, future: false },
  { id: 'JR010', tenant: approvedTenants[1], propertyId: 'PG002', roomId: 'PG002-RM101', bedId: 'PG002-B1', floorId: 'PG002-FL1', sharing: 'Triple', rent: 4000, future: true },
  { id: 'JR011', tenant: approvedTenants[2], propertyId: 'PG003', roomId: 'PG003-RM101', bedId: 'PG003-B1', floorId: 'PG003-FL1', sharing: 'Double', rent: 5500, future: false },
  { id: 'JR012', tenant: approvedTenants[3], propertyId: 'PG001', roomId: 'PG001-RM102', bedId: 'PG001-B2', floorId: 'PG001-FL1', sharing: 'Triple', rent: 4500, future: true },
  { id: 'JR013', tenant: approvedTenants[4], propertyId: 'PG002', roomId: 'PG002-RM102', bedId: 'PG002-B2', floorId: 'PG002-FL1', sharing: 'Single', rent: 8500, future: false },
  { id: 'JR014', tenant: approvedTenants[5], propertyId: 'PG003', roomId: 'PG003-RM102', bedId: 'PG003-B2', floorId: 'PG003-FL1', sharing: 'Four', rent: 3300, future: true },
  { id: 'JR015', tenant: approvedTenants[6], propertyId: 'PG001', roomId: 'PG001-RM103', bedId: 'PG001-B3', floorId: 'PG001-FL1', sharing: 'Four', rent: 3800, future: false },
  { id: 'JR016', tenant: approvedTenants[7], propertyId: 'PG002', roomId: 'PG002-RM103', bedId: 'PG002-B3', floorId: 'PG002-FL2', sharing: 'Double', rent: 5500, future: false },
  { id: 'JR017', tenant: approvedTenants[8], propertyId: 'PG003', roomId: 'PG003-RM103', bedId: 'PG003-B3', floorId: 'PG003-FL2', sharing: 'Triple', rent: 4000, future: true },
] as const;

DEMO_BEDS = DEMO_BEDS.map((bed) => {
  const allocation = approvedAllocations.find((item) => item.bedId === bed.id);
  if (!allocation) return bed;
  return {
    ...bed,
    status: allocation.future ? 'Reserved' : 'Occupied',
    tenantId: allocation.future ? undefined : allocation.tenant[0],
  };
});

const approvedRequests: JoiningRequest[] = approvedAllocations.map((allocation, index) => ({
  id: allocation.id,
  propertyId: allocation.propertyId,
  tenantId: allocation.tenant[0],
  tenantName: allocation.tenant[1],
  tenantMobile: allocation.tenant[3],
  tenantEmail: allocation.tenant[2],
  preferredSharing: allocation.sharing as SharingOption,
  moveInDate: allocation.future ? '2026-12-20' : '2026-12-05',
  stayType: index % 4 === 1 ? 'Daily' : 'Monthly',
  numberOfDays: index % 4 === 1 ? 7 : undefined,
  source: index % 2 === 0 ? 'QR' : 'EXPLORE',
  status: allocation.future ? 'Awaiting Documents' : 'Active Stay',
  assignedRoomId: allocation.roomId,
  assignedBedId: allocation.bedId,
  agreedRent: allocation.rent,
  agreedDeposit: 2000,
  createdAt: '2026-11-28',
  approvalDate: '2026-12-01',
  approvedBy: 'usr-owner-1',
  notes: 'Synthetic approved demonstration record.',
  documentMetadata: [
    { name: 'SAMPLE-IDENTITY-DOCUMENT.pdf', type: 'Masked identity document', status: 'Uploaded', uploadDate: '2026-12-01' },
  ],
}));

const rejectedRequests: JoiningRequest[] = [
  {
    id: 'JR018',
    propertyId: 'PG001',
    tenantId: 'demo-rejected-1',
    tenantName: 'Manoj Teja',
    tenantMobile: '+91 DEMO 000018',
    tenantEmail: 'manoj.teja@example.com',
    preferredSharing: 'Six',
    moveInDate: '2026-12-18',
    stayType: 'Monthly',
    source: 'EXPLORE',
    status: 'Rejected',
    createdAt: '2026-12-02',
    rejectionReason: 'Requested sharing type unavailable',
    rejectionExplanation: 'Demonstration: no matching six-sharing room was available.',
    rejectedAt: '2026-12-03',
    rejectingOwnerId: 'usr-owner-1',
  },
  {
    id: 'JR019',
    propertyId: 'PG002',
    tenantId: 'demo-rejected-2',
    tenantName: 'Sai Krishna',
    tenantMobile: '+91 DEMO 000019',
    tenantEmail: 'sai.krishna@example.com',
    preferredSharing: 'Double',
    moveInDate: '2026-12-08',
    stayType: 'Daily',
    numberOfDays: 3,
    source: 'QR',
    status: 'Rejected',
    createdAt: '2026-12-02',
    rejectionReason: 'No rooms available for requested dates',
    rejectionExplanation: 'Demonstration: all matching rooms overlap the requested period.',
    rejectedAt: '2026-12-03',
    rejectingOwnerId: 'usr-owner-1',
  },
  {
    id: 'JR020',
    tenantId: 'demo-rejected-3',
    propertyId: 'PG003',
    tenantName: 'Deepak Nair',
    tenantMobile: '+91 DEMO 000020',
    tenantEmail: 'deepak.nair@example.com',
    preferredSharing: 'Single',
    moveInDate: '2026-12-22',
    stayType: 'Monthly',
    source: 'EXPLORE',
    status: 'Rejected',
    createdAt: '2026-12-02',
    rejectionReason: 'Required documents incomplete',
    rejectionExplanation: 'Demonstration: tenant identity document was not supplied.',
    rejectedAt: '2026-12-03',
    rejectingOwnerId: 'usr-owner-1',
  },
];

export const DEMO_JOINING_REQUESTS: JoiningRequest[] = [
  ...pendingRequests,
  ...approvedRequests,
  ...rejectedRequests,
];

export const DEMO_STAYS: TenantStay[] = approvedAllocations.map((allocation, index) => ({
  id: `demo-stay-${index + 1}`,
  tenantId: allocation.tenant[0],
  tenantName: allocation.tenant[1],
  tenantMobile: allocation.tenant[3],
  tenantEmail: allocation.tenant[2],
  propertyId: allocation.propertyId,
  floorId: allocation.floorId,
  roomId: allocation.roomId,
  bedId: allocation.bedId,
  joiningDate: allocation.future ? '2026-12-20' : '2026-12-05',
  monthlyRent: allocation.rent,
  rentDueDay: 5,
  securityDeposit: 2000,
  depositPaid: allocation.future ? 0 : 2000,
  depositStatus: allocation.future ? 'Pending' : 'Received',
  status: allocation.future ? 'Checkout Requested' : 'Active',
  documentStatus: allocation.future ? 'Pending' : 'Verified',
  agreementAccepted: !allocation.future,
  stayType: index % 4 === 1 ? 'Daily' : 'Monthly',
  numberOfDays: index % 4 === 1 ? 7 : undefined,
  checkoutDate: index % 4 === 1 ? '2026-12-12' : undefined,
  onboardingSource: index % 2 === 0 ? 'QR' : 'EXPLORE',
}));

export const DEMO_RENT_INVOICES: RentInvoice[] = DEMO_STAYS.map((stay, index) => ({
  id: `demo-invoice-${index + 1}`,
  stayId: stay.id,
  tenantId: stay.tenantId,
  tenantName: stay.tenantName,
  propertyId: stay.propertyId,
  monthLabel: 'December 2026',
  dueDate: '2026-12-05',
  rentAmount: stay.monthlyRent,
  additionalCharges: 0,
  paidAmount: index % 3 === 0 ? stay.monthlyRent : index % 3 === 1 ? Math.round(stay.monthlyRent / 2) : 0,
  status: index % 3 === 0 ? 'Paid' : index % 3 === 1 ? 'Partially Paid' : 'Overdue',
}));

export const applyDemoPropertyOverrides = (properties: PGProperty[]): PGProperty[] => {
  const baseByOriginalId = new Map([
    ['prop-1', 0],
    ['prop-2', 1],
    ['prop-3', 2],
  ]);
  return properties
    .filter((property) => property.id !== 'prop-4')
    .map((property) => {
      const configIndex = baseByOriginalId.get(property.id);
      if (configIndex === undefined) return property;
      const config = DEMO_PROPERTY_CONFIGS[configIndex];
      return {
        ...property,
        id: config.id,
        name: config.name,
        city: config.city,
        locality: config.locality,
        address: `${config.locality}, ${config.city}`,
        pinCode: configIndex === 0 ? '533101' : configIndex === 1 ? '533001' : '530048',
        landmark: 'Demonstration locality',
        defaultRent: configIndex === 0 ? 6000 : configIndex === 1 ? 5500 : 5800,
        defaultDeposit: 2000,
        qrEnabled: true,
        listingStatus: 'PUBLISHED' as PGProperty['listingStatus'],
        approvalStatus: 'APPROVED' as PGProperty['approvalStatus'],
        locationVerificationStatus: 'VERIFIED' as PGProperty['locationVerificationStatus'],
      };
    })
    .concat(properties.filter((property) => property.id === 'prop-4'));
};
