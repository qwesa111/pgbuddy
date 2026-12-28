import React, { useEffect, useMemo, useState } from 'react';
import { Link, useSearchParams } from 'react-router-dom';
import {
  AlertCircle,
  Building2,
  Check,
  ChevronLeft,
  ChevronRight,
  Clock3,
  CookingPot,
  Coffee,
  CalendarDays,
  Eye,
  Moon,
  Pencil,
  RefreshCw,
  Salad,
  Sun,
  UtensilsCrossed,
} from 'lucide-react';
import { FullScreenActionPage } from '../../components/ui/FullScreenActionPage';
import { Skeleton } from '../../components/ui/AnimationAndSkeleton';
import { HomeSection, HomeText } from '../../pages/tenant/tenantHomeMotion';
import {
  getOwnerPropertyModule,
  getOwnerPropertyRevisionStatus,
  listOwnerPropertySummaries,
  PropertyFoodMenuEntry,
  PropertyMealType,
  PropertyRecord,
} from './propertyApi';
import { createDefaultFoodMenu, normalizeMenu, WEEK_DAYS } from './propertyMenu';
import { OwnerPropertyModulePage } from './OwnerPropertyModulePage';
import '../../pages/tenant/tenantHome.css';

const PROPERTY_PAGE_SIZE = 50;
const DAY_SHORT_NAMES = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const MEALS: Array<{
  type: PropertyMealType;
  label: string;
  setting: 'breakfastAvailable' | 'lunchAvailable' | 'eveningSnacksAvailable' | 'dinnerAvailable';
  tint: string;
  overviewTint: string;
}> = [
  { type: 'BREAKFAST', label: 'Breakfast', setting: 'breakfastAvailable', tint: 'bg-amber-50 border-amber-200 dark:bg-amber-950/20 dark:border-amber-900', overviewTint: 'owner-food-meal-breakfast' },
  { type: 'LUNCH', label: 'Lunch', setting: 'lunchAvailable', tint: 'bg-emerald-50 border-emerald-200 dark:bg-emerald-950/20 dark:border-emerald-900', overviewTint: 'owner-food-meal-lunch' },
  { type: 'SNACKS', label: 'Evening snacks', setting: 'eveningSnacksAvailable', tint: 'bg-violet-50 border-violet-200 dark:bg-violet-950/20 dark:border-violet-900', overviewTint: 'owner-food-meal-snacks' },
  { type: 'DINNER', label: 'Dinner', setting: 'dinnerAvailable', tint: 'bg-sky-50 border-sky-200 dark:bg-sky-950/20 dark:border-sky-900', overviewTint: 'owner-food-meal-dinner' },
];

type FoodEditorTab = 'settings' | 'timings' | 'menu' | 'facilities';
type FoodAction =
  | { type: 'editor'; tab: FoodEditorTab; clearFood?: boolean; menuDay?: number }
  | { type: 'week'; day: number }
  | { type: 'view'; tab: 'settings' | 'timings' };

function titleCase(value: string): string {
  return value.replaceAll('_', ' ').toLowerCase().replace(/\b\w/g, (letter) => letter.toUpperCase());
}

function mealAvailability(property: PropertyRecord, meal: typeof MEALS[number]): 'Available' | 'Unavailable' | 'Not configured' {
  const food = property.food;
  if (food === null) return 'Not configured';
  if (!food.foodAvailable) return 'Unavailable';
  const value = food[meal.setting];
  return typeof value === 'boolean' ? (value ? 'Available' : 'Unavailable') : 'Not configured';
}

function menuFor(property: PropertyRecord): PropertyFoodMenuEntry[] {
  const entries = property.foodMenu ?? [];
  const mode = property.food?.menuConfigurationMode;
  return mode && mode !== 'NOT_CONFIGURED'
    ? normalizeMenu(entries, mode)
    : createDefaultFoodMenu(entries);
}

function hasConfiguredMenu(property: PropertyRecord): boolean {
  const mode = property.food?.menuConfigurationMode;
  return Boolean(mode && mode !== 'NOT_CONFIGURED');
}

function approvalLabel(
  property: PropertyRecord,
  pending: boolean,
  draft: boolean,
): string {
  if (property.approvalStatus !== 'APPROVED') return titleCase(property.approvalStatus);
  if (pending) return 'Pending approval';
  if (draft) return 'Draft changes';
  return 'Approved';
}

function MealIcon({ type, size = 18 }: { type: PropertyMealType; size?: number }) {
  if (type === 'BREAKFAST') return <Sun size={size} aria-hidden="true" />;
  if (type === 'LUNCH') return <UtensilsCrossed size={size} aria-hidden="true" />;
  if (type === 'SNACKS') return <Coffee size={size} aria-hidden="true" />;
  return <Moon size={size} aria-hidden="true" />;
}

