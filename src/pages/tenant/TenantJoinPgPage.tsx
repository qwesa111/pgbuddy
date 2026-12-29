import { BrowserMultiFormatReader, type IScannerControls } from '@zxing/browser';
import { ArrowRight, Camera, QrCode, Search } from 'lucide-react';
import { type FormEvent, useCallback, useEffect, useRef, useState } from 'react';
import { useNavigate } from 'react-router-dom';
import {
  getPublicPropertyQrMetadata,
  listPublicProperties,
  resolvePublicPropertyQr,
} from '../../features/properties/propertyApi';
import './TenantJoinPgPage.css';

type JoinMethod = 'scan' | 'code';

function tokenFromQr(value: string): string | null {
  const raw = value.trim();
  if (/^[0-9a-f]{32}$/i.test(raw)) return raw.toLowerCase();
  let route = raw;
  try {
    const url = new URL(raw);
    route = url.hash || url.pathname;
  } catch {
    // QR payloads can be hash routes rather than absolute URLs.
  }
  return /(?:^|#|\/)join-pg\/([0-9a-f]{32})\/?$/i.exec(route)?.[1]?.toLowerCase() ?? null;
}

function cameraErrorMessage(error: unknown): string {
  if (error instanceof DOMException) {
    if (error.name === 'NotAllowedError' || error.name === 'PermissionDeniedError') {
      return 'Camera permission was denied. Allow camera access in your browser or device settings and try again.';
    }
    if (error.name === 'NotFoundError' || error.name === 'DevicesNotFoundError') {
      return 'No camera is available on this device.';
    }
    if (error.name === 'NotReadableError' || error.name === 'TrackStartError') {
      return 'The camera is currently unavailable. Close other apps using it and try again.';
    }
  }
  return error instanceof Error ? error.message : 'The camera could not be started. Check camera permissions and try again.';
}

export function TenantJoinPgPage() {
  const navigate = useNavigate();
  const videoRef = useRef<HTMLVideoElement>(null);
  const controlsRef = useRef<IScannerControls | null>(null);
  const scanHandledRef = useRef(false);
  const [method, setMethod] = useState<JoinMethod>('scan');
  const [cameraError, setCameraError] = useState('');
  const [validationError, setValidationError] = useState('');
  const [propertyCode, setPropertyCode] = useState('');
  const [lookingUp, setLookingUp] = useState(false);
  const [validating, setValidating] = useState(false);
  const [cameraAttempt, setCameraAttempt] = useState(0);

  const continueToOnboarding = useCallback(async (token: string) => {
    setValidating(true);
    setValidationError('');
    try {
      const property = await resolvePublicPropertyQr(token);
      if (!property.available) throw new Error('This PG is unavailable for joining. Check the code with the property owner.');
      navigate(`/join-pg/${token}`);
    } catch (error) {
      setValidationError(error instanceof Error ? error.message : 'The PG joining link could not be validated.');
    } finally {
      setValidating(false);
    }
  }, [navigate]);

  useEffect(() => {
    if (method !== 'scan') return;
    let active = true;
    scanHandledRef.current = false;
    setCameraError('');
    setValidationError('');

    const video = videoRef.current;
    if (!video || !navigator.mediaDevices?.getUserMedia) {
      setCameraError('Camera access is unavailable. Use a supported browser or enter the PG code manually.');
      return;
    }

    const reader = new BrowserMultiFormatReader();
    void reader.decodeFromConstraints(
      { audio: false, video: { facingMode: { ideal: 'environment' } } },
      video,
      (result, _error, controls) => {
        if (!active || !result || scanHandledRef.current) return;
        scanHandledRef.current = true;
        controls.stop();
        controlsRef.current = null;
        const token = tokenFromQr(result.getText());
        if (!token) {
          setValidationError('This is not a valid PGBuddy property QR code.');
          return;
        }
        void continueToOnboarding(token);
      },
    ).then((controls) => {
      if (!active || scanHandledRef.current) controls.stop();
      else controlsRef.current = controls;
    }).catch((error: unknown) => {
      if (active) setCameraError(cameraErrorMessage(error));
    });

    return () => {
      active = false;
      controlsRef.current?.stop();
      controlsRef.current = null;
      const stream = video.srcObject;
      if (stream instanceof MediaStream) stream.getTracks().forEach((track) => track.stop());
      video.srcObject = null;
    };
  }, [cameraAttempt, continueToOnboarding, method]);

  const findProperty = async (event: FormEvent<HTMLFormElement>) => {
    event.preventDefault();
    const code = propertyCode.trim().toUpperCase();
    if (!code || lookingUp) return;
    setPropertyCode(code);
    setLookingUp(true);
    setValidationError('');
    try {
      const result = await listPublicProperties({ limit: 50, offset: 0, search: code });
      const match = result.items.find((property) => property.propertyCode.toUpperCase() === code);
      if (!match) throw new Error('No available PG was found for that property code.');
      const [metadata] = await getPublicPropertyQrMetadata([match.id], true);
      if (!metadata?.onboardingEligible || metadata.status !== 'READY' || !metadata.token) {
        throw new Error('This PG is unavailable for joining. Check the code with the property owner.');
      }
      const property = await resolvePublicPropertyQr(metadata.token);
      if (!property.available) throw new Error('This PG is unavailable for joining. Check the code with the property owner.');
      navigate(`/join-pg/${metadata.token}`);
    } catch (error) {
      setValidationError(error instanceof Error ? error.message : 'The property code could not be validated.');
    } finally {
      setLookingUp(false);
    }
  };

  return (
    <section className="tenant-join-pg tenant-stack">
      <div className="tenant-join-tabs" role="tablist" aria-label="Join a PG method">
        <button
          type="button"
          role="tab"
          aria-selected={method === 'scan'}
          onClick={() => setMethod('scan')}
          className={method === 'scan' ? 'tenant-join-tab active' : 'tenant-join-tab'}
        >
          <QrCode size={18} /> Scan QR
        </button>
        <button
          type="button"
          role="tab"
          aria-selected={method === 'code'}
          onClick={() => setMethod('code')}
          className={method === 'code' ? 'tenant-join-tab active' : 'tenant-join-tab'}
        >
          <Search size={18} /> Enter PG Code
        </button>
      </div>

      {method === 'scan' ? (
        <section className="tenant-panel tenant-join-scan-panel">
          <div className="tenant-join-scan-frame">
            <video ref={videoRef} autoPlay muted playsInline aria-label="PG QR camera preview" />
            <div className="tenant-join-scan-guide" aria-hidden="true"><span /></div>
            <div className="tenant-join-scan-caption"><Camera size={17} /> Point the camera at a PGBuddy PG QR code</div>
          </div>
          {cameraError && <p className="tenant-join-error" role="alert">{cameraError}</p>}
          {validationError && <p className="tenant-join-error" role="alert">{validationError}</p>}
          {validating && <p className="tenant-muted" role="status">Validating PG QR code...</p>}
          {(cameraError || validationError) && (
            <button type="button" className="tenant-primary" onClick={() => {
              setCameraError('');
              setValidationError('');
              setCameraAttempt((attempt) => attempt + 1);
            }}>
              Scan again
            </button>
          )}
        </section>
      ) : (
        <form className="tenant-panel tenant-stack tenant-join-code-form" onSubmit={(event) => void findProperty(event)}>
          <label className="tenant-field">
            Property code
            <input
              autoComplete="off"
              autoCapitalize="characters"
              placeholder="PG-YYYY-XXXXXX"
              value={propertyCode}
              onChange={(event) => setPropertyCode(event.target.value.trim().toUpperCase())}
            />
          </label>
          {validationError && <p className="tenant-join-error" role="alert">{validationError}</p>}
          <button className="tenant-primary" type="submit" disabled={lookingUp || !propertyCode.trim()}>
            {lookingUp ? 'Finding PG...' : <>Find PG <ArrowRight size={17} /></>}
          </button>
        </form>
      )}
    </section>
  );
}
