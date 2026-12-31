import { useLayoutEffect, useEffect, useRef, useState, type CSSProperties,type ReactNode } from 'react';
import { ArrowUpRight, Files, PanelRight, X } from 'lucide-react';
import type { Desk } from './use-desk';
import type { SourceView } from '../../lib/carry/sources';
import { call } from '../carry-client';
import { PDFReader } from './pdf-reader';
import { Edition } from './source-view';
import { ActivityRow } from './decision-center';
import './reading-pane.css';

type Pin={file:string;revision:string};
type State={mode?:'source'|'activity';width:number;source?:Pin};
const limit=(v:number)=>Number.isFinite(v)?Math.max(29,Math.min(57,Math.round(v))):41;
function stored(key:string):State {
  try {
    const v=JSON.parse(sessionStorage.getItem(key)??'null');
    if(v) return {mode:v.mode==='source'||v.mode==='activity'?v.mode:undefined,width:limit(v.width),
      source:typeof v.source?.file==='string'&&/^\d{1,30}$/.test(v.source?.revision)?v.source:undefined};
  } catch {}
  return {width:41};
}
function save(key:string,value:unknown) {
  try {sessionStorage.setItem(key,JSON.stringify(value));} catch {}
}

export function ReadingDesk({desk:d,children}:{desk:Desk;children:ReactNode}) {
  const {doc,space}=d;
  const key=['carry:reading',d.data.owner,d.windowId,space?.id??'',doc??d.focus??'home'].join(':');
  const [state,setState]=useState(()=>stored(key));
  const main=useRef<HTMLDivElement>(null);
  const frame=useRef<HTMLDivElement>(null);
  const grip=useRef<HTMLDivElement>(null);
  const supported=!!doc&&!!space&&!!(d.current||d.draft);
  const visible=supported&&!!state.mode;
  const [stacked,stack]=useState(false);
  const [drop,hover]=useState(false);
  const files=d.data.library?.files?.filter(f=>f.space===space?.id)??[];
  const picked=files.find(f=>f.file===state.source?.file);
  const activity=d.decisions.filter(item=>item.space===space?.id);
  function change(values:Partial<State>) {
    const next={...state,...values};
    setState(next);save(key,next);
  }
  function show(source?:Pin) {
    change({mode:'source',source:source??state.source});
    requestAnimationFrame(()=>grip.current?.focus());
  }
  function hide() {
    change({mode:undefined});
    requestAnimationFrame(()=>document.getElementById('desk-reference')?.focus());
  }
  useLayoutEffect(()=>{
    d.showReader.current=show;
    return ()=>{d.showReader.current=undefined;};
  });
  useLayoutEffect(()=>{
    const frameNode=frame.current!;
    const observer=new ResizeObserver(()=>stack(frameNode.clientWidth<755));
    observer.observe(frameNode);
    return ()=>observer.disconnect();
  },[]);
  useLayoutEffect(()=>{
    const scroller=main.current!;
    try {scroller.scrollTop=Number(sessionStorage.getItem(key+':scroll'))||0;} catch {}
    const store=()=>save(key+':scroll',scroller.scrollTop);
    scroller.addEventListener('scroll',store);
    return ()=>{scroller.removeEventListener('scroll',store);};
  },[key]);
  return <div ref={frame} className={'reading-frame'+(visible?' open':'')+(stacked?' stacked':'')}
    style={{'--reading-size':state.width+'%'} as CSSProperties}
    onDragOver={e=>{
      if(!e.dataTransfer.types.includes('Files')) return;
      e.preventDefault();
      e.dataTransfer.dropEffect=d.busy?'none':'copy';
      hover(!d.busy);
    }} onDragLeave={e=>{if(!e.currentTarget.contains(e.relatedTarget as Node|null)) hover(false);}}
    onDrop={e=>{
      if(!e.dataTransfer.types.includes('Files')) return;
      e.preventDefault();hover(false);
      if(d.busy) return;
      const files=e.dataTransfer.files;
      if(files.length!==1) {d.setProblem('Choose one file at a time to confirm its project and revision.');return;}
      d.sources(undefined,{space:space?.id??crypto.randomUUID(),upload:files[0]});
    }}>
    <div ref={main} className="desk-scroll" id="desk-writing">{children}</div>
    {drop&&<div className="reading-drop"><Files/>Drop to review a file before saving it</div>}
    {visible&&<>
      <div className="reading-grip" role="separator" ref={grip} tabIndex={0} aria-label="Resize reference pane"
        aria-controls="desk-writing desk-reference-pane" aria-orientation={stacked?'horizontal':'vertical'}
        aria-valuenow={state.width} aria-valuemin={29} aria-valuemax={57} aria-valuetext={state.width+' percent'}
        onKeyDown={e=>{
          const delta=({ArrowLeft:2,ArrowRight:-2,ArrowUp:2,ArrowDown:-2,Home:-100,End:100} as Record<string,number>)[e.key];
          if(delta) {e.preventDefault();change({width:limit(state.width+delta)});}
          if(e.key==='Escape'||e.key==='Enter') {e.preventDefault();hide();}
        }}
        onPointerDown={e=>e.currentTarget.setPointerCapture(e.pointerId)}
        onPointerMove={e=>{
          if(!e.currentTarget.hasPointerCapture(e.pointerId)||!frame.current) return;
          const rect=frame.current.getBoundingClientRect();
          change({width:limit(100*(stacked?(rect.bottom-e.clientY)/rect.height:(rect.right-e.clientX)/rect.width))});
        }}/>
      <aside id="desk-reference-pane" aria-label="Reference pane" className="reading-dock"
        onKeyDown={e=>{if(e.key==='Escape'&&!e.defaultPrevented&&!d.panel) hide();}}>
        <header>
          <button className="text-btn" aria-pressed={state.mode==='source'} onClick={()=>change({mode:'source'})}>Sources</button>
          <button className="text-btn" aria-pressed={state.mode==='activity'} onClick={()=>change({mode:'activity'})}>Activity</button>
          <button className="icon" aria-label="Hide reference pane" onClick={hide}><X/></button>
        </header>
        {state.mode==='source'?<>
          <div className="project-form">
            <label>Project source<select value={picked?.file??''} onChange={e=>{
              const file=files.find(f=>f.file===e.target.value);
              change({source:file?{file:file.file,revision:file.revision}:undefined});
            }}>
              <option value="">Select a file</option>
              {files.map(f=><option key={f.file} value={f.file}>{f.name}</option>)}
            </select></label>
          </div>
          {state.source&&!picked&&<p role="alert">This source is no longer in this project.</p>}
          {picked&&state.source?<Reference key={picked.file+':'+state.source.revision} desk={d}
            head={picked.revision} pin={state.source} choose={source=>change({source})}/>:
            <button className="btn" onClick={e=>d.sources(e.currentTarget)}><Files/>Manage files</button>}
        </>:<>
          <h3>Project activity</h3>
          {activity.map(item=><ActivityRow key={item.id} desk={d} item={item} home/>)}
          {!activity.length&&<p>Proposals and decisions for this project will appear here.</p>}
          <button className="text-btn" onClick={e=>d.inbox(e.currentTarget)}>Open Review <ArrowUpRight/></button>
        </>}
      </aside>
    </>}
  </div>;
}

