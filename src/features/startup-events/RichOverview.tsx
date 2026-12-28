import React,{useEffect,useRef} from 'react';
import {safeHttps} from './eventModel';

const allowedTags=new Set(['p','h2','h3','h4','strong','b','em','i','u','ul','ol','li','br','a','blockquote','pre','code']);
const blockedTags=new Set(['script','style','iframe','object','embed','svg','math','template']);
function escapeHtml(value:string):string{return value.replaceAll('&','&amp;').replaceAll('<','&lt;').replaceAll('>','&gt;').replaceAll('"','&quot;').replaceAll("'","&#39;");}

export function sanitizeOverviewHtml(value:string):string{
 if(typeof DOMParser==='undefined')return escapeHtml(value).replace(/\r?\n/g,'<br>');
 const documentValue=new DOMParser().parseFromString(value,'text/html');
 const clean=(node:Node):string=>{
  if(node.nodeType===Node.TEXT_NODE)return escapeHtml(node.textContent||'');
  if(node.nodeType!==Node.ELEMENT_NODE)return '';
  const element=node as HTMLElement;const tag=element.tagName.toLowerCase();
  if(blockedTags.has(tag))return '';
  const children=Array.from(element.childNodes).map(clean).join('');
  if(!allowedTags.has(tag))return children;
  if(tag==='a'){
   const href=element.getAttribute('href')||'';
   return safeHttps(href)?`<a href="${escapeHtml(href)}" target="_blank" rel="noopener noreferrer">${children}</a>`:children;
  }
  return tag==='br'?'<br>':`<${tag}>${children}</${tag}>`;
 };
 return Array.from(documentValue.body.childNodes).map(clean).join('');
}

export function getOverviewText(value:string):string{
 if(typeof DOMParser==='undefined')return value.replace(/<[^>]*>/g,' ').replace(/&nbsp;/gi,' ').replace(/\s+/g,' ').trim();
 return new DOMParser().parseFromString(sanitizeOverviewHtml(value),'text/html').body.textContent?.replace(/\s+/g,' ').trim()||'';
}

function renderNode(node:Node,key:number):React.ReactNode{
 if(node.nodeType===Node.TEXT_NODE)return node.textContent;
 if(node.nodeType!==Node.ELEMENT_NODE)return null;
 const element=node as HTMLElement;const tag=element.tagName.toLowerCase();
 if(blockedTags.has(tag))return null;
 const children=Array.from(element.childNodes).map((child,index)=>renderNode(child,index));
 if(tag==='a'){
  const href=element.getAttribute('href')||'';
  return safeHttps(href)?<a key={key} href={href} target="_blank" rel="noopener noreferrer">{children}</a>:<React.Fragment key={key}>{children}</React.Fragment>;
 }
 if(!allowedTags.has(tag))return <React.Fragment key={key}>{children}</React.Fragment>;
 if(tag==='br')return <br key={key}/>;
 return React.createElement(tag,{key},...children);
}

export function SafeOverview({value}:{value:string}){
 if(typeof DOMParser==='undefined')return <p>{getOverviewText(value)}</p>;
 const documentValue=new DOMParser().parseFromString(sanitizeOverviewHtml(value),'text/html');
 return <div className="event-rich-text">{Array.from(documentValue.body.childNodes).map((node,index)=>renderNode(node,index))}</div>;
}

export function RichOverviewEditor({value,onChange,error}:{value:string;onChange:(value:string)=>void;error?:string}){
 const editor=useRef<HTMLDivElement>(null);
 useEffect(()=>{
  if(!editor.current)return;
  const safe=sanitizeOverviewHtml(value);
  if(editor.current.innerHTML!==safe)editor.current.innerHTML=safe;
 },[value]);
 const run=(command:string,argument?:string)=>{
  editor.current?.focus();
  document.execCommand(command,false,argument);
  if(editor.current)onChange(sanitizeOverviewHtml(editor.current.innerHTML));
 };
 const addLink=()=>{
  const entered=window.prompt('Paste a secure HTTPS link');
  if(entered&&safeHttps(entered))run('createLink',entered);
 };
 return <div className="event-rich-editor">
  <div className="event-rich-toolbar" role="toolbar" aria-label="Event overview formatting">
   <button type="button" onClick={()=>run('bold')} aria-label="Bold"><strong>B</strong></button>
   <button type="button" onClick={()=>run('italic')} aria-label="Italic"><em>I</em></button>
   <button type="button" onClick={()=>run('formatBlock','h2')}>Heading</button>
   <button type="button" onClick={()=>run('insertUnorderedList')}>Bullets</button>
   <button type="button" onClick={()=>run('insertOrderedList')}>Numbered list</button>
   <button type="button" onClick={addLink}>Add link</button>
  </div>
  <div ref={editor} className="event-rich-input" contentEditable role="textbox" aria-multiline="true"
   aria-label="Event overview" aria-invalid={Boolean(error)} aria-describedby={error?'overview-error':undefined}
   onInput={event=>{const target=event.currentTarget;const safe=sanitizeOverviewHtml(target.innerHTML);onChange(safe);if(target.innerHTML!==safe)target.innerHTML=safe;}}
   onPaste={event=>{event.preventDefault();document.execCommand('insertText',false,event.clipboardData.getData('text/plain'));}}/>
  {error&&<span id="overview-error" className="event-field-error">{error}</span>}
 </div>;
}
