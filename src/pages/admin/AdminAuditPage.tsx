import React, { useEffect, useRef, useState } from 'react';
import { useNavigate } from 'react-router-dom';
import { Activity, Lock, MapPin, ShieldCheck, X } from 'lucide-react';
import { AdminDataTable, TableColumn } from '../../components/ui/AdminDataTable';
import { KpiCard, StatusText } from '../../components/ui/Primitives';
import {
  GovernanceAuditRow,
  listGovernanceAudit,
} from '../../features/governance/governanceAuditApi';

import { LoginHistoryPanel } from '../../features/governance/LoginHistoryPanel';
import { AuditArchivePanel } from '../../features/governance/AuditArchivePanel';
import { auditDatePreset, customIst } from '../../features/governance/auditDates';

const CATEGORIES = [
  ['ALL','All Activity'],['Authentication','Authentication'],['Registration','Registration'],
  ['PG Owner','PG Owner'],['Tenant','Tenant'],['Property','Property'],
  ['Administrator','Administrator'],['Financial','Financial'],['Document Access','Document Access'],
  ['Location Verification','Location Verification'],['Location Permission','Location Permission'],
  ['Location Sharing Requests','Location Sharing Requests'],['Security Events','Security Events'],
] as const;

function formatIst(value: unknown) {
  if (!value) return 'Not Provided';
  const date = new Date(String(value));
  return Number.isNaN(date.getTime()) ? 'Not Provided' : `${date.toLocaleString('en-IN',{timeZone:'Asia/Kolkata'})} IST`;
}

function DetailModal({ open,title,onClose,children }:{
  open:boolean; title:string; onClose:()=>void; children:React.ReactNode;
}) {
  useEffect(() => {
    if (!open) return;
    const previous=document.body.style.overflow;
    document.body.style.overflow='hidden';
    const close=(event:KeyboardEvent)=>{ if(event.key==='Escape') onClose(); };
    window.addEventListener('keydown',close);
    return()=>{document.body.style.overflow=previous;window.removeEventListener('keydown',close);};
  },[open,onClose]);
  if (!open) return null;
  return (
    <div className="fixed inset-0 z-50 flex items-end justify-center bg-black/50 p-0 sm:items-center sm:p-4" role="dialog" aria-modal="true">
      <div className="flex max-h-[94dvh] min-h-0 w-full flex-col overflow-hidden rounded-t-3xl border border-emerald-900/20 bg-white shadow-xl sm:h-[90dvh] sm:max-w-[94vw] sm:rounded-2xl dark:border-slate-700 dark:bg-[#111827]">
        <div className="flex shrink-0 items-start justify-between gap-4 bg-[#064E3B] px-5 py-4 text-white">
          <h2 className="truncate text-base font-semibold">{title}</h2>
          <button type="button" onClick={onClose} aria-label="Close dialog" className="flex h-10 w-10 shrink-0 items-center justify-center rounded-lg hover:bg-white/10"><X className="h-4 w-4"/></button>
        </div>
        <div className="min-h-0 flex-1 overflow-y-auto p-4 [scrollbar-width:thin] sm:p-5">{children}</div>
        <div className="sticky bottom-0 flex shrink-0 justify-end border-t border-slate-200 bg-white px-4 py-3 dark:border-slate-700 dark:bg-[#111827]">
          <button type="button" onClick={onClose} className="min-h-10 rounded-xl border px-5 text-xs font-semibold">Close</button>
        </div>
      </div>
    </div>
  );
}

