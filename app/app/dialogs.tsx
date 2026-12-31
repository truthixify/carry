import { useEffect, useState } from 'react';
import { ChevronRight, Download, LogOut, RefreshCw, Trash2 } from 'lucide-react';
import { displayTitle, editable, firstText, type Block, type Note, type Review } from '../../lib/carry/contract';
import { Modal } from '../components/common';
import { localStorageSafeSignal } from '../sign-in';
import { call } from '../carry-client';
import { OfflinePanel } from './offline-panel';
import { PortablePanel } from './portable-panel';
import { Sessions } from './sessions';
import { CapturePanel } from './capture-panel';
import { ReadPassage, WorkspaceFinder } from './workspace-finder';
import { SavePlace, ResumePlace } from './places';
import { InkPages } from './ink';
import { download, draftStatus, savePaused } from './drafts';
import type { Desk } from './use-desk';
import { SharingCenter } from './sharing-center';
import { SourcePanel } from './source-panel';
import { DecisionCenter } from './decision-center';
import { ProjectDialog } from './project-dialog';
import { ReadDocument, ReadBlock } from './document-view';
import { canonical, isText, replaceText, visibleBlocks } from '../../lib/carry/document';

const workerStates={
  disabled:'Not connected', waiting:'Waiting for setup', provisioning:'Setting up', ready:'Ready',
  sleeping:'Sleeping', waking:'Waking up', unavailable:'Temporarily unavailable',
  capacity:'Waiting for capacity', retired:'Disconnected',
};
const titles={
  offline:'Offline project',portable:'Import & export',portableExport:'Import & export',
  sessions:'Work sessions',clips:'Quick capture',find:'Search workspace',reading:'Source passage',savePlace:'Save my place',resume:'Saved place',
  navigation:'Workspace',space:'New space',rename:'Rename space',devices:'Account & devices',
  discard:'Discard local draft?',pending:'Sync & drafts',review:'Review edits',
  sharing:'Sharing',feedback:'Feedback & sharing',invite:'Share a project',
  sources:'Files & sources',decisions:'Review & alerts',history:'Revision history',remove:'Note options',signout:'Sign out?',
};
function TextCheck({desk:d}:{desk:Desk}) {
  const {current,data:{worker},busy}=d;
  const mode=worker.checks;
  if(!mode) return null;
  const pending=worker.jobs?.find(job=>job.check && job.state==='waiting');
  if(pending) return <p role="status">{pending.running?'Counting the saved text.':
    worker.status==='capacity'?'Waiting for a free worker. Your note stays available.':
    worker.status==='unavailable'?'Waiting to retry. Your note stays available.':'Waiting for the worker.'}</p>;
  if(d.draft) return <p>Save the current note before requesting a text count.</p>;
  if(!current || !firstText(current).trim()) return <p>Open a saved note with typed text to check its length.</p>;
  if(worker.jobs?.some(j=>j.note===current.id && j.check===mode && j.revision===current.revision && j.result)) return null;
  return <div className="text-check">
    <p><strong>{displayTitle(current)}</strong> · Saved revision {current.revision}</p>
    <p>{mode==='private'?'Send the saved text shown in the editor to your private Fly.io worker for a word and character count.':'Simulate a word and character count on the test server.'} Drawings and unsaved changes stay out.</p>
    <button className="btn" disabled={busy || !d.online} onClick={()=>d.send({
      action:'countText',...d.mutation(),note:current.id,base:current.revision,mode,
    })}>{mode==='private'?'Count saved text':'Simulate text count'}</button>
  </div>;
}