export function PaneButton({desk:d}:{desk:Desk}) {
  return <button id="desk-reference" className="icon" title="Open reference pane" aria-label="Open reference pane"
    onClick={()=>d.showReader.current?.()}><PanelRight/></button>;
}
function Reference({desk:d,pin,head,choose}:{desk:Desk;pin:Pin;head:string;choose:(p:Pin)=>void}) {
  const [view,display]=useState<SourceView>();
  const [error,warn]=useState('');
  const [tries,retry]=useState(0);
  const [query,search]=useState('');
  const {owner}=d.data,space=d.space!.id;
  const {file,revision}=pin;
  useEffect(()=>{
    let current=true;
    warn('');
    call({action:'readSource',owner,space,file,revision,include:'details'}).then(r=>{
      const v=r.sourceFile;
      if(!current) return;
      if(v?.meta.space!==space||v.meta.file!==file||v.meta.revision!==revision||!v.details) throw Error('This revision is no longer available.');
      display(v);
    }).catch(e=>{if(current) warn(e.message||'Unable to open this revision.');});
    return ()=>{current=false;};
  },[owner,space,file,revision,tries]);
  if(error) return <><p role="alert">{error}</p><button className="btn" onClick={()=>retry(tries+1)}>Retry source</button></>;
  if(!view) return <p role="status">Opening revision…</p>;
  return <>
    {head!==revision&&<p className="desk-warning">A newer file is available. <button className="text-btn"
      onClick={()=>choose({file,revision:head})}>Open revision {head}</button></p>}
    <div className="desk-actions">
      <button className="text-btn" onClick={e=>d.sources(e.currentTarget,{space,file,revision})}>File options <ArrowUpRight/></button>
    </div>
    <input aria-label="Search pinned source" type="search" placeholder="Find in source" value={query} onChange={e=>search(e.target.value)}/>
    {view.meta.kind==='pdf'&&<PDFReader desk={d} meta={view.meta}/>}
    <Edition detail={view} query={query}/>
  </>;
}
