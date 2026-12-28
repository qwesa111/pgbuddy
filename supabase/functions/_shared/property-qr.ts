import qrcode from 'npm:qrcode-generator@2.0.4';
import type { AuthContext } from './auth.ts';
import { approvedMediaUrl, createR2Clients, putApprovedObject } from './r2.ts';

type ServiceClient = AuthContext['serviceClient'];

const PNG_WIDTH = 1024;
const PNG_HEIGHT = 1024;
const QUIET_ZONE_MODULES = 4;

interface QrClaim {
  status: 'READY' | 'GENERATING' | 'CLAIMED';
  propertyId: string;
  token?: string;
  objectKey?: string;
  claimToken?: string;
  imageUrl?: string;
  onboardingUrl?: string;
  generatedAt?: string;
}

function canonicalAppBaseUrl(): string {
  const configured = Deno.env.get('APP_BASE_URL')?.trim();
  if (!configured) throw new Error('QR_APP_BASE_URL_MISSING');
  let base: URL;
  try { base = new URL(configured); } catch { throw new Error('QR_APP_BASE_URL_INVALID'); }
  if (base.username || base.password || base.search || base.hash || base.pathname !== '/') {
    throw new Error('QR_APP_BASE_URL_INVALID');
  }
  if (base.protocol !== 'https:') {
    throw new Error('QR_APP_BASE_URL_INVALID');
  }
  const host = base.hostname.toLowerCase();
  if (!host.includes('.') || host === 'localhost' || host.endsWith('.localhost')
    || host.endsWith('.local') || host.endsWith('.test') || host.endsWith('.invalid') || host.endsWith('.example')
    || /^(\d{1,3}\.){3}\d{1,3}$/.test(host) || host.includes(':')
    || /(^|\.)example\.(com|org|net)$/.test(host)
    || host.includes('placeholder') || host.includes('your-domain')) {
    throw new Error('QR_APP_BASE_URL_INVALID');
  }
  return base.origin;
}

function isCanonicalJoinUrl(value: unknown, token: string): value is string {
  if (typeof value !== 'string') return false;
  try {
    const url = new URL(value);
    return url.protocol === 'https:'
      && !url.username && !url.password
      && url.pathname === '/'
      && !url.search
      && url.hash === `#/join-pg/${token}`;
  } catch {
    return false;
  }
}

function crc32(bytes: Uint8Array): number {
  let crc = 0xffffffff;
  for (const byte of bytes) {
    crc ^= byte;
    for (let bit = 0; bit < 8; bit += 1) crc = (crc >>> 1) ^ (crc & 1 ? 0xedb88320 : 0);
  }
  return (crc ^ 0xffffffff) >>> 0;
}

function pngChunk(type: string, data: Uint8Array): Uint8Array {
  const typeBytes = new TextEncoder().encode(type);
  const payload = new Uint8Array(typeBytes.length + data.length);
  payload.set(typeBytes);
  payload.set(data, typeBytes.length);
  const chunk = new Uint8Array(12 + data.length);
  const view = new DataView(chunk.buffer);
  view.setUint32(0, data.length);
  chunk.set(payload, 4);
  view.setUint32(8 + data.length, crc32(payload));
  return chunk;
}

function encodePng(width: number, height: number, compressed: Uint8Array): Uint8Array {
  const signature = new Uint8Array([137, 80, 78, 71, 13, 10, 26, 10]);
  const header = new Uint8Array(13);
  const headerView = new DataView(header.buffer);
  headerView.setUint32(0, width);
  headerView.setUint32(4, height);
  header[8] = 8;
  header[9] = 2;
  const chunks = [
    signature,
    pngChunk('IHDR', header),
    pngChunk('IDAT', compressed),
    pngChunk('IEND', new Uint8Array()),
  ];
  const result = new Uint8Array(chunks.reduce((size, chunk) => size + chunk.length, 0));
  let offset = 0;
  for (const chunk of chunks) {
    result.set(chunk, offset);
    offset += chunk.length;
  }
  return result;
}

