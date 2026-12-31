import { useRef,useState } from 'react';
import { ArrowLeft,CalendarClock,ChevronRight,FileText,Plus } from 'lucide-react';
import { eligibleBrief,statusNames,type Preparation,type PreparationRequest,type Schedule } from '../../lib/carry/preparation';
import { projectTitle } from '../../lib/carry/projects';
import { sizeLabel } from '../../lib/carry/sources';
import type { Desk } from './use-desk';
import { useChecked } from './checked-read';
import { Reference,CheckAgain } from './workspace-finder';
import './sessions.css';

function project(d:Desk,id:string) {
  const s=d.data.spaces.find(p=>p.id===id);
  return s?projectTitle(d.data.spaces,s):'Unavailable project';
}
const when=(ms:number,zone?:string)=>new Date(ms).toLocaleString(undefined,
  {dateStyle:'medium',timeStyle:'short',timeZone:zone});
type Command=PreparationRequest['command'];
const change=(d:Desk,command:Command)=>d.send({action:'prepareSession',...d.mutation(),command});
export function SessionRow({desk:d,job:j}:{desk:Desk;job:Preparation}) {
  return <button className="decision-row" onClick={()=>d.sessions(undefined,{job:j.id})}>
    <CalendarClock/><span><small>{statusNames[j.state]} · {project(d,j.space)} · {j.minutes} min</small>
      <strong>{j.outcome}</strong></span><ChevronRight/>
  </button>;
}

function RequestSession({desk:d,schedule:p,file}:{desk:Desk;schedule:Schedule;file?:string}) {
  const files=(d.data.library?.files??[]).filter(eligibleBrief);
  const initial=files.find(f=>f.file===file);
  const [space,choose]=useState(initial?.space??d.current?.space??d.space?.id??files[0]?.space??d.data.spaces[0]?.id??'');
  const [selected,select]=useState(initial?initial.file+'@'+initial.revision:'');
  const [goal,write]=useState('');
  const [minutes,duration]=useState(30);
  const [timing,setTiming]=useState('now');
  const [at,setAt]=useState('');
  const last=useRef<{body:string;operation:string}>(undefined);
  const zone=Intl.DateTimeFormat().resolvedOptions().timeZone;
  const runAt=timing==='now'?0:Date.parse(at);
  const choices=files.filter(f=>f.space===space);
  const item=choices.find(f=>f.file+'@'+f.revision===selected);
  return <form className="carry-finder session-form" onSubmit={async e=>{
    e.preventDefault();
    if(!item||!Number.isSafeInteger(runAt)) return;
    const command:Command={kind:'schedule',policy:p.version,space,file:item.file,revision:item.revision,minutes,
      outcome:goal.trim(),zone,runAt};
    const body=JSON.stringify(command);
    if(last.current?.body!==body) last.current={body,operation:crypto.randomUUID()};
    const r=await d.send({action:'prepareSession',owner:d.data.owner,operation:last.current.operation,command});
    if(r?.receipt?.preparation) d.setSessionPage({job:r.receipt.preparation});
  }}>
    <label>Project<select value={space} onChange={e=>{choose(e.target.value);select('');}}>
      {d.data.spaces.map(s=><option key={s.id} value={s.id}>{projectTitle(d.data.spaces,s)}</option>)}
    </select></label>
    {choices.length?<label>Brief<select required value={selected} onChange={e=>select(e.target.value)}>
      <option value="">Choose one file</option>
      {choices.map(f=><option key={f.file} value={f.file+'@'+f.revision}>{f.name} · v{f.revision}
        {f.provider==='box-sample'?' · Box sample':f.provider==='box'?' · Box':''}
        {choices.some(o=>o.name===f.name&&o.file!==f.file)?' · '+f.file.slice(0,6):''}</option>)}
    </select></label>:<><p>Add a brief with readable text to this project.</p>
      <button className="btn" type="button" onClick={()=>d.sources(undefined,space?{space}:undefined)}><FileText/>Files &amp; sources</button></>}
    {selected&&!item&&<small role="alert">That version is unavailable. Check the latest brief.</small>}
    <label>What do you want to finish?<input required maxLength={160} value={goal} onChange={e=>write(e.target.value)}
      placeholder="Draft the methods section"/></label>
    <div className="field-pair">
      <label>Session length<select value={minutes} onChange={e=>duration(Number(e.target.value))}>
        {[10,15,20,25,30,45,60,90,120].map(n=><option value={n} key={n}>{n} minutes</option>)}
      </select></label>
      <label>Prepare<select value={timing} onChange={e=>setTiming(e.target.value)}>
        <option value="now">Next available</option><option value="later">Choose time</option>
      </select></label>
    </div>
    {timing==='later'&&<label>Preparation time · {zone}<input required type="datetime-local" value={at} onChange={e=>setAt(e.target.value)}/></label>}
    <small>{p.mode==='private'?'Your private Sprite':'The simulation'} will read only the selected revision and your goal.
      Review the suggested session and any deadline before taking action. No calendar posting or file changes.</small>
    <button className="btn primary" disabled={!d.online||d.busy||!item||!goal.trim()||!p.enabled||!p.mode}>
      {timing==='now'?'Request preparation':'Schedule preparation'}</button>
  </form>;
}

