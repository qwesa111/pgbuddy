import { useEffect, useState } from 'react';
import { downloadAuditArchive, listAuditArchives, type ArchiveBatch } from './governanceAuditApi';

export function AuditArchivePanel({ from, to }: { from: string; to: string }) {
  const [open, setOpen] = useState(false), [page, setPage] = useState(0);
  const [rows, setRows] = useState<ArchiveBatch[]>([]), [error, setError] = useState('');
  const [loading, setLoading] = useState(false);
  useEffect(() => { setPage(0); }, [from, to]);
  useEffect(() => {
    if (!open) return;
    let active = true; setLoading(true); setError('');
    void listAuditArchives(from, to, page * 20).then(data => { if (active) setRows(data); })
      .catch(reason => { if (active) { setRows([]); setError(reason.message); } })
      .finally(() => { if (active) setLoading(false); });
    return () => { active = false; };
  }, [open, from, to, page]);
  return <details onToggle={e => setOpen(e.currentTarget.open)} className="rounded-xl border p-3 text-xs">
    <summary className="cursor-pointer font-semibold">Verified audit archives</summary>
    <p className="my-3 text-slate-500">Archival is disabled. Source events remain searchable above; no archive download is available until archival is separately approved and activated.</p>
    {error && <p role="alert" className="text-red-600">{error}</p>}
    {loading ? <p role="status">Loading archives…</p> : rows.length ? rows.map(row => <div key={row.id} className="flex flex-wrap items-center justify-between gap-2 border-t py-2">
      <span>{new Date(row.period_start).toLocaleDateString('en-IN',{timeZone:'Asia/Kolkata'})} – {new Date(row.period_end).toLocaleDateString('en-IN',{timeZone:'Asia/Kolkata'})} · {row.record_count} records</span>
      <button className="min-h-10 rounded-lg border px-3" onClick={() => void downloadAuditArchive(row.id).catch(reason => setError(reason.message))}>Download verified batch</button>
    </div>) : <p>No eligible verified archives.</p>}
    <div className="mt-3 flex justify-end gap-3">
      <button disabled={loading || page === 0} onClick={() => setPage(page - 1)}>Previous</button>
      <button disabled={loading || rows.length < 20} onClick={() => setPage(page + 1)}>Next</button>
    </div>
  </details>;
}
