import React, { useEffect, useMemo, useState } from 'react';
import { useNavigate } from 'react-router-dom';
import { ChevronDown, Download, Gift, RefreshCw, Search, Users, X } from 'lucide-react';
import { Bar, BarChart, CartesianGrid, Cell, Pie, PieChart, ResponsiveContainer, Tooltip, XAxis, YAxis } from 'recharts';
import {
  getAdminReferralSummary,
  getReferralLeaderboard,
  getAdminReferralUserDetails,
  listAdminReferralUsers,
  type AdminReferralSummary,
  type AdminReferralUser,
  type AdminReferralUserDetails,
  type ReferralLeaderboardItem,
} from '../../features/referrals/referralApi';

type View = 'USERS' | 'TENANT_REFERRALS' | 'OWNER_REFERRALS' | 'RECORDS' | 'LEADERBOARD' | 'REWARDS';

const formatDate = (value: string | null) =>
  value ? new Intl.DateTimeFormat('en-IN', { timeZone: 'Asia/Kolkata', day: '2-digit', month: 'short', year: 'numeric' }).format(new Date(value)) : 'Not Provided';

export const AdminReferralManagementPage: React.FC = () => {
  const navigate = useNavigate();
  const [view, setView] = useState<View>('USERS');
  const [viewOpen, setViewOpen] = useState(false);
  const [summary, setSummary] = useState<AdminReferralSummary | null>(null);
  const [users, setUsers] = useState<AdminReferralUser[]>([]);
  const [leaderboard, setLeaderboard] = useState<ReferralLeaderboardItem[]>([]);
  const [total, setTotal] = useState(0);
  const [page, setPage] = useState(1);
  const [pageSize, setPageSize] = useState<25 | 50 | 100>(25);
  const [search, setSearch] = useState('');
  const [role, setRole] = useState<'ALL' | 'OWNER' | 'TENANT'>('ALL');
  const [accountStatus, setAccountStatus] = useState<'ALL' | 'ACTIVE' | 'SUSPENDED' | 'DEACTIVATED'>('ALL');
  const [activity, setActivity] = useState<'ALL' | 'WITH_REFERRALS' | 'WITHOUT_REFERRALS'>('ALL');
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState('');
  const [retry, setRetry] = useState(0);
  const [selected, setSelected] = useState<AdminReferralUser | null>(null);
  const [detail, setDetail] = useState<AdminReferralUserDetails | null>(null);
  const [detailLoading, setDetailLoading] = useState(false);
  const [detailError, setDetailError] = useState('');

  const openDetail = (user: AdminReferralUser) => {
    setSelected(user);
    setDetail(null);
    setDetailError('');
    setDetailLoading(true);
    void getAdminReferralUserDetails(user.id)
      .then((result) => setDetail(result))
      .catch((reason) => setDetailError(reason instanceof Error ? reason.message : 'Unable to load referral details.'))
      .finally(() => setDetailLoading(false));
  };

  useEffect(() => {
    let active = true;
    setLoading(true);
    setError('');
    void Promise.all([
      getAdminReferralSummary(),
      getReferralLeaderboard(25),
      listAdminReferralUsers({
        limit: pageSize,
        offset: (page - 1) * pageSize,
        search,
        role: role === 'ALL' ? undefined : role,
        accountStatus,
        activity,
      }),
    ]).then(([summaryResult, leaderboardResult, usersResult]) => {
      if (!active) return;
      setSummary(summaryResult);
      setLeaderboard(leaderboardResult);
      setUsers(usersResult.items);
      setTotal(usersResult.totalCount);
    }).catch((reason) => {
      if (active) setError(reason instanceof Error ? reason.message : 'Unable to load referral information.');
    }).finally(() => {
      if (active) setLoading(false);
    });
    return () => { active = false; };
  }, [page, pageSize, search, role, accountStatus, activity, retry]);

  useEffect(() => setPage(1), [search, role, accountStatus, activity, pageSize]);

  const visibleUsers = useMemo(() => {
    if (view === 'TENANT_REFERRALS') return users.filter((user) => user.role === 'TENANT');
    if (view === 'OWNER_REFERRALS') return users.filter((user) => user.role === 'OWNER');
    return users;
  }, [users, view]);

  const pages = Math.max(1, Math.ceil(total / pageSize));

  const exportCsv = () => {
    const headers = ['Name','Mobile','Email','Role','Referral Code','Total Referrals','Successful','Pending','Tenant Referrals','PG Owner Referrals','Registered At','Account Status'];
    const rows = visibleUsers.map((user) => [
      user.fullName, user.mobileNumber || '', user.email || '', user.role, user.referralCode || '',
      user.totalReferrals, user.successfulReferrals, user.pendingReferrals, user.tenantReferrals, user.ownerReferrals,
      user.registeredAt, user.accountStatus,
    ]);
    const csv = [headers, ...rows].map((row) =>
      row.map((cell) => `"${String(cell ?? '').replace(/"/g, '""').replace(/^[=+@-]/, "'$&")}"`).join(','),
    ).join('\n');
    const url = URL.createObjectURL(new Blob([csv], { type: 'text/csv;charset=utf-8;' }));
    const link = document.createElement('a');
    link.href = url;
    link.download = 'pg-buddy-referrals.csv';
    link.click();
    URL.revokeObjectURL(url);
  };

  const chartData = [
    { name: 'Tenant', value: summary?.successfulTenantReferrals || 0, fill: '#047857' },
    { name: 'PG Owner', value: summary?.successfulOwnerReferrals || 0, fill: '#2563eb' },
  ].filter((item) => item.value > 0);

  const viewNames: Record<View, string> = {
    USERS: 'All Registered Users',
    TENANT_REFERRALS: 'Tenant Referrals',
    OWNER_REFERRALS: 'PG Owner Referrals',
    RECORDS: 'Referral Records',
    LEADERBOARD: 'Referral Leaderboard',
    REWARDS: 'Referral Rewards',
  };

  return (
    <div className="space-y-4 pb-24">
      <header className="flex items-start gap-3">
        <button type="button" onClick={() => navigate(-1)} aria-label="Back" className="flex h-10 w-10 items-center justify-center rounded-xl border border-slate-200 bg-white dark:border-slate-700 dark:bg-[#111827]">
          <X className="h-4 w-4" />
        </button>
        <div className="flex-1">
          <h1 className="text-xl font-black">Referral Management</h1>
          <p className="mt-1 text-xs text-slate-500">Monitor referral registrations, user activity and platform growth.</p>
        </div>
        <button type="button" onClick={() => setRetry((value) => value + 1)} aria-label="Refresh" className="flex h-10 w-10 items-center justify-center rounded-xl border border-slate-200 dark:border-slate-700"><RefreshCw className="h-4 w-4" /></button>
        <button type="button" onClick={exportCsv} aria-label="Export CSV" className="flex h-10 w-10 items-center justify-center rounded-xl bg-[#047857] text-white"><Download className="h-4 w-4" /></button>
      </header>

      {error && <div role="alert" className="rounded-xl border border-red-200 bg-red-50 p-3 text-sm text-red-700">{error}<button type="button" onClick={() => setRetry((value) => value + 1)} className="ml-3 font-bold underline">Retry</button></div>}

      {loading ? (
        <div className="grid grid-cols-2 gap-3 lg:grid-cols-4">{[0,1,2,3,4,5,6,7].map((item) => <div key={item} className="h-24 animate-pulse rounded-2xl bg-slate-100 dark:bg-slate-800" />)}</div>
      ) : summary && (
        <section className="grid grid-cols-2 gap-3 lg:grid-cols-4">
          {[
            ['Total Registered Users', summary.totalRegisteredUsers],
            ['Referral Codes', summary.totalReferralCodes],
            ['Attributed Referrals', summary.totalAttributedReferrals],
            ['Successful Registrations', summary.successfulRegistrations],
            ['Pending Registrations', summary.pendingRegistrations],
            ['Active Referrers', summary.activeReferrers],
            ['Successful Tenant Referrals', summary.successfulTenantReferrals],
            ['Successful PG Owner Referrals', summary.successfulOwnerReferrals],
          ].map(([label, value]) => (
            <article key={String(label)} className="rounded-2xl border border-slate-200 bg-white p-4 dark:border-slate-700 dark:bg-[#111827]">
              <p className="text-[10px] leading-snug text-slate-500">{label}</p><b className="mt-1 block text-xl">{value}</b>
            </article>
          ))}
        </section>
      )}

      <section className="relative z-20">
        <label className="mb-1 block text-xs font-semibold text-slate-500">Select Referral View</label>
        <button type="button" onClick={() => setViewOpen((value) => !value)} className="flex h-12 w-full items-center gap-3 rounded-xl border border-emerald-200 bg-emerald-50 px-3 text-sm font-bold text-emerald-950 dark:border-emerald-900 dark:bg-emerald-950/25 dark:text-emerald-50">
          <Users className="h-4 w-4" /><span className="flex-1 text-left">{viewNames[view]}</span><ChevronDown className={`h-4 w-4 transition-transform ${viewOpen ? 'rotate-180' : ''}`} />
        </button>
        {viewOpen && (
          <div className="absolute left-0 right-0 mt-1 rounded-xl border border-slate-200 bg-white p-1 shadow-xl dark:border-slate-700 dark:bg-[#111827]">
            {(Object.keys(viewNames) as View[]).map((item) => (
              <button type="button" key={item} onClick={() => { setView(item); setViewOpen(false); }} className={`min-h-11 w-full rounded-lg px-3 text-left text-sm ${view === item ? 'bg-emerald-50 font-bold text-emerald-800' : 'text-slate-700 dark:text-slate-200'}`}>{viewNames[item]}</button>
            ))}
          </div>
        )}
      </section>

      {view === 'REWARDS' ? (
        <section className="rounded-2xl border border-slate-200 bg-white p-5 dark:border-slate-700 dark:bg-[#111827]">
          <div className="flex items-center gap-3"><Gift className="h-5 w-5 text-emerald-700" /><div><h2 className="text-sm font-bold">Referral Rewards</h2><p className="text-xs text-amber-600">Coming Soon</p></div></div>
          <p className="mt-3 text-xs text-slate-500">Referral activity is retained for future reward-program development. No payments or reward distribution are enabled in Phase 1.</p>
        </section>
      ) : view === 'LEADERBOARD' ? (
        <section className="rounded-2xl border border-slate-200 bg-white p-4 dark:border-slate-700 dark:bg-[#111827]">
          <h2 className="text-sm font-bold">Referral Leaderboard</h2>
          <div className="mt-3 overflow-x-auto [scrollbar-width:thin]">
            <table className="w-full min-w-[700px] text-left text-xs">
              <thead><tr className="border-b border-slate-200 text-slate-500"><th className="px-2 py-2">Rank</th><th className="px-2 py-2">Referrer</th><th className="px-2 py-2">Role</th><th className="px-2 py-2">Code</th><th className="px-2 py-2">Total</th><th className="px-2 py-2">Successful</th><th className="px-2 py-2">Pending</th></tr></thead>
              <tbody>{leaderboard.map((item, index) => <tr key={item.id} className="border-b border-slate-100"><td className="px-2 py-2.5">{index + 1}</td><td className="px-2 py-2.5 font-semibold">{item.fullName}</td><td className="px-2 py-2.5">{item.role === 'OWNER' ? 'PG Owner' : 'Tenant'}</td><td className="px-2 py-2.5">{item.referralCode || 'Not Available'}</td><td className="px-2 py-2.5">{item.total}</td><td className="px-2 py-2.5">{item.successful}</td><td className="px-2 py-2.5">{item.pending}</td></tr>)}</tbody>
            </table>
          </div>
        </section>
      ) : (
        <>
          {view === 'USERS' && (
            <section className="grid grid-cols-1 gap-3 lg:grid-cols-2">
              <article className="rounded-2xl border border-slate-200 bg-white p-4 dark:border-slate-700 dark:bg-[#111827]">
                <h2 className="text-sm font-bold">Successful Referral Distribution</h2>
                {chartData.length ? <div className="relative h-56"><ResponsiveContainer width="100%" height="100%"><PieChart><Pie data={chartData} dataKey="value" innerRadius={58} outerRadius={82} isAnimationActive>{chartData.map((item) => <Cell key={item.name} fill={item.fill} />)}</Pie><Tooltip /></PieChart></ResponsiveContainer></div> : <p className="grid h-56 place-items-center text-xs text-slate-500">No successful referrals.</p>}
              </article>
              <article className="rounded-2xl border border-slate-200 bg-white p-4 dark:border-slate-700 dark:bg-[#111827]">
                <h2 className="text-sm font-bold">Referral Registrations</h2>
                <div className="h-56"><ResponsiveContainer width="100%" height="100%"><BarChart data={[{ name: 'Successful', tenant: summary?.successfulTenantReferrals || 0, owner: summary?.successfulOwnerReferrals || 0 }]}><CartesianGrid strokeDasharray="3 3" /><XAxis dataKey="name" /><YAxis allowDecimals={false} /><Tooltip /><Bar dataKey="tenant" name="Tenant" fill="#047857" /><Bar dataKey="owner" name="PG Owner" fill="#2563eb" /></BarChart></ResponsiveContainer></div>
              </article>
            </section>
          )}

          {view !== 'RECORDS' && (
            <section className="space-y-3">
              <div className="grid grid-cols-1 gap-2 sm:grid-cols-4">
                <label className="relative"><Search className="absolute left-3 top-1/2 h-4 w-4 -translate-y-1/2 text-slate-400" /><input value={search} onChange={(event) => setSearch(event.target.value)} placeholder="Name, mobile, email or code" className="h-11 w-full rounded-xl border border-slate-200 bg-white pl-9 pr-3 text-sm dark:border-slate-700 dark:bg-[#111827]" /></label>
                <select value={role} onChange={(event) => setRole(event.target.value as typeof role)} className="h-11 rounded-xl border border-slate-200 bg-white px-3 text-sm dark:border-slate-700 dark:bg-[#111827]"><option value="ALL">All roles</option><option value="TENANT">Tenant</option><option value="OWNER">PG Owner</option></select>
                <select value={accountStatus} onChange={(event) => setAccountStatus(event.target.value as typeof accountStatus)} className="h-11 rounded-xl border border-slate-200 bg-white px-3 text-sm dark:border-slate-700 dark:bg-[#111827]"><option value="ALL">All account statuses</option><option value="ACTIVE">Active</option><option value="SUSPENDED">Suspended</option><option value="DEACTIVATED">Deactivated</option></select>
                <select value={activity} onChange={(event) => setActivity(event.target.value as typeof activity)} className="h-11 rounded-xl border border-slate-200 bg-white px-3 text-sm dark:border-slate-700 dark:bg-[#111827]"><option value="ALL">All activity</option><option value="WITH_REFERRALS">With referrals</option><option value="WITHOUT_REFERRALS">Without referrals</option></select>
              </div>
              <article className="overflow-hidden rounded-2xl border border-slate-200 bg-white dark:border-slate-700 dark:bg-[#111827]">
                <div className="overflow-x-auto [scrollbar-width:thin]">
                  <table className="w-full min-w-[1100px] text-left text-xs">
                    <thead><tr className="border-b border-slate-200 text-slate-500"><th className="px-2 py-2">Serial</th><th className="px-2 py-2">Full Name</th><th className="px-2 py-2">Mobile</th><th className="px-2 py-2">Email</th><th className="px-2 py-2">Role</th><th className="px-2 py-2">Referral Code</th><th className="px-2 py-2">Total</th><th className="px-2 py-2">Successful</th><th className="px-2 py-2">Pending</th><th className="px-2 py-2">Registered</th><th className="px-2 py-2">Status</th><th className="px-2 py-2">Action</th></tr></thead>
                    <tbody>
                      {visibleUsers.length ? visibleUsers.map((user, index) => (
                        <tr key={user.id} className="border-b border-slate-100 dark:border-slate-800"><td className="px-2 py-2.5">{(page - 1) * pageSize + index + 1}</td><td className="px-2 py-2.5 font-semibold">{user.fullName}</td><td className="px-2 py-2.5">{user.mobileNumber || 'Not Provided'}</td><td className="px-2 py-2.5">{user.email || 'Not Provided'}</td><td className="px-2 py-2.5">{user.role === 'OWNER' ? 'PG Owner' : 'Tenant'}</td><td className="px-2 py-2.5">{user.referralCode || 'Not Available'}</td><td className="px-2 py-2.5">{user.totalReferrals}</td><td className="px-2 py-2.5">{user.successfulReferrals}</td><td className="px-2 py-2.5">{user.pendingReferrals}</td><td className="px-2 py-2.5">{formatDate(user.registeredAt)}</td><td className="px-2 py-2.5">{user.accountStatus}</td>                        <td className="px-2 py-2.5"><button type="button" onClick={() => openDetail(user)} className="rounded-lg border px-2 py-1 font-bold">View</button></td></tr>
                      )) : <tr><td colSpan={12} className="py-10 text-center text-slate-500">No matching registered users.</td></tr>}
                    </tbody>
                  </table>
                </div>
                {total > pageSize && <div className="flex items-center justify-end gap-2 px-3 py-3 text-xs"><span>Page {page} of {pages}</span><select value={pageSize} onChange={(event) => setPageSize(Number(event.target.value) as typeof pageSize)} className="rounded-lg border px-2 py-1"><option value={25}>25</option><option value={50}>50</option><option value={100}>100</option></select><button type="button" disabled={page <= 1} onClick={() => setPage((value) => value - 1)} className="rounded-lg border px-3 py-1 disabled:opacity-40">Previous</button><button type="button" disabled={page >= pages} onClick={() => setPage((value) => value + 1)} className="rounded-lg border px-3 py-1 disabled:opacity-40">Next</button></div>}
              </article>
            </section>
          )}
        </>
      )}

      {selected && (
        <div className="fixed inset-0 z-50 flex items-end justify-center bg-black/50 sm:items-center sm:p-4" role="dialog" aria-modal="true">
          <div className="max-h-[94dvh] w-full overflow-hidden rounded-t-3xl bg-white sm:max-w-3xl sm:rounded-2xl dark:bg-[#111827]">
            <div className="flex items-center gap-3 bg-[#047857] px-5 py-4 text-white"><div className="flex-1"><h2 className="text-base font-bold">Referral Details</h2><p className="text-xs text-emerald-100">{selected.fullName}</p></div><button type="button" onClick={() => setSelected(null)} aria-label="Close" className="flex h-10 w-10 items-center justify-center rounded-lg"><X className="h-4 w-4" /></button></div>
            <div className="max-h-[70dvh] overflow-y-auto p-4">
              {detailLoading && <p className="text-xs text-slate-500">Loading referred people…</p>}
              {detailError && <p className="text-xs text-red-600">{detailError}</p>}
              <div className="grid grid-cols-1 gap-2 text-xs sm:grid-cols-2">
                {[['Full Name',selected.fullName],['Mobile',selected.mobileNumber||'Not Provided'],['Email',selected.email||'Not Provided'],['Role',selected.role==='OWNER'?'PG Owner':'Tenant'],['User ID',selected.id],['Referral Code',selected.referralCode||'Not Available'],['Registration Date',formatDate(selected.registeredAt)],['Account Status',selected.accountStatus],['Total Referrals',selected.totalReferrals],['Successful',selected.successfulReferrals],['Pending',selected.pendingReferrals],['Referred Tenants',selected.tenantReferrals],['Referred PG Owners',selected.ownerReferrals]].map(([label,value]) => <div key={label} className="rounded-xl bg-slate-50 p-3 dark:bg-slate-900"><p className="text-slate-500">{label}</p><b className="mt-1 block break-all">{value}</b></div>)}
              </div>
              {detail && (
                <div className="mt-4">
                  <h3 className="text-sm font-bold">Referred People</h3>
                  {detail.referredPeople.length ? (
                    <div className="mt-2 overflow-x-auto [scrollbar-width:thin]">
                      <table className="w-full min-w-[900px] text-left text-xs">
                        <thead><tr className="border-b border-slate-200 text-slate-500"><th className="px-2 py-2">Full Name</th><th className="px-2 py-2">Mobile</th><th className="px-2 py-2">Email</th><th className="px-2 py-2">Role</th><th className="px-2 py-2">Registered</th><th className="px-2 py-2">Attributed</th><th className="px-2 py-2">Completed</th><th className="px-2 py-2">Status</th></tr></thead>
                        <tbody>{detail.referredPeople.map((person) => <tr key={person.id} className="border-b border-slate-100 dark:border-slate-800"><td className="px-2 py-2.5 font-semibold">{person.fullName}</td><td className="px-2 py-2.5">{person.mobileNumber || 'Not Provided'}</td><td className="px-2 py-2.5">{person.email || 'Not Provided'}</td><td className="px-2 py-2.5">{person.role === 'OWNER' ? 'PG Owner' : 'Tenant'}</td><td className="px-2 py-2.5">{formatDate(person.registeredAt)}</td><td className="px-2 py-2.5">{formatDate(person.attributedAt)}</td><td className="px-2 py-2.5">{formatDate(person.completedAt)}</td><td className="px-2 py-2.5">{person.status}</td></tr>)}</tbody>
                      </table>
                    </div>
                  ) : <p className="py-6 text-center text-xs text-slate-500">This user has not referred anyone yet.</p>}
                </div>
              )}
            </div>
          </div>
        </div>
      )}
    </div>
  );
};
