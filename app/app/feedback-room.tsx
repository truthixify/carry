import { useEffect, useRef, useState, type KeyboardEvent } from 'react';
import { ArrowLeft, RefreshCw } from 'lucide-react';
import { call } from '../carry-client';
import { type Desk } from './use-desk';
import { type SharedTarget } from './sharing-center';
import { type Room,type Anchor,type Command,type Thread,type SharedParagraph,roleNames,canComment,selectAnchor } from '../../lib/carry/sharing';
import type { SharedRead } from '../../lib/carry/sharing';
import { AttachQuestion, Discussion } from './feedback-thread';
import { type Contribution, keepContribution,unsent } from './contributions';
import { Contents } from './source-view';

// WebKit leaves a read-only textarea's selection unchanged for arrow keys.
// Only step in when the browser did not move it, respecting grapheme boundaries.
const lastRange=new WeakMap<HTMLTextAreaElement,{start:number;end:number;direction:string}>();
export function beforeArrow(e:KeyboardEvent<HTMLTextAreaElement>) {
  const t=e.currentTarget;
  if(e.altKey||e.metaKey||e.ctrlKey||!['ArrowLeft','ArrowRight'].includes(e.key)) return;
  lastRange.set(t,{start:t.selectionStart,end:t.selectionEnd,direction:t.selectionDirection});
}
export function afterArrow(e:KeyboardEvent<HTMLTextAreaElement>) {
  const el=e.currentTarget;
  const before=lastRange.get(el);
  lastRange.delete(el);
  if(!before||!['ArrowLeft','ArrowRight'].includes(e.key)||e.metaKey||e.ctrlKey||e.altKey||
    before.start!==el.selectionStart||before.end!==el.selectionEnd||before.direction!==el.selectionDirection) return;
  const {start,end,direction}=before;
  const forward=(e.key==='ArrowRight')!==(getComputedStyle(el).direction==='rtl');
  if(!e.shiftKey&&start!==end) {
    const index=forward?end:start;
    el.setSelectionRange(index,index);
    return;
  }
  const anchor=direction==='backward'?end:start;
  const focus=direction==='backward'?start:end;
  const segments=new Intl.Segmenter(undefined,{granularity:'grapheme'}).segment(el.value);
  const next=segments.containing(forward?focus:focus-1);
  const to=next?next.index+(forward?next.segment.length:0):focus;
  const fixed=e.shiftKey?anchor:to;
  el.setSelectionRange(Math.min(to,fixed),Math.max(to,fixed),to<fixed?'backward':'forward');
}

export function UnsentEdits({desk:d,done}:{desk:Desk;done:()=>void}) {
  const [drafts,setDrafts]=useState(()=>unsent(d.data.owner));
  const [result,show]=useState('');
  const update=(input:Contribution)=>{
    if(keepContribution(input,true)) setDrafts(unsent(d.data.owner));
    else d.setProblem('The draft could not be removed from this browser.');
  };
  if(!drafts.length&&!result) return null;
  return <section className="unsent-edits">
    {result&&<p role="status">{result}</p>}
    {drafts.length>0&&<><h3>Unsent paragraphs</h3>
      <p>These words are only on this device. Sending rechecks access and the original version. Copy your own words to a private note if access has ended.</p></>}
    {drafts.map(input=><article key={input.operation}>
      <small>For revision {input.command.base} · Saved here</small>
      <label>Your unsent words<textarea readOnly value={input.command.text} rows={3}/></label>
      <div className="desk-actions">
        <button className="btn" disabled={d.busy} onClick={async()=>{
          const reply=await d.send(input);
          if(reply?.receipt) {update(input);done();show(reply.receipt.review?'Sent for owner review.':'Paragraph saved.');}
        }}>Send saved edit</button>
        <button className="btn" onClick={async()=>{
          try {await navigator.clipboard.writeText(input.command.text);show('Your words were copied.');}
          catch {show('Select your text above to copy it.');}
        }}>Copy my words</button>
        <button className="text-btn" disabled={d.busy} onClick={()=>update(input)}>Discard draft</button>
      </div>
    </article>)}
  </section>;
}

