import { useLayoutEffect } from 'react';
import { useLocation, useNavigate } from 'react-router-dom';

type ReturnState = { returnTo?: string; scrollTop?: number; tenantList?: {filters:Record<string,string>;page:number;scrollTop:number}; detailState?: unknown };
const previousPages = new Map<string,string>();
let lastPage: {key:string;path:string}|null=null;
export function TenantNavigationTracker() {
 const location=useLocation();
 useLayoutEffect(()=>{const path=location.pathname+location.search;if(lastPage&&lastPage.key!==location.key&&!previousPages.has(location.key))previousPages.set(location.key,lastPage.path);lastPage={key:location.key,path};if(previousPages.size>80)previousPages.delete(previousPages.keys().next().value!);},[location.key,location.pathname,location.search]);
 return null;
}
export const ownerReturnPath=(path:unknown):path is string=>typeof path==='string'&&path.startsWith('/owner/')&&!/[\\\r\n]/.test(path)&&!path.includes('..')&&!path.includes('/documents/');
export function useTenantDetailBack() {
 const location=useLocation();const navigate=useNavigate();
 return ()=>{const state=location.state as ReturnState|null;
  if(ownerReturnPath(state?.returnTo)){navigate(state.returnTo,{replace:true,state:{tenantList:state.tenantList,restoreScrollTop:state.scrollTop}});return;}
  const previous=previousPages.get(location.key);
  if(ownerReturnPath(previous)&&previous!==location.pathname+location.search&&Number(window.history.state?.idx)>0){navigate(-1);return;}
  navigate('/owner/tenants',{replace:true});
 };
}