function Details({desk:d,job:j,schedule:p}:{desk:Desk;job:Preparation;schedule:Schedule}) {
  const {space,plan}=j;
  const file=d.data.library?.files?.find(f=>f.file===j.file&&f.space===space);
  const checked=useChecked(d,plan?{action:'passage',owner:d.data.owner,space,source:plan.source}:undefined);
  const passage=checked.value?.passage;
  const allowed=passage?.state==='current'&&passage.access==='project';
  const scope={job:j.id,version:j.version};
  const disabled=!d.online||d.busy;
  const review=(choice:'keep'|'dismiss'|'reopen')=>change(d,{...scope,kind:'review',choice});
  return <article className="session-detail carry-finder">
    <div><small>{statusNames[j.state]} · {project(d,space)} · {j.minutes} minutes</small>
      <h3>{j.outcome}</h3><p role="status">{j.progress}</p></div>
    <div><strong>{file?.name??'Unavailable file'} · v{j.revision}</strong>
      <small>{j.provider==='local'?'Imported file':j.provider==='box'?'Box':'Box sample'} · {j.mode==='private'?'Private Sprite':'Simulation'}</small>
      <small>Requested on {j.requestedBy} · {when(j.scheduledAt)}<br/>
        Preparation · {when(j.runAt,j.zone)} ({j.zone}){j.completedAt&&<><br/>Prepared · {when(j.completedAt)}</>}
        {j.next&&j.next!==j.runAt&&<><br/>Next attempt · {when(j.next)}</>}
      </small>
    </div>
    {plan&&(!passage?<CheckAgain error={checked.error} retry={checked.retry}/>:allowed?<section className="session-plan">
      <h4>{plan.deadline?'Suggested deadline · '+plan.deadline:'Confirm the deadline'}</h4>
      <p>{plan.caution??plan.reason}</p>
      <Reference desk={d} space={space} item={passage} controls={false}/>
      <button className="text-btn" onClick={()=>d.readPassage(space,plan.source)}>Open source passage</button>
      <h4>Your session</h4>
      <ol>{plan.steps.map((s,i)=><li key={i}><strong>{s.minutes} min</strong><span>{s.instruction}</span></li>)}</ol>
      {j.state==='review'?<div className="desk-actions">
        <button className="btn primary" disabled={disabled} onClick={()=>review('keep')}>Keep plan</button>
        <button className="btn" disabled={disabled} onClick={()=>review('dismiss')}>Dismiss</button>
      </div>:<button className="btn" disabled={disabled} onClick={()=>review('reopen')}>Return to review</button>}
    </section>:<p>This source changed. Refresh the workspace to check permission.</p>)}
    <div className="desk-actions">
      {j.retryable&&<button className="btn" disabled={disabled||!p.enabled||p.mode!==j.mode||j.ceilingCents!==p.ceilingCents}
        onClick={()=>change(d,{kind:'retry',policy:p.version,...scope})}>Retry preparation</button>}
      {(j.state==='waiting'||j.state==='running'||j.retryable)&&<button className="btn" disabled={disabled}
        onClick={()=>change(d,{kind:'cancel',...scope})}>Cancel preparation</button>}
      {j.state==='blocked'&&<button className="text-btn" onClick={()=>d.sources(undefined,{space})}>Check files &amp; connections</button>}
      {!plan&&<button className="text-btn" disabled={d.busy} onClick={()=>d.refresh()}>Refresh status</button>}
    </div>
    <details>
      <summary>Activity &amp; usage · {j.attempts.length} {j.attempts.length===1?'attempt':'attempts'}</summary>
      <p>Permission covers one brief and a proposed plan. The request expires {when(j.expires)}.
        {j.mode==='private'?' The cap applies to the whole worker. Final charges are reported by the provider.':' This simulation has no provider charge.'}</p>
      {j.attempts.map((a,i)=><section key={a.id}>
        <strong>Attempt {i+1} · {a.state} · {when(a.started)}</strong>
        {a.message&&<p>{a.message}</p>}
        <small>{a.contact?'Worker contact · '+when(a.contact):'No confirmed contact'}
          {a.checkpointAt&&' · Saved '+when(a.checkpointAt)}{a.resumed&&' · Resumed'}
          {a.ended&&' · Ended '+when(a.ended)}</small>
        <small>{a.cpuMs===undefined?'CPU time unknown':a.cpuMs+' ms CPU'} · {sizeLabel(a.inputBytes+a.outputBytes)} payload · {sizeLabel(a.storageBytes)} checkpoint</small>
        {j.mode==='private'&&<small>{a.meter?'Worker estimate · '+(a.meter.start!==undefined?a.meter.start+'¢ → ':'')+a.meter.end+'¢ · '+when(a.meter.observedAt)+(a.meter.later?' · Later reading.':'')+' Usage can post later.':'No worker cost reading for this attempt.'}</small>}
        <small>{a.reads} connector {a.reads===1?'check':'checks'} · {a.ceilingCents}¢ worker limit</small>
      </section>)}
    </details>
  </article>;
}
export function Sessions({desk:d}:{desk:Desk}) {
  const p=d.data.library?.schedule;
  const {job,file}=d.sessionPage;
  const [compose,setCompose]=useState(false);
  const add=compose||!!file;
  const selected=p?.jobs.find(j=>j.id===job);
  const back=()=>{setCompose(false);d.setSessionPage({});d.setProblem('');};
  if(!p) return <p>There is no active worker window for this account.</p>;
  if(job||add&&p.enabled&&p.mode) return <div className="carry-finder">
    <button className="text-btn" onClick={back}><ArrowLeft/>All sessions</button>
    {selected?<Details key={selected.id} desk={d} schedule={p} job={selected}/>:job?<p>That session is no longer available here.</p>:
      <RequestSession desk={d} schedule={p} file={file}/>}
  </div>;
  return <div className="session-list carry-finder">
    {p.mode&&p.until?<><div>
      <strong>{p.mode==='private'?'Private Sprite':'Simulation'} · Scheduling {p.enabled?'on':'off'}</strong>
      <small>Available through {when(p.until)} · {p.ceilingCents}¢ worker limit</small>
      <p>{p.enabled?'Turning off scheduling stops pending work. You can still review prepared sessions.':
        'Allow Carry to prepare a session from one brief you choose, even after you close the app.'}</p>
    </div>
    <div className="desk-actions">
      {p.enabled&&<button className="btn primary" onClick={()=>setCompose(true)}><Plus/>New session</button>}
      <button className={p.enabled?'text-btn':'btn primary'} disabled={d.busy||!d.online}
        onClick={()=>change(d,{kind:'permission',version:p.version,enabled:!p.enabled})}>
        {p.enabled?'Turn off scheduling':'Enable scheduling'}</button>
    </div></>:<p>The worker window has ended. Your notes and previous sessions remain available.</p>}
    {!d.online&&<p role="status">Reconnect to change a request or check a plan.</p>}
    <div>{p.jobs.map(j=><SessionRow key={j.id} desk={d} job={j}/>)}</div>
  </div>;
}
