import { SessionRow } from './sessions';
import { useState } from 'react';
import { ArrowLeft, ArrowRight, Bell, CheckCheck, ChevronRight, CircleAlert, Inbox, PencilLine } from 'lucide-react';
import { type Decision, type DecisionChoice, type Effect, type Proposal, decisionStatus, decisionTitle, inToday, needsReview } from '../../lib/carry/decisions';
import { displayTitle, type Note } from '../../lib/carry/contract';
import { isText, textOf } from '../../lib/carry/document';
import { projectTitle } from '../../lib/carry/projects';
import type { Desk, ReviewFilter } from './use-desk';
import { call } from '../carry-client';
import { EvidenceReview } from './evidence';
import { ReadDocument } from './document-view';

const shortTime=(ms:number)=>new Date(ms).toLocaleString(undefined,{
  month:'short',day:'numeric',hour:'numeric',minute:'2-digit',
});
function project(d:Desk,space:string) {
  const s=d.data.spaces.find(s=>s.id===space);
  return s?projectTitle(d.data.spaces,s):'Unavailable project';
}
function matches(item:Decision,filter:ReviewFilter) {
  switch(filter) {
    case 'Review':return needsReview(item);
    case 'Alerts':return item.notice==='unread'||item.notice==='read';
    case 'Archive':return item.notice==='archived'||item.notice==='dismissed';
    case 'Results':return !needsReview(item);
  }
}
export { Row as ActivityRow };
function Row({desk:d,item:i,home=false}:{desk:Desk;item:Decision;home?:boolean}) {
  const e=i.proposal.effect;
  return <button className="decision-row" onClick={event=>home?d.inbox(event.currentTarget,i.id):d.selectDecision(i.id)}>
    {e.kind==='warning'?<CircleAlert/>:needsReview(i)?<PencilLine/>:<CheckCheck/>}
    <span><small>{project(d,i.space)} · {decisionTitle(e)}{i.notice==='unread'?' · Unread':''}</small>
      <strong>{i.proposal.summary}</strong>
      <small>{decisionStatus[i.state]} · {shortTime(i.history.at(-1)?.at??i.createdAt)}</small></span>
    <ChevronRight/>
  </button>;
}

export function DecisionLinks({desk:d}:{desk:Desk}) {
  const sessions=d.data.library?.schedule?.jobs??[];
  const count=d.data.reviews.length+d.decisions.filter(needsReview).length+sessions.filter(j=>j.state==='review').length;
  const unread=d.decisions.filter(i=>i.notice==='unread').length;
  return <>
    <button className="desk-link" onClick={e=>d.decisions.length||sessions.some(j=>j.plan)?d.inbox(e.currentTarget):d.open('review',e.currentTarget)}>
      <Inbox/>Review {count>0&&<span className="count">{count}</span>}
    </button>
    <button className="desk-link" onClick={e=>d.inbox(e.currentTarget,undefined,'Alerts')}>
      <Bell/>Alerts {unread>0&&<span className="count">{unread}</span>}
    </button>
  </>;
}
export function TodayDecision({desk:d}:{desk:Desk}) {
  const items=d.decisions.filter(inToday);
  if(!items.length) return null;
  return <section className="decision-next"><div>
    <h2 className="eyebrow">Next decision</h2>
    {items.length>1&&<button className="text-btn" onClick={e=>d.inbox(e.currentTarget)}>Review all ({items.length})</button>}
  </div><Row item={items[0]} desk={d} home/></section>;
}

