import React from 'react';
const title=(key:string)=>key.replace(/([A-Z])/g,' $1').replaceAll('_',' ');
function Value({value}:{value:unknown}):React.ReactElement{
  if(value===null||value===undefined||value==='')return <span className="text-slate-500">Not configured</span>;
  if(typeof value==='boolean')return <span>{value?'Yes':'No'}</span>;
  if(Array.isArray(value))return value.length?<ul className="space-y-2">{value.map((item,i)=><li key={i} className="rounded-lg border p-2"><Value value={item}/></li>)}</ul>:<span>None</span>;
  if(typeof value==='object')return <dl className="grid min-w-0 gap-2 sm:grid-cols-2">{Object.entries(value).map(([key,item])=><div key={key} className="min-w-0 break-words"><dt className="text-xs font-semibold capitalize">{title(key)}</dt><dd className="text-sm"><Value value={item}/></dd></div>)}</dl>;
  return <span>{String(value).replaceAll('_',' ')}</span>;
}
export function PropertyModulePreview({data}:{data:unknown}){return <section className="rounded-xl border p-4"><h2 className="mb-3 font-semibold">Preview Changes</h2><p className="mb-3 text-xs">This module is a draft. Published information changes only after approval.</p><Value value={data}/></section>;}
