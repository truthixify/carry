import { useEffect,useLayoutEffect,useRef,useState,type PointerEvent } from 'react';
import { Download,Highlighter,PenLine,Undo2 } from 'lucide-react';
import type { SourceMeta } from '../../lib/carry/sources';
import { call } from '../carry-client';
import { PDFPreview } from './pdf-preview';
import { markKey,pageCopy,paint,readMarks,type Stroke } from './pdf-marks';
import type { Desk } from './use-desk';

export function PDFReader({desk:d,meta:m}:{desk:Desk;meta:SourceMeta}) {
  const [bytes,load]=useState<ArrayBuffer>();
  const [busy,wait]=useState(false);
  const [error,warn]=useState('');
  const live=useRef(false);
  const key=markKey(d.data.owner,m);
  useEffect(()=>{live.current=true;return ()=>{live.current=false;};},[]);
  async function open() {
    wait(true);warn('');
    try {
      const {file,space,revision}=m;
      const row=(await call({action:'readSource',owner:d.data.owner,file,space,revision,include:'original'})).sourceFile;
      if(!live.current) return;
      if(!row?.data||row.meta.revision!==revision||row.meta.file!==file||row.meta.space!==space)
        throw Error('This PDF revision is unavailable.');
      const data=Uint8Array.from(atob(row.data),c=>c.charCodeAt(0));
      const hash=Array.from(new Uint8Array(await crypto.subtle.digest('SHA-256',data)),b=>b.toString(16).padStart(2,'0')).join('');
      if(hash!==m.digest||data.byteLength!==m.bytes) throw Error('File transfer interrupted. Retry the PDF.');
      if(live.current) load(data.buffer);
    } catch(e) {if(live.current) warn(e instanceof Error?e.message:'Cannot read the original.');}
    finally {if(live.current) wait(false);}
  }
  return <section className="pdf-reading">
    {error&&<p role="alert">{error}</p>}
    {!bytes?<button className="btn" disabled={busy} onClick={open}>
      <PenLine/>{busy?'Checking PDF…':'Mark up PDF'}</button>:<>
      <p className="muted">Marks stay in this browser on revision {m.revision}. The original stays unchanged.</p>
      <PDFPreview bytes={bytes} markup={({page,canvas})=>
        <MarkLayer key={key+page} storage={key} page={page} original={canvas} filename={m.name}/>}/>
      <button className="text-btn" onClick={()=>load(undefined)}>Close PDF</button>
    </>}
  </section>;
}
function MarkLayer({storage,page,original,filename}:{storage:string;page:number;original:HTMLCanvasElement;filename:string}) {
  const [tool,useTool]=useState<Stroke['tool']>();
  const [lines,setLines]=useState<Stroke[]>([]);
  const [error,warn]=useState('');
  const [selected,pick]=useState(false);
  const [busy,wait]=useState(false);
  const draw=useRef<HTMLCanvasElement>(null);
  const active=useRef<{pointer:number;stroke:Stroke}|undefined>(undefined);
  const durable=useRef(true);
  const mayWrite=()=>durable.current&&!busy;
  useLayoutEffect(()=>{
    function read() {
      try {setLines(readMarks(storage).filter(line=>line.page===page));}
      catch {durable.current=false;warn('Marks could not be read from this browser. The original is unchanged.');}
    }
    read();
    const update=(e:StorageEvent)=>{if(!e.key||e.key.startsWith(storage)) read();};
    window.addEventListener('storage',update);
    return ()=>window.removeEventListener('storage',update);
  },[storage,page]);
  useLayoutEffect(()=>{
    const canvas=draw.current;
    if(!canvas) return;
    canvas.width=original.width;canvas.height=original.height;paint(canvas,lines);
  },[lines,original]);
  function commit(stroke:Stroke) {
    try {
      localStorage.setItem(storage+stroke.id,JSON.stringify(stroke));
      setLines(prev=>[...prev,stroke]);pick(false);
    } catch {
      warn('Storage is full or blocked. This mark couldn’t be saved. Download a marked copy before leaving.');
      durable.current=false;setLines(prev=>[...prev,stroke]);pick(false);
    }
  }
  function trace(e:PointerEvent<HTMLCanvasElement>) {
    if(!tool||!mayWrite()) return;
    const canvas=e.currentTarget;
    if(e.type==='pointerdown'&&e.button===0&&!active.current) {
      canvas.setPointerCapture(e.pointerId);
      active.current={pointer:e.pointerId,stroke:{id:crypto.randomUUID(),tool,page,points:[],at:Date.now()}};
    }
    if(active.current?.pointer!==e.pointerId) return;
    const {stroke}=active.current;
    const rect=canvas.getBoundingClientRect();
    const norm=(v:number)=>Math.min(1,Math.max(0,v));
    stroke.points.push([norm((e.clientX-rect.left)/rect.width),norm((e.clientY-rect.top)/rect.height)]);
    if(e.type==='pointerup'||stroke.points.length>=4096) {
      active.current=undefined;
      commit(stroke);return;
    }
    canvas.getContext('2d')!.clearRect(0,0,canvas.width,canvas.height);
    paint(canvas,[...lines,stroke]);
  }
  function cancel(e:PointerEvent<HTMLCanvasElement>) {
    if(e.pointerId!==active.current?.pointer) return;
    active.current=undefined;setLines(prev=>[...prev]);
  }
  function undo() {
    const last=lines.at(-1);
    if(!last||!mayWrite()) return;
    try {
      localStorage.removeItem(storage+last.id);
      setLines(prev=>prev.filter(row=>row.id!==last.id));pick(false);
    } catch {warn('Couldn’t remove the mark. Check storage access.');}
  }
  async function download() {
    if(busy) return;
    wait(true);
    try {
      const data=await pageCopy(original,selected?lines:[]);
      if(!draw.current) return;
      const link=document.createElement('a');
      link.href=URL.createObjectURL(new Blob([data],{type:'application/pdf'}));
      link.download=filename.replace(/\.pdf$/i,'')+'-page-'+page+(selected?'-marked':'-clean')+'.pdf';
      link.click();
      setTimeout(()=>URL.revokeObjectURL(link.href),30000);
    } catch {warn('Unable to export this page. Your original is unchanged.');}
    finally {wait(false);}
  }
  return <>
    <canvas className="pdf-layer" ref={draw} aria-label={'Marks on PDF page '+page}
      style={{touchAction:tool?'none':'auto',cursor:tool?'crosshair':'auto'}}
      onPointerDown={trace} onPointerMove={trace} onPointerUp={trace} onPointerCancel={cancel} onLostPointerCapture={cancel}/>
    <div className="pdf-options">
      <div className="desk-actions">
        {(['pen','highlight'] as const).map(mode=><button key={mode} className="icon" disabled={!mayWrite()}
          aria-label={mode==='pen'?'PDF pen':'PDF highlighter'} aria-pressed={tool===mode}
          onClick={()=>useTool(tool===mode?undefined:mode)}>{mode==='pen'?<PenLine/>:<Highlighter/>}</button>)}
        <button className="icon" disabled={!mayWrite()||!lines.length} aria-label="Undo last PDF mark" onClick={undo}><Undo2/></button>
        <small aria-live="polite">{lines.length===1?'1 mark':lines.length+' marks'} on page {page}</small>
      </div>
      {error&&<p role="alert">{error}</p>}
      {tool&&<small>Draw on the page. Select the tool again to scroll by touch.</small>}
      <label><input type="checkbox" disabled={busy||!lines.length} checked={selected&&!!lines.length}
        onChange={e=>pick(e.currentTarget.checked)}/> Include my marks in this copy</label>
      <button className="btn" disabled={busy} onClick={download}><Download/>{busy?'Preparing page…':'Download page '+page+' PDF'}</button>
    </div>
  </>;
}
