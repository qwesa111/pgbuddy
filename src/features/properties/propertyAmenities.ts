import type {
  PropertyAmenityCategory,
  PropertyAmenitySettingValue,
  PropertyAmenitySettings,
} from './propertyApi';

export const ESSENTIAL_AMENITY_CODES = [
  'ATTACHED_BATHROOM',
  'COMMON_BATHROOM',
  'HOT_WATER',
  'WESTERN_TOILET',
  'WIFI',
  'POWER_BACKUP',
  'LIFT',
  'DRINKING_WATER',
  'REFRIGERATOR',
  'COMMON_TELEVISION',
  'GYM',
  'COMMON_DINING_HALL',
  'SELF_COOKING_KITCHEN',
  'HOUSEKEEPING',
  'WASHING_MACHINE',
  'LAUNDRY_SERVICE',
  'CLOTHES_DRYING_AREA',
  'TWO_WHEELER_PARKING',
  'FOUR_WHEELER_PARKING',
  'AIR_CONDITIONING',
  'FAN',
  'BED_MATTRESS',
  'CUPBOARD',
  'STUDY_TABLE',
  'BALCONY',
  'CCTV_COMMON',
  'SECURITY_GUARD',
  'FIRE_EXTINGUISHERS',
  'EMERGENCY_EXIT',
  'BIOMETRIC_ENTRY',
] as const;

export const ESSENTIAL_AMENITY_CODE_SET = new Set<string>(ESSENTIAL_AMENITY_CODES);

export const AMENITY_CATEGORY_LABELS: Array<{
  category: PropertyAmenityCategory;
  label: string;
}> = [
  { category: 'COMMON', label: 'Common facilities' },
  { category: 'ROOM', label: 'Room facilities' },
  { category: 'BATHROOM', label: 'Bathroom facilities' },
  { category: 'LAUNDRY', label: 'Laundry and housekeeping' },
  { category: 'SAFETY', label: 'Safety and security' },
  { category: 'PARKING', label: 'Parking facilities' },
  { category: 'KITCHEN', label: 'Kitchen and dining' },
];

export function updateAmenitySetting(
  settings: PropertyAmenitySettings,
  amenityCode: string,
  key: string,
  value: PropertyAmenitySettingValue,
): PropertyAmenitySettings {
  if (value === '') {
    const next = { ...settings };
    const amenitySettings = { ...(next[amenityCode] ?? {}) };
    delete amenitySettings[key];
    if (Object.keys(amenitySettings).length === 0) delete next[amenityCode];
    else next[amenityCode] = amenitySettings;
    return next;
  }
  return {
    ...settings,
    [amenityCode]: {
      ...(settings[amenityCode] ?? {}),
      [key]: value,
    },
  };
}

export function removeAmenitySettings(
  settings: PropertyAmenitySettings,
  amenityCode: string,
): PropertyAmenitySettings {
  const next = { ...settings };
  delete next[amenityCode];
  return next;
}
