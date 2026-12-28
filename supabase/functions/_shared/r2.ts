import {
  CopyObjectCommand,
  DeleteObjectCommand,
  GetObjectCommand,
  HeadObjectCommand,
  PutObjectCommand,
  S3Client,
} from 'npm:@aws-sdk/client-s3@3.1189.0';
import { getSignedUrl } from 'npm:@aws-sdk/s3-request-presigner@3.1189.0';

export interface R2Config {
  accountId: string;
  stagingBucket: string;
  approvedBucket: string;
  region: string;
  endpoint: string;
  publicBaseUrl: string;
  accessKeyId: string;
  secretAccessKey: string;
}

export interface R2Clients {
  config: R2Config;
  client: S3Client;
}

export function getR2Config(): R2Config {
  const config: R2Config = {
    accountId: Deno.env.get('R2_ACCOUNT_ID') ?? '',
    stagingBucket: Deno.env.get('R2_BUCKET_NAME') ?? '',
    approvedBucket: Deno.env.get('R2_APPROVED_BUCKET_NAME') ?? '',
    region: Deno.env.get('R2_REGION') ?? '',
    endpoint: Deno.env.get('R2_ENDPOINT') ?? '',
    publicBaseUrl: Deno.env.get('R2_PUBLIC_BASE_URL') ?? '',
    accessKeyId: Deno.env.get('R2_ACCESS_KEY_ID') ?? '',
    secretAccessKey: Deno.env.get('R2_SECRET_ACCESS_KEY') ?? '',
  };
  if (Object.values(config).some((value) => !value.trim())) {
    throw new Error('R2_CONFIGURATION_MISSING');
  }
  if (config.stagingBucket === config.approvedBucket) {
    throw new Error('R2_BUCKETS_MUST_BE_SEPARATE');
  }

  let endpoint: URL;
  let publicBaseUrl: URL;
  try {
    endpoint = new URL(config.endpoint);
    publicBaseUrl = new URL(config.publicBaseUrl);
  } catch {
    throw new Error('R2_CONFIGURATION_INVALID');
  }
  if (endpoint.protocol !== 'https:' || !['', '/'].includes(endpoint.pathname)) {
    throw new Error('R2_CONFIGURATION_INVALID');
  }
  if (publicBaseUrl.protocol !== 'https:') {
    throw new Error('R2_CONFIGURATION_INVALID');
  }
  return { ...config, endpoint: endpoint.origin, publicBaseUrl: publicBaseUrl.toString().replace(/\/+$/, '') };
}

export function createR2Clients(config = getR2Config()): R2Clients {
  return {
    config,
    client: new S3Client({
      endpoint: config.endpoint,
      region: config.region,
      forcePathStyle: true,
      credentials: {
        accessKeyId: config.accessKeyId,
        secretAccessKey: config.secretAccessKey,
      },
      requestChecksumCalculation: 'WHEN_REQUIRED',
      responseChecksumValidation: 'WHEN_REQUIRED',
    }),
  };
}

export async function createUploadUrl(
  client: S3Client,
  bucket: string,
  objectKey: string,
  contentType: string,
): Promise<string> {
  return getSignedUrl(client, new PutObjectCommand({
    Bucket: bucket,
    Key: objectKey,
    ContentType: contentType,
  }), { expiresIn: 300 });
}

export async function createReadUrl(
  client: S3Client,
  bucket: string,
  objectKey: string,
): Promise<string> {
  return getSignedUrl(client, new GetObjectCommand({ Bucket: bucket, Key: objectKey }), { expiresIn: 300 });
}

export async function objectExists(
  client: S3Client,
  bucket: string,
  objectKey: string,
): Promise<{ size: number; contentType: string | null }> {
  const result = await client.send(new HeadObjectCommand({ Bucket: bucket, Key: objectKey }));
  return {
    size: result.ContentLength ?? 0,
    contentType: result.ContentType ?? null,
  };
}

export async function readObject(
  client: S3Client,
  bucket: string,
  objectKey: string,
): Promise<Uint8Array> {
  const result = await client.send(new GetObjectCommand({ Bucket: bucket, Key: objectKey }));
  if (!result.Body) throw new Error('R2_OBJECT_BODY_MISSING');
  return result.Body.transformToByteArray();
}

export async function copyApprovedObject(
  client: S3Client,
  stagingBucket: string,
  approvedBucket: string,
  objectKey: string,
  contentType: string,
): Promise<void> {
  const encodedSource = `${stagingBucket}/${objectKey.split('/').map(encodeURIComponent).join('/')}`;
  await client.send(new CopyObjectCommand({
    Bucket: approvedBucket,
    Key: objectKey,
    CopySource: encodedSource,
    ContentType: contentType,
    CacheControl: 'public, max-age=31536000, immutable',
    MetadataDirective: 'REPLACE',
  }));
}

export async function putApprovedObject(
  client: S3Client,
  approvedBucket: string,
  objectKey: string,
  bytes: Uint8Array,
  contentType: string,
  abortSignal?: AbortSignal,
): Promise<void> {
  const command = new PutObjectCommand({
    Bucket: approvedBucket,
    Key: objectKey,
    Body: bytes,
    ContentType: contentType,
    CacheControl: 'public, max-age=31536000, immutable',
  });
  await client.send(command, abortSignal ? { abortSignal } : undefined);
}

