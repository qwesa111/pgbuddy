export const QR_RETURN_KEY='pgbuddy:onboarding:qr-return';
export function consumeQrReturn(): string {
 try { const value=sessionStorage.getItem(QR_RETURN_KEY);if(value&&/^\/join-pg\/[0-9a-f]{32}$/.test(value))return value; }catch{/* Navigation-state fallback is used if storage is unavailable. */}
 return '/tenant/home';
}
