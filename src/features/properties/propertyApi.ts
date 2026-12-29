import { supabase } from '../../lib/supabase';
import { getSessionCacheGeneration, queryClient } from '../../lib/queryClient';
import { propertyQueryKeyMatches } from './propertyCache';

export type PropertyApprovalStatus =
  | 'DRAFT'
  | 'PENDING_APPROVAL'
  | 'UNDER_REVIEW'
  | 'CORRECTIONS_REQUIRED'
  | 'RESUBMITTED'
  | 'APPROVED'
  | 'REJECTED'
  | 'SUSPENDED'
  | 'ARCHIVED';

export type PropertyLocationStatus =
  | 'NOT_SUBMITTED'
  | 'PENDING_VERIFICATION'
  | 'VERIFIED'
  | 'CORRECTIONS_REQUIRED'
  | 'REJECTED'
  | 'REVERIFICATION_REQUIRED';

export type PropertyListingStatus = 'NOT_LISTED' | 'PUBLISHED' | 'UNPUBLISHED' | 'SUSPENDED';
export type PropertyCategory = "Men's PG" | "Women's PG" | 'Co-living';

export interface PropertyLocation {
  country?: string;
  state?: string | null;
  city?: string | null;
  locality?: string | null;
  completeAddress?: string | null;
  buildingDoorNumber?: string | null;
  pinCode?: string | null;
  landmark?: string | null;
  latitude?: number | null;
  longitude?: number | null;
  gpsAccuracyMeters?: number | null;
  locationSource?: 'GPS' | 'MANUAL' | null;
  locationCapturedAt?: string | null;
  roadAccessType?: 'MAIN_ROAD' | 'INTERIOR_ROAD' | null;
  verificationStatus?: PropertyLocationStatus;
}

export type NearbyFacilityDistanceCode =
  | 'WITHIN_500M'
  | 'FROM_500M_TO_1KM'
  | 'FROM_1KM_TO_3KM'
  | 'FROM_3KM_TO_5KM'
  | 'ABOVE_5KM'
  | 'NOT_SPECIFIED';

export interface PropertyNearbyFacility {
  facilityCode: string;
  facilityName?: string;
  distanceCode: NearbyFacilityDistanceCode;
}

export interface PropertyPhoto {
  id: string;
  objectKey: string;
  publicObjectKey?: string | null;
  mediaUrl?: string | null;
  contentType: string;
  fileSizeBytes: number;
  imageWidth?: number | null;
  imageHeight?: number | null;
  sortOrder: number;
  isCover: boolean;
  uploadStatus: 'PENDING' | 'VERIFIED' | 'FAILED' | 'DELETE_PENDING' | 'DELETED';
  uploadExpiresAt?: string | null;
}

export interface PropertyAmenity {
  code: string;
  name: string;
}

export type PropertyAmenityCategory =
  | 'COMMON'
  | 'ROOM'
  | 'BATHROOM'
  | 'LAUNDRY'
  | 'SAFETY'
  | 'PARKING'
  | 'KITCHEN';

export type PropertyAmenitySettingValue = string | string[];
export type PropertyAmenitySettings = Record<string, Record<string, PropertyAmenitySettingValue>>;

export interface PropertyFoodSettings {
  foodAvailable: boolean;
  vegetarianAvailable: boolean;
  nonVegetarianAvailable: boolean;
  eggsAvailable?: boolean;
  jainAvailable?: boolean;
  breakfastAvailable?: boolean;
  lunchAvailable?: boolean;
  eveningSnacksAvailable?: boolean;
  dinnerAvailable?: boolean;
  foodCarriageAvailable: boolean;
  selfCookingAvailable: boolean;
  foodChargeMode?: 'INCLUDED' | 'SEPARATE' | 'NOT_APPLICABLE';
  foodType?: 'VEGETARIAN' | 'NON_VEGETARIAN' | 'BOTH';
  preparationType?: 'IN_HOUSE' | 'EXTERNAL_CATERING';
  servingMethod?: 'BUFFET' | 'FIXED_PORTIONS' | 'BOTH';
  additionalServings?: 'AVAILABLE' | 'LIMITED' | 'UNAVAILABLE';
  packedBreakfast?: boolean;
  packedLunch?: boolean;
  specialDietaryRequests?: boolean;
  sundayFoodAvailable?: boolean;
  publicHolidayFoodAvailable?: boolean;
  menuConfigurationMode?: 'NOT_CONFIGURED' | 'SAME_DAILY' | 'WEEKDAY_WEEKEND' | 'CUSTOM_SEVEN_DAY';
  mealTimingMode?: 'SAME_DAILY' | 'WEEKDAY_WEEKEND' | 'CUSTOM';
  defaultMealTimings?: Record<string, { start: string; end: string }>;
}

export type PropertyMealType = 'BREAKFAST' | 'LUNCH' | 'SNACKS' | 'DINNER';

export interface PropertyFoodMenuEntry {
  dayOfWeek: number;
  mealType: PropertyMealType;
  isAvailable: boolean;
  dishes: string[];
  description: string | null;
  dietaryType: 'VEGETARIAN' | 'NON_VEGETARIAN' | 'EGG' | 'JAIN' | 'MIXED' | 'NOT_SPECIFIED';
  startTime: string | null;
  endTime: string | null;
  isSpecial: boolean;
}

export interface PropertyRules {
  fullDayAccess: boolean;
  entryTime: string | null;
  exitTime: string | null;
  visitorPolicy: 'NOT_ALLOWED' | 'COMMON_AREAS_ONLY' | 'ALLOWED_WITH_HOURS' | 'ALLOWED';
  overnightGuestPolicy: 'NOT_ALLOWED' | 'PRIOR_APPROVAL' | 'ALLOWED';
  outsideFoodPolicy: 'ALLOWED' | 'NOT_ALLOWED' | 'COMMON_AREAS_ONLY';
  inRoomCookingAllowed: boolean;
  smokingAllowed: boolean;
  alcoholAllowed: boolean;
  petsAllowed: boolean;
  quietHoursStart: string | null;
  quietHoursEnd: string | null;
  noticePeriodDays: number;
  customRules: PropertyCustomRule[];
  lateNightEntryPolicy?: 'NOT_ALLOWED' | 'PRIOR_APPROVAL' | 'ALLOWED';
  nightShiftAccommodation?: boolean;
  familyVisitors?: boolean;
  visitorRegistration?: boolean;
  foodDeliveryAllowed?: boolean;
  personalRefrigeratorAllowed?: boolean;
  loudMusicAllowed?: boolean;
  roomDecorationsAllowed?: boolean;
  personalAppliancesAllowed?: boolean;
  roomSharingChangesAllowed?: boolean;
  commonAreaCleanlinessPolicy?: string | null;
  wasteDisposalPolicy?: string | null;
  minimumStay?: number | null;
  minimumStayUnit?: 'DAYS' | 'MONTHS' | null;
  rentDueDay?: number | null;
  gracePeriodDays?: number | null;
  electricityChargesMode?: 'INCLUDED' | 'SEPARATE' | null;
  waterChargesMode?: 'INCLUDED' | 'SEPARATE' | null;
  maintenanceChargesMode?: 'INCLUDED' | 'SEPARATE' | null;
  depositRefundPeriodDays?: number | null;
  earlyCheckoutPolicy?: string | null;
  rentRefundPolicy?: string | null;
  roomTransferPolicy?: string | null;
}

export interface PropertyCustomRule {
  title: string;
  description: string;
}

export interface PropertyServiceTiming {
  serviceCode: string;
  timingMode: 'AVAILABLE_24_HOURS' | 'FIXED_HOURS' | 'NOT_APPLICABLE' | 'CUSTOM';
  startTime: string | null;
  endTime: string | null;
  schedule: Record<string, unknown>;
}

export interface PropertyReviewHistoryItem {
  id?: string;
  submissionVersion: number;
  reviewStatus: string;
  submittedAt: string;
  reviewedAt?: string | null;
  reviewedBy?: string | null;
  reviewReason?: string | null;
  correctionNotes?: string | null;
  snapshot?: Record<string, unknown>;
}

export interface PropertyRecord {
  id: string;
  propertyCode: string;
  propertyName: string | null;
  propertyCategory: PropertyCategory | null;
  accommodationType?: 'PG' | 'HOSTEL' | 'CO_LIVING' | null;
  establishedYear?: number | null;
  managedBy?: 'OWNER' | 'MANAGER' | null;
  contactPersonName: string | null;
  primaryMobile: string | null;
  alternateMobile?: string | null;
  whatsappContact?: string | null;
  preferredContactHours?: string | null;
  propertyVisitingHours?: string | null;
  description: string;
  approvalStatus: PropertyApprovalStatus;
  archivedAt?: string | null;
  listingStatus: PropertyListingStatus;
  publicationStatus?: string;
  submittedAt?: string | null;
  approvedAt?: string | null;
  submissionVersion: number;
  revisionId?: string;
  revisionUpdatedAt?: string;
  requestType?: 'NEW_PROPERTY' | 'PROPERTY_UPDATE';
  revisionComparison?: {
    baseRevision: Record<string, unknown> | null;
    submittedRevision: Record<string, unknown>;
    changedPaths: string[];
  };
  createdAt: string;
  location: PropertyLocation | null;
  amenities: PropertyAmenity[];
  amenitySettings?: PropertyAmenitySettings;
  nearbyFacilities?: PropertyNearbyFacility[];
  food: PropertyFoodSettings | null;
  foodMenu?: PropertyFoodMenuEntry[];
  rules?: PropertyRules | null;
  serviceTimings?: PropertyServiceTiming[];
  photos: PropertyPhoto[];
  reviewHistory?: PropertyReviewHistoryItem[];
  revisionHistoryCount?: number;
  verificationRequestCount?: number;
  pendingVerificationRequest?: {
    id: string;
    submissionVersion: number;
    reviewStatus: string;
    submittedAt: string;
    reviewReason: string | null;
    correctionNotes: string | null;
  } | null;
  statusHistory?: Array<{
    actionType: string;
    previousStatus: string;
    newStatus: string;
    reason?: string | null;
    actorUserId: string;
    createdAt: string;
  }>;
  ownerName?: string;
  ownerMobile?: string;
  ownerEmail?: string;
  photoCount?: number;
  qrStatus?: PropertyQrStatus;
  onboardingEligible?: boolean;
}

