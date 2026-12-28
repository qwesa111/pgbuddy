import type { DiscoveryReviewFilters, PropertyAmenityOption, PropertyCategory } from './propertyApi';

export const filterCategories = ['Location', 'PG Category', 'Sharing Type', 'Price Range', 'Food & Mess', 'Ratings & Reviews', 'Room Facilities', 'Amenities', 'Safety & Security', 'Rent & Deposit', 'PG Rules'] as const;
export type FilterCategory = typeof filterCategories[number];
export interface ExploreFilters {
  nearby: boolean;
  city: string;
  locality: string;
  category: PropertyCategory | '';
  amenityCode: string;
  foodAvailable: boolean | null;
  foodType: '' | 'VEGETARIAN' | 'NON_VEGETARIAN' | 'BOTH';
  reviews: DiscoveryReviewFilters;
}
export const emptyExploreFilters = (): ExploreFilters => ({ nearby: false, city: '', locality: '', category: '', amenityCode: '', foodAvailable: null, foodType: '', reviews: {} });
export const reviewDimensions = [['minimumRating', 'Overall rating'], ['FOOD_QUALITY', 'Food quality'], ['MAINTENANCE', 'Maintenance'], ['OWNER_BEHAVIOUR', 'Owner behaviour'], ['CLEANLINESS', 'Cleanliness']] as const;
export function facilityCategory(option: PropertyAmenityOption): FilterCategory {
  if (option.category === 'ROOM' || option.category === 'BATHROOM') return 'Room Facilities';
  return option.category === 'SAFETY' ? 'Safety & Security' : 'Amenities';
}
export function filterCount(filters: ExploreFilters, category?: FilterCategory, amenities: PropertyAmenityOption[] = []): number {
  const counts: Partial<Record<FilterCategory, number>> = {
    Location: Number(filters.nearby) + Number(Boolean(filters.city)) + Number(Boolean(filters.locality)),
    'PG Category': Number(Boolean(filters.category)),
    'Food & Mess': Number(filters.foodAvailable !== null) + Number(Boolean(filters.foodType)),
    'Ratings & Reviews': Object.values(filters.reviews).filter(Boolean).length,
  };
  if (filters.amenityCode) {
    const option = amenities.find(item => item.amenityCode === filters.amenityCode);
    if (option) counts[facilityCategory(option)] = 1;
  }
  return category ? counts[category] || 0 : Object.values(counts).reduce((sum, count) => sum + count, 0) + Number(Boolean(filters.amenityCode) && !amenities.some(item => item.amenityCode === filters.amenityCode));
}
