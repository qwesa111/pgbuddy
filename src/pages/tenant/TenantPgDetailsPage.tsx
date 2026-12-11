import React, { useMemo, useState } from 'react';
import { Navigate, useLocation, useNavigate, useParams, useSearchParams } from 'react-router-dom';
import {
  BedDouble,
  ChevronLeft,
  ChevronRight,
  Clock3,
  MapPin,
  Phone,
  ShieldCheck,
  Star,
  Utensils,
  Wifi,
  Wind,
  WashingMachine,
  Bike,
  Droplets,
  Zap,
  Sparkles,
  Cctv,
  LockKeyhole,
  FireExtinguisher,
  Users,
  CigaretteOff,
  CalendarDays,
  ClipboardList,
  UserRound,
} from 'lucide-react';
import { usePGFinder } from '../../context/PGFinderContext';
import { SafeImage, StatusText } from '../../components/ui/Primitives';
import { formatINR } from '../../utils/formatters';
import { SharingOption } from '../../types/pgfinder';

type DetailsTab = 'Overview' | 'Rooms' | 'Facilities' | 'Reviews';

export const TenantPgDetailsPage: React.FC = () => {
  const { propertyId } = useParams();
  const navigate = useNavigate();
  const location = useLocation();
  const { currentUser, properties, rooms, beds, propertyReviews, savedPropertyIds, toggleSaveProperty, submitJoiningRequest, foodMenu } = usePGFinder();
  const [joinParams, setJoinParams] = useSearchParams();
  const joinOpen = joinParams.get('join') === '1';
  const [numberOfDays, setNumberOfDays] = useState(1);
  const [joinSharing, setJoinSharing] = useState<SharingOption>((joinParams.get('sharing') as SharingOption) || 'Double');
  const [stayType, setStayType] = useState<'Monthly' | 'Daily'>('Monthly');
  const [joinDate, setJoinDate] = useState(new Date().toISOString().slice(0, 10));
  const [joinNotes, setJoinNotes] = useState('');
  const [joinFeedback, setJoinFeedback] = useState('');
  const [imageIndex, setImageIndex] = useState(0);
  const [activeTab, setActiveTab] = useState<DetailsTab>('Overview');
  const [descriptionExpanded, setDescriptionExpanded] = useState(false);

  const property = properties.find((item) => item.id === propertyId);
  const propertyRooms = useMemo(() => property ? rooms.filter((room) => room.propertyId === property.id) : [], [property, rooms]);
  const sharingOptions = useMemo(() => {
    if (!property) return [];
    return Array.from(new Set(propertyRooms.map((room) => room.sharing))).map((sharing) => {
      const matchingRooms = propertyRooms.filter((room) => room.sharing === sharing);
      const availableBeds = beds.filter((bed) => matchingRooms.some((room) => room.id === bed.roomId) && bed.status === 'Available').length;
      const rentValues = matchingRooms.map((room) => beds.find((bed) => bed.roomId === room.id && bed.rentOverride !== undefined)?.rentOverride ?? room.monthlyRent);
      const depositValues = matchingRooms.map((room) => room.securityDeposit).filter((value) => value !== undefined);
      const dailyRentValues = matchingRooms.map((room) => room.dailyRent || 0).filter((value) => value > 0);
      return {
        sharing,
        availableBeds,
        rent: rentValues.length ? Math.min(...rentValues) : property.defaultRent,
        deposit: depositValues.length ? Math.min(...depositValues) : property.defaultDeposit,
        dailyRent: dailyRentValues.length ? Math.min(...dailyRentValues) : 0,
      };
    });
  }, [property, propertyRooms, beds]);

  const availableOptions = sharingOptions.filter((option) => option.availableBeds > 0);
  const selectedOption = sharingOptions.find((option) => option.sharing === joinSharing && option.availableBeds > 0) || availableOptions[0];
  React.useEffect(() => {
    if (selectedOption && selectedOption.sharing !== joinSharing) setJoinSharing(selectedOption.sharing);
  }, [selectedOption, joinSharing]);

  const reviews = property ? propertyReviews.filter((review) => review.propertyId === property.id) : [];
  const rating = reviews.length ? reviews.reduce((sum, review) => sum + review.overallRating, 0) / reviews.length : 0;
  const totalAvailableBeds = beds.filter((bed) => propertyRooms.some((room) => room.id === bed.roomId) && bed.status === 'Available').length;
  const images = property?.images || [];
  const currentImage = images[imageIndex] || images[0];
  const startingRent = availableOptions.length ? Math.min(...availableOptions.map((option) => option.rent)) : property?.defaultRent || 0;
  const isSaved = property ? savedPropertyIds.includes(property.id) : false;

  if (!property) {
    return <div className="mx-auto max-w-lg py-10 text-center"><h1 className="text-xl font-bold">PG not found</h1><p className="mt-2 text-sm text-[#64748B] dark:text-[#9CA3AF]">This property link is invalid or the listing is unavailable.</p><button type="button" onClick={() => navigate('/tenant/explore')} className="h-11 rounded-xl bg-[#047857] px-5 text-sm font-semibold text-white">Return to Explore</button></div>;
  }
  if (property.listingStatus !== 'PUBLISHED') {
    return <div className="mx-auto max-w-lg py-10 text-center"><h1 className="text-xl font-bold">Listing unavailable</h1><p className="mt-2 text-sm text-[#64748B] dark:text-[#9CA3AF]">This PG is not accepting new joining requests right now.</p><button type="button" onClick={() => navigate('/tenant/explore')} className="h-11 rounded-xl bg-[#047857] px-5 text-sm font-semibold text-white">Explore More PGs</button></div>;
  }

  const showImage = (direction: number) => {
    if (!images.length) return;
    setImageIndex((current) => (current + direction + images.length) % images.length);
  };
  const setJoinOpen = (open: boolean) => {
    if (open && currentUser?.role !== 'TENANT') {
      if (currentUser) {
        setJoinFeedback('Sign in with a Tenant account to submit a joining request.');
        return;
      }
      navigate('/auth?mode=register', {
        state: {
          from: {
            pathname: location.pathname,
            search: `?join=1&sharing=${encodeURIComponent(selectedOption?.sharing || joinSharing)}`,
          },
        },
      });
      return;
    }
    setJoinParams(open ? { join: '1', sharing: selectedOption?.sharing || joinSharing } : {});
  };
  if (joinOpen && currentUser?.role !== 'TENANT') {
    return <Navigate to="/auth?mode=register" replace state={{ from: location }} />;
  }
  if (joinOpen) {
    const onSubmit = (event: React.FormEvent) => {
      event.preventDefault();
      if (!selectedOption) return;
      const result = submitJoiningRequest({
        propertyId: property.id,
        preferredSharing: selectedOption.sharing,
        moveInDate: joinDate,
        source: 'EXPLORE',
        notes: `${stayType} stay${stayType === 'Daily' ? ` requested for ${numberOfDays} days` : ''}. ${joinNotes}`,
      });
      setJoinFeedback(result.message);
    };
    return <div className="tenant-stack pb-24"><form onSubmit={onSubmit} className="tenant-stack"><div className="tenant-panel tenant-row"><SafeImage src={property.images.find((image) => image.isCover)?.url || property.images[0]?.url} alt={property.name} className="tenant-property-thumb"/><div><strong>{property.name}</strong><p>{selectedOption?.sharing} sharing</p></div></div><label className="tenant-field">Full Name<input readOnly value={currentUser?.name || ''}/></label><label className="tenant-field">Mobile Number<input readOnly value={currentUser?.mobile || ''}/></label><label className="tenant-field">Email<input readOnly value={currentUser?.email || ''}/></label><div className="rounded-xl bg-[#DBEAFE] p-3 text-[#1E3A8A]"><div className="font-semibold">{selectedOption?.sharing} Sharing</div><div className="mt-1 text-xs">{selectedOption ? formatINR(stayType === 'Monthly' ? selectedOption.rent : selectedOption.dailyRent || 0) : ''} / {stayType === 'Monthly' ? 'month' : 'day'} · {selectedOption?.availableBeds || 0} beds available</div></div><div className="grid grid-cols-2 gap-2">{(['Monthly','Daily'] as const).map((type)=><button key={type} type="button" onClick={()=>setStayType(type)} className={`h-11 rounded-xl border text-sm font-semibold ${stayType===type?'border-[#047857] bg-[#ECFDF5] text-[#047857]':'border-[#E2E8F0]'}`}>{type}</button>)}</div>{stayType==='Daily'&&<label className="tenant-field">Number of days<input type="number" min={1} required value={numberOfDays} onChange={(event)=>setNumberOfDays(Number(event.target.value))}/></label>}<label className="tenant-field">Joining Date<input type="date" required min={new Date().toISOString().slice(0,10)} value={joinDate} onChange={(event)=>setJoinDate(event.target.value)}/></label><label className="tenant-field">Note for owner<textarea value={joinNotes} onChange={(event)=>setJoinNotes(event.target.value)} className="min-h-20"/></label>{joinFeedback&&<div role="status" className="rounded-xl border border-[#047857]/30 bg-[#ECFDF5] p-3 text-xs font-semibold text-[#047857]">{joinFeedback}</div>}<div className="flex gap-2"><button type="button" onClick={()=>setJoinOpen(false)} className="h-12 flex-1 rounded-xl border border-[#E2E8F0]">Cancel</button><button type="submit" className="h-12 flex-1 rounded-xl bg-[#047857] text-sm font-semibold text-white">Submit Request</button></div></form></div>;
  }

  const facilityItems: Array<[string, string, React.ComponentType<{className?:string}>, string, string]> = [
    ['Wi-Fi','Wi-Fi',Wifi,'#2563EB','#DBEAFE'],
    ['AC','AC',Wind,'#0891B2','#CFFAFE'],
    ['Food','Food',Utensils,'#EA580C','#FFEDD5'],
    ['Laundry','Laundry',WashingMachine,'#7C3AED','#EDE9FE'],
    ['Parking','Parking',Bike,'#047857','#D1FAE5'],
    ['Hot Water','Hot Water',Droplets,'#2563EB','#DBEAFE'],
    ['Power Backup','Power Backup',Zap,'#D97706','#FEF3C7'],
    ['Cleaning','Cleaning',Sparkles,'#DB2777','#FCE7F3'],
  ];
  const actualFacilities = facilityItems.filter(([key]) => property.amenities.some((amenity)=>amenity.toLowerCase().includes(key.toLowerCase()) || (key==='AC'&&amenity.toLowerCase().includes('ac')) || (key==='Cleaning'&&amenity.toLowerCase().includes('housekeeping'))));
  const hasCctv = property.amenities.some((item)=>item.toLowerCase().includes('cctv'));
  const hasSecurity = property.amenities.some((item)=>item.toLowerCase().includes('security'));
  const hasFire = property.amenities.some((item)=>item.toLowerCase().includes('fire'));
  const averageCategory = (key: 'food'|'hygiene'|'cleanliness'|'maintenance'|'service'|'safety') => {
    const values = reviews.map((review)=>key==='food'?review.categoryRatings.food:key==='hygiene'?review.categoryRatings.hygiene:review.categoryRatings[key]).filter((value):value is number=>typeof value==='number');
    return values.length ? values.reduce((sum,value)=>sum+value,0)/values.length : 0;
  };
  const mapUrl = `https://www.google.com/maps/search/?api=1&query=${encodeURIComponent(`${property.address}, ${property.locality}, ${property.city}, ${property.pinCode}`)}`;

  const SharingSection = ({compact=false}:{compact?:boolean}) => <section className="tenant-details-section">
    <h2>Choose Your Sharing</h2>
    <div className={`mt-3 grid gap-2 ${compact?'':'grid-cols-1'}`}>
      {sharingOptions.map((option)=>{
        const unavailable=option.availableBeds===0;
        return <button key={option.sharing} type="button" disabled={unavailable} onClick={()=>setJoinSharing(option.sharing)} className={`tenant-sharing-row ${joinSharing===option.sharing?'selected':''}`}>
          <span className="tenant-radio" aria-hidden="true"/><span className="tenant-bed-icon"><BedDouble/></span><span className="tenant-sharing-copy"><strong>{option.sharing} Sharing</strong><small>{unavailable?'Unavailable':`${option.availableBeds} beds available`}</small></span><span className="tenant-sharing-rent"><strong>{formatINR(option.rent)}</strong><small>/ month</small></span>
        </button>;
      })}
      {sharingOptions.length===0&&<p className="tenant-muted">No sharing options are currently available.</p>}
    </div>
  </section>;

  const RentSection = () => <section className="tenant-details-section">
    <h2>Rent & Deposit</h2>
    <div className="tenant-rent-summary">
      <div><span>Selected sharing</span><strong>{selectedOption?.sharing||'None'}</strong></div>
      <div><span>Monthly rent</span><strong>{formatINR(selectedOption?.rent||0)}</strong></div>
      <div><span>Security deposit</span><strong>{formatINR(selectedOption?.deposit||0)}</strong></div>
      <div className="tenant-rent-total"><span>Estimated initial payable</span><strong>{formatINR((selectedOption?.rent||0)+(selectedOption?.deposit||0))}</strong></div>
      <p className="tenant-muted">Estimate; final payable amount is confirmed at joining.</p>
    </div>
  </section>;

  const AmenitiesSection = () => <section className="tenant-details-section"><h2>Amenities & Facilities</h2>{actualFacilities.length?<div className="tenant-amenity-grid">{actualFacilities.map(([key,label,Icon,color,bg])=><div className="tenant-amenity" key={key}><span style={{color,background:bg}}><Icon/></span><small>{label}</small></div>)}</div>:<p className="tenant-muted">No amenities are listed.</p>}</section>;
  const FoodSection = () => <section className="tenant-details-section"><h2>Food & Mess</h2>{property.foodAvailable?<div className="tenant-food-card"><img src="/images/meal-lunch.svg" alt="Food meal" loading="lazy"/><div><strong>Food available</strong><p>{property.amenities.includes('Veg Only')?'Vegetarian':property.amenities.includes('Non-Veg')?'Vegetarian & Non-vegetarian':'Food options as configured by the PG'}</p></div></div>:<p className="tenant-muted">Food is not listed for this PG.</p>}</section>;
  const SafetySection = () => <section className="tenant-details-section"><h2>Safety & Security</h2><div className="tenant-info-card">{hasCctv&&<div className="tenant-info-row"><Cctv/><strong>CCTV surveillance</strong><span>Available</span></div>} {hasSecurity&&<div className="tenant-info-row"><ShieldCheck/><strong>Security staff</strong><span>Available</span></div>} {hasFire&&<div className="tenant-info-row"><FireExtinguisher/><strong>Fire safety</strong><span>Available</span></div>} {!hasCctv&&!hasSecurity&&!hasFire&&<p className="tenant-muted">No safety facilities are listed.</p>}</div></section>;
  const RulesSection = () => <section className="tenant-details-section"><h2>PG Rules</h2><div className="tenant-info-card">{property.houseRules.length?property.houseRules.map((rule,index)=><div className="tenant-info-row" key={rule}>{index===0?<Clock3/>:index===1?<Users/>:<ClipboardList/>}<strong>{rule}</strong></div>):<p className="tenant-muted">No PG rules are listed.</p>}<div className="tenant-info-row"><CalendarDays/><strong>Notice period</strong><span>{property.noticePeriodDays} days</span></div></div></section>;
  const LocationSection = () => <section className="tenant-details-section"><h2>Location</h2><div className="tenant-location-card"><MapPin/><div><strong>{property.address}</strong><p>{property.locality}, {property.city} {property.pinCode}</p>{property.landmark&&<p>Landmark: {property.landmark}</p>}</div><a href={mapUrl} target="_blank" rel="noreferrer">View on Map</a></div></section>;
  const ReviewsSection = () => <section className="tenant-details-section"><h2>Ratings & Reviews</h2><div className="tenant-reviews-card"><div className="tenant-rating-summary"><strong>{rating?rating.toFixed(1):'New'}</strong><div>{[1,2,3,4,5].map((star)=><Star key={star} className={star<=Math.round(rating)?'filled':''}/>)}</div><small>{reviews.length} reviews</small></div><div className="tenant-rating-bars">{([['Food','food'],['Cleanliness','cleanliness'],['Maintenance','maintenance'],['Service','service'],['Safety','safety']] as const).map(([label,key])=>{const value=averageCategory(key);return <div key={key}><span>{label}</span><div className="tenant-rating-track"><span style={{width:`${Math.min(100,value*20)}%`}}/></div><strong>{value?value.toFixed(1):'—'}</strong></div>;})}</div></div><div className="tenant-review-list">{reviews.length?reviews.map((review)=><article key={review.id}><span className="tenant-review-avatar"><UserRound/></span><div><strong>{review.tenantDisplayName}</strong><div className="tenant-review-stars"><Star/><span>{review.overallRating.toFixed(1)}</span></div><time>{review.date}</time><p>{review.message}</p></div></article>):<p className="tenant-muted">No reviews yet.</p>}</div></section>;

  const OverviewSections = () => <><AmenitiesSection/><FoodSection/><SafetySection/><div className="tenant-details-section"><h2>About this PG</h2><div className="tenant-about"><p className={descriptionExpanded?'':'tenant-description-preview'}>{property.description||'No description is available.'}</p>{property.description&&property.description.length>180&&<button type="button" onClick={()=>setDescriptionExpanded(!descriptionExpanded)}>{descriptionExpanded?'Read less':'Read more'}</button>}</div></div><RulesSection/><LocationSection/><ReviewsSection/></>;

  return <div className="tenant-details-page">
    <div className="tenant-details-layout">
      <section className="tenant-details-main">
        <div className="tenant-gallery">
          <div className="tenant-gallery-main"><SafeImage src={currentImage?.url} alt={property.name} className="h-full w-full object-cover"/>{images.length>1&&<><button type="button" aria-label="Previous image" onClick={()=>showImage(-1)}><ChevronLeft/></button><button type="button" aria-label="Next image" onClick={()=>showImage(1)}><ChevronRight/></button><span>{imageIndex+1} / {images.length}</span></>}</div>
          {images.length>1&&<div className="tenant-gallery-thumbnails">{images.map((image,index)=><button key={image.id} type="button" onClick={()=>setImageIndex(index)} className={index===imageIndex?'selected':''}><SafeImage src={image.url} alt={`${property.name} ${image.category}`} className="h-full w-full object-cover"/><small>{image.category}</small></button>)}</div>}
        </div>
        <div className="tenant-property-summary">
          <div className="tenant-property-category"><span>{property.category}</span>{property.locationVerificationStatus==='VERIFIED'&&<span className="verified"><ShieldCheck/>Verified</span>}</div>
          <h1>{property.name}</h1>
          <p className="tenant-property-location"><MapPin/> {property.locality}, {property.city}</p>
          <div className="tenant-property-meta"><span>{rating?`★ ${rating.toFixed(1)} (${reviews.length} reviews)`:'New · No ratings yet'}</span><strong>{totalAvailableBeds} beds available</strong></div>
          <div className="tenant-starting-rent"><div><small>Starting from</small><strong>{formatINR(startingRent)} <span>/ month</span></strong></div>{property.foodAvailable&&<span className="tenant-food-badge">Food available</span>}</div>
        </div>
        <nav className="tenant-details-tabs" aria-label="Property information">{(['Overview','Rooms','Facilities','Reviews'] as DetailsTab[]).map((tab)=><button key={tab} type="button" onClick={()=>setActiveTab(tab)} className={activeTab===tab?'active':''}>{tab}</button>)}</nav>
        <div className="tenant-details-tab-content">
          {activeTab==='Overview'&&<><SharingSection/><RentSection/><OverviewSections/></>}
          {activeTab==='Rooms'&&<><SharingSection/><RentSection/></>}
          {activeTab==='Facilities'&&<><AmenitiesSection/><FoodSection/><SafetySection/></>}
          {activeTab==='Reviews'&&<ReviewsSection/>}
        </div>
      </section>
      <aside className="tenant-details-summary">
        <div className="tenant-details-summary-card"><div className="tenant-property-category"><span>{property.category}</span>{property.locationVerificationStatus==='VERIFIED'&&<span className="verified"><ShieldCheck/>Verified</span>}</div><h2>{property.name}</h2><p className="tenant-property-location"><MapPin/> {property.locality}, {property.city}</p><p className="tenant-property-rating">{rating?`★ ${rating.toFixed(1)} (${reviews.length} reviews)`:'New · No ratings yet'}</p><div className="tenant-starting-rent"><div><small>Starting from</small><strong>{formatINR(startingRent)} <span>/ month</span></strong></div></div><SharingSection compact/><RentSection/><div className="tenant-summary-actions"><button type="button" aria-label="Contact Owner" onClick={()=>window.location.href=`tel:${property.ownerMobile}`}><Phone/>Contact Owner</button><button type="button" disabled={!selectedOption} onClick={()=>setJoinOpen(true)}>Request to Join</button></div></div>
      </aside>
    </div>
    <div className="tenant-details-action-bar"><div><strong>{selectedOption?.sharing||'No sharing'} Sharing</strong><span>{formatINR(selectedOption?.rent||0)} / mo</span></div><button type="button" aria-label="Contact Owner" onClick={()=>window.location.href=`tel:${property.ownerMobile}`}><Phone/></button><button type="button" disabled={!selectedOption} onClick={()=>setJoinOpen(true)}>Request to Join</button></div>
  </div>;
};
