import React,{useEffect,useRef,useState} from 'react';
import { getDocument, GlobalWorkerOptions, PDFDocumentProxy } from 'pdfjs-dist';
import workerUrl from 'pdfjs-dist/build/pdf.worker.min.mjs?url';
GlobalWorkerOptions.workerSrc=workerUrl;
function PageCanvas({pdf,number,zoom,onVisible}:{pdf:PDFDocumentProxy;number:number;zoom:number;onVisible:(page:number)=>void}) {
 const host=useRef<HTMLElement>(null);const canvas=useRef<HTMLCanvasElement>(null);const [visible,setVisible]=useState(false);const [width,setWidth]=useState(600);const [error,setError]=useState('');
 useEffect(()=>{if(!host.current)return;const element=host.current;const observer=new IntersectionObserver(entries=>{setVisible(entries[0].isIntersecting);if(entries[0].isIntersecting)onVisible(number);},{root:element.closest('.sv-content'),rootMargin:'100px'});observer.observe(element);const resize=new ResizeObserver(()=>setWidth(element.clientWidth));resize.observe(element);setWidth(element.clientWidth);return()=>{observer.disconnect();resize.disconnect();};},[number,onVisible]);
 useEffect(()=>{if(!visible||!canvas.current)return;let cancelled=false;let task:ReturnType<Awaited<ReturnType<PDFDocumentProxy['getPage']>>['render']>|undefined;const target=canvas.current;
  void pdf.getPage(number).then(page=>{if(cancelled)return;const initial=page.getViewport({scale:1});const viewport=page.getViewport({scale:Math.min(2,window.devicePixelRatio||1)*Math.max(1,width-24)/initial.width*zoom});target.width=Math.ceil(viewport.width);target.height=Math.ceil(viewport.height);target.style.width=`${Math.max(1,width-24)*zoom}px`;target.style.height='auto';task=page.render({canvas:target,viewport});return task.promise;}).catch(()=>{if(!cancelled)setError('This PDF page could not be rendered.');});
  return()=>{cancelled=true;task?.cancel();target.width=0;target.height=0;};
 },[pdf,number,zoom,width,visible]);
 return <section ref={host} className="sv-pdf-page" aria-label={`Page ${number}`}><small>Page {number} of {pdf.numPages}</small>{error?<p role="alert">{error}</p>:<canvas ref={canvas} aria-label={`Document page ${number}`}/>}</section>;
}
export default function SecurePdf({bytes,zoom,onPage,onTotal}:{bytes:Uint8Array;zoom:number;onPage:(page:number)=>void;onTotal:(total:number)=>void}) {
 const [pdf,setPdf]=useState<PDFDocumentProxy|null>(null);const [error,setError]=useState('');const [shown,setShown]=useState(20);
 useEffect(()=>{let active=true;const task=getDocument({data:bytes.slice(),disableAutoFetch:true,disableStream:true,useSystemFonts:true});void task.promise.then(value=>{if(active){setPdf(value);onTotal(value.numPages);}}).catch(()=>{if(active)setError('The PDF is invalid, encrypted, or cannot be previewed.');});return()=>{active=false;void task.destroy();};},[bytes,onTotal]);
 return error?<p role="alert">{error}</p>:!pdf?<p role="status">Preparing protected PDF…</p>:<>{Array.from({length:Math.min(shown,pdf.numPages)},(_,index)=><PageCanvas key={index} pdf={pdf} number={index+1} zoom={zoom} onVisible={onPage}/>)}{shown<pdf.numPages&&<button onClick={()=>setShown(value=>value+20)}>Show more pages</button>}</>;
}