function MealAvailabilityCard({ property, meal }: { property: PropertyRecord; meal: typeof MEALS[number] }) {
  const availability = mealAvailability(property, meal);

  return (
    <article className={`owner-food-meal-tile ${meal.overviewTint}`}>
      <span className="owner-food-meal-icon"><MealIcon type={meal.type} /></span>
      <span className="owner-food-meal-name">{meal.label}</span>
      <span className={`owner-food-meal-status ${availability === 'Available' ? 'is-available' : ''}`}>
        {availability === 'Available' ? <Check size={13} aria-hidden="true" /> : availability}
      </span>
    </article>
  );
}

function MealCard({
  property,
  meal,
  menu,
  day,
}: {
  property: PropertyRecord;
  meal: typeof MEALS[number];
  menu: PropertyFoodMenuEntry[];
  day: number;
}) {
  const entry = menu.find((item) => item.dayOfWeek === day && item.mealType === meal.type);
  const availability = entry?.isAvailable === false ? 'Unavailable' : mealAvailability(property, meal);
  const dishes = availability !== 'Unavailable' && entry?.isAvailable ? entry.dishes.filter(Boolean) : [];
  const defaultTiming = property.food?.defaultMealTimings?.[meal.type];
  const startTime = entry?.startTime || defaultTiming?.start;
  const endTime = entry?.endTime || defaultTiming?.end;
  const time = availability !== 'Unavailable' && (startTime || endTime)
    ? `${startTime || 'Time not set'} - ${endTime || 'Time not set'}`
    : null;

  return (
    <article className={`owner-food-menu-meal-card ${meal.tint}`}>
      <div className="flex items-start justify-between gap-2">
        <h3 className="flex min-w-0 items-center gap-2 font-semibold"><MealIcon type={meal.type} />{meal.label}</h3>
        <span className={`rounded-full px-2 py-1 text-[10px] font-semibold ${
          availability === 'Available'
            ? 'bg-emerald-100 text-emerald-800 dark:bg-emerald-900/60 dark:text-emerald-200'
            : availability === 'Unavailable'
              ? 'bg-slate-200 text-slate-700 dark:bg-slate-800 dark:text-slate-300'
              : 'bg-amber-100 text-amber-800 dark:bg-amber-900/50 dark:text-amber-200'
        }`}>{availability}</span>
      </div>
      {dishes.length > 0
        ? <p className="mt-3 text-sm leading-5 [overflow-wrap:anywhere]">{dishes.join(', ')}</p>
        : <p className="mt-3 text-sm text-slate-500 dark:text-slate-400">
          {availability === 'Available' ? 'No menu items configured' : availability}
        </p>}
      {time && <p className="mt-2 inline-flex items-center gap-1.5 text-xs text-slate-600 dark:text-slate-300"><Clock3 size={13} />{time}</p>}
    </article>
  );
}

function WeeklyMenuRow({
  property,
  meal,
  menu,
  day,
  canEdit,
  onEdit,
}: {
  property: PropertyRecord;
  meal: typeof MEALS[number];
  menu: PropertyFoodMenuEntry[];
  day: number;
  canEdit: boolean;
  onEdit?: () => void;
}) {
  const entry = menu.find((item) => item.dayOfWeek === day && item.mealType === meal.type);
  const availability = entry?.isAvailable === false ? 'Unavailable' : mealAvailability(property, meal);
  const dishes = availability !== 'Unavailable' && entry?.isAvailable ? entry.dishes.filter(Boolean) : [];
  const defaultTiming = property.food?.defaultMealTimings?.[meal.type];
  const startTime = entry?.startTime || defaultTiming?.start;
  const endTime = entry?.endTime || defaultTiming?.end;
  const time = availability !== 'Unavailable' && (startTime || endTime)
    ? `${startTime || 'Time not set'} - ${endTime || 'Time not set'}`
    : null;

  return (
    <article className={`owner-food-menu-row ${meal.tint}`}>
      <span className="owner-food-menu-row-icon"><MealIcon type={meal.type} size={20} /></span>
      <div className="owner-food-menu-row-copy">
        <h3>{meal.label}</h3>
        <p>{dishes.length ? dishes.join(', ') : availability === 'Available' ? 'No menu items configured' : availability}</p>
        {time && <small><Clock3 size={13} aria-hidden="true" />{time}</small>}
      </div>
      {canEdit && onEdit && (
        <button type="button" onClick={onEdit} aria-label={`Edit ${meal.label} for ${WEEK_DAYS[day - 1]}`} className="owner-food-menu-edit">
          <Pencil size={17} aria-hidden="true" />
        </button>
      )}
    </article>
  );
}