function Compose({desk:d,source,previous,close}:{desk:Desk;source:Note;previous?:Decision;close:()=>void}) {
  const e=previous?.proposal.effect;
  const notes=d.data.notes.filter(n=>n.space===source.space);
  const organization=d.data.spaces.find(s=>s.id===source.space)?.organization;
  const tasks=organization?.tasks.filter(t=>!t.done)??[];
  const [kind,setKind]=useState<Effect['kind']>(e?.kind??'edit');
  const [note,setNote]=useState(e&&'target' in e?e.target.note:source.id);
  const target=notes.find(n=>n.id===note);
  const paragraphs=target?.blocks.filter(isText)??[];
  const [block,setBlock]=useState<string|undefined>(e?.kind==='edit'?e.block:paragraphs[0]?.id);
  const selected=paragraphs.find(b=>b.id===block);
  const [taskID,setTask]=useState(e?.kind==='date'?e.task:tasks[0]?.id);
  const task=tasks.find(t=>t.id===taskID);
  const [due,setDue]=useState(e?.kind==='date'?e.due:'');
  const [summary,setSummary]=useState(previous?.proposal.summary??'');
  const [value,setValue]=useState(e?.kind==='edit'?e.text:e?.kind==='warning'?e.detail:e?.kind==='outside'?e.message:textOf(selected));
  const [destination,setDestination]=useState(e?.kind==='outside'?e.destination:'');
  const [recipients,setRecipients]=useState(e?.kind==='outside'?e.recipients.join(', '):'');
  const ref=(n:Note)=>({note:n.id,revision:n.revision});
  function proposal():Proposal|undefined {
    if(!summary.trim()) return;
    const make=(effect:Effect)=>({source:ref(source),summary,effect});
    if(kind==='date'&&task&&due&&due!==task.due)
      return make({kind,task:task.id,previous:task.due??null,due});
    if(kind==='outside'&&e?.kind==='outside'&&destination.trim()) {
      const names=recipients.split(',').map(n=>n.trim()).filter(Boolean);
      const unchanged=destination===e.destination&&names.join(', ')===e.recipients.join(', ');
      return make({kind,method:e.method,destination,recipients:names,message:value,grant:unchanged?e.grant:undefined});
    }
    if(kind==='warning'&&target&&value.trim()) return make({kind,target:ref(target),detail:value});
    if(kind==='edit'&&target&&selected&&value!==selected.text)
      return make({kind,target:ref(target),block:selected.id,text:value});
  }
  const next=proposal();
  return <form className="project-form decision-compose" onSubmit={async event=>{
    event.preventDefault();
    if(!next||d.busy||!d.online) return;
    const result=await d.decide(source.space,previous?
      {kind:'amend',decision:previous.id,version:previous.version,proposal:next}:{kind:'prepare',proposal:next});
    if(result?.receipt?.decision) {d.selectDecision(result.receipt.decision);close();}
  }}>
    <p className="muted">Based on {displayTitle(source)} · Revision {source.revision}</p>
    {!previous&&<label>What needs review?
      <select value={kind} onChange={event=>{
        const k=event.target.value as Effect['kind'];
        setKind(k);setValue(k==='edit'?textOf(selected):'');
      }}>
        <option value="edit">A paragraph change</option><option value="warning">An evidence warning</option>
        {tasks.length>0&&<option value="date">A promised date</option>}
      </select>
    </label>}
    <label>Summary<input required maxLength={240} value={summary} onChange={e=>setSummary(e.target.value)}/></label>
    {(kind==='edit'||kind==='warning')&&<label>Target note<select value={note} onChange={event=>{
      setNote(event.target.value);
      const first=notes.find(n=>n.id===event.target.value)?.blocks.find(isText);
      setBlock(first?.id);if(kind==='edit') setValue(textOf(first));
    }}>
      {notes.map(n=><option key={n.id} value={n.id}>{displayTitle(n)} · Revision {n.revision}</option>)}
    </select></label>}
    {kind==='edit'&&<>
      <label>Paragraph<select value={block??''} onChange={event=>{
        setBlock(event.target.value);setValue(textOf(paragraphs.find(b=>b.id===event.target.value)));
      }}>{paragraphs.map((p,i)=><option key={p.id} value={p.id}>{i+1}. {p.text.slice(0,60)||'Empty paragraph'}</option>)}</select></label>
      <div className="decision-quote"><small>Now</small><p>{selected?.text||'Empty paragraph'}</p></div>
    </>}
    {kind==='outside'&&<>
      <label>Destination<input required value={destination} maxLength={240} onChange={event=>setDestination(event.target.value)}/></label>
      <label>Recipients, separated by commas<input value={recipients} onChange={event=>setRecipients(event.target.value)}/></label>
      <p>A new destination or different recipients will need a new connection and approval.</p>
    </>}
    {kind==='date'?<>
      <label>Task<select value={taskID} onChange={event=>setTask(event.target.value)}>
        {tasks.map(t=><option key={t.id} value={t.id}>{t.title}</option>)}
      </select></label>
      <label>Proposed date<input type="date" required value={due} onChange={event=>setDue(event.target.value)}/></label>
    </>:<label>{kind==='edit'?'Proposed text':kind==='warning'?'What to check':'Message'}
      <textarea value={value} rows={4} maxLength={kind==='edit'?100000:2000} onChange={event=>setValue(event.target.value)}/>
    </label>}
    <div className="desk-actions">
      <button type="submit" className="btn primary" disabled={!next||!d.online||d.busy}>{previous?'Replace proposal':'Prepare for review'}</button>
      <button type="button" className="btn" onClick={close}>Cancel</button>
    </div>
  </form>;
}

