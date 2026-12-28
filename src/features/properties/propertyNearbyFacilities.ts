import type {
  NearbyFacilityDistanceCode,
  PropertyNearbyFacility,
  PropertyNearbyFacilityOption,
} from './propertyApi';

export const NEARBY_FACILITY_DISTANCE_OPTIONS: Array<{
  code: NearbyFacilityDistanceCode;
  label: string;
}> = [
  { code: 'WITHIN_500M', label: 'Within 500 metres' },
  { code: 'FROM_500M_TO_1KM', label: '500 metres to 1 kilometre' },
  { code: 'FROM_1KM_TO_3KM', label: '1 to 3 kilometres' },
  { code: 'FROM_3KM_TO_5KM', label: '3 to 5 kilometres' },
  { code: 'ABOVE_5KM', label: 'Above 5 kilometres' },
  { code: 'NOT_SPECIFIED', label: 'Not specified' },
];

export function createDefaultNearbyFacilities(
  options: PropertyNearbyFacilityOption[],
  existing: PropertyNearbyFacility[] = [],
): PropertyNearbyFacility[] {
  return options.map((option) => {
    const current = existing.find((facility) => facility.facilityCode === option.facilityCode);
    return {
      facilityCode: option.facilityCode,
      distanceCode: current?.distanceCode ?? 'NOT_SPECIFIED',
    };
  });
}

export function updateNearbyFacilityDistance(
  existing: PropertyNearbyFacility[],
  facilityCode: string,
  distanceCode: NearbyFacilityDistanceCode,
): PropertyNearbyFacility[] {
  return existing.map((facility) => facility.facilityCode === facilityCode
    ? { ...facility, distanceCode }
    : facility);
}
