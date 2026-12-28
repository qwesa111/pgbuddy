import { useEffect, useState } from 'react';
import { listLoginHistory, type LoginHistoryResult } from './governanceAuditApi';
import { auditDatePreset, customIst } from './auditDates';

const format = (value: string | null) => value ? new Date(value).toLocaleString('en-IN', { timeZone: 'Asia/Kolkata' }) + ' IST' : 'Not provided';
export function LoginHistoryPanel({ userId }: { userId: string }) {
  const [data, setData] = useState<LoginHistoryResult | null>(null);
  const [search, setSearch] = useState('');
  const [preset, setPreset] = useState('ALL');
  const [from, setFrom] = useState(''), [to, setTo] = useState('');
  const [page, setPage] = useState(0), [size, setSize] = useState(10);
  const [loading, setLoading] = useState(true), [error, setError] = useState('');
  useEffect(() => {
    let active = true;
    const timer = setTimeout(() => {
      setLoading(true); setError('');
      const dates = preset === 'CUSTOM' ? { from: customIst(from), to: customIst(to) } : auditDatePreset(preset);
      void listLoginHistory(userId, size, page * size, search, dates.from, dates.to).then(result => {
        if (active) setData(result);
      }).catch(reason => { if (active) { setData(null); setError(reason.message); } }).finally(() => { if (active) setLoading(false); });
    }, search ? 250 : 0);
    return () => { active = false; clearTimeout(timer); };
  }, [userId, search, preset, from, to, page, size]);
  return <section className="space-y-3">
    <h3 className="text-sm font-semibold">Login history</h3>
    {data?.profile && <div className="grid gap-2 rounded-xl border p-3 sm:grid-cols-2">
      <span>{data.profile.name} · {data.profile.role}</span><span className="font-mono">{data.profile.id}</span>
      <span>Account: {data.profile.accountStatus}</span><span>Registration: {data.profile.registrationStatus}</span>
    </div>}
    <div className="flex flex-wrap gap-2">
      <input aria-label="Search login history" placeholder="Search event, area or availability" maxLength={160} value={search} onChange={e => { setSearch(e.target.value); setPage(0); }} className="min-h-10 rounded-xl border bg-transparent px-3"/>
      <select aria-label="Login history dates" value={preset} onChange={e => { setPreset(e.target.value); setPage(0); }} className="min-h-10 rounded-xl border bg-transparent px-3">
        {Object.entries({ ALL: 'All available history', TODAY: 'Today', YESTERDAY: 'Yesterday', LAST_7: 'Last 7 days', LAST_30: 'Last 30 days', THIS_MONTH: 'This month', LAST_MONTH: 'Last month', CUSTOM: 'Custom range (IST)' }).map(([value, label]) => <option key={value} value={value}>{label}</option>)}
      </select>
      {preset === 'CUSTOM' && <><input aria-label="From IST" type="datetime-local" value={from} onChange={e => { setFrom(e.target.value); setPage(0); }} className="rounded-xl border bg-transparent px-3"/><input aria-label="Until IST (exclusive)" type="datetime-local" value={to} onChange={e => { setTo(e.target.value); setPage(0); }} className="rounded-xl border bg-transparent px-3"/></>}
      <select aria-label="Login history page size" value={size} onChange={e => { setSize(Number(e.target.value)); setPage(0); }} className="min-h-10 rounded-xl border bg-transparent px-3">{[10,25,50,100].map(n => <option key={n}>{n}</option>)}</select>
    </div>
    {error && <p role="alert" className="text-red-600">{error}</p>}
    {loading ? <div role="status" aria-label="Loading login history" className="h-36 animate-pulse rounded-xl bg-slate-100 motion-reduce:animate-none dark:bg-slate-800"/> : <>
      {!data?.items.length && <p>No login events match these filters.</p>}
      {data?.items.map(row => {
        const available = row.availability === 'Available' && row.area && row.expiresAt && new Date(row.expiresAt).getTime() > Date.now();
        return <article key={row.id} className="space-y-2 rounded-xl border p-3">
          <div className="flex flex-wrap justify-between gap-2"><strong>{format(row.occurredAt)}</strong><span>{row.availability}</span></div>
          <p className="font-mono">{row.id}</p>
          <p>Permission: {row.permission} · Recording consent: {row.consent}</p>
          <p>Captured: {format(row.capturedAt)} · Received: {format(row.receivedAt)}</p>
          {available && <><p>Approximate grid area: {row.area} (client-reported; not proof of presence)</p><a href={`https://www.google.com/maps/search/?api=1&query=${encodeURIComponent(row.area!)}`} target="_blank" rel="noreferrer" className="inline-block min-h-10 rounded-lg border border-emerald-700 px-3 py-2 font-semibold text-emerald-700 dark:text-emerald-400">View on Google Maps</a></>}
        </article>;
      })}
    </>}
    <div className="flex items-center justify-end gap-3">
      <span>{data?.totalCount ?? 0} events · Page {page + 1}</span>
      <button disabled={loading || page === 0} onClick={() => setPage(page - 1)} className="min-h-10 rounded-lg border px-3 disabled:opacity-40">Previous</button>
      <button disabled={loading || (page + 1) * size >= (data?.totalCount ?? 0)} onClick={() => setPage(page + 1)} className="min-h-10 rounded-lg border px-3 disabled:opacity-40">Next</button>
    </div>
  </section>;
}
