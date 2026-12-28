import React, { useCallback, useEffect, useRef, useState } from 'react';
import { Copy, Download, ExternalLink, Printer, QrCode, Share2 } from 'lucide-react';
import { useAuth } from '../../auth/AuthContext';
import { PropertyDialog, propertyDialogButton } from './PropertyDialog';
import { getPropertyQrMetadata, getPublicPropertyQrMetadata, requestPropertyQrGeneration } from './propertyApi';
import type { PropertyQrGenerationResult, PropertyQrMetadata, PropertyQrStatus } from './propertyApi';
import { downloadQr, fetchQrFile, printQr, propertyQrImageUrl } from './propertyQrSharing';
import { publicAppUrl } from '../../lib/appUrl';

export function PropertyQrDialog({ propertyId, propertyName, propertyCode, propertyCategory, locality, city,
  initialStatus, canGenerate, role, onUpdated, onBack, onClose }: {
  propertyId: string; propertyName: string | null; propertyCode: string;
  propertyCategory?: string | null; locality?: string; city?: string;
  initialStatus?: PropertyQrStatus; canGenerate: boolean; role: 'owner' | 'admin' | 'tenant';
  onUpdated?: () => void; onBack?: () => void; onClose: () => void;
}) {
  const { profile } = useAuth();
  const [tenantLanguage, setTenantLanguage] = useState<string | null>(null);
  useEffect(() => {
    if (role !== 'tenant') return;
    const sync = () => {
      try { setTenantLanguage(localStorage.getItem('pgfinder-tenant-language')); } catch { setTenantLanguage(null); }
    };
    sync(); window.addEventListener('tenant-language', sync);
    return () => window.removeEventListener('tenant-language', sync);
  }, [role]);
  const language = role === 'tenant' && ['en', 'te', 'hi'].includes(tenantLanguage ?? '')
    ? tenantLanguage : profile?.preferred_language ?? 'en';
  const t = (en: string, te: string, hi: string) => language === 'te' ? te : language === 'hi' ? hi : en;
  const [metadata, setMetadata] = useState<PropertyQrMetadata | null>(null);
  const [loading, setLoading] = useState(true);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const [notice, setNotice] = useState('');
  const [file, setFile] = useState<File | null>(null);
  const [imageLoaded, setImageLoaded] = useState(false);
  const [imageFailed, setImageFailed] = useState(false);
  const repairInProgress = useRef(new Set<string>());
  const name = metadata?.propertyName || propertyName || 'PG';
  const canonicalJoinUrl = metadata?.token ? publicAppUrl(`/join-pg/${metadata.token}`) : '';
  const joinUrl = canonicalJoinUrl || metadata?.onboardingUrl || '';
  const needsCanonicalRefresh = Boolean(metadata?.status === 'READY' && canonicalJoinUrl
    && metadata.onboardingUrl !== canonicalJoinUrl);
  const status = metadata?.status ?? initialStatus ?? 'NOT_GENERATED';
  const ready = status === 'READY' && !!metadata?.imageUrl && !!joinUrl && !needsCanonicalRefresh;
  const invitation = `${t('Join this PG through PG Buddy.', 'PG Buddy ద్వారా ఈ PGలో చేరండి.', 'PG Buddy के माध्यम से इस PG से जुड़ें.')}\n\n${name}\n${joinUrl}`;
  const title = t('Permanent PG QR', 'శాశ్వత PG QR', 'स्थायी PG QR');
  const close = t('Close', 'మూసివేయి', 'बंद करें');
  const heading = t('Scan to Join Our PG', 'మా PGలో చేరడానికి స్కాన్ చేయండి', 'हमारे PG से जुड़ने के लिए स्कैन करें');
  const instructions = t('Open your phone camera, scan the QR and open the joining link.', 'ఫోన్ కెమెరాతో QR స్కాన్ చేసి చేరే లింక్ తెరవండి.', 'फोन कैमरे से QR स्कैन करें और जुड़ने का लिंक खोलें.');

  const loadMetadata = useCallback(async () => {
    setLoading(true); setError(''); setMetadata(null);
    try {
      let next = role === 'tenant'
        ? (await getPublicPropertyQrMetadata([propertyId], true))[0]
        : await getPropertyQrMetadata(propertyId, true);
      if (!next) throw new Error('This PG QR is currently unavailable.');
      const expectedJoinUrl = next.token ? publicAppUrl(`/join-pg/${next.token}`) : '';
      if (role !== 'tenant' && next.status === 'READY'
        && expectedJoinUrl && next.onboardingUrl !== expectedJoinUrl) {
        const repairKey = `${propertyId}:${expectedJoinUrl}`;
        setMetadata({ ...next, status: 'PENDING', imageUrl: null, onboardingUrl: expectedJoinUrl });
        if (repairInProgress.current.has(repairKey)) {
          setNotice(t('The permanent QR is being refreshed. Refresh shortly.', 'శాశ్వత QR నవీకరించబడుతోంది. కొద్దిసేపటికి రిఫ్రెష్ చేయండి.', 'स्थायी QR अपडेट हो रहा है. थोड़ी देर में रीफ़्रेश करें.'));
          return;
        }
        repairInProgress.current.add(repairKey);
        try {
          let result: PropertyQrGenerationResult;
          try {
            result = await requestPropertyQrGeneration(propertyId);
          } catch (reason) {
            try {
              setMetadata(await getPropertyQrMetadata(propertyId, true));
            } catch (metadataReason) {
              const generationMessage = reason instanceof Error ? reason.message : 'QR generation failed.';
              const metadataMessage = metadataReason instanceof Error ? metadataReason.message : 'Unknown metadata error.';
              throw new Error(`${generationMessage} Latest QR status could not be loaded: ${metadataMessage}`);
            }
            throw reason;
          }
          next = result.metadata;
          if (next.status !== 'READY') {
            setMetadata(next);
            setNotice(t('The permanent QR refresh is in progress. Refresh shortly.', 'శాశ్వత QR నవీకరణ జరుగుతోంది. కొద్దిసేపటికి రిఫ్రెష్ చేయండి.', 'स्थायी QR अपडेट जारी है. थोड़ी देर में रीफ़्रेश करें.'));
            return;
          }
          if (next.onboardingUrl !== expectedJoinUrl) {
            throw new Error('VITE_APP_URL and Supabase APP_BASE_URL do not match. Correct the origins, then refresh.');
          }
          if (!next.imageUrl) {
            throw new Error('The QR metadata is READY but has no image. Refresh and retry.');
          }
        } finally {
          repairInProgress.current.delete(repairKey);
        }
      }
      setMetadata(next);
    } catch (reason) {
      setError(reason instanceof Error ? reason.message : 'QR details could not be loaded.');
    } finally { setLoading(false); }
  }, [propertyId, role]);
  useEffect(() => { void loadMetadata(); }, [loadMetadata]);
  // Fetch only while the dialog is open. Preloading preserves the user gesture for native file sharing.
  useEffect(() => {
    let active = true;
    setFile(null); setImageLoaded(false); setImageFailed(false);
    if (metadata?.status === 'READY') void fetchQrFile(metadata).then((next) => {
      if (active) setFile(next);
    }).catch(() => { /* Image display may work without CORS; link sharing remains available. */ });
    return () => { active = false; };
  }, [metadata]);

  const generate = async () => {
    if (role !== 'admin' || !canGenerate || status === 'READY') return;
    setBusy(true); setError(''); setNotice('');
    try {
      const result = await requestPropertyQrGeneration(propertyId);
      setMetadata(result.metadata);
      onUpdated?.();
      if (result.metadata.status !== 'READY') setNotice(t('Generation is in progress. Refresh shortly.', 'QR తయారవుతోంది. కొద్దిసేపటికి రిఫ్రెష్ చేయండి.', 'QR बन रहा है. थोड़ी देर में रीफ़्रेश करें.'));
    } catch (reason) {
      const generationMessage = reason instanceof Error ? reason.message : 'QR generation failed.';
      try {
        setMetadata(await getPropertyQrMetadata(propertyId, true));
        setError(generationMessage);
      } catch (metadataReason) {
        const metadataMessage = metadataReason instanceof Error ? metadataReason.message : 'Unknown metadata error.';
        setError(`${generationMessage} Latest QR status could not be loaded: ${metadataMessage}`);
      }
    }
    finally { setBusy(false); }
  };
  const copyLink = async () => {
    setError('');
    try { await navigator.clipboard.writeText(joinUrl); setNotice(t('Joining link copied.', 'చేరే లింక్ కాపీ అయింది.', 'जुड़ने का लिंक कॉपी हुआ.')); }
    catch { setError(t('Copy failed. Select and copy the link below.', 'కాపీ కాలేదు. కింద లింక్ ఎంచుకుని కాపీ చేయండి.', 'कॉपी नहीं हुआ. नीचे लिंक चुनकर कॉपी करें.')); }
  };
  const shareLink = async () => {
    if (!navigator.share) { await copyLink(); return; }
    try { await navigator.share({ title: `${name} · PG Buddy`, text: invitation, url: joinUrl }); }
    catch (reason) {
      if (!(reason instanceof Error && reason.name === 'AbortError')) setError(t('Sharing unavailable. Use WhatsApp or Copy Link.', 'షేరింగ్ అందుబాటులో లేదు. WhatsApp లేదా కాపీ లింక్ వాడండి.', 'शेयर उपलब्ध नहीं. WhatsApp या कॉपी लिंक का उपयोग करें.'));
    }
  };
  const shareImage = async () => {
    setError(''); setNotice('');
    try {
      if (file && navigator.canShare?.({ files: [file] }) && navigator.share) {
        await navigator.share({ title: `${name} · PG Buddy`, text: invitation, files: [file] });
        return;
      }
    } catch (reason) {
      if (reason instanceof Error && reason.name === 'AbortError') return;
    }
    setNotice(t('Sharing the joining link. To attach the QR image, download the PNG and attach it yourself.', 'చేరే లింక్ షేర్ చేస్తున్నాం. QR చిత్రాన్ని PNGగా డౌన్‌లోడ్ చేసి జత చేయండి.', 'जुड़ने का लिंक शेयर होगा. QR चित्र के लिए PNG डाउनलोड करके संलग्न करें.'));
    await shareLink();
  };
  const download = async () => {
    if (!metadata) return;
    setBusy(true); setError('');
    try { const next = file ?? await fetchQrFile(metadata); setFile(next); downloadQr(next); }
    catch { setError(t('PNG download unavailable. Open the image to save it, or copy the joining link. R2 may need CORS configuration.', 'PNG డౌన్‌లోడ్ కాలేదు. చిత్రాన్ని తెరిచి సేవ్ చేయండి లేదా లింక్ కాపీ చేయండి. R2 CORS సెట్టింగులు అవసరం కావచ్చు.', 'PNG डाउनलोड नहीं हुआ. चित्र खोलकर सेव करें या लिंक कॉपी करें. R2 CORS सेटिंग आवश्यक हो सकती है.')); }
    finally { setBusy(false); }
  };
  const print = async () => {
    if (!metadata) return;
    setBusy(true); setError('');
    try { await printQr({ ...metadata, onboardingUrl: joinUrl }, name, heading, instructions); }
    catch { setError(t('Printing unavailable. Download the PNG to print it.', 'ప్రింట్ అందుబాటులో లేదు. PNG డౌన్‌లోడ్ చేసి ప్రింట్ చేయండి.', 'प्रिंट उपलब्ध नहीं. PNG डाउनलोड करके प्रिंट करें.')); }
    finally { setBusy(false); }
  };

  return <PropertyDialog title={title} description={`${propertyCode} · ${name}`} onClose={onClose} busy={busy}
    footer={<>
      {onBack && <button type="button" disabled={busy} onClick={onBack} className={propertyDialogButton}>{t('Choose another property', 'మరో ఆస్తిని ఎంచుకోండి', 'दूसरी संपत्ति चुनें')}</button>}
      <button type="button" disabled={busy} onClick={onClose} className={propertyDialogButton}>{close}</button>
    </>}>
    <div className="space-y-4">
      {loading && <div role="status" aria-label={t('Loading QR', 'QR లోడవుతోంది', 'QR लोड हो रहा है')} className="mx-auto h-72 max-w-full w-72 animate-pulse rounded-xl bg-slate-200 dark:bg-slate-700" />}
      {!loading && ready && <>
        <div className="rounded-xl border border-emerald-200 bg-white p-4 text-center text-slate-900">
          <p className="text-lg font-bold text-emerald-700">PG Buddy</p><p className="font-semibold">{name}</p>
          <p className="text-xs">{propertyCode}</p><p className="mt-1 text-sm">{[propertyCategory, locality, city].filter(Boolean).join(' · ')}</p>
          {!imageLoaded && !imageFailed && <div className="mx-auto my-3 h-64 max-w-full w-64 animate-pulse bg-slate-100" />}
          <img src={propertyQrImageUrl(metadata!)} alt={`${title}: ${name}`} onLoad={() => setImageLoaded(true)} onError={() => { setImageFailed(true); setError(t('QR image unavailable. You can still share the joining link.', 'QR చిత్రం అందుబాటులో లేదు. చేరే లింక్ షేర్ చేయవచ్చు.', 'QR चित्र उपलब्ध नहीं. जुड़ने का लिंक शेयर कर सकते हैं.')); }} className={`mx-auto my-3 h-auto max-w-full w-72 bg-white p-2 ${!imageLoaded ? 'hidden' : ''}`} />
          <p className="font-semibold">{heading}</p><p className="mt-1 text-xs text-emerald-700">{t('Ready', 'సిద్ధంగా ఉంది', 'तैयार')}</p>
        </div>
        {!metadata!.onboardingEligible && <p className="text-sm text-amber-700 dark:text-amber-300">{t('This permanent QR is preserved. The PG joining page is currently unavailable.', 'శాశ్వత QR భద్రంగా ఉంది. PG చేరే పేజీ ప్రస్తుతం అందుబాటులో లేదు.', 'स्थायी QR सुरक्षित है. PG जुड़ने का पेज अभी उपलब्ध नहीं है.')}</p>}
        <label className="block text-xs font-semibold">{t('Permanent joining link', 'శాశ్వత చేరే లింక్', 'स्थायी जुड़ने का लिंक')}
          <input readOnly value={joinUrl} onFocus={(event) => event.target.select()} className="mt-1 min-h-11 w-full min-w-0 rounded-lg border border-slate-300 bg-transparent px-3 text-sm dark:border-slate-600" />
        </label>
        <div className="flex flex-wrap gap-2">
          <button type="button" disabled={busy} onClick={() => void shareImage()} className={propertyDialogButton}><Share2 className="mr-2 inline size-4" />{t('Share QR', 'QR షేర్ చేయి', 'QR शेयर करें')}</button>
          <button type="button" disabled={busy} onClick={() => void shareLink()} className={propertyDialogButton}>{t('Share PG link', 'PG లింక్ షేర్ చేయి', 'PG लिंक शेयर करें')}</button>
          <button type="button" disabled={busy} onClick={() => void download()} className={propertyDialogButton}><Download className="mr-2 inline size-4" />{t('Download QR', 'QR డౌన్‌లోడ్', 'QR डाउनलोड')}</button>
          <button type="button" onClick={() => void copyLink()} className={propertyDialogButton}><Copy className="mr-2 inline size-4" />{t('Copy Link', 'లింక్ కాపీ', 'लिंक कॉपी')}</button>
          <button type="button" disabled={busy || !imageLoaded} onClick={() => void print()} className={propertyDialogButton}><Printer className="mr-2 inline size-4" />{t('Print QR', 'QR ప్రింట్', 'QR प्रिंट')}</button>
          <a href={`https://wa.me/?text=${encodeURIComponent(invitation)}`} target="_blank" rel="noreferrer" className={propertyDialogButton}>WhatsApp</a>
          <a href={propertyQrImageUrl(metadata!)} target="_blank" rel="noreferrer" className={propertyDialogButton}><ExternalLink className="mr-2 inline size-4" />{t('Open PNG', 'PNG తెరవండి', 'PNG खोलें')}</a>
        </div>
      </>}
      {!loading && !ready && <div className="rounded-xl border border-dashed p-5 text-center">
        <QrCode className="mx-auto size-8 text-emerald-700" />
        <p className="mt-2 font-semibold">{status === 'PENDING' ? t('Generating', 'తయారవుతోంది', 'बन रहा है') : status === 'FAILED' ? t('Failed', 'విఫలమైంది', 'विफल') : t('QR unavailable / not generated', 'QR అందుబాటులో లేదు / తయారు కాలేదు', 'QR उपलब्ध नहीं / नहीं बना')}</p>
        <p className="mt-2 text-sm text-slate-500">{needsCanonicalRefresh
          ? t('This permanent QR uses an outdated joining URL. Ask the property owner to refresh it before sharing.', 'ఈ శాశ్వత QR పాత చేరే లింక్‌ను ఉపయోగిస్తోంది. షేర్ చేయడానికి ముందు యజమానిని రిఫ్రెష్ చేయమని అడగండి.', 'यह स्थायी QR पुराना जुड़ने का लिंक इस्तेमाल करता है. साझा करने से पहले मालिक से रीफ़्रेश करने को कहें.')
          : t('An administrator can generate or retry the permanent QR after publication.', 'ప్రచురణ తర్వాత అడ్మినిస్ట్రేటర్ శాశ్వత QR తయారు చేయవచ్చు లేదా మళ్లీ ప్రయత్నించవచ్చు.', 'प्रकाशन के बाद एडमिन स्थायी QR बना सकता है या फिर कोशिश कर सकता है.')}</p>
        {role === 'admin' && canGenerate && status !== 'READY' && <button type="button" disabled={busy} onClick={() => void generate()} className="mt-4 min-h-11 rounded-lg bg-emerald-700 px-4 font-semibold text-white disabled:opacity-50">{busy ? t('Generating…', 'తయారవుతోంది…', 'बन रहा है…') : status === 'FAILED' || status === 'PENDING' ? t('Retry QR', 'QR మళ్లీ ప్రయత్నించు', 'QR पुनः प्रयास') : t('Generate QR', 'QR తయారు చేయి', 'QR बनाएं')}</button>}
      </div>}
      {error && <p role="alert" className="rounded-lg bg-red-50 p-3 text-sm text-red-700 dark:bg-red-950/30 dark:text-red-300">{error}</p>}
      {(error || status === 'PENDING') && <button type="button" disabled={busy || loading} onClick={() => void loadMetadata()} className={propertyDialogButton}>{t('Refresh', 'రిఫ్రెష్', 'रीफ़्रेश')}</button>}
      {notice && <p role="status" className="text-sm text-emerald-700 dark:text-emerald-300">{notice}</p>}
    </div>
  </PropertyDialog>;
}
