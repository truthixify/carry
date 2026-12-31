import { useEffect, useState } from 'react';
import { ArrowRight, BookOpen, FileSearch } from 'lucide-react';
import { readPosition, type Claim, type EvidencePosition, type EvidenceRef, type EvidenceRequest } from '../../lib/carry/evidence';
import type { Decision } from '../../lib/carry/decisions';
import type { SourceDetails, SourceView } from '../../lib/carry/sources';
import { isAnnotation, type Annotation } from '../../lib/carry/document';
import { call } from '../carry-client';
import type { Desk } from './use-desk';

type Props={desk:Desk;space:string;value?:EvidenceRef;set:(ref?:EvidenceRef)=>void;required?:boolean;valid:(v:boolean)=>void};
export function EvidencePicker({desk:d,space,value,set,required,valid}:Props) {
  const options=d.data.library?.files?.filter(f=>f.space===space&&['csv','text','markdown','pdf'].includes(f.kind))??[];
  const [file,choose]=useState(value?.file??'');
  const [view,show]=useState<SourceView>();
  const [error,fail]=useState('');
  const [revision,revise]=useState(value?.revision);
  const [query,find]=useState('');
  const selected=options.find(m=>m.file===file);
  const version=revision??selected?.revision;
  const loaded=selected&&view?.meta.file===file&&view.meta.revision===version?view:undefined;
  const data=loaded?.details;
  const position=value?.position;
  useEffect(()=>{
    let current=true;
    fail('');show(undefined);find('');
    if(!file||!selected||!version) return;
    call({action:'readSource',owner:d.data.owner,space,file,revision:version,include:'details'})
      .then(reply=>{if(current) show(reply.sourceFile);})
      .catch(()=>{if(current) fail('This revision is unavailable. Check your access or choose another file.');});
    return ()=>{current=false;};
  },[d.data.owner,space,file,version,selected?.file]);
  function select(next:EvidencePosition) {
    if(!data||!version) return;
    set({file,revision:version,capturedAt:Date.now(),position:next});
  }
  const reading=position&&data&&readPosition(data,position);
  const ready=!!(reading?.found&&reading.reading.value.trim()&&reading.reading.value.length<=16000)||!file&&!required;
  useEffect(()=>{valid(ready);},[ready,valid]);
  if(!options.length) return <small>{required?'Choose or add a readable file in this project first.':'To cite a saved source, import a file in Files & sources.'}</small>;
  return <div className="source-anchor">
    <label>Evidence file<select value={file} required={required} onChange={e=>{
      choose(e.target.value);set(undefined);revise(undefined);
    }}>
      <option value="">{required?'Choose a file':'No file · Citation details only'}</option>
      {options.map(m=><option key={m.file} value={m.file}>{m.name} · Revision {m.revision}</option>)}
    </select></label>
    {file&&!selected&&<p role="alert">The selected source is no longer available.</p>}
    {selected&&!loaded&&<p role="status">{error||'Opening the selected revision…'}</p>}
    {loaded&&data&&<>
      {loaded.versions.length>1&&!required&&<label>Source revision<select value={version} onChange={e=>{revise(e.target.value);set(undefined);}}>
        {loaded.versions.map(v=><option key={v.revision} value={v.revision}>{v.name} · Revision {v.revision}</option>)}
      </select></label>}
      {data.kind==='csv'?<CellChoice data={data} position={position} select={select}/>:<>
        <label>Find evidence<input type="search" value={query} placeholder="Search a page or line" onChange={e=>find(e.target.value)}/></label>
        <div className="source-locations">
          {data.locations.filter(l=>!!l.text.trim()&&l.text.toLowerCase().includes(query.toLowerCase())).slice(0,40).map(l=>
            <button type="button" className="text-btn" key={l.label} onClick={()=>select({
              kind:'passage',at:l.page?'page':'line',number:(l.page??l.line)!,heading:l.heading,start:0,end:l.text.length,whole:true,
            })}><strong>{l.label}</strong> {l.text.slice(0,110)}</button>)}
        </div>
        {position?.kind==='passage'&&<RangeChoice data={data} p={position} select={select}/>}
      </>}
      {reading&&(reading.found?<div className="evidence-reading">
        <small>{reading.reading.where}</small>
        <p>{reading.reading.value} {reading.reading.unit}</p>
        <small>Linked to revision {version}. Later changes will be checked.</small>
      </div>:<p className="desk-warning">{reading.reason}</p>)}
    </>}
    {file&&(!reading?.found||!reading.reading.value.trim()||reading.reading.value.length>16000)&&
      <p className="muted">Choose a nonempty value or passage of up to 16,000 characters.</p>}
  </div>;
}

