import { useMemo, useState } from 'react';
import type { CSSProperties, FC, FormEvent, ReactNode } from 'react';
import { Link, useNavigate } from 'react-router-dom';
import {
  BedDouble,
  Bell,
  Building2,
  ChevronRight,
  CreditCard,
  DoorOpen,
  Gift,
  Headphones,
  Languages,
  LockKeyhole,
  LogOut,
  Palette,
  Pencil,
  ShieldCheck,
  Star,
  UserRound,
  Users,
} from 'lucide-react';
import { useAuth } from '../../auth/AuthContext';
import { AnimatedCounter, Skeleton, SplitBlurText } from '../../components/ui/AnimationAndSkeleton';
import { ModalSheet, StatusText, ThemeSwitch } from '../../components/ui/Primitives';
import { usePGFinder } from '../../context/PGFinderContext';
import { LocationPrivacyControls } from '../../features/location/LocationPrivacyControls';
import { useOwnerProfileSummary } from './useOwnerProfileSummary';
import type { UserAccount, SupportTicket } from '../../types/pgfinder';
import { formatINR } from '../../utils/formatters';
import { HomeEntranceContext, HomeSection, HomeText } from '../tenant/tenantHomeMotion';
import '../tenant/tenantHome.css';
import './ownerProfile.css';
import { OwnerNotificationSettings } from './OwnerProfileSettings';

type ProfilePanel = 'personal' | 'subscription' | 'theme' | 'language' | 'notifications' | 'password' | 'privacy' | 'referrals' | 'support' | null;
type ProfileLanguage = NonNullable<UserAccount['languagePreference']>;

const LIVE_LANGUAGES: ProfileLanguage[] = ['English', 'Hindi', 'Telugu'];
const DEMO_LANGUAGES: ProfileLanguage[] = [...LIVE_LANGUAGES, 'Kannada', 'Tamil'];
const TICKET_CATEGORIES: SupportTicket['category'][] = [
  'Property Verification',
  'Location Verification',
  'Document Verification',
  'Subscription',
  'Payment',
  'Listing',
  'Featured PG',
  'Technical Issue',
  'Other',
];

const errorMessage = (error: unknown, fallback: string) =>
  error instanceof Error ? error.message : fallback;

