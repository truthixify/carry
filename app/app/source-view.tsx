import { eligibleBrief } from '../../lib/carry/preparation';
import { useEffect, useRef, useState } from 'react';
import { ArrowLeftRight, ChevronLeft, ChevronRight, Download, Paperclip, Play, Search, Upload } from 'lucide-react';
import type { SourceDetails, SourceFile, SourceMeta, SourceView } from '../../lib/carry/sources';
import { filePicker, locateCell, sizeLabel } from '../../lib/carry/sources';
import { displayTitle } from '../../lib/carry/contract';
import { PDFReader } from './pdf-reader';
import { call } from '../carry-client';
import type { Desk } from './use-desk';

function PageBar({page,total,go}:{page:number;total:number;go:(v:number)=>void}) {
  return total>1?<div className="source-pages">
    <button className="icon" aria-label="Previous results" disabled={page===0} onClick={()=>go(page-1)}><ChevronLeft/></button>
    <small>{page+1} / {total}</small>
    <button className="icon" aria-label="Next results" disabled={page>=total-1} onClick={()=>go(page+1)}><ChevronRight/></button>
  </div>:null;
}
export function Contents({data,query}:{data:SourceDetails;query:string}) {
  const [page,setPage]=useState(0);
  const [key,setKey]=useState(0),[value,setValue]=useState(1);
  const n=20;
  const locations=data.locations.filter(l=>(l.text+' '+l.label+' '+(l.heading??'')).toLowerCase().includes(query.toLowerCase()));
  const total=Math.ceil(locations.length/n);
  const visible=locations.slice(page*n,(page+1)*n);
  if(!data.locations.length) return null;
  if(!visible.length) return <p className="muted">No matches in this revision.</p>;
  return <div className="source-data">
    {data.headers&&data.rows?<>
      {data.headers.length>1&&<div className="source-pair project-form">
        <label>Row key<select value={key} onChange={e=>setKey(Number(e.target.value))}>
          {data.headers.map((h,i)=><option key={i} value={i}>{h}</option>)}</select></label>
        <label>Value column<select value={value} onChange={e=>setValue(Number(e.target.value))}>
          {data.headers.map((h,i)=><option key={i} value={i}>{h}</option>)}</select></label>
      </div>}
      <div className="source-grid" tabIndex={0} role="region" aria-label="Data table">
        <table><thead><tr><th scope="col">Row</th>
          {data.headers.map((h,i)=><th key={i} scope="col" className={key===i||value===i?'picked':''}>{h}</th>)}
        </tr></thead><tbody>{visible.map(l=><tr key={l.row}><th scope="row">{l.row}</th>
          {data.rows![l.row!-2].map((v,j)=><td className={key===j||value===j?'picked':''} key={j}>{v}</td>)}</tr>)}</tbody></table>
      </div>
    </>:visible.map(l=><div key={l.label} className="source-line">
      <small>{l.label}{l.heading&&' · '+l.heading}</small>
      <p>{l.text|| (l.page?'No embedded text on this page.':' ')}</p>
    </div>)}
    <PageBar page={page} total={total} go={setPage}/>
  </div>;
}
function Differences({a,b}:{a:SourceView;b:SourceView}) {
  const [left,right]=a.meta.capturedAt<b.meta.capturedAt?[a,b]:[b,a];
  const headers=left.details?.headers??[],rows=left.details?.rows??[];
  const [key,setKey]=useState(0),[column,setColumn]=useState(1);
  if(headers.length<2||!right.details?.headers) return null;
  const differences=[];
  for(const row of rows) {
    const address={key:headers[key],column:headers[column],row:row[key]};
    const first=locateCell(left.details!,address);
    const next=locateCell(right.details,address);
    if(first.found&&next.found&&first.value===next.value) continue;
    differences.push({row:address.row,first,next});
    if(differences.length===6) break;
  }
  return <section className="file-changes">
    <h4>{headers[column]} · Revision {left.meta.revision} → {right.meta.revision}</h4>
    {differences.length===0?<p>All earlier rows have the same value in this column.</p>:
      differences.slice(0,5).map(({row,first,next},i)=><p key={i}><strong>{row||'Blank key'}</strong>
        <span>{!first.found?first.reason:!next.found?next.reason:<>{first.value||'Blank'} → <b>{next.value||'Blank'}</b></>}</span></p>)}
    {differences.length>5&&<small>First five changes shown. Inspect both tables below for more.</small>}
    <details className="project-form"><summary>Match rows by {headers[key]}</summary>
      <div className="source-pair">
        <label>Compare using<select value={key} onChange={e=>setKey(Number(e.target.value))}>
          {headers.map((h,i)=><option key={i} value={i} disabled={i===column}>{h}</option>)}
        </select></label>
        <label>Compare column<select value={column} onChange={e=>setColumn(Number(e.target.value))}>
          {headers.map((h,i)=><option key={i} value={i} disabled={i===key}>{h}</option>)}
        </select></label>
      </div>
    </details>
  </section>;
}
export function Edition({detail,query}:{detail:SourceView;query:string}) {
  const data=detail.details!;
  return <section className="source-version">
    <h4>{detail.meta.name} · Revision {detail.meta.revision}</h4>
    <small>{new Date(detail.meta.capturedAt).toLocaleString()} · {sizeLabel(detail.meta.bytes)}
      {data.encoding&&' · '+data.encoding.toUpperCase()}{data.duration&&' · '+Math.ceil(data.duration)+' seconds'}
      {data.width&&data.height&&' · '+data.width+' × '+data.height}</small>
    <p className="source-explanation">{detail.meta.searchable}</p>
    {detail.thumbnail&&<img className="source-preview" alt={data.kind==='pdf'?'Preview of the first page':'Photo preview'}
      src={'data:image/png;base64,'+detail.thumbnail}/>}
    <Contents key={query} data={data} query={query}/>
  </section>;
}