export type PropertyQrStatus = 'NOT_GENERATED' | 'PENDING' | 'READY' | 'FAILED';

export interface PropertyQrMetadata {
  propertyId: string;
  propertyCode: string;
  propertyName: string | null;
  status: PropertyQrStatus;
  token?: string | null;
  imageUrl: string | null;
  onboardingUrl: string | null;
  generatedAt: string | null;
  onboardingEligible: boolean;
}

export interface PropertyQrGenerationResult {
  propertyId: string;
  status: 'READY' | 'GENERATING' | 'CLAIMED';
  metadata: PropertyQrMetadata;
}

export interface PublicPropertyQrResolution {
  available: boolean;
  propertyName?: string;
  propertyCode?: string;
  city?: string;
  locality?: string;
  message?: string;
}

export interface PropertyAmenityOption {
  amenityCode: string;
  amenityName: string;
  category: PropertyAmenityCategory;
  iconName: string;
  displayOrder: number;
}

export interface PropertyNearbyFacilityOption {
  facilityCode: string;
  facilityName: string;
  displayOrder: number;
}

export interface PropertyDraftData {
  property_name: string;
  property_category: PropertyCategory;
  accommodation_type: 'PG' | 'HOSTEL' | 'CO_LIVING';
  established_year: number | null;
  managed_by: 'OWNER' | 'MANAGER';
  contact_person_name: string;
  primary_mobile: string;
  alternate_mobile: string;
  whatsapp_contact: string;
  preferred_contact_hours: string;
  property_visiting_hours: string;
  description: string;
  location: {
    state: string;
    city: string;
    locality: string;
    complete_address: string;
    building_door_number: string;
    pin_code: string;
    landmark: string;
    latitude: number | null;
    longitude: number | null;
    gps_accuracy_meters: number | null;
    location_source: 'GPS' | 'MANUAL' | null;
    location_captured_at: string | null;
    road_access_type: 'MAIN_ROAD' | 'INTERIOR_ROAD' | null;
  };
  amenity_codes: string[];
  amenity_settings: PropertyAmenitySettings;
  nearby_facilities: Array<{
    facility_code: string;
    distance_code: NearbyFacilityDistanceCode;
  }>;
  food: {
    food_available: boolean;
    vegetarian_available: boolean;
    non_vegetarian_available: boolean;
    eggs_available: boolean;
    jain_available: boolean;
    breakfast_available: boolean;
    lunch_available: boolean;
    evening_snacks_available: boolean;
    dinner_available: boolean;
    food_carriage_available: boolean;
    self_cooking_available: boolean;
    food_charge_mode: 'INCLUDED' | 'SEPARATE' | 'NOT_APPLICABLE';
    food_type: 'VEGETARIAN' | 'NON_VEGETARIAN' | 'BOTH';
    preparation_type: 'IN_HOUSE' | 'EXTERNAL_CATERING';
    serving_method: 'BUFFET' | 'FIXED_PORTIONS' | 'BOTH';
    additional_servings: 'AVAILABLE' | 'LIMITED' | 'UNAVAILABLE';
    packed_breakfast: boolean;
    packed_lunch: boolean;
    special_dietary_requests: boolean;
    sunday_food_available: boolean;
    public_holiday_food_available: boolean;
    menu_configuration_mode: 'NOT_CONFIGURED' | 'SAME_DAILY' | 'WEEKDAY_WEEKEND' | 'CUSTOM_SEVEN_DAY';
    meal_timing_mode: 'SAME_DAILY' | 'WEEKDAY_WEEKEND' | 'CUSTOM';
    default_meal_timings: Record<string, { start: string; end: string }>;
  };
  food_menu: Array<{
    day_of_week: number;
    meal_type: PropertyMealType;
    is_available: boolean;
    dishes: string[];
    description: string | null;
    dietary_type: PropertyFoodMenuEntry['dietaryType'];
    start_time: string | null;
    end_time: string | null;
    is_special: boolean;
  }>;
  rules: {
    full_day_access: boolean;
    entry_time: string | null;
    exit_time: string | null;
    visitor_policy: PropertyRules['visitorPolicy'];
    overnight_guest_policy: PropertyRules['overnightGuestPolicy'];
    outside_food_policy: PropertyRules['outsideFoodPolicy'];
    in_room_cooking_allowed: boolean;
    smoking_allowed: boolean;
    alcohol_allowed: boolean;
    pets_allowed: boolean;
    quiet_hours_start: string | null;
    quiet_hours_end: string | null;
    notice_period_days: number;
    custom_rules: PropertyCustomRule[];
    late_night_entry_policy?: NonNullable<PropertyRules['lateNightEntryPolicy']> | null;
    night_shift_accommodation?: boolean | null;
    family_visitors?: boolean | null;
    visitor_registration?: boolean | null;
    food_delivery_allowed?: boolean | null;
    personal_refrigerator_allowed?: boolean | null;
    loud_music_allowed?: boolean | null;
    room_decorations_allowed?: boolean | null;
    personal_appliances_allowed?: boolean | null;
    room_sharing_changes_allowed?: boolean | null;
    common_area_cleanliness_policy?: string | null;
    waste_disposal_policy?: string | null;
    minimum_stay?: number | null;
    minimum_stay_unit?: 'DAYS' | 'MONTHS' | null;
    rent_due_day?: number | null;
    grace_period_days?: number | null;
    electricity_charges_mode?: 'INCLUDED' | 'SEPARATE' | null;
    water_charges_mode?: 'INCLUDED' | 'SEPARATE' | null;
    maintenance_charges_mode?: 'INCLUDED' | 'SEPARATE' | null;
    deposit_refund_period_days?: number | null;
    early_checkout_policy?: string | null;
    rent_refund_policy?: string | null;
    room_transfer_policy?: string | null;
  };
  service_timings: Array<{
    service_code: string;
    timing_mode: PropertyServiceTiming['timingMode'];
    start_time: string | null;
    end_time: string | null;
    schedule: Record<string, unknown>;
  }>;
}

export interface InitialPropertyRegistrationData {
  initial_registration: true;
  property_name: string;
  property_category: PropertyCategory;
  contact_person_name: string;
  primary_mobile: string;
  location: {
    state: string;
    city: string;
    locality: string;
    complete_address: string;
    pin_code: string;
    latitude: number | null;
    longitude: number | null;
    gps_accuracy_meters: number | null;
    location_source: 'GPS' | 'MANUAL' | null;
    location_captured_at: string | null;
  };
}

interface OwnerPropertiesResponse {
  items: PropertyRecord[];
  totalCount: number;
  statusCounts?: Record<string, number>;
}

interface PropertyPageResponse {
  items: PropertyRecord[];
  totalCount: number;
}

export interface PublicPropertyRecord {
  qr?: PropertyQrMetadata;
  id: string;
  propertyCode: string;
  propertyName: string;
  propertyCategory: PropertyCategory;
  description: string;
  location: {
    state: string;
    city: string;
    locality: string;
    completeAddress: string;
    pinCode: string;
    landmark: string | null;
    latitude: number;
    longitude: number;
  };
  amenities: PropertyAmenity[];
  amenitySettings?: PropertyAmenitySettings;
  nearbyFacilities?: Array<{
    facility_code: string;
    distance_code: NearbyFacilityDistanceCode;
  }>;
  food: PropertyFoodSettings | null;
  foodMenu?: PropertyFoodMenuEntry[];
  rules?: PropertyRules | null;
  serviceTimings?: PropertyServiceTiming[];
  photos: Array<{
    id: string;
    mediaUrl: string;
    sortOrder: number;
    isCover: boolean;
  }>;
  ratingSummary?: {
    overallAverage: number | null;
    totalRatings: number;
    writtenReviews: number;
    positivePercentage: number | null;
    categories: Record<string, { average: number | null; count: number }>;
    distribution: Record<string, number>;
  };
}

interface PublicPropertyPageResponse {
  items: PublicPropertyRecord[];
  totalCount: number;
}

function throwOnError(error: { message: string } | null): void {
  if (error) throw new Error(error.message);
}

const RPC_CACHE_TTL_MS = 15_000;

interface PrivatePhotoUrlCacheEntry {
  url: string;
  expiresAt: number | null;
  isPublic: boolean;
}

function privatePhotoQueryKey(userId: string, photoId: string) {
  return ['property-private-media', userId, photoId] as const;
}

function toPrivatePhotoCacheEntry(result: {
  url: string;
  expiresInSeconds?: number;
  isPublic?: boolean;
  requestedAt?: number;
}): PrivatePhotoUrlCacheEntry {
  return {
    url: result.url,
    isPublic: result.isPublic === true,
    expiresAt: typeof result.expiresInSeconds === 'number'
      ? (result.requestedAt ?? Date.now()) + result.expiresInSeconds * 1000
      : null,
  };
}

function isPrivatePhotoCacheEntryFresh(entry: PrivatePhotoUrlCacheEntry | undefined): boolean {
  return Boolean(entry && (entry.isPublic || (
    entry.expiresAt !== null && entry.expiresAt > Date.now() + 30_000
  )));
}

export async function cachedRpc<T>(
  name: string,
  args: Record<string, unknown>,
  ttlMs = RPC_CACHE_TTL_MS,
): Promise<T> {
  const generation = getSessionCacheGeneration();
  const { data: { session } } = await supabase.auth.getSession();
  if (generation !== getSessionCacheGeneration()) throw new Error('Account changed. Retry the request.');
  const userId = session?.user.id ?? 'anonymous';
  return queryClient.fetchQuery({
    queryKey: ['property', userId, name, args],
    staleTime: ttlMs,
    gcTime: Math.max(ttlMs, 5 * 60_000),
    retry: false,
    queryFn: async ({ signal }) => {
      const { data, error } = await supabase.rpc(name, args).abortSignal(signal);
      throwOnError(error);
      return data as T;
    },
  });
}

