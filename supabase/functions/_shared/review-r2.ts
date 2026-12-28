import { createR2Clients, type R2Config } from './r2.ts';

const REVIEW_BUCKET = 'pgbuddy-review-private';

export function createReviewR2Clients() {
  const accountId = Deno.env.get('R2_ACCOUNT_ID')?.trim() ?? '';
  const region = Deno.env.get('R2_REGION')?.trim() ?? '';
  const endpointValue = Deno.env.get('R2_ENDPOINT')?.trim() ?? '';
  const approvedBucket = Deno.env.get('R2_APPROVED_BUCKET_NAME')?.trim() ?? '';
  const bucketName = Deno.env.get('R2_REVIEW_BUCKET_NAME')?.trim() ?? '';
  const accessKeyId = Deno.env.get('R2_REVIEW_ACCESS_KEY_ID')?.trim() ?? '';
  const secretAccessKey = Deno.env.get('R2_REVIEW_SECRET_ACCESS_KEY') ?? '';
  let endpoint: URL;
  try {
    endpoint = new URL(endpointValue);
  } catch {
    throw new Error('REVIEW_R2_CONFIGURATION_INVALID');
  }
  if (!accountId || !region || endpoint.protocol !== 'https:' || !['', '/'].includes(endpoint.pathname)
    || !approvedBucket || bucketName !== REVIEW_BUCKET || !accessKeyId || !secretAccessKey
    || bucketName === approvedBucket || bucketName === (Deno.env.get('R2_BUCKET_NAME') ?? '').trim()) {
    throw new Error('REVIEW_R2_CONFIGURATION_INVALID');
  }
  const config: R2Config = {
    accountId,
    stagingBucket: bucketName,
    approvedBucket,
    region,
    endpoint: endpoint.origin,
    publicBaseUrl: '',
    accessKeyId,
    secretAccessKey,
  };
  return createR2Clients(config);
}
