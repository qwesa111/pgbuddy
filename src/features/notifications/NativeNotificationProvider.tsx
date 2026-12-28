import React, { useCallback, useEffect, useRef, useState } from 'react';
import { Capacitor, type PluginListenerHandle } from '@capacitor/core';
import { PushNotifications, type Token } from '@capacitor/push-notifications';
import { useAuth } from '../../auth/AuthContext';
import { supabase } from '../../lib/supabase';

const INSTALLATION_KEY = 'pgbuddy.push.installationId';
const INSTALLATION_SECRET_KEY = 'pgbuddy.push.installationSecret';
const PERMISSION_ASKED_KEY = 'pgbuddy.push.permissionAsked';
const SUPPORTED_ROLES = new Set(['TENANT', 'PG_OWNER', 'SUPER_ADMIN']);

type AuthSnapshot = { userId: string | null; role: string | null; loading: boolean; epoch: number };
type NotificationLogoutPreparation = {
  userId: string;
  prepare?: () => Promise<void>;
};

function randomHex(byteLength: number): string {
  const bytes = crypto.getRandomValues(new Uint8Array(byteLength));
  return Array.from(bytes, (byte) => byte.toString(16).padStart(2, '0')).join('');
}

function getInstallationId(): string {
  let value = localStorage.getItem(INSTALLATION_KEY);
  if (!value) {
    value = typeof crypto.randomUUID === 'function'
      ? crypto.randomUUID()
      : `android-${randomHex(24)}`;
    localStorage.setItem(INSTALLATION_KEY, value);
  }
  return value;
}

function getInstallationSecret(): string {
  let value = localStorage.getItem(INSTALLATION_SECRET_KEY);
  if (!value) {
    value = randomHex(32);
    localStorage.setItem(INSTALLATION_SECRET_KEY, value);
  }
  return value;
}

async function registerToken(
  token: Token,
  permissionStatus: string,
  expected: AuthSnapshot,
  controller: AbortController,
  isCurrent: () => boolean,
): Promise<void> {
  const { signal } = controller;
  const timeoutId = window.setTimeout(() => controller.abort(), 10000);
  let removeAbortListener: (() => void) | null = null;
  try {
    if (signal.aborted || !isCurrent()) return;
    const sessionAborted = new Promise<null>((resolve) => {
      const onAbort = () => resolve(null);
      signal.addEventListener('abort', onAbort, { once: true });
      removeAbortListener = () => signal.removeEventListener('abort', onAbort);
    });
    const sessionResult = await Promise.race([supabase.auth.getSession(), sessionAborted]);
    removeAbortListener?.();
    if (sessionResult === null) return;
    const { data: sessionData, error: sessionError } = sessionResult;
    if (sessionError || signal.aborted || !isCurrent()
        || sessionData.session?.user.id !== expected.userId) return;
    const result = await supabase.rpc('notification_register_device_v2', {
      p_installation_id: getInstallationId(),
      p_installation_secret: getInstallationSecret(),
      p_expected_user_id: expected.userId,
      p_fcm_token: token.value,
      p_permission_status: permissionStatus,
      p_app_version: null,
    }).abortSignal(signal);
    if (result.error && !signal.aborted) {
      console.warn('Device notification registration was not confirmed.');
    }
  } catch {
    if (!signal.aborted) console.warn('Device notification registration could not be completed.');
  } finally {
    removeAbortListener?.();
    window.clearTimeout(timeoutId);
  }
}

async function revokeInstallation(reason: string, expectedUserId: string): Promise<void> {
  try {
    const installationId = localStorage.getItem(INSTALLATION_KEY);
    const installationSecret = localStorage.getItem(INSTALLATION_SECRET_KEY);
    if (!installationId || !installationSecret) return;
    const { data: sessionData, error: sessionError } = await supabase.auth.getSession();
    if (sessionError || sessionData.session?.user.id !== expectedUserId) return;
    const controller = new AbortController();
    const timeoutId = window.setTimeout(() => controller.abort(), 3000);
    const result = await Promise.resolve(
      supabase.rpc('notification_revoke_device_v2', {
        p_installation_id: installationId,
        p_installation_secret: installationSecret,
        p_expected_user_id: expectedUserId,
        p_reason: reason,
      }).abortSignal(controller.signal),
    ).finally(() => window.clearTimeout(timeoutId));
    if (result.error) console.warn('Device notification revocation was not confirmed.');
  } catch {
    console.warn('Device notification revocation could not be completed.');
  }
}

