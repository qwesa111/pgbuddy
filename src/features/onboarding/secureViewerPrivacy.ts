import { useEffect, useState } from 'react';
import { Capacitor, registerPlugin } from '@capacitor/core';
import { App } from '@capacitor/app';

const SecureViewer=registerPlugin<{acquire(options:{token:string}):Promise<void>;release(options:{token:string}):Promise<void>}>('SecureViewer');
export function useSecureViewerPrivacy() {
 const [ready,setReady]=useState(false);const [error,setError]=useState('');const [visible,setVisible]=useState(()=>!document.hidden&&document.hasFocus());
 useEffect(()=>{let active=true;let handle:Awaited<ReturnType<typeof App.addListener>>|undefined;
  const visibility=()=>setVisible(!document.hidden&&document.hasFocus());
  document.addEventListener('visibilitychange',visibility);window.addEventListener('focus',visibility);window.addEventListener('blur',visibility);
  const token=crypto.randomUUID();const platform=Capacitor.getPlatform();
  const protection=platform==='android'?SecureViewer.acquire({token}):platform==='ios'?Promise.reject(new Error('Secure viewing needs an iOS capture-protection integration, which is not available in this build.')):Promise.resolve();
  void protection.then(()=>{if(active)setReady(true);}).catch(()=>{if(active)setError(platform==='ios'?'Secure preview is unavailable in this iOS build.':'Screen protection could not be enabled. Rebuild the Android app with the SecureViewer plugin.');});
  if(Capacitor.isNativePlatform())void App.addListener('appStateChange',state=>setVisible(state.isActive&&!document.hidden)).then(value=>{if(active)handle=value;else void value.remove();});
  return()=>{active=false;document.removeEventListener('visibilitychange',visibility);window.removeEventListener('focus',visibility);window.removeEventListener('blur',visibility);void handle?.remove();if(platform==='android')void protection.then(()=>SecureViewer.release({token})).catch(()=>undefined);};
 },[]);
 return {ready,error,visible};
}
