import { supabase } from '../../lib/supabase';

export interface NearbyPropertyResult {
  id: string;
  propertyName: string;
  propertyCategory: string;
  address: string;
  city: string;
  locality: string;
  distanceMetres: number;
  photos: Array<{ mediaUrl: string | null; isCover: boolean }>;
  amenities: Array<{ code: string; name: string }>;
  foodAvailable: boolean | null;
  ratingSummary?: {
    overallAverage: number | null;
    totalRatings: number;
    writtenReviews: number;
    positivePercentage: number | null;
  };
}

export interface NearbyPropertyFilters {
  category?: string;
  search?: string;
  city?: string;
  locality?: string;
  amenityCode?: string;
  foodAvailable?: boolean | null;
  foodType?: 'VEGETARIAN' | 'NON_VEGETARIAN' | 'BOTH';
  nearbyFacilityCode?: string;
  nearbyDistanceCode?: string;
  minimumRating?: number;
  FOOD_QUALITY?: number;
  MAINTENANCE?: number;
  OWNER_BEHAVIOUR?: number;
  CLEANLINESS?: number;
}

export interface NearbyLocalServiceResult {
  id: string;
  name: string;
  category: string;
  address: string;
  city: string;
  locality: string | null;
  phone: string | null;
  website: string | null;
  rating: number | null;
  distanceMetres: number;
}

export interface LocalServiceRecord {
  id: string;
  name: string;
  category: string;
  address: string;
  city: string;
  locality: string | null;
  phone: string | null;
  website: string | null;
  rating: number | null;
}

export interface LocationPrivacyState {
  permission_status: 'UNKNOWN' | 'PROMPT' | 'GRANTED' | 'DENIED' | 'UNSUPPORTED';
  checkin_storage_consent_at: string | null;
}

export interface StoredLocationCheckin {
  id: string;
  captured_at: string;
  source: 'GPS' | 'MANUAL' | 'CAPACITOR';
  expires_at: string;
}

export async function getLocationPrivacyState() {
  const { data, error } = await supabase
    .from('user_location_preferences')
    .select('permission_status,checkin_storage_consent_at')
    .maybeSingle();
  if (error) throw new Error(error.message);
  return data as LocationPrivacyState | null;
}

export async function listStoredLocationCheckins() {
  const { data, error } = await supabase
    .from('user_location_checkins')
    .select('id,captured_at,source,expires_at')
    .is('removed_at', null)
    .gt('expires_at', new Date().toISOString())
    .order('captured_at', { ascending: false })
    .limit(50);
  if (error) throw new Error(error.message);
  return (data || []) as StoredLocationCheckin[];
}

export async function setLocationCheckinStorageConsent(consented: boolean) {
  const { data, error } = await supabase.rpc('location_set_checkin_storage_consent_v1', {
    p_consent: consented,
  });
  if (error) throw new Error(error.message);
  return data as { consented: boolean; removed: number };
}

export async function deleteStoredLocationData() {
  const { data, error } = await supabase.rpc('location_remove_checkins_v1');
  if (error) throw new Error(error.message);
  return data as { removed: number; consentWithdrawn: true };
}

export async function saveLocationPreferences(input: {
  permissionStatus: 'UNKNOWN' | 'PROMPT' | 'GRANTED' | 'DENIED' | 'UNSUPPORTED';
}) {
  const { data, error } = await supabase.rpc('location_save_preferences_v1', {
    p_permission_status: input.permissionStatus,
    p_latitude: null,
    p_longitude: null,
    p_accuracy_meters: null,
    p_captured_at: null,
    p_source: null,
  });
  if (error) throw new Error(error.message);
  return data;
}

export async function nearbyProperties(input: {
  latitude: number;
  longitude: number;
  radiusMetres?: number;
  filters?: NearbyPropertyFilters;
  offset?: number;
  limit?: number;
}) {
  const { data, error } = await supabase.rpc('nearby_properties_reviews_v1', {
    p_latitude: input.latitude,
    p_longitude: input.longitude,
    p_radius_meters: input.radiusMetres ?? 5000,
    p_filters: input.filters ?? {},
    p_offset: input.offset ?? 0,
    p_limit: input.limit ?? 24,
  });
  if (error) throw new Error(error.message);
  return data as { totalCount: number; items: NearbyPropertyResult[] };
}

export async function nearbyLocalServices(input: {
  latitude: number;
  longitude: number;
  radiusMetres?: number;
  category?: string;
  offset?: number;
  limit?: number;
}) {
  const { data, error } = await supabase.rpc('nearby_local_services_v1', {
    p_latitude: input.latitude,
    p_longitude: input.longitude,
    p_radius_meters: input.radiusMetres ?? 5000,
    p_category: input.category || null,
    p_offset: input.offset ?? 0,
    p_limit: input.limit ?? 24,
  });
  if (error) throw new Error(error.message);
  return data as { totalCount: number; items: NearbyLocalServiceResult[] };
}

export async function listLocalServices(input: {
  city: string;
  locality?: string;
  category?: string;
  offset?: number;
  limit?: number;
}) {
  const { data, error } = await supabase.rpc('local_services_list_v1', {
    p_city: input.city,
    p_locality: input.locality?.trim() || null,
    p_category: input.category || null,
    p_offset: input.offset ?? 0,
    p_limit: input.limit ?? 24,
  });
  if (error) throw new Error(error.message);
  return data as { totalCount: number; items: LocalServiceRecord[] };
}