export const NativeNotificationProvider: React.FC<{ children: React.ReactNode }> = ({ children }) => {
  const { user, role, loading, profileLoading } = useAuth();
  const authPending = loading || profileLoading;
  const authSnapshot = useRef<AuthSnapshot>({
    userId: user?.id ?? null,
    role,
    loading: authPending,
    epoch: 0,
  });
  const currentToken = useRef<string | null>(null);
  const registrationChain = useRef<Promise<void>>(Promise.resolve());
  const activeRegistrationAbort = useRef<AbortController | null>(null);
  const registrationBlockedUserId = useRef<string | null>(null);
  const nativeOperationChain = useRef<Promise<void>>(Promise.resolve());
  const permissionRevocationChain = useRef<Promise<void>>(Promise.resolve());
  const logoutPendingUserId = useRef<string | null>(null);
  const pendingNotificationId = useRef<string | null>(null);
  const [listenersReady, setListenersReady] = useState(false);
  const [permissionPrompt, setPermissionPrompt] = useState(false);

  const nextUserId = user?.id ?? null;
  if (authSnapshot.current.userId !== nextUserId) {
    if (logoutPendingUserId.current !== nextUserId) logoutPendingUserId.current = null;
    if (registrationBlockedUserId.current !== nextUserId) registrationBlockedUserId.current = null;
    authSnapshot.current = {
      userId: nextUserId,
      role,
      loading: authPending,
      epoch: authSnapshot.current.epoch + 1,
    };
  } else {
    authSnapshot.current = { ...authSnapshot.current, role, loading: authPending };
  }

  const canRegister = useCallback((snapshot: AuthSnapshot) => (
    snapshot.userId !== null && snapshot.role !== null && SUPPORTED_ROLES.has(snapshot.role)
  ), []);

  const invalidateNativeRegistration = useCallback(async () => {
    currentToken.current = null;
    let timeoutId: number | undefined;
    const operation = Promise.race([
      nativeOperationChain.current
        .catch(() => undefined)
        .then(() => PushNotifications.unregister()),
      new Promise<void>((_resolve, reject) => {
        timeoutId = window.setTimeout(
          () => reject(new Error('Native unregister timed out.')),
          3000,
        );
      }),
    ]).finally(() => {
      if (timeoutId !== undefined) window.clearTimeout(timeoutId);
    });
    nativeOperationChain.current = operation.then(() => undefined, () => undefined);
    try {
      await operation;
    } catch {
      console.warn('Android push registration could not be invalidated locally.');
    }
  }, []);

  const enqueueNativeRegistration = useCallback(async () => {
    let timeoutId: number | undefined;
    const operation = Promise.race([
      nativeOperationChain.current
        .catch(() => undefined)
        .then(() => PushNotifications.register()),
      new Promise<void>((_resolve, reject) => {
        timeoutId = window.setTimeout(
          () => reject(new Error('Native registration timed out.')),
          10000,
        );
      }),
    ]).finally(() => {
      if (timeoutId !== undefined) window.clearTimeout(timeoutId);
    });
    nativeOperationChain.current = operation.then(() => undefined, () => undefined);
    await operation;
  }, []);

  const stopRegistrationForUser = useCallback(async (userId: string) => {
    registrationBlockedUserId.current = userId;
    activeRegistrationAbort.current?.abort();
    const pending = registrationChain.current;
    let timeoutId: number | undefined;
    const drained = await Promise.race([
      pending.then(() => true, () => true),
      new Promise<boolean>((resolve) => {
        timeoutId = window.setTimeout(() => resolve(false), 1500);
      }),
    ]).finally(() => {
      if (timeoutId !== undefined) window.clearTimeout(timeoutId);
    });
    if (!drained) {
      console.warn('Pending device registration was aborted; continuing without waiting indefinitely.');
      if (registrationChain.current === pending) registrationChain.current = Promise.resolve();
    }
  }, []);

  const enqueueRegistration = useCallback((tokenValue: string, expected: AuthSnapshot) => {
    if (logoutPendingUserId.current === expected.userId
        || registrationBlockedUserId.current === expected.userId) return;
    const token: Token = { value: tokenValue };
    registrationChain.current = registrationChain.current
      .catch(() => undefined)
      .then(async () => {
        const current = authSnapshot.current;
        if (current.userId !== expected.userId || current.epoch !== expected.epoch
            || current.loading || logoutPendingUserId.current === expected.userId
            || registrationBlockedUserId.current === expected.userId
            || !canRegister(current)) return;
        const controller = new AbortController();
        activeRegistrationAbort.current = controller;
        try {
          await registerToken(token, 'GRANTED', expected, controller, () => {
            const current = authSnapshot.current;
            return current.userId === expected.userId && current.epoch === expected.epoch
              && !current.loading && logoutPendingUserId.current !== expected.userId
              && registrationBlockedUserId.current !== expected.userId
              && canRegister(current);
          });
        } finally {
          if (activeRegistrationAbort.current === controller) activeRegistrationAbort.current = null;
        }
      });
  }, [canRegister]);

  const revokeForPermissionDenied = useCallback(async (expected: AuthSnapshot) => {
    const userId = expected.userId;
    if (!userId || authSnapshot.current.userId !== userId) return;
    registrationBlockedUserId.current = userId;
    activeRegistrationAbort.current?.abort();

    const operation = permissionRevocationChain.current
      .catch(() => undefined)
      .then(async () => {
        await stopRegistrationForUser(userId);
        const current = authSnapshot.current;
        if (current.userId !== userId || current.epoch !== expected.epoch
            || logoutPendingUserId.current === userId) return;

        let permission: string = 'DENIED';
        try {
          permission = (await PushNotifications.checkPermissions()).receive;
        } catch {
          console.warn('Android notification permission could not be rechecked.');
        }
        const latest = authSnapshot.current;
        if (latest.userId !== userId || latest.epoch !== expected.epoch
            || logoutPendingUserId.current === userId) return;
        if (permission === 'granted') {
          registrationBlockedUserId.current = null;
          if (currentToken.current) enqueueRegistration(currentToken.current, latest);
          else await enqueueNativeRegistration();
          return;
        }

        const revokeOperation = registrationChain.current
          .catch(() => undefined)
          .then(async () => {
            const active = authSnapshot.current;
            if (active.userId !== userId || active.epoch !== expected.epoch
                || logoutPendingUserId.current === userId) return;
            await invalidateNativeRegistration();
            await revokeInstallation('PERMISSION_DENIED', userId);
          });
        registrationChain.current = revokeOperation.then(() => undefined, () => undefined);
        await revokeOperation;
      });
    permissionRevocationChain.current = operation.then(() => undefined, () => undefined);
    await operation;
  }, [
    enqueueNativeRegistration, enqueueRegistration, invalidateNativeRegistration,
    stopRegistrationForUser,
  ]);

  const enableNotifications = useCallback(async (expected: AuthSnapshot) => {
    if (!expected.userId) return;
    while (true) {
      const current = authSnapshot.current;
      if (current.userId !== expected.userId || current.epoch !== expected.epoch
          || current.loading || logoutPendingUserId.current === expected.userId
          || !canRegister(current)) return;
      const pendingRevocation = permissionRevocationChain.current;
      await pendingRevocation.catch(() => undefined);
      const pendingRegistration = registrationChain.current;
      await pendingRegistration.catch(() => undefined);
      if (pendingRevocation !== permissionRevocationChain.current
          || pendingRegistration !== registrationChain.current) continue;

      const permission = await PushNotifications.checkPermissions();
      const latest = authSnapshot.current;
      if (latest.userId !== expected.userId || latest.epoch !== expected.epoch
          || latest.loading || logoutPendingUserId.current === expected.userId) return;
      if (pendingRevocation !== permissionRevocationChain.current
          || pendingRegistration !== registrationChain.current) continue;
      if (permission.receive !== 'granted') {
        if (permission.receive === 'prompt' && !localStorage.getItem(PERMISSION_ASKED_KEY)) {
          setPermissionPrompt(true);
        }
        await revokeForPermissionDenied(expected);
        return;
      }

      registrationBlockedUserId.current = null;
      if (currentToken.current) enqueueRegistration(currentToken.current, latest);
      else await enqueueNativeRegistration();
      return;
    }
  }, [
    canRegister, enqueueNativeRegistration, enqueueRegistration, revokeForPermissionDenied,
  ]);

  const openNotification = useCallback(async (notificationId: string, expected: AuthSnapshot) => {
    const { data: sessionData, error: sessionError } = await supabase.auth.getSession();
    if (sessionError || sessionData.session?.user.id !== expected.userId) return;
    const { data, error } = await supabase.rpc('notification_deep_link_resolve_v1', {
      p_notification_id: notificationId,
    });
    if (error || !data || typeof data !== 'object') return;
    const current = authSnapshot.current;
    const route = (data as { route?: unknown }).route;
    if (current.userId !== expected.userId || current.epoch !== expected.epoch
        || current.loading || !canRegister(current) || typeof route !== 'string'
        || route.length > 300 || !route.startsWith('/') || route.startsWith('//')
        || route.includes('\\') || route.includes('..')) return;
    const allowed =
      (current.role === 'TENANT' && route.startsWith('/tenant/'))
      || (current.role === 'PG_OWNER' && route.startsWith('/owner/'))
      || (current.role === 'SUPER_ADMIN' && route.startsWith('/admin/'));
    if (!allowed) return;
    window.location.hash = `#${route}`;
    const markRead = await supabase.rpc('app_notification_mark_read_v1', {
      p_notification_id: notificationId,
    });
    if (markRead.error) console.warn('Opened notification could not be marked read.');
    else window.dispatchEvent(new Event('pgbuddy:notifications-refresh'));
  }, [canRegister]);

  const handleNotificationAction = useCallback((notificationId: string) => {
    const snapshot = authSnapshot.current;
    if (snapshot.loading) {
      pendingNotificationId.current = notificationId;
      return;
    }
    if (!snapshot.userId || !canRegister(snapshot)) {
      window.location.hash = '#/auth';
      return;
    }
    void openNotification(notificationId, snapshot).catch(() => {
      console.warn('Notification link could not be opened.');
    });
  }, [canRegister, openNotification]);

  useEffect(() => {
    if (!Capacitor.isNativePlatform() || Capacitor.getPlatform() !== 'android') return;
    let disposed = false;
    const handles: PluginListenerHandle[] = [];
    const handleLogoutStart = (event: Event) => {
      const detail = (event as CustomEvent<NotificationLogoutPreparation>).detail;
      if (!detail || detail.userId !== authSnapshot.current.userId) return;
      logoutPendingUserId.current = detail.userId;
      registrationBlockedUserId.current = detail.userId;
      activeRegistrationAbort.current?.abort();
      authSnapshot.current = {
        ...authSnapshot.current,
        loading: true,
        epoch: authSnapshot.current.epoch + 1,
      };
      currentToken.current = null;
      pendingNotificationId.current = null;
      setPermissionPrompt(false);
      detail.prepare = async () => {
        await stopRegistrationForUser(detail.userId);
        await invalidateNativeRegistration();
        try {
          let cleanupTimeoutId: number | undefined;
          const cleared = await Promise.race([
            PushNotifications.removeAllDeliveredNotifications().then(() => true, () => false),
            new Promise<boolean>((resolve) => {
              cleanupTimeoutId = window.setTimeout(() => resolve(false), 1500);
            }),
          ]).finally(() => {
            if (cleanupTimeoutId !== undefined) window.clearTimeout(cleanupTimeoutId);
          });
          if (!cleared) console.warn('Displayed Android notifications could not be cleared.');
        } catch {
          console.warn('Displayed Android notifications could not be cleared.');
        }
      };
    };
    window.addEventListener('pgbuddy:notification-logout-start', handleLogoutStart);

    const addHandle = async (promise: Promise<PluginListenerHandle>) => {
      const handle = await promise;
      if (disposed) await handle.remove();
      else handles.push(handle);
    };

    const initialize = async () => {
      await addHandle(PushNotifications.addListener('pushNotificationActionPerformed', (event) => {
        if (disposed) return;
        const data = event.notification.data as Record<string, unknown> | undefined;
        const notificationId = typeof data?.appNotificationId === 'string'
          ? data.appNotificationId
          : '';
        if (notificationId) handleNotificationAction(notificationId);
      }));
      await addHandle(PushNotifications.addListener('registration', (token) => {
        if (disposed) return;
        const snapshot = authSnapshot.current;
        if (logoutPendingUserId.current === snapshot.userId
            || registrationBlockedUserId.current === snapshot.userId
            || !snapshot.userId) {
          currentToken.current = null;
          void invalidateNativeRegistration();
          return;
        }
        currentToken.current = token.value;
        if (snapshot.loading || !canRegister(snapshot)) return;
        enqueueRegistration(token.value, snapshot);
      }));
      await addHandle(PushNotifications.addListener('registrationError', () => {
        if (!disposed) console.warn('Android push registration failed.');
      }));
      await addHandle(PushNotifications.addListener('pushNotificationReceived', () => {
        const snapshot = authSnapshot.current;
        if (snapshot.userId && !snapshot.loading
            && logoutPendingUserId.current !== snapshot.userId) {
          window.dispatchEvent(new Event('pgbuddy:notifications-refresh'));
        }
      }));
      try {
        await PushNotifications.createChannel({
          id: 'pgbuddy_transactional_v1',
          name: 'PG Buddy Notifications',
          description: 'Rent, joining, complaints, checkout and important account alerts',
          importance: 4,
          vibration: true,
          visibility: 0,
        });
        await PushNotifications.createChannel({
          id: 'pgbuddy_announcements_v1',
          name: 'PG Buddy Announcements',
          description: 'General announcements, startup events and community updates',
          importance: 3,
          vibration: true,
          visibility: 0,
        });
      } catch {
        console.warn('Android notification channels could not be initialized.');
      }

      const status = await PushNotifications.checkPermissions();
      if (disposed) return;
      if (status.receive === 'prompt' && !localStorage.getItem(PERMISSION_ASKED_KEY)) {
        setPermissionPrompt(true);
      }
      setListenersReady(true);
    };
    void initialize().catch(() => {
      if (!disposed) console.warn('Android notifications could not be initialized.');
    });

    return () => {
      disposed = true;
      setListenersReady(false);
      window.removeEventListener('pgbuddy:notification-logout-start', handleLogoutStart);
      for (const handle of handles) void handle.remove();
    };
  }, [
    canRegister, enqueueRegistration, handleNotificationAction, invalidateNativeRegistration,
    stopRegistrationForUser,
  ]);

  useEffect(() => {
    if (!listenersReady || authPending || !user?.id || !role || !canRegister(authSnapshot.current)) return;
    let disposed = false;
    const checkPermission = async () => {
      const expected = authSnapshot.current;
      if (expected.userId !== user.id || expected.loading
          || logoutPendingUserId.current === user.id || !canRegister(expected)) return;
      try {
        const status = await PushNotifications.checkPermissions();
        const current = authSnapshot.current;
        if (disposed || current.userId !== user.id || current.epoch !== expected.epoch
            || current.loading || logoutPendingUserId.current === user.id) return;
        if (status.receive === 'granted') {
          await enableNotifications(current);
        } else if (status.receive === 'prompt') {
          if (!localStorage.getItem(PERMISSION_ASKED_KEY)) setPermissionPrompt(true);
          await revokeForPermissionDenied(current);
        } else {
          setPermissionPrompt(false);
          await revokeForPermissionDenied(current);
        }
      } catch {
        console.warn('Android notification permission could not be checked.');
      }
    };
    const onResume = () => {
      if (document.visibilityState === 'visible') void checkPermission();
    };
    void checkPermission();
    window.addEventListener('focus', onResume);
    window.addEventListener('online', onResume);
    document.addEventListener('visibilitychange', onResume);
    return () => {
      disposed = true;
      window.removeEventListener('focus', onResume);
      window.removeEventListener('online', onResume);
      document.removeEventListener('visibilitychange', onResume);
    };
  }, [
    authPending, canRegister, enableNotifications, listenersReady, revokeForPermissionDenied,
    role, user?.id,
  ]);

  useEffect(() => {
    const notificationId = pendingNotificationId.current;
    const snapshot = authSnapshot.current;
    if (!notificationId || snapshot.loading) return;
    pendingNotificationId.current = null;
    handleNotificationAction(notificationId);
  }, [handleNotificationAction, loading, profileLoading, role, user?.id]);

  const requestPermission = async () => {
    setPermissionPrompt(false);
    localStorage.setItem(PERMISSION_ASKED_KEY, '1');
    const expected = authSnapshot.current;
    try {
      const result = await PushNotifications.requestPermissions();
      const current = authSnapshot.current;
      if (current.userId !== expected.userId || current.epoch !== expected.epoch
          || logoutPendingUserId.current === expected.userId) return;
      if (result.receive === 'granted') {
        await enableNotifications(current);
      } else if (expected.userId) {
        await revokeForPermissionDenied(current);
      }
    } catch {
      console.warn('Android notification permission request failed.');
    }
  };

  return (
    <>
      {permissionPrompt && (
        <div role="dialog" aria-label="Notification permission" className="fixed bottom-4 left-4 right-4 z-[100] rounded-xl border border-[#047857]/30 bg-white p-4 shadow-xl dark:bg-[#111827]">
          <div className="text-sm font-semibold">Enable PG Buddy notifications?</div>
          <p className="mt-1 text-xs text-[#64748B] dark:text-[#9CA3AF]">
            Receive rent updates, joining decisions, complaints, notices and important account alerts.
          </p>
          <div className="mt-3 flex justify-end gap-2">
            <button type="button" className="h-9 px-3 text-xs" onClick={() => setPermissionPrompt(false)}>Not now</button>
            <button type="button" className="h-9 rounded-lg bg-[#047857] px-3 text-xs font-semibold text-white" onClick={() => void requestPermission()}>Enable</button>
          </div>
        </div>
      )}
      {children}
    </>
  );
};