async function attachPropertyQrStatuses<T extends { items: PropertyRecord[] }>(result: T): Promise<T> {
  if (!result.items.length) return result;
  const statuses = await cachedRpc<Array<{
    propertyId: string;
    status: PropertyQrStatus;
    onboardingEligible: boolean;
  }>>('get_property_qr_status_v1', {
    p_property_ids: result.items.map((property) => property.id),
  });
  const byId = new Map(statuses.map((item) => [item.propertyId, item]));
  return {
    ...result,
    items: result.items.map((property) => ({
      ...property,
      qrStatus: byId.get(property.id)?.status ?? 'NOT_GENERATED',
      onboardingEligible: byId.get(property.id)?.onboardingEligible ?? false,
    })),
  };
}

function invalidatePropertyQueries(): void {
  void queryClient.invalidateQueries({ queryKey: ['property'] });
  queryClient.removeQueries({ queryKey: ['property-private-media'] });
  queryClient.removeQueries({ queryKey: ['property-private-media-batch'] });
}

export function invalidatePropertyQueriesForProperty(
  propertyId: string,
  revisionId?: string,
): void {
  void queryClient.invalidateQueries({
    predicate: (query) => propertyQueryKeyMatches(
      query.queryKey as readonly unknown[],
      propertyId,
      revisionId,
    ),
  });
}

export class PropertyFunctionError extends Error {
  constructor(
    message: string,
    readonly code: string,
    readonly status: number,
  ) {
    super(message);
    this.name = 'PropertyFunctionError';
  }
}

/**
 * Thrown by savePropertyDraft when the RPC rejects the payload with a
 * validation error (HTTP 400 / errcode 22023), so callers can distinguish
 * invalid form data from transient server or network failures.
 */
export class PropertyDraftValidationError extends Error {
  constructor(message: string) {
    super(message);
    this.name = 'PropertyDraftValidationError';
  }
}

export async function listOwnerProperties(
  limit = 20,
  offset = 0,
  propertyId: string | null = null,
): Promise<OwnerPropertiesResponse> {
  const rpcName = propertyId ? 'owner_list_properties_v3' : 'owner_list_property_summaries';
  const result = await cachedRpc<OwnerPropertiesResponse>(rpcName, {
    p_limit: limit,
    p_offset: offset,
    ...(propertyId ? { p_property_id: propertyId } : {}),
  });
  return attachPropertyQrStatuses(result);
}

export async function listOwnerPropertySummaries(options: {
  limit: number;
  offset: number;
  search?: string;
  status?: string;
  propertyId?: string;
}): Promise<OwnerPropertiesResponse> {
  const result = await cachedRpc<OwnerPropertiesResponse>('owner_list_property_summaries_v2', {
    p_limit: Math.min(50, Math.max(1, Math.trunc(options.limit))),
    p_offset: Math.max(0, Math.trunc(options.offset)),
    p_search: options.search?.trim() || null,
    p_status: options.status || 'ALL',
    p_property_id: options.propertyId || null,
  });
  return attachPropertyQrStatuses(result);
}

export type OwnerPropertyModuleName = 'PROPERTY_SETTINGS' | 'FOOD' | 'RULES' | 'FACILITIES';

export interface OwnerPropertyModuleResult {
  property: PropertyRecord;
  module: OwnerPropertyModuleName;
  data: Record<string, unknown>;
}

function objectValue(value: unknown): Record<string, unknown> {
  return value !== null && typeof value === 'object' && !Array.isArray(value)
    ? value as Record<string, unknown>
    : {};
}

function stringValue(value: unknown): string | null {
  return typeof value === 'string' ? value : null;
}

function numberValue(value: unknown): number | null {
  return typeof value === 'number' && Number.isFinite(value) ? value : null;
}

