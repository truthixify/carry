import { useEffect, useRef, useState } from 'react';
import { ArrowLeft, ChevronRight, File, FileAudio, FileImage, FileText, Search, Table2, Upload } from 'lucide-react';
import { call } from '../carry-client';
import { fileKind, filePicker, maxFileBytes, sizeLabel,
  type SourceFile, type SourceImport, type SourceMatch, type SourceMeta, type SourceView } from '../../lib/carry/sources';
import { projectTitle } from '../../lib/carry/projects';
import type { Desk, SourcePage } from './use-desk';
import { Connections } from './box-panel';
import { SourceReader } from './source-view';

function open(d:Desk,page:SourcePage,from?:HTMLElement) {
  d.setProblem('');
  d.sources(from,page);
}
function Icon({file}:{file:SourceMeta}) {
  switch(file.kind) {
    case 'csv':return <Table2/>;
    case 'audio':return <FileAudio/>;
    case 'photo':return <FileImage/>;
    default:return <FileText/>;
  }
}
export function SourceList({desk:d,space}:{desk:Desk;space:string}) {
  const [q,setQuery]=useState('');
  const [hits,setHits]=useState<SourceMatch[]>();
  const [issue,error]=useState('');
  const select=useRef<HTMLInputElement>(null);
  const files=d.data.library?.files?.filter(f=>f.space===space)??[];
  useEffect(()=>{
    setHits(undefined);error('');
    if(!q.trim()) return;
    let current=true;
    const t=setTimeout(async()=>{
      try {
        const response=await call({action:'findSources',owner:d.data.owner,space,query:q.trim()});
        if(current) setHits(response.matches??[]);
      } catch {if(current) error('Search is unavailable right now. Reconnect to search inside files.');}
    },220);
    return ()=>{current=false;clearTimeout(t);};
  },[space,d.data.owner,d.data.cursor,q]);
  return <section className="source-list">
    <div className="project-search">
      <div className="desk-search"><Search/><input type="search" aria-label="Search files in this project"
        placeholder="Search files" maxLength={200} value={q} onChange={e=>setQuery(e.target.value)}/></div>
      <button className="btn primary" disabled={d.busy} onClick={()=>select.current?.click()}><Upload/>Add file</button>
      <input type="file" hidden ref={select} accept={filePicker} onChange={e=>{
        const upload=e.target.files?.[0];e.target.value='';
        if(upload) open(d,{space,upload},select.current?.previousElementSibling as HTMLElement);
      }}/>
    </div>
    <Connections desk={d} space={space}/>
    {issue&&<p role="alert">{issue}</p>}
    {q.trim()?<>
      {hits?.map((m,i)=><button className="source-row" key={i} onClick={e=>open(d,{space,file:m.file,revision:m.revision,find:q.trim()},e.currentTarget)}>
        <File/><span><strong>{m.name} · {m.where}</strong><small>{m.excerpt}</small></span><ChevronRight/></button>)}
      {!issue&&<p className="muted" role="status">{!hits?'Searching…':!hits.length?'No matching files in this project.':hits.length===50?'Showing the first 50 matches.':''}</p>}
    </>:files.length?files.map(f=><button key={f.file} className="source-row" onClick={e=>open(d,{space,file:f.file,revision:f.revision},e.currentTarget)}>
      <Icon file={f}/><span><strong>{f.name}</strong>
        <small>{sizeLabel(f.bytes)} · Revision {f.revision} · {new Date(f.capturedAt).toLocaleDateString()}{
          f.provider==='local'?'':f.provider==='box'?' · Box':' · Box sample'}</small></span><ChevronRight/>
    </button>):<div className="source-empty"><h3>Keep a source with your notes</h3>
      <p>Add a PDF, text, Markdown, CSV, photo or recording. You can return to the original after you edit your notes.</p>
    </div>}
  </section>;
}

export async function base64(file:File) {
  const data=new Uint8Array(await file.arrayBuffer());
  let value='';
  for(let i=0;i<data.length;i+=0x6000) value+=String.fromCharCode(...data.subarray(i,i+0x6000));
  return {data:btoa(value),sha256:Array.from(new Uint8Array(await crypto.subtle.digest('SHA-256',data)))
    .map(b=>b.toString(16).padStart(2,'0')).join('')};
}

