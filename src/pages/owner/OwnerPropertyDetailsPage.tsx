import React, { useEffect, useMemo } from 'react';
import { useNavigate, useParams } from 'react-router-dom';
import {
  ArrowLeft,
  BedDouble,
  Building2,
  CheckCircle2,
  ChevronRight,
  ClipboardList,
  BedSingle,
  CalendarClock,
  DoorOpen,
  Layers,
  MapPin,
  Pencil,
  QrCode,
  Users,
} from 'lucide-react';
import { usePGFinder } from '../../context/PGFinderContext';
import { SafeImage, StatusText } from '../../components/ui/Primitives';

export const OwnerPropertyDetailsPage: React.FC = () => {
  const { propertyId = '' } = useParams();
  const navigate = useNavigate();
  const {
    currentUser,
    properties,
    floors,
    rooms,
    beds,
    stays,
    setOwnerSelectedPropertyId,
    updatePropertyListingStatus,
  } = usePGFinder();

  const property = properties.find(
    (item) => item.id === propertyId && item.ownerId === (currentUser?.id || 'usr-owner-1')
  );
  const propertyFloors = useMemo(
    () => floors.filter((floor) => floor.propertyId === propertyId),
    [floors, propertyId]
  );
  const propertyRooms = useMemo(
    () => rooms.filter((room) => room.propertyId === propertyId),
    [rooms, propertyId]
  );
  const propertyBeds = useMemo(
    () => beds.filter((bed) => bed.propertyId === propertyId),
    [beds, propertyId]
  );
  const activeTenants = stays.filter(
    (stay) => stay.propertyId === propertyId && stay.status === 'Active'
  ).length;
  const occupiedBeds = propertyBeds.filter((bed) => bed.status === 'Occupied').length;
  const availableBeds = propertyBeds.filter((bed) => bed.status === 'Available').length;
  const reservedBeds = propertyBeds.filter((bed) => bed.status === 'Reserved').length;
  const maintenanceBeds = propertyBeds.filter((bed) => bed.status === 'Under Maintenance').length;
  const inactiveBeds = propertyBeds.filter((bed) => bed.status === 'Inactive').length;
  const occupancyPercent = propertyBeds.length ? Math.round((occupiedBeds / propertyBeds.length) * 100) : 0;
  const operational =
    property?.approvalStatus === 'APPROVED' &&
    property.locationVerificationStatus === 'VERIFIED' &&
    !property.archived;
  const coverImage = property?.images.find((image) => image.isCover) || property?.images[0];
  const safetyAmenities = property?.amenities.filter((amenity) =>
    /cctv|security|fire|emergency|first aid|controlled entry/i.test(amenity)
  ) || [];
  const otherAmenities = property?.amenities.filter((amenity) => !safetyAmenities.includes(amenity)) || [];

  useEffect(() => {
    if (property) setOwnerSelectedPropertyId(property.id);
  }, [property, setOwnerSelectedPropertyId]);

  if (!property) {
    return (
      <section className="owner-card p-6 text-center">
        <Building2 className="mx-auto h-8 w-8 text-slate-400" />
        <h1 className="mt-3 text-lg font-bold">Property not found</h1>
        <p className="mt-1 text-sm text-slate-500">This PG is unavailable or you do not have access to it.</p>
        <button type="button" className="owner-primary-action mx-auto" onClick={() => navigate('/owner/properties')}>
          Back to My Properties
        </button>
      </section>
    );
  }

  return (
    <div className="owner-home space-y-5">
      <button
        type="button"
        onClick={() => navigate('/owner/properties')}
        className="inline-flex min-h-11 items-center gap-2 rounded-xl border border-[var(--pg-border)] bg-[var(--pg-surface)] px-3 text-sm font-semibold text-[var(--pg-text)]"
      >
        <ArrowLeft className="h-4 w-4" /> My Properties
      </button>

      <header className="owner-home-heading">
        <div className="min-w-0">
          <p className="owner-eyebrow">Property details</p>
          <h1 className="break-words">{property.name}</h1>
          <p className="inline-flex items-center gap-1"><MapPin className="h-3.5 w-3.5" />{property.locality}, {property.city}</p>
        </div>
        <button
          type="button"
          className="owner-icon-action shrink-0"
          onClick={() => navigate(`/owner/properties?edit=${encodeURIComponent(property.id)}`)}
          aria-label="Edit property"
          title="Edit property"
        >
          <Pencil className="h-4 w-4" />
        </button>
      </header>

      <div className="grid gap-4 lg:grid-cols-[minmax(0,1.6fr)_minmax(280px,0.8fr)]">
        <div className="space-y-4">
          <section className="overflow-hidden rounded-2xl border border-[var(--pg-border)] bg-[var(--pg-surface)]">
            <div className="grid gap-2 sm:grid-cols-[minmax(0,1.5fr)_minmax(120px,0.7fr)]">
              <SafeImage
                src={coverImage?.url}
                alt={`${property.name} property`}
                fallbackTitle={property.name}
                className="h-56 w-full object-cover sm:h-64"
              />
              <div className="grid grid-cols-2 gap-2 p-2 sm:grid-cols-1">
                {property.images.filter((image) => image.id !== coverImage?.id).slice(0, 2).map((image) => (
                  <SafeImage key={image.id} src={image.url} alt={`${property.name} ${image.category}`} className="h-28 w-full rounded-xl object-cover sm:h-[124px]" />
                ))}
                {property.images.length < 2 && (
                  <div className="flex min-h-24 items-center justify-center rounded-xl bg-slate-100 text-xs text-slate-500 dark:bg-slate-800 dark:text-slate-400">
                    Add property photos
                  </div>
                )}
              </div>
            </div>
            <div className="grid grid-cols-2 gap-3 p-4 sm:grid-cols-4">
              <div><span className="owner-eyebrow">Approval</span><StatusText status={property.approvalStatus} /></div>
              <div><span className="owner-eyebrow">Location</span><StatusText status={property.locationVerificationStatus} /></div>
              <div><span className="owner-eyebrow">Listing</span><StatusText status={property.listingStatus} /></div>
              <div><span className="owner-eyebrow">Property type</span><strong className="text-sm">{property.category}</strong></div>
            </div>
          </section>

          {(property.adminComment || property.locationNotes) && (
            <section className="rounded-2xl border border-amber-300 bg-amber-50 p-4 text-amber-900 dark:border-amber-800 dark:bg-amber-950/40 dark:text-amber-200">
              <h2 className="text-sm font-bold">Verification update</h2>
              <p className="mt-1 text-sm">{property.adminComment || property.locationNotes}</p>
            </section>
          )}

          <section className="owner-card p-4 sm:p-5">
            <h2 className="text-base font-bold">Property information</h2>
            <div className="mt-3 grid gap-4 text-sm sm:grid-cols-2">
              <div><span className="owner-eyebrow">Address</span><p>{property.address}, {property.locality}, {property.city} {property.pinCode}</p></div>
              <div><span className="owner-eyebrow">Landmark</span><p>{property.landmark || 'Not provided'}</p></div>
              <div><span className="owner-eyebrow">PG type</span><p>{property.propertyType} · {property.category}</p></div>
              <div><span className="owner-eyebrow">Established</span><p>{property.establishedYear}</p></div>
              <div><span className="owner-eyebrow">Food</span><p>{property.foodAvailable ? 'Available' : 'Not included'}</p></div>
              <div><span className="owner-eyebrow">Notice period</span><p>{property.noticePeriodDays} days</p></div>
              <div><span className="owner-eyebrow">Default rent</span><p>₹{property.defaultRent.toLocaleString('en-IN')} / month</p></div>
              <div><span className="owner-eyebrow">Default deposit</span><p>₹{property.defaultDeposit.toLocaleString('en-IN')}</p></div>
            </div>
            {property.description && <p className="mt-4 border-t border-[var(--pg-border)] pt-3 text-sm leading-6 text-[var(--pg-text-secondary)]">{property.description}</p>}
          </section>

          <section className="owner-card p-4 sm:p-5">
            <h2 className="text-base font-bold">Facilities</h2>
            {otherAmenities.length > 0 ? (
              <div className="mt-3 flex flex-wrap gap-2">
                {otherAmenities.map((amenity) => <span key={amenity} className="rounded-full bg-slate-100 px-3 py-1.5 text-xs dark:bg-slate-800">{amenity}</span>)}
              </div>
            ) : <p className="mt-2 text-sm text-[var(--pg-text-secondary)]">No facilities added yet.</p>}
          </section>

          <section className="owner-card p-4 sm:p-5">
            <h2 className="text-base font-bold">Safety information</h2>
            {safetyAmenities.length > 0 ? (
              <ul className="mt-3 grid gap-2 text-sm sm:grid-cols-2">
                {safetyAmenities.map((amenity) => <li key={amenity} className="flex items-center gap-2"><CheckCircle2 className="h-4 w-4 text-emerald-600" />{amenity}</li>)}
              </ul>
            ) : <p className="mt-2 text-sm text-[var(--pg-text-secondary)]">No safety facilities listed.</p>}
            <h3 className="mt-5 text-sm font-semibold">PG rules</h3>
            {property.houseRules.length > 0 ? (
              <ul className="mt-2 list-inside list-disc space-y-1 text-sm text-[var(--pg-text-secondary)]">
                {property.houseRules.map((rule, index) => <li key={`${rule}-${index}`}>{rule}</li>)}
              </ul>
            ) : <p className="mt-2 text-sm text-[var(--pg-text-secondary)]">No rules have been added.</p>}
          </section>

          <section className="owner-card p-4 sm:p-5">
            <h2 className="text-base font-bold">Property documents</h2>
            {property.documents.length > 0 ? (
              <div className="mt-3 divide-y divide-[var(--pg-border)]">
                {property.documents.map((document) => (
                  <div key={document.id} className="flex items-center justify-between gap-3 py-3 text-sm first:pt-0 last:pb-0">
                    <span className="min-w-0">
                      <strong className="block truncate">{document.type}</strong>
                      <small className="mt-1 block truncate text-[var(--pg-text-secondary)]">{document.name}</small>
                    </span>
                    <StatusText status={document.status} />
                  </div>
                ))}
              </div>
            ) : <p className="mt-2 text-sm text-[var(--pg-text-secondary)]">No documents have been added.</p>}
          </section>
        </div>

        <aside className="space-y-4">
          <section className="owner-card p-4 sm:p-5">
            <h2 className="text-base font-bold">Property at a glance</h2>
            <div className="owner-property-overview-grid">
              {[
                ['Floors', propertyFloors.length, Layers, 'floors'],
                ['Rooms', propertyRooms.length, DoorOpen, 'rooms'],
                ['Total Beds', propertyBeds.length, BedDouble, 'beds'],
                ['Occupied', occupiedBeds, Users, 'occupied'],
                ['Available', availableBeds, BedSingle, 'available'],
                ['Reserved', reservedBeds, CalendarClock, 'reserved'],
              ].map(([label, count, Icon, tone]) => {
                const IconComponent = Icon as React.ComponentType<{className?:string}>;
                return (
                  <div key={String(label)} className={`owner-property-overview-card owner-property-overview-${tone}`}>
                    <span className="owner-property-overview-icon"><IconComponent /></span>
                    <div><strong>{String(count)}</strong><span>{String(label)}</span></div>
                  </div>
                );
              })}
            </div>
            <div className="owner-property-occupancy">
              <div><span>Occupancy</span><strong>{occupancyPercent}%</strong></div>
              <div className="owner-property-occupancy-track">
                {propertyBeds.length>0&&<>
                  <span style={{width:`${occupiedBeds/propertyBeds.length*100}%`,background:'#059669'}} />
                  <span style={{width:`${availableBeds/propertyBeds.length*100}%`,background:'#60A5FA'}} />
                  <span style={{width:`${reservedBeds/propertyBeds.length*100}%`,background:'#F59E0B'}} />
                  <span style={{width:`${maintenanceBeds/propertyBeds.length*100}%`,background:'#DC2626'}} />
                  <span style={{width:`${inactiveBeds/propertyBeds.length*100}%`,background:'#94A3B8'}} />
                </>}
              </div>
              {(maintenanceBeds>0||inactiveBeds>0)&&<p>{maintenanceBeds} maintenance · {inactiveBeds} inactive</p>}
            </div>
            <div className="mt-4 grid gap-2">
              <button type="button" disabled={!operational} className="owner-primary-action w-full disabled:cursor-not-allowed disabled:opacity-50" onClick={() => navigate(`/owner/floors-beds/${property.id}`)}>
                <BedDouble className="h-4 w-4" /> Manage Floors &amp; Beds
              </button>
              <button type="button" disabled={!operational} className="owner-secondary-action w-full disabled:cursor-not-allowed disabled:opacity-50" onClick={() => navigate(`/owner/tenants?propertyId=${encodeURIComponent(property.id)}`)}>
                <Users className="h-4 w-4" /> Manage Tenants
              </button>
              <button type="button" disabled={!operational} className="owner-secondary-action w-full disabled:cursor-not-allowed disabled:opacity-50" onClick={() => navigate(`/owner/tenant-onboarding?propertyId=${encodeURIComponent(property.id)}&tab=qr`)}>
                <QrCode className="h-4 w-4" /> View Joining QR
              </button>
            </div>
            {!operational && <p className="mt-3 text-xs text-amber-700 dark:text-amber-300">Property operations open after approval and location verification.</p>}
          </section>

          <section className="owner-card space-y-2 p-4 sm:p-5">
            <h2 className="mb-2 text-base font-bold">Property actions</h2>
            {property.listingStatus === 'PUBLISHED' ? (
              <button type="button" className="owner-secondary-action w-full" onClick={() => navigate(`/tenant/explore/${property.id}`)}>
                View public listing <ChevronRight className="h-4 w-4" />
              </button>
            ) : (
              <button
                type="button"
                disabled={!operational}
                className="owner-secondary-action w-full disabled:cursor-not-allowed disabled:opacity-50"
                onClick={() => updatePropertyListingStatus(property.id, 'PUBLISHED')}
              >
                Publish public listing <ChevronRight className="h-4 w-4" />
              </button>
            )}
            <button type="button" className="owner-secondary-action w-full" onClick={() => navigate(`/owner/properties?qr=open&propertyId=${encodeURIComponent(property.id)}`)}>
              <QrCode className="h-4 w-4" /> Joining QR <ChevronRight className="h-4 w-4" />
            </button>
            <button type="button" className="owner-secondary-action w-full" onClick={() => navigate('/owner/more?section=subscription')}>
              <ClipboardList className="h-4 w-4" /> Plans &amp; promotion <ChevronRight className="h-4 w-4" />
            </button>
          </section>
        </aside>
      </div>
      <div className="owner-property-detail-actions">
        <button type="button" onClick={() => navigate(`/owner/properties?edit=${encodeURIComponent(property.id)}`)}>Edit PG</button>
        <button type="button" disabled={!operational} onClick={() => navigate(`/owner/floors-beds/${property.id}`)}>Manage Beds</button>
      </div>
    </div>
  );
};
