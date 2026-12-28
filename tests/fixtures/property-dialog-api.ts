import type { PropertyRecord } from '../../src/features/properties/propertyApi';
const photo = { id:'photo', uploadStatus:'VERIFIED', isCover:true, sortOrder:0, mediaUrl:'data:image/svg+xml,%3Csvg xmlns="http://www.w3.org/2000/svg" width="200" height="150"%3E%3Crect width="200" height="150" fill="%23047857"/%3E%3C/svg%3E' };
const record = {
  id:'property',propertyCode:'PG-2026-000001',propertyName:'Sri Sai Luxury PG with a deliberately long property name for responsive layout verification',
  ownerName:'Property owner with a long display name',ownerMobile:'+919999999999',ownerEmail:'owner@example.invalid',
  propertyCategory:"Men's PG",approvalStatus:'APPROVED',listingStatus:'PUBLISHED',createdAt:'2026-12-12',
  contactPersonName:'Contact name',primaryMobile:'+919999999999',description:'A long property description. '.repeat(30),
  revisionId:'revision',submissionVersion:1,requestType:'NEW_PROPERTY',
  amenities:[],food:null,photos:[photo],location:null,reviewHistory:[],
  revisionComparison:{baseRevision:{description:'Previous description'},submittedRevision:{description:'Updated description'},changedPaths:['description']},
} as unknown as PropertyRecord;
export const getAdminProperties = async () => ({items:[record,{...record,id:'pending',propertyCode:'PG-2026-000002',approvalStatus:'PENDING_APPROVAL'}],totalCount:2});
export const getAdminPropertyDetails = async (id: string) => ({...record,id});
export const getAdminPropertyFilterFacets = async () => ({cities:[]});
export const getPrivatePhotoUrls = async () => ({});
export const adminPermanentlyDeleteProperty = async () => { throw new Error('Test: temporary media cleanup failure. Property remains archived; retry safely.'); };
export const adminArchiveProperty = async () => {};
export const reviewProperty = async () => {};
