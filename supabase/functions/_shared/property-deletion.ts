export const PROPERTY_UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
export function isRecord(value: unknown): value is Record<string, unknown> {
  return value !== null && typeof value === 'object' && !Array.isArray(value);
}

/** Only validate a server RPC manifest here, never client-provided keys. */
export function validateDeletionManifest(value: unknown, propertyId: string, staging: string, approved: string) {
  if (!PROPERTY_UUID.test(propertyId) || !staging || !approved || staging === approved || !Array.isArray(value)) {
    throw new Error('Invalid property media manifest or bucket configuration');
  }
  const objects = new Map<string, { bucket: string; key: string }>();
  for (const entry of value) {
    if (!isRecord(entry) || typeof entry.photoId !== 'string' || !PROPERTY_UUID.test(entry.photoId)
      || typeof entry.objectKey !== 'string' || !['STAGING', 'APPROVED'].includes(String(entry.storage))) {
      throw new Error('Invalid property media manifest entry');
    }
    const bucket = entry.storage === 'STAGING' ? staging : approved;
    if (entry.storage === 'STAGING' ? entry.bucketName !== staging : entry.bucketName !== null) {
      throw new Error('Property media bucket does not match configured storage');
    }
    const final = `(?:final/)?${entry.photoId}\\.(?:jpg|jpeg|png|webp)`;
    const upload = `uploads/${entry.photoId}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\\.(?:jpg|jpeg|png|webp)`;
    const pattern = new RegExp(`^properties/${propertyId}/(?:${final}${entry.storage === 'STAGING' ? `|${upload}` : ''})$`);
    if (!pattern.test(entry.objectKey)) throw new Error('Property media key is outside its owned photo namespace');
    objects.set(JSON.stringify([bucket, entry.objectKey]), { bucket, key: entry.objectKey });
  }
  return [...objects.values()];
}

export function deletionRpcError(code: string, message: string) {
  if (code === '42501') return { status: 403, code: 'admin_required', message: 'An active Super Admin with MFA is required.' };
  if (code === 'P0002') return { status: 404, code: 'property_not_found', message: 'The property is no longer available.' };
  if (code === '22023') return { status: 400, code: 'invalid_delete_request', message };
  if (code === '55000') return { status: 409, code: /manifest|object key/i.test(message) ? 'delete_manifest_invalid'
    : /upload|publication|cleanup.*operation/i.test(message) ? 'property_operation_active'
    : /deletion is in progress/i.test(message) ? 'deletion_in_progress' : 'protected_dependencies', message };
  return { status: 503, code: 'delete_service_unavailable', message: 'Deletion could not finish. Retry safely; any archived state and cleanup progress are retained.' };
}

export async function removeDeletionMedia(objects: Array<{ bucket: string; key: string }>,
  remove: (bucket: string, key: string) => Promise<void>, isMissing: (error: unknown) => boolean): Promise<void> {
  for (const { bucket, key } of objects) {
    try { await remove(bucket, key); } catch (error) { if (!isMissing(error)) throw error; }
  }
}