function Detail({desk:d,item:i,edit}:{desk:Desk;item:Decision;edit:()=>void}) {
  const [version,seen]=useState(i.version);
  const [reading,setReading]=useState<Note>();
  const e=i.proposal.effect;
  const source=d.data.notes.find(n=>n.id===i.proposal.source.note);
  const active=i.state==='open'||i.state==='deferred';
  const pending=d.cancellations.some(r=>'decision'in r.command&&r.command.decision===i.id);
  const blocked=pending||d.busy||version!==i.version;
  const action=(choice:DecisionChoice,title:string,primary=false)=><button type="button"
    className={primary?'btn primary':'btn'} disabled={blocked||(!d.online&&choice!=='withdraw')}
    onClick={()=>choice==='withdraw'?d.withdraw(i):d.decide(i.space,{kind:'respond',decision:i.id,version,choice})}>{title}</button>;
  const notice=(state:Decision['notice'],text:string)=><button className="text-btn" disabled={blocked||!d.online}
    onClick={()=>d.decide(i.space,{kind:'notice',decision:i.id,version,state})}>{text}</button>;
  async function show(note:string,revision:number) {
    try {
      const result=await call({action:'revision',note,revision,owner:d.data.owner});
      if(result.versionNote?.space===i.space) setReading(result.versionNote);
      else d.setProblem('This version is no longer in the project.');
    } catch {d.setProblem('This version could not be opened. Check access and your connection.');}
  }
  const versionLink=(kind:string,title:string,ref:Proposal['source'])=>
    <button className="text-btn" onClick={()=>show(ref.note,ref.revision)}>{kind} · {title} · Revision {ref.revision}</button>;
  if(reading) return <>
    <button className="text-btn" onClick={()=>setReading(undefined)}><ArrowLeft/> Back to decision</button>
    <h3>{displayTitle(reading)} · Revision {reading.revision}</h3>
    <ReadDocument blocks={reading.blocks}/>
  </>;
  return <article className="decision-detail">
    <p className="eyebrow">{project(d,i.space)} · {decisionTitle(e)}</p>
    <h3>{i.proposal.summary}</h3>
    <p className="decision-state" role="status">{decisionStatus[i.state]} · Proposal {i.version}</p>
    <div className="decision-versions">
      {versionLink('Source',i.sourceTitle,i.proposal.source)}
      {i.imported&&<button className="text-btn" onClick={()=>d.sources(undefined,{space:i.space,file:i.imported!.file,
        revision:i.imported!.revision})}>Imported text · {i.imported.name} · Revision {i.imported.revision} · {i.imported.where}</button>}
      {!i.evidence&&'target'in e&&versionLink('Target',i.targetTitle,e.target)}
    </div>
    {i.evidence?<EvidenceReview desk={d} item={i}/>:e.kind==='edit'?<div className="decision-diff">
      <div className="decision-quote"><small>Before</small><p>{i.before||'Empty paragraph'}</p></div>
      <div className="decision-quote proposed"><small>Proposed</small><p>{e.text||'Empty paragraph'}</p></div>
    </div>:e.kind==='date'?<div className="decision-quote"><small>{i.targetTitle}</small>
      <p>{e.previous??'No due date'} <ArrowRight/> {e.due}</p></div>:
      e.kind==='warning'?<p className="decision-quote">{e.detail}</p>:
      <div className="decision-quote"><p>Destination · {e.destination}</p>
        {!!e.recipients.length&&<p>Recipients · {e.recipients.join(', ')}</p>}<p>{e.message}</p></div>}
    {i.box&&<p className="muted">{i.box.sample?'Box sample':'Box'} · Source revision {i.box.revision}
      {i.box.item?' · Copy '+i.box.item+' · Revision '+i.box.resultRevision:''}</p>}
    {i.outcome&&<p className="decision-result">{i.outcome}</p>}
    {i.revision&&'target'in e&&versionLink('Result',i.targetTitle,{note:e.target.note,revision:i.revision})}
    {needsReview(i)&&<p>{i.authority}</p>}
    {!i.evidence&&(active||i.state==='approved')&&<p className="muted">Expires {new Date(i.expiresAt).toLocaleString()}</p>}
    {version!==i.version&&<p className="desk-warning">The proposal changed while you were reading.
      <button className="text-btn" onClick={()=>seen(i.version)}>Review version {i.version}</button></p>}
    {pending&&<p className="desk-warning" role="status">Withdrawal saved on this browser. Waiting for confirmation. This may already have been applied elsewhere.</p>}
    {!i.evidence&&<div className="desk-actions">
      {active&&!i.previewOnly&&(e.kind==='warning'?action('acknowledge','Acknowledge warning',true):action('approve','Approve this version',true))}
      {i.state==='approved'&&e.kind!=='outside'&&action('apply',e.kind==='date'?'Apply date':'Apply approved edit',true)}
      {i.box&&['approved','unknown','applying'].includes(i.state)&&<button className="btn primary"
        disabled={blocked||!d.online} onClick={()=>d.send({action:'boxTransfer',owner:i.owner,space:i.space,decision:i.id})}>
        {i.state!=='approved'?'Check destination':i.box.sample?'Create sample copy':'Create Box copy'}</button>}
      {!i.box&&(active||i.state==='approved'||i.state==='changed')&&source&&
        <button className="btn" disabled={blocked||!d.online} onClick={edit}>{i.state==='changed'?'Review latest version':'Edit proposal'}</button>}
      {i.state==='open'&&action('defer','Defer')}
      {(active||i.state==='changed')&&action('reject','Reject')}
      {(active||i.state==='approved'||i.state==='changed')&&action('withdraw','Withdraw')}
      {i.reversible&&action('undo','Undo change')}
    </div>}
    <div className="decision-notices">
      {i.notice==='unread'&&notice('read','Mark read')}
      {(i.notice==='read'||i.notice==='unread')&&notice('dismissed','Dismiss alert')}
      {i.notice!=='archived'?notice('archived','Archive alert'):notice('read','Return to alerts')}
      {i.notice==='dismissed'&&notice('read','Return to alerts')}
    </div>
    <h4>Activity</h4>
    <ol className="project-activity">{[...i.history].reverse().map(event=><li key={event.id}>
      <div>{event.label}</div><small>{event.by} · {shortTime(event.at)} · Proposal {event.version}
        {event.revision&&' · Revision '+event.revision}</small>
    </li>)}</ol>
  </article>;
}

