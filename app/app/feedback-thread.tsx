import { useState } from 'react';
import { type Anchor,type Command,type Room,type Thread,canComment,latestText } from '../../lib/carry/sharing';
import type { SharedTarget } from './sharing-center';
type Aim=SharedTarget&{note:string};
type Send=(cmd:Command,label:string)=>Promise<boolean>;
type Props={room:Room;aim:Aim;busy:boolean;send:Send};
const time=(n:number)=>new Date(n).toLocaleString();

export function AttachQuestion({room,aim,busy,send,anchor,back}:{anchor:Anchor;back:()=>void}&Props) {
  const owner=room.role==='owner';
  const [external,setExternal]=useState(owner);
  const [publish,setPublish]=useState(!owner);
  const [label,setLabel]=useState('');
  const [origin,setOrigin]=useState('');
  const [when,setWhen]=useState('');
  const [text,setText]=useState('');
  return <form className="share-form" onSubmit={async e=>{
    e.preventDefault();
    if(await send({kind:'question',...aim,anchor,text,publish,imported:external?
      {label,origin,when:when?new Date(when).getTime():undefined}:undefined},'Question attached.')) back();
  }}>
    <h3>Attach a question</h3>
    <blockquote className="decision-quote">{anchor.quote}</blockquote>
    {owner&&<label>Source<select value={external?'pasted':'own'} onChange={e=>setExternal(e.target.value==='pasted')}>
      <option value="pasted">Pasted feedback</option>
      <option value="own">My question</option>
    </select></label>}
    {external&&<>
      <div className="share-fields">
        <label>Attribution<input required placeholder="Supervisor" value={label} maxLength={100} onChange={e=>setLabel(e.target.value)}/></label>
        <label>Original source<input required placeholder="Marked draft, page 4" value={origin} maxLength={240} onChange={e=>setOrigin(e.target.value)}/></label>
      </div>
      <label>Original date and time (optional)<input type="datetime-local" value={when} onChange={e=>setWhen(e.target.value)}/></label>
      <small>The name is a label. It gives nobody access.</small>
    </>}
    <label>Question<textarea required rows={4} value={text} maxLength={6000} onChange={e=>setText(e.target.value)}/></label>
    {owner?<label className="share-flag"><input type="checkbox" checked={publish} onChange={e=>setPublish(e.target.checked)}/>
      Show this discussion to people who already have access to this note</label>:
      <small>The owner and current participants can see this discussion.</small>}
    <div className="desk-actions">
      <button type="submit" className="btn primary" disabled={busy||!text.trim()||external&&(!label.trim()||!origin.trim())}>Attach question</button>
      <button type="button" className="btn" disabled={busy} onClick={back}>Cancel</button>
    </div>
  </form>;
}
export function Discussion({room,aim,busy,send,thread:t,reattach}:Props&{thread:Thread;reattach:()=>void}) {
  const [draft,setDraft]=useState('');
  const [correcting,correct]=useState('');
  const target={...aim,thread:t.id};
  return <article className="discussion" tabIndex={-1} id={'question-'+t.id}>
    <header className="share-heading"><strong>{t.resolved?'Resolved':'Open question'}</strong>
      <small>{t.anchor.detached?'Selection changed':'Revision '+t.anchor.revision}</small></header>
    <a className="text-btn" href={'/app/'+aim.note+'?question='+t.id+'&space='+aim.space}>Link to question</a>
    <blockquote className="decision-quote">{t.anchor.quote}</blockquote>
    {t.anchor.detached&&<p>These words changed. The owner can select a new passage.</p>}
    {t.messages.map(m=><section className="share-post" key={m.id}>
      {m.imported?<><strong>{m.imported.label} · Pasted feedback</strong>
        <small>{m.imported.origin} · {m.imported.when?time(m.imported.when):'Original date unknown'}</small>
        <small>Added by {m.by} · {time(m.at)}</small></>:<small>{m.by===room.me?'You · ':''}{m.by} · {time(m.at)}</small>}
      <p>{latestText(m)}</p>
      {m.corrections?.length&&<details><summary>Earlier wording</summary><p>{m.text}</p>
        {m.corrections.slice(0,-1).map((c,i)=><p key={i}>{c.text}</p>)}</details>}
      {m.by===room.me&&!m.imported&&canComment(room.role)&&<button className="text-btn" disabled={busy}
        onClick={()=>{correct(m.id);setDraft(latestText(m));}}>Correct my message</button>}
    </section>)}
    {canComment(room.role)&&<form onSubmit={async e=>{
      e.preventDefault();
      const ok=await send(correcting?{kind:'correct',...target,message:correcting,text:draft,version:t.version}:
        {kind:'reply',...target,text:draft},correcting?'Correction saved.':'Reply saved.');
      if(ok) {setDraft('');correct('');}
    }}>
      <label>{correcting?'Corrected message':'Reply'}<textarea rows={2} maxLength={6000} value={draft} onChange={e=>setDraft(e.target.value)}/></label>
      <div className="desk-actions">
        <button type="submit" className="btn" disabled={!draft.trim()||busy}>{correcting?'Save correction':'Post reply'}</button>
        {correcting?<button type="button" className="btn" onClick={()=>{correct('');setDraft('');}}>Cancel</button>:<>
          {(room.role==='owner'||room.role==='editor')&&<button type="button" className="text-btn" disabled={busy}
            onClick={()=>send({kind:'status',...target,version:t.version,resolved:!t.resolved},t.resolved?'Question reopened.':'Question resolved.')}>
            {t.resolved?'Reopen question':'Resolve question'}</button>}
          {room.role==='owner'&&<button type="button" className="text-btn" disabled={busy} onClick={reattach}>Reattach</button>}
        </>}
      </div>
    </form>}
    <details className="share-history"><summary>Thread history</summary>
      {t.history.map((event,i)=><p key={i}>{event.label} · {event.by} · {time(event.at)}
        {event.anchor&&<q>{event.anchor.quote}</q>}</p>)}
    </details>
  </article>;
}