function modulePropertyRecord(
  summaryValue: unknown,
  module: OwnerPropertyModuleName,
  data: Record<string, unknown>,
): PropertyRecord {
  const summary = objectValue(summaryValue);
  const location = objectValue(data.location);
  const rawAmenities = Array.isArray(data.amenity_codes) ? data.amenity_codes : [];
  const rawNearby = Array.isArray(data.nearby_facilities) ? data.nearby_facilities : [];
  const rawPhotos = Array.isArray(data.photos) ? data.photos : [];
  const rawFood = !Object.prototype.hasOwnProperty.call(data, 'food') || data.food === null
    ? null
    : objectValue(data.food);
  const rawRules = !Object.prototype.hasOwnProperty.call(data, 'rules') || data.rules === null
    ? null
    : objectValue(data.rules);
  const pick = (source: Record<string, unknown>, snake: string, camel: string): unknown =>
    source[snake] ?? source[camel];
  const food: PropertyFoodSettings | null = rawFood === null ? null : {
    foodAvailable: pick(rawFood, 'food_available', 'foodAvailable') === true,
    vegetarianAvailable: pick(rawFood, 'vegetarian_available', 'vegetarianAvailable') === true,
    nonVegetarianAvailable: pick(rawFood, 'non_vegetarian_available', 'nonVegetarianAvailable') === true,
    eggsAvailable: pick(rawFood, 'eggs_available', 'eggsAvailable') === true,
    jainAvailable: pick(rawFood, 'jain_available', 'jainAvailable') === true,
    breakfastAvailable: pick(rawFood, 'breakfast_available', 'breakfastAvailable') === true,
    lunchAvailable: pick(rawFood, 'lunch_available', 'lunchAvailable') === true,
    eveningSnacksAvailable: pick(rawFood, 'evening_snacks_available', 'eveningSnacksAvailable') === true,
    dinnerAvailable: pick(rawFood, 'dinner_available', 'dinnerAvailable') === true,
    foodCarriageAvailable: pick(rawFood, 'food_carriage_available', 'foodCarriageAvailable') === true,
    selfCookingAvailable: pick(rawFood, 'self_cooking_available', 'selfCookingAvailable') === true,
    foodChargeMode: stringValue(pick(rawFood, 'food_charge_mode', 'foodChargeMode')) as PropertyFoodSettings['foodChargeMode'],
    foodType: stringValue(pick(rawFood, 'food_type', 'foodType')) as PropertyFoodSettings['foodType'],
    preparationType: stringValue(pick(rawFood, 'preparation_type', 'preparationType')) as PropertyFoodSettings['preparationType'],
    servingMethod: stringValue(pick(rawFood, 'serving_method', 'servingMethod')) as PropertyFoodSettings['servingMethod'],
    additionalServings: stringValue(pick(rawFood, 'additional_servings', 'additionalServings')) as PropertyFoodSettings['additionalServings'],
    packedBreakfast: pick(rawFood, 'packed_breakfast', 'packedBreakfast') === true,
    packedLunch: pick(rawFood, 'packed_lunch', 'packedLunch') === true,
    specialDietaryRequests: pick(rawFood, 'special_dietary_requests', 'specialDietaryRequests') === true,
    sundayFoodAvailable: pick(rawFood, 'sunday_food_available', 'sundayFoodAvailable') === true,
    publicHolidayFoodAvailable: pick(rawFood, 'public_holiday_food_available', 'publicHolidayFoodAvailable') === true,
    menuConfigurationMode: stringValue(pick(rawFood, 'menu_configuration_mode', 'menuConfigurationMode')) as PropertyFoodSettings['menuConfigurationMode'],
    mealTimingMode: stringValue(pick(rawFood, 'meal_timing_mode', 'mealTimingMode')) as PropertyFoodSettings['mealTimingMode'],
    defaultMealTimings: objectValue(pick(rawFood, 'default_meal_timings', 'defaultMealTimings')) as PropertyFoodSettings['defaultMealTimings'],
  };
  const rules: PropertyRules | null = rawRules === null ? null : {
    fullDayAccess: pick(rawRules, 'full_day_access', 'fullDayAccess') === true,
    entryTime: stringValue(pick(rawRules, 'entry_time', 'entryTime')),
    exitTime: stringValue(pick(rawRules, 'exit_time', 'exitTime')),
    visitorPolicy: stringValue(pick(rawRules, 'visitor_policy', 'visitorPolicy')) as PropertyRules['visitorPolicy'],
    overnightGuestPolicy: stringValue(pick(rawRules, 'overnight_guest_policy', 'overnightGuestPolicy')) as PropertyRules['overnightGuestPolicy'],
    outsideFoodPolicy: stringValue(pick(rawRules, 'outside_food_policy', 'outsideFoodPolicy')) as PropertyRules['outsideFoodPolicy'],
    inRoomCookingAllowed: pick(rawRules, 'in_room_cooking_allowed', 'inRoomCookingAllowed') === true,
    smokingAllowed: pick(rawRules, 'smoking_allowed', 'smokingAllowed') === true,
    alcoholAllowed: pick(rawRules, 'alcohol_allowed', 'alcoholAllowed') === true,
    petsAllowed: pick(rawRules, 'pets_allowed', 'petsAllowed') === true,
    quietHoursStart: stringValue(pick(rawRules, 'quiet_hours_start', 'quietHoursStart')),
    quietHoursEnd: stringValue(pick(rawRules, 'quiet_hours_end', 'quietHoursEnd')),
    noticePeriodDays: numberValue(pick(rawRules, 'notice_period_days', 'noticePeriodDays')) ?? 30,
    customRules: Array.isArray(pick(rawRules, 'custom_rules', 'customRules'))
      ? (pick(rawRules, 'custom_rules', 'customRules') as unknown[]).map((value) => objectValue(value))
        .filter((rule) => typeof rule.title === 'string' && typeof rule.description === 'string')
        .map((rule) => ({ title: rule.title as string, description: rule.description as string }))
      : [],
    lateNightEntryPolicy: stringValue(pick(rawRules, 'late_night_entry_policy', 'lateNightEntryPolicy')) as PropertyRules['lateNightEntryPolicy'],
    nightShiftAccommodation: pick(rawRules, 'night_shift_accommodation', 'nightShiftAccommodation') === true,
    familyVisitors: pick(rawRules, 'family_visitors', 'familyVisitors') === true,
    visitorRegistration: pick(rawRules, 'visitor_registration', 'visitorRegistration') === true,
    foodDeliveryAllowed: pick(rawRules, 'food_delivery_allowed', 'foodDeliveryAllowed') === true,
    personalRefrigeratorAllowed: pick(rawRules, 'personal_refrigerator_allowed', 'personalRefrigeratorAllowed') === true,
    loudMusicAllowed: pick(rawRules, 'loud_music_allowed', 'loudMusicAllowed') === true,
    roomDecorationsAllowed: pick(rawRules, 'room_decorations_allowed', 'roomDecorationsAllowed') === true,
    personalAppliancesAllowed: pick(rawRules, 'personal_appliances_allowed', 'personalAppliancesAllowed') === true,
    roomSharingChangesAllowed: pick(rawRules, 'room_sharing_changes_allowed', 'roomSharingChangesAllowed') === true,
    commonAreaCleanlinessPolicy: stringValue(pick(rawRules, 'common_area_cleanliness_policy', 'commonAreaCleanlinessPolicy')),
    wasteDisposalPolicy: stringValue(pick(rawRules, 'waste_disposal_policy', 'wasteDisposalPolicy')),
    minimumStay: numberValue(pick(rawRules, 'minimum_stay', 'minimumStay')),
    minimumStayUnit: stringValue(pick(rawRules, 'minimum_stay_unit', 'minimumStayUnit')) as PropertyRules['minimumStayUnit'],
    rentDueDay: numberValue(pick(rawRules, 'rent_due_day', 'rentDueDay')),
    gracePeriodDays: numberValue(pick(rawRules, 'grace_period_days', 'gracePeriodDays')),
    electricityChargesMode: stringValue(pick(rawRules, 'electricity_charges_mode', 'electricityChargesMode')) as PropertyRules['electricityChargesMode'],
    waterChargesMode: stringValue(pick(rawRules, 'water_charges_mode', 'waterChargesMode')) as PropertyRules['waterChargesMode'],
    maintenanceChargesMode: stringValue(pick(rawRules, 'maintenance_charges_mode', 'maintenanceChargesMode')) as PropertyRules['maintenanceChargesMode'],
    depositRefundPeriodDays: numberValue(pick(rawRules, 'deposit_refund_period_days', 'depositRefundPeriodDays')),
    earlyCheckoutPolicy: stringValue(pick(rawRules, 'early_checkout_policy', 'earlyCheckoutPolicy')),
    rentRefundPolicy: stringValue(pick(rawRules, 'rent_refund_policy', 'rentRefundPolicy')),
    roomTransferPolicy: stringValue(pick(rawRules, 'room_transfer_policy', 'roomTransferPolicy')),
  };
  const rawMenu = Array.isArray(data.food_menu) ? data.food_menu : [];
  const foodMenu = rawMenu.map((value) => {
    const entry = objectValue(value);
    return {
      dayOfWeek: numberValue(pick(entry, 'day_of_week', 'dayOfWeek')) ?? 0,
      mealType: stringValue(pick(entry, 'meal_type', 'mealType')) as PropertyMealType,
      isAvailable: pick(entry, 'is_available', 'isAvailable') === true,
      dishes: Array.isArray(entry.dishes) ? entry.dishes.filter((dish): dish is string => typeof dish === 'string') : [],
      description: stringValue(entry.description),
      dietaryType: stringValue(pick(entry, 'dietary_type', 'dietaryType')) as PropertyFoodMenuEntry['dietaryType'],
      startTime: stringValue(pick(entry, 'start_time', 'startTime')),
      endTime: stringValue(pick(entry, 'end_time', 'endTime')),
      isSpecial: pick(entry, 'is_special', 'isSpecial') === true,
    };
  });
  const rawTimings = Array.isArray(data.service_timings) ? data.service_timings : [];
  const serviceTimings = rawTimings.map((value) => {
    const timing = objectValue(value);
    return {
      serviceCode: String(pick(timing, 'service_code', 'serviceCode') ?? ''),
      timingMode: stringValue(pick(timing, 'timing_mode', 'timingMode')) as PropertyServiceTiming['timingMode'],
      startTime: stringValue(pick(timing, 'start_time', 'startTime')),
      endTime: stringValue(pick(timing, 'end_time', 'endTime')),
      schedule: objectValue(timing.schedule),
    };
  });

  return {
    id: String(summary.id ?? ''),
    propertyCode: String(summary.propertyCode ?? ''),
    propertyName: stringValue(data.property_name) ?? stringValue(summary.propertyName),
    propertyCategory: (stringValue(data.property_category) ?? stringValue(summary.propertyCategory)) as PropertyCategory | null,
    contactPersonName: stringValue(data.contact_person_name),
    primaryMobile: stringValue(data.primary_mobile),
    alternateMobile: stringValue(data.alternate_mobile),
    accommodationType: stringValue(data.accommodation_type) as PropertyRecord['accommodationType'],
    establishedYear: numberValue(data.established_year),
    managedBy: stringValue(data.managed_by) as PropertyRecord['managedBy'],
    whatsappContact: stringValue(data.whatsapp_contact),
    preferredContactHours: stringValue(data.preferred_contact_hours),
    propertyVisitingHours: stringValue(data.property_visiting_hours),
    description: stringValue(data.description) ?? '',
    approvalStatus: String(summary.approvalStatus) as PropertyApprovalStatus,
    listingStatus: String(summary.listingStatus) as PropertyListingStatus,
    publicationStatus: stringValue(summary.publicationStatus) ?? undefined,
    submissionVersion: numberValue(summary.submissionVersion) ?? 0,
    revisionId: stringValue(summary.revisionId) ?? undefined,
    revisionUpdatedAt: stringValue(summary.revisionUpdatedAt) ?? undefined,
    createdAt: String(summary.createdAt ?? ''),
    location: 'location' in data ? {
      country: stringValue(location.country) ?? undefined,
      state: stringValue(location.state),
      city: stringValue(location.city),
      locality: stringValue(location.locality),
      completeAddress: stringValue(pick(location, 'complete_address', 'completeAddress')),
      buildingDoorNumber: stringValue(pick(location, 'building_door_number', 'buildingDoorNumber')),
      pinCode: stringValue(pick(location, 'pin_code', 'pinCode')),
      landmark: stringValue(location.landmark),
      latitude: numberValue(location.latitude),
      longitude: numberValue(location.longitude),
      gpsAccuracyMeters: numberValue(pick(location, 'gps_accuracy_meters', 'gpsAccuracyMeters')),
      locationSource: stringValue(pick(location, 'location_source', 'locationSource')) as PropertyLocation['locationSource'],
      locationCapturedAt: stringValue(pick(location, 'location_captured_at', 'locationCapturedAt')),
      roadAccessType: stringValue(pick(location, 'road_access_type', 'roadAccessType')) as PropertyLocation['roadAccessType'],
      verificationStatus: 'PENDING_VERIFICATION',
    } : null,
    amenities: rawAmenities.filter((code): code is string => typeof code === 'string').map((code) => ({ code, name: code })),
    amenitySettings: objectValue(data.amenity_settings) as PropertyAmenitySettings,
    nearbyFacilities: rawNearby.map((value) => {
      const item = objectValue(value);
      return {
        facilityCode: String(pick(item, 'facility_code', 'facilityCode') ?? ''),
        distanceCode: String(pick(item, 'distance_code', 'distanceCode') ?? 'NOT_SPECIFIED') as NearbyFacilityDistanceCode,
      };
    }),
    food,
    foodMenu,
    rules,
    serviceTimings,
    photos: rawPhotos.map((value) => {
      const photo = objectValue(value);
      return {
        id: String(photo.id ?? ''),
        objectKey: String(pick(photo, 'object_key', 'objectKey') ?? ''),
        mediaUrl: stringValue(pick(photo, 'media_url', 'mediaUrl')),
        contentType: String(pick(photo, 'content_type', 'contentType') ?? ''),
        fileSizeBytes: numberValue(pick(photo, 'file_size_bytes', 'fileSizeBytes')) ?? 0,
        imageWidth: numberValue(pick(photo, 'image_width', 'imageWidth')),
        imageHeight: numberValue(pick(photo, 'image_height', 'imageHeight')),
        sortOrder: numberValue(pick(photo, 'sort_order', 'sortOrder')) ?? 0,
        isCover: pick(photo, 'is_cover', 'isCover') === true,
        uploadStatus: String(pick(photo, 'upload_status', 'uploadStatus')) as PropertyPhoto['uploadStatus'],
        uploadExpiresAt: stringValue(pick(photo, 'upload_expires_at', 'uploadExpiresAt')),
      };
    }),
  };
}

export async function getOwnerPropertyModule(
  propertyId: string,
  module: OwnerPropertyModuleName,
): Promise<OwnerPropertyModuleResult> {
  const result = await cachedRpc<{
    property: Record<string, unknown>;
    module: OwnerPropertyModuleName;
    data: Record<string, unknown>;
  }>('owner_get_property_module_v1', {
    p_property_id: propertyId,
    p_module: module,
  });
  if (!result || result.module !== module || !result.property || !result.data) {
    throw new Error('Supabase returned an invalid property module response.');
  }
  return {
    ...result,
    property: modulePropertyRecord(result.property, module, result.data),
  };
}

export async function saveOwnerPropertyModule(
  propertyId: string,
  module: OwnerPropertyModuleName,
  expectedRevisionId: string,
  expectedRevisionUpdatedAt: string,
  patch: Record<string, unknown>,
): Promise<{ revisionId: string; revisionUpdatedAt?: string }> {
  const { data, error } = module === 'FOOD'
    ? await supabase.rpc('owner_save_property_food_module_v1', {
      p_property_id: propertyId,
      p_expected_revision_id: expectedRevisionId,
      p_expected_revision_updated_at: expectedRevisionUpdatedAt,
      p_patch: patch,
    })
    : await supabase.rpc('owner_save_property_module_v1', {
      p_property_id: propertyId,
      p_module: module,
      p_expected_revision_id: expectedRevisionId,
      p_expected_revision_updated_at: expectedRevisionUpdatedAt,
      p_patch: patch,
    });
  throwOnError(error);
  if (typeof data !== 'string') throw new Error('Supabase did not return a property revision id.');
  invalidatePropertyQueriesForProperty(propertyId);
  const refreshed = await getOwnerPropertyModule(propertyId, module);
  return {
    revisionId: data,
    revisionUpdatedAt: refreshed.property.revisionUpdatedAt,
  };
}

