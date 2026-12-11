import React, { useMemo, useState } from 'react';
import { useNavigate } from 'react-router-dom';
import {
  ArrowLeft,
  ChevronDown,
  Copy,
  Gift,
  HelpCircle,
  Search,
  Share2,
  Sparkles,
  Users,
} from 'lucide-react';
import { usePGFinder } from '../../context/PGFinderContext';
import { ModalSheet } from '../../components/ui/Primitives';
import {
  HorizontalReferralMilestoneJourney,
  ReferralMilestone,
} from '../../components/ui/HorizontalReferralMilestoneJourney';
import {
  AnimatedCounter,
  AnimatedProgressBar,
  AnimatedSection,
  SplitBlurText,
  SkeletonReferralPage,
} from '../../components/ui/AnimationAndSkeleton';
import {
  DEMO_OWNER_REFERRALS,
  DEMO_OWNER_REWARDS,
  DEMO_TENANT_REFERRALS,
  ReferralRecord,
  ReferralReward,
} from '../../data/referralData';

export type ReferralRole = 'TENANT' | 'PG_OWNER';

const ownerMilestones: ReferralMilestone[] = [
  { count: 3, reward: '1 day featured listing' },
  { count: 5, reward: '3 days featured listing', proposed: true },
  { count: 10, reward: '7 days featured listing', proposed: true },
  { count: 25, reward: '15 days featured listing', proposed: true },
  { count: 50, reward: '30 days featured listing', proposed: true },
  { count: 100, reward: '60 days featured listing', proposed: true },
];

const phaseOneSteps = [
  'Referred owner registers using the referral code',
  'Owner completes the ₹199 one-time registration payment',
  'Owner submits genuine property photographs and documents',
  'Property and location are verified by Super Admin',
  'Owner receives two months of introductory full-feature access',
];

const phaseTwoSteps = [
  'Owner configures floors, rooms and beds',
  'Minimum genuine tenants join the PG',
  'Tenants independently confirm their stay',
  'Owner assigns rooms and beds',
  'The PG completes at least one month of operations',
  'Tenants pay rent and evidence is independently confirmed',
  'Super Admin completes fraud checks and qualification approval',
];

const faqs = [
  ['How do I refer a PG?', 'Share your role-specific referral link or code with a genuine new PG owner or tenant, as applicable.'],
  ['When does my referral count?', 'Only after the relevant property completes both registration verification and genuine operational verification.'],
  ['Why is my referral still pending?', 'The PG is either completing property verification or demonstrating genuine operational and rent activity.'],
  ['Does the owner need to pay ₹199?', 'Yes. The verified one-time registration payment is part of Phase 1 and does not by itself release a reward.'],
  ['Does the owner need genuine tenants?', 'Yes. Independently verified genuine tenants and qualifying rent activity are required in Phase 2.'],
  ['Does the owner need a paid subscription?', 'No. Referral qualification does not require a paid subscription; subscription selection is separate after introductory access.'],
  ['Can rent credits be withdrawn?', 'No. Tenant rent credits are usable only for eligible PG rent deductions and cannot be transferred or withdrawn.'],
  ['How do featured listing rewards work?', 'Eligible owner rewards can only activate an approved, published property through an authorized reward flow.'],
];

const Accordion: React.FC<{ title: string; children: React.ReactNode }> = ({ title, children }) => {
  const [open, setOpen] = useState(false);
  return (
    <div className="border-b border-[#E2E8F0] last:border-0 dark:border-[#374151]">
      <button
        type="button"
        onClick={() => setOpen((value) => !value)}
        aria-expanded={open}
        className="flex min-h-12 w-full items-center justify-between gap-3 py-3 text-left"
      >
        <span className="text-sm font-semibold">{title}</span>
        <ChevronDown className={`h-4 w-4 shrink-0 transition-transform ${open ? 'rotate-180' : ''}`} />
      </button>
      {open && <div className="pb-4 text-xs leading-relaxed text-[#64748B] dark:text-[#9CA3AF]">{children}</div>}
    </div>
  );
};

