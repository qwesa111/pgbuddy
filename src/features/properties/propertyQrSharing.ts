import type { PropertyQrMetadata } from './propertyApi';

export const qrFilename = (code: string) => `PG-Buddy-${code.replace(/[^a-zA-Z0-9-]/g, '-')}-QR.png`;

export function propertyQrImageUrl(metadata: PropertyQrMetadata): string {
  if (!metadata.imageUrl) return '';
  const url = new URL(metadata.imageUrl);
  if (metadata.generatedAt) url.searchParams.set('v', metadata.generatedAt);
  return url.toString();
}

export async function fetchQrFile(metadata: PropertyQrMetadata): Promise<File> {
  if (!metadata.imageUrl) throw new Error('QR image unavailable');
  const controller = new AbortController();
  const timeout = window.setTimeout(() => controller.abort(), 15000);
  try {
    const response = await fetch(propertyQrImageUrl(metadata), { credentials: 'omit', signal: controller.signal });
    if (!response.ok) throw new Error('QR image unavailable');
    const blob = await response.blob();
    if (blob.type.split(';')[0] !== 'image/png') throw new Error('Expected a PNG image');
    return new File([blob], qrFilename(metadata.propertyCode), { type: 'image/png' });
  } finally { window.clearTimeout(timeout); }
}

export function downloadQr(file: File): void {
  const url = URL.createObjectURL(file);
  const anchor = document.createElement('a');
  anchor.href = url;
  anchor.download = file.name;
  document.body.append(anchor);
  anchor.click();
  anchor.remove();
  window.setTimeout(() => URL.revokeObjectURL(url), 10000);
}

/** A separate document keeps native modal/top-layer and dashboard styles out of print. */
export async function printQr(metadata: PropertyQrMetadata, name: string, heading: string, instructions: string): Promise<void> {
  const frame = document.createElement('iframe');
  frame.title = 'PG Buddy QR print';
  frame.setAttribute('aria-hidden', 'true');
  frame.style.cssText = 'position:fixed;width:1px;height:1px;bottom:0;left:-10000px;border:0';
  document.body.append(frame);
  const doc = frame.contentDocument;
  const target = frame.contentWindow;
  if (!doc || !target) { frame.remove(); throw new Error('Print unavailable'); }
  const cleanup = () => frame.remove();
  try {
    const style = doc.createElement('style');
    style.textContent = '@page{size:A4;margin:20mm}body{font-family:Arial,sans-serif;text-align:center;background:white;color:black;margin:0;padding:15mm 0}h1{color:#047857}img{display:block;width:140mm;height:140mm;max-width:100%;object-fit:contain;margin:8mm auto}p{overflow-wrap:anywhere;line-height:1.5}';
    doc.head.append(style);
    for (const [tag, text] of [['h1', 'PG Buddy'], ['h2', name], ['p', metadata.propertyCode], ['h2', heading]]) {
      const element = doc.createElement(tag);
      element.textContent = text;
      doc.body.append(element);
    }
    const img = doc.createElement('img');
    img.alt = heading;
    doc.body.append(img);
    const loaded = new Promise<void>((resolve, reject) => {
      const timeout = window.setTimeout(() => reject(new Error('Print image timed out')), 15000);
      img.onload = () => { window.clearTimeout(timeout); resolve(); };
      img.onerror = () => { window.clearTimeout(timeout); reject(new Error('Print image unavailable')); };
    });
    img.src = propertyQrImageUrl(metadata);
    for (const text of [instructions, metadata.onboardingUrl ?? '']) {
      const paragraph = doc.createElement('p'); paragraph.textContent = text; doc.body.append(paragraph);
    }
    await loaded;
    target.addEventListener('afterprint', cleanup, { once: true });
    target.focus();
    target.print();
    window.setTimeout(cleanup, 120000);
  } catch (error) { cleanup(); throw error; }
}