export async function listAmenities(): Promise<PropertyAmenityOption[]> {
  const rows = await cachedRpc<Array<{
    amenity_code: string; amenity_name: string; category: PropertyAmenityCategory;
    icon_name: string; display_order: number;
  }>>('get_active_amenities', {}, 60_000);
  return rows.map((row) => ({
    amenityCode: row.amenity_code, amenityName: row.amenity_name,
    category: row.category, iconName: row.icon_name, displayOrder: row.display_order,
  }));
}

export async function listNearbyFacilities(): Promise<PropertyNearbyFacilityOption[]> {
  const rows = await cachedRpc<Array<{
    facility_code: string; facility_name: string; display_order: number;
  }>>('get_active_nearby_facilities', {}, 60_000);
  return rows.map((row) => ({
    facilityCode: row.facility_code,
    facilityName: row.facility_name,
    displayOrder: row.display_order,
  }));
}

export async function savePropertyDraft(
  propertyId: string | null,
  requestId: string,
  data: PropertyDraftData | InitialPropertyRegistrationData,
): Promise<string> {
  const { data: result, error } = await supabase.rpc('owner_save_property_draft_v6', {
    p_property_id: propertyId,
    p_draft_request_id: requestId,
    p_data: data,
  });
  if (error) {
    // HTTP 400 from the RPC means a validation error in the payload (errcode 22023).
    // Wrap it so callers can distinguish it from transient network failures.
    const isValidation = (error as { status?: number }).status === 400
      || error.message.includes('boolean')
      || error.message.includes('invalid')
      || error.message.includes('Invalid')
      || error.message.includes('required')
      || error.message.includes('must');
    if (isValidation) throw new PropertyDraftValidationError(error.message);
    throw new Error(error.message);
  }
  if (typeof result !== 'string') throw new Error('Supabase did not return a property id.');
  invalidatePropertyQueriesForProperty(result);
  return result;
}

export async function findOwnerDraftByRequest(requestId: string): Promise<string | null> {
  const { data, error } = await supabase.rpc('owner_find_property_draft', {
    p_draft_request_id: requestId,
  });
  throwOnError(error);
  if (data !== null && typeof data !== 'string') {
    throw new Error('Supabase returned an invalid draft identifier.');
  }
  return data;
}

export async function getOwnerPropertyRevisionStatus(propertyId: string): Promise<{
  approvedRevisionId: string | null;
  draftRevisionId: string | null;
  pendingRevisionId: string | null;
  approvedRevisionNumber: number | null;
  draftRevisionNumber: number | null;
  pendingRevisionNumber: number | null;
  pendingStatus: string | null;
  pendingSubmittedAt: string | null;
  pendingReviewReason: string | null;
} | null> {
  return cachedRpc('owner_get_property_revision_status', { p_property_id: propertyId });
}

export async function submitProperty(propertyId: string): Promise<number> {
  const { data, error } = await supabase.rpc('submit_property_revision_v6', {
    p_property_id: propertyId,
  });
  throwOnError(error);
  if (typeof data !== 'number') throw new Error('Supabase did not return the submission version.');
  invalidatePropertyQueriesForProperty(propertyId);
  return data;
}

export async function deletePropertyDraft(propertyId: string): Promise<void> {
  const { error } = await supabase.rpc('owner_delete_property_draft', { p_property_id: propertyId });
  throwOnError(error);
  invalidatePropertyQueriesForProperty(propertyId);
}

export async function archiveProperty(propertyId: string): Promise<void> {
  const { error } = await supabase.rpc('owner_archive_property', { p_property_id: propertyId });
  throwOnError(error);
  // Full cache bust so the archived property disappears from owner dashboard,
  // public listings and search results immediately.
  invalidatePropertyQueries();
}

export async function adminArchiveProperty(propertyId: string, reason: string): Promise<void> {
  const { error } = await supabase.rpc('admin_archive_property_v1', { p_property_id: propertyId, p_reason: reason });
  throwOnError(error);
  invalidatePropertyQueriesForProperty(propertyId);
}

export async function adminPermanentlyDeleteProperty(
  propertyId: string,
  reason: string,
  propertyCode: string,
  confirmed: boolean,
): Promise<void> {
  const request = {
    propertyId: propertyId.trim().toLowerCase(),
    reason: reason.trim(),
    propertyCode,
    confirmed: confirmed === true,
  };
  if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(request.propertyId)) {
    throw new PropertyFunctionError('A valid property UUID is required.', 'invalid_delete_request', 400);
  }
  if (request.reason.length < 10 || request.reason.length > 2000) {
    throw new PropertyFunctionError('The deletion reason must contain 10 to 2000 characters.', 'invalid_delete_request', 400);
  }
  if (!request.propertyCode.trim() || !request.confirmed) {
    throw new PropertyFunctionError('Enter the exact property code and confirm permanent deletion.', 'invalid_delete_request', 400);
  }
  let { data: { session }, error } = await supabase.auth.getSession();
  if (session && (session.expires_at ?? 0) <= Date.now() / 1000 + 30) {
    const refreshed = await supabase.auth.refreshSession();
    session = refreshed.data.session;
    error = refreshed.error;
  }
  if (error || !session) throw new PropertyFunctionError('Sign in again and complete MFA before deleting a property.', 'unauthenticated', 401);
  try {
    await invokeFunction('property-admin-permanent-delete', request, undefined, session.access_token);
  } finally {
    // Database removal is committed even when later media cleanup fails.
    // Refetch actual state; never optimistically remove a failed deletion.
    invalidatePropertyQueriesForProperty(propertyId);
  }
}

export async function updatePropertyPhotos(
  propertyId: string,
  photoOrderIds: string[],
  coverPhotoId: string,
  revisionId?: string,
): Promise<void> {
  const { error } = await supabase.rpc(
    revisionId ? 'owner_update_property_photos_v3' : 'owner_update_property_photos',
    revisionId ? {
      p_property_id: propertyId,
      p_revision_id: revisionId,
      p_photo_order_ids: photoOrderIds,
      p_cover_photo_id: coverPhotoId,
    } : {
    p_property_id: propertyId,
    p_photo_order_ids: photoOrderIds,
    p_cover_photo_id: coverPhotoId,
    },
  );
  throwOnError(error);
  invalidatePropertyQueriesForProperty(propertyId);
  queryClient.removeQueries({ queryKey: ['property-private-media'] });
  queryClient.removeQueries({ queryKey: ['property-private-media-batch'] });
}

async function invokeFunction<T>(name: string, body: Record<string, unknown>, signal?: AbortSignal, accessToken?: string): Promise<T> {
  const { data, error } = await supabase.functions.invoke(name, { body, signal, ...(accessToken ? { headers: { Authorization: `Bearer ${accessToken}` } } : {}) });
  if (error) {
    let message = error.message;
    let code = 'request_failed';
    let status = 0;
    if (error.context instanceof Response) {
      status = error.context.status;
      try {
        const responseBody: unknown = await error.context.clone().json();
        if (responseBody && typeof responseBody === 'object' && 'error' in responseBody) {
          const errorDetails = (responseBody as { error?: { code?: unknown; message?: unknown } }).error;
          const errorMessage = errorDetails?.message;
          if (typeof errorDetails?.code === 'string') code = errorDetails.code;
          if (typeof errorMessage === 'string') message = errorMessage;
        }
      } catch {
        // Keep the transport error when the response body is not JSON.
      }
    }
    if (name === 'property-admin-permanent-delete' && code === 'request_failed') {
      const { deletionTransportError } = await import('./propertyDeletionErrors');
      const readable = deletionTransportError(status, typeof navigator !== 'undefined' && !navigator.onLine);
      code = readable.code;
      message = readable.message;
    }
    throw new PropertyFunctionError(message, code, status);
  }
  if (!data) throw new Error('The property service returned an empty response.');
  if (typeof data === 'object' && data !== null && 'error' in data) {
    const errorBody = data as { error?: { code?: string; message?: string } };
    throw new PropertyFunctionError(
      errorBody.error?.message || 'The property service rejected the request.',
      errorBody.error?.code || 'request_failed',
      0,
    );
  }
  return data as T;
}

export async function getPropertyQrMetadata(propertyId: string, fresh = false): Promise<PropertyQrMetadata> {
  if (fresh) {
    const { data, error } = await supabase.rpc('get_property_qr_metadata_v1', {
      p_property_id: propertyId,
    });
    throwOnError(error);
    if (!data) throw new Error('The property service returned no QR metadata.');
    return data as PropertyQrMetadata;
  }
  return cachedRpc<PropertyQrMetadata>('get_property_qr_metadata_v1', {
    p_property_id: propertyId,
  }, 0);
}

export async function getPublicPropertyQrMetadata(propertyIds: string[], fresh = false): Promise<PropertyQrMetadata[]> {
  if (!propertyIds.length) return [];
  return cachedRpc<PropertyQrMetadata[]>('get_public_property_qr_metadata_v1', {
    p_property_ids: [...new Set(propertyIds)].sort(),
  }, fresh ? 0 : 15000);
}

export async function requestPropertyQrGeneration(
  propertyId: string,
): Promise<PropertyQrGenerationResult> {
  const result = await invokeFunction<unknown>(
    'property-qr-generate',
    { propertyId },
  );
  if (!result || typeof result !== 'object' || Array.isArray(result)) {
    throw new Error('The QR generator returned an invalid response. Refresh and retry.');
  }
  const response = result as Record<string, unknown>;
  const responsePropertyId = response.propertyId;
  const status = response.status;
  if (typeof responsePropertyId !== 'string'
    || responsePropertyId.toLowerCase() !== propertyId.toLowerCase()
    || (status !== 'READY' && status !== 'GENERATING' && status !== 'CLAIMED')) {
    throw new Error('The QR generator returned an invalid response. Refresh and retry.');
  }

  const metadata = await getPropertyQrMetadata(propertyId, true);
  if (metadata.propertyId.toLowerCase() !== propertyId.toLowerCase()) {
    throw new Error('The QR metadata does not match the requested property. Refresh and retry.');
  }
  if (metadata.status === 'FAILED') {
    invalidatePropertyQueries();
    throw new Error('The permanent QR generation failed. Refresh and retry.');
  }
  if (metadata.status === 'READY') {
    if (!metadata.token || !metadata.onboardingUrl || !metadata.imageUrl || !metadata.generatedAt) {
      throw new Error('The QR generator returned incomplete READY metadata. Refresh and retry.');
    }
  } else if (metadata.status !== 'PENDING') {
    throw new Error('The QR generator returned an unexpected metadata status. Refresh and retry.');
  }
  invalidatePropertyQueries();
  return { propertyId: responsePropertyId, status, metadata };
}

