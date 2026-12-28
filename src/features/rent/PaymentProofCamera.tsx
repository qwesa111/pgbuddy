import { useCallback, useEffect, useRef, useState } from 'react';
import { Camera, Check, RefreshCw, SwitchCamera, X } from 'lucide-react';

const MAX_PROOF_BYTES = 5 * 1024 * 1024;

function cameraErrorMessage(error: unknown): string {
  if (!window.isSecureContext) return 'Camera access requires HTTPS or localhost. Use Upload Image instead.';
  if (error instanceof DOMException) {
    if (error.name === 'NotAllowedError' || error.name === 'SecurityError') {
      return 'Camera permission was denied. Allow camera access or use Upload Image.';
    }
    if (error.name === 'NotFoundError' || error.name === 'DevicesNotFoundError') {
      return 'No camera was found. Use Upload Image instead.';
    }
    if (error.name === 'NotReadableError' || error.name === 'TrackStartError') {
      return 'The camera is already in use by another application. Close it or use Upload Image.';
    }
    if (error.name === 'OverconstrainedError') {
      return 'This camera cannot use the requested settings. Try switching cameras or use Upload Image.';
    }
  }
  return 'The camera could not be started. Check browser permissions or use Upload Image.';
}

async function jpegFile(canvas: HTMLCanvasElement, fileName: string): Promise<File> {
  let scale = Math.min(1, 1920 / Math.max(canvas.width, canvas.height));
  for (let attempt = 0; attempt < 8; attempt += 1) {
    const output = document.createElement('canvas');
    output.width = Math.max(1, Math.round(canvas.width * scale));
    output.height = Math.max(1, Math.round(canvas.height * scale));
    const context = output.getContext('2d');
    if (!context) throw new Error('The captured image could not be prepared.');
    context.drawImage(canvas, 0, 0, output.width, output.height);
    for (const quality of [0.9, 0.82, 0.74, 0.66]) {
      const blob = await new Promise<Blob | null>((resolve) => output.toBlob(resolve, 'image/jpeg', quality));
      if (!blob) throw new Error('The captured image could not be prepared.');
      if (blob.size <= MAX_PROOF_BYTES) {
        return new File([blob], fileName, { type: 'image/jpeg' });
      }
    }
    scale *= 0.8;
  }
  throw new Error('The captured image could not be compressed below 5 MB.');
}