export const AdminAuditPage: React.FC=()=>{
  const navigate=useNavigate();
  const [category,setCategory]=useState<string>('ALL');
  const [role,setRole]=useState('ALL');
  const [outcome,setOutcome]=useState('ALL');
  const [permissionStatus,setPermissionStatus]=useState('ALL');
  const [consentStatus,setConsentStatus]=useState('ALL');
  const [preset,setPreset]=useState('ALL');
  const [from,setFrom]=useState('');
  const [to,setTo]=useState('');
  const [search,setSearch]=useState('');
  const [page,setPage]=useState(1);
  const [pageSize,setPageSize]=useState<10|25|50|100>(10);
  const [rows,setRows]=useState<GovernanceAuditRow[]>([]);
  const [total,setTotal]=useState(0);
  const [summary,setSummary]=useState<Record<string,number>>({});
  const [loading,setLoading]=useState(true);
  const [error,setError]=useState('');
  const [selected,setSelected]=useState<GovernanceAuditRow|null>(null);
  const loadVersion=useRef(0);

  const effectiveDates=preset==='CUSTOM'?{from:customIst(from),to:customIst(to)}:auditDatePreset(preset);

  const load=async()=>{
    const version=++loadVersion.current;
    setLoading(true);setError('');
    try{
      const result=await listGovernanceAudit({
        limit:pageSize,offset:(page-1)*pageSize,search,category,role,outcome,
        permissionStatus,consentStatus,
        dateFrom:effectiveDates.from||undefined,dateTo:effectiveDates.to||undefined,
      });
      if(version!==loadVersion.current)return;
      setRows(result.items);setTotal(result.totalCount);setSummary(result.summary);
    }catch(reason){if(version!==loadVersion.current)return;setError(reason instanceof Error?reason.message:'Audit events could not be loaded.');setRows([]);setTotal(0);setSummary({});}
    finally{if(version===loadVersion.current)setLoading(false);}
  };

  useEffect(()=>{const timer=setTimeout(()=>void load(),search?250:0);return()=>{clearTimeout(timer);loadVersion.current+=1;};},[category,role,outcome,permissionStatus,consentStatus,preset,from,to,search,page,pageSize]);

  const exportCsv=async()=>{
    try{
      const result=await listGovernanceAudit({
        limit:100,offset:0,search,category,role,outcome,permissionStatus,consentStatus,
        dateFrom:effectiveDates.from||undefined,dateTo:effectiveDates.to||undefined,
      });
      const rowsToExport=result.items;
      let offset=100;
      while(rowsToExport.length<result.totalCount&&offset<10000){
        const next=await listGovernanceAudit({limit:100,offset,search,category,role,outcome,permissionStatus,consentStatus,dateFrom:effectiveDates.from||undefined,dateTo:effectiveDates.to||undefined});
        rowsToExport.push(...next.items);offset+=100;
        if(!next.items.length)break;
      }
      if(result.totalCount>rowsToExport.length)setError(`Export contains ${rowsToExport.length} of ${result.totalCount} events. Narrow the date filters for a complete export.`);
      const headers=['Event ID','Timestamp IST','Category','Actor','Actor ID','Role','Action','Target Type','Target ID','Summary','Outcome'];
      const csv=[headers,...rowsToExport.map(row=>[
        row.id,formatIst(row.occurredAt),row.category,row.actorName||'System',row.actorId||'',row.actorRole,row.action,row.targetType||'',row.targetId||'',row.summary,row.outcome,
      ].map(value=>`"${String(value??'').replace(/^[=+@-]/,"'$&").replace(/"/g,'""')}"`))].map(row=>row.join(',')).join('\n');
      const url=URL.createObjectURL(new Blob([csv],{type:'text/csv;charset=utf-8'}));
      const anchor=document.createElement('a');anchor.href=url;anchor.download='pg-buddy-audit-logs.csv';anchor.click();URL.revokeObjectURL(url);
    }catch(reason){setError(reason instanceof Error?reason.message:'Audit export could not be created.');}
  };

  const columns:TableColumn<GovernanceAuditRow>[]=[
    {key:'id',label:'Event ID',csvValue:r=>r.id,render:r=><span className="font-mono text-[11px]">{r.id}</span>},
    {key:'timestamp',label:'Date & Time',csvValue:r=>r.occurredAt,render:r=><span className="text-[11px] text-slate-500">{formatIst(r.occurredAt)}</span>},
    {key:'category',label:'Category',csvValue:r=>r.category,render:r=><span className="font-medium">{r.category}</span>},
    {key:'actor',label:'Actor',csvValue:r=>`${r.actorName||'System'} (${r.actorId||''}) ${r.actorRole}`,render:r=><div><div className="font-semibold">{r.actorName||'System'}</div><div className="text-[11px] text-slate-500">{r.actorRole}</div></div>},
    {key:'action',label:'Action / Target',csvValue:r=>`${r.action} ${r.targetType||''} ${r.targetId||''}`,render:r=><div><div className="font-mono text-[11px] font-semibold">{r.action}</div><div className="text-[11px] text-slate-500">{r.targetType||'—'} · {r.targetId||'—'}</div></div>},
    {key:'summary',label:'Summary',csvValue:r=>r.summary,render:r=><div className="max-w-xs truncate">{r.summary}</div>},
    {key:'outcome',label:'Outcome',csvValue:r=>r.outcome,render:r=><StatusText status={r.outcome}/>},
    {key:'location',label:'Location',render:r=><span>{r.locationAvailability||'Not provided'}</span>},
    {key:'actions',label:'Actions',align:'right',render:r=><button type="button" onClick={()=>setSelected(r)} className="rounded-lg border border-emerald-700 px-3 py-1.5 text-xs font-semibold text-emerald-700">View</button>},
  ];

  return (
    <div className="space-y-5">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <div><h1 className="text-xl font-bold">Append-Only Governance Audit Logs</h1><p className="mt-0.5 text-xs text-slate-500">Immutable chronological record across platform governance and privacy events.</p></div>
        <div className="flex flex-wrap gap-2">
          <button type="button" onClick={()=>navigate('/admin/locations')} className="inline-flex h-9 items-center gap-1.5 rounded-xl border px-3 text-xs font-medium"><MapPin className="h-3.5 w-3.5 text-emerald-700"/>Property Location Queue</button>
          <button type="button" onClick={()=>navigate('/admin/support')} className="inline-flex h-9 items-center gap-1.5 rounded-xl border px-3 text-xs font-medium"><ShieldCheck className="h-3.5 w-3.5 text-emerald-700"/>Location Consent Review</button>
        </div>
      </div>
      <div className="flex items-center gap-2 rounded-xl border p-3 text-xs text-slate-500"><Lock className="h-4 w-4 shrink-0 text-emerald-700"/><span>Append-only integrity: governance metadata cannot be edited or deleted; optional locations expire separately. Sensitive credentials and private document contents are excluded.</span></div>
      {error&&<div className="rounded-xl border border-red-200 bg-red-50 p-3 text-xs text-red-700">{error}<button type="button" onClick={()=>void load()} className="ml-3 font-semibold underline">Retry</button></div>}
      <div className="grid grid-cols-2 gap-3 sm:grid-cols-3 lg:grid-cols-6">
        <KpiCard label="Total Audit Events" value={summary.total||0}/>
        <KpiCard label="Super Admin Actions" value={summary.superAdminActions||0} tone="primary"/>
        <KpiCard label="PG Owner Activity" value={summary.ownerActivity||0}/>
        <KpiCard label="Tenant Activity" value={summary.tenantActivity||0}/>
        <KpiCard label="Authentication" value={summary.authentication||0} tone="info"/>
        <KpiCard label="Document Inspections" value={summary.documentAccess||0}/>
      </div>
      <div className="grid grid-cols-2 gap-3 sm:grid-cols-4">
        <KpiCard label="Location Permission" value={summary.locationPermission||0}/>
        <KpiCard label="Location Consent" value={summary.locationConsent||0}/>
        <KpiCard label="Property Location Audits" value={summary.locationAudits||0}/>
        <KpiCard label="Security / Blocked" value={summary.security||0} tone="warning"/>
      </div>
      <div className="flex gap-1 overflow-x-auto pb-1 [scrollbar-width:thin]">
        {CATEGORIES.map(([id,label])=><button key={id} type="button" onClick={()=>{setCategory(id);setPage(1);}} className={`shrink-0 rounded-xl px-3 py-1.5 text-xs font-semibold ${category===id?'bg-emerald-700 text-white':'border border-slate-200 dark:border-slate-700'}`}>{label}</button>)}
      </div>
      <AdminDataTable
        data={rows} columns={columns} rowKey={row=>row.id}
        searchPlaceholder="Search event ID, actor, action, category or target"
        filters={[
          {key:'role',label:'Actor Role',options:[{label:'Super Admin',value:'SUPER_ADMIN'},{label:'PG Owner',value:'OWNER'},{label:'Tenant',value:'TENANT'},{label:'System',value:'SYSTEM'}]},
          {key:'outcome',label:'Outcome',options:[{label:'Success',value:'SUCCESS'},{label:'Failed',value:'FAILED'},{label:'Blocked',value:'BLOCKED'}]},
          {key:'permissionStatus',label:'Location Permission',options:[{label:'Prompt',value:'PROMPT'},{label:'Granted',value:'GRANTED'},{label:'Denied',value:'DENIED'},{label:'Revoked',value:'REVOKED'}]},
          {key:'consentStatus',label:'Location Consent',options:[{label:'Accepted',value:'ACCEPTED'},{label:'Declined',value:'DECLINED'},{label:'Revoked',value:'REVOKED'},{label:'Expired',value:'EXPIRED'}]},
        ]}
        filterValues={{role,outcome,permissionStatus,consentStatus}}
        onFilterChange={(key,value)=>{setPage(1);if(key==='role')setRole(value);if(key==='outcome')setOutcome(value);if(key==='permissionStatus')setPermissionStatus(value);if(key==='consentStatus')setConsentStatus(value);}}
        onClearFilters={()=>{setRole('ALL');setOutcome('ALL');setPermissionStatus('ALL');setConsentStatus('ALL');}}
        remote={{totalCount:total,page,pageSize,search,sortKey:'',sortDir:'desc',loading,onSearchChange:value=>{setSearch(value);setPage(1);},onSortChange:()=>{},onPageChange:setPage,onPageSizeChange:size=>{setPageSize(size as 10|25|50|100);setPage(1);},onRefresh:()=>void load(),onExport:()=>void exportCsv()}}
        emptyTitle="No audit events found" emptySubtitle="No recorded events match the current filters."
      />
      <div className="flex flex-wrap items-center gap-2 text-xs">
        <select value={preset} onChange={event=>{setPreset(event.target.value);setPage(1);}} className="h-9 rounded-xl border px-3">
          <option value="ALL">All Time</option><option value="TODAY">Today</option><option value="YESTERDAY">Yesterday</option><option value="LAST_7">Last 7 Days</option><option value="LAST_30">Last 30 Days</option><option value="THIS_MONTH">This Month</option><option value="LAST_MONTH">Last Month</option><option value="CUSTOM">Custom Date Range</option>
        </select>
        {preset==='CUSTOM'&&<><input type="datetime-local" value={from} aria-label="From IST" onChange={event=>{setFrom(event.target.value);setPage(1);}} className="h-9 rounded-xl border px-3"/><input type="datetime-local" value={to} aria-label="Until IST (exclusive)" onChange={event=>{setTo(event.target.value);setPage(1);}} className="h-9 rounded-xl border px-3"/></>}
      </div>
      <AuditArchivePanel from={effectiveDates.from} to={effectiveDates.to}/>
      <DetailModal open={Boolean(selected)} title={selected?`Audit Event · ${selected.action}`:'Audit Detail'} onClose={()=>setSelected(null)}>
        {selected&&(
          <div className="space-y-4 text-xs">
            <div className="grid gap-2 rounded-xl border p-3 sm:grid-cols-2">
              <div><span className="text-slate-500">Event ID:</span> <span className="font-mono">{selected.id}</span></div>
              <div><span className="text-slate-500">Timestamp:</span> {formatIst(selected.occurredAt)}</div>
              <div><span className="text-slate-500">Category:</span> {selected.category}</div>
              <div><span className="text-slate-500">Outcome:</span> <StatusText status={selected.outcome}/></div>
              <div><span className="text-slate-500">Actor:</span> {selected.actorName||'System'} ({selected.actorRole})</div>
              <div><span className="text-slate-500">Actor UUID:</span> <span className="font-mono">{selected.actorId||'—'}</span></div>
              <div><span className="text-slate-500">Target:</span> {selected.targetType||'—'} · {selected.targetId||'—'}</div>
            </div>
            <div className="rounded-xl border p-3"><div className="mb-1 flex items-center gap-1.5 font-semibold"><Activity className="h-3.5 w-3.5 text-emerald-700"/>Summary</div><p>{selected.summary}</p></div>
            {selected.actorId && <LoginHistoryPanel key={selected.actorId} userId={selected.actorId}/>}
          </div>
        )}
      </DetailModal>
    </div>
  );
};
