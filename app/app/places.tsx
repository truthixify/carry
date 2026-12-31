import { useState } from 'react';
import { Bookmark, ChevronRight } from 'lucide-react';
import { type Note,displayTitle } from '../../lib/carry/contract';
import { isAnnotation,isText } from '../../lib/carry/document';
import { latestText } from '../../lib/carry/sharing';
import { type Position,excerpt } from '../../lib/carry/navigation';
import { projectTitle } from '../../lib/carry/projects';
import { beforeArrow,afterArrow } from './feedback-room';
import { useChecked } from './checked-read';
import { CheckAgain,Highlight,Reference } from './workspace-finder';
import type { Desk } from './use-desk';

function time(at:number) {
  return new Date(at).toLocaleString(undefined,{dateStyle:'medium',timeStyle:'short'});
}
export function Places({desk:d,space}:{desk:Desk;space?:string}) {
  const saved=d.data.library?.checkpoints?.filter(c=>!space||c.space===space);
  if(!saved?.length) return null;
  return <section className="places">
    <h2 className="eyebrow">Pick up where you left off</h2>
    {saved.map(c=>{
      const project=d.data.spaces.find(s=>s.id===c.space);
      return <button key={c.id} className="find-result" onClick={e=>d.showPlace(c.id,e.currentTarget)}>
        <small><Bookmark/> {project?projectTitle(d.data.spaces,project):c.project} · {c.device} · {time(c.at)}</small>
        <strong>{c.title||c.section||'Saved place'}</strong><ChevronRight/>
        <span>{c.position?.next||c.reason}</span>
      </button>;
    })}
  </section>;
}