export const ReferralPage: React.FC<{ role: ReferralRole }> = ({ role }) => {
  const navigate = useNavigate();
  const { currentUser, properties } = usePGFinder();
  const [loading] = useState(false);
  const [filter, setFilter] = useState<'All' | ReferralRecord['status']>('All');
  const [search, setSearch] = useState('');
  const [selectedReferral, setSelectedReferral] = useState<ReferralRecord | null>(null);
  const [copied, setCopied] = useState('');

  const tenant = role === 'TENANT';
  const demoCode = tenant
    ? `TEN-${(currentUser?.id || 'tenant').slice(-5).toUpperCase()}`
    : `OWN-${(currentUser?.id || 'owner').slice(-5).toUpperCase()}`;
  const referralUrl = `${window.location.origin}${window.location.pathname}#/auth?mode=register&role=${tenant ? 'tenant' : 'owner'}&ref=${demoCode}`;

  const referrals = tenant ? DEMO_TENANT_REFERRALS : DEMO_OWNER_REFERRALS;
  const qualified = referrals.filter((item) => item.status === 'Qualified').length;
  const pending = referrals.filter((item) => item.status !== 'Qualified' && item.status !== 'Rejected').length;
  const rejected = referrals.filter((item) => item.status === 'Rejected').length;

  const tenantRewardGroups = Math.floor(qualified / 3);
  const tenantAvailableCredits = tenantRewardGroups * 500;
  const tenantMilestones = useMemo(() => {
    const lastTarget = Math.max(30, Math.floor(qualified / 3) * 3 + 15);
    return Array.from({ length: lastTarget / 3 }, (_, index) => {
      const count = (index + 1) * 3;
      return {
        count,
        reward: `₹${(count / 3) * 500} cumulative eligible rent credits`,
      };
    });
  }, [qualified]);

  const filteredReferrals = useMemo(
    () => referrals.filter((item) => {
      const matchesFilter = filter === 'All' || item.status === filter;
      const matchesSearch =
        item.pgName.toLowerCase().includes(search.toLowerCase()) ||
        item.id.toLowerCase().includes(search.toLowerCase());
      return matchesFilter && matchesSearch;
    }),
    [filter, referrals, search]
  );

  const copyText = async (text: string, label: string) => {
    try {
      await navigator.clipboard.writeText(text);
    } catch {
      const textarea = document.createElement('textarea');
      textarea.value = text;
      document.body.appendChild(textarea);
      textarea.select();
      document.execCommand('copy');
      textarea.remove();
    }
    setCopied(label);
    window.setTimeout(() => setCopied(''), 1600);
  };

  const share = async () => {
    const data = { title: 'PG Finder Referral', text: `Join PG Finder using my referral code ${demoCode}`, url: referralUrl };
    if (navigator.share) {
      await navigator.share(data).catch(() => undefined);
    } else {
      await copyText(referralUrl, 'Link');
    }
  };

  if (loading) return <SkeletonReferralPage />;

  const content = (
    <AnimatedSection className="space-y-5">
      <div className="flex items-center gap-3">
        <button
          type="button"
          onClick={() => navigate(tenant ? '/tenant/profile' : '/owner/profile')}
          className="flex h-10 w-10 shrink-0 items-center justify-center rounded-xl border border-[#E2E8F0] bg-white dark:border-[#374151] dark:bg-[#111827]"
          aria-label="Back to profile"
        >
          <ArrowLeft className="h-4 w-4" />
        </button>
        <div>
          <SplitBlurText
            as="h1"
            text={tenant ? 'Refer & Earn' : 'Refer & Grow'}
            className="text-xl font-bold font-display"
          />
          <p className="text-xs text-[#64748B] dark:text-[#9CA3AF]">
            {tenant ? 'Earn rent credits through genuine PG referrals.' : 'Unlock free featured listing rewards.'}
          </p>
        </div>
      </div>

      <section className={tenant ? "tenant-panel tenant-referral" : "relative overflow-hidden rounded-3xl bg-gradient-to-br from-[#047857] via-[#065F46] to-[#064E3B] p-5 text-white shadow-sm"}>
        <div className="absolute right-[-35px] top-[-35px] h-32 w-32 rounded-full border border-white/10" />
        <div className="relative flex items-start justify-between gap-4">
          <div>
            <div className="text-xs font-bold tracking-[0.18em] text-emerald-100">
              {tenant ? 'REFER & SAVE' : 'REFER & GROW'}
            </div>
            <h2 className="mt-2 max-w-md text-xl font-bold sm:text-2xl">
              {tenant ? 'Earn ₹500 in rent credits' : 'Unlock free featured listings'}
            </h2>
            <p className="mt-2 max-w-xl text-xs leading-relaxed text-emerald-50/90">
              {tenant
                ? 'Every 3 genuinely qualified PG referrals unlock ₹500 towards eligible PG rent.'
                : 'Refer genuine PG owners and earn configurable featured listing rewards for approved properties.'}
            </p>
          </div>
          <div className="flex h-12 w-12 shrink-0 items-center justify-center rounded-2xl bg-white/12">
            {tenant ? <Gift className="h-6 w-6" /> : <Sparkles className="h-6 w-6" />}
          </div>
        </div>
      </section>

      {tenant ? (
        <div className="grid grid-cols-2 gap-3 sm:grid-cols-4">
          {[
            ['Available rent credits', tenantAvailableCredits, '₹'],
            ['Total earned credits', tenantRewardGroups * 500, '₹'],
            ['Redeemed credits', 0, '₹'],
            ['Pending referrals', pending, ''],
          ].map(([label, value, prefix], index) => (
            <AnimatedSection
              delay={index * 55}
              key={String(label)}
              className="rounded-2xl border border-[#E2E8F0] bg-white p-4 dark:border-[#374151] dark:bg-[#111827]"
            >
              <div className="text-[11px] text-[#64748B] dark:text-[#9CA3AF]">{label}</div>
              <div className="mt-1 text-xl font-bold text-[#047857] dark:text-[#34D399]">
                <AnimatedCounter
                  value={Number(value)}
                  format={(item) => `${prefix}${item.toLocaleString('en-IN')}`}
                />
              </div>
            </AnimatedSection>
          ))}
        </div>
      ) : (
        <div className="grid grid-cols-2 gap-3 sm:grid-cols-3 lg:grid-cols-6">
          {[
            ['Available listing days', 1, ''],
            ['Rewards earned', qualified >= 3 ? 1 : 0, ''],
            ['Active promotions', 0, ''],
            ['Redeemed rewards', 1, ''],
            ['Qualified referrals', qualified, ''],
            ['Pending referrals', pending, ''],
          ].map(([label, value], index) => (
            <AnimatedSection
              delay={index * 55}
              key={String(label)}
              className="rounded-2xl border border-[#E2E8F0] bg-white p-3 dark:border-[#374151] dark:bg-[#111827]"
            >
              <div className="text-[10px] leading-snug text-[#64748B] dark:text-[#9CA3AF]">{label}</div>
              <div className="mt-1 text-lg font-bold text-[#047857] dark:text-[#34D399]">
                <AnimatedCounter value={Number(value)} />
              </div>
            </AnimatedSection>
          ))}
        </div>
      )}

      <div className="grid grid-cols-2 gap-3 sm:grid-cols-3 lg:grid-cols-6">
        {[
          ['Total referrals', referrals.length],
          ['Registered PGs', referrals.length - pending - qualified - rejected],
          ['Under verification', referrals.filter((item) => item.status === 'Under Verification').length],
          ['Operational', referrals.filter((item) => item.status === 'Operational Verification').length],
          ['Qualified', qualified],
          ['Rejected', rejected],
        ].map(([label, value], index) => (
          <AnimatedSection
            delay={index * 45}
            key={String(label)}
            className="rounded-xl border border-[#E2E8F0] bg-white p-3 text-center dark:border-[#374151] dark:bg-[#111827]"
          >
            <AnimatedCounter value={Number(value)} className="block text-lg font-bold" />
            <span className="mt-1 block text-[10px] text-[#64748B] dark:text-[#9CA3AF]">{label}</span>
          </AnimatedSection>
        ))}
      </div>

      <AnimatedSection delay={80}>
        <HorizontalReferralMilestoneJourney
          title={tenant ? 'Rent credit milestone journey' : 'Featured listing milestone journey'}
          description={tenant
            ? 'Every 3 qualified PG referrals unlock an additional ₹500 in eligible rent credits.'
            : 'Proposed higher milestones are configurable and are not cumulative until business policy is finalized.'}
          milestones={tenant ? tenantMilestones : ownerMilestones}
          qualified={qualified}
          availableReward={tenant
            ? `Available demo rent credits: ₹${tenantAvailableCredits}`
            : `Available demo rewards: ${DEMO_OWNER_REWARDS.filter((reward) => reward.status === 'Available').length}`}
          loading={loading}
        />
      </AnimatedSection>

      <section className="grid grid-cols-1 gap-4 lg:grid-cols-2">
        <AnimatedSection className="rounded-2xl border border-[#E2E8F0] bg-white p-4 dark:border-[#374151] dark:bg-[#111827]">
          <h2 className="text-sm font-semibold">Share & Earn</h2>
          <p className="mt-1 text-xs text-[#64748B] dark:text-[#9CA3AF]">
            Clearly identified demo referral code. No production referral code is generated here.
          </p>
          <div className="mt-3 grid grid-cols-1 gap-2">
            <div className="flex items-center gap-2 rounded-xl bg-[#F8FAFC] p-2 dark:bg-[#1F2937]">
              <code className="min-w-0 flex-1 truncate text-sm font-bold">{demoCode}</code>
              <button type="button" onClick={() => copyText(demoCode, 'Code')} className="inline-flex h-9 items-center gap-1.5 rounded-lg border border-[#E2E8F0] px-3 text-xs font-semibold dark:border-[#374151]">
                <Copy className="h-3.5 w-3.5" /> {copied === 'Code' ? 'Copied' : 'Copy Code'}
              </button>
            </div>
            <div className="flex items-center gap-2 rounded-xl border border-[#E2E8F0] p-2 dark:border-[#374151]">
              <span className="min-w-0 flex-1 truncate text-[11px] text-[#64748B] dark:text-[#9CA3AF]">{referralUrl}</span>
              <button type="button" onClick={() => copyText(referralUrl, 'Link')} className="h-9 rounded-lg border border-[#E2E8F0] px-3 text-xs font-semibold dark:border-[#374151]">
                {copied === 'Link' ? 'Copied' : 'Copy Link'}
              </button>
            </div>
            <button type="button" onClick={share} className="flex h-11 items-center justify-center gap-2 rounded-xl bg-[#047857] text-xs font-semibold text-white dark:bg-[#34D399] dark:text-[#0B1220]">
              <Share2 className="h-4 w-4" /> Share referral
            </button>
          </div>
        </AnimatedSection>

        {tenant ? (
          <AnimatedSection className="rounded-2xl border border-[#E2E8F0] bg-white p-4 dark:border-[#374151] dark:bg-[#111827]">
            <h2 className="text-sm font-semibold">Rent Credits</h2>
            <div className="mt-3 grid grid-cols-2 gap-2 text-xs">
              <div className="rounded-xl bg-[#F8FAFC] p-3 dark:bg-[#1F2937]"><span className="text-[#64748B]">Available</span><div className="mt-1 font-bold">₹{tenantAvailableCredits}</div></div>
              <div className="rounded-xl bg-[#F8FAFC] p-3 dark:bg-[#1F2937]"><span className="text-[#64748B]">Redeemed</span><div className="mt-1 font-bold">₹0</div></div>
            </div>
            <div className="mt-3 rounded-xl border border-[#E2E8F0] p-3 text-xs dark:border-[#374151]">
              <div className="flex justify-between"><span>Monthly rent</span><b>₹7,000</b></div>
              <div className="flex justify-between text-[#059669]"><span>Referral credit</span><b>− ₹500</b></div>
              <div className="mt-2 flex justify-between border-t border-[#E2E8F0] pt-2 dark:border-[#374151]"><span>Tenant payable</span><b>₹6,500</b></div>
            </div>
            <p className="mt-3 text-[11px] leading-relaxed text-[#64748B] dark:text-[#9CA3AF]">
              Demo only. Rent credits are not cash, cannot be withdrawn or transferred, and cannot exceed eligible outstanding rent.
            </p>
          </AnimatedSection>
        ) : (
          <AnimatedSection className="rounded-2xl border border-[#E2E8F0] bg-white p-4 dark:border-[#374151] dark:bg-[#111827]">
            <h2 className="text-sm font-semibold">My Rewards</h2>
            <div className="mt-3 space-y-2">
              {DEMO_OWNER_REWARDS.map((reward) => (
                <div key={reward.id} className="rounded-xl border border-[#E2E8F0] p-3 dark:border-[#374151]">
                  <div className="flex items-start justify-between gap-3">
                    <div>
                      <div className="text-xs font-semibold">{reward.name}</div>
                      <div className="mt-1 text-[11px] text-[#64748B] dark:text-[#9CA3AF]">{reward.durationDays} day · Earned {reward.earnedAt}</div>
                    </div>
                    <span className="rounded-full bg-[#047857]/10 px-2 py-1 text-[10px] font-semibold text-[#047857] dark:text-[#34D399]">{reward.status}</span>
                  </div>
                  {reward.status === 'Available' ? (
                    <button type="button" onClick={() => navigate('/owner/more?section=featured')} className="mt-3 h-9 w-full rounded-lg bg-[#047857] text-xs font-semibold text-white">
                      Review Promotion Activation
                    </button>
                  ) : (
                    <div className="mt-2 text-[11px] text-[#64748B] dark:text-[#9CA3AF]">Property: {reward.propertyName} · {reward.activationDate} to {reward.expiryDate}</div>
                  )}
                </div>
              ))}
            </div>
          </AnimatedSection>
        )}
      </section>

      <section className="rounded-2xl border border-[#E2E8F0] bg-white p-4 dark:border-[#374151] dark:bg-[#111827]">
        <div className="flex flex-col gap-3 sm:flex-row sm:items-center sm:justify-between">
          <h2 className="text-sm font-semibold">Referral History</h2>
          <div className="flex gap-2">
            <div className="relative flex-1 sm:flex-none">
              <Search className="absolute left-3 top-1/2 h-3.5 w-3.5 -translate-y-1/2 text-[#64748B]" />
              <input value={search} onChange={(event) => setSearch(event.target.value)} placeholder="Search PG or reference" className="h-9 w-full rounded-lg border border-[#E2E8F0] bg-[#F8FAFC] pl-8 pr-2 text-xs dark:border-[#374151] dark:bg-[#1F2937] sm:w-52" />
            </div>
          </div>
        </div>
        <div className="mt-3 flex gap-2 overflow-x-auto pb-1">
          {(['All', 'Registered', 'Under Verification', 'Operational Verification', 'Qualified', 'Rejected'] as const).map((item) => (
            <button key={item} type="button" onClick={() => setFilter(item)} className={`h-8 shrink-0 rounded-full px-3 text-[11px] font-semibold ${filter === item ? 'bg-[#047857] text-white' : 'border border-[#E2E8F0] text-[#64748B] dark:border-[#374151] dark:text-[#9CA3AF]'}`}>
              {item}
            </button>
          ))}
        </div>
        <div className="mt-3 space-y-2">
          {filteredReferrals.length === 0 ? (
            <div className="py-8 text-center text-xs text-[#64748B] dark:text-[#9CA3AF]">No referrals match this filter.</div>
          ) : filteredReferrals.map((referral) => (
            <div key={referral.id} className="pg-card-interactive rounded-xl border border-[#E2E8F0] p-3 dark:border-[#374151]">
              <div className="flex items-start justify-between gap-3">
                <div className="min-w-0">
                  <div className="truncate text-xs font-semibold">{referral.pgName}</div>
                  <div className="mt-1 text-[10px] text-[#64748B] dark:text-[#9CA3AF]">{referral.id} · {referral.referredAt}</div>
                </div>
                <button type="button" onClick={() => setSelectedReferral(referral)} className="shrink-0 rounded-lg border border-[#E2E8F0] px-2.5 py-1.5 text-[10px] font-semibold dark:border-[#374151]">
                  View Details
                </button>
              </div>
              <div className="mt-3 flex items-center justify-between gap-3">
                <span className="rounded-full bg-[#F1F5F9] px-2 py-1 text-[10px] dark:bg-[#1F2937]">{referral.status}</span>
                <span className="text-[10px] text-[#64748B] dark:text-[#9CA3AF]">Phase {referral.phase} · {referral.phaseProgress}%</span>
              </div>
            </div>
          ))}
        </div>
      </section>

      <section className="grid grid-cols-1 gap-4 lg:grid-cols-2">
        <div className="rounded-2xl border border-[#E2E8F0] bg-white p-4 dark:border-[#374151] dark:bg-[#111827]">
          <h2 className="text-sm font-semibold">How Referrals Get Qualified</h2>
          <div className="mt-3 grid grid-cols-1 gap-3 sm:grid-cols-2">
            <div>
              <h3 className="text-xs font-semibold text-[#047857] dark:text-[#34D399]">Phase 1 — Registration & Verification</h3>
              <ol className="mt-2 space-y-2">
                {phaseOneSteps.map((step, index) => (
                  <li key={step} className="flex gap-2 text-[11px] leading-relaxed text-[#64748B] dark:text-[#9CA3AF]">
                    <span className="flex h-5 w-5 shrink-0 items-center justify-center rounded-full bg-[#047857]/10 text-[10px] font-bold text-[#047857]">{index + 1}</span>
                    {step}
                  </li>
                ))}
              </ol>
            </div>
            <div>
              <h3 className="text-xs font-semibold text-[#047857] dark:text-[#34D399]">Phase 2 — Genuine Operations</h3>
              <ol className="mt-2 space-y-2">
                {phaseTwoSteps.map((step, index) => (
                  <li key={step} className="flex gap-2 text-[11px] leading-relaxed text-[#64748B] dark:text-[#9CA3AF]">
                    <span className="flex h-5 w-5 shrink-0 items-center justify-center rounded-full bg-[#047857] text-[10px] font-bold text-white">{index + 1}</span>
                    {step}
                  </li>
                ))}
              </ol>
            </div>
          </div>
        </div>

        <div className="rounded-2xl border border-[#E2E8F0] bg-white p-4 dark:border-[#374151] dark:bg-[#111827]">
          <h2 className="text-sm font-semibold">Rules & Eligibility</h2>
          <div className="mt-2">
            <Accordion title="Qualification rules">Only genuine new PG referrals qualify. Property approval, location verification, genuine tenant onboarding and verified rent activity are mandatory.</Accordion>
            <Accordion title="What does not qualify">Duplicate, self-referrals, fake accounts, fabricated evidence, refunded registrations and suspicious activity do not qualify.</Accordion>
            <Accordion title="Tenant credit restrictions">Credits can only reduce eligible outstanding rent. They cannot be withdrawn, transferred, used for deposits or shopping, or exceed payable rent.</Accordion>
            <Accordion title="Owner reward restrictions">Featured listing rewards are usable only for authorized promotions on approved, published properties.</Accordion>
            <Accordion title="Minimum tenant requirements">Capacity thresholds are proposed demo values: 1–5 beds: 1 tenant; 6–10: 3; 11–25: 5; 26–50: 10; 51–100: 15; above 100: 20.</Accordion>
          </div>
        </div>
      </section>

      <section className="rounded-2xl border border-[#E2E8F0] bg-white p-4 dark:border-[#374151] dark:bg-[#111827]">
        <h2 className="text-sm font-semibold">Frequently Asked Questions</h2>
        <div className="mt-2">
          {faqs.map(([question, answer]) => (
            <Accordion key={question} title={question}>{answer}</Accordion>
          ))}
        </div>
      </section>

      <section className="flex flex-col items-start justify-between gap-3 rounded-2xl border border-[#E2E8F0] bg-white p-4 sm:flex-row sm:items-center dark:border-[#374151] dark:bg-[#111827]">
        <div className="flex items-center gap-3">
          <div className="flex h-10 w-10 items-center justify-center rounded-xl bg-[#047857]/10 text-[#047857] dark:text-[#34D399]"><HelpCircle className="h-5 w-5" /></div>
          <div><div className="text-sm font-semibold">Need help with a referral?</div><div className="text-xs text-[#64748B] dark:text-[#9CA3AF]">Raise a support request from Profile.</div></div>
        </div>
        <button type="button" onClick={() => navigate(tenant ? '/tenant/profile' : '/owner/profile')} className="h-10 rounded-xl border border-[#E2E8F0] px-4 text-xs font-semibold dark:border-[#374151]">Contact Support</button>
      </section>

      <ModalSheet
        open={selectedReferral !== null}
        onClose={() => setSelectedReferral(null)}
        title={selectedReferral?.pgName || 'Referral Details'}
        subtitle={selectedReferral?.id}
      >
        {selectedReferral && (
          <div className="space-y-4 text-xs">
            <div className="grid grid-cols-2 gap-2">
              <div className="rounded-xl bg-[#F8FAFC] p-3 dark:bg-[#1F2937]"><span className="text-[#64748B]">Current phase</span><div className="mt-1 font-semibold">Phase {selectedReferral.phase}</div></div>
              <div className="rounded-xl bg-[#F8FAFC] p-3 dark:bg-[#1F2937]"><span className="text-[#64748B]">Status</span><div className="mt-1 font-semibold">{selectedReferral.status}</div></div>
              <div className="rounded-xl bg-[#F8FAFC] p-3 dark:bg-[#1F2937]"><span className="text-[#64748B]">Registration payment</span><div className="mt-1 font-semibold">Verification complete</div></div>
              <div className="rounded-xl bg-[#F8FAFC] p-3 dark:bg-[#1F2937]"><span className="text-[#64748B]">Reward status</span><div className="mt-1 font-semibold">{selectedReferral.rewardStatus}</div></div>
            </div>
            <AnimatedProgressBar value={selectedReferral.phaseProgress} max={100} label="Referral qualification progress" />
            <p className="leading-relaxed text-[#64748B] dark:text-[#9CA3AF]">
              Only aggregate qualification information is shown. Individual tenant identities, owner documents and private business records are not exposed.
            </p>
          </div>
        )}
      </ModalSheet>
    </AnimatedSection>
  );
  if(!tenant)return content;
  return <div className="tenant-stack"><section className="tenant-panel tenant-referral text-center"><Gift size={72} className="mx-auto mb-3"/><h2 className="text-2xl font-semibold">Earn &#8377;500 on Rent</h2><p>For every 3 qualified PG referrals.</p></section><section className="tenant-panel"><p className="tenant-muted">Your Referral Code</p><div className="tenant-row mt-2"><strong className="grow">{demoCode}</strong><button className="tenant-text-action" onClick={()=>copyText(demoCode,'Code')}><Copy className="inline mr-2" size={20}/>{copied==='Code'?'Copied':'Copy'}</button></div><p className="tenant-muted mt-2">Demo code. Production referrals are not connected.</p></section><section className="tenant-panel"><div className="flex justify-between mb-4">{[1,2,3].map(n=><span key={n} className="tenant-avatar" style={{background:n<=qualified%3?'#D1FAE5':'#FCE7F3',color:n<=qualified%3?'#047857':'#DB2777'}}>{n===3?<Gift/>:n}</span>)}</div><progress className="w-full accent-pink-600" value={qualified%3} max={3}/><p className="mt-2">{qualified%3} of 3 towards your next reward</p><p className="tenant-muted">{qualified} total qualified referrals</p></section><button className="tenant-primary" onClick={share}><Share2 size={20}/>Share Invitation</button><button className="tenant-panel tenant-row" onClick={()=>navigate('/tenant/rewards')}><Gift color="#DB2777"/><strong>My Rewards</strong></button><details className="tenant-panel"><summary className="font-semibold">How It Works</summary><p className="tenant-muted mt-3">Refer a genuine PG. Property verification, registration payment and independently confirmed tenant and rent activity must qualify before rewards unlock. Every three qualified referrals earns rent-only credits. Credits cannot be transferred or withdrawn.</p></details><details className="tenant-panel"><summary className="font-semibold">Referral History, Rules &amp; Redemption</summary><div className="mt-4">{content}</div></details></div>;

};