export function DeskDialogs({desk:d}:{desk:Desk}) {
  const {panel,setPanel,busy,problem,opener,current,data,drafts}=d;
  const [name,setName]=useState(panel==='rename'?d.space?.title??'':'');
  const close=()=>{if(!busy) {setPanel(undefined);d.setProblem('');}};
  async function logout(everywhere=false) {
    const result=await d.send({action:'signOut',everywhere});
    if (!result) return;
    localStorageSafeSignal();
    window.location.replace(result.message?'/login?error=logout':'/');
  }
  if(!panel) return null;
  if(panel==='project'||panel==='filing'||panel==='shelf') return <ProjectDialog desk={d} close={close}/>;
  return <Modal opener={opener.current} title={titles[panel]} close={close} issue={problem}
    className={'desk-dialog'+(['portable','portableExport','sessions','clips','find','resume','reading','savePlace'].includes(panel)||panel==='review'||panel==='decisions'||panel==='sharing'||panel==='invite'||panel==='feedback'||panel==='sources'?' wide-review':'')}>
    {panel==='offline'&&<OfflinePanel desk={d}/>}
    {(panel==='portable'||panel==='portableExport')&&<PortablePanel desk={d}/>}
    {panel==='sessions'&&<Sessions desk={d}/>}
    {panel==='clips'&&<CapturePanel desk={d}/>}
    {panel==='find'&&<WorkspaceFinder desk={d}/>}
    {panel==='reading'&&d.reading&&<ReadPassage desk={d} reference={d.reading}/>}
    {panel==='savePlace'&&(current?<SavePlace desk={d} note={current}/>:<p>The note is unavailable. Open the project to review it.</p>)}
    {panel==='resume'&&<ResumePlace desk={d}/>}
    {(panel==='space'||panel==='rename')&&<form onSubmit={async e=>{
      e.preventDefault();
      if (!name.trim()||busy) return;
      const space=panel==='rename'?d.space!.id:crypto.randomUUID();
      const response=await d.send(panel==='rename'?
        {action:'renameSpace',...d.mutation(),space,title:name.trim(),previous:d.space!.title}:
        {action:'space',...d.mutation(),space,title:name.trim()});
      if(response){d.setSpaceID(space);setPanel(undefined);if(panel==='space') d.create(space);}
    }}>
      <label htmlFor="space-title">Space name</label>
      <input value={name} id="space-title" required maxLength={100} onChange={e=>setName(e.target.value)} placeholder="Field journal"/>
      <div className="desk-actions"><button type="submit" className="btn primary" disabled={busy||!name.trim()}>
        {busy?'Saving…':panel==='rename'?'Save name':'Create and write'}</button><button className="btn" type="button" onClick={close}>Cancel</button></div>
    </form>}
    {panel==='devices'&&<>
      <h3>{data.name}</h3>
      <p className="intro">{data.identity==='development'?'Development account on this server':data.identity==='invite'?'Private test account · Use fictional notes only':'Connected with WorkOS'}</p>
      <div className="desk-actions"><a className="btn" href="/account/settings">Account settings</a>
        <a href="/account/removal">Delete account</a></div>
      <h3>Signed-in devices</h3>
      {data.devices.map(device=><div key={device.id} className="note-row">
        <span>{device.label}{device.id===data.device?' · This device':''}
          <small>Last active {new Date(device.seen).toLocaleString()}</small></span>
        {device.id!==data.device && <button className="btn" disabled={busy} onClick={()=>d.send({
          action:'revoke',owner:data.owner,device:device.id,
        })}>Revoke</button>}
      </div>)}
      <p className="intro">Revoking a device stops its next request. A disconnected device may still have local copies.</p>
      <div className="device-worker">
        <h3>{data.worker.checks==='simulation'?'Simulated worker':'Personal Sprite'}</h3>
        <p>{workerStates[data.worker.status] ?? 'Status unknown'}</p>
        {data.worker.checkedAt != null && <p>Last contact · <time dateTime={new Date(data.worker.checkedAt).toISOString()}>
          {new Date(data.worker.checkedAt).toLocaleString()}</time></p>}
        <small>Your notes sync through Carry independently of agent jobs.</small>
        <TextCheck desk={d}/>
        {!!data.worker.jobs?.length && <>
          <h3>Recent jobs</h3>
          {data.worker.jobs.map(job=>{
            const note=data.notes.find(n=>n.id===job.note);
            return note && <div className="note-row worker-job" key={job.operation}>
              <span>{displayTitle(note)}
                <small>Revision {job.revision} · {job.state==='done'?'Completed':job.state==='cancelled'?'Cancelled':
                  job.running?'Counting':job.saved?'Waiting to resume':'Waiting'}</small>
                {job.check && <small>{job.check==='simulation'?'Simulated count':'Text count'}</small>}
                {job.result && <strong role="status">{job.result.words} {job.result.words===1?'word':'words'} · {job.result.characters} {job.result.characters===1?'character':'characters'}</strong>}
              </span>
              {job.check && job.state==='waiting' && <button className="btn" disabled={busy} onClick={()=>d.send({
                action:'cancelCount',...d.mutation(),job:job.operation,
              })}>Cancel count</button>}
            </div>;
          })}
        </>}
      </div>
      <div className="desk-actions">
        <button className="btn" onClick={()=>setPanel('signout')}><LogOut/>Sign out</button>
        <a href="/privacy">Privacy</a>
      </div>
    </>}
    {panel==='signout'&&<>
      <p className="intro">{drafts.length ? 'Unsent drafts will stay on this browser, available when you sign back in with this account. On a shared computer, sync or discard them first.':'Your synced notes will be available when you sign in again.'}</p>
      <div className="desk-actions">
        {drafts.length>0&&<button className="btn" onClick={()=>setPanel('pending')}>View local drafts</button>}
        <button className="btn primary" disabled={busy} onClick={()=>logout()}>Sign out here</button>
        <button className="btn" disabled={busy} onClick={()=>logout(true)}>Sign out everywhere</button>
      </div>
    </>}
    {panel==='pending'&&<>
      <p className="intro">{drafts.some(local=>savePaused(local,data.device))?
        'Open a paused draft to resume its original save or discard it from this browser.':
        !d.online?'Offline. Submitted drafts retry when you return.':drafts.length?
        'Drafts stay in this browser until you save them to the workspace.':'No local drafts are waiting to sync.'}</p>
      {!!d.clips.length&&<button className="text-btn" onClick={()=>d.open('clips')}>Local captures · {d.clips.length}</button>}
      <p>Last successful sync · <time dateTime={new Date(d.checkedAt).toISOString()}>{new Date(d.checkedAt).toLocaleString()}</time></p>
      {drafts.map(local=><button key={local.write.operation} className="note-row" onClick={()=>d.go(local.write.note,local)}>
        <span>{displayTitle(local.write)}<small>{draftStatus(local,data.device)} · {local.write.text.slice(0,70)}</small></span><ChevronRight/>
      </button>)}
      <div className="desk-actions"><button className="btn" onClick={()=>{void d.refresh();close();}}>
        <RefreshCw/>Check again</button>
        <button className="text-btn" onClick={()=>setPanel('devices')}>View devices</button></div>
    </>}
    {panel==='discard'&&<>
      <p className="intro">This removes the local draft, including any queued save and later changes. Anything Carry has already received stays in the workspace.</p>
      <div className="desk-actions"><button className="btn danger" onClick={d.discard}>Discard this draft</button>
        <button className="btn" onClick={close}>Keep editing</button></div>
    </>}
    {(panel==='sharing'||panel==='invite'||panel==='feedback')&&<SharingCenter key={d.linked.question??d.doc} desk={d}/>}
    {panel==='sources'&&d.sourcePage&&<SourcePanel desk={d} page={d.sourcePage}/>}
    {panel==='decisions'&&<DecisionCenter desk={d}/>}
    {panel==='review'&& (d.review ? <ReviewEdit key={d.review.id} desk={d} review={d.review}/> :
      <p className="intro">No edits need review. When two drafts overlap, you can compare them here.</p>)}
    {panel==='history' && current && <HistoryList key={current.id+':'+d.linked.revision} desk={d} note={current}/>}
    {panel==='remove'&&<>
      <p className="intro">{displayTitle({title:d.localTitle})}</p>
      <div className="desk-actions">
        <button className="btn" onClick={()=>download(d.localTitle,d.plainText)}><Download/>Download text file</button>
        {current && !d.draft && <button className="btn primary" disabled={busy} onClick={()=>setPanel('filing')}>Organize note</button>}
        {current&&!d.draft&&editable(current)&&<button className="btn" onClick={()=>d.open('savePlace')}>Save my place</button>}
        {current&&!d.draft&&<button className="btn" onClick={()=>d.open('feedback')}>Feedback &amp; sharing</button>}
        {current&&<button className="btn" onClick={()=>d.sources()}>Files &amp; sources</button>}
        {current && !d.draft && <button className="btn" onClick={()=>d.inbox(undefined)}>Review &amp; proposals</button>}
        {d.draft&&!d.draft.pending && <button className="btn" onClick={()=>d.open('discard')}>Discard draft</button>}
      </div>
    </>}
  </Modal>;
}

