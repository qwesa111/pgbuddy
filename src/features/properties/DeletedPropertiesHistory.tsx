import React, { useEffect, useState } from 'react';
import { adminDeletedProperties, adminPropertyBackup, adminPermanentlyDeleteProperty, type DeletedPropertyRecord } from './propertyApi';
import { PropertyDialog, propertyDialogButton } from './PropertyDialog';

export function DeletedPropertiesHistory({ refreshVersion }: { refreshVersion: number }) {
  const [open, setOpen] = useState(false);
  const [page, setPage] = useState(0);
  const [refresh, setRefresh] = useState(0);
  const [records, setRecords] = useState<DeletedPropertyRecord[]>([]);
  const [total, setTotal] = useState(0);
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState('');
  const [busy, setBusy] = useState<string | null>(null);
  const [selected, setSelected] = useState<DeletedPropertyRecord | null>(null);
  useEffect(() => {
    if (!open) return;
    let active = true;
    setLoading(true); setError('');
    void adminDeletedProperties(page).then((result) => {
      if (active) { setRecords(result.items); setTotal(result.totalCount); }
    }).catch((failure: unknown) => { if (active) setError(failure instanceof Error ? failure.message : 'Unable to load deleted history.'); })
      .finally(() => { if (active) setLoading(false); });
    return () => { active = false; };
  }, [open, page, refresh, refreshVersion]);
  const retry = async (record: DeletedPropertyRecord) => {
    if (busy) return;
    setBusy(record.id); setError('');
    try { await adminPermanentlyDeleteProperty(record.property_id, record.reason, record.property_code, true); setRefresh((v) => v + 1); }
    catch (failure) { setError(failure instanceof Error ? failure.message : 'Cleanup is still pending.'); }
    finally { setBusy(null); }
  };
  return <section className="rounded-2xl border border-slate-200 p-4 dark:border-slate-700">
    <button type="button" aria-expanded={open} onClick={() => setOpen(!open)} className="min-h-11 font-semibold">Deleted Properties History {open ? '−' : '+'}</button>
    {open && <div className="space-y-3">
      <p className="text-sm text-slate-500">Permanently removed properties cannot be restored. Backups are private; financial history remains available to authorized users.</p>
      {error && <p role="alert" className="text-sm text-red-600">{error}<button className="ml-2 underline" onClick={() => setRefresh((v) => v + 1)}>Refresh</button></p>}
      {loading ? <p role="status">Loading history...</p> : records.length === 0 ? <p>No permanently deleted properties.</p> : records.map((record) =>
        <article key={record.id} className="space-y-2 rounded-xl border p-3 text-sm dark:border-slate-700">
          <h3 className="font-semibold">{record.property_name} · {record.property_code}</h3>
          <p>Former owner: {record.owner_name} · Deleted by: {record.deleted_by}</p>
          <p>{new Date(record.database_completed_at).toLocaleString('en-IN', { timeZone: 'Asia/Kolkata' })} IST · {record.checked_out_tenants} stays closed</p>
          <p className="break-words">Reason: {record.reason}</p>
          <p>Backup: {record.backup_status} · Media: {record.status === 'COMPLETED' ? 'Cleanup completed' : 'Cleanup pending'}</p>
          <div className="flex flex-wrap gap-2"><button className={propertyDialogButton} onClick={() => setSelected(record)}>View historical backup</button>
            {record.status !== 'COMPLETED' && <button disabled={busy !== null} className={propertyDialogButton} onClick={() => void retry(record)}>{busy === record.id ? 'Retrying...' : 'Retry media cleanup'}</button>}</div>
        </article>)}
      <div className="flex items-center gap-3"><button className={propertyDialogButton} disabled={loading || page === 0} onClick={() => setPage(page - 1)}>Previous</button>
        <span>Page {page + 1}</span><button className={propertyDialogButton} disabled={loading || (page + 1) * 20 >= total} onClick={() => setPage(page + 1)}>Next</button></div>
    </div>}
    {selected && <BackupViewer key={selected.id} record={selected} onClose={() => setSelected(null)} />}
  </section>;
}

function BackupViewer({ record, onClose }: { record: DeletedPropertyRecord; onClose: () => void }) {
  const [page, setPage] = useState(0);
  const [data, setData] = useState<Awaited<ReturnType<typeof adminPropertyBackup>> | null>(null);
  const [error, setError] = useState('');
  useEffect(() => {
    let active = true; setData(null); setError('');
    void adminPropertyBackup(record.id, page).then((result) => { if (active) setData(result); })
      .catch((failure: unknown) => { if (active) setError(failure instanceof Error ? failure.message : 'Unable to load backup.'); });
    return () => { active = false; };
  }, [record.id, page]);
  return <PropertyDialog title={`Historical backup: ${record.property_name}`} description="Private original and final database snapshots. Financial records retain their original IDs." onClose={onClose} footer={<>
    <button className={propertyDialogButton} disabled={page === 0 || !data} onClick={() => setPage(page - 1)}>Previous</button>
    <span>Page {page + 1}</span><button className={propertyDialogButton} disabled={!data || (page + 1) * 20 >= data.totalCount} onClick={() => setPage(page + 1)}>Next</button>
  </>}>
    {error ? <p role="alert">{error}</p> : !data ? <p role="status">Loading private backup...</p> : data.items.map((row) =>
      <details key={row.id} className="my-2 rounded-lg border p-3"><summary>{row.phase} · {row.table_name} · {row.id}</summary>
        <pre className="mt-2 max-h-80 overflow-auto whitespace-pre-wrap break-all text-xs">{JSON.stringify(row.row_data, null, 2)}</pre></details>)}
  </PropertyDialog>;
}