function WeeklyMenuPage({
  property,
  initialDay,
  canEdit,
  onClose,
  onRefresh,
}: {
  property: PropertyRecord;
  initialDay: number;
  canEdit: boolean;
  onClose: () => void;
  onRefresh: () => void;
}) {
  const menu = menuFor(property);
  const menuConfigured = hasConfiguredMenu(property);
  const [activeDay, setActiveDay] = useState(initialDay);
  const [activeView, setActiveView] = useState<'menu' | 'preview'>('menu');
  const [editingMenu, setEditingMenu] = useState(false);
  const selectedDayRef = React.useRef<HTMLButtonElement>(null);

  useEffect(() => {
    selectedDayRef.current?.scrollIntoView({ block: 'nearest', inline: 'nearest' });
  }, [activeDay]);

  return (
    <FullScreenActionPage
      title="Weekly Menu"
      description={property.propertyName || 'Property menu'}
      stackLevel={1}
      className="owner-food-action-page"
      onClose={onClose}
    >
      <div className="owner-food-weekly-page">
        <div className="owner-food-view-tabs" role="tablist" aria-label="Weekly menu view">
          {(['menu', 'preview'] as const).map((view) => (
            <button key={view} type="button" role="tab" aria-selected={activeView === view} onClick={() => setActiveView(view)}>
              {view === 'menu' ? <CookingPot size={17} /> : <Eye size={17} />}
              {view === 'menu' ? 'Menu' : 'Preview'}
            </button>
          ))}
        </div>
        <div className="owner-food-day-strip" role="tablist" aria-label="Select menu day">
          {WEEK_DAYS.map((day, index) => (
            <button
              key={day}
              ref={activeDay === index + 1 ? selectedDayRef : undefined}
              type="button"
              role="tab"
              aria-selected={activeDay === index + 1}
              onClick={() => setActiveDay(index + 1)}
            >
              {day.slice(0, 3)}
            </button>
          ))}
        </div>
        <section className="owner-food-weekly-day">
          <header>
            <h2><CalendarDays size={19} aria-hidden="true" />{WEEK_DAYS[activeDay - 1]} Menu</h2>
            {activeView === 'menu' && canEdit && (
              <button type="button" onClick={() => setEditingMenu(true)} className="owner-food-copy-action">
                <Pencil size={15} aria-hidden="true" />Edit day
              </button>
            )}
          </header>
          {!property.food?.foodAvailable ? (
            <p className="owner-food-empty-menu">Food service is unavailable for this property.</p>
          ) : !menuConfigured ? (
            <p className="owner-food-empty-menu">Weekly menu is not configured.</p>
          ) : activeView === 'menu' ? (
            <div className="owner-food-weekly-rows">
              {MEALS.map((meal) => (
                <WeeklyMenuRow
                  key={meal.type}
                  property={property}
                  meal={meal}
                  menu={menu}
                  day={activeDay}
                  canEdit={canEdit}
                  onEdit={() => setEditingMenu(true)}
                />
              ))}
            </div>
          ) : (
            <div className="owner-food-weekly-preview">
              {WEEK_DAYS.map((day, index) => <article key={day} className="owner-food-preview-day"><h3>{day}</h3>{MEALS.map(meal => <MealCard key={meal.type} property={property} meal={meal} menu={menu} day={index + 1} />)}</article>)}
            </div>
          )}
        </section>
      </div>
      {editingMenu && (
        <OwnerPropertyModulePage
          propertyId={property.id}
          section="food"
          initialFoodTab="menu"
          initialMenuDay={activeDay}
          stackLevel={2}
          onClose={() => {
            setEditingMenu(false);
            onRefresh();
          }}
        />
      )}
    </FullScreenActionPage>
  );
}