function HistoryList({note,desk:d}:{note:Note;desk:Desk}) {
  const [versions,setVersions]=useState<Note[]>();
  const [loading,setLoading]=useState(false);
  const [error,setError]=useState(false);
  const linked=d.linked.revision;
  function load(before?:number) {
    setLoading(true);setError(false);
    call({action:'history',note:note.id,before:before??(linked&&linked<=note.revision?linked+1:undefined)})
      .then(v=>setVersions(prev=>before?[...(prev??[]),...v.history!]:v.history!))
      .catch(()=>setError(true)).finally(()=>setLoading(false));
  }
  useEffect(()=>{load();},[note.id,note.revision]);
  const oldest=versions?.at(-1)?.revision;
  return <>
    <p className="intro">Compare saved versions. Restoring creates a new revision and keeps the earlier ones.</p>
    {linked&&versions&&!versions.some(v=>v.revision===linked)&&<p role="alert">That revision isn’t available.</p>}
    {linked&&linked<note.revision&&<a className="text-btn" href={'/app/'+note.id+'?revision='+note.revision}>See latest revision</a>}
    {versions?.map(n=><details className="history-row" key={n.revision} open={n.revision===(linked??note.revision)}>

      <summary>Revision {n.revision} · {n.updatedBy}<small>{new Date(n.updatedAt).toLocaleString()}</small></summary>
      <h3>{displayTitle(n)}</h3>
      <a className="text-btn" href={'/app/'+note.id+'?revision='+n.revision}>Link to revision {n.revision}</a>
      {n.fromRevision&&<small>{n.commands?.[0]==='undo'?'Undid edit in':'Restored from'} revision {n.fromRevision}</small>}
      <ReadDocument blocks={visibleBlocks(n)}/><InkPages files={d.data.library?.files} owner={d.data.owner} space={n.space} pages={n.pages} blocks={n.blocks}/>
      {!d.draft&&<div className="section-buttons">
        {n.revision!==note.revision&&<button className="btn" disabled={d.busy} onClick={async()=>{
          if(await d.send({action:'revise',...d.mutation(),note:note.id,base:note.revision,revision:n.revision,command:'restore'})) d.setPanel(undefined);
        }}>Restore full revision {n.revision} as a new revision</button>}
        {n.device===d.data.device&&n.revision>1&&<button className="text-btn" disabled={d.busy}
          onClick={async()=>{
            if(await d.send({action:'revise',...d.mutation(),note:note.id,base:note.revision,revision:n.revision,command:'undo'})) d.setPanel(undefined);
          }}>Undo my revision {n.revision}</button>}
      </div>}
      {n.revision!==note.revision && !d.draft && n.blocks.length===1 && note.blocks.length===1 && <button className="text-btn" onClick={()=>{
        d.change(n.title,firstText(n));d.setPanel(undefined);
      }}>{n.pages?.length || note.pages?.length ? "Restore text as draft":"Restore as draft"}</button>}
    </details>)}
    {loading&&<div role="status"><div className="skeleton"/>Loading revisions…</div>}
    {error&&<p role="alert">History is unavailable. Check the connection and retry.</p>}
    {!loading&&(error||(oldest&&oldest>1))&&<button className="btn" onClick={()=>load(oldest)}>{error?'Retry':'Earlier revisions'}</button>}
  </>;
}

