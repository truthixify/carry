import {useEffect,useRef,useState,type FormEvent} from 'react';
import {CloudOff,ShieldCheck,Trash2} from 'lucide-react';
import {type Account,displayTitle} from '../../lib/carry/contract';
import {isAnnotation} from '../../lib/carry/document';
import {projectTitle} from '../../lib/carry/projects';
import {linkedFile,sizeLabel,type SourceView,type SourceMeta} from '../../lib/carry/sources';
import type {Desk} from './use-desk';
import {call} from '../carry-client';
import {hasPrepared,inspectPack,localSource,promote,removePrepared,storedPlan,unlock,verifySource,type Unlocked,type Pack,type FilePointer} from './offline-archive';
import {checkShell,installShell,shellPlan,type Shell} from './offline-shell';
import {Logo} from '../components/common';
import './offline.css';

const bytes=(v:unknown)=>new TextEncoder().encode(JSON.stringify(v)).byteLength;
const time=(ms:number)=>new Date(ms).toLocaleString();
const errorText=(e:unknown)=>e instanceof DOMException&&e.name==='QuotaExceededError'?'Browser storage is full. Free space and retry.':
  e instanceof Error?e.message:'Check browser storage and try again.';
function status(open:Unlocked,online?:Account) {
  if(open.missing.length) return 'Incomplete. Missing or unreadable files · '+open.missing.map(f=>f.name).join(', ')+'. Your notes can still open.';
  const {pack}=open;
  const space=pack.account.spaces[0];
  if(online&&(!online.spaces.some(s=>s.id===space.id)||pack.account.notes.some(n=>!online.notes.some(v=>v.id===n.id&&v.revision===n.revision))||
    online.notes.some(v=>v.space===space.id&&!pack.account.notes.some(n=>n.id===v.id))||
    pack.account.library?.files?.some(f=>!online.library?.files?.some(m=>m.file===f.file&&m.revision===f.revision)))) {
    return 'Outdated copy. Prepare again to get current revisions. Local drafts stay separate.';
  }
  return 'Ready offline · '+space.title+' · '+pack.required.length+' files · Reconnect by '+time(pack.until)+'.';
}
export function OfflineStart({again,accept}:{again:()=>void;accept:(open:Unlocked)=>void}) {
  const [phrase,input]=useState('');
  const [warning,fail]=useState('');
  const [busy,wait]=useState(false);
  const [available]=useState(hasPrepared);
  async function open(e:FormEvent) {
    e.preventDefault();if(busy) return;wait(true);fail('');
    try {
      const pack=await unlock(phrase);
      accept(pack);
    } catch(e) {fail(errorText(e));}
    finally {wait(false);}
  }
  return <main className="loading"><Logo/><section className="offline-start">
    <CloudOff/><h1>{available?'Open a local copy':'You’re offline'}</h1>
    {available?<form className="project-form" onSubmit={open}>
      <p>Enter the offline phrase you chose on this device. Your sign-in password stays separate.</p>
      <label>Offline phrase<input type="password" autoComplete="off" value={phrase} onChange={e=>input(e.target.value)}/></label>
      <button className="btn primary" disabled={!phrase||busy}>{busy?'Checking files…':'Unlock project'}</button>
    </form>:<p>No active copy is available. Reconnect and sign in to open your drafts or prepare this browser.</p>}
    {warning&&<p role="alert">{warning}</p>}
    <button className="text-btn" onClick={again}>Try connecting again</button>
  </section></main>;
}
export function OfflinePanel({desk:d}:{desk:Desk}) {
  const a=d.data;
  const [project,choose]=useState(d.space?.id??a.spaces[0]?.id??'');
  const [goal,describe]=useState('Read and revise');
  const [minutes,duration]=useState('25');
  const [limit,budget]=useState('10');
  const [extras,include]=useState<string[]>([]);
  const [phrase,enter]=useState('');
  const [confirm,repeat]=useState('');
  const [personal,allow]=useState(false);
  const [shell,plan]=useState<Shell>();
  const [shellReady,ready]=useState(false);
  const [available,capacity]=useState<number>();
  const [prior,previous]=useState<Awaited<ReturnType<typeof storedPlan>>>();
  const [opened,display]=useState<Unlocked>();
  const [message,notice]=useState('');
  const [error,warn]=useState('');
  const [loading,work]=useState(false);
  const [removing,ask]=useState(false);
  const [retry,check]=useState(0);
  const task=useRef<AbortController|undefined>(undefined);
  const staged=useRef(new Map<string,SourceView>());
  const space=a.spaces.find(s=>s.id===project);
  const notes=a.notes.filter(n=>n.space===project);
  const files=a.library?.files?.filter(m=>m.space===project)??[];
  const chosen=new Map<string,FilePointer>();
  const problems=new Set<string>();
  function requireFile(file:string,revision:string,meta?:Pick<SourceMeta,'name'|'digest'|'bytes'>) {
    const current=files.find(f=>f.file===file);
    const match=revision===current?.revision?current:meta;
    if(!current||current.provider!=='local'||!match?.digest||!match.bytes) {
      problems.add(current?.name??meta?.name??'Referenced file');return;
    }
    chosen.set(file+':'+revision,{space:project,file,revision,name:current.name,bytes:match.bytes,digest:match.digest});
  }
  for(const note of notes) for(const b of note.blocks) {
    if(linkedFile(b)) requireFile(b.file,b.revision,b);
    if(isAnnotation(b)&&b.evidence) requireFile(b.evidence.file,b.evidence.revision);
  }
  const required=new Set([...chosen.values()].map(r=>r.file));
  for(const file of files) if(extras.includes(file.file)) requireFile(file.file,file.revision,file);
  const readings=[...chosen.values()];
  const total=readings.reduce((n,f)=>n+f.bytes,0);
  const remembered=readings.reduce((n,f)=>n+(staged.current.has(f.digest+f.file+f.revision)?f.bytes:0),0);
  const appBytes=shellReady?0:shell?.files.reduce((n,f)=>n+f.bytes,0)??0;
  const spaceNeeded=bytes(notes)+bytes(space??{})+Math.ceil(total*1.6)+appBytes;
  const excess=total-Math.floor(Number(limit)*1000000);
  const needsAccess=problems.size>0;
  const goodForm=space&&personal&&phrase.trim().length>=10&&phrase===confirm&&goal.trim()&&Number(minutes)>=1&&
    Number(minutes)<=1440&&Number(limit)>0&&excess<=0&&(available===undefined||available>=spaceNeeded)&&!needsAccess;
  useEffect(()=>{
    let alive=true;
    async function load() {
      try {
        const entry=await storedPlan(a);
        if(alive) previous(entry);
        const estimate=await navigator.storage?.estimate?.();
        if(alive&&estimate?.quota!==undefined) capacity(Math.max(0,estimate.quota-(estimate.usage??0)));
        const valid=await checkShell();
        if(alive) ready(valid);
        if(!d.online) return;
        const next=await shellPlan();
        if(alive) plan(next);
      } catch(e) {if(alive) warn(errorText(e));}
    }
    void load();
    return ()=>{alive=false;};
  },[a.owner,a.device,retry,d.online]);
  useEffect(()=>()=>{task.current?.abort();},[]);
  async function verify() {
    if(!prior||loading) return;
    work(true);warn('');notice('');display(undefined);
    try {
      if(!await checkShell()) throw Error('The offline reader has missing files. Reconnect and prepare it again.');
      const value=await inspectPack(a,phrase,prior);
      display(value);
    } catch(e) {warn(errorText(e));} finally {work(false);}
  }
  async function prepare(e:FormEvent) {
    e.preventDefault();
    if(loading||!space||!shell||!goodForm||!d.online) return;
    const controller=task.current=new AbortController(),signal=controller.signal;
    work(true);warn('');notice('Checking the reader…');display(undefined);
    let transferred=0;
    try {
      const first=(await call({action:'read'})).data;
      if(!first?.offlineUntil||first.owner!==a.owner||first.device!==a.device||first.cursor!==a.cursor)
        throw Error('The workspace changed. Check sync and try again.');
      const original=prior?.id;
      const installed=await installShell(shell,n=>notice('Preparing reader · '+sizeLabel(n)),signal);
      const views:SourceView[]=[];
      for(const f of readings) {
        signal.throwIfAborted();
        const key=f.digest+f.file+f.revision;
        notice('Checking '+f.name+' · '+(views.length+1)+' of '+readings.length);
        const query={action:'readSource' as const,owner:a.owner,space:project,file:f.file,revision:f.revision};
        let row=staged.current.get(key);
        if(!row) {
          const existing=await localSource({...query,include:'original'}).catch(()=>undefined);
          const info=(await call({...query,include:'details'})).sourceFile;
          if(!info?.details||info.meta.digest!==f.digest) throw Error('Recheck '+f.name+'. Its revision is unavailable.');
          signal.throwIfAborted();
          const data=existing?.data??(await call({...query,include:'original'})).sourceFile?.data;
          if(!existing?.data) transferred+=f.bytes;
          row={...info,data};
          try {await verifySource(row,f);} catch {throw Error('This browser could not open '+f.name+'. Retry it or remove the optional file.');}
          staged.current.set(key,row);
        }
        views.push(row);
      }
      signal.throwIfAborted();
      const current=(await call({action:'read'})).data;
      if(current?.owner!==a.owner||current.device!==a.device||current.cursor!==a.cursor) throw Error('A revision changed during preparation. Recheck the project and retry.');
      const library:Account['library']={closed:[],activity:[],files:files.filter(m=>readings.some(f=>f.file===m.file))};
      const account:Account={version:1,name:a.name,owner:a.owner,identity:a.identity,device:a.device,devices:[],spaces:[space],
        notes,reviews:[],cursor:'offline',worker:{status:'disabled'},library,offlineUntil:first.offlineUntil};
      const pack:Pack={v:1,created:Date.now(),until:first.offlineUntil,account,required:readings,goal:goal.trim(),minutes:Number(minutes)};
      notice('Opening each saved copy from this browser…');
      const result=await promote(pack,phrase,views,original,signal);
      display(result);notice('Downloaded '+sizeLabel(transferred)+' of originals and '+sizeLabel(installed)+' of reader files. Drafts sync separately.');
      previous(await storedPlan(a));ready(true);enter('');repeat('');allow(false);staged.current.clear();
    } catch(e) {notice('');warn(signal.aborted?'Stopped. Completed files can be reused while this panel stays open.':errorText(e));}
    finally {task.current=undefined;work(false);}
  }
  return <div className="offline-options">
    <p>On your own device, keep one project available for up to 24 hours. Opening a copy requires an offline phrase. Signing out locks it.</p>
    <p className="muted">Private windows and low storage can erase local work. Existing drafts, captures and PDF marks use this browser’s ordinary storage. Avoid shared computers.</p>
    {prior&&<section className="offline-check">
      <h3>Saved copy</h3><p>Reconnect by {time(prior.expires)}. Preparing a new copy replaces this one after verification.</p>
      <div className="desk-actions"><button className="btn" disabled={loading||!phrase} onClick={verify}>Check saved copy</button>
        {!removing?<button className="text-btn" disabled={loading} onClick={()=>ask(true)}><Trash2/>Remove copy</button>:
          <button className="btn danger" disabled={loading} onClick={async()=>{
            try {await removePrepared(a.owner,a.device);previous(undefined);display(undefined);notice('Offline project removed. Local drafts and original files are unchanged.');ask(false);}
            catch(e) {warn(errorText(e));}
          }}>Remove only offline project</button>}</div>
    </section>}
    {opened&&<p role="status" className="desk-warning">{status(opened,a)}</p>}
    {message&&<p role="status">{message}</p>}
    {error&&<p role="alert">{error} <button className="text-btn" onClick={()=>{warn('');check(v=>v+1);}}>Check storage again</button></p>}
    <form className="project-form" onSubmit={prepare}>
      <label>Offline phrase<input autoComplete="off" type="password" maxLength={180} value={phrase} onChange={e=>enter(e.target.value)} placeholder="At least 10 characters"/></label>
      {!d.online&&<p>Reconnect to update the project or restore missing files.</p>}
      {!space&&!a.spaces.length?<p>Create your first project or save a note before preparing it offline.</p>:<>
        <label>Project<select disabled={loading} value={project} onChange={e=>{choose(e.target.value);include([]);}}>
          {a.spaces.map(s=><option key={s.id} value={s.id}>{projectTitle(a.spaces,s)}</option>)}</select></label>
        <label>Goal<input maxLength={120} value={goal} onChange={e=>describe(e.target.value)}/></label>
        <div className="offline-budget">
          <label>Minutes<input type="number" min="1" max="1440" value={minutes} onChange={e=>duration(e.target.value)}/></label>
          <label>Originals limit (MB)<input type="number" min=".001" max="500" step=".001" value={limit} onChange={e=>budget(e.target.value)}/></label>
        </div>
        <details><summary>{notes.length} saved notes, including their paper pages</summary>
          {notes.map(n=><p key={n.id}>{displayTitle(n)} · Revision {n.revision}</p>)}</details>
        {files.map(f=><label className="offline-pick" key={f.file}>
          <input type="checkbox" checked={required.has(f.file)||extras.includes(f.file)} disabled={required.has(f.file)||f.provider!=='local'||loading}
            onChange={e=>include(e.target.checked?[...extras,f.file]:extras.filter(id=>id!==f.file))}/>
          <span>{f.name}<small>{f.provider!=='local'?'Online access required':required.has(f.file)?'Required by a note':'Optional'} · {sizeLabel(f.bytes)}</small></span>
        </label>)}
        {needsAccess&&<p role="alert">Reconnect or choose a different project. These linked revisions need online access · {[...problems].join(', ')}</p>}
        <small>{sizeLabel(total)} of originals · {sizeLabel(remembered)} checked during this attempt · Reader {shellReady?'installed':shell?sizeLabel(appBytes):'checking…'}.
          Storage estimate {sizeLabel(spaceNeeded)}. {available===undefined?'Browser quota unknown.':sizeLabel(available)+' available.'} Transfer encoding and file previews use extra data.</small>
        {excess>0&&<p role="alert">Over the originals limit by {excess.toLocaleString()} bytes. Remove optional files or increase the limit.</p>}
        {!!extras.length&&<button type="button" className="text-btn" disabled={loading} onClick={()=>include([])}>Remove optional files</button>}
        {available!==undefined&&available<spaceNeeded&&<p role="alert">Not enough browser storage. Free space or choose a smaller project.</p>}
        <label>Confirm offline phrase<input type="password" autoComplete="off" maxLength={180} value={confirm} onChange={e=>repeat(e.target.value)}/></label>
        {confirm&&phrase!==confirm&&<p role="alert">The phrases don’t match.</p>}
        <label className="offline-pick"><input type="checkbox" checked={personal} onChange={e=>allow(e.target.checked)}/> This is my personal device</label>
        <div className="desk-actions">
          <button className="btn primary" disabled={loading||!goodForm||!shell||!d.online}><ShieldCheck/>Prepare offline</button>
          {loading&&task.current&&<button className="btn" type="button" onClick={()=>task.current?.abort()}>Stop</button>}
        </div>
      </>}
    </form>
  </div>;
}
export {status as packStatus};