const filters:ReviewFilter[]=['Review','Alerts','Archive','Results'];
export function DecisionCenter({desk:d}:{desk:Desk}) {
  const [editing,edit]=useState<Decision>();
  const [base,setBase]=useState<Note>();
  const selected=d.decisions.find(i=>i.id===d.decisionID);
  const visible=d.decisions.filter(i=>matches(i,d.filter));
  const sessions=(f:ReviewFilter)=>(d.data.library?.schedule?.jobs??[]).filter(j=>
    (f==='Review'&&j.state==='review')||(f==='Results'&&j.state==='finished'));
  const plans=sessions(d.filter);
  const conflicts=d.filter==='Review'?d.data.reviews:[];
  const source=selected?d.data.notes.find(n=>n.id===selected.proposal.source.note):d.current;
  if(base) return <Compose desk={d} source={base} previous={editing} close={()=>{edit(undefined);setBase(undefined);}}/>;
  if(d.decisionID) return <>
    <button className="text-btn decision-back" onClick={()=>{d.selectDecision(undefined);d.setProblem('');}}><ArrowLeft/> Back to {d.filter}</button>
    {selected?<Detail desk={d} item={selected} key={selected.id} edit={()=>{if(source){edit(selected);setBase(source);}}}/>:
      <p>The decision is no longer available here. Check Archive &amp; Trash or refresh the workspace.</p>}
  </>;
  return <>
    <nav className="project-tabs decision-tabs" aria-label="Review filters">
      {filters.map(f=>{
        const count=d.decisions.filter(i=>matches(i,f)).length+sessions(f).length+(f==='Review'?d.data.reviews.length:0);
        return <button key={f} aria-current={f===d.filter?'page':undefined} onClick={()=>d.setFilter(f)}>{f} {count>0?count:''}</button>;
      })}
    </nav>
    {d.current&&d.filter==='Review'&&!d.draft&&<button className="text-btn decision-new" onClick={()=>setBase(d.current)}><PencilLine/> Prepare a proposal</button>}
    {conflicts.map(r=><button className="decision-row" key={r.id} onClick={event=>d.showReview(r,event.currentTarget)}>
      <Inbox/><span><small>Competing edit · {r.author}</small><strong>{r.write.title||'Untitled note'}</strong></span><ChevronRight/>
    </button>)}
    {plans.map(j=><SessionRow key={j.id} desk={d} job={j}/>)}
    {visible.map(i=><Row key={i.id} desk={d} item={i}/>)}
    {!visible.length&&!conflicts.length&&!plans.length&&<p className="intro">{d.filter==='Review'?'You’re caught up. Open a saved note to propose an edit or flag a source.':
      d.filter==='Results'?'Completed decisions will appear here.':d.filter==='Archive'?'Dismissed and archived alerts will stay here.':'You have no alerts.'}</p>}
  </>;
}