function Import({desk:d,space,upload,previous,cancel}:{desk:Desk;space:string;upload:File;previous?:SourceFile;cancel:()=>void}) {
  const [newProject]=useState(()=>d.mutation());
  const [operation,setOperation]=useState(()=>d.mutation());
  const [id]=useState(()=>previous?.file??crypto.randomUUID());
  const [charset,setCharset]=useState<SourceImport['charset']>('auto');
  const [loading,setLoading]=useState(false);
  const [attempted,attempt]=useState(false);
  const mounted=useRef(false);
  useEffect(()=>{mounted.current=true;return ()=>{mounted.current=false;};},[]);
  const mime=fileKind(upload.name);
  const project=d.data.spaces.find(s=>s.id===space);
  const invalid=upload.size>maxFileBytes?'Choose a file up to 8 MB. The saved files are unchanged.':
    !upload.size?'This file is empty. Choose a different copy.':!mime?'This file type is unsupported. Choose a PDF, text, Markdown, CSV, photo or recording.':
    upload.name.length>240?'Shorten the filename to 240 characters or fewer.':'';
  async function save() {
    if(loading||d.busy||invalid||!d.online) return;
    setLoading(true);attempt(true);d.setProblem('');
    try {
      const content=await base64(upload);
      if(!mounted.current) return;
      if(!project&&!await d.send({action:'space',...newProject,space,title:'My notes'})) return;
      if(!mounted.current) return;
      const result=await d.send({action:'importSource',...operation,file:id,space,name:upload.name,
        previous:previous?.revision,charset,bytes:upload.size,...content});
      if(!mounted.current||!result?.receipt?.fileRevision) return;
      open(d,{space,file:id,revision:result.receipt.fileRevision});
    } catch {if(mounted.current) d.setProblem('The file could not be read. Check access and try again.');}
    finally {if(mounted.current) setLoading(false);}
  }
  return <div className="project-form source-import">
    <h3>{previous?'Add a revision':'Add a file'}</h3>
    <div className="source-row"><File/><span><strong>{upload.name}</strong>
      <small>{sizeLabel(upload.size)} · {mime||'Unrecognized format'}</small></span></div>
    {invalid?<p role="alert">{invalid}</p>:<>
      <p>Save the unchanged original to <strong>{project?projectTitle(d.data.spaces,project):'My notes (new project)'}</strong>.
        {previous?' Revision '+previous.revision+' stays available to compare.':''} Carry will check the file and show what you can search.</p>
      {mime.startsWith('text/')&&<label>Text encoding<select value={charset} disabled={loading||d.busy} onChange={e=>{
        setCharset(e.target.value as SourceImport['charset']);setOperation(d.mutation());attempt(false);d.setProblem('');
      }}>
        <option value="auto">Detect UTF-8 or UTF-16</option>
        <option value="utf-8">UTF-8</option><option value="utf-16le">UTF-16 LE</option>
        <option value="utf-16be">UTF-16 BE</option><option value="windows-1252">Windows 1252</option>
      </select></label>}
    </>}
    {loading&&<div role="status"><progress aria-label="Saving original"/> {d.busy?'Sending to workspace and checking contents…':'Reading file on this device…'}</div>}
    <div className="desk-actions">
      {!invalid&&<button className="btn primary" disabled={loading||d.busy||!d.online} onClick={save}>
        {loading?'Checking file…':attempted?'Retry upload':previous?'Save new revision':'Save original'}
      </button>}
      <button className="btn" disabled={d.busy} onClick={cancel}>Cancel</button>
    </div>
  </div>;
}

export function SourcePanel({desk:d,page}:{desk:Desk;page:SourcePage}) {
  const {space,file,revision,upload}=page;
  const [view,setView]=useState<SourceView>();
  const [attempt,again]=useState(0);
  const [failed,error]=useState('');
  const head=d.data.library?.files?.find(m=>m.space===space&&m.file===file);
  const item=view?.meta.file===file&&view?.meta.revision===revision&&view?.meta.space===space?view:undefined;
  useEffect(()=>{
    setView(undefined);error('');
    if(!file||!head||upload) return;
    let current=true;
    call({action:'readSource',owner:d.data.owner,space,file,revision,include:'details'})
      .then(r=>{if(current) setView(r.sourceFile);})
      .catch(e=>{if(current) error(e.message??'Cannot open this revision.');});
    return ()=>{current=false;};
  },[space,file,revision,d.data.owner,head?.file,upload,attempt]);
  if(upload) return <Import desk={d} key={space+upload.name} space={space} upload={upload} previous={head}
    cancel={()=>open(d,{space,file,revision})}/>;
  if(file) return <>
    <button className="text-btn decision-back" onClick={()=>open(d,{space})}><ArrowLeft/> Project files</button>
    {!head?<p>The source is unavailable. It may have moved or access may have ended.</p>:
      failed?<><p role="alert">{failed}</p><button className="btn" onClick={()=>again(n=>n+1)}>Retry</button></>:
      item?<SourceReader key={file+':'+revision} desk={d} head={head} view={item} find={page.find}/>:
      <p role="status">Opening file…</p>}
  </>;
  return <>
    {d.data.spaces.length>0&&<label className="project-form">Project<select value={space} onChange={e=>open(d,{space:e.target.value})}>
      {d.data.spaces.map(s=><option value={s.id} key={s.id}>{projectTitle(d.data.spaces,s)}</option>)}
    </select></label>}
    <SourceList key={space} desk={d} space={space}/>
  </>;
}
