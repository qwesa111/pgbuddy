import React, { useEffect, useMemo, useState } from 'react';
import { createPortal } from 'react-dom';
import { useNavigate, useSearchParams } from 'react-router-dom';
import {
  Heart,
  ChevronLeft,
  ChevronDown,
  Grid,
  List,
  MapPin,
  RotateCcw,
  Search,
  ShieldCheck,
  SlidersHorizontal,
  Star,
  X,
} from 'lucide-react';
import { usePGFinder } from '../../context/PGFinderContext';
import { ModalSheet, SafeImage, StatusText } from '../../components/ui/Primitives';
import { SplitBlurText, Skeleton } from '../../components/ui/AnimationAndSkeleton';
import { formatINR } from '../../utils/formatters';
import { AccommodationCategory, PGProperty, SharingOption } from '../../types/pgfinder';

type Filters = {
  state: string;
  district: string;
  city: string;
  locality: string;
  pinCode: string;
  landmark: string;
  category: AccommodationCategory | 'ALL';
  propertyType: PGProperty['propertyType'] | 'ALL';
  sharing: SharingOption[];
  minRent: number;
  maxRent: number;
  minDeposit: number;
  maxDeposit: number;
  noDeposit: boolean;
  electricityIncluded: boolean;
  waterIncluded: boolean;
  foodPreference: 'ALL' | 'VEG_ONLY' | 'NON_VEG' | 'BOTH';
  foodIncluded: boolean;
  meals: string[];
  minimumRating: number;
  foodRating: number;
  maintenanceRating: number;
  menuRating: number;
  carriageRating: number;
  foodTimingRating: number;
  complaintRating: number;
  ownerPolitenessRating: number;
  roomCleanlinessRating: number;
  bathroomCleanlinessRating: number;
  roomFacilities: string[];
  amenities: string[];
  savedOnly: boolean;
};

const emptyFilters = (maxRent: number): Filters => ({
  state: 'ALL',
  district: 'ALL',
  city: 'ALL',
  locality: 'ALL',
  pinCode: '',
  landmark: '',
  category: 'ALL',
  propertyType: 'ALL',
  sharing: [],
  minRent: 0,
  maxRent,
  minDeposit: 0,
  maxDeposit: 100000,
  noDeposit: false,
  electricityIncluded: false,
  waterIncluded: false,
  foodPreference: 'ALL',
  foodIncluded: false,
  meals: [],
  minimumRating: 0,
  foodRating: 0,
  maintenanceRating: 0,
  menuRating: 0,
  carriageRating: 0,
  foodTimingRating: 0,
  complaintRating: 0,
  ownerPolitenessRating: 0,
  roomCleanlinessRating: 0,
  bathroomCleanlinessRating: 0,
  roomFacilities: [],
  amenities: [],
  savedOnly: false,
});

const FILTER_CATEGORIES = [
  'Location',
  'PG Category',
  'Sharing Type',
  'Price & Deposit',
  'Food & Mess',
  'Ratings & Reviews',
  'Amenities & Facilities',
  'Safety & Security',
  'PG Rules',
] as const;

const ratingLabel = (value: number) => value ? `${value}+ stars` : 'Any rating';

const averageRating = (values: number[]) => values.length
  ? values.reduce((sum, value) => sum + value, 0) / values.length
  : undefined;