export async function finalizeStagingObject(
  client: S3Client,
  bucket: string,
  uploadObjectKey: string,
  finalizedObjectKey: string,
  contentType: string,
): Promise<void> {
  const encodedSource = `${bucket}/${uploadObjectKey.split('/').map(encodeURIComponent).join('/')}`;
  await client.send(new CopyObjectCommand({
    Bucket: bucket,
    Key: finalizedObjectKey,
    CopySource: encodedSource,
    ContentType: contentType,
    CacheControl: 'private, no-store',
    MetadataDirective: 'REPLACE',
  }));
}

export async function deleteObject(client: S3Client, bucket: string, objectKey: string): Promise<void> {
  await client.send(new DeleteObjectCommand({ Bucket: bucket, Key: objectKey }));
}

export function isMissingObjectError(error: unknown): boolean {
  if (!error || typeof error !== 'object') return false;
  const candidate = error as {
    name?: unknown;
    Code?: unknown;
    code?: unknown;
    $metadata?: { httpStatusCode?: unknown };
  };
  return candidate.$metadata?.httpStatusCode === 404
    || ['NoSuchKey', 'NotFound', 'NoSuchObject'].includes(String(candidate.name ?? candidate.Code ?? candidate.code ?? ''));
}

export function summarizeR2Error(error: unknown): {
  name: string;
  statusCode: number | null;
  requestId: string | null;
} {
  if (!error || typeof error !== 'object') {
    return { name: 'UnknownError', statusCode: null, requestId: null };
  }
  const candidate = error as {
    name?: unknown;
    $metadata?: { httpStatusCode?: unknown; requestId?: unknown; extendedRequestId?: unknown };
  };
  return {
    name: typeof candidate.name === 'string' ? candidate.name : 'UnknownError',
    statusCode: typeof candidate.$metadata?.httpStatusCode === 'number' ? candidate.$metadata.httpStatusCode : null,
    requestId: typeof candidate.$metadata?.requestId === 'string'
      ? candidate.$metadata.requestId
      : typeof candidate.$metadata?.extendedRequestId === 'string'
        ? candidate.$metadata.extendedRequestId
        : null,
  };
}

export function approvedMediaUrl(baseUrl: string, objectKey: string): string {
  return `${baseUrl}/${objectKey.split('/').map(encodeURIComponent).join('/')}`;
}

export function detectImage(bytes: Uint8Array): { contentType: string; width: number; height: number } | null {
  if (bytes.length >= 24
    && bytes[0] === 0x89 && bytes[1] === 0x50 && bytes[2] === 0x4e && bytes[3] === 0x47
    && bytes[4] === 0x0d && bytes[5] === 0x0a && bytes[6] === 0x1a && bytes[7] === 0x0a) {
    const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
    return {
      contentType: 'image/png',
      width: view.getUint32(16),
      height: view.getUint32(20),
    };
  }
  if (bytes.length >= 30 && ascii(bytes, 0, 4) === 'RIFF' && ascii(bytes, 8, 4) === 'WEBP') {
    const chunk = ascii(bytes, 12, 4);
    if (chunk === 'VP8X') {
      return {
        contentType: 'image/webp',
        width: 1 + readUint24LE(bytes, 24),
        height: 1 + readUint24LE(bytes, 27),
      };
    }
    if (chunk === 'VP8L' && bytes[20] === 0x2f) {
      const b1 = bytes[21];
      const b2 = bytes[22];
      const b3 = bytes[23];
      const b4 = bytes[24];
      return {
        contentType: 'image/webp',
        width: 1 + (((b2 & 0x3f) << 8) | b1),
        height: 1 + (((b4 & 0x0f) << 10) | (b3 << 2) | ((b2 & 0xc0) >> 6)),
      };
    }
    if (chunk === 'VP8 ' && bytes.length >= 30) {
      return {
        contentType: 'image/webp',
        width: new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength).getUint16(26, true) & 0x3fff,
        height: new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength).getUint16(28, true) & 0x3fff,
      };
    }
  }
  if (bytes.length >= 4 && bytes[0] === 0xff && bytes[1] === 0xd8) {
    const dimensions = jpegDimensions(bytes);
    if (!dimensions) return null;
    return { contentType: 'image/jpeg', ...dimensions };
  }
  return null;
}

function ascii(bytes: Uint8Array, offset: number, length: number): string {
  return String.fromCharCode(...bytes.slice(offset, offset + length));
}

function readUint24LE(bytes: Uint8Array, offset: number): number {
  return bytes[offset] | (bytes[offset + 1] << 8) | (bytes[offset + 2] << 16);
}

function jpegDimensions(bytes: Uint8Array): { width: number; height: number } | null {
  let offset = 2;
  while (offset + 9 < bytes.length) {
    if (bytes[offset] !== 0xff) return null;
    const marker = bytes[offset + 1];
    offset += 2;
    if (marker === 0xd8 || marker === 0xd9 || marker === 0x01 || (marker >= 0xd0 && marker <= 0xd7)) continue;
    if (offset + 2 > bytes.length) return null;
    const segmentLength = (bytes[offset] << 8) | bytes[offset + 1];
    if (segmentLength < 2 || offset + segmentLength > bytes.length) return null;
    if ([0xc0, 0xc1, 0xc2, 0xc3, 0xc5, 0xc6, 0xc7, 0xc9, 0xca, 0xcb, 0xcd, 0xce, 0xcf].includes(marker)) {
      return {
        height: (bytes[offset + 3] << 8) | bytes[offset + 4],
        width: (bytes[offset + 5] << 8) | bytes[offset + 6],
      };
    }
    offset += segmentLength;
  }
  return null;
}