function ReadOnlyFoodPage({
  property,
  tab,
  pending,
  draft,
  onClose,
}: {
  property: PropertyRecord;
  tab: 'settings' | 'timings';
  pending: boolean;
  draft: boolean;
  onClose: () => void;
}) {
  const food = property.food;
  const label = (value: string | boolean | undefined | null) => {
    if (typeof value === 'boolean') return value ? 'Yes' : 'No';
    return value ? titleCase(value) : 'Not configured';
  };
  const facilities: Array<[string, boolean | undefined]> = food ? ([
    ['Packed breakfast', food.packedBreakfast],
    ['Packed lunch', food.packedLunch],
    ['Special dietary requests', food.specialDietaryRequests],
    ['Sunday food', food.sundayFoodAvailable],
    ['Public holiday food', food.publicHolidayFoodAvailable],
    ['Vegetarian', food.vegetarianAvailable],
    ['Non-vegetarian', food.nonVegetarianAvailable],
    ['Eggs', food.eggsAvailable],
    ['Jain meals', food.jainAvailable],
    ['Breakfast', food.breakfastAvailable],
    ['Lunch', food.lunchAvailable],
    ['Evening snacks', food.eveningSnacksAvailable],
    ['Dinner', food.dinnerAvailable],
    ['Food carriage', food.foodCarriageAvailable],
    ['Self-cooking', food.selfCookingAvailable],
  ] as Array<[string, boolean | undefined]>).filter(([, available]) => available !== undefined) : [];

  return (
    <FullScreenActionPage
      title={tab === 'settings' ? 'Food Settings' : 'Meal Timings'}
      description={property.propertyName || 'Food & Mess'}
      stackLevel={1}
      className="owner-food-action-page"
      onClose={onClose}
    >
      <div className="mx-auto max-w-4xl space-y-4">
        {tab === 'settings' ? (
          food === null ? (
            <section className="rounded-2xl border border-dashed border-slate-300 bg-white p-5 text-sm dark:border-slate-700 dark:bg-[#111827]">Food &amp; Mess is not configured.</section>
          ) : (
            <>
              <section className="rounded-2xl border border-emerald-200 bg-emerald-50 p-5 dark:border-emerald-900 dark:bg-emerald-950/30">
                <h2 className="font-semibold">Food service</h2>
                <div className="mt-3 grid gap-3 sm:grid-cols-2">
                  {[
                    ['Food availability', food.foodAvailable ? 'Available' : 'Unavailable'],
                    ['Food type', label(food.foodType)],
                    ['Preparation method', label(food.preparationType)],
                    ['Serving method', label(food.servingMethod)],
                    ['Additional servings', label(food.additionalServings)],
                    ['Food charges', food.foodChargeMode ? ({
                      INCLUDED: 'Included in rent',
                      SEPARATE: 'Charged separately',
                      NOT_APPLICABLE: 'No food charge',
                    } as const)[food.foodChargeMode] : 'Not specified'],
                    ['Approval status', approvalLabel(property, pending, draft)],
                  ].map(([name, value]) => (
                    <div key={name} className="rounded-xl bg-white/80 p-3 dark:bg-slate-900/60">
                      <p className="text-xs text-slate-500 dark:text-slate-400">{name}</p>
                      <p className="mt-1 font-semibold">{value}</p>
                    </div>
                  ))}
                </div>
              </section>
              <section className="rounded-2xl border border-slate-200 bg-white p-5 dark:border-slate-700 dark:bg-[#111827]">
                <h2 className="font-semibold">Food facilities</h2>
                <div className="mt-3 grid gap-2 sm:grid-cols-2">
                  {facilities.map(([name, value]) => (
                    <div key={name} className="flex justify-between gap-3 rounded-xl border border-slate-200 p-3 text-sm dark:border-slate-700">
                      <span>{name}</span><strong>{label(value)}</strong>
                    </div>
                  ))}
                </div>
              </section>
            </>
          )
        ) : food === null ? (
          <section className="rounded-2xl border border-dashed border-slate-300 bg-white p-5 text-sm dark:border-slate-700 dark:bg-[#111827]">Meal timings are not configured.</section>
        ) : (
          <section className="rounded-2xl border border-slate-200 bg-white p-5 dark:border-slate-700 dark:bg-[#111827]">
            <h2 className="font-semibold">Timing mode: {label(food.mealTimingMode)}</h2>
            <div className="mt-3 grid gap-3 sm:grid-cols-2">
              {MEALS.map((meal) => {
                const timing = food.defaultMealTimings?.[meal.type];
                return (
                  <article key={meal.type} className={`rounded-2xl border p-4 ${meal.tint}`}>
                    <h3 className="font-semibold">{meal.label}</h3>
                    <p className="mt-2 text-sm">{timing?.start || 'Start not set'} - {timing?.end || 'End not set'}</p>
                  </article>
                );
              })}
            </div>
          </section>
        )}
      </div>
    </FullScreenActionPage>
  );
}

