import type { CapacitorConfig } from '@capacitor/cli';

const config: CapacitorConfig = {
  appId: 'com.pgbuddy.app',
  appName: 'PG Buddy',
  webDir: 'dist',
  plugins: {
    PushNotifications: {
      presentationOptions: ['alert', 'banner', 'list', 'sound'],
    },
  },
};

export default config;