function CellChoice({data,position,select}:{data:SourceDetails;position?:EvidencePosition;select:(p:EvidencePosition)=>void}) {
  const headers=data.headers??[],rows=data.rows??[];
  const current=position?.kind==='cell'?position:undefined;
  const key=current?.key??headers[0];
  const column=current?.column??headers.find(h=>h!==key)??'';
  const unitColumn=current?current.unitColumn:headers.find(h=>/^units?$/i.test(h)&&h!==column&&h!==key);
  const raw=current??{kind:'cell' as const,key,column,row:'',unitColumn};
  const index=headers.indexOf(key);
  return <>
    <div className="source-pair">
      <label>Key column<select value={key} onChange={e=>select({...raw,key:e.target.value,row:'',
        column:e.target.value===column?key:column})}>
        {headers.map((h,i)=><option key={i}>{h}</option>)}</select></label>
      <label>Value column<select value={column} onChange={e=>select({...raw,column:e.target.value})}>
        {headers.map((h,i)=><option key={i} disabled={h===key}>{h}</option>)}</select></label>
    </div>
    <label>Row key<select value={raw.row} required onChange={e=>select({...raw,row:e.target.value})}>
      <option value="">Select a row</option>
      {rows.map((row,i)=><option key={i} value={row[index]}>{row[index]||'Blank'}</option>)}
    </select></label>
    {headers.length>2&&<label>Units column (optional)<select value={unitColumn??''}
      onChange={e=>select({...raw,unitColumn:e.target.value||undefined})}>
      <option value="">No units</option>
      {headers.map((h,i)=><option key={i} disabled={h===key||h===column}>{h}</option>)}
    </select></label>}
  </>;
}

function RangeChoice({data,p,select}:{data:SourceDetails;p:Extract<EvidencePosition,{kind:'passage'}>;select:(p:EvidencePosition)=>void}) {
  const row=data.locations.find(l=>l[p.at]===p.number);
  if(!row) return null;
  return <label>Select part of {row.label.toLowerCase()} or keep it all
    <textarea readOnly rows={4} value={row.text} onSelect={e=>{
      const {selectionStart:start,selectionEnd:end}=e.currentTarget;
      if(end>start) select({...p,start,end,whole:false});
    }}/>
  </label>;
}

export function EvidenceLink({desk:d,item:b}:{desk:Desk;item:Annotation}) {
  const ref=b.evidence;
  if(!ref) return null;
  const claim=d.data.library?.claims?.find(c=>c.note===d.current?.id&&c.claim===b.id);
  const space=d.current?.space??d.draft?.write.space;
  if(!space) return null;
  return <div className="source-anchor fixed">
    <button className="text-btn" onClick={e=>d.sources(e.currentTarget,{space,file:ref.file,revision:ref.revision})}>
      <BookOpen/>{claim?.fileName??'Cited source'} · Revision {ref.revision}</button>
    {claim?.before&&<small>{claim.before.where}</small>}
    {claim?.decision&&<button className="text-btn" onClick={e=>d.inbox(e.currentTarget,claim.decision)}>Review evidence change</button>}
    {!claim?.decision&&claim&&<small>{claim.reason}</small>}
  </div>;
}