export function SavePlace({desk:d,note:n}:{desk:Desk;note:Note}) {
  const [base]=useState(n.revision);
  const [old]=useState(()=>d.data.library?.checkpoints?.find(c=>c.space===n.space));
  const latest=d.data.library?.checkpoints?.find(c=>c.space===n.space);
  const paragraphs=n.blocks.filter(isText);
  const [range,setRange]=useState(()=>{
    const at=d.cursor.current;
    return at?.note===n.id&&at.revision===n.revision?at.range:{block:paragraphs[0]?.id??'',start:0,end:0};
  });
  const block=paragraphs.find(b=>b.id===range.block);
  const [activity,setActivity]=useState('');
  const [next,setNext]=useState('');
  const [task,choose]=useState('');
  const [question,ask]=useState('');
  const project=d.data.spaces.find(s=>s.id===n.space);
  const tasks=project?.organization?.tasks.filter(t=>!t.done&&(!t.note||t.note===n.id))??[];
  const related=tasks.find(t=>t.id===task)?.source;
  const pinned=d.reading?.space===n.space?d.reading.source:undefined;
  const [ref,chooseRef]=useState(pinned?'chosen':'');
  const source=ref==='chosen'?pinned:ref==='task'?related:undefined;
  const reference=useChecked(d,source?{action:'passage',owner:d.data.owner,space:n.space,source}:undefined);
  const feedback=useChecked(d,{action:'sharedContent',owner:d.data.owner,space:n.space,note:n.id});
  const questions=n.blocks.filter(isAnnotation).filter(b=>b.style==='question'&&!b.detached&&!b.resolved)
    .map(b=>({id:b.id,title:b.text,kind:'annotation' as const}));
  const threads=(feedback.value?.room?.selected?.threads??[]).filter(t=>!t.resolved&&!t.anchor.detached)
    .map(t=>({id:t.id,title:latestText(t.messages[0]),kind:'thread' as const}));
  const options=[...questions,...threads];
  if(d.draft||n.revision!==base||!project||!block||old?.id!==latest?.id) return <>
    <p>The note or saved place changed. Check it before saving a new place.</p>
    {latest&&<button className="btn" onClick={()=>d.showPlace(latest.id)}>Check saved place</button>}
    <button className="text-btn" onClick={()=>d.setPanel(undefined)}>Return to note</button>
  </>;
  const valid=activity.trim()&&next.trim()&&range.end-range.start<=16000&&
    (!question||options.some(o=>o.id===question))&&(!ref||reference.value?.passage?.access==='project');
  async function save() {
    if(!valid) return;
    const q=options.find(o=>o.id===question);
    const position:Position={note:n.id,revision:n.revision,...range,activity,next,task:task||undefined,
      question:q?{id:q.id,kind:q.kind}:undefined,source};
    const r=await d.send({action:'checkpoint',...d.mutation(),space:n.space,position,previous:old?.id});
    if(r?.receipt) {d.setReading(undefined);d.showPlace(r.receipt.operation);}
  }
  return <form className="carry-finder" onSubmit={e=>{e.preventDefault();void save();}}>
    <small>{projectTitle(d.data.spaces,project)} · {displayTitle(n)} · Revision {n.revision}</small>
    {old&&<p>This replaces your place saved from {old.device} on {time(old.at)}. <button type="button" className="text-btn"
      onClick={()=>d.showPlace(old.id)}>Review it</button></p>}
    <label>Section<select value={block.id} onChange={e=>setRange({block:e.target.value,start:0,end:0})}>
      {paragraphs.map((b,i)=><option key={b.id} value={b.id}>{i+1} · {b.text.slice(0,84)||'Empty paragraph'}</option>)}
    </select></label>
    <label>Select words or place the cursor<textarea key={block.id} rows={4} value={block.text} readOnly
      onKeyDown={beforeArrow} onKeyUp={afterArrow}
      onSelect={e=>setRange({block:block.id,start:e.currentTarget.selectionStart,end:e.currentTarget.selectionEnd})}/></label>
    <div className="place-range">
      <small>{range.start===range.end?'Cursor at '+range.start:range.end-range.start+' characters selected'}</small>
      <button type="button" className="text-btn" onClick={()=>setRange({block:block.id,start:0,end:block.text.length})}>Use full paragraph</button>
    </div>
    {range.end-range.start>16000?<p role="alert">Select up to 16,000 characters.</p>:
      range.end>range.start&&<Highlight value={excerpt(block.text,range.start,range.end,12)}/>}
    <div className="field-pair">
      <label>Task<select value={task} onChange={e=>{
        choose(e.target.value);chooseRef(tasks.find(t=>t.id===e.target.value)?.source?'task':pinned?'chosen':'');
      }}>
        <option value="">None</option>{tasks.map(t=><option key={t.id} value={t.id}>{t.title}</option>)}
      </select></label>
      <label>Open question<select value={question} onChange={e=>ask(e.target.value)}>
        <option value="">None</option>{options.map(q=><option key={q.id} value={q.id}>{q.title}</option>)}
      </select></label>
    </div>
    {feedback.error&&<CheckAgain error={feedback.error} retry={feedback.retry}/>}
    {pinned||related?<label>Source passage<select value={ref} onChange={e=>chooseRef(e.target.value)}>
      <option value="">None</option>{pinned&&<option value="chosen">Selected passage</option>}
      {related&&<option value="task">Linked task passage</option>}
    </select></label>:<small>To include a source, open a passage in Search workspace or select a task with a source.</small>}
    {source&&(reference.value?.passage?<Reference desk={d} item={reference.value.passage} space={n.space} controls={false}/>:
      <CheckAgain error={reference.error} retry={reference.retry}/>)}
    <label>What were you working on?<input placeholder="Checking the second reading" required maxLength={200}
      value={activity} onChange={e=>setActivity(e.target.value)}/></label>
    <label>Next action<textarea rows={2} required maxLength={500} value={next} onChange={e=>setNext(e.target.value)}/></label>
    <button className="btn primary" disabled={d.busy||!valid||!d.online}>{old?'Replace saved place':'Save across devices'}</button>
  </form>;
}
export function ResumePlace({desk:d}:{desk:Desk}) {
  const c=d.data.library?.checkpoints?.find(p=>p.id===d.marker);
  const checked=useChecked(d,c?{action:'resume',owner:d.data.owner,space:c.space,checkpoint:c.id}:undefined);
  const [confirm,ask]=useState(false);
  if(!c) return <><p>This place changed. Choose a current saved place.</p><Places desk={d}/></>;
  const view=checked.value?.resume;
  if(!view) return <CheckAgain error={checked.error} retry={checked.retry}/>;
  const cp=view.checkpoint;
  const pos=cp.position;
  const local=d.drafts.filter(x=>x.write.space===c.space);
  return <div className="carry-finder">
    <small>{cp.project} · {cp.device} · Saved {time(cp.at)}</small>
    <h3>{cp.title||'Saved place'}</h3>
    {pos&&<>
      {view.excerpt&&<Highlight value={view.excerpt}/>}
      {cp.task&&<p><strong>Task</strong> · {cp.task}</p>}
      {cp.question&&<p><strong>Open question</strong> · {cp.question}</p>}
      {view.passage&&<Reference desk={d} item={view.passage} space={cp.space}/>}
      <p><strong>Activity</strong> · {pos.activity}</p><p><strong>Next</strong> · {pos.next}</p>
    </>}
    <small>{cp.reason} Last synced {time(d.checkedAt)}</small>
    <div className="desk-actions">
      {pos&&<button className="btn primary" onClick={()=>{
        d.setReading(pos.source?{source:pos.source,space:cp.space}:undefined);
        d.jump(pos.note,pos.revision,{block:pos.block,start:pos.start,end:pos.end});
      }}>Follow on this device</button>}
      {d.data.spaces.some(s=>s.id===cp.space)?<button className="btn" onClick={()=>d.visit(cp.space)}>Open project</button>:
        <button className="btn" onClick={()=>d.open('shelf')}>Archive &amp; Trash</button>}
      {!!local.length&&<button className="text-btn" onClick={()=>d.open('pending')}>Review local drafts</button>}
    </div>
    {confirm?<div className="desk-actions">
      <button className="btn danger" disabled={d.busy} onClick={async()=>{
        if(await d.send({action:'checkpoint',...d.mutation(),space:c.space,previous:c.id})) d.setPanel(undefined);
      }}>Clear on all devices</button>
      <button className="btn" onClick={()=>ask(false)}>Cancel</button>
    </div>:<button className="text-btn" onClick={()=>ask(true)}>Clear saved place</button>}
  </div>;
}