export async function resolvePublicPropertyQr(token: string): Promise<PublicPropertyQrResolution> {
  return cachedRpc<PublicPropertyQrResolution>('resolve_public_property_qr_v1', {
    p_token: token,
  }, 0);
}

export async function createPhotoUploadUrl(
  propertyId: string,
  contentType: string,
  fileSizeBytes: number,
  photoId?: string,
  replacesPhotoId?: string,
  revisionId?: string,
): Promise<{ photoId: string; uploadUrl: string; expiresAt?: string | null; requiredHeaders: Record<string, string> }> {
  return invokeFunction('property-media-upload-url', {
    propertyId,
    contentType,
    fileSizeBytes,
    ...(photoId ? { photoId } : {}),
    ...(replacesPhotoId ? { replacesPhotoId } : {}),
    ...(revisionId ? { revisionId } : {}),
  });
}

export function putImageWithProgress(
  url: string,
  file: File,
  requiredHeaders: Record<string, string>,
  onProgress: (progress: number) => void,
): Promise<void> {
  return new Promise((resolve, reject) => {
    const request = new XMLHttpRequest();
    request.open('PUT', url);
    Object.entries(requiredHeaders).forEach(([name, value]) => request.setRequestHeader(name, value));
    request.upload.onprogress = (event) => {
      if (event.lengthComputable) onProgress(Math.round((event.loaded / event.total) * 100));
    };
    request.onload = () => {
      if (request.status >= 200 && request.status < 300) {
        onProgress(100);
        resolve();
      } else {
        reject(new Error(`R2 upload failed with HTTP ${request.status}.`));
      }
    };
    request.onerror = () => reject(new Error('R2 upload could not be reached. Check the staging bucket CORS policy and network connection, then retry.'));
    request.onabort = () => reject(new Error('Photograph upload was interrupted.'));
    request.timeout = 120_000;
    request.ontimeout = () => reject(new Error('Photograph upload timed out. Retry this photograph.'));
    request.send(file);
  });
}

export async function confirmPhotoUpload(
  photoId: string,
  revisionId?: string,
): Promise<{ photoId: string; status: 'VERIFIED'; idempotent?: boolean; replacedPhotoId?: string | null }> {
  const result = await invokeFunction<{ photoId: string; status: 'VERIFIED'; idempotent?: boolean; replacedPhotoId?: string | null }>('property-media-confirm', {
    photoId,
    ...(revisionId ? { revisionId } : {}),
  });
  invalidatePropertyQueries();
  return result;
}

export async function deletePhoto(photoId: string, revisionId?: string): Promise<void> {
  await invokeFunction('property-media-delete', {
    photoId,
    ...(revisionId ? { revisionId } : {}),
  });
  invalidatePropertyQueries();
}

export async function getPrivatePhotoUrl(photoId: string): Promise<string> {
  const result = await getPrivatePhotoUrls([photoId]);
  const photo = result[photoId];
  if (!photo?.url) throw new Error(photo?.error || 'Private image could not be loaded.');
  return photo.url;
}

export async function getPrivatePhotoUrls(
  photoIds: string[],
): Promise<Record<string, { url?: string; error?: string }>> {
  const generation = getSessionCacheGeneration();
  const uniqueIds = Array.from(new Set(photoIds.filter((photoId) =>
    /^[0-9a-f-]{36}$/i.test(photoId),
  )));
  const results: Record<string, { url?: string; error?: string }> = {};
  if (uniqueIds.length === 0) return results;

  const { data: { session } } = await supabase.auth.getSession();
  if (generation !== getSessionCacheGeneration()) return {};
  const userId = session?.user.id;
  if (!userId) {
    uniqueIds.forEach((photoId) => {
      results[photoId] = { error: 'Sign in to view this private photograph.' };
    });
    return results;
  }

  const missingIds = uniqueIds.filter((photoId) => (
    !isPrivatePhotoCacheEntryFresh(
      queryClient.getQueryData<PrivatePhotoUrlCacheEntry>(privatePhotoQueryKey(userId, photoId)),
    )
  ));
  if (missingIds.length > 0) {
    for (let offset = 0; offset < missingIds.length; offset += 7) {
      if (generation !== getSessionCacheGeneration()) return {};
      const batchIds = missingIds.slice(offset, offset + 7);
      try {
        const sortedMissingIds = [...batchIds].sort();
        const { items } = await queryClient.fetchQuery({
          queryKey: ['property-private-media-batch', userId, sortedMissingIds],
          queryFn: async ({ signal }) => {
            const requestedAt = Date.now();
            const response = await invokeFunction<{
            items: Array<{
              photoId: string;
              url: string;
              expiresInSeconds?: number;
              isPublic?: boolean;
            }>;
            }>('property-media-read-url', { photoIds: sortedMissingIds }, signal);
            return { items: response.items.map((item) => ({ ...item, requestedAt })) };
          },
          // Individual entries own freshness. Batch queries only deduplicate in-flight requests.
          staleTime: 0,
          gcTime: 0,
          retry: false,
        });
        const { data: { session: currentSession } } = await supabase.auth.getSession();
        if (generation !== getSessionCacheGeneration() || currentSession?.user.id !== userId) return {};
        for (const item of items) {
          queryClient.setQueryData(
            privatePhotoQueryKey(userId, item.photoId),
            toPrivatePhotoCacheEntry(item),
          );
        }
      } catch (reason) {
        const message = reason instanceof PropertyFunctionError
          ? `HTTP ${reason.status || 'unknown'} ${reason.code}: ${reason.message}`
          : reason instanceof Error
            ? reason.message
            : 'Private image could not be loaded.';
        batchIds.forEach((photoId) => {
          results[photoId] = { error: message };
        });
      }
    }
  }

  uniqueIds.forEach((photoId) => {
    if (results[photoId]) return;
    const cached = queryClient.getQueryData<PrivatePhotoUrlCacheEntry>(
      privatePhotoQueryKey(userId, photoId),
    );
    if (isPrivatePhotoCacheEntryFresh(cached) && cached) results[photoId] = { url: cached.url };
    else results[photoId] = { error: 'The private image link expired. Retry to request a new link.' };
  });
  if (generation !== getSessionCacheGeneration()) return {};
  return results;
}

export async function getAdminProperties(options: {
  limit: number;
  offset: number;
  search?: string;
  status?: string;
  locationStatus?: string;
  city?: string;
  category?: string;
  requestType?: 'NEW_PROPERTY' | 'PROPERTY_UPDATE';
  submittedAfter?: string;
  submittedBefore?: string;
}): Promise<PropertyPageResponse> {
  const result = await cachedRpc<PropertyPageResponse>('admin_list_property_revisions_v2', {
    p_limit: options.limit,
    p_offset: options.offset,
    p_search: options.search || null,
    p_status: options.status || null,
    p_city: options.city || null,
    p_category: options.category || null,
    p_request_type: options.requestType || null,
    p_location_status: options.locationStatus || null,
    p_submitted_after: options.submittedAfter || null,
    p_submitted_before: options.submittedBefore || null,
  });
  return attachPropertyQrStatuses(result);
}