export function EvidenceReview({desk:d,item:i}:{desk:Desk;item:Decision}) {
  const claim=d.data.library?.claims?.find(c=>c.decision===i.id&&c.claim===i.evidence?.claim);
  const note=d.data.notes.find(n=>n.id===i.proposal.source.note&&n.space===i.space);
  const annotation=note?.blocks.find(b=>b.id===claim?.claim);
  if(!claim||!note||!annotation||!isAnnotation(annotation))
    return <p className="muted">Cited revision {i.evidence?.seen}{i.evidence?.current?' · Checked against '+i.evidence.current:''}</p>;
  return <Resolution key={i.id+'@'+note.revision} desk={d} claim={claim} item={i} revision={note.revision} annotation={annotation}/>;
}
function Resolution({desk:d,claim:c,item:i,revision,annotation:b}:{desk:Desk;claim:Claim;item:Decision;revision:number;annotation:Annotation}) {
  const [action,choose]=useState<'keep'|'edit'|'reattach'|'remove'>();
  const [text,change]=useState(b.excerpt);
  const [reason,explain]=useState('');
  const [ref,update]=useState<EvidenceRef>();
  const [valid,check]=useState(false);
  const task=d.data.spaces.find(s=>s.id===c.space)?.organization?.tasks.find(t=>t.id===c.task);
  const pending=d.drafts.some(x=>x.write.note===c.note);
  const disabled=d.busy||!d.online||pending;
  const latest=c.after&&c.current?{...c.source,revision:c.current,capturedAt:Date.now()}:undefined;
  async function resolve(){
    const base={decision:i.id,note:c.note,claim:c.claim,version:i.version,base:revision};
    let command:EvidenceRequest['command'];
    if(action==='keep') command={...base,kind:'keep',reason};
    else if(action==='remove') command={...base,kind:'remove'};
    else if(action==='edit'&&latest) command={...base,kind:'edit',text,evidence:latest};
    else if(action==='reattach'&&ref) command={...base,kind:'reattach',evidence:ref};
    else return;
    await d.send({action:'evidence',...d.mutation(),space:c.space,command});
  }
  return <section className="claim-review">
    <p className="muted">Your words · Note revision {revision}</p>
    <blockquote>{b.excerpt}</blockquote>
    <p>{c.reason}</p>
    {c.fileName&&<p className="claim-file"><FileSearch/>{c.fileName}</p>}
    {c.before&&<div className="evidence-pair">
      <div><small>As cited · {c.source.revision}</small><p>{c.before.value} {c.before.unit}</p></div>
      <ArrowRight aria-hidden="true"/>
      <div><small>Current · {c.current}</small><p>{c.after?c.after.value+' '+(c.after.unit??''):'Uncertain'}</p></div>
    </div>}
    <small>Viewed {c.source.revision} · At save {c.atSave} · Document {c.documentRevision}</small>
    {c.before&&<small>{c.before.where}</small>}
    {c.after&&c.after.where!==c.before?.where&&<small>Now · {c.after.where}</small>}
    {task&&<p>Related task · {task.title}</p>}
    {pending&&<p className="desk-warning">Save the local draft before resolving this claim.</p>}
    {action?<div className="source-anchor">
      {action==='keep'?<label>Why keep these words?<textarea rows={3} value={reason} maxLength={1000} onChange={e=>explain(e.target.value)}/></label>:
        action==='remove'?<p>Remove only this citation. Keep the passage in the note.</p>:
        action==='edit'?<label>Replacement wording<textarea rows={3} maxLength={16000} value={text} onChange={e=>change(e.target.value)}/></label>:
        <EvidencePicker desk={d} space={c.space} value={ref} set={update} valid={check} required/>}
      {action==='edit'&&<small>Re-cite revision {c.current} and save a new note revision.</small>}
      <div className="desk-actions">
        <button className="btn primary" disabled={disabled||action==='keep'&&!reason.trim()||action==='edit'&&(!text.trim()||text===b.excerpt)||action==='reattach'&&(!ref||!valid)}
          onClick={resolve}>{action==='keep'?'Keep with explanation':action==='remove'?'Confirm removal':action==='edit'?'Save and re-cite':'Confirm reference'}</button>
        <button className="btn" onClick={()=>choose(undefined)}>Cancel</button>
      </div>
    </div>:<div className="desk-actions">
      {latest&&!b.detached&&<button className="btn primary" disabled={disabled} onClick={()=>choose('edit')}>Edit and re-cite</button>}
      <button className="btn" disabled={disabled} onClick={()=>choose('keep')}>Keep wording</button>
      {!b.detached&&<button className="btn" disabled={disabled} onClick={()=>choose('reattach')}>Choose another source</button>}
      <button className="text-btn" disabled={disabled} onClick={()=>choose('remove')}>Remove citation</button>
      {i.state==='open'&&<button className="text-btn" disabled={d.busy||!d.online} onClick={()=>d.decide(i.space,
        {kind:'respond',choice:'defer',decision:i.id,version:i.version})}>Defer</button>}
    </div>}
  </section>;
}
