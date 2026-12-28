import { useLocation } from '../../context/LocationContext';
import React, { useCallback, useEffect, useState } from 'react';
import {
  deleteStoredLocationData,
  getLocationPrivacyState,
  listStoredLocationCheckins,
  setLocationCheckinStorageConsent,
} from './locationApi';
import type { StoredLocationCheckin } from './locationApi';

function displayTimestamp(value: string) {
  const date = new Date(value);
  return Number.isNaN(date.getTime())
    ? value
    : new Intl.DateTimeFormat('en-IN', {
      dateStyle: 'medium',
      timeStyle: 'short',
      timeZone: 'Asia/Kolkata',
    }).format(date);
}

export const LocationPrivacyControls: React.FC = () => {
  const loginLocation = useLocation();
  const [consented, setConsented] = useState(false);
  const [permissionStatus, setPermissionStatus] = useState('UNKNOWN');
  const [checkins, setCheckins] = useState<StoredLocationCheckin[]>([]);
  const [loading, setLoading] = useState(true);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const [notice, setNotice] = useState('');

  const load = useCallback(async () => {
    setLoading(true);
    setError('');
    try {
      const [preferences, records] = await Promise.all([
        getLocationPrivacyState(),
        listStoredLocationCheckins(),
      ]);
      setConsented(Boolean(preferences?.checkin_storage_consent_at));
      setPermissionStatus(preferences?.permission_status || 'UNKNOWN');
      setCheckins(records);
    } catch (reason) {
      setError(reason instanceof Error ? reason.message : 'Location privacy settings could not be loaded.');
    } finally {
      setLoading(false);
    }
  }, []);

  useEffect(() => {
    void load();
  }, [load]);

  const updateConsent = async (value: boolean) => {
    setBusy(true);
    setError('');
    setNotice('');
    try {
      const result = await setLocationCheckinStorageConsent(value);
      setConsented(result.consented);
      setNotice(value
        ? 'Location check-in storage consent is enabled. This does not enable background tracking.'
        : `Consent withdrawn. ${result.removed} stored check-in(s) were deleted.`);
      await load();
    } catch (reason) {
      setError(reason instanceof Error ? reason.message : 'Location consent could not be updated.');
    } finally {
      setBusy(false);
    }
  };

  const removeAll = async () => {
    if (!window.confirm('Delete stored location check-ins and saved location coordinates, and withdraw storage consent?')) return;
    setBusy(true);
    setError('');
    setNotice('');
    try {
      const result = await deleteStoredLocationData();
      setConsented(false);
      setNotice(`Stored location data deleted and storage consent withdrawn. ${result.removed} check-in(s) were removed.`);
      await load();
    } catch (reason) {
      setError(reason instanceof Error ? reason.message : 'Stored location data could not be deleted.');
    } finally {
      setBusy(false);
    }
  };

  return (
    <section className="rounded-2xl border border-[#E2E8F0] bg-white p-4 dark:border-[#374151] dark:bg-[#111827]">
      <h2 className="text-sm font-semibold">Location privacy</h2>
      <label className="mt-3 flex items-start gap-2 text-sm">
        <input type="checkbox" checked={loginLocation.loginLocationEnabled} onChange={e => void loginLocation.setLoginLocationConsent(e.target.checked)} className="mt-1 accent-emerald-700"/>
        <span>Include an approximate area in future login security history, visible to authorized administrators for up to 30 days. This does not enable tracking.</span>
      </label>
      {loginLocation.loginLocationNotice && <p role="status" className="mt-2 text-xs">{loginLocation.loginLocationNotice}</p>}
      <button type="button" onClick={loginLocation.openLocationPrompt} className="mt-2 min-h-10 text-sm font-semibold text-emerald-700">Change location choices</button>
      <p className="mt-1 text-xs text-[#64748B] dark:text-[#9CA3AF]">
        Nearby searches use your current location for that search. Permission alone never consents to storing check-in history.
      </p>
      {loading ? <p role="status" className="mt-3 text-sm">Loading location privacy settings…</p> : <>
        <p className="mt-3 text-xs">Device permission recorded: {permissionStatus.toLowerCase()}.</p>
        <label className="mt-3 flex items-start gap-2 text-sm">
          <input type="checkbox" checked={consented} disabled={busy}
            onChange={(event) => void updateConsent(event.target.checked)} className="mt-1 accent-[#047857]" />
          <span>Allow voluntary location check-ins to be stored for up to 24 hours. This is separate from nearby search and can be withdrawn at any time.</span>
        </label>
        <div className="mt-3 space-y-2">
          <h3 className="text-xs font-semibold">Stored check-ins ({checkins.length})</h3>
          {checkins.length ? <ul className="max-h-36 space-y-1 overflow-y-auto text-xs text-[#64748B]">
            {checkins.map((record) => <li key={record.id}>
              {displayTimestamp(record.captured_at)} · {record.source} · expires {displayTimestamp(record.expires_at)}
            </li>)}
          </ul> : <p className="text-xs text-[#64748B]">No unexpired location check-ins are stored.</p>}
        </div>
      </>}
      {error && <p role="alert" className="mt-3 text-sm text-red-700">{error}</p>}
      {notice && <p role="status" className="mt-3 text-sm text-emerald-700">{notice}</p>}
      <button type="button" disabled={busy} onClick={() => void removeAll()}
        className="mt-3 min-h-10 rounded-xl border border-red-300 px-3 text-sm font-semibold text-red-700 disabled:opacity-50">
        {busy ? 'Updating…' : 'Delete stored location data'}
      </button>
    </section>
  );
};