export function PaymentProofCamera({ onCapture, onClose, title = 'Capture Payment Proof', fileName = 'payment-proof.jpg', instruction = 'Keep the receipt or transaction details inside the frame.', previewAlt = 'Captured payment proof preview' }: {
  onCapture: (file: File) => void;
  onClose: () => void;
  title?: string;
  fileName?: string;
  instruction?: string;
  previewAlt?: string;
}) {
  const videoRef = useRef<HTMLVideoElement>(null);
  const streamRef = useRef<MediaStream | null>(null);
  const [devices, setDevices] = useState<MediaDeviceInfo[]>([]);
  const [activeDeviceId, setActiveDeviceId] = useState('');
  const [requestedDeviceId, setRequestedDeviceId] = useState('');
  const [captured, setCaptured] = useState<File | null>(null);
  const [capturedUrl, setCapturedUrl] = useState('');
  const [ready, setReady] = useState(false);
  const [error, setError] = useState('');

  const stopStream = useCallback((updateReady = true) => {
    streamRef.current?.getTracks().forEach((track) => track.stop());
    streamRef.current = null;
    if (videoRef.current) videoRef.current.srcObject = null;
    if (updateReady) setReady(false);
  }, []);

  useEffect(() => {
    if (!captured) {
      setCapturedUrl('');
      return;
    }
    const url = URL.createObjectURL(captured);
    setCapturedUrl(url);
    return () => URL.revokeObjectURL(url);
  }, [captured]);

  useEffect(() => {
    let active = true;
    setReady(false);
    setError('');
    setDevices([]);
    if (!window.isSecureContext || !navigator.mediaDevices?.getUserMedia) {
      setError(!window.isSecureContext
        ? 'Camera access requires HTTPS or localhost. Use Upload Image instead.'
        : 'Live camera capture is not supported in this browser. Use Upload Image instead.');
      return () => { active = false; stopStream(false); };
    }

    const video: MediaTrackConstraints = {
      ...(requestedDeviceId
        ? { deviceId: { exact: requestedDeviceId } }
        : { facingMode: { ideal: 'environment' } }),
      width: { ideal: 1280 },
      height: { ideal: 720 },
    };
    void navigator.mediaDevices.getUserMedia({ video, audio: false }).then(async (stream) => {
      if (!active) {
        stream.getTracks().forEach((track) => track.stop());
        return;
      }
      streamRef.current = stream;
      const trackDeviceId = stream.getVideoTracks()[0]?.getSettings().deviceId || '';
      setActiveDeviceId(trackDeviceId);
      const cameras = (await navigator.mediaDevices.enumerateDevices()).filter((device) => device.kind === 'videoinput');
      if (!active) return;
      setDevices(cameras);
      if (videoRef.current) {
        videoRef.current.srcObject = stream;
        await videoRef.current.play();
        if (active) setReady(true);
      }
    }).catch((reason: unknown) => {
      if (active) {
        stopStream();
        setError(cameraErrorMessage(reason));
      }
    });

    return () => {
      active = false;
      stopStream(false);
    };
  }, [requestedDeviceId, stopStream]);

  const capture = async () => {
    const video = videoRef.current;
    if (!video || !video.videoWidth || !video.videoHeight) {
      setError('The camera is not ready. Wait for the preview and try again.');
      return;
    }
    try {
      const canvas = document.createElement('canvas');
      canvas.width = video.videoWidth;
      canvas.height = video.videoHeight;
      const context = canvas.getContext('2d');
      if (!context) throw new Error('The captured image could not be prepared.');
      context.drawImage(video, 0, 0, canvas.width, canvas.height);
      setCaptured(await jpegFile(canvas, fileName));
      setError('');
    } catch (reason) {
      setError(reason instanceof Error ? reason.message : 'The photo could not be captured.');
    }
  };

  const switchCamera = () => {
    if (devices.length < 2) return;
    const currentIndex = devices.findIndex((device) => device.deviceId === activeDeviceId);
    const next = devices[(currentIndex + 1 + devices.length) % devices.length];
    stopStream();
    setRequestedDeviceId(next.deviceId);
  };

  const usePhoto = () => {
    if (!captured) return;
    stopStream();
    onCapture(captured);
    onClose();
  };

  return (
    <div className="fixed inset-0 z-50 flex items-center justify-center bg-black/80 p-0 sm:p-4" role="dialog" aria-modal="true" aria-label={title}>
      <section className="flex h-full w-full max-w-3xl flex-col bg-[#0B1220] text-white sm:h-auto sm:max-h-[94vh] sm:overflow-hidden sm:rounded-3xl">
        <header className="flex items-center justify-between bg-white px-4 py-3 text-[#111827]">
          <div>
            <h2 className="font-semibold">{title}</h2>
            <p className="text-xs text-[#64748B]">{instruction}</p>
          </div>
          <button type="button" onClick={onClose} aria-label="Close camera" className="rounded-full p-2 hover:bg-slate-100"><X size={21} /></button>
        </header>
        <div className="relative flex min-h-0 flex-1 items-center justify-center overflow-hidden bg-black sm:min-h-[55vh]">
          {captured && capturedUrl ? (
            <img src={capturedUrl} alt={previewAlt} className="max-h-full max-w-full object-contain" />
          ) : (
            <>
              <video ref={videoRef} playsInline muted autoPlay className="h-full max-h-[72vh] w-full object-contain" />
              {ready && <div aria-hidden="true" className="pointer-events-none absolute inset-x-[8%] inset-y-[18%] rounded-2xl border-2 border-dashed border-white/80 shadow-[0_0_0_999px_rgba(0,0,0,0.12)]" />}
            </>
          )}
          {error && <p role="alert" className="absolute inset-x-4 bottom-4 rounded-xl bg-red-950/90 p-3 text-sm text-white">{error}</p>}
        </div>
        <footer className="flex items-center justify-between gap-3 bg-white px-4 py-4 text-[#111827]">
          <button type="button" onClick={onClose} className="min-h-12 rounded-xl border px-4 text-sm">Cancel</button>
          {captured ? (
            <>
              <button type="button" onClick={() => { setCaptured(null); setError(''); }} className="inline-flex min-h-12 items-center gap-2 rounded-xl border px-4 text-sm"><RefreshCw size={17} /> Retake</button>
              <button type="button" onClick={usePhoto} className="inline-flex min-h-12 items-center gap-2 rounded-xl bg-[#047857] px-5 text-sm font-semibold text-white"><Check size={18} /> Use Photo</button>
            </>
          ) : (
            <>
              {devices.length > 1
                ? <button type="button" onClick={switchCamera} className="inline-flex min-h-12 items-center gap-2 rounded-xl border px-3 text-sm"><SwitchCamera size={17} /> Switch Camera</button>
                : <span className="min-w-24" />}
              <button type="button" onClick={() => void capture()} disabled={!ready} aria-label="Capture photo" className="grid h-16 w-16 shrink-0 place-items-center rounded-full border-[5px] border-[#047857] bg-white text-[#047857] disabled:opacity-50"><Camera size={26} /></button>
              <span className="min-w-24 text-right text-xs text-[#64748B]">{ready ? 'Ready' : 'Starting camera…'}</span>
            </>
          )}
        </footer>
      </section>
    </div>
  );
}