export async function getAdminPropertyDetails(propertyId: string, revisionId: string): Promise<PropertyRecord | null> {
  const result = await cachedRpc<{
    propertyCode: string;
    ownerName: string;
    ownerMobile: string;
    ownerEmail: string;
    revisionId: string;
    revisionNumber: number;
    requestType: 'NEW_PROPERTY' | 'PROPERTY_UPDATE';
    status: string;
    submittedAt: string;
    submittedRevision: Record<string, unknown>;
    baseRevision: Record<string, unknown> | null;
    changedPaths: string[];
    amenities: PropertyAmenity[];
    photos: PropertyPhoto[];
  } | null>('admin_get_property_revision_details_v2', {
    p_property_id: propertyId,
    p_revision_id: revisionId,
  });
  if (!result) return null;
  const snapshot = result.submittedRevision;
  const location = snapshot.location as Record<string, unknown> | undefined;
  const food = snapshot.food as Record<string, unknown> | undefined;
  const rules = snapshot.rules as Record<string, unknown> | undefined;
  const foodMenu = Array.isArray(snapshot.food_menu ?? snapshot.foodMenu)
    ? (snapshot.food_menu ?? snapshot.foodMenu) as Array<Record<string, unknown>>
    : [];
  const serviceTimings = Array.isArray(snapshot.service_timings ?? snapshot.serviceTimings)
    ? (snapshot.service_timings ?? snapshot.serviceTimings) as Array<Record<string, unknown>>
    : [];
  const nearbyFacilities = Array.isArray(snapshot.nearby_facilities ?? snapshot.nearbyFacilities)
    ? (snapshot.nearby_facilities ?? snapshot.nearbyFacilities) as Array<Record<string, unknown>>
    : [];
  return {
    id: propertyId,
    propertyCode: result.propertyCode,
    propertyName: typeof snapshot.property_name === 'string' ? snapshot.property_name : null,
    propertyCategory: snapshot.property_category as PropertyCategory | null,
    accommodationType: snapshot.accommodation_type as PropertyRecord['accommodationType'],
    establishedYear: snapshot.established_year as number | null,
    managedBy: snapshot.managed_by as PropertyRecord['managedBy'],
    description: typeof snapshot.description === 'string' ? snapshot.description : '',
    contactPersonName: typeof snapshot.contact_person_name === 'string' ? snapshot.contact_person_name : null,
    primaryMobile: typeof snapshot.primary_mobile === 'string' ? snapshot.primary_mobile : null,
    alternateMobile: typeof snapshot.alternate_mobile === 'string' ? snapshot.alternate_mobile : null,
    whatsappContact: typeof snapshot.whatsapp_contact === 'string' ? snapshot.whatsapp_contact : null,
    preferredContactHours: typeof snapshot.preferred_contact_hours === 'string' ? snapshot.preferred_contact_hours : null,
    propertyVisitingHours: typeof snapshot.property_visiting_hours === 'string' ? snapshot.property_visiting_hours : null,
    approvalStatus: result.status as PropertyApprovalStatus,
    listingStatus: 'NOT_LISTED',
    submissionVersion: result.revisionNumber,
    revisionId: result.revisionId,
    requestType: result.requestType,
    createdAt: result.submittedAt,
    submittedAt: result.submittedAt,
    location: location ? {
      state: location.state as string | null,
      city: location.city as string | null,
      locality: location.locality as string | null,
      completeAddress: (location.complete_address ?? location.completeAddress) as string | null,
      buildingDoorNumber: (location.building_door_number ?? location.buildingDoorNumber) as string | null,
      pinCode: (location.pin_code ?? location.pinCode) as string | null,
      landmark: location.landmark as string | null,
      latitude: location.latitude as number | null,
      longitude: location.longitude as number | null,
      gpsAccuracyMeters: (location.gps_accuracy_meters ?? location.gpsAccuracyMeters) as number | null,
      locationSource: (location.location_source ?? location.locationSource) as PropertyLocation['locationSource'],
      locationCapturedAt: (location.location_captured_at ?? location.locationCapturedAt) as string | null,
      roadAccessType: (location.road_access_type ?? location.roadAccessType) as PropertyLocation['roadAccessType'],
      verificationStatus: 'PENDING_VERIFICATION',
    } : null,
    amenities: result.amenities,
    amenitySettings: snapshot.amenity_settings as PropertyAmenitySettings | undefined,
    nearbyFacilities: nearbyFacilities.map((facility) => ({
      facilityCode: String(facility.facility_code ?? facility.facilityCode),
      facilityName: typeof facility.facility_name === 'string' ? facility.facility_name : undefined,
      distanceCode: (facility.distance_code ?? facility.distanceCode) as NearbyFacilityDistanceCode,
    })),
    food: food ? {
      foodAvailable: (food.food_available ?? food.foodAvailable) === true,
      vegetarianAvailable: (food.vegetarian_available ?? food.vegetarianAvailable) === true,
      nonVegetarianAvailable: (food.non_vegetarian_available ?? food.nonVegetarianAvailable) === true,
      foodCarriageAvailable: (food.food_carriage_available ?? food.foodCarriageAvailable) === true,
      selfCookingAvailable: (food.self_cooking_available ?? food.selfCookingAvailable) === true,
      eggsAvailable: (food.eggs_available ?? food.eggsAvailable) === true,
      jainAvailable: (food.jain_available ?? food.jainAvailable) === true,
      breakfastAvailable: (food.breakfast_available ?? food.breakfastAvailable) === true,
      lunchAvailable: (food.lunch_available ?? food.lunchAvailable) === true,
      eveningSnacksAvailable: (food.evening_snacks_available ?? food.eveningSnacksAvailable) === true,
      dinnerAvailable: (food.dinner_available ?? food.dinnerAvailable) === true,
      foodChargeMode: (food.food_charge_mode ?? food.foodChargeMode) as PropertyFoodSettings['foodChargeMode'],
      foodType: (food.food_type ?? food.foodType) as PropertyFoodSettings['foodType'],
      preparationType: (food.preparation_type ?? food.preparationType) as PropertyFoodSettings['preparationType'],
      servingMethod: (food.serving_method ?? food.servingMethod) as PropertyFoodSettings['servingMethod'],
      additionalServings: (food.additional_servings ?? food.additionalServings) as PropertyFoodSettings['additionalServings'],
      packedBreakfast: (food.packed_breakfast ?? food.packedBreakfast) === true,
      packedLunch: (food.packed_lunch ?? food.packedLunch) === true,
      specialDietaryRequests: (food.special_dietary_requests ?? food.specialDietaryRequests) === true,
      sundayFoodAvailable: (food.sunday_food_available ?? food.sundayFoodAvailable) === true,
      publicHolidayFoodAvailable: (food.public_holiday_food_available ?? food.publicHolidayFoodAvailable) === true,
      menuConfigurationMode: (food.menu_configuration_mode ?? food.menuConfigurationMode) as PropertyFoodSettings['menuConfigurationMode'],
      mealTimingMode: (food.meal_timing_mode ?? food.mealTimingMode) as PropertyFoodSettings['mealTimingMode'],
      defaultMealTimings: (food.default_meal_timings ?? food.defaultMealTimings) as PropertyFoodSettings['defaultMealTimings'],
    } : null,
    foodMenu: foodMenu.map((entry) => ({
      dayOfWeek: Number(entry.day_of_week ?? entry.dayOfWeek),
      mealType: (entry.meal_type ?? entry.mealType) as PropertyMealType,
      isAvailable: (entry.is_available ?? entry.isAvailable) === true,
      dishes: Array.isArray(entry.dishes) ? entry.dishes as string[] : [],
      description: entry.description as string | null,
      dietaryType: (entry.dietary_type ?? entry.dietaryType) as PropertyFoodMenuEntry['dietaryType'],
      startTime: (entry.start_time ?? entry.startTime) as string | null,
      endTime: (entry.end_time ?? entry.endTime) as string | null,
      isSpecial: (entry.is_special ?? entry.isSpecial) === true,
    })),
    rules: rules ? {
      fullDayAccess: (rules.full_day_access ?? rules.fullDayAccess) === true,
      entryTime: (rules.entry_time ?? rules.entryTime) as string | null,
      exitTime: (rules.exit_time ?? rules.exitTime) as string | null,
      visitorPolicy: (rules.visitor_policy ?? rules.visitorPolicy) as PropertyRules['visitorPolicy'],
      overnightGuestPolicy: (rules.overnight_guest_policy ?? rules.overnightGuestPolicy) as PropertyRules['overnightGuestPolicy'],
      outsideFoodPolicy: (rules.outside_food_policy ?? rules.outsideFoodPolicy) as PropertyRules['outsideFoodPolicy'],
      inRoomCookingAllowed: (rules.in_room_cooking_allowed ?? rules.inRoomCookingAllowed) === true,
      smokingAllowed: (rules.smoking_allowed ?? rules.smokingAllowed) === true,
      alcoholAllowed: (rules.alcohol_allowed ?? rules.alcoholAllowed) === true,
      petsAllowed: (rules.pets_allowed ?? rules.petsAllowed) === true,
      quietHoursStart: (rules.quiet_hours_start ?? rules.quietHoursStart) as string | null,
      quietHoursEnd: (rules.quiet_hours_end ?? rules.quietHoursEnd) as string | null,
      noticePeriodDays: Number(rules.notice_period_days ?? rules.noticePeriodDays ?? 30),
      customRules: Array.isArray(rules.custom_rules ?? rules.customRules)
        ? (rules.custom_rules ?? rules.customRules) as PropertyCustomRule[]
        : [],
      lateNightEntryPolicy: rules.late_night_entry_policy as PropertyRules['lateNightEntryPolicy'],
      nightShiftAccommodation: rules.night_shift_accommodation === true,
      familyVisitors: rules.family_visitors === true,
      visitorRegistration: rules.visitor_registration === true,
      foodDeliveryAllowed: rules.food_delivery_allowed === true,
      personalRefrigeratorAllowed: rules.personal_refrigerator_allowed === true,
      loudMusicAllowed: rules.loud_music_allowed === true,
      roomDecorationsAllowed: rules.room_decorations_allowed === true,
      personalAppliancesAllowed: rules.personal_appliances_allowed === true,
      roomSharingChangesAllowed: rules.room_sharing_changes_allowed === true,
      commonAreaCleanlinessPolicy: rules.common_area_cleanliness_policy as string | null,
      wasteDisposalPolicy: rules.waste_disposal_policy as string | null,
      minimumStay: rules.minimum_stay as number | null,
      minimumStayUnit: rules.minimum_stay_unit as PropertyRules['minimumStayUnit'],
      rentDueDay: rules.rent_due_day as number | null,
      gracePeriodDays: rules.grace_period_days as number | null,
      electricityChargesMode: rules.electricity_charges_mode as PropertyRules['electricityChargesMode'],
      waterChargesMode: rules.water_charges_mode as PropertyRules['waterChargesMode'],
      maintenanceChargesMode: rules.maintenance_charges_mode as PropertyRules['maintenanceChargesMode'],
      depositRefundPeriodDays: rules.deposit_refund_period_days as number | null,
      earlyCheckoutPolicy: rules.early_checkout_policy as string | null,
      rentRefundPolicy: rules.rent_refund_policy as string | null,
      roomTransferPolicy: rules.room_transfer_policy as string | null,
    } : null,
    serviceTimings: serviceTimings.map((timing) => ({
      serviceCode: String(timing.service_code ?? timing.serviceCode),
      timingMode: (timing.timing_mode ?? timing.timingMode) as PropertyServiceTiming['timingMode'],
      startTime: (timing.start_time ?? timing.startTime) as string | null,
      endTime: (timing.end_time ?? timing.endTime) as string | null,
      schedule: (timing.schedule ?? {}) as Record<string, unknown>,
    })),
    photos: result.photos,
    ownerName: result.ownerName,
    ownerMobile: result.ownerMobile,
    ownerEmail: result.ownerEmail,
    revisionComparison: {
      baseRevision: result.baseRevision,
      submittedRevision: result.submittedRevision,
      changedPaths: result.changedPaths,
    },
  };
}

export async function getAdminPropertyFilterFacets(): Promise<{ cities: string[] }> {
  return cachedRpc<{ cities: string[] }>('admin_get_property_filter_facets', {}, 60_000);
}

export async function reviewProperty(
  propertyId: string,
  revisionId: string,
  submissionVersion: number,
  decision: 'APPROVE' | 'UNDER_REVIEW' | 'CORRECTIONS_REQUIRED' | 'REJECTED' | 'SUSPENDED',
  reason?: string,
): Promise<{ qrStatus?: PropertyQrStatus | null; qrError?: string }> {
  const result = await invokeFunction<{ qrStatus?: PropertyQrStatus | null; qrError?: string }>('property-admin-review', {
    propertyId,
    revisionId,
    submissionVersion,
    decision,
    reason: reason ?? '',
  });
  invalidatePropertyQueriesForProperty(propertyId, revisionId);
  return result;
}