export const TenantExplorePage: React.FC = () => {
  const {
    currentUser,
    properties,
    rooms,
    beds,
    savedPropertyIds,
    propertyReviews,
    toggleSaveProperty,
    markPropertyViewed,
  } = usePGFinder();
  const [searchParams] = useSearchParams();
  const [rawQuery, setRawQuery] = useState(searchParams.get('q') || '');
  const [query, setQuery] = useState(searchParams.get('q') || '');
  const [sortBy, setSortBy] = useState<'recommended' | 'rent_asc' | 'rent_desc' | 'rating' | 'food' | 'maintenance' | 'reviewed' | 'recent'>('recommended');
  const [viewMode, setViewMode] = useState<'grid' | 'list'>('grid');
  const [mobileFiltersOpen, setMobileFiltersOpen] = useState(false);
  const [activeCategory, setActiveCategory] = useState<(typeof FILTER_CATEGORIES)[number]>('Location');
  const [filterViewOpen, setFilterViewOpen] = useState(false);

  const publishedProperties = useMemo(
    () => properties.filter((p) => p.listingStatus === 'PUBLISHED' && !p.archived),
    [properties]
  );

  const availableMaxRent = useMemo(() => {
    const rents = rooms
      .filter((room) => publishedProperties.some((property) => property.id === room.propertyId))
      .flatMap((room) => {
        const overrides = beds
          .filter((bed) => bed.roomId === room.id && bed.rentOverride !== undefined)
          .map((bed) => bed.rentOverride as number);
        return overrides.length ? overrides : [room.monthlyRent];
      });
    if (!rents.length) return 25000;
    return Math.ceil(Math.max(...rents) / 1000) * 1000;
  }, [rooms, beds, publishedProperties]);

  const [appliedFilters, setAppliedFilters] = useState<Filters>(() => ({
    ...emptyFilters(availableMaxRent),
    city: searchParams.get('city') || 'ALL',
    savedOnly: searchParams.get('saved') === '1',
  }));
  const [draftFilters, setDraftFilters] = useState<Filters>(appliedFilters);

  useEffect(() => {
    try {
      const saved = JSON.parse(sessionStorage.getItem('pgfinder-explore-state') || 'null');
      if (saved) {
        if (typeof saved.rawQuery === 'string') {
          setRawQuery(saved.rawQuery);
          setQuery(saved.rawQuery);
        }
        if (saved.appliedFilters) {
          setAppliedFilters({...saved.appliedFilters, savedOnly: searchParams.get('saved') === '1'});
          setDraftFilters(saved.appliedFilters);
        }
        if (saved.sortBy) setSortBy(saved.sortBy);
        if (saved.viewMode) setViewMode(saved.viewMode);
      }
    } catch {
      // Preserve the current Explore defaults if saved state is unavailable.
    }
  }, []);


  useEffect(() => {
    const timer = window.setTimeout(() => setQuery(rawQuery), 300);
    return () => window.clearTimeout(timer);
  }, [rawQuery]);

  useEffect(() => {
    if (!mobileFiltersOpen && !filterViewOpen) return;
    const previous = document.body.style.overflow;
    document.body.style.overflow = 'hidden';
    const closeFilterView = () => {
      setDraftFilters({ ...appliedFilters });
      setMobileFiltersOpen(false);
      setFilterViewOpen(false);
    };
    const onKey = (event: KeyboardEvent) => event.key === 'Escape' && closeFilterView();
    const onPopState = () => closeFilterView();
    window.addEventListener('keydown', onKey);
    window.addEventListener('popstate', onPopState);
    return () => {
      document.body.style.overflow = previous;
      window.removeEventListener('keydown', onKey);
      window.removeEventListener('popstate', onPopState);
    };
  }, [mobileFiltersOpen, filterViewOpen, appliedFilters]);

  const states = useMemo(() => Array.from(new Set(publishedProperties.map((p) => p.state))).sort(), [publishedProperties]);
  const districts = useMemo(() => Array.from(new Set(publishedProperties.filter((p) => appliedFilters.state === 'ALL' || p.state === appliedFilters.state).map((p) => p.district))).sort(), [publishedProperties, appliedFilters.state]);
  const cities = useMemo(() => Array.from(new Set(publishedProperties.filter((p) => (appliedFilters.state === 'ALL' || p.state === appliedFilters.state) && (appliedFilters.district === 'ALL' || p.district === appliedFilters.district)).map((p) => p.city))).sort(), [publishedProperties, appliedFilters.state, appliedFilters.district]);
  const localities = useMemo(() => Array.from(new Set(publishedProperties.filter((p) => (appliedFilters.city === 'ALL' || p.city === appliedFilters.city)).map((p) => p.locality))).sort(), [publishedProperties, appliedFilters.city]);
  const allAmenities = useMemo(() => Array.from(new Set(publishedProperties.flatMap((p) => p.amenities))).sort(), [publishedProperties]);

  const effectiveRoomRent = (room: typeof rooms[number]) => {
    const availableOverride = beds.find((bed) => bed.roomId === room.id && bed.rentOverride !== undefined)?.rentOverride;
    return availableOverride ?? room.monthlyRent;
  };

  const propertyRatingData = (propertyId: string) => {
    const reviews = propertyReviews.filter((review) => review.propertyId === propertyId);
    return {
      overall: averageRating(reviews.map((review) => review.overallRating)),
      count: reviews.length,
      food: averageRating(reviews.map((review) => review.categoryRatings.food).filter((value): value is number => value !== undefined)),
      maintenance: averageRating(reviews.map((review) => review.categoryRatings.maintenance).filter((value): value is number => typeof value === 'number')),
      complaint: averageRating(reviews.map((review) => review.categoryRatings.service).filter((value): value is number => typeof value === 'number')),
      roomCleanliness: averageRating(reviews.map((review) => review.categoryRatings.cleanliness).filter((value): value is number => typeof value === 'number')),
      bathroomCleanliness: averageRating(reviews.map((review) => review.categoryRatings.bathroom).filter((value): value is number => typeof value === 'number')),
    };
  };

  const matchesProperty = (property: PGProperty, filters: Filters) => {
    if (filters.state !== 'ALL' && property.state !== filters.state) return false;
    if (filters.district !== 'ALL' && property.district !== filters.district) return false;
    if (filters.city !== 'ALL' && property.city !== filters.city) return false;
    if (filters.locality !== 'ALL' && property.locality !== filters.locality) return false;
    if (filters.pinCode && !property.pinCode.toLowerCase().includes(filters.pinCode.toLowerCase())) return false;
    if (filters.landmark && !property.landmark.toLowerCase().includes(filters.landmark.toLowerCase())) return false;
    if (filters.category !== 'ALL' && property.category !== filters.category) return false;
    if (filters.propertyType !== 'ALL' && property.propertyType !== filters.propertyType) return false;
    if (filters.savedOnly && !savedPropertyIds.includes(property.id)) return false;
    if (filters.foodIncluded && !property.foodAvailable) return false;
    if (filters.amenities.some((amenity) => !property.amenities.includes(amenity))) return false;

    const propertyRooms = rooms.filter((room) => room.propertyId === property.id);
    const eligibleRooms = propertyRooms.filter((room) => {
      if (filters.sharing.length && !filters.sharing.includes(room.sharing)) return false;
      const rent = effectiveRoomRent(room);
      if (rent < filters.minRent || rent > filters.maxRent) return false;
      if (filters.noDeposit && room.securityDeposit !== 0) return false;
      if (room.securityDeposit < filters.minDeposit || room.securityDeposit > filters.maxDeposit) return false;
      if (filters.roomFacilities.includes('AC') && !room.isAc) return false;
      if (filters.roomFacilities.includes('Non-AC') && room.isAc) return false;
      if (filters.roomFacilities.includes('Attached Bathroom') && room.bathroomType !== 'Attached') return false;
      if (filters.roomFacilities.includes('Geyser') && !room.geyserAvailable) return false;
      if (filters.roomFacilities.includes('Balcony') && !room.amenities.includes('Balcony')) return false;
      if (filters.roomFacilities.includes('Study Table') && !room.amenities.includes('Study Desk') && !room.amenities.includes('Study Table')) return false;
      if (filters.roomFacilities.includes('Cupboard') && !room.amenities.includes('Wardrobe') && !room.amenities.includes('Cupboard')) return false;
      return true;
    });
    if (filters.sharing.length || filters.roomFacilities.length || filters.minRent > 0 || filters.maxRent < availableMaxRent) {
      if (!eligibleRooms.length) return false;
    }

    if (filters.foodPreference === 'VEG_ONLY' && !property.foodAvailable) return false;
    if (filters.foodPreference === 'NON_VEG' && !property.amenities.includes('Non-Veg')) return false;
    if (filters.foodPreference === 'BOTH' && (!property.amenities.includes('Breakfast') || !property.amenities.includes('Dinner'))) return false;
    if (filters.meals.some((meal) => !property.amenities.includes(meal))) return false;

    const rating = propertyRatingData(property.id);
    if (filters.minimumRating && (!rating.overall || rating.overall < filters.minimumRating)) return false;
    if (filters.foodRating && (!rating.food || rating.food < filters.foodRating)) return false;
    if (filters.maintenanceRating && (!rating.maintenance || rating.maintenance < filters.maintenanceRating)) return false;
    if (filters.complaintRating && (!rating.complaint || rating.complaint < filters.complaintRating)) return false;
    if (filters.roomCleanlinessRating && (!rating.roomCleanliness || rating.roomCleanliness < filters.roomCleanlinessRating)) return false;
    if (filters.bathroomCleanlinessRating && (!rating.bathroomCleanliness || rating.bathroomCleanliness < filters.bathroomCleanlinessRating)) return false;

    if (query.trim()) {
      const q = query.trim().toLowerCase();
      const haystack = [
        property.name,
        property.city,
        property.district,
        property.state,
        property.locality,
        property.pinCode,
        property.landmark,
        property.address,
        property.description,
        ...property.amenities,
      ].join(' ').toLowerCase();
      if (!haystack.includes(q)) return false;
    }
    return true;
  };

  const filtered = useMemo(() => {
    const list = publishedProperties.filter((property) => matchesProperty(property, appliedFilters));
    const result = [...list];
    if (sortBy === 'rent_asc' || sortBy === 'rent_desc') {
      result.sort((a, b) => {
        const rentFor = (property: PGProperty) => {
          const matches = rooms.filter((room) => room.propertyId === property.id && (!appliedFilters.sharing.length || appliedFilters.sharing.includes(room.sharing)));
          const rents = matches.map(effectiveRoomRent);
          return rents.length ? (sortBy === 'rent_asc' ? Math.min(...rents) : Math.max(...rents)) : property.defaultRent;
        };
        return sortBy === 'rent_asc' ? rentFor(a) - rentFor(b) : rentFor(b) - rentFor(a);
      });
    } else if (sortBy === 'rating') {
      result.sort((a, b) => (propertyRatingData(b.id).overall ?? -1) - (propertyRatingData(a.id).overall ?? -1));
    } else if (sortBy === 'food') {
      result.sort((a, b) => (propertyRatingData(b.id).food ?? -1) - (propertyRatingData(a.id).food ?? -1));
    } else if (sortBy === 'maintenance') {
      result.sort((a, b) => (propertyRatingData(b.id).maintenance ?? -1) - (propertyRatingData(a.id).maintenance ?? -1));
    } else if (sortBy === 'reviewed') {
      result.sort((a, b) => propertyRatingData(b.id).count - propertyRatingData(a.id).count);
    } else if (sortBy === 'recent') {
      result.sort((a, b) => (b.submittedAt || '').localeCompare(a.submittedAt || ''));
    } else {
      result.sort((a, b) => Number(Boolean(b.isSponsored)) - Number(Boolean(a.isSponsored)));
    }
    return result;
  }, [publishedProperties, appliedFilters, query, sortBy, rooms, beds, savedPropertyIds, propertyReviews, availableMaxRent]);

  useEffect(() => {
    const savedScroll = Number(sessionStorage.getItem('pgfinder-explore-scroll') || '0');
    if (savedScroll > 0) {
      const timer = window.setTimeout(() => {
        const main = document.querySelector('main');
        if (main) main.scrollTo({ top: savedScroll });
        else window.scrollTo({ top: savedScroll });
      }, 80);
      return () => window.clearTimeout(timer);
    }
  }, [filtered.length]);

  const setDraft = <K extends keyof Filters>(key: K, value: Filters[K]) =>
    setDraftFilters((current) => {
      const next = { ...current, [key]: value };
      if (key === 'state') {
        next.district = 'ALL';
        next.city = 'ALL';
        next.locality = 'ALL';
      } else if (key === 'district') {
        next.city = 'ALL';
        next.locality = 'ALL';
      } else if (key === 'city') next.locality = 'ALL';
      return next;
    });

  const toggleDraftArray = (key: 'sharing' | 'meals' | 'roomFacilities' | 'amenities', value: string) => {
    setDraftFilters((current) => {
      const list = current[key] as string[];
      return { ...current, [key]: list.includes(value) ? list.filter((item) => item !== value) : [...list, value] } as Filters;
    });
  };

  const appliedFilterCount = useMemo(() => {
    let count = 0;
    const f = appliedFilters;
    if (f.state !== 'ALL') count++;
    if (f.district !== 'ALL') count++;
    if (f.city !== 'ALL') count++;
    if (f.locality !== 'ALL') count++;
    if (f.pinCode) count++;
    if (f.landmark) count++;
    if (f.category !== 'ALL') count++;
    if (f.propertyType !== 'ALL') count++;
    count += f.sharing.length;
    if (f.minRent > 0 || f.maxRent < availableMaxRent) count++;
    if (f.noDeposit || f.minDeposit > 0 || f.maxDeposit < 100000) count++;
    if (f.electricityIncluded) count++;
    if (f.waterIncluded) count++;
    if (f.foodPreference !== 'ALL') count++;
    if (f.foodIncluded) count++;
    count += f.meals.length;
    if (f.minimumRating) count++;
    if (f.foodRating) count++;
    if (f.maintenanceRating) count++;
    if (f.complaintRating) count++;
    if (f.roomCleanlinessRating) count++;
    if (f.bathroomCleanlinessRating) count++;
    count += f.roomFacilities.length + f.amenities.length;
    if (f.savedOnly) count++;
    return count;
  }, [appliedFilters, availableMaxRent]);

  const chipItems = useMemo(() => {
    const f = appliedFilters;
    const chips: { key: keyof Filters; label: string }[] = [];
    if (f.state !== 'ALL') chips.push({ key: 'state', label: f.state });
    if (f.district !== 'ALL') chips.push({ key: 'district', label: f.district });
    if (f.city !== 'ALL') chips.push({ key: 'city', label: f.city });
    if (f.locality !== 'ALL') chips.push({ key: 'locality', label: f.locality });
    if (f.landmark) chips.push({ key: 'landmark', label: `Landmark: ${f.landmark}` });
    if (f.category !== 'ALL') chips.push({ key: 'category', label: f.category });
    f.sharing.forEach((sharing) => chips.push({ key: 'sharing', label: `${sharing} Sharing` }));
    if (f.minRent > 0 || f.maxRent < availableMaxRent) chips.push({ key: 'minRent', label: `${formatINR(f.minRent)}-${formatINR(f.maxRent)}` });
    if (f.foodPreference !== 'ALL') chips.push({ key: 'foodPreference', label: f.foodPreference === 'VEG_ONLY' ? 'Vegetarian Only' : f.foodPreference === 'NON_VEG' ? 'Non-Veg Available' : 'Veg & Non-Veg' });
    if (f.foodIncluded) chips.push({ key: 'foodIncluded', label: 'Food Included' });
    f.meals.forEach((meal) => chips.push({ key: 'meals', label: meal }));
    if (f.minimumRating) chips.push({ key: 'minimumRating', label: `Overall ${f.minimumRating}+` });
    if (f.foodRating) chips.push({ key: 'foodRating', label: `Food ${f.foodRating}+` });
    if (f.maintenanceRating) chips.push({ key: 'maintenanceRating', label: `Maintenance ${f.maintenanceRating}+` });
    if (f.complaintRating) chips.push({ key: 'complaintRating', label: `Complaint Resolution ${f.complaintRating}+` });
    if (f.roomCleanlinessRating) chips.push({ key: 'roomCleanlinessRating', label: `Room Cleanliness ${f.roomCleanlinessRating}+` });
    if (f.bathroomCleanlinessRating) chips.push({ key: 'bathroomCleanlinessRating', label: `Bathroom Cleanliness ${f.bathroomCleanlinessRating}+` });
    f.roomFacilities.forEach((item) => chips.push({ key: 'roomFacilities', label: item }));
    f.amenities.forEach((item) => chips.push({ key: 'amenities', label: item }));
    if (f.savedOnly) chips.push({ key: 'savedOnly', label: 'Saved PGs' });
    return chips;
  }, [appliedFilters, availableMaxRent]);

  const removeChip = (chip: { key: keyof Filters; label: string }) => {
    setAppliedFilters((current) => {
      const next = { ...current };
      if (['sharing', 'meals', 'roomFacilities', 'amenities'].includes(chip.key)) {
        const key = chip.key as 'sharing' | 'meals' | 'roomFacilities' | 'amenities';
        const label = chip.label.replace(' Sharing', '');
        (next[key] as string[]) = (next[key] as string[]).filter((item) => item !== label);
      } else if (chip.key === 'minRent') {
        next.minRent = 0;
        next.maxRent = availableMaxRent;
      } else if (chip.key === 'state') next.state = 'ALL';
      else if (chip.key === 'district') next.district = 'ALL';
      else if (chip.key === 'city') next.city = 'ALL';
      else if (chip.key === 'locality') next.locality = 'ALL';
      else if (chip.key === 'landmark') next.landmark = '';
      else if (chip.key === 'category') next.category = 'ALL';
      else if (chip.key === 'foodPreference') next.foodPreference = 'ALL';
      else if (chip.key === 'minimumRating') next.minimumRating = 0;
      else if (chip.key === 'foodRating') next.foodRating = 0;
      else if (chip.key === 'maintenanceRating') next.maintenanceRating = 0;
      else if (chip.key === 'complaintRating') next.complaintRating = 0;
      else if (chip.key === 'roomCleanlinessRating') next.roomCleanlinessRating = 0;
      else if (chip.key === 'bathroomCleanlinessRating') next.bathroomCleanlinessRating = 0;
      else if (chip.key === 'foodIncluded') next.foodIncluded = false;
      else if (chip.key === 'savedOnly') next.savedOnly = false;
      return next;
    });
  };

  const clearFilters = () => {
    const next = emptyFilters(availableMaxRent);
    setAppliedFilters(next);
    setDraftFilters(next);
  };

  const openMobileDraft = () => {
    setDraftFilters({ ...appliedFilters });
    if (window.innerWidth < 768) {
      setMobileFiltersOpen(true);
    } else {
      setFilterViewOpen(true);
    }
  };

  const applyDraft = () => {
    setAppliedFilters(draftFilters);
    setMobileFiltersOpen(false);
  };

  const navigate = useNavigate();

  const openDetail = (property: PGProperty) => {
    markPropertyViewed(property.id);
    sessionStorage.setItem('pgfinder-explore-scroll', String(document.querySelector('.tenant-main')?.scrollTop || 0));
    sessionStorage.setItem('pgfinder-explore-state', JSON.stringify({
      rawQuery,
      appliedFilters,
      sortBy,
      viewMode,
    }));
    navigate(`/tenant/explore/${property.id}`);
  };

  const checkbox = (label: string, checked: boolean, onChange: () => void) => (
    <label className="flex min-h-10 cursor-pointer items-center gap-2.5 text-sm">
      <input type="checkbox" checked={checked} onChange={onChange} className="h-4 w-4 accent-[#047857]" />
      <span>{label}</span>
    </label>
  );

  const renderFilterOptions = (filters: Filters, setFilter: typeof setDraft, desktop = false) => {
    switch (activeCategory) {
      case 'Location':
        return (
          <div className="space-y-3">
            {[
              ['State', 'state', states, filters.state],
              ['District', 'district', districts, filters.district],
              ['City', 'city', cities, filters.city],
              ['Locality', 'locality', localities, filters.locality],
            ].map(([label, key, options, value]) => (
              <label key={key as string} className="block">
                <span className="mb-1 block text-xs font-medium text-[#64748B] dark:text-[#9CA3AF]">{label as string}</span>
                <select value={value as string} onChange={(event) => setFilter(key as keyof Filters, event.target.value as never)} className="h-10 w-full rounded-lg border border-[#E2E8F0] bg-white px-2 text-sm dark:border-[#374151] dark:bg-[#111827]">
                  <option value="ALL">All {label as string}s</option>
                  {(options as string[]).map((option) => <option key={option} value={option}>{option}</option>)}
                </select>
              </label>
            ))}
            <label className="block">
              <span className="mb-1 block text-xs font-medium text-[#64748B] dark:text-[#9CA3AF]">PIN code</span>
              <input value={filters.pinCode} onChange={(event) => setFilter('pinCode', event.target.value)} inputMode="numeric" placeholder="Enter PIN code" className="h-10 w-full rounded-lg border border-[#E2E8F0] bg-white px-3 text-sm dark:border-[#374151] dark:bg-[#111827]" />
            </label>
            <label className="block">
              <span className="mb-1 block text-xs font-medium text-[#64748B] dark:text-[#9CA3AF]">Landmark</span>
              <input value={filters.landmark} onChange={(event) => setFilter('landmark', event.target.value)} placeholder="Search landmark" className="h-10 w-full rounded-lg border border-[#E2E8F0] bg-white px-3 text-sm dark:border-[#374151] dark:bg-[#111827]" />
            </label>
          </div>
        );
      case 'PG Category':
        return (
          <div className="space-y-2">
            {(['ALL', "Men's PG", "Women's PG", 'Co-living PG'] as const).map((category) => (
              <label key={category} className="flex min-h-10 items-center gap-2.5 text-sm">
                <input type="radio" checked={filters.category === category} onChange={() => setFilter('category', category)} className="accent-[#047857]" />
                {category === 'ALL' ? 'All categories' : category}
              </label>
            ))}
            <div className="pt-2">
              <span className="mb-1 block text-xs font-medium text-[#64748B] dark:text-[#9CA3AF]">Accommodation type</span>
              {(['ALL', 'PG Accommodation', 'Hostel', 'Co-living Accommodation'] as const).map((type) => (
                <label key={type} className="flex min-h-10 items-center gap-2.5 text-sm">
                  <input type="radio" checked={filters.propertyType === type} onChange={() => setFilter('propertyType', type)} className="accent-[#047857]" />
                  {type === 'ALL' ? 'All types' : type === 'PG Accommodation' ? 'PG' : type === 'Co-living Accommodation' ? 'Co-living' : type}
                </label>
              ))}
            </div>
          </div>
        );
      case 'Sharing Type':
        return (
          <div className="space-y-1">
            {(['Single', 'Double', 'Triple', 'Four', 'Five', 'Six'] as SharingOption[]).map((sharing) =>
              checkbox(`${sharing} sharing`, filters.sharing.includes(sharing), () => desktop
                ? setAppliedFilters((current) => ({ ...current, sharing: current.sharing.includes(sharing) ? current.sharing.filter((item) => item !== sharing) : [...current.sharing, sharing] }))
                : toggleDraftArray('sharing', sharing))
            )}
          </div>
        );
      case 'Price & Deposit':
        return (
          <div className="space-y-4">
            <section>
              <h4 className="mb-2 text-xs font-semibold">Monthly rent</h4>
              <div className="grid grid-cols-2 gap-2">
                <label className="text-xs text-[#64748B] dark:text-[#9CA3AF]">Minimum
                  <input type="number" min={0} max={filters.maxRent} value={filters.minRent} onChange={(event) => setFilter('minRent', Math.max(0, Number(event.target.value)))} className="mt-1 h-10 w-full rounded-lg border border-[#E2E8F0] bg-white px-2 text-sm text-[#111827] dark:border-[#374151] dark:bg-[#111827] dark:text-[#F9FAFB]" />
                </label>
                <label className="text-xs text-[#64748B] dark:text-[#9CA3AF]">Maximum
                  <input type="number" min={filters.minRent} max={availableMaxRent} value={filters.maxRent} onChange={(event) => setFilter('maxRent', Math.min(availableMaxRent, Number(event.target.value)))} className="mt-1 h-10 w-full rounded-lg border border-[#E2E8F0] bg-white px-2 text-sm text-[#111827] dark:border-[#374151] dark:bg-[#111827] dark:text-[#F9FAFB]" />
                </label>
              </div>
              <input type="range" min={0} max={availableMaxRent} step={500} value={filters.maxRent} onChange={(event) => setFilter('maxRent', Number(event.target.value))} className="mt-3 w-full accent-[#047857]" />
              <div className="mt-2 flex flex-wrap gap-2">
                {[
                  ['Below ₹3,000', 3000],
                  ['₹3,000–₹5,000', 5000],
                  ['₹5,000–₹7,500', 7500],
                  ['₹7,500–₹10,000', 10000],
                  ['₹10,000–₹15,000', 15000],
                ].map(([label, amount]) => (
                  <button key={String(label)} type="button" onClick={() => { setFilter('minRent', 0); setFilter('maxRent', Math.min(Number(amount), availableMaxRent)); }} className="rounded-lg border border-[#E2E8F0] px-2 py-1.5 text-xs dark:border-[#374151]">{String(label)}</button>
                ))}
              </div>
            </section>
            <section className="border-t border-[#E2E8F0] pt-3 dark:border-[#374151]">
              <h4 className="mb-2 text-xs font-semibold">Security deposit</h4>
              {checkbox('No security deposit', filters.noDeposit, () => setFilter('noDeposit', !filters.noDeposit))}
              <div className="grid grid-cols-2 gap-2">
                <label className="text-xs text-[#64748B] dark:text-[#9CA3AF]">Minimum
                  <input type="number" min={0} value={filters.minDeposit} onChange={(event) => setFilter('minDeposit', Math.max(0, Number(event.target.value)))} className="mt-1 h-10 w-full rounded-lg border border-[#E2E8F0] bg-white px-2 text-sm dark:border-[#374151] dark:bg-[#111827]" />
                </label>
                <label className="text-xs text-[#64748B] dark:text-[#9CA3AF]">Maximum
                  <input type="number" min={0} value={filters.maxDeposit} onChange={(event) => setFilter('maxDeposit', Math.max(0, Number(event.target.value)))} className="mt-1 h-10 w-full rounded-lg border border-[#E2E8F0] bg-white px-2 text-sm dark:border-[#374151] dark:bg-[#111827]" />
                </label>
              </div>
            </section>
            <section className="border-t border-[#E2E8F0] pt-3 dark:border-[#374151]">
              <h4 className="mb-2 text-xs font-semibold">Additional charges</h4>
              {checkbox('Food included in rent', filters.foodIncluded, () => setFilter('foodIncluded', !filters.foodIncluded))}
              {checkbox('Electricity included', filters.electricityIncluded, () => setFilter('electricityIncluded', !filters.electricityIncluded))}
              {checkbox('Water charges included', filters.waterIncluded, () => setFilter('waterIncluded', !filters.waterIncluded))}
            </section>
          </div>
        );
      case 'Food & Mess':
        return (
          <div className="space-y-4">
            <section>
              <h4 className="mb-2 text-xs font-semibold">Food preference</h4>
              {([['ALL', 'Any option'], ['VEG_ONLY', 'Vegetarian only'], ['NON_VEG', 'Non-vegetarian available'], ['BOTH', 'Both available']] as const).map(([value, label]) => (
                <label key={value} className="flex min-h-10 items-center gap-2.5 text-sm"><input type="radio" checked={filters.foodPreference === value} onChange={() => setFilter('foodPreference', value)} className="accent-[#047857]" />{label}</label>
              ))}
            </section>
            <section className="border-t border-[#E2E8F0] pt-3 dark:border-[#374151]">
              <h4 className="mb-2 text-xs font-semibold">Meals</h4>
              {['Breakfast', 'Lunch', 'Dinner', 'Evening Snacks'].map((meal) => checkbox(meal, filters.meals.includes(meal), () => desktop ? setAppliedFilters((current) => ({ ...current, meals: current.meals.includes(meal) ? current.meals.filter((item) => item !== meal) : [...current.meals, meal] })) : toggleDraftArray('meals', meal)))}
            </section>
            <section className="border-t border-[#E2E8F0] pt-3 dark:border-[#374151]">
              <h4 className="mb-2 text-xs font-semibold">Food charges</h4>
              {checkbox('Included in monthly rent', filters.foodIncluded, () => setFilter('foodIncluded', !filters.foodIncluded))}
            </section>
            <section className="border-t border-[#E2E8F0] pt-3 dark:border-[#374151]">
              <h4 className="mb-2 text-xs font-semibold">Menu and carriage</h4>
              {checkbox('Menu available for preview', filters.amenities.includes('Menu Available'), () => desktop ? setAppliedFilters((current) => ({ ...current, amenities: current.amenities.includes('Menu Available') ? current.amenities.filter((item) => item !== 'Menu Available') : [...current.amenities, 'Menu Available'] })) : toggleDraftArray('amenities', 'Menu Available'))}
              {checkbox('Packed breakfast', filters.amenities.includes('Packed Breakfast'), () => toggleDraftArray('amenities', 'Packed Breakfast'))}
              {checkbox('Packed lunch', filters.amenities.includes('Packed Lunch'), () => toggleDraftArray('amenities', 'Packed Lunch'))}
              {checkbox('Packed dinner', filters.amenities.includes('Packed Dinner'), () => toggleDraftArray('amenities', 'Packed Dinner'))}
              {checkbox('Takeaway available', filters.amenities.includes('Takeaway'), () => toggleDraftArray('amenities', 'Takeaway'))}
            </section>
          </div>
        );
      case 'Ratings & Reviews':
        {
          const ratingControls: [string, keyof Filters][] = [
            ['Overall PG rating', 'minimumRating'],
            ['Food quality', 'foodRating'],
            ['Maintenance', 'maintenanceRating'],
            ['Complaint resolution', 'complaintRating'],
            ['Room cleanliness', 'roomCleanlinessRating'],
            ['Bathroom cleanliness', 'bathroomCleanlinessRating'],
          ];
          return (
            <div className="space-y-4">
              {ratingControls.map(([label, key]) => (
                <section key={key} className="border-b border-[#E2E8F0] pb-3 last:border-0 dark:border-[#374151]">
                  <h4 className="mb-2 text-xs font-semibold">{label}</h4>
                  <div className="flex flex-wrap gap-1.5">
                    {[0, 3, 3.5, 4, 4.5].map((rating) => (
                      <button key={rating} type="button" onClick={() => setFilter(key, rating)} className={`min-h-9 rounded-lg border px-2.5 text-xs ${Number(filters[key]) === rating ? 'border-[#047857] bg-[#047857]/10 text-[#047857] dark:border-[#34D399] dark:text-[#34D399]' : 'border-[#E2E8F0] text-[#64748B] dark:border-[#374151] dark:text-[#9CA3AF]'}`}>
                        {rating ? `${rating}+` : 'Any'}
                      </button>
                    ))}
                  </div>
                </section>
              ))}
            </div>
          );
        }
      case 'Amenities & Facilities':
        return (
          <div className="space-y-4">
            <section>
              <h4 className="mb-2 text-xs font-semibold">Room facilities</h4>
              {['AC', 'Non-AC', 'Attached Bathroom', 'Common Bathroom', 'Furnished Room', 'Cupboard', 'Study Table', 'Balcony'].map((facility) =>
                checkbox(facility, filters.roomFacilities.includes(facility), () => desktop
                  ? setAppliedFilters((current) => ({ ...current, roomFacilities: current.roomFacilities.includes(facility) ? current.roomFacilities.filter((item) => item !== facility) : [...current.roomFacilities, facility] }))
                  : toggleDraftArray('roomFacilities', facility))
              )}
            </section>
            <section className="border-t border-[#E2E8F0] pt-3 dark:border-[#374151]">
              <h4 className="mb-2 text-xs font-semibold">Common amenities</h4>
              {allAmenities.filter((amenity) => ['Wi-Fi', 'Washing machine', 'Refrigerator', 'Television', 'Lift', 'Parking', 'Power Backup', 'Hot water', 'Drinking Water', 'Laundry'].includes(amenity)).map((amenity) =>
                checkbox(amenity, filters.amenities.includes(amenity), () => desktop
                  ? setAppliedFilters((current) => ({ ...current, amenities: current.amenities.includes(amenity) ? current.amenities.filter((item) => item !== amenity) : [...current.amenities, amenity] }))
                  : toggleDraftArray('amenities', amenity))
              )}
            </section>
            <section className="border-t border-[#E2E8F0] pt-3 dark:border-[#374151]">
              <h4 className="mb-2 text-xs font-semibold">Housekeeping</h4>
              {['Daily housekeeping', 'Alternate-day housekeeping', 'Weekly housekeeping'].map((facility) => checkbox(facility, filters.roomFacilities.includes(facility), () => toggleDraftArray('roomFacilities', facility)))}
            </section>
          </div>
        );
      case 'Safety & Security':
        return (
          <div className="space-y-1">
            {['Security Guard', 'CCTV in Common Areas', 'Controlled Entry', 'Fire Safety Equipment'].map((facility) =>
              checkbox(facility.replace('Security Guard', 'Security guard').replace('CCTV in Common Areas', 'CCTV in common areas').replace('Controlled Entry', 'Controlled entry').replace('Fire Safety Equipment', 'Fire safety facilities'), filters.amenities.includes(facility), () => toggleDraftArray('amenities', facility))
            )}
          </div>
        );
      case 'PG Rules':
        return (
          <div className="space-y-3">
            {checkbox('Flexible entry timings', filters.roomFacilities.includes('Flexible Entry'), () => toggleDraftArray('roomFacilities', 'Flexible Entry'))}
            {checkbox('Visitors allowed', filters.roomFacilities.includes('Visitors Allowed'), () => toggleDraftArray('roomFacilities', 'Visitors Allowed'))}
            {checkbox('Cooking allowed', filters.roomFacilities.includes('Cooking Allowed'), () => toggleDraftArray('roomFacilities', 'Cooking Allowed'))}
            {checkbox('Self-cooking facility', filters.amenities.includes('Self-cooking'), () => toggleDraftArray('amenities', 'Self-cooking'))}
            <p className="text-[11px] text-[#64748B] dark:text-[#9CA3AF]">Minimum stay and notice period remain available on property details until explicit policy data is added.</p>
          </div>
        );
    }
  };

  const categoryCounts = (category: (typeof FILTER_CATEGORIES)[number]) => {
    const f = draftFilters;
    if (category === 'Location') return [f.state !== 'ALL', f.district !== 'ALL', f.city !== 'ALL', f.locality !== 'ALL', Boolean(f.pinCode), Boolean(f.landmark)].filter(Boolean).length;
    if (category === 'PG Category') return [f.category !== 'ALL', f.propertyType !== 'ALL'].filter(Boolean).length;
    if (category === 'Sharing Type') return f.sharing.length;
    if (category === 'Price & Deposit') return [f.minRent > 0 || f.maxRent < availableMaxRent, f.noDeposit || f.minDeposit > 0 || f.maxDeposit < 100000, f.foodIncluded, f.electricityIncluded, f.waterIncluded].filter(Boolean).length;
    if (category === 'Food & Mess') return (f.foodPreference !== 'ALL' ? 1 : 0) + (f.foodIncluded ? 1 : 0) + f.meals.length + f.amenities.filter((item) => ['Menu Available', 'Packed Breakfast', 'Packed Lunch', 'Packed Dinner', 'Takeaway'].includes(item)).length;
    if (category === 'Ratings & Reviews') return [f.minimumRating, f.foodRating, f.maintenanceRating, f.complaintRating, f.roomCleanlinessRating, f.bathroomCleanlinessRating].filter(Boolean).length;
    if (category === 'Amenities & Facilities') return f.roomFacilities.length + f.amenities.filter((item) => !['Menu Available', 'Packed Breakfast', 'Packed Lunch', 'Packed Dinner', 'Takeaway'].includes(item)).length;
    if (category === 'Safety & Security') return f.amenities.filter((item) => ['Security Guard', 'CCTV in Common Areas', 'Controlled Entry', 'Fire Safety Equipment'].includes(item)).length;
    if (category === 'PG Rules') return f.roomFacilities.filter((item) => ['Flexible Entry', 'Visitors Allowed', 'Cooking Allowed'].includes(item)).length + (f.amenities.includes('Self-cooking') ? 1 : 0);
    return 0;
  };

  const desktopSetFilter = <K extends keyof Filters>(key: K, value: Filters[K]) => setAppliedFilters((current) => {
    const next = { ...current, [key]: value };
    if (key === 'state') { next.district = 'ALL'; next.city = 'ALL'; next.locality = 'ALL'; }
    if (key === 'district') { next.city = 'ALL'; next.locality = 'ALL'; }
    if (key === 'city') next.locality = 'ALL';
    return next;
  });

  const mobilePanel = mobileFiltersOpen ? createPortal(
    <div className="fixed inset-0 z-[80] flex bg-black/45 md:hidden" role="dialog" aria-modal="true" aria-label="PG filters">
      <div className="flex h-full w-full flex-col bg-white animate-[sheetRight_280ms_ease-out] dark:bg-[#111827]">
        <div style={{background:'#006B3D',color:'white'}} className="flex h-14 shrink-0 items-center border-b border-[#E2E8F0] px-2 dark:border-[#374151]">
          <button type="button" onClick={() => setMobileFiltersOpen(false)} aria-label="Close filters" className="flex h-11 w-11 items-center justify-center rounded-lg">
            <X className="h-5 w-5" />
          </button>
          <h2 className="flex-1 text-base font-semibold">Filters</h2>
          <button type="button" onClick={() => setDraftFilters(emptyFilters(availableMaxRent))} className="h-11 px-3 text-xs font-semibold text-white">Reset</button>
        </div>
        <div className="min-h-0 flex-1 overflow-hidden">
          <div className="grid h-full grid-cols-[38%_62%]">
            <aside className="overflow-y-auto border-r border-[#E2E8F0] bg-[#F8FAFC] dark:border-[#374151] dark:bg-[#0B1220]">
              {FILTER_CATEGORIES.map((category) => (
                <button key={category} type="button" onClick={() => setActiveCategory(category)} className={`relative min-h-14 w-full border-b border-[#E2E8F0] px-3 py-2 text-left text-xs dark:border-[#374151] ${activeCategory === category ? 'bg-white font-semibold text-[#047857] dark:bg-[#111827] dark:text-[#34D399]' : 'text-[#64748B]'}`}>
                  {activeCategory === category && <span className="absolute bottom-2 left-0 top-2 w-1 rounded-r bg-[#047857] dark:bg-[#34D399]" />}
                  <span>{category}</span>
                  {categoryCounts(category) > 0 && <span className="mt-1 block text-[10px]">{categoryCounts(category)} active</span>}
                </button>
              ))}
            </aside>
            <div className="overflow-y-auto px-3 py-3">
              <h3 className="mb-3 text-sm font-semibold">{activeCategory}</h3>
              {renderFilterOptions(draftFilters, setDraft)}
            </div>
          </div>
        </div>
        <div className="grid h-[calc(4.5rem+env(safe-area-inset-bottom))] shrink-0 grid-cols-[40%_60%] items-center gap-2 border-t border-[#E2E8F0] px-3 pb-[env(safe-area-inset-bottom)] dark:border-[#374151]">
          <div className="text-xs"><strong>{filtered.length}</strong> PGs found</div>
          <button type="button" onClick={applyDraft} className="h-12 rounded-xl bg-[#047857] text-sm font-semibold text-white active:scale-[0.98] dark:bg-[#34D399] dark:text-[#0B1220]">Apply Filters</button>
        </div>
      </div>
    </div>,
    document.body
  ) : null;

  if (filterViewOpen) {
    return (
      <div className="hidden md:flex min-h-[calc(100dvh-12rem)] flex-col rounded-2xl border border-[#E2E8F0] bg-white dark:border-[#374151] dark:bg-[#111827]">
        <header className="flex shrink-0 items-center justify-between gap-3 border-b border-[#E2E8F0] px-5 py-4 dark:border-[#374151]">
          <div className="flex items-center gap-3">
            <button type="button" onClick={() => { setDraftFilters({ ...appliedFilters }); setFilterViewOpen(false); }} aria-label="Close filters" className="flex h-11 w-11 items-center justify-center rounded-lg text-sm font-semibold">
              <X className="h-5 w-5" /> <span className="sr-only">Close filters</span>
            </button>
            <h1 className="text-lg font-bold font-display">Filters</h1>
          </div>
          <button type="button" onClick={() => setDraftFilters(emptyFilters(availableMaxRent))} className="h-10 px-3 text-xs font-semibold text-white">Reset</button>
        </header>
        <div className="grid min-h-0 flex-1 grid-cols-[260px_minmax(0,1fr)] overflow-hidden">
          <aside className="overflow-y-auto border-r border-[#E2E8F0] bg-[#F8FAFC] p-2 dark:border-[#374151] dark:bg-[#0B1220]">
            {FILTER_CATEGORIES.map((category) => (
              <button key={category} type="button" onClick={() => setActiveCategory(category)} className={`relative mb-1 min-h-12 w-full rounded-lg px-4 py-2 text-left text-sm ${activeCategory === category ? 'bg-white font-semibold text-[#047857] shadow-sm dark:bg-[#111827] dark:text-[#34D399]' : 'text-[#64748B] dark:text-[#9CA3AF]'}`}>
                {activeCategory === category && <span className="absolute bottom-2 left-0 top-2 w-1 rounded-r bg-[#047857] dark:bg-[#34D399]" />}
                <span>{category}</span>
                {categoryCounts(category) > 0 && <span className="ml-2 text-xs">({categoryCounts(category)} selected)</span>}
              </button>
            ))}
          </aside>
          <div className="overflow-y-auto p-6">
            <div className="mx-auto max-w-3xl">
              <h2 className="mb-5 text-base font-semibold">{activeCategory}</h2>
              <div className="grid grid-cols-2 gap-x-8 gap-y-2">
                {renderFilterOptions(draftFilters, setDraft)}
              </div>
            </div>
          </div>
        </div>
        <footer className="flex shrink-0 items-center justify-between gap-3 border-t border-[#E2E8F0] px-5 py-4 dark:border-[#374151]">
          <div className="text-sm text-[#64748B] dark:text-[#9CA3AF]">
            <strong className="text-[#111827] dark:text-[#F9FAFB]">{appliedFilterCount + 0}</strong> applied filters
          </div>
          <div className="flex gap-2">
            <button type="button" onClick={() => { setDraftFilters({ ...appliedFilters }); setFilterViewOpen(false); }} className="h-11 rounded-xl border border-[#E2E8F0] px-5 text-sm font-semibold dark:border-[#374151]">Cancel</button>
            <button type="button" onClick={() => { setAppliedFilters(draftFilters); setFilterViewOpen(false); }} className="h-11 rounded-xl bg-[#047857] px-5 text-sm font-semibold text-white active:scale-[0.98] dark:bg-[#34D399] dark:text-[#0B1220]">Apply Filters</button>
          </div>
        </footer>
      </div>
    );
  }

  const renderDesktopSidebar = () => (
    <aside className="hidden w-[280px] shrink-0 md:block">
      <div className="sticky top-3 max-h-[calc(100vh-7rem)] overflow-y-auto rounded-2xl border border-[#E2E8F0] bg-white p-3 dark:border-[#374151] dark:bg-[#111827]">
        <div className="mb-2 flex items-center justify-between">
          <div><h2 className="text-sm font-semibold">Filters</h2><p className="text-[11px] text-[#64748B]">{appliedFilterCount} selected</p></div>
          <button type="button" onClick={clearFilters} className="text-xs font-semibold text-white">Reset</button>
        </div>
        {FILTER_CATEGORIES.map((category) => (
          <details key={category} open={activeCategory === category} onToggle={(event) => event.currentTarget.open && setActiveCategory(category)} className="border-t border-[#E2E8F0] py-2 dark:border-[#374151]">
            <summary className="cursor-pointer text-xs font-semibold">{category}</summary>
            <div className="pt-2">{renderFilterOptions(appliedFilters, desktopSetFilter, true)}</div>
          </details>
        ))}
      </div>
    </aside>
  );

  return (
    <div className="space-y-4">
      <div className="hidden items-start justify-between gap-3 md:flex">
        <div className="hidden items-center gap-2 md:flex">
          <select value={sortBy} onChange={(event) => setSortBy(event.target.value as typeof sortBy)} aria-label="Sort results" className="h-9 rounded-lg border border-[#E2E8F0] bg-white px-2 text-xs dark:border-[#374151] dark:bg-[#111827]">
            <option value="recommended">Relevance</option>
            <option value="rent_asc">Rent: Low to High</option>
            <option value="rent_desc">Rent: High to Low</option>
            <option value="rating">Highest Rated</option>
            <option value="food">Highest Food Rating</option>
            <option value="maintenance">Highest Maintenance Rating</option>
            <option value="reviewed">Most Reviewed</option>
            <option value="recent">Recently Added</option>
          </select>
          <button type="button" onClick={() => setViewMode(viewMode === 'grid' ? 'list' : 'grid')} className="flex h-9 w-9 items-center justify-center rounded-lg border border-[#E2E8F0] dark:border-[#374151]">{viewMode === 'grid' ? <Grid className="h-4 w-4" /> : <List className="h-4 w-4" />}</button>
        </div>
      </div>

      <label className="tenant-location-selector flex h-11 items-center gap-2 text-emerald-700"><MapPin size={18} className="shrink-0"/><span className="relative flex min-w-0 items-center"><select aria-label="Selected city" value={appliedFilters.city} onChange={e=>setAppliedFilters(f=>({...f,city:e.target.value}))} className="appearance-none bg-transparent pr-6 font-semibold text-sm"><option value="ALL">All cities</option>{cities.map(city=><option key={city}>{city}</option>)}</select><ChevronDown size={14} className="pointer-events-none absolute right-0"/></span></label>
      <div className="flex items-center gap-2">
        <div className="relative flex-1">
          <Search className="absolute left-3 top-1/2 h-4 w-4 -translate-y-1/2 text-[#64748B]" />
          <input value={rawQuery} onChange={(event) => setRawQuery(event.target.value)} placeholder="Search PG, city or area" className="h-11 w-full rounded-xl border border-[#E2E8F0] bg-white pl-9 pr-3 text-sm dark:border-[#374151] dark:bg-[#111827]" />
        </div>
        <button type="button" onClick={openMobileDraft} aria-label="Open filters" className="relative flex h-11 w-11 shrink-0 items-center justify-center rounded-xl border border-[#047857] text-[#047857] dark:border-[#34D399] dark:text-[#34D399]">
          <SlidersHorizontal className="h-5 w-5" />
          {appliedFilterCount > 0 && <span className="absolute -right-1.5 -top-1.5 flex min-w-5 h-5 items-center justify-center rounded-full bg-[#047857] px-1 text-[10px] font-bold text-white dark:bg-[#34D399] dark:text-[#0B1220]">{appliedFilterCount}</span>}
        </button>
      </div>

      <div className="tenant-category-chips">{(['ALL',"Men's PG","Women's PG",'Co-living PG'] as const).map((category,index)=><button key={category} onClick={()=>setAppliedFilters(f=>({...f,category}))} className={appliedFilters.category===category?'tenant-primary':'tenant-panel'}>{['All','Men','Women','Co-living'][index]}</button>)}</div>
      <div className="tenant-result-count flex items-center justify-between gap-3 text-[12px] text-[#64748B] dark:text-[#9CA3AF]">
        <span>{filtered.length} {filtered.length===1?'property':'properties'} found</span>
        {filtered.some((property)=>property.locationVerificationStatus==='VERIFIED')&&<span className="font-medium text-[#047857] dark:text-[#34D399]">Verified PGs</span>}
      </div>
      {chipItems.length > 0 && (
        <div className="flex max-w-full gap-2 overflow-x-auto pb-1">
          {chipItems.map((chip, index) => (
            <button key={`${chip.key}-${chip.label}-${index}`} type="button" onClick={() => removeChip(chip)} className="flex shrink-0 items-center gap-1 rounded-full border border-[#047857]/30 bg-[#047857]/8 px-3 py-1.5 text-xs text-[#047857] dark:border-[#34D399]/30 dark:text-[#34D399]">
              {chip.label}<X className="h-3 w-3" />
            </button>
          ))}
          <button type="button" onClick={clearFilters} className="shrink-0 px-2 text-xs font-semibold">Clear All</button>
        </div>
      )}

      <div className="flex items-start gap-4">
        <div className="min-w-0 flex-1">
          {filtered.length === 0 ? (
            <div className="rounded-2xl border border-[#E2E8F0] bg-white p-8 text-center dark:border-[#374151] dark:bg-[#111827]">
              <h3 className="font-semibold">No PGs match your selected filters</h3>
              <p className="mt-1 text-xs text-[#64748B] dark:text-[#9CA3AF]">Try adjusting your budget, sharing type or location.</p>
              <div className="mt-4 flex justify-center gap-2">
                <button type="button" onClick={openMobileDraft} className="rounded-xl border border-[#E2E8F0] px-4 py-2 text-xs font-semibold md:hidden dark:border-[#374151]">Edit Filters</button>
                <button type="button" onClick={clearFilters} className="rounded-xl bg-[#047857] px-4 py-2 text-xs font-semibold text-white dark:bg-[#34D399] dark:text-[#0B1220]">Clear All Filters</button>
              </div>
            </div>
          ) : (
            <div className={viewMode === 'grid' ? 'property-grid' : 'property-grid property-grid-list'}>
              {filtered.map((property) => {
                const propertyRooms = rooms.filter((room) => room.propertyId === property.id);
                const matchingRooms = propertyRooms.filter((room) => !appliedFilters.sharing.length || appliedFilters.sharing.includes(room.sharing));
                const rents = matchingRooms.map(effectiveRoomRent);
                const displayRent = rents.length ? Math.min(...rents) : property.defaultRent;
                const isSaved = savedPropertyIds.includes(property.id);
                const cover = property.images.find((image) => image.isCover)?.url || property.images[0]?.url;
                const rating = propertyRatingData(property.id);
                return (
                  <article key={property.id} role="link" tabIndex={0} onClick={() => openDetail(property)} onKeyDown={(event)=>{if(event.key==='Enter'||event.key===' ')openDetail(property);}} className="tenant-explore-card relative flex min-w-0 cursor-pointer rounded-xl border border-[#E2E8F0] bg-white dark:border-[#374151] dark:bg-[#111827]">
                    <div className="tenant-explore-image shrink-0 bg-slate-100 dark:bg-slate-800">
                      <SafeImage src={cover} alt={property.name} className="h-full w-full object-cover" />
                    </div>
                    <div className="tenant-explore-info flex flex-1 flex-col min-w-0">
                      <div className="tenant-explore-category text-[11px] text-[#64748B] dark:text-[#9CA3AF]">{property.category}{property.isSponsored ? ' · Sponsored' : ''}</div>
                      <h3 className="tenant-explore-name mt-0.5 max-w-full text-left text-[15px] leading-[1.25] font-semibold">{property.name}</h3>
                      <div className="tenant-explore-location mt-1 flex items-start gap-1 text-[11px] text-[#64748B] dark:text-[#9CA3AF]"><MapPin className="h-3 w-3 shrink-0 mt-0.5" /><span>{property.locality}, {property.city}</span></div>
                      <div className="tenant-explore-status mt-1 flex flex-wrap items-center gap-2 text-[11px]">
                        {property.locationVerificationStatus === 'VERIFIED' && <span className="flex items-center gap-1 font-medium text-[#059669] dark:text-[#34D399]"><ShieldCheck className="h-3.5 w-3.5" />Verified</span>}
                        {rating.overall ? <span className="flex items-center gap-1"><Star className="h-3.5 w-3.5 fill-amber-400 text-amber-400" />{rating.overall.toFixed(1)} ({rating.count})</span> : <span>Not rated</span>}
                      </div>
                      <div className="tenant-explore-footer mt-auto flex items-end justify-between gap-2">
                        <div className="min-w-0"><span className="mr-1 text-[11px] text-[#64748B]">From</span><span className="text-[18px] leading-tight font-bold text-[#047857] dark:text-[#34D399]">{formatINR(displayRent)}</span><span className="text-[11px] text-[#64748B]"> / month</span></div>
                      </div>
                    </div>
                    <button type="button" onClick={(event) => { event.stopPropagation(); if (!currentUser) { navigate('/auth', { state: { from: { pathname: '/tenant/explore' } } }); return; } toggleSaveProperty(property.id); }} aria-label={isSaved ? 'Remove saved PG' : 'Save PG'} className={`tenant-explore-heart absolute right-2 top-2 z-10 flex h-11 w-11 items-center justify-center rounded-lg ${isSaved ? 'text-[#047857] dark:text-[#34D399]' : 'text-[#64748B] dark:text-[#CBD5E1]'}`}><span className="flex h-8 w-8 items-center justify-center rounded-lg border border-[#E2E8F0] bg-white/95 dark:border-[#374151] dark:bg-[#111827]/95"><Heart className={`h-[18px] w-[18px] ${isSaved ? 'fill-[#047857] text-[#047857] dark:fill-[#34D399] dark:text-[#34D399]' : ''}`} /></span></button>
                  </article>
                );
              })}
            </div>
          )}
        </div>
      </div>

      {mobilePanel}

    </div>
  );
};