type Props={desk:Desk;target:SharedTarget;back:()=>void;invite:()=>void};
export function RoomPage({desk:d,target,back,invite}:Props) {
  const owner=d.data.owner;
  const [note,setNote]=useState(target.note);
  const [revision,setRevision]=useState<number>();
  const [file,setFile]=useState<SharedRead['file']>();
  const [room,setRoom]=useState<Room>();
  const [error,setError]=useState('');
  const [result,show]=useState('');
  const [stamp,refresh]=useState(0);
  const [attach,setAttach]=useState<Anchor>();
  const [highlight,selectText]=useState<Anchor>();
  const [relocate,move]=useState<Thread>();
  const [writing,write]=useState<Contribution>();
  const [local,remember]=useState(true);
  const view=useRef<HTMLDivElement>(null);
  const generation=useRef(0);
  const top=()=>requestAnimationFrame(()=>view.current?.scrollIntoView({block:'start'}));
  function reset() {
    show('');setAttach(undefined);selectText(undefined);move(undefined);setRevision(undefined);setFile(undefined);setRoom(undefined);
    d.setProblem('');write(undefined);top();
  }
  useEffect(()=>{
    let active=true,checking=false;
    const load=async()=>{
      if(document.hidden&&target.access) {generation.current++;setRoom(undefined);setAttach(undefined);return;}
      if(checking) return;
      const n=++generation.current;
      checking=true;
      try {
        const r=await call({action:'sharedContent',owner,...target,note,revision,file});
        if(!active||n!==generation.current) return;
        if(r.room) {
          setRoom(r.room);
          setError('');
          if(!note&&r.room.items.length===1) setNote(r.room.items[0].id);
        }
      } catch(e) {
        if(!active||n!==generation.current) return;
        setError(e instanceof Error?e.message:'Check your connection to reopen this work.');
        setRoom(undefined);setAttach(undefined);move(undefined);
      } finally {checking=false;}
    };
    void load();
    const timer=setInterval(load,5000);
    document.addEventListener('visibilitychange',load);
    return ()=>{active=false;clearInterval(timer);document.removeEventListener('visibilitychange',load);};
  },[target,owner,note,revision,stamp,file]);
  async function send(command:Command,label:string) {
    const r=await d.send({action:'collaborate',...d.mutation(),command});
    refresh(v=>v+1);
    if(!r?.receipt) return false;
    show(label);
    return true;
  }
  const s=room?.selected;
  const aim={...target,note:note!};
  const linked=d.linked.note===s?.id?d.linked.question:undefined;
  const found=!!linked&&s?.threads.some(t=>t.id===linked);
  useEffect(()=>{
    if(!found) return;
    const article=document.getElementById('question-'+linked);
    article?.focus({preventScroll:true});
    article?.scrollIntoView({block:'center'});
  },[found,linked]);
  const editable=room&&canComment(room.role)&&s&&s.revision===s.latest;
  function selection(p:SharedParagraph,el:HTMLTextAreaElement) {
    if(!s||document.activeElement!==el) return;
    const next=selectAnchor(p,s.revision,el.selectionStart,el.selectionEnd);
    selectText(next.quote.trim()?next:undefined);
    if(next.quote.length>16000) show('Select at most 16,000 characters.');
  }
  const pick=(p:SharedParagraph,start:number,end:number)=>{
    if(!s||!editable||start>=end||end-start>16000||!p.text.slice(start,end).trim()) return;
    const anchor=selectAnchor(p,s.revision,start,end);
    setAttach(anchor);selectText(undefined);show('');top();
  };
  function saveLocal(input:Contribution) {
    write(input);
    remember(keepContribution(input,!input.command.text));
  }
  async function download() {
    if(!file||!room?.source) return;
    const token=generation.current;
    const meta=room.source.meta;
    try {
      const r=await call({action:'sharedContent',owner,...aim,revision,file:{...file,download:true}});
      const source=r.room?.source;
      if(!source?.data||source.meta.digest!==meta.digest) throw Error('The file changed. Open it again.');
      const bytes=Uint8Array.from(atob(source.data),c=>c.charCodeAt(0));
      const digest=Array.from(new Uint8Array(await crypto.subtle.digest('SHA-256',bytes))).map(v=>v.toString(16).padStart(2,'0')).join('');
      if(digest!==meta.digest||bytes.byteLength!==meta.bytes) throw Error('The download was interrupted.');
      if(token!==generation.current||!view.current) return;
      const url=URL.createObjectURL(new Blob([bytes],{type:meta.mime}));
      const link=document.createElement('a');link.download=meta.name;link.href=url;link.click();
      setTimeout(()=>URL.revokeObjectURL(url),30000);
      show('Verified original downloaded.');
    } catch(e) {d.setProblem(e instanceof Error?e.message:'Cannot retrieve this original.');refresh(v=>v+1);}
  }
  return <div ref={view} className="sharing-center feedback-room">
    <div className="share-heading">
      <button className="text-btn" disabled={d.busy||!local} onClick={back}><ArrowLeft/>{target.access?'Shared with me':'All feedback'}</button>
      {room?.role==='owner'&&<button className="text-btn" disabled={d.busy} onClick={invite}>Share this note</button>}
      <button className="icon" aria-label="Refresh shared work" onClick={()=>refresh(v=>v+1)}><RefreshCw/></button>
    </div>
    {error&&<p role="alert">{error}</p>}
    {error&&file&&<button className="btn" onClick={()=>setFile(undefined)}>Return to note</button>}
    {!room&&!error&&<p role="status">Checking permissions…</p>}
    {result&&<p role="status" className="share-result">{result}</p>}
    {writing&&<section className="share-form">
      <h3>Replace paragraph</h3>
      <small>Based on revision {writing.command.base}. Type only your own wording. It stays here until you send it.</small>
      <label>Proposed paragraph<textarea rows={4} maxLength={100000} value={writing.command.text}
        onChange={e=>saveLocal({...writing,command:{...writing.command,text:e.target.value}})}/></label>
      {!local?<p role="alert">This browser could not save a local draft. Keep this window open.</p>:
        writing.command.text&&<small>Saved on this device</small>}
      <div className="desk-actions">
        <button className="btn primary" disabled={!room||d.busy||!writing.command.text.trim()} onClick={async()=>{
          const r=await d.send(writing);refresh(v=>v+1);
          if(r?.receipt) {
            keepContribution(writing,true);write(undefined);remember(true);
            show(r.receipt.review?'Another edit arrived. The owner can review both versions.':'Paragraph saved.');
          }
        }}>Send edit</button>
        <button className="btn" disabled={d.busy||!local} onClick={()=>write(undefined)}>Keep on this device</button>
        <button className="text-btn" disabled={d.busy} onClick={()=>{
          if(keepContribution(writing,true)) {write(undefined);remember(true);}
          else d.setProblem('The draft could not be removed.');
        }}>Discard draft</button>
      </div>
    </section>}
    {room&&<>
      <p className="eyebrow">{roleNames[room.role]} · {room.title}</p>
      {!target.note&&room.items.length>1&&<label>Shared note<select value={note??''} disabled={!!writing}
        onChange={e=>{reset();setNote(e.target.value||undefined);}}>
        <option value="">Select a note</option>
        {room.items.map(n=><option key={n.id} value={n.id}>{n.title||'Untitled note'} · Revision {n.revision}</option>)}
      </select></label>}
      {s&&<>
        <h3>{s.title||'Untitled note'}</h3>
        <small>Revision {s.revision} {s.editedBy&&' · Edited by '+s.editedBy}</small>
        {attach&&editable?(relocate?<section className="share-form">
          <h4>Reattach question</h4>
          <blockquote className="decision-quote">{attach.quote}</blockquote>
          <div className="desk-actions">
            <button className="btn primary" disabled={d.busy} onClick={async()=>{
              if(await send({kind:'reattach',...aim,thread:relocate.id,version:relocate.version,anchor:attach},'Question reattached.')) {
                move(undefined);setAttach(undefined);
              }
            }}>Confirm new passage</button>
            <button className="btn" onClick={()=>setAttach(undefined)}>Change selection</button>
          </div>
        </section>:<AttachQuestion {...{room,aim,send,anchor:attach}} busy={d.busy} back={()=>setAttach(undefined)}/>):<>
          {s.versions.length>1&&<label>Note version<select value={s.revision} disabled={!!writing}
            onChange={e=>{reset();const r=Number(e.target.value);setRevision(r===s.latest?undefined:r);refresh(v=>v+1);}}>
            {s.versions.map(v=><option value={v} key={v}>Revision {v}{v===s.latest?' · Current':''}</option>)}
          </select></label>}
          {editable&&!writing&&<p>{relocate?'Select the new passage for this question.':'Select words to attach feedback or use a full paragraph.'}
            {relocate&&<button className="text-btn" onClick={()=>move(undefined)}>Cancel move</button>}</p>}
          {s.blocks.map((p,i)=><section key={p.id} className="share-paragraph">
            {p.kind==='text'&&editable&&!writing?<><textarea aria-label={'Saved paragraph '+(i+1)} readOnly rows={Math.min(9,Math.max(2,Math.ceil(p.text.length/65)))}
              value={p.text} onSelect={e=>selection(p,e.currentTarget)} onKeyDown={beforeArrow} onKeyUp={e=>{afterArrow(e);selection(p,e.currentTarget);}}
              onMouseUp={e=>selection(p,e.currentTarget)} onTouchEnd={e=>selection(p,e.currentTarget)}/>
              <div className="desk-actions">
                {highlight?.block===p.id&&highlight.revision===s.revision&&<button className="text-btn"
                  disabled={d.busy||highlight.quote.length>16000} onMouseDown={e=>e.preventDefault()}
                  onClick={()=>pick(p,highlight.start,highlight.end)}>{relocate?'Use new passage':'Use passage'}</button>}
                <button className="text-btn" disabled={d.busy||!p.text.trim()||p.text.length>16000}
                  onClick={()=>pick(p,0,p.text.length)}>Use full paragraph</button>
                {room.role==='editor'&&target.access&&!relocate&&<button className="text-btn" onClick={()=>{
                  write({action:'collaborate',...d.mutation(),command:{kind:'edit',...aim,access:target.access!,base:s.revision,block:p.id,text:''}});
                  show('');top();
                }}>Edit paragraph</button>}
              </div></>:<p>{p.text}</p>}
          </section>)}
          {s.sheets.map((sheet,i)=><img key={i} alt={sheet.label||'Handwritten page '+(i+1)} src={'data:image/png;base64,'+sheet.preview}/>)}
          {s.hidden>0&&<p>One or more sources are outside this invitation.</p>}
          {s.attachments.map(m=><button className="btn" key={m.file+m.revision}
            onClick={()=>setFile({id:m.file,revision:m.revision,download:false})}>{m.name} · Revision {m.revision}</button>)}
          {file&&room.source?.meta.file===file.id&&room.source.meta.revision===file.revision&&<section>
            <h4>{room.source.meta.name}</h4>
            {room.source.thumbnail&&<img alt="File preview" src={'data:image/png;base64,'+room.source.thumbnail}/>}
            {room.source.details&&<Contents data={room.source.details} query=""/>}
            <div className="desk-actions">{s.downloads&&<button className="btn" onClick={download}>Download original</button>}
              <button className="btn" onClick={()=>setFile(undefined)}>Close file</button></div>
          </section>}
          {linked&&!found&&<p role="alert">This question is unavailable for this account or revision.</p>}
          {s.threads.map(t=><Discussion key={t.id} {...{room,aim,send}} busy={d.busy} thread={t}
            reattach={()=>{move(t);show('');top();}}/>)}
          {!s.threads.length&&s.revision===s.latest&&<small>No discussions here yet.</small>}
        </>}
      </>}
    </>}
  </div>;
}
