import React, { useEffect, useState } from 'react';
import { useParams } from 'react-router-dom';
import { QrCode } from 'lucide-react';
import { resolvePublicPropertyQr } from '../../features/properties/propertyApi';
import type { PublicPropertyQrResolution } from '../../features/properties/propertyApi';

export const PropertyQrLandingPage: React.FC = () => {
  const { token = '' } = useParams<{ token: string }>();
  const [result, setResult] = useState<PublicPropertyQrResolution | null>(null);
  const [error, setError] = useState('');
  const [loading, setLoading] = useState(true);

  useEffect(() => {
    let active = true;
    setLoading(true);
    setError('');
    void resolvePublicPropertyQr(token)
      .then((resolution) => { if (active) setResult(resolution); })
      .catch((reason: unknown) => {
        if (active) setError(reason instanceof Error ? reason.message : 'The QR landing page could not be loaded.');
      })
      .finally(() => { if (active) setLoading(false); });
    return () => { active = false; };
  }, [token]);

  return (
    <main className="flex min-h-screen items-center justify-center bg-[#F8FAFC] px-4 py-10 text-[#111827] dark:bg-[#0B1220] dark:text-[#F9FAFB]">
      <section className="w-full max-w-lg rounded-2xl border border-[#E2E8F0] bg-white p-6 text-center shadow-sm dark:border-[#374151] dark:bg-[#111827] sm:p-8">
        <div className="mx-auto grid size-14 place-items-center rounded-2xl bg-emerald-50 text-emerald-700 dark:bg-emerald-950/40 dark:text-emerald-300"><QrCode className="size-7" /></div>
        <p className="mt-4 text-xs font-bold uppercase tracking-widest text-emerald-700 dark:text-emerald-300">PG Buddy</p>
        {loading ? <p role="status" className="mt-4 text-sm text-slate-500">Checking this property QR…</p> : error ? (
          <div role="alert" className="mt-4 text-sm text-red-700 dark:text-red-300">{error}</div>
        ) : result?.available ? <>
          <h1 className="mt-3 text-2xl font-bold">{result.propertyName}</h1>
          <p className="mt-2 text-sm text-slate-500">{[result.locality, result.city].filter(Boolean).join(', ')}</p>
          <p className="mt-5 rounded-xl bg-emerald-50 p-4 text-sm font-medium text-emerald-900 dark:bg-emerald-950/30 dark:text-emerald-200">
            Tenant onboarding is coming soon. This permanent property QR identity is active.
          </p>
          <p className="mt-3 text-xs text-slate-500">Property code: {result.propertyCode}</p>
        </> : <>
          <h1 className="mt-3 text-2xl font-bold">Property QR unavailable</h1>
          <p className="mt-2 text-sm text-slate-500">This property is not currently accepting visits from its QR landing page.</p>
        </>}
      </section>
    </main>
  );
};
