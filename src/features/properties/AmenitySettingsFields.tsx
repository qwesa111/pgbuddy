import React from 'react';
import type {
  PropertyAmenitySettingValue,
  PropertyAmenitySettings,
} from './propertyApi';

export function AmenitySettingsFields({
  amenityCode,
  settings,
  onChange,
}: {
  amenityCode: string;
  settings: PropertyAmenitySettings;
  onChange: (amenityCode: string, key: string, value: PropertyAmenitySettingValue) => void;
}) {
  const current = settings[amenityCode] ?? {};
  const text = (key: string, label: string, placeholder?: string) => (
    <label className="block text-xs font-medium">{label}
      <input
        value={typeof current[key] === 'string' ? current[key] : ''}
        onChange={(event) => onChange(amenityCode, key, event.target.value)}
        placeholder={placeholder}
        className="mt-1 h-10 w-full rounded-lg border border-[#D1D5DB] bg-transparent px-3 dark:border-[#4B5563]"
      />
    </label>
  );
  const select = (key: string, label: string, options: Array<[string, string]>) => (
    <label className="block text-xs font-medium">{label}
      <select
        value={typeof current[key] === 'string' ? current[key] : ''}
        onChange={(event) => onChange(amenityCode, key, event.target.value)}
        className="mt-1 h-10 w-full rounded-lg border border-[#D1D5DB] bg-white px-3 dark:border-[#4B5563] dark:bg-[#1F2937]"
      >
        <option value="">Not specified</option>
        {options.map(([value, optionLabel]) => <option key={value} value={value}>{optionLabel}</option>)}
      </select>
    </label>
  );

  if (amenityCode === 'WIFI') {
    return <div className="grid gap-3 sm:grid-cols-2">
      {text('internet_speed', 'Internet speed', 'e.g. 100 Mbps')}
      {select('charge_mode', 'Internet charges', [['INCLUDED', 'Included'], ['CHARGEABLE', 'Chargeable']])}
    </div>;
  }
  if (amenityCode === 'POWER_BACKUP') {
    return select('scope', 'Power backup coverage', [['FULL_PROPERTY', 'Full property'], ['COMMON_AREAS_ONLY', 'Common areas only']]);
  }
  if (amenityCode === 'HOT_WATER') {
    return select('mode', 'Hot water availability', [['AVAILABLE_24_HOURS', 'Available 24 hours'], ['FIXED_TIMINGS', 'Fixed timings']]);
  }
  if (amenityCode === 'WASHING_MACHINE') {
    return <div className="grid gap-3 sm:grid-cols-2">
      {select('charge_mode', 'Washing machine charges', [['FREE', 'Free'], ['CHARGEABLE', 'Chargeable']])}
      {text('usage_timings', 'Usage timings', 'e.g. 7 AM to 10 PM')}
    </div>;
  }
  if (amenityCode === 'LAUNDRY_SERVICE') {
    return <div className="grid gap-3 sm:grid-cols-2">
      {select('charge_mode', 'Laundry service charges', [['INCLUDED', 'Included'], ['SEPARATE', 'Paid separately']])}
    </div>;
  }
  if (amenityCode === 'HOUSEKEEPING') {
    return select('frequency', 'Housekeeping frequency', [['DAILY', 'Daily'], ['ALTERNATE_DAYS', 'Alternate days'], ['WEEKLY', 'Weekly']]);
  }
  if (amenityCode === 'ROOM_CLEANING') {
    return select('frequency', 'Room cleaning frequency', [['DAILY', 'Daily'], ['ALTERNATE_DAYS', 'Alternate days'], ['WEEKLY', 'Weekly'], ['CUSTOM', 'Custom frequency']]);
  }
  if (amenityCode === 'BATHROOM_CLEANING') {
    return select('frequency', 'Bathroom cleaning frequency', [['DAILY', 'Daily'], ['ALTERNATE_DAYS', 'Alternate days'], ['WEEKLY', 'Weekly'], ['CUSTOM', 'Custom frequency']]);
  }
  if (amenityCode === 'PARKING') {
    const selectedVehicles = Array.isArray(current.supported_vehicle_types) ? current.supported_vehicle_types : [];
    return <div className="space-y-3">
      {select('charge_mode', 'Parking charges', [['FREE', 'Free'], ['CHARGEABLE', 'Chargeable']])}
      <fieldset>
        <legend className="text-xs font-medium">Supported vehicle types</legend>
        <div className="mt-2 grid gap-2 sm:grid-cols-2">
          {[
            ['TWO_WHEELER', 'Two-wheeler'],
            ['FOUR_WHEELER', 'Four-wheeler'],
            ['BICYCLE', 'Bicycle'],
            ['EV', 'EV'],
          ].map(([value, label]) => (
            <label key={value} className="flex min-h-10 items-center gap-2 text-xs">
              <input
                type="checkbox"
                checked={selectedVehicles.includes(value)}
                onChange={(event) => onChange(
                  amenityCode,
                  'supported_vehicle_types',
                  event.target.checked
                    ? [...selectedVehicles, value]
                    : selectedVehicles.filter((vehicle) => vehicle !== value),
                )}
              />
              {label}
            </label>
          ))}
        </div>
      </fieldset>
    </div>;
  }
  if (amenityCode === 'AIR_CONDITIONING') {
    return select('charge_mode', 'Air-conditioning charges', [['INCLUDED', 'Included'], ['SEPARATE_ELECTRICITY', 'Separate electricity charges']]);
  }
  if (amenityCode === 'GYM') {
    return text('timings', 'Gym timings', 'e.g. 6 AM to 10 PM');
  }
  if (amenityCode === 'SELF_COOKING_KITCHEN') {
    return text('timings', 'Kitchen usage timings', 'e.g. 6 AM to 10 PM');
  }
  return null;
}