async function renderQrPng(text: string): Promise<Uint8Array> {
  const qr = qrcode(0, 'Q');
  qr.addData(text, 'Byte');
  qr.make();
  const moduleCount = qr.getModuleCount();
  const totalModules = moduleCount + QUIET_ZONE_MODULES * 2;
  const moduleSize = Math.floor(Math.min(PNG_WIDTH, PNG_HEIGHT) / totalModules);
  const renderedSize = totalModules * moduleSize;
  const offsetX = Math.floor((PNG_WIDTH - renderedSize) / 2);
  const offsetY = Math.floor((PNG_HEIGHT - renderedSize) / 2);
  const stride = PNG_WIDTH * 3 + 1;
  const scanlines = new Uint8Array(stride * PNG_HEIGHT);

  for (let y = 0; y < PNG_HEIGHT; y += 1) {
    const rowStart = y * stride;
    scanlines[rowStart] = 0;
    scanlines.fill(255, rowStart + 1, rowStart + stride);
    const moduleY = Math.floor((y - offsetY) / moduleSize) - QUIET_ZONE_MODULES;
    if (moduleY < 0 || moduleY >= moduleCount) continue;
    for (let moduleX = 0; moduleX < moduleCount; moduleX += 1) {
      if (!qr.isDark(moduleY, moduleX)) continue;
      const startX = offsetX + (moduleX + QUIET_ZONE_MODULES) * moduleSize;
      const endX = startX + moduleSize;
      scanlines.fill(0, rowStart + 1 + startX * 3, rowStart + 1 + endX * 3);
    }
  }

  const compressedStream = new Blob([scanlines]).stream().pipeThrough(new CompressionStream('deflate'));
  const compressed = new Uint8Array(await new Response(compressedStream).arrayBuffer());
  return encodePng(PNG_WIDTH, PNG_HEIGHT, compressed);
}

export async function generatePropertyQr(
  serviceClient: ServiceClient,
  propertyId: string,
): Promise<QrClaim> {
  const appBaseUrl = canonicalAppBaseUrl();
  const { data, error } = await serviceClient.rpc('service_reserve_property_qr_generation_v1', {
    p_property_id: propertyId,
    p_app_base_url: appBaseUrl,
  });
  if (error) throw new Error(`QR_RESERVATION_FAILED:${error.code ?? 'unknown'}`);
  const claim = data as QrClaim;
  if (claim.status !== 'CLAIMED') return claim;
  const token = claim.token;
  const objectKey = claim.objectKey;
  const claimToken = claim.claimToken;
  const onboardingUrl = claim.onboardingUrl;
  const expectedKey = typeof token === 'string'
    ? `properties/${propertyId}/qr/${token}.png`
    : '';
  if (claim.propertyId !== propertyId
    || !token || !/^[0-9a-f]{32}$/.test(token)
    || !objectKey || objectKey !== expectedKey
    || !claimToken || !/^[0-9a-f-]{36}$/i.test(claimToken)
    || !isCanonicalJoinUrl(onboardingUrl, token)) {
    throw new Error('QR_GENERATION_CLAIM_INVALID');
  }

  let uploadAttemptStarted = false;
  try {
    const r2 = createR2Clients();
    const png = await renderQrPng(onboardingUrl);
    const uploadSignal = AbortSignal.timeout(30_000);
    const { data: uploadClaim, error: uploadClaimError } = await serviceClient.rpc(
      'service_begin_property_qr_upload_v1',
      { p_property_id: propertyId, p_claim_token: claimToken },
    );
    if (uploadClaimError || !uploadClaim
      || uploadClaim.propertyId !== propertyId
      || uploadClaim.token !== token
      || uploadClaim.objectKey !== objectKey
      || uploadClaim.onboardingUrl !== onboardingUrl
      || uploadClaim.claimToken !== claimToken
      || typeof uploadClaim.claimExpiresAt !== 'string'
      || !Number.isFinite(Date.parse(uploadClaim.claimExpiresAt))
      || Date.parse(uploadClaim.claimExpiresAt) <= Date.now()
      || uploadSignal.aborted) {
      throw new Error(`QR_UPLOAD_CLAIM_FAILED:${uploadClaimError?.code ?? 'expired'}`);
    }
    uploadAttemptStarted = true;
    await putApprovedObject(
      r2.client,
      r2.config.approvedBucket,
      objectKey,
      png,
      'image/png',
      uploadSignal,
    );
    const imageUrl = approvedMediaUrl(r2.config.publicBaseUrl, objectKey);
    const { data: result, error: completionError } = await serviceClient.rpc(
      'service_complete_property_qr_generation_v1',
      {
        p_property_id: propertyId,
        p_claim_token: claimToken,
        p_image_url: imageUrl,
      },
    );
    if (completionError) throw new Error(`QR_COMPLETION_FAILED:${completionError.code ?? 'unknown'}`);
    return result as QrClaim;
  } catch (error) {
    const { error: failError } = await serviceClient.rpc('service_fail_property_qr_generation_v1', {
      p_property_id: propertyId,
      p_claim_token: claimToken,
      p_upload_started: uploadAttemptStarted,
    });
    if (failError) console.error('property QR failure state could not be saved', { code: failError.code });
    throw error;
  }
}
