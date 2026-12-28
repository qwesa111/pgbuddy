import { LOGIN_LOCATION, type PendingLoginLocation } from './loginLocationTypes';

const STORE = 'pendingLoginLocationEvents';
function open(): Promise<IDBDatabase> {
  return new Promise((resolve, reject) => {
    const request = indexedDB.open('pgbuddy-offline', 1);
    let abandoned = false;
    request.onupgradeneeded = () => {
      const store = request.result.createObjectStore(STORE, { keyPath: 'id' });
      store.createIndex('userId', 'userId');
    };
    request.onerror = () => reject(request.error);
    request.onblocked = () => { abandoned = true; reject(new Error('Close older PG Buddy tabs to update optional location storage.')); };
    request.onsuccess = () => {
      if (abandoned) { request.result.close(); return; }
      request.result.onversionchange = () => request.result.close();
      resolve(request.result);
    };
  });
}

// All selection and mutation happens within one read/write transaction across tabs.
async function mutate<T>(fn: (rows: PendingLoginLocation[], store: IDBObjectStore) => T): Promise<T> {
  const db = await open();
  return new Promise<T>((resolve, reject) => {
    const tx = db.transaction(STORE, 'readwrite');
    const store = tx.objectStore(STORE);
    const read = store.getAll();
    let result: T;
    read.onsuccess = () => {
      try { result = fn(read.result, store); } catch { tx.abort(); }
    };
    tx.oncomplete = () => { db.close(); resolve(result); };
    tx.onabort = tx.onerror = () => { db.close(); reject(tx.error ?? new Error('Optional location write failed.')); };
  });
}
export const discardLoginLocations = (userId: string) => mutate((rows, store) => {
  for (const row of rows) if (row.userId === userId) store.delete(row.id);
});
export const pruneLoginLocations = () => mutate((rows, store) => {
  for (const row of rows) if (!Number.isFinite(row.expiresAt) || row.expiresAt <= Date.now()) store.delete(row.id);
});
export const hasPendingLoginLocations = (userId: string) => mutate(rows => rows.some(row => row.userId === userId && row.expiresAt > Date.now()));
export const queueLoginLocation = (row: PendingLoginLocation) => mutate((rows, store) => {
  const now = Date.now();
  for (const old of rows) if (old.expiresAt <= now) store.delete(old.id);
  if (rows.filter(old => old.expiresAt > now).length >= LOGIN_LOCATION.maxQueue) throw new Error('Optional location queue is full.');
  if (!rows.some(old => old.loginEventId === row.loginEventId)) store.add(row);
});
export const claimLoginLocations = (userId: string, consentId: string) => mutate((rows, store) => {
  const now = Date.now();
  for (const row of rows) {
    if (row.expiresAt <= now || (row.userId === userId && (row.consentId !== consentId || row.retryCount >= LOGIN_LOCATION.maxAttempts))) store.delete(row.id);
  }
  if (rows.some(row => row.userId === userId && row.status === 'SYNCING' && row.leaseUntil > now)) return [];
  const batch = rows.filter(row => row.userId === userId && row.consentId === consentId && row.expiresAt > now
    && row.retryCount < LOGIN_LOCATION.maxAttempts && row.nextRetryAt <= now && row.leaseUntil <= now).slice(0, LOGIN_LOCATION.batch);
  for (const row of batch) store.put({ ...row, status: 'SYNCING', leaseUntil: now + LOGIN_LOCATION.lease });
  return batch;
});
export const finishLoginLocations = (batch: PendingLoginLocation[], terminalIds: string[], delay: number, authExpired = false) => mutate((rows, store) => {
  for (const row of rows) {
    if (!batch.some(item => item.id === row.id)) continue;
    if (terminalIds.includes(row.id)) store.delete(row.id); // Durable ACK or permanent rejection.
    else store.put({ ...row, status: 'RETRY_PENDING', leaseUntil: 0,
      retryCount: row.retryCount + (authExpired ? 0 : 1), nextRetryAt: Date.now() + delay });
  }
});
