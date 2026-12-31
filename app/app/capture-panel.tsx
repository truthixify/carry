import { useEffect, useRef, useState, type PointerEvent } from 'react';
import { MediaCapture } from './media-capture';
import { ArrowLeft, ChevronRight, Camera, Mic, Link2, Pencil, Paperclip, Text } from 'lucide-react';
import { type ClipBody, type Clip, type CaptureMeta } from '../../lib/carry/capture';
import { filePicker, maxFileBytes, fileKind, sizeLabel } from '../../lib/carry/sources';
import { safeLink } from '../../lib/carry/document';
import { projectTitle } from '../../lib/carry/projects';
import { base64 } from './source-panel';
import { saveClip, forgetClip, pendingClip, type PendingClip } from './clip-queue';
import { useChecked } from './checked-read';
import type { Desk } from './use-desk';

const modes=[['Text',Text],['Link',Link2],['File',Paperclip],['Sketch',Pencil],['Voice',Mic],['Camera',Camera]] as const;
type Mode=typeof modes[number][0];
function Destination({d,value,set,filing}:{d:Desk;value:string;set:(s:string)=>void;filing?:boolean}) {
  return <label>{filing?'File in':'Save to'}<select value={value} onChange={e=>set(e.target.value)}>
    <option value="">{filing?'Choose a project':'Unfiled · Only you'}</option>
    {d.data.spaces.map(s=><option key={s.id} value={s.id}>{projectTitle(d.data.spaces,s)}</option>)}
  </select></label>;
}
function TaskChoice({d,space,task,set}:{d:Desk;space:string;task:string;set:(value:string)=>void}) {
  const available=d.data.spaces.find(s=>s.id===space)?.organization?.tasks.filter(t=>
    !t.note||d.data.notes.some(n=>n.space===space&&n.id===t.note))??[];
  if(!task&&!available.length) return null;
  return <label>Attach to task<select value={task} onChange={e=>set(e.target.value)}>
    <option value="">No task</option>
    {task&&!available.some(t=>t.id===task)&&<option value={task} disabled>Unavailable · choose again</option>}
    {available.map(t=><option key={t.id} value={t.id}>{t.title}</option>)}
  </select></label>;
}
function Capture({d}:{d:Desk}) {
  const [mode,setMode]=useState<Mode>('Text');
  const [pasted,setPasted]=useState(false);
  const [title,setTitle]=useState('');
  const [message,setMessage]=useState('');
  const [recent,show]=useState('');
  const [url,setURL]=useState('');
  const [text,setText]=useState('');
  const [upload,setUpload]=useState<File>();
  const [task,setTask]=useState('');
  const [space,setSpace]=useState('');
  const [saving,setSaving]=useState(false);
  const [drawn,setDrawn]=useState(false);
  const field=useRef<HTMLInputElement>(null);
  const canvas=useRef<HTMLCanvasElement>(null);
  const pen=useRef<number|undefined>(undefined);
  const media=mode==='Voice'||mode==='Camera';
  const enabled=media?false:mode==='Text'?!!text.trim():mode==='Link'?!!safeLink(url):mode==='Sketch'?drawn:
    !!upload&&!!fileKind(upload.name)&&upload.size>0&&upload.size<=maxFileBytes;
  function draw(e:PointerEvent<HTMLCanvasElement>) {
    const paper=e.currentTarget,rect=paper.getBoundingClientRect();
    const ctx=paper.getContext('2d')!;
    const x=(e.clientX-rect.left)*paper.width/rect.width;
    const y=(e.clientY-rect.top)*paper.height/rect.height;
    if(e.type==='pointerdown'&&pen.current===undefined&&e.button===0) {
      paper.setPointerCapture(e.pointerId);pen.current=e.pointerId;
      ctx.beginPath();ctx.moveTo(x,y);ctx.lineCap='round';ctx.lineJoin='round';ctx.strokeStyle='#1f3638';
    }
    if(e.pointerId!==pen.current) return;
    ctx.lineWidth=3+4*e.pressure;ctx.lineTo(x+.01,y);ctx.stroke();setDrawn(true);
    if(e.type==='pointerup') pen.current=undefined;
  }
  async function capture() {
    if(!enabled||saving) return;
    d.setProblem('');setSaving(true);setMessage('');
    const capturedAt=Date.now();
    try {
      let body:ClipBody={kind:'text',text};
      let origin:Clip['origin']=pasted?'pasted':'typed';
      if(mode==='Link') body={kind:'link',url,text};
      else if(mode==='File'&&upload) {
        body={kind:'file',text,original:{name:upload.name,bytes:upload.size,...await base64(upload)}};
        origin='picked';
      } else if(mode==='Sketch') {
        const paper=canvas.current!;
        const flat=document.createElement('canvas');flat.width=paper.width;flat.height=paper.height;
        const paint=flat.getContext('2d')!;
        paint.fillStyle='#fff';paint.fillRect(0,0,flat.width,flat.height);paint.drawImage(paper,0,0);
        const data=flat.toDataURL('image/png').split(',')[1];
        body={kind:'file',text,original:{name:'Sketch.png',bytes:atob(data).length,data}};origin='drawing';
      }
      const item=await saveClip(d.data,{kind:'capture',body,title,task:task||undefined,space:space||undefined,capturedAt,origin});
      setText('');setURL('');setTitle('');setUpload(undefined);setPasted(false);setMode('Text');
      if(field.current) field.current.value='';
      canvas.current?.getContext('2d')?.clearRect(0,0,1200,740);setDrawn(false);
      show(item.id);setMessage('Saved in this browser. Waiting for sync.');
      const reply=await d.deliver(item,true);
      if(reply?.receipt) setMessage(reply.receipt.note?'Filed in the project.':'Saved in your private inbox.');
    } catch {d.setProblem('Couldn’t store this capture. Keep a copy and check the file, browser permissions and available space.');}
    finally {setSaving(false);}
  }
  return <form onSubmit={e=>{e.preventDefault();void capture();}}>
    <fieldset disabled={saving} className="clip-form">
      <div className="clip-kinds">{modes.map(([name,Icon])=><button type="button" key={name} aria-pressed={mode===name}
        onClick={()=>{setMode(name);setMessage('');}}><Icon/>{name}</button>)}</div>
      <input aria-label="Capture title" placeholder="Title (optional)" maxLength={200} value={title} onChange={e=>setTitle(e.target.value)}/>
      {mode==='Link'&&<label>Link<input type="url" maxLength={2048} required placeholder="https://…" value={url}
        onPaste={()=>setPasted(true)} onChange={e=>setURL(e.target.value)}/></label>}
      <div hidden={mode!=='File'}><label>Photo, document or audio clip<input type="file" ref={field} accept={filePicker}
        onChange={e=>setUpload(e.target.files?.[0])}/></label>
        <small>{!upload?'Up to 8 MB':!enabled?'Choose a supported, nonempty file up to 8 MB.':sizeLabel(upload.size)}</small></div>
      <div hidden={mode!=='Sketch'}>
        <canvas aria-label="Sketch pad" width="1200" height="740" ref={canvas} onPointerDown={draw}
          onPointerMove={draw} onPointerUp={draw} onLostPointerCapture={()=>{pen.current=undefined;}}/>
        <div className="desk-actions"><small>This sketch saves as a PNG.</small>
          <button type="button" className="text-btn" onClick={()=>{canvas.current?.getContext('2d')?.clearRect(0,0,1200,740);setDrawn(false);}}>Clear sketch</button></div>
      </div>
      <textarea rows={mode==='Text'?4:2} aria-label="Capture text" maxLength={100000}
        placeholder={mode==='Text'?'Keep a thought for later…':'Add a note (optional)'} value={text}
        onPaste={()=>setPasted(true)} onChange={e=>setText(e.target.value)}/>
      {media&&<MediaCapture key={mode} desk={d} kind={mode==='Voice'?'microphone':'camera'} title={title} text={text} space={space} task={task}
        clear={()=>{setText('');setTitle('');setPasted(false);}}/>}
      <div className="clip-save"><Destination d={d} value={space} set={id=>{setSpace(id);setTask('');}}/>
        <TaskChoice d={d} space={space} task={task} set={setTask}/>
        {!media&&<button className="btn primary" disabled={!enabled||saving||d.busy||!!space&&!d.data.spaces.some(s=>s.id===space)}>
          {saving?'Saving…':space?'Save to project':'Save unfiled'}</button>}</div>
      {message&&<small role="status">{!saving&&d.data.library?.captures?.some(c=>c.id===recent)?
        d.data.library.captures.find(c=>c.id===recent)?.note?'Filed in the project.':'Saved in your private inbox.':message}</small>}
    </fieldset>
  </form>;
}
function Preview({body:b}:{body:ClipBody}) {
  return <>
    {b.kind==='ink'&&<img width="360" alt="Handwritten page" src={'data:image/png;base64,'+b.sheet.preview}/>}
    {b.kind==='link'&&safeLink(b.url)&&<a href={b.url} rel="noreferrer" target="_blank">{b.url}</a>}
    {b.kind==='file'&&<>
      {fileKind(b.original.name).startsWith('image/')&&<img alt={b.original.name}
        src={'data:'+fileKind(b.original.name)+';base64,'+b.original.data}/>}
      {fileKind(b.original.name).startsWith('audio/')&&<audio controls preload="none" src={'data:'+fileKind(b.original.name)+';base64,'+b.original.data}/>}
      <a download={b.original.name} href={'data:application/octet-stream;base64,'+b.original.data}>Save original · {b.original.name} · {sizeLabel(b.original.bytes)}</a>
    </>}
    <p className="quoted-words">{b.text}</p>
  </>;
}
function ClipReader({d,item,back}:{d:Desk;item:PendingClip|CaptureMeta;back:()=>void}) {
  const local='operation' in item?item:undefined;
  const [stored,setStored]=useState<ClipBody>();
  const {value,error,retry}=useChecked(d,local?undefined:{action:'readClip',owner:d.data.owner,clip:item.id});
  const [space,setSpace]=useState('');
  const [task,setTask]=useState('');
  const [confirm,ask]=useState(false);
  useEffect(()=>{
    if(!local) return;
    void pendingClip(d.data,local).then(req=>{if(req?.command.kind==='capture') setStored(req.command.body);})
      .catch(()=>d.setProblem('Unable to open this local capture. Check browser storage.'));
  },[local?.operation,d.data.owner]);
  const body=local?stored:value?.clip?.body;
  return <section className="clip-reader">
    <button className="text-btn" onClick={back}><ArrowLeft/>Inbox</button>
    <h3>{item.title}</h3>
    <small>{item.origin} · {new Date('at' in item?item.at:item.capturedAt).toLocaleString()}</small>
    {body?<Preview body={body}/>:!local&&error?<p>{error} <button className="text-btn" onClick={retry}>Retry</button></p>:<p>Opening…</p>}
    {local?<><p>{local.problem||'Saved in this browser. The service hasn’t confirmed it yet.'}</p>
      <button className="btn" disabled={d.busy} onClick={async()=>{if(await d.deliver(local,true)) back();}}>
        {local.device===d.data.device?'Retry sync':'Send from this sign-in'}</button></>:
      body&&<div className="clip-save"><Destination d={d} value={space} set={id=>{setSpace(id);setTask('');}} filing/>
        <TaskChoice d={d} space={space} task={task} set={setTask}/>
        <button className="btn primary" disabled={!space||d.busy} onClick={async()=>{
          const r=await d.send({action:'clip',...d.mutation(),clip:item.id,command:{kind:'file',space,task:task||undefined}});
          if(r?.receipt?.note) d.go(r.receipt.note);
        }}>File in project</button></div>}
    {!confirm?<button className="text-btn danger" disabled={d.busy} onClick={()=>ask(true)}>Delete capture</button>:
      <div className="desk-actions">
        <p>{local?'Remove this browser copy? If a send already reached Carry, the service copy will remain.':'Delete this unfiled item on all devices? This cannot be undone.'}</p>
        <button className="btn danger" disabled={d.busy} onClick={async()=>{
          if(local) {
            try {await forgetClip(local);back();} catch {d.setProblem('Could not remove this browser copy.');}
          } else if(await d.send({action:'clip',...d.mutation(),clip:item.id,command:{kind:'delete'}})) back();
        }}>Confirm deletion</button><button className="btn" onClick={()=>ask(false)}>Cancel</button>
      </div>}
  </section>;
}
export function CapturePanel({desk:d}:{desk:Desk}) {
  const [selected,select]=useState<string>();
  const [query,find]=useState('');
  const saved=d.data.library?.captures??[];
  const pending=d.clips.filter(c=>!saved.some(s=>s.id===c.id));
  const inbox=[...pending.slice().reverse(),...saved.filter(c=>!c.note)];
  const item=inbox.find(i=>i.id===selected);
  const folded=query.toLowerCase().trim();
  const matching=inbox.filter(c=>[c.title,c.kind,c.origin,'name' in c?c.name:''].join(' ').toLowerCase().includes(folded));
  const filed=saved.filter(c=>c.note&&d.data.notes.some(n=>n.id===c.note)).slice(0,5);
  return <div className="carry-finder">
    {d.storageUnavailable&&<p role="alert">Browser storage is unavailable. Keep a copy until saving works again.</p>}
    {item?<ClipReader d={d} key={item.id} item={item} back={()=>select(undefined)}/>:<>
      <Capture d={d}/>
      <h3>Unfiled &amp; waiting · {inbox.length}</h3>
      <p className="intro">Unfiled items are private. Project search, collaborators and assistants can’t see them.</p>
      {!!inbox.length&&<input type="search" aria-label="Filter captures" placeholder="Filter by title, type or origin" value={query} onChange={e=>find(e.target.value)}/>}
      {matching.map(i=><button key={i.id} className="find-result" onClick={()=>select(i.id)}>
        <strong>{i.title}</strong><ChevronRight/><small>{i.origin} · {new Date('at' in i?i.at:i.capturedAt).toLocaleString()}</small>
        <small>{'at' in i?i.problem?'Saved here · Check sync':i.device!==d.data.device?'Saved here · Paused':
          i.space?'Saved here · Waiting to file':'Saved here · Waiting for sync':'Synced · '+i.device+' · '+i.kind}</small>
      </button>)}
      {!!filed.length&&<><h3>Recently filed</h3>{filed.map(c=><button className="find-result" key={c.id} onClick={()=>d.go(c.note)}>
        <strong>{d.data.notes.find(n=>n.id===c.note)?.title||c.title}</strong><ChevronRight/>
        <small>{d.data.spaces.find(s=>s.id===c.space)?.title} · {c.origin} · {new Date(c.capturedAt).toLocaleString()}</small></button>)}</>}
    </>}
  </div>;
}