export type DiscoveryReviewFilters = Partial<Record<'minimumRating' | 'FOOD_QUALITY' | 'MAINTENANCE' | 'OWNER_BEHAVIOUR' | 'CLEANLINESS', number>>;

export async function listPublicProperties(options: {
  limit: number;
  offset: number;
  search?: string;
  city?: string;
  locality?: string;
  category?: PropertyCategory | '';
  amenityCode?: string;
  foodAvailable?: boolean | null;
  foodType?: 'VEGETARIAN' | 'NON_VEGETARIAN' | 'BOTH' | '';
  nearbyFacilityCode?: string;
  nearbyDistanceCode?: NearbyFacilityDistanceCode | '';
  minimumRating?: number | null;
  reviewFilters?: DiscoveryReviewFilters;
}): Promise<PublicPropertyPageResponse> {
  const reviewFilters = { ...options.reviewFilters, ...(options.minimumRating ? { minimumRating: options.minimumRating } : {}) };
  const result = await cachedRpc<PublicPropertyPageResponse>('get_public_property_listings_reviews_v1', {
    p_limit: options.limit,
    p_offset: options.offset,
    p_search: options.search || null,
    p_city: options.city || null,
    p_locality: options.locality || null,
    p_category: options.category || null,
    p_amenity_code: options.amenityCode || null,
    p_food_available: options.foodAvailable ?? null,
    p_food_type: options.foodType || null,
    p_nearby_facility_code: options.nearbyFacilityCode || null,
    p_nearby_distance_code: options.nearbyDistanceCode || null,
    p_review_filters: reviewFilters,
  });
  const qr = await getPublicPropertyQrMetadata(result.items.map((property) => property.id));
  const byId = new Map(qr.map((item) => [item.propertyId, item]));
  return { ...result, items: result.items.map((property) => ({ ...property, qr: byId.get(property.id) })) };
}

export interface PublicPropertyLocationFacet {
  city: string;
  locality: string;
}

export async function getPublicPropertyFilterFacets(): Promise<PublicPropertyLocationFacet[]> {
  const result = await cachedRpc<{ locations: PublicPropertyLocationFacet[] }>(
    'get_public_property_filter_facets',
    {},
    60_000,
  );
  return result.locations;
}

export async function getPublicProperty(propertyId: string): Promise<PublicPropertyRecord | null> {
  const detail = await cachedRpc<PublicPropertyRecord | null>('get_public_property_detail_v4', {
    p_property_id: propertyId,
  });
  if (!detail) return null;
  const [qr] = await getPublicPropertyQrMetadata([propertyId]);
  const result = { ...detail, qr };
  const raw = result as unknown as {
    food?: Record<string, unknown>;
    rules?: Record<string, unknown>;
    foodMenu?: Array<Record<string, unknown>>;
    nearbyFacilities?: Array<{
      facility_code?: string;
      facilityCode?: string;
      distance_code?: NearbyFacilityDistanceCode;
      distanceCode?: NearbyFacilityDistanceCode;
    }>;
    serviceTimings?: Array<{
      service_code?: string;
      serviceCode?: string;
      timing_mode?: PropertyServiceTiming['timingMode'];
      timingMode?: PropertyServiceTiming['timingMode'];
      start_time?: string | null;
      startTime?: string | null;
      end_time?: string | null;
      endTime?: string | null;
      schedule?: Record<string, unknown>;
    }>;
  };
  const food = raw.food;
  const rules = raw.rules;
  return {
    ...result,
    nearbyFacilities: raw.nearbyFacilities?.map((facility) => ({
      facility_code: facility.facility_code ?? facility.facilityCode ?? '',
      distance_code: (facility.distance_code ?? facility.distanceCode) ?? 'NOT_SPECIFIED',
    })),
    serviceTimings: raw.serviceTimings?.map((timing) => ({
      serviceCode: timing.service_code ?? timing.serviceCode ?? '',
      timingMode: (timing.timing_mode ?? timing.timingMode) ?? 'NOT_APPLICABLE',
      startTime: timing.start_time ?? timing.startTime ?? null,
      endTime: timing.end_time ?? timing.endTime ?? null,
      schedule: timing.schedule ?? {},
    })),
    foodMenu: raw.foodMenu?.map((entry) => ({
      dayOfWeek: Number(entry.day_of_week ?? entry.dayOfWeek),
      mealType: (entry.meal_type ?? entry.mealType) as PropertyMealType,
      isAvailable: (entry.is_available ?? entry.isAvailable) === true,
      dishes: Array.isArray(entry.dishes) ? entry.dishes as string[] : [],
      description: entry.description as string | null,
      dietaryType: (entry.dietary_type ?? entry.dietaryType) as PropertyFoodMenuEntry['dietaryType'],
      startTime: (entry.start_time ?? entry.startTime) as string | null,
      endTime: (entry.end_time ?? entry.endTime) as string | null,
      isSpecial: (entry.is_special ?? entry.isSpecial) === true,
    })),
    food: food ? {
      foodAvailable: (food.food_available ?? food.foodAvailable) === true,
      vegetarianAvailable: (food.vegetarian_available ?? food.vegetarianAvailable) === true,
      nonVegetarianAvailable: (food.non_vegetarian_available ?? food.nonVegetarianAvailable) === true,
      eggsAvailable: (food.eggs_available ?? food.eggsAvailable) === true,
      jainAvailable: (food.jain_available ?? food.jainAvailable) === true,
      breakfastAvailable: (food.breakfast_available ?? food.breakfastAvailable) === true,
      lunchAvailable: (food.lunch_available ?? food.lunchAvailable) === true,
      eveningSnacksAvailable: (food.evening_snacks_available ?? food.eveningSnacksAvailable) === true,
      dinnerAvailable: (food.dinner_available ?? food.dinnerAvailable) === true,
      foodCarriageAvailable: (food.food_carriage_available ?? food.foodCarriageAvailable) === true,
      selfCookingAvailable: (food.self_cooking_available ?? food.selfCookingAvailable) === true,
      foodChargeMode: (food.food_charge_mode ?? food.foodChargeMode) as PropertyFoodSettings['foodChargeMode'],
      foodType: (food.food_type ?? food.foodType) as PropertyFoodSettings['foodType'],
      preparationType: (food.preparation_type ?? food.preparationType) as PropertyFoodSettings['preparationType'],
      servingMethod: (food.serving_method ?? food.servingMethod) as PropertyFoodSettings['servingMethod'],
      additionalServings: (food.additional_servings ?? food.additionalServings) as PropertyFoodSettings['additionalServings'],
      packedBreakfast: (food.packed_breakfast ?? food.packedBreakfast) === true,
      packedLunch: (food.packed_lunch ?? food.packedLunch) === true,
      specialDietaryRequests: (food.special_dietary_requests ?? food.specialDietaryRequests) === true,
      sundayFoodAvailable: (food.sunday_food_available ?? food.sundayFoodAvailable) === true,
      publicHolidayFoodAvailable: (food.public_holiday_food_available ?? food.publicHolidayFoodAvailable) === true,
      menuConfigurationMode: (food.menu_configuration_mode ?? food.menuConfigurationMode) as PropertyFoodSettings['menuConfigurationMode'],
      mealTimingMode: (food.meal_timing_mode ?? food.mealTimingMode) as PropertyFoodSettings['mealTimingMode'],
      defaultMealTimings: (food.default_meal_timings ?? food.defaultMealTimings) as PropertyFoodSettings['defaultMealTimings'],
    } : null,
    rules: rules ? modulePropertyRecord({}, 'RULES', { rules }).rules : null,
  };
}

export async function adminRestoreProperty(propertyId: string, reason: string): Promise<void> {
  const { error } = await supabase.rpc('admin_restore_property_v1', { p_property_id: propertyId, p_reason: reason });
  throwOnError(error);
  invalidatePropertyQueriesForProperty(propertyId);
}
export interface PropertyDeletionPreview {
  propertyName: string; propertyCode: string; ownerName: string;
  activeTenants: number; historicalTenants: number; floors: number; rooms: number; beds: number;
  pendingJoiningRequests: number; futureReservations: number; financialRecords: number;
  outstandingRent: number; recordedSecurityDeposits: number; unsettledSecurityDeposits: number | null; depositNote: string;
}
export async function adminPropertyDeletionPreview(propertyId: string): Promise<PropertyDeletionPreview> {
  const { data, error } = await supabase.rpc('admin_property_delete_preview_v2', { p_property_id: propertyId });
  throwOnError(error); return data as PropertyDeletionPreview;
}
export interface DeletedPropertyRecord {
  id: string; property_id: string; property_code: string; property_name: string; owner_name: string;
  deleted_by: string; reason: string; database_completed_at: string; checked_out_tenants: number;
  backup_status: string; status: string;
}
export async function adminDeletedProperties(page: number): Promise<{items: DeletedPropertyRecord[]; totalCount: number}> {
  const { data, error } = await supabase.rpc('admin_deleted_properties_v2', { p_offset: page * 20, p_limit: 20 });
  throwOnError(error); return data;
}
export async function adminPropertyBackup(jobId: string, page: number): Promise<{items: {id: number; phase: string; table_name: string; row_data: unknown}[]; totalCount: number}> {
  const { data, error } = await supabase.rpc('admin_property_backup_v2', { p_job_id: jobId, p_offset: page * 20, p_limit: 20 });
  throwOnError(error); return data;
}

export async function listOwnerFinancialProperties(options: {limit: number; offset: number; propertyId?: string; status?: string}): Promise<{items: Pick<PropertyRecord, 'id' | 'propertyName' | 'propertyCode' | 'approvalStatus'>[]; totalCount: number}> {
  const { data, error } = await supabase.rpc('owner_financial_properties_v2', { p_limit: options.limit, p_offset: options.offset, p_property_id: options.propertyId ?? null });
  throwOnError(error); return data;
}