export function SourceReader({desk:d,head,view,find}:{desk:Desk;head:SourceFile;view:SourceView;find?:string}) {
  const {meta:m,versions}=view;
  const {space,file,revision}=m;
  const select=useRef<HTMLInputElement>(null);
  const [query,setQuery]=useState(find??'');
  const [pair,setPair]=useState<SourceView>();
  const [loading,setLoading]=useState(false);
  const [media,setMedia]=useState<string>();
  const [note,setNote]=useState(d.current?.space===space?d.current.id:'');
  const [sheet,setSheet]=useState('');
  const [selection,setSelection]=useState(false);
  const [saved,setSaved]=useState('');
  const [suggestion,setSuggestion]=useState<string>();
  const [operation,setOp]=useState(()=>({...d.mutation(),block:crypto.randomUUID()}));
  const target=d.data.notes.find(n=>n.space===space&&n.id===note);
  const other=versions.find(v=>v.revision!==revision);
  const active=useRef(false);
  useEffect(()=>{active.current=true;return ()=>{active.current=false;};},[]);
  useEffect(()=>()=>{if(media) URL.revokeObjectURL(media);},[media]);

  async function retrieve(kind:'listen'|'download'|'compare',meta:SourceMeta) {
    if(loading||!d.online) return;
    setLoading(true);d.setProblem('');
    try {
      const source=await call({action:'readSource',owner:d.data.owner,file,space,revision:meta.revision,
        include:kind==='compare'?'details':'original'});
      if(!active.current) return;
      const row=source.sourceFile;
      if(!row||row.meta.digest!==meta.digest||row.meta.file!==file||row.meta.space!==space) throw Error('File changed. Reopen this revision.');
      if(kind==='compare') {setPair(row);return;}
      const bytes=Uint8Array.from(atob(row.data!),ch=>ch.charCodeAt(0));
      const sha=Array.from(new Uint8Array(await crypto.subtle.digest('SHA-256',bytes))).map(v=>v.toString(16).padStart(2,'0')).join('');
      if(!active.current) return;
      if(bytes.byteLength!==meta.bytes||sha!==meta.digest) throw Error('The download was interrupted. Try again.');
      const href=URL.createObjectURL(new Blob([bytes],{type:meta.mime}));
      if(kind==='listen') setMedia(href);
      else {
        const link=document.createElement('a');
        link.href=href;link.download=meta.name;link.click();
        setTimeout(()=>URL.revokeObjectURL(href),60000);
      }
    } catch(e) {if(active.current) d.setProblem(e instanceof Error?e.message:'Unable to load this version.');}
    finally {if(active.current) setLoading(false);}
  }

  const local=d.drafts.some(r=>r.write.note===note);
  const blocked=d.busy||!d.online||loading;
  return <div className="source-reader">
    <div className="source-actions desk-actions">
      {d.doc&&d.space?.id===space&&(d.current||d.draft)&&<button className="btn" onClick={()=>{
        d.setPanel(undefined);d.showReader.current?.({file,revision});
      }}>Read beside note</button>}
      <button className="btn" disabled={blocked} onClick={()=>retrieve('download',m)}><Download/>Download original</button>
      {d.data.library?.schedule&&eligibleBrief(m)&&revision===head.revision&&<button className="btn" disabled={blocked} onClick={()=>d.sessions(undefined,{file})}>Prepare a session</button>}
      {m.kind==='audio'&&!media&&<button className="btn" disabled={blocked} onClick={()=>retrieve('listen',m)}><Play/>Play recording</button>}
      {m.provider==='local'&&revision===head.revision&&<button className="btn" disabled={blocked} onClick={()=>select.current?.click()}><Upload/>Add revision</button>}
      <input type="file" hidden ref={select} accept={filePicker} onChange={e=>{
        const upload=e.target.files?.[0];e.target.value='';
        if(upload){d.setProblem('');d.setSourcePage({space,file,revision,upload});}
      }}/>
      <button className="btn" onClick={()=>setSelection(!selection)} disabled={blocked}><Paperclip/>Attach to note</button>
    </div>
    {media&&<audio src={media} controls autoPlay aria-label="Original audio"
      onError={()=>d.setProblem('This browser cannot play the recording. Download the original to play it elsewhere.')}/>}
    {loading&&<p role="status">Opening original…</p>}
    {selection&&<div className="project-form source-picker">
      <label>Note<select value={note} onChange={e=>{setNote(e.target.value);setSheet('');setOp({...d.mutation(),block:crypto.randomUUID()});}}>
        <option value="">Choose a saved note</option>
        {d.data.notes.filter(n=>n.space===space).map(n=><option key={n.id} value={n.id}>{displayTitle(n)}</option>)}
      </select></label>
      {target&&m.kind==='photo'&&target.pages?.some(p=>!p.removed)&&<label>Place on<select value={sheet}
        onChange={e=>{setSheet(e.target.value);setOp({...d.mutation(),block:crypto.randomUUID()});}}>
        <option value="">Document only</option>
        {target.pages.filter(p=>!p.removed).map((p,i)=><option key={p.id} value={p.id}>{p.label||'Page '+(i+1)}</option>)}
      </select></label>}
      {local&&<p>Save this note’s draft before attaching a file.</p>}
      <button className="btn primary" disabled={blocked||local||!target} onClick={async()=>{
        if(!target) return;
        const reply=await d.send({action:'attachSource',...operation,space,file,revision,note,base:target.revision,page:sheet||undefined});
        if(reply?.receipt) {
          setSuggestion(reply.receipt.decision);
          setSaved('Attached revision '+revision+' to '+displayTitle(target)+'.');
          setOp({...d.mutation(),block:crypto.randomUUID()});setSelection(false);
        }
      }}>Attach revision {revision}</button>
      {!d.data.notes.some(n=>n.space===space)&&<button className="text-btn" onClick={()=>d.create(space)}>Write a new note</button>}
    </div>}
    {saved&&<p role="status">{saved}</p>}
    {suggestion&&<p className="desk-warning">This file mentions an outside action. Nothing was sent. <button
      className="text-btn" onClick={()=>d.inbox(undefined,suggestion)}>Review suggestion</button></p>}
    {m.kind==='pdf'&&<PDFReader desk={d} meta={m}/>}
    {head.revision!==revision&&<p className="desk-warning">This is an earlier version. <button className="text-btn"
      onClick={()=>d.setSourcePage({space,file,revision:head.revision})}>Open current revision {head.revision}</button></p>}
    {other&&<div className="project-form source-pair">
      <label>Version<select value={revision} onChange={e=>d.setSourcePage({space,file,revision:e.target.value})}>
        {versions.map(m=><option value={m.revision} key={m.revision}>{m.name} · Revision {m.revision}</option>)}
      </select></label>
      {pair?<label>Compare with<select value={pair.meta.revision} onChange={e=>{
        const other=versions.find(m=>m.revision===e.target.value);
        if(other) void retrieve('compare',other);else setPair(undefined);
      }}>
        <option value="">No comparison</option>{versions.filter(m=>m.revision!==revision).map(m=>
          <option value={m.revision} key={m.revision}>{m.name} · Revision {m.revision}</option>)}
      </select></label>:<button className="btn" disabled={blocked} onClick={()=>retrieve('compare',other)}><ArrowLeftRight/>Compare revisions</button>}
    </div>}
    {pair&&<Differences key={pair.meta.revision} a={view} b={pair}/>}
    {!!view.details?.locations.length&&<div className="desk-search"><Search/>
      <input type="search" placeholder="Find a passage" aria-label="Find in file" value={query} onChange={e=>setQuery(e.target.value)}/>
    </div>}
    <div className={pair?'source-pair source-comparison':'source-comparison'}>
      <Edition detail={view} query={query}/>
      {pair&&<Edition key={pair.meta.revision} detail={pair} query={query}/>}
    </div>
    <details className="source-foot"><summary>File details</summary>
      <p>Origin · {m.provider==='local'?'Local upload':m.provider==='box'?'Box':'Box sample'}</p>
      <p>{m.bytes.toLocaleString()} bytes · {m.mime}</p>
      <p>SHA-256 · <code>{m.digest}</code></p>
    </details>
  </div>;
}