export function OwnerFoodMenuPage() {
  const [searchParams, setSearchParams] = useSearchParams();
  const [properties, setProperties] = useState<PropertyRecord[]>([]);
  const [totalCount, setTotalCount] = useState(0);
  const [offset, setOffset] = useState(0);
  const [selectedPropertyId, setSelectedPropertyId] = useState(searchParams.get('propertyId') || '');
  const [property, setProperty] = useState<PropertyRecord | null>(null);
  const [revisionStatus, setRevisionStatus] = useState<Awaited<ReturnType<typeof getOwnerPropertyRevisionStatus>>>(null);
  const [loadingProperties, setLoadingProperties] = useState(true);
  const [loadingProperty, setLoadingProperty] = useState(false);
  const [error, setError] = useState('');
  const [refreshVersion, setRefreshVersion] = useState(0);
  const [activeDay, setActiveDay] = useState(1);
  const [action, setAction] = useState<FoodAction | null>(null);
  const selectedPreviewDayRef = React.useRef<HTMLButtonElement>(null);

  useEffect(() => {
    const queryPropertyId = searchParams.get('propertyId') || '';
    if (queryPropertyId !== selectedPropertyId) setSelectedPropertyId(queryPropertyId);
  }, [searchParams, selectedPropertyId]);

  useEffect(() => {
    selectedPreviewDayRef.current?.scrollIntoView({ block: 'nearest', inline: 'nearest' });
  }, [activeDay]);

  useEffect(() => {
    let active = true;
    setLoadingProperties(true);
    setError('');
    void listOwnerPropertySummaries({ limit: PROPERTY_PAGE_SIZE, offset, status: 'ALL' })
      .then((result) => {
        if (!active) return;
        const availableProperties = result.items.filter((item) => !item.archivedAt);
        setProperties(availableProperties);
        setTotalCount(result.totalCount);
        if (!selectedPropertyId && availableProperties[0]) {
          setSelectedPropertyId(availableProperties[0].id);
          setSearchParams({ section: 'food', propertyId: availableProperties[0].id }, { replace: true });
        }
      })
      .catch((reason: unknown) => {
        if (active) setError(reason instanceof Error ? reason.message : 'Properties could not be loaded.');
      })
      .finally(() => {
        if (active) setLoadingProperties(false);
      });
    return () => { active = false; };
  }, [offset, refreshVersion, selectedPropertyId, setSearchParams]);

  useEffect(() => {
    if (!selectedPropertyId) {
      setProperty(null);
      setRevisionStatus(null);
      return;
    }
    let active = true;
    setLoadingProperty(true);
    setError('');
    setProperty(null);
    setRevisionStatus(null);
    void (async () => {
      const summary = properties.find((item) => item.id === selectedPropertyId)
        ?? (await listOwnerPropertySummaries({
          limit: 1,
          offset: 0,
          propertyId: selectedPropertyId,
          status: 'ALL',
        })).items[0];
      if (!summary) throw new Error('The selected property is no longer available.');

      let nextProperty = summary;
      let nextRevisionStatus: Awaited<ReturnType<typeof getOwnerPropertyRevisionStatus>> = null;
      if (summary.approvalStatus === 'APPROVED') {
        nextRevisionStatus = await getOwnerPropertyRevisionStatus(summary.id);
        if (!nextRevisionStatus?.pendingRevisionId) {
          const module = await getOwnerPropertyModule(summary.id, 'FOOD');
          nextProperty = module.property;
        }
      }
      if (!active) return;
      setProperty(nextProperty);
      setRevisionStatus(nextRevisionStatus);
    })()
      .catch((reason: unknown) => {
        if (active) setError(reason instanceof Error ? reason.message : 'Food settings could not be loaded.');
      })
      .finally(() => {
        if (active) setLoadingProperty(false);
      });
    return () => { active = false; };
  }, [properties, refreshVersion, selectedPropertyId]);

  const currentPage = Math.floor(offset / PROPERTY_PAGE_SIZE) + 1;
  const pageCount = Math.max(1, Math.ceil(totalCount / PROPERTY_PAGE_SIZE));
  const selectedOption = useMemo(
    () => property && !properties.some((item) => item.id === property.id) ? property : null,
    [properties, property],
  );
  const menu = property ? menuFor(property) : [];
  const canEdit = property?.approvalStatus === 'APPROVED' && !revisionStatus?.pendingRevisionId;
  const food = property ? property.food : null;
  const currentApprovalStatus = property
    ? approvalLabel(property, Boolean(revisionStatus?.pendingRevisionId), Boolean(revisionStatus?.draftRevisionId))
    : '';
  const menuConfigured = property ? hasConfiguredMenu(property) : false;
  const selectProperty = (propertyId: string) => {
    setAction(null);
    setSelectedPropertyId(propertyId);
    setSearchParams({ section: 'food', ...(propertyId ? { propertyId } : {}) });
  };
  const refresh = () => setRefreshVersion((version) => version + 1);
  const closeEditor = () => {
    setAction(null);
    refresh();
  };

  return (
    <div className="owner-food-menu-page mx-auto w-full max-w-7xl space-y-3 pb-[calc(env(safe-area-inset-bottom)+0.5rem)]">
      <HomeSection className="owner-food-hero"><Link to="/owner" aria-label="Back to Owner dashboard"><ChevronLeft size={22} /></Link><div><span className="owner-food-brand"><Building2 size={18} />PG Buddy</span><h1><HomeText>Food &amp; Mess Menu</HomeText></h1><p>Manage food facilities, timings and weekly menu.</p></div></HomeSection>
      <HomeSection delay={70} className="owner-food-property-picker flex min-w-0 items-center gap-2 rounded-2xl border border-slate-200 bg-white p-2 dark:border-slate-700 dark:bg-[#111827]">
        <span className="owner-food-property-photo">{(property?.photos.find(photo => photo.isCover && photo.mediaUrl)?.mediaUrl || property?.photos.find(photo => photo.mediaUrl)?.mediaUrl) ? <img src={(property?.photos.find(photo => photo.isCover && photo.mediaUrl)?.mediaUrl || property?.photos.find(photo => photo.mediaUrl)?.mediaUrl)!} alt={property?.propertyName || 'Selected property'} /> : <Building2 size={25} />}</span>
        <label className="sr-only" htmlFor="owner-food-property">Selected property; switch property</label>
        <div className="owner-food-property-identity"><select
          id="owner-food-property"
          value={selectedPropertyId}
          onChange={(event) => selectProperty(event.target.value)}
          disabled={loadingProperties || (properties.length === 0 && !selectedOption)}
          className="owner-food-property-select h-10 min-w-0 flex-1 rounded-xl border-0 bg-transparent px-2 text-sm font-semibold dark:bg-transparent"
        >
          <option value="">Select a property</option>
          {selectedOption && <option value={selectedOption.id}>{selectedOption.propertyName || selectedOption.propertyCode}</option>}
          {properties.map((item) => <option key={item.id} value={item.id}>{item.propertyName || item.propertyCode}</option>)}
        </select>{property?.propertyCode && <p>{property.propertyCode}</p>}</div>
        {pageCount > 1 && (
          <div className="owner-food-property-pages flex shrink-0 items-center gap-1">
            <button type="button" disabled={offset === 0 || loadingProperties} onClick={() => setOffset((value) => Math.max(0, value - PROPERTY_PAGE_SIZE))} aria-label="Previous properties" className="grid size-9 place-items-center rounded-lg border border-slate-300 disabled:opacity-40 dark:border-slate-600"><ChevronLeft size={17} /></button>
            <span className="min-w-10 text-center text-[10px] text-slate-500">{currentPage}/{pageCount}</span>
            <button type="button" disabled={currentPage >= pageCount || loadingProperties} onClick={() => setOffset((value) => value + PROPERTY_PAGE_SIZE)} aria-label="Next properties" className="grid size-9 place-items-center rounded-lg border border-slate-300 disabled:opacity-40 dark:border-slate-600"><ChevronRight size={17} /></button>
          </div>
        )}
        <button
          type="button"
          disabled={loadingProperties || (properties.length === 0 && !selectedOption)}
          onClick={() => document.getElementById('owner-food-property')?.click()}
          className="owner-food-switch-button min-h-10 shrink-0 rounded-xl border border-slate-200 px-3 text-xs font-semibold dark:border-slate-700"
        >Switch</button>
      </HomeSection>

      {error && (
        <div role="alert" className="flex flex-wrap items-center justify-between gap-3 rounded-2xl border border-red-200 bg-red-50 p-4 text-sm text-red-800 dark:border-red-900 dark:bg-red-950/30 dark:text-red-200">
          <span className="inline-flex items-center gap-2"><AlertCircle size={18} />{error}</span>
          <button type="button" onClick={refresh} className="inline-flex min-h-10 items-center gap-2 rounded-xl border border-red-300 px-3 font-semibold"><RefreshCw size={15} />Retry</button>
        </div>
      )}

      {!loadingProperties && properties.length === 0 && !error && (
        <section className="rounded-3xl border border-dashed border-slate-300 bg-white p-8 text-center dark:border-slate-700 dark:bg-[#111827]">
          <Building2 className="mx-auto text-slate-400" size={30} />
          <h2 className="mt-3 font-semibold">No properties available</h2>
          <p className="mt-1 text-sm text-slate-500 dark:text-slate-400">Food settings appear here after an owner property is available.</p>
        </section>
      )}

      {((loadingProperties && !selectedPropertyId) || (loadingProperty && !property)) && (
        <div role="status" aria-label="Loading food settings" className="owner-food-loading-card rounded-2xl border border-slate-200 bg-white p-4 dark:border-slate-700 dark:bg-[#111827]">
          <Skeleton className="h-5 w-1/2" />
          <div className="mt-4 grid grid-cols-2 gap-2 sm:grid-cols-4">{MEALS.map((meal) => <Skeleton key={meal.type} className="h-16 rounded-xl" />)}</div>
          <div className="mt-4 space-y-2">{[0, 1, 2].map((item) => <Skeleton key={item} className="h-12 rounded-xl" />)}</div>
        </div>
      )}
      {property && !loadingProperty && food === null && (
        <HomeSection delay={140} className="rounded-3xl border border-dashed border-emerald-300 bg-white p-7 text-center dark:border-emerald-900 dark:bg-[#111827]">
          <span className="mx-auto grid size-14 place-items-center rounded-2xl bg-emerald-50 text-[#047857] dark:bg-emerald-950/40 dark:text-emerald-300">
            <UtensilsCrossed size={27} />
          </span>
          <h2 className="mt-4 text-lg font-bold">Food &amp; Mess Not Configured</h2>
          <p className="mx-auto mt-2 max-w-md text-sm text-slate-500 dark:text-slate-400">Add this property&apos;s food availability, meal timings, facilities and weekly menu.</p>
          {property.approvalStatus !== 'APPROVED' ? (
            <p className="mt-3 text-xs text-amber-700 dark:text-amber-300">Food module editing is available after property approval.</p>
          ) : revisionStatus?.pendingRevisionId ? (
            <p className="mt-3 text-xs text-amber-700 dark:text-amber-300">A property update is pending approval. You can add food settings after review.</p>
          ) : (
            <button type="button" disabled={!canEdit} onClick={() => setAction({ type: 'editor', tab: 'settings' })} className="mt-5 inline-flex min-h-11 items-center justify-center gap-2 rounded-xl bg-[#047857] px-5 text-sm font-semibold text-white disabled:opacity-50">
              <Salad size={17} />Configure Food &amp; Mess
            </button>
          )}
        </HomeSection>
      )}
      {property && !loadingProperty && food && (
        <>
          <HomeSection delay={140} className="owner-food-overview rounded-3xl border border-emerald-200 bg-gradient-to-br from-emerald-50 to-white p-3 dark:border-emerald-900 dark:from-emerald-950/30 dark:to-[#111827] sm:p-4">
            <div className="owner-food-service-heading">
              <span className="owner-food-service-icon"><UtensilsCrossed size={23} /></span>
              <div className="owner-food-service-copy">
                <h2><HomeText>Food Service</HomeText></h2>
                <p>
                  {food.foodType ? titleCase(food.foodType) : 'Food type not configured'} · {food.preparationType ? titleCase(food.preparationType) : 'Preparation not configured'}
                </p>
                <small>{food.foodAvailable ? 'Food available' : 'Food unavailable'} ? Approval: <HomeText>{currentApprovalStatus}</HomeText></small>
              </div>
              <span className={`owner-food-status-pill ${food.foodAvailable ? 'is-configured' : 'is-unavailable'}`}>
                {food.foodAvailable ? 'Configured' : 'Food unavailable'}
              </span>
              <button type="button" onClick={() => setAction({ type: 'view', tab: 'settings' })} className="owner-food-view-link">View</button>
            </div>
            <div className="owner-food-overview-meals">
              {MEALS.map((meal) => <MealAvailabilityCard key={meal.type} property={property} meal={meal} />)}
            </div>
          </HomeSection>

          {revisionStatus?.pendingRevisionId && (
            <p role="status" className="rounded-2xl border border-amber-200 bg-amber-50 p-4 text-sm text-amber-900 dark:border-amber-900 dark:bg-amber-950/30 dark:text-amber-200">
              A property update is pending approval. This page shows the approved food settings; submitted changes are not shown as live.
            </p>
          )}
          {revisionStatus?.draftRevisionId && !revisionStatus.pendingRevisionId && (
            <p role="status" className="rounded-2xl border border-sky-200 bg-sky-50 p-4 text-sm text-sky-900 dark:border-sky-900 dark:bg-sky-950/30 dark:text-sky-200">
              Draft food changes are shown here and are not tenant-visible until submitted and approved.
            </p>
          )}
          {property.approvalStatus !== 'APPROVED' && (
            <p role="status" className="rounded-2xl border border-slate-200 bg-slate-50 p-4 text-sm text-slate-700 dark:border-slate-700 dark:bg-slate-900 dark:text-slate-300">
              Food module editing is available after property approval. Current status: {titleCase(property.approvalStatus)}.
            </p>
          )}

          <HomeSection delay={210} className="owner-food-management-actions grid min-w-0 gap-2">
            {([
              { tab: 'timings', title: 'Meal Timings', detail: 'Daily and custom schedules', icon: Clock3, tint: 'bg-amber-50 dark:bg-amber-950/30' },
              { tab: 'menu', title: 'Weekly Menu', detail: 'Manage day-wise meals', icon: CalendarDays, tint: 'bg-emerald-50 dark:bg-emerald-950/30' },
              { tab: 'settings', title: 'Food Settings', detail: 'Type, charges and serving', icon: Salad, tint: 'bg-sky-50 dark:bg-sky-950/30' },
              { tab: 'facilities', title: 'Food Facilities', detail: 'Packed meals, dietary options', icon: UtensilsCrossed, tint: 'bg-violet-50 dark:bg-violet-950/30' },
            ] as const).map(({ tab, title, detail, icon: Icon, tint }) => (
              <button
                key={tab}
                type="button"
                disabled={!canEdit}
                onClick={() => setAction({ type: 'editor', tab })}
                className={`owner-food-action-card owner-food-action-${tab} flex min-h-16 min-w-0 items-center gap-3 rounded-2xl border border-slate-200 bg-white p-3 text-left transition hover:border-emerald-400 hover:shadow-sm disabled:cursor-not-allowed disabled:opacity-50 dark:border-slate-700 dark:bg-[#111827] sm:p-3`}
              >
                <span className={`grid size-11 shrink-0 place-items-center rounded-2xl text-[#047857] dark:text-emerald-300 ${tint}`}><Icon size={21} /></span>
                <span className="min-w-0 flex-1"><span className="block text-sm font-semibold"><HomeText>{title}</HomeText></span><span className="mt-1 block text-xs leading-4 text-slate-500 dark:text-slate-400">{detail}</span></span>
                <ChevronRight size={18} className="shrink-0 text-slate-400" />
              </button>
            ))}
          </HomeSection>

          <HomeSection delay={280} className="owner-food-menu-preview rounded-3xl border border-slate-200 bg-white p-3 dark:border-slate-700 dark:bg-[#111827] sm:p-4">
            <div className="owner-food-preview-heading">
              <div className="min-w-0">
                <h2><CalendarDays size={18} aria-hidden="true" /><HomeText>Weekly Menu Preview</HomeText></h2>
              </div>
              <button type="button" onClick={() => setAction({ type: 'week', day: activeDay })}>View All</button>
            </div>
            <div className="owner-food-day-strip owner-food-day-strip-compact" role="tablist" aria-label="Preview menu day">
              {DAY_SHORT_NAMES.map((day, index) => (
                <button
                  key={day}
                  ref={activeDay === index + 1 ? selectedPreviewDayRef : undefined}
                  type="button"
                  role="tab"
                  aria-selected={activeDay === index + 1}
                  onClick={() => setActiveDay(index + 1)}
                >
                  <HomeText>{day}</HomeText>
                </button>
              ))}
            </div>
            {!food.foodAvailable ? (
              <div className="owner-food-empty-menu">Food service is explicitly unavailable for this property.</div>
            ) : !menuConfigured ? (
              <div className="owner-food-empty-menu">Not Configured</div>
            ) : (
              <div className="owner-food-weekly-rows">
                {MEALS.map((meal) => (
                  <WeeklyMenuRow
                    key={meal.type}
                    property={property}
                    meal={meal}
                    menu={menu}
                    day={activeDay}
                    canEdit={canEdit}
                    onEdit={() => setAction({ type: 'editor', tab: 'menu', menuDay: activeDay })}
                  />
                ))}
              </div>
            )}
          </HomeSection>
        </>
      )}

      {property && action?.type === 'editor' && canEdit && (
        <OwnerPropertyModulePage
          propertyId={property.id}
          section="food"
          initialFoodTab={action.tab}
          initialClearFood={action.clearFood}
          initialMenuDay={action.menuDay}
          onClose={closeEditor}
        />
      )}
      {property && action?.type === 'week' && (
        <WeeklyMenuPage property={property} initialDay={action.day} canEdit={Boolean(canEdit)} onClose={() => setAction(null)} onRefresh={refresh} />
      )}
      {property && action?.type === 'view' && (
        <ReadOnlyFoodPage
          property={property}
          tab={action.tab}
          pending={Boolean(revisionStatus?.pendingRevisionId)}
          draft={Boolean(revisionStatus?.draftRevisionId)}
          onClose={() => setAction(null)}
        />
      )}
    </div>
  );
}
