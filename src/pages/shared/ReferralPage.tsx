import React, { useEffect, useMemo, useState } from 'react';
import { useNavigate } from 'react-router-dom';
import { Capacitor } from '@capacitor/core';
import { Share } from '@capacitor/share';
import { ArrowLeft, ChevronDown, Copy, Gift, Share2, Users } from 'lucide-react';
import { useAuth } from '../../auth/AuthContext';
import { AnimatedCounter, Skeleton, SplitBlurText } from '../../components/ui/AnimationAndSkeleton';
import { getMyReferralHistory, getMyReferralSummary, type ReferralHistoryItem, type ReferralSummary } from '../../features/referrals/referralApi';
import { publicAppUrl } from '../../lib/appUrl';

export type ReferralRole = 'TENANT' | 'PG_OWNER';

const formatDate = (value: string | null) =>
  value ? new Intl.DateTimeFormat('en-IN', { timeZone: 'Asia/Kolkata', day: '2-digit', month: 'short', year: 'numeric' }).format(new Date(value)) : '—';

export const ReferralPage: React.FC<{ role: ReferralRole }> = ({ role }) => {
  const navigate = useNavigate();
  const auth = useAuth();
  const [summary, setSummary] = useState<ReferralSummary | null>(null);
  const [history, setHistory] = useState<ReferralHistoryItem[]>([]);
  const [total, setTotal] = useState(0);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState('');
  const [copied, setCopied] = useState('');
  const [historyOpen, setHistoryOpen] = useState(false);
  const [retry, setRetry] = useState(0);

  useEffect(() => {
    if (!auth.user) return;
    let active = true;
    setLoading(true);
    setError('');
    void Promise.all([getMyReferralSummary(), getMyReferralHistory(20, 0)])
      .then(([summaryResult, historyResult]) => {
        if (!active) return;
        setSummary(summaryResult);
        setHistory(historyResult.items);
        setTotal(historyResult.totalCount);
      })
      .catch((reason) => {
        if (active) setError(reason instanceof Error ? reason.message : 'Unable to load referral information.');
      })
      .finally(() => {
        if (active) setLoading(false);
      });
    return () => { active = false; };
  }, [auth.user?.id, retry]);

  const referralUrl = useMemo(() => {
    if (!summary?.code) return '';
    const roleParam = role === 'TENANT' ? 'tenant' : 'owner';
    return publicAppUrl(`/auth?mode=register&role=${roleParam}&ref=${encodeURIComponent(summary.code)}`);
  }, [role, summary?.code]);

  const referralMessage = `Hey! 👋\n\nI'm inviting you to join PG Buddy — your all-in-one platform for smarter PG living and management.\n\n🏠 Find your ideal PG\n💳 Manage rent and payments\n👥 Connect with PG owners and tenants\n🎁 Exciting referral rewards coming soon!\n\nJoin using my referral link:\n${referralUrl}\n\nMy referral code: ${summary?.code || ''}\n\nWelcome to the PG Buddy community! 💚`;

  const copyText = async (text: string, label: string) => {
    try {
      await navigator.clipboard.writeText(text);
      setCopied(label);
      window.setTimeout(() => setCopied(''), 1600);
    } catch {
      setCopied('Copy failed');
    }
  };

  const shareReferral = async () => {
    if (!summary?.code || !referralUrl) return;
    if (Capacitor.isNativePlatform()) {
      await Share.share({
        title: 'Join PG Buddy',
        text: referralMessage,
        url: referralUrl,
        dialogTitle: 'Share your PG Buddy referral',
      }).catch(() => undefined);
      return;
    }
    if (navigator.share) {
      await navigator.share({ title: 'Join PG Buddy', text: referralMessage, url: referralUrl }).catch(() => undefined);
    } else {
      await copyText(referralUrl, 'Link');
    }
  };

  if (loading) return (
    <div className="space-y-4 pb-24">
      <Skeleton className="h-20 w-full" />
      <div className="grid grid-cols-2 gap-3">{[0,1,2,3].map((item) => <Skeleton key={item} className="h-24 w-full" />)}</div>
      <Skeleton className="h-44 w-full" />
    </div>
  );

  if (error) return (
    <div className="rounded-2xl border border-red-200 bg-red-50 p-5 text-sm text-red-700 dark:border-red-900 dark:bg-red-950/30 dark:text-red-300">
      <p>Unable to load referral information.</p>
      <p className="mt-1 text-xs opacity-80">{error}</p>
      <button type="button" onClick={() => setRetry((value) => value + 1)} className="mt-3 rounded-lg border px-3 py-2 font-bold">Retry</button>
    </div>
  );

  const metrics = [
    ['Total Referrals', summary?.totalReferrals || 0],
    ['Successful Registrations', summary?.successfulRegistrations || 0],
    ['Tenant Referrals', summary?.tenantReferrals || 0],
    ['PG Owner Referrals', summary?.ownerReferrals || 0],
  ];

  return (
    <div className="space-y-4 pb-24">
      <header className="flex items-center gap-3">
        <button type="button" onClick={() => navigate(role === 'TENANT' ? '/tenant/profile' : '/owner/profile')} aria-label="Back" className="flex h-10 w-10 items-center justify-center rounded-xl border border-slate-200 bg-white dark:border-slate-700 dark:bg-[#111827]">
          <ArrowLeft className="h-4 w-4" />
        </button>
        <div className="flex-1">
          <SplitBlurText text="Refer & Earn" as="h1" className="text-xl font-black" />
          <p className="mt-1 text-xs text-slate-500">Invite friends and grow your referral rewards.</p>
        </div>
        <Gift className="h-6 w-6 text-emerald-700" />
      </header>

      <section className="overflow-hidden rounded-3xl bg-[#047857] p-5 text-white">
        <h2 className="text-2xl font-black">Invite. Connect. Earn.</h2>
        <p className="mt-2 text-xs text-emerald-100">
          {role === 'TENANT'
            ? 'Invite your friends to discover a better PG living experience.'
            : 'Invite other PG owners and help grow the PG Buddy community.'}
        </p>
      </section>

      <section className="rounded-2xl border border-slate-200 bg-white p-4 text-center dark:border-slate-700 dark:bg-[#111827]">
        <p className="text-[10px] font-bold tracking-[0.16em] text-slate-500">YOUR UNIQUE REFERRAL CODE</p>
        <p className="mt-2 text-3xl font-black tracking-[0.12em] text-emerald-700 dark:text-emerald-400">{summary?.code || 'Not Available'}</p>
        <div className="mt-4 grid grid-cols-1 gap-2 sm:grid-cols-3">
          <button type="button" disabled={!summary?.code} onClick={() => copyText(summary?.code || '', 'Code')} className="flex min-h-11 items-center justify-center gap-2 rounded-xl border border-slate-200 text-sm font-bold dark:border-slate-700">
            <Copy className="h-4 w-4" /> {copied === 'Code' ? 'Copied' : 'Copy Code'}
          </button>
          <button type="button" disabled={!referralUrl} onClick={() => copyText(referralUrl, 'Link')} className="flex min-h-11 items-center justify-center gap-2 rounded-xl border border-slate-200 text-sm font-bold dark:border-slate-700">
            <Copy className="h-4 w-4" /> {copied === 'Link' ? 'Copied' : 'Copy Referral Link'}
          </button>
          <button type="button" disabled={!summary?.code} onClick={shareReferral} className="flex min-h-11 items-center justify-center gap-2 rounded-xl bg-[#047857] text-sm font-bold text-white">
            <Share2 className="h-4 w-4" /> Share Referral Link
          </button>
        </div>
        {copied === 'Copy failed' && <p className="mt-2 text-xs text-red-600">Copy failed. Please try again.</p>}
      </section>

      <section className="grid grid-cols-2 gap-3">
        {metrics.map(([label, value], index) => (
          <article key={String(label)} className="rounded-2xl border border-slate-200 bg-white p-4 dark:border-slate-700 dark:bg-[#111827]">
            <p className="text-[10px] text-slate-500">{label}</p>
            <AnimatedCounter value={Number(value)} className="mt-1 block text-xl font-black text-emerald-700" />
            {index === 2 || index === 3 ? <p className="mt-1 text-[10px] text-slate-400">Attributed referrals</p> : null}
          </article>
        ))}
      </section>
      {summary && (
        <p className="text-xs text-slate-500">
          {summary.pendingRegistrations} pending registrations · {summary.successfulRegistrations} successful registrations
        </p>
      )}

      <section className="rounded-2xl border border-slate-200 bg-white p-4 dark:border-slate-700 dark:bg-[#111827]">
        <div className="flex items-center gap-3">
          <Gift className="h-5 w-5 text-emerald-700" />
          <div className="flex-1"><p className="text-sm font-bold">Referral Rewards</p><p className="text-xs text-amber-600">Coming Soon</p></div>
        </div>
        <p className="mt-3 text-xs leading-relaxed text-slate-500">Keep inviting friends and PG owners. Exciting referral rewards will be announced soon.</p>
      </section>

      <section className="overflow-hidden rounded-2xl border border-slate-200 bg-white dark:border-slate-700 dark:bg-[#111827]">
        <button type="button" onClick={() => setHistoryOpen((value) => !value)} className="flex min-h-14 w-full items-center gap-3 px-4">
          <Users className="h-4 w-4 text-emerald-700" /><span className="flex-1 text-left text-sm font-bold">Referral History</span><ChevronDown className={`h-4 w-4 transition-transform ${historyOpen ? 'rotate-180' : ''}`} />
        </button>
        {historyOpen && (
          <div className="border-t border-slate-100 p-3 dark:border-slate-800">
            {history.length === 0 ? (
              <p className="py-8 text-center text-xs text-slate-500">No referrals yet. Share your referral code to get started.</p>
            ) : (
              <div className="space-y-2">
                {history.map((item) => (
                  <div key={item.id} className="rounded-xl border border-slate-200 p-3 text-xs dark:border-slate-700">
                    <div className="flex items-start justify-between gap-2"><b>{item.displayName}</b><span className={`rounded-full px-2 py-1 text-[10px] font-bold ${item.status === 'COMPLETED' ? 'bg-emerald-50 text-emerald-700' : 'bg-amber-50 text-amber-700'}`}>{item.status}</span></div>
                    <p className="mt-1 text-slate-500">{item.role === 'PG_OWNER' ? 'PG Owner' : 'Tenant'} · Referred {formatDate(item.attributedAt)}</p>
                    {item.completedAt && <p className="mt-1 text-slate-500">Completed {formatDate(item.completedAt)}</p>}
                  </div>
                ))}
                <p className="text-[10px] text-slate-400">{total} total referrals</p>
              </div>
            )}
          </div>
        )}
      </section>

      <section className="rounded-2xl border border-slate-200 bg-white p-4 dark:border-slate-700 dark:bg-[#111827]">
        <h2 className="text-sm font-bold">How It Works</h2>
        <ol className="mt-3 grid gap-3 sm:grid-cols-2">
          {[
            'Share your referral code or link.',
            'Friends register on PG Buddy.',
            'Successful registrations appear in your referral history.',
            'Referral rewards are coming soon.',
          ].map((step, index) => (
            <li key={step} className="flex gap-3 text-xs"><span className="flex h-6 w-6 shrink-0 items-center justify-center rounded-full bg-emerald-50 text-[10px] font-bold text-emerald-700">{index + 1}</span><span className="text-slate-600 dark:text-slate-300">{step}</span></li>
          ))}
        </ol>
      </section>
    </div>
  );
};