function ReviewEdit({desk:d,review:r}:{desk:Desk;review:Review}) {
  const current=d.data.notes.find(n=>n.id===r.write.note);
  const [title,setTitle]=useState(r.write.title);
  const [text,setText]=useState(r.write.text);
  const [revision]=useState(current?.revision??0);
  const [combined,setCombined]=useState<Block[]>();
  const [initial,setInitial]=useState<Block[]>();
  const [compareError,setCompareError]=useState(false);
  const structured=!!r.write.blocks;
  useEffect(()=>{
    if(!r.write.blocks||!current) return;
    let active=true;
    call({action:'comparison',owner:d.data.owner,review:r.id,base:revision}).then(reply=>{
      if(!active) return;
      if(!reply.comparison||reply.comparison.revision!==revision) {setCompareError(true);return;}
      const {blocks,title}=reply.comparison;
      setInitial(blocks);setCombined(blocks);setTitle(title);
    }).catch(()=>{if(active) setCompareError(true);});
    return ()=>{active=false;};
  },[r.id,d.data.owner]);
  const ink=!!r.write.pages?.length;
  const removed=r.reason==='removed'||!current;
  const changed=revision!==(current?.revision??0);
  const target=current?.blocks.find(b=>b.id===r.write.block);
  const edited=structured ? canonical(initial)!==canonical(combined)||(title!==r.write.title&&title!==current?.title):
    text!==r.write.text||title!==r.write.title;
  async function resolve(choice:'theirs'|'mine'|'copy'|'combine') {
    const reply=await d.send({action:'resolve',...d.mutation(),review:r.id,base:revision,choice,
      copy:choice==='copy'?crypto.randomUUID():undefined,...(structured?{document:true}:{}),
      ...(choice==='combine'?(structured?{blocks:combined,title}:{text,title}):{})});
    if (reply) d.go(reply.data?.notes.find(n=>n.id===reply.receipt?.note)?.id);
  }
  return <>
    {d.data.reviews.length>1 && <div className="desk-actions">{d.data.reviews.map((v,i)=>
      <button className="btn" aria-pressed={r.id===v.id} key={v.id} onClick={()=>d.showReview(v)}>Edit {i+1}</button>)}</div>}
    <p className="intro">{removed?'The original passage was removed. Save a new copy or leave it removed.':
      ink?'Two versions overlap. Compare the changed pages and keep one version or save the proposal as a separate editable note.':
      'Two edits overlap. Keep either version, or edit the proposed text to combine them.'}</p>
    {compareError&&<p className="desk-warning" role="alert">Couldn’t retrieve the original revision. Reopen Review to compare all changes.</p>}
    {changed&&<p className="desk-warning" role="alert">The workspace changed again. Reopen Review to compare the latest versions.</p>}
    <div className="review-columns">
      {!removed&&<section><h3>Workspace · {current.updatedBy}</h3><strong>{displayTitle(current)}</strong>
        {structured?<ReadDocument blocks={current.blocks}/>:<p>{String(target?.text??'')}</p>}
        <InkPages files={d.data.library?.files} owner={d.data.owner} space={current.space} pages={current.pages} blocks={current.blocks} review/></section>}
      <section><h3>Proposed · {r.member??r.author}</h3>
        <InkPages files={d.data.library?.files} owner={d.data.owner} space={r.write.space} pages={r.write.pages} blocks={r.write.blocks} review/>
        <label htmlFor="combined-title">Note title</label>
        <input id="combined-title" maxLength={200} value={title} onChange={e=>setTitle(e.target.value)} readOnly={removed||ink}/>
        {structured?<div className="document-read">
          {combined?<small>Includes independent edits from the workspace.</small>:null}
          {(combined??r.write.blocks??[]).map((b,i)=>isText(b)&&combined&&!ink&&!removed?
            <label key={b.id}>Proposed paragraph {i+1}
              <textarea rows={3} value={b.text} maxLength={100000}
                onChange={e=>setCombined(combined.map(x=>x.id===b.id?replaceText(b,e.target.value):x))}/>
            </label>:<ReadBlock key={b.id} block={b}/>)}
        </div>:<>
          <label htmlFor="combined-text">Proposed text</label>
          <textarea rows={5} id="combined-text" value={text} maxLength={100000} onChange={e=>setText(e.target.value)} readOnly={removed||ink}/>
        </>}
      </section>
    </div>
    <div className="desk-actions">
      {!removed && <button className="btn primary" disabled={d.busy||changed||(structured&&!combined)}
        onClick={()=>resolve(edited?'combine':'mine')}>
        {edited?'Save combined version':'Keep proposed'}</button>}
      <button className="btn" onClick={()=>resolve('theirs')} disabled={d.busy||changed}>{removed?'Keep removed':'Keep workspace'}</button>
      <button className="btn" onClick={()=>resolve('copy')} disabled={d.busy||changed||edited}>Save proposed as copy</button>
      <button className="text-btn" onClick={()=>d.setPanel(undefined)}>Decide later</button>
    </div>
  </>;
}