export const OwnerProfilePage: FC = () => {
  const auth = useAuth();
  const {
    currentUser,
    supportTickets,
    ownerSubscriptions,
    createSupportTicket,
    updateCurrentUserProfile,
    logout,
  } = usePGFinder();
  const navigate = useNavigate();
  const isAuthenticated = Boolean(auth.user);
  const summary = useOwnerProfileSummary(auth.user?.id);
  const [entranceStarted] = useState(() => performance.now());

  const [panel, setPanel] = useState<ProfilePanel>(null);
  const [banner, setBanner] = useState('');
  const [panelError, setPanelError] = useState('');
  const [busy, setBusy] = useState(false);
  const [name, setName] = useState('');
  const [email, setEmail] = useState('');
  const [mobile, setMobile] = useState('');
  const [alternateMobile, setAlternateMobile] = useState('');
  const [city, setCity] = useState('');
  const [businessName, setBusinessName] = useState('');
  const [businessAddress, setBusinessAddress] = useState('');
  const [languageBusy, setLanguageBusy] = useState(false);
  const [newPassword, setNewPassword] = useState('');
  const [confirmPassword, setConfirmPassword] = useState('');
  const [ticketCategory, setTicketCategory] = useState<SupportTicket['category']>('Property Verification');
  const [ticketSubject, setTicketSubject] = useState('');
  const [ticketDescription, setTicketDescription] = useState('');
  const [failedAvatar, setFailedAvatar] = useState('');
  const [loadedAvatar, setLoadedAvatar] = useState('');

  const ownerName = isAuthenticated
    ? auth.profile?.full_name?.trim() || ''
    : currentUser?.name?.trim() || '';
  const ownerEmail = isAuthenticated ? auth.user?.email || '' : currentUser?.email || '';
  const avatarUrl = isAuthenticated ? auth.profile?.avatar_url || '' : '';
  const initials = ownerName
    .split(/\s+/)
    .filter(Boolean)
    .slice(0, 2)
    .map((part) => part[0])
    .join('')
    .toUpperCase();
  const ownerTickets = useMemo(
    () => (isAuthenticated || !currentUser ? [] : supportTickets.filter((ticket) => ticket.userId === currentUser.id)),
    [currentUser, isAuthenticated, supportTickets],
  );
  const ownerSubscription = useMemo(
    () => (isAuthenticated || !currentUser
      ? undefined
      : ownerSubscriptions
        .filter((subscription) => subscription.ownerId === currentUser.id)
        .sort((a, b) => b.endDate.localeCompare(a.endDate))[0]),
    [currentUser, isAuthenticated, ownerSubscriptions],
  );
  const profileLoading = auth.loading || auth.profileLoading;

  const openPanel = (nextPanel: ProfilePanel) => {
    setPanelError('');
    setBanner('');
    setPanel(nextPanel);
  };

  const openProfileEditor = () => {
    setName(ownerName);
    setEmail(ownerEmail);
    setMobile(auth.profile?.mobile_number || (!isAuthenticated ? currentUser?.mobile : '') || '');
    setAlternateMobile(!isAuthenticated ? currentUser?.alternateMobile || '' : '');
    setCity(auth.profile?.city || (!isAuthenticated ? currentUser?.city : '') || '');
    setBusinessName(!isAuthenticated ? currentUser?.businessName || '' : '');
    setBusinessAddress(!isAuthenticated ? currentUser?.businessAddress || '' : '');
    openPanel('personal');
  };

  const saveProfile = async (event: FormEvent<HTMLFormElement>) => {
    event.preventDefault();
    setPanelError('');
    const mobileDigits = mobile.replace(/\D/g, '');
    const alternateDigits = alternateMobile.replace(/\D/g, '');
    if (mobileDigits && !/^[6-9]\d{9}$/.test(mobileDigits)) {
      setPanelError('Enter a valid Indian mobile number starting with 6, 7, 8 or 9.');
      return;
    }
    if (!isAuthenticated && alternateDigits && !/^[6-9]\d{9}$/.test(alternateDigits)) {
      setPanelError('Enter a valid Indian alternate mobile number.');
      return;
    }

    setBusy(true);
    try {
      const patch: Partial<UserAccount> = {
        name: name.trim(),
        mobile: mobile.trim() || auth.profile?.mobile_number || (!isAuthenticated ? currentUser?.mobile : '') || '',
        city: city.trim(),
      };
      if (!isAuthenticated) {
        patch.email = email.trim();
        patch.alternateMobile = alternateMobile.trim();
        patch.businessName = businessName.trim();
        patch.businessAddress = businessAddress.trim();
      }
      await updateCurrentUserProfile(patch);
      if (isAuthenticated && email.trim().toLowerCase() !== ownerEmail.trim().toLowerCase()) {
        const result = await auth.updateEmail(email.trim());
        if (result.message) {
          setPanelError(`Profile details were saved, but the email change failed: ${result.message}`);
          return;
        }
        setBanner('Profile saved. Confirm the email change using the verification message.');
      } else {
        setBanner(isAuthenticated
          ? 'Profile details updated.'
          : 'Local demo profile updated; changes are not synced to an account.');
      }
      setPanel(null);
    } catch (error) {
      setPanelError(errorMessage(error, 'Profile details could not be saved.'));
    } finally {
      setBusy(false);
    }
  };

  const saveLanguage = async (language: ProfileLanguage) => {
    setPanelError('');
    setLanguageBusy(true);
    try {
      await updateCurrentUserProfile({ languagePreference: language });
      setBanner(isAuthenticated
        ? `Language preference updated to ${language}.`
        : `Local demo language preference updated to ${language}.`);
    } catch (error) {
      setPanelError(errorMessage(error, 'Language preference could not be saved.'));
    } finally {
      setLanguageBusy(false);
    }
  };

  const updatePassword = async (event: FormEvent<HTMLFormElement>) => {
    event.preventDefault();
    setPanelError('');
    if (newPassword.length < 12) {
      setPanelError('Use at least 12 characters for your new password.');
      return;
    }
    if (newPassword !== confirmPassword) {
      setPanelError('The new password and confirmation do not match.');
      return;
    }
    setBusy(true);
    try {
      const result = await auth.updatePassword(newPassword);
      if (result.message) {
        setPanelError(result.message);
        return;
      }
      setNewPassword('');
      setConfirmPassword('');
      setBanner('Your password was updated.');
      setPanel(null);
    } catch (error) {
      setPanelError(errorMessage(error, 'Password could not be updated.'));
    } finally {
      setBusy(false);
    }
  };

  const submitDemoTicket = (event: FormEvent<HTMLFormElement>) => {
    event.preventDefault();
    setPanelError('');
    if (!currentUser) {
      setPanelError('A local demo owner account is not available.');
      return;
    }
    try {
      createSupportTicket({
        userId: currentUser.id,
        userName: currentUser.name,
        userRole: 'PG_OWNER',
        userMobile: currentUser.mobile,
        userEmail: currentUser.email,
        category: ticketCategory,
        subject: ticketSubject.trim(),
        description: ticketDescription.trim() || undefined,
        priority: 'Medium',
      });
      setTicketSubject('');
      setTicketDescription('');
      setBanner('Demo support ticket added locally; it was not sent to a support service.');
    } catch (error) {
      setPanelError(errorMessage(error, 'Support ticket could not be created.'));
    }
  };

  const handleLogout = async () => {
    setBanner('');
    try {
      await logout();
      navigate('/auth');
    } catch (error) {
      setBanner(errorMessage(error, 'Could not sign out. Please try again.'));
    }
  };

  const panelTitle: Record<Exclude<ProfilePanel, null>, string> = {
    personal: 'Personal & Business Information',
    subscription: 'Subscription Plan',
    theme: 'Theme Appearance',
    language: 'App Language Preference',
    notifications: 'Notification Preferences',
    password: 'Change Account Password',
    privacy: 'Privacy & Location',
    referrals: 'Refer & Earn',
    support: 'Help & Support',
  };

  const stats: {
    key: 'properties' | 'rooms' | 'beds' | 'activeStays';
    label: string;
    errorCopy: string;
    value: number | null;
    icon: ReactNode;
    to: string;
  }[] = [
    { key: 'properties', label: 'Properties', errorCopy: 'Unable to load property count.', value: summary.totals.properties, icon: <Building2 aria-hidden="true" />, to: '/owner/properties' },
    { key: 'rooms', label: 'Rooms', errorCopy: 'Unable to load room count.', value: summary.totals.rooms, icon: <DoorOpen aria-hidden="true" />, to: '/owner/floors-beds' },
    { key: 'beds', label: 'Beds', errorCopy: 'Unable to load bed count.', value: summary.totals.beds, icon: <BedDouble aria-hidden="true" />, to: '/owner/floors-beds' },
    { key: 'activeStays', label: 'Active Stays', errorCopy: 'Unable to load active stay count.', value: summary.totals.activeStays, icon: <Users aria-hidden="true" />, to: '/owner/tenants' },
  ];

  const settingCards: { title: string; subtitle: string; panel: Exclude<ProfilePanel, null>; icon: ReactNode; tone: string }[] = [
    { title: 'Personal Info', subtitle: 'Name and contact details', panel: 'personal', icon: <UserRound />, tone: 'green' },
    { title: 'Subscription', subtitle: 'Plan and billing', panel: 'subscription', icon: <CreditCard />, tone: 'violet' },
    { title: 'Theme', subtitle: 'Light or dark mode', panel: 'theme', icon: <Palette />, tone: 'amber' },
    { title: 'Language', subtitle: 'App display language', panel: 'language', icon: <Languages />, tone: 'blue' },
    { title: 'Notifications', subtitle: 'Saved alert preferences', panel: 'notifications', icon: <Bell />, tone: 'rose' },
    { title: 'Security', subtitle: 'Account password', panel: 'password', icon: <LockKeyhole />, tone: 'slate' },
  ];

  return (
    <HomeEntranceContext.Provider value={entranceStarted}>
      <div className="owner-profile-page">
        {banner && (
          <div className="op-banner" role="status">
            <span>{banner}</span>
            <button type="button" onClick={() => setBanner('')} aria-label="Dismiss message">×</button>
          </div>
        )}

        <HomeSection className="op-identity-section" delay={60}>
          <div className="op-identity-card">
            <div className="op-avatar" role="img" aria-label={ownerName ? `${ownerName} profile photo` : 'Owner profile'}>
              {profileLoading ? (
                <Skeleton className="op-avatar-skeleton" />
              ) : avatarUrl && failedAvatar !== avatarUrl ? (
                <>
                  {loadedAvatar !== avatarUrl && <Skeleton className="op-avatar-skeleton" />}
                  <img
                    className={loadedAvatar === avatarUrl ? 'is-loaded' : ''}
                    src={avatarUrl}
                    alt=""
                    onLoad={() => setLoadedAvatar(avatarUrl)}
                    onError={() => setFailedAvatar(avatarUrl)}
                  />
                </>
              ) : (
                <span>{initials || 'PG'}</span>
              )}
            </div>
            <div className="op-identity-copy">
              {profileLoading ? (
                <>
                  <Skeleton className="h-5 w-32 max-w-full" />
                  <Skeleton className="mt-2 h-3 w-24 max-w-full" />
                </>
              ) : (
                <>
                  <SplitBlurText as="h2" text={ownerName || 'PG Owner'} className="op-owner-name" />
                  <p className="op-owner-business">
                    {isAuthenticated
                      ? 'PG Owner · Business details unavailable'
                      : `${currentUser?.businessName || 'Local demo account'} · PG Owner (demo)`}
                  </p>
                  <span className="op-verification-unavailable">Verification status unavailable</span>
                </>
              )}
              <Link to="/owner/reviews" className="op-rating-link" aria-label="View owner reviews">
                {summary.loading || auth.loading ? (
                  <Skeleton className="h-3 w-28" />
                ) : summary.totals.reviews === null ? (
                  <span className="op-rating-unavailable">Rating and review count unavailable</span>
                ) : summary.totals.reviews === 0 ? (
                  <span className="op-rating-unavailable">Not rated yet · 0 reviews</span>
                ) : summary.totals.errors.rating ? (
                  <>
                    <span className="op-rating-unavailable">Rating unavailable</span>
                    <span>({summary.totals.reviews} reviews)</span>
                  </>
                ) : (
                  <>
                    <span className="op-rating-stars" aria-hidden="true"><Star fill="currentColor" /></span>
                    <strong>{summary.totals.rating?.toFixed(1) ?? '—'}</strong>
                    <span>({summary.totals.reviews} reviews)</span>
                  </>
                )}
              </Link>
              {!summary.loading && !auth.loading && (summary.totals.errors.rating || summary.totals.errors.reviews) && (
                <button
                  type="button"
                  className="op-rating-retry"
                  onClick={summary.refresh}
                  aria-label="Unable to load overall PG rating or review count. Retry."
                >
                  Retry
                </button>
              )}
            </div>
            <button type="button" className="op-edit-button" onClick={openProfileEditor}>
              <Pencil aria-hidden="true" />
              <span>Edit</span>
            </button>
          </div>
          {auth.profileLoadError && (
            <div className="op-inline-error" role="alert">
              {auth.profileLoadError}
              <button type="button" onClick={() => void auth.refreshProfile()}>Retry</button>
            </div>
          )}
        </HomeSection>

        <HomeSection className="op-stats-section" delay={130}>
          <div className="op-stats-card" aria-label="Account-wide owner statistics">
            {stats.map((stat, index) => {
              const loading = summary.loading || auth.loading;
              const failed = !loading && Boolean(summary.totals.errors[stat.key]);
              const statValue = loading
                ? <Skeleton className="h-5 w-9" />
                : stat.value === null ? '—' : <AnimatedCounter value={stat.value} />;
              const statContent = (
                <>
                  <span className="op-stat-icon">{stat.icon}</span>
                  <span className="op-stat-value">{statValue}</span>
                </>
              );
              const statStatus = failed ? (
                <span className="op-stat-failure" role="status">
                  <span>{stat.errorCopy}</span>
                  <button type="button" onClick={summary.refresh} aria-label={`${stat.errorCopy} Retry`}>Retry</button>
                </span>
              ) : (
                <span className="op-stat-label"><HomeText>{stat.label}</HomeText></span>
              );
              return failed ? (
                <div key={stat.key} className="op-stat" role="group" aria-label={`${stat.label} unavailable`}>
                  {statContent}
                  {statStatus}
                </div>
              ) : (
                <Link key={stat.key} to={stat.to} className="op-stat" style={{ '--stat-index': index } as CSSProperties}>
                  {statContent}
                  {statStatus}
                </Link>
              );
            })}
          </div>
        </HomeSection>

        <HomeSection className="op-referral-section" delay={190}>
          <button type="button" className="op-referral-card" onClick={() => openPanel('referrals')}>
            <span className="op-referral-icon"><Gift aria-hidden="true" /></span>
            <span className="op-referral-copy">
              <strong><HomeText>Refer &amp; Earn</HomeText></strong>
              <span><HomeText>Invite PG owners and explore referral rewards</HomeText></span>
            </span>
            <span className="op-referral-action">Refer Now <ChevronRight aria-hidden="true" /></span>
          </button>
        </HomeSection>

        <HomeSection className="op-settings-section" delay={250}>
          <div className="op-section-heading"><HomeText>Account Settings</HomeText></div>
          <div className="op-settings-grid">
            {settingCards.map((card, index) => (
              <button
                type="button"
                key={card.panel}
                className={`op-setting-card op-tone-${card.tone}`}
                style={{ '--card-index': index, '--slide-x': index % 2 === 0 ? '-10px' : '10px' } as CSSProperties}
                onClick={() => card.panel === 'personal' ? openProfileEditor() : openPanel(card.panel)}
              >
                <span className="op-setting-icon">{card.icon}</span>
                <span className="op-setting-copy">
                  <strong><HomeText>{card.title}</HomeText></strong>
                  <span><HomeText>{card.subtitle}</HomeText></span>
                </span>
                <ChevronRight className="op-setting-chevron" aria-hidden="true" />
              </button>
            ))}
          </div>
        </HomeSection>

        <HomeSection className="op-secondary-section op-privacy-section" delay={330}>
          <button type="button" className="op-secondary-card" onClick={() => openPanel('privacy')}>
            <span className="op-secondary-icon"><ShieldCheck aria-hidden="true" /></span>
            <span className="op-secondary-copy">
              <strong><HomeText>Privacy &amp; Location</HomeText></strong>
              <span><HomeText>Manage consent and stored check-ins</HomeText></span>
            </span>
            <ChevronRight aria-hidden="true" />
          </button>
        </HomeSection>

        <HomeSection className="op-secondary-section op-support-section" delay={390}>
          <button type="button" className="op-secondary-card" onClick={() => openPanel('support')}>
            <span className="op-secondary-icon op-support-icon"><Headphones aria-hidden="true" /></span>
            <span className="op-secondary-copy">
              <strong><HomeText>My Support Tickets</HomeText></strong>
              <span>
                <HomeText>{isAuthenticated ? 'Ticket history unavailable' : `${ownerTickets.length} local demo tickets`}</HomeText>
              </span>
            </span>
            <ChevronRight aria-hidden="true" />
          </button>
        </HomeSection>

        <HomeSection className="op-logout-section" delay={450}>
          <button type="button" className="op-logout-button" onClick={() => void handleLogout()}>
            <LogOut aria-hidden="true" />
            <HomeText>Log Out</HomeText>
          </button>
        </HomeSection>

        <ModalSheet
          open={panel !== null}
          onClose={() => setPanel(null)}
          title={panel ? panelTitle[panel] : ''}
          subtitle={panel === 'personal' && isAuthenticated ? 'Only fields available in your authenticated profile can be changed.' : undefined}
          maxWidth="max-w-xl"
        >
          {panel === 'personal' && (
            <form className="op-form" onSubmit={(event) => void saveProfile(event)}>
              <div className="op-profile-fields">
                <label>
                  <span>Full Name</span>
                  <input required value={name} onChange={(event) => setName(event.target.value)} autoComplete="name" />
                </label>
                <label>
                  <span>Email</span>
                  <input required type="email" value={email} onChange={(event) => setEmail(event.target.value)} autoComplete="email" />
                </label>
                <label>
                  <span>Primary Mobile</span>
                  <input type="tel" value={mobile} onChange={(event) => setMobile(event.target.value)} autoComplete="tel" />
                </label>
                <label>
                  <span>City</span>
                  <input value={city} onChange={(event) => setCity(event.target.value)} autoComplete="address-level2" />
                </label>
                {!isAuthenticated && (
                  <>
                    <label>
                      <span>Alternate Mobile</span>
                      <input type="tel" value={alternateMobile} onChange={(event) => setAlternateMobile(event.target.value)} />
                    </label>
                    <label>
                      <span>Business Name</span>
                      <input value={businessName} onChange={(event) => setBusinessName(event.target.value)} />
                    </label>
                    <label className="op-field-full">
                      <span>Business Address</span>
                      <input value={businessAddress} onChange={(event) => setBusinessAddress(event.target.value)} />
                    </label>
                  </>
                )}
              </div>
              {isAuthenticated ? (
                <p className="op-muted">
                  Alternate mobile, business name, business address and owner verification are not available in the current authenticated profile contract.
                </p>
              ) : (
                <p className="op-muted">This is local demo profile data and will not sync to an account.</p>
              )}
              {panelError && <p className="op-error" role="alert">{panelError}</p>}
              <button type="submit" className="op-primary-button" disabled={busy}>
                {busy ? 'Saving…' : 'Save Profile'}
              </button>
            </form>
          )}

          {panel === 'subscription' && (
            <div className="op-panel-copy">
              {isAuthenticated ? (
                <p className="op-muted" role="status">
                  Subscription status and billing are unavailable here: the current app integration has no authenticated owner-subscription data source.
                </p>
              ) : ownerSubscription ? (
                <div className="op-demo-record">
                  <strong>{ownerSubscription.planName} <span>(local demo data)</span></strong>
                  <p>{ownerSubscription.status} · {ownerSubscription.paymentStatus}</p>
                  <p>{formatINR(ownerSubscription.amountInr)} · Ends {ownerSubscription.endDate}</p>
                </div>
              ) : (
                <p className="op-muted">No local demo subscription record is available.</p>
              )}
              <Link to="/owner/more?section=subscription" className="op-primary-button" onClick={() => setPanel(null)}>
                Manage Plan
              </Link>
            </div>
          )}

          {panel === 'theme' && (
            <div className="op-panel-row">
              <div><strong>Theme Appearance</strong><p className="op-muted">Your theme preference is saved by the existing app theme provider.</p></div>
              <ThemeSwitch />
            </div>
          )}

          {panel === 'language' && (
            <div className="op-panel-copy">
              <label className="op-language-select">
                <span>Language</span>
                <select
                  value={currentUser?.languagePreference || 'English'}
                  disabled={languageBusy}
                  onChange={(event) => void saveLanguage(event.target.value as ProfileLanguage)}
                >
                  {(isAuthenticated ? LIVE_LANGUAGES : DEMO_LANGUAGES).map((language) => <option key={language} value={language}>{language}</option>)}
                </select>
              </label>
              {isAuthenticated && <p className="op-muted">The authenticated profile currently supports English, Hindi and Telugu.</p>}
              {panelError && <p className="op-error" role="alert">{panelError}</p>}
            </div>
          )}

          {panel === 'notifications' && (
            isAuthenticated
              ? <OwnerNotificationSettings ownerId={auth.user?.id} />
              : <p className="op-muted">Saved notification preferences are available only for an authenticated account.</p>
          )}

          {panel === 'password' && (
            isAuthenticated ? (
              <form className="op-form" onSubmit={(event) => void updatePassword(event)}>
                <label>
                  <span>New Password</span>
                  <input
                    type="password"
                    required
                    minLength={12}
                    autoComplete="new-password"
                    value={newPassword}
                    onChange={(event) => setNewPassword(event.target.value)}
                  />
                </label>
                <label>
                  <span>Confirm New Password</span>
                  <input
                    type="password"
                    required
                    minLength={12}
                    autoComplete="new-password"
                    value={confirmPassword}
                    onChange={(event) => setConfirmPassword(event.target.value)}
                  />
                </label>
                <p className="op-muted">Use at least 12 characters.</p>
                {panelError && <p className="op-error" role="alert">{panelError}</p>}
                <button type="submit" className="op-primary-button" disabled={busy}>
                  {busy ? 'Updating…' : 'Update Password'}
                </button>
              </form>
            ) : (
              <p className="op-muted">Password changes require an authenticated account.</p>
            )
          )}

          {panel === 'privacy' && (
            <div className="op-privacy-content">
              <LocationPrivacyControls />
              <div className="op-terms-copy">
                <strong>PG Finder Owner Privacy &amp; Terms</strong>
                <p>Owner business accounts isolate property financials, invoices and operating expenses from tenant personal expense trackers.</p>
                <p>Location sharing requests remain voluntary, are reviewed by Super Admin and expire after the tenant-approved duration.</p>
                <p>Confirmed rent payments and business expenses are protected against silent deletion; corrections use audit-logged reversals.</p>
              </div>
            </div>
          )}

          {panel === 'referrals' && (
            <div className="op-panel-copy">
              <p className="op-muted">
                Referral rewards and history are not backed by an authenticated owner data source yet. The referrals route currently uses demo data.
              </p>
              <Link to="/owner/referrals" className="op-primary-button" onClick={() => setPanel(null)}>Open Referrals</Link>
            </div>
          )}

          {panel === 'support' && (
            <div className="op-support-panel">
              {isAuthenticated ? (
                <p className="op-muted" role="status">
                  Support ticket history and submission are not connected to an authenticated support service. No ticket has been submitted.
                </p>
              ) : (
                <>
                  <p className="op-muted">Local demo tickets only; submissions are not sent to support.</p>
                  <form className="op-form" onSubmit={submitDemoTicket}>
                    <label>
                      <span>Category</span>
                      <select value={ticketCategory} onChange={(event) => setTicketCategory(event.target.value as SupportTicket['category'])}>
                        {TICKET_CATEGORIES.map((category) => <option key={category} value={category}>{category}</option>)}
                      </select>
                    </label>
                    <label>
                      <span>Subject</span>
                      <input required value={ticketSubject} onChange={(event) => setTicketSubject(event.target.value)} />
                    </label>
                    <label>
                      <span>Description</span>
                      <textarea rows={3} value={ticketDescription} onChange={(event) => setTicketDescription(event.target.value)} />
                    </label>
                    {panelError && <p className="op-error" role="alert">{panelError}</p>}
                    <button type="submit" className="op-primary-button">Add Demo Ticket</button>
                  </form>
                  <div className="op-ticket-list">
                    <h3>My Support Tickets ({ownerTickets.length})</h3>
                    {ownerTickets.length === 0 ? (
                      <p className="op-muted">No local demo tickets have been created.</p>
                    ) : ownerTickets.map((ticket) => (
                      <article key={ticket.id} className="op-ticket">
                        <div className="op-ticket-heading"><strong>{ticket.subject}</strong><StatusText status={ticket.status} /></div>
                        <p>{ticket.category} · {ticket.createdAt}</p>
                        <p>{ticket.lastReply || 'No public reply yet.'}</p>
                      </article>
                    ))}
                  </div>
                </>
              )}
            </div>
          )}
        </ModalSheet>
      </div>
    </HomeEntranceContext.Provider>
  );
};
