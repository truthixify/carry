import { useState } from 'react';
import { ArrowLeft, ChevronRight, RefreshCw, Search, SlidersHorizontal } from 'lucide-react';
import { displayTitle } from '../../lib/carry/contract';
import { projectTitle } from '../../lib/carry/projects';
import { searchKinds,type Hit,type SearchRequest,type Phrase,type Passage } from '../../lib/carry/navigation';
import { useChecked } from './checked-read';
import type { Desk } from './use-desk';

export function Highlight({value}:{value:Phrase}) {
  return <span className="quoted-words">{value.before}<mark>{value.match}</mark>{value.after}</span>;
}
export function CheckAgain({error,retry}:{error?:string;retry:()=>void}) {
  return error?<div role="alert">{error} <button className="text-btn" onClick={retry}><RefreshCw/>Check again</button></div>:
    <small role="status">Checking access…</small>;
}
function bound(date:string,days=0) {
  if(!date) return;
  const local=new Date(date+'T00:00:00');
  return local.setDate(local.getDate()+days);
}
const labels={all:'All types',project:'Projects',note:'Notes',tag:'Tags',task:'Tasks',comment:'Comments',
  file:'Files & passages',link:'Links',transcript:'Transcripts'};
export function WorkspaceFinder({desk:d}:{desk:Desk}) {
  const [query,setQuery]=useState(d.findQuery);
  const [kind,setKind]=useState<SearchRequest['kind']>('all');
  const [scope,setScope]=useState<SearchRequest['scope']>('active');
  const [space,setSpace]=useState('');
  const [from,setFrom]=useState('');
  const [to,setTo]=useState('');
  const [skip,page]=useState(0);
  const [filters,toggle]=useState(false);
  const [source,read]=useState<Hit>();
  const options=[
    ...d.data.spaces.map(s=>({id:s.id,title:projectTitle(d.data.spaces,s),archived:false})),
    ...d.data.library?.closed.filter(c=>!c.note&&c.state==='archived')
      .map(c=>({id:c.space,title:c.title+' · '+c.space.slice(0,6)+' · Archived',archived:true}))??[],
  ].filter(s=>scope==='both'||s.archived===(scope==='archived'));
  const {value,error,retry}=useChecked(d,source?undefined:{action:'searchWorkspace',owner:d.data.owner,query,
    spaces:space?[space]:undefined,kind,scope,from:bound(from),until:bound(to,1),skip},180);
  const results=value?.results;
  function open(hit:Hit) {
    if(hit.source) {read(hit);return;}
    if(hit.archived) {d.open('shelf');return;}
    if(hit.file) {d.sources(undefined,{space:hit.space,file:hit.file,revision:hit.fileRevision});return;}
    if(hit.note) d.jump(hit.note,hit.revision,hit.block?{block:hit.block,start:hit.start!,end:hit.end!}:undefined);
    else d.visit(hit.space);
  }
  if(source?.source) return <div className="carry-finder">
    <button className="text-btn" onClick={()=>read(undefined)}><ArrowLeft/>Back to results</button>
    <ReadPassage desk={d} reference={{space:source.space,source:source.source}}/>
  </div>;
  return <div className="carry-finder">
    <div className="find-line">
      <div className="desk-search"><Search/><input autoFocus type="search" maxLength={240} aria-label="Find in workspace"
        placeholder="Search notes, sources and tasks" value={query} onChange={e=>{setQuery(e.target.value);page(0);}}/></div>
      <button className="icon" aria-label="Search filters" aria-expanded={filters} onClick={()=>toggle(!filters)}><SlidersHorizontal/></button>
      <button className="icon" aria-label="Refresh results" onClick={retry}><RefreshCw/></button>
    </div>
    <div className="field-pair">
      <label>Search in<select value={scope} onChange={e=>{setScope(e.target.value as typeof scope);setSpace('');page(0);}}>
        <option value="active">Active projects</option><option value="archived">Archived projects</option><option value="both">Active and archived</option>
      </select></label>
      <label>Type<select value={kind} onChange={e=>{setKind(e.target.value as typeof kind);page(0);}}>
        {searchKinds.map(k=><option key={k} value={k}>{labels[k]}</option>)}
      </select></label>
    </div>
    {filters?<><label>Limit to project<select value={space} onChange={e=>{setSpace(e.target.value);page(0);}}>
      <option value="">All included projects</option>
      {space&&!options.some(o=>o.id===space)&&<option value={space}>Unavailable project</option>}
      {options.map(s=><option key={s.id} value={s.id}>{s.title}</option>)}
    </select></label>
    <div className="field-pair">
      <label>From<input type="date" min="1970-01-01" value={from} onChange={e=>{setFrom(e.target.value);page(0);}}/></label>
      <label>Through<input type="date" min={from||'1970-01-01'} value={to} onChange={e=>{setTo(e.target.value);page(0);}}/></label>
    </div></>:(space||from||to)&&<small>{options.find(s=>s.id===space)?.title} {from||'Any date'} – {to||'Today'}</small>}
    {!results?<CheckAgain error={error} retry={retry}/>:<>
      {!results.hits.length&&<p role="status">No matching items in this search. Unfiled items stay in your private inbox.</p>}
      {results.hits.map((hit,i)=><button className="find-result" key={i} onClick={()=>open(hit)}>
        <small>{hit.project} · {hit.space.slice(0,6)}{hit.archived?' · Archived':''} · {new Date(hit.at).toLocaleDateString()}</small>
        <strong>{hit.title||'Untitled note'}</strong><ChevronRight/>
        <small>{hit.where}{hit.fileRevision?' · v'+hit.fileRevision:''}{hit.archived&&!hit.source?' · Restore to open':''}</small>
        {query&&<Highlight value={hit.excerpt}/>}
      </button>)}
      {results.notices.map((n,i)=><p className="source-notice" key={i}><strong>{n.title}</strong> · {n.reason}</p>)}
      <div className="desk-actions">
        {skip>0&&<button className="btn" onClick={()=>page(0)}>First results</button>}
        {results.more&&<button className="btn" onClick={()=>page(skip+results.hits.length)}>More results</button>}
      </div>
    </>}
  </div>;
}
export function Reference({desk:d,space,item:p,controls=true}:{desk:Desk;space:string;item:Passage;controls?:boolean}) {
  const {file,revision,part,start,end}=p.source;
  const available=p.access==='project';
  return <section className="find-reference">
    <strong>{p.title||'Source unavailable'}</strong>
    <small>{p.where||'Reference '+file.slice(0,6)+' · Part '+(part+1)+' · Characters '+(start+1)+'–'+end} · v{revision}</small>
    {p.excerpt&&<Highlight value={p.excerpt}/>}
    <small>{available?'Project access':p.access==='archive'?'Archive access':'No access'} · {p.reason}</small>
    {controls&&<div className="desk-actions">
      {p.access==='archive'?<button className="text-btn" onClick={()=>d.open('shelf')}>Archive &amp; Trash</button>:
        available?<><button className="text-btn" onClick={()=>d.sources(undefined,{space,file,revision})}>Open saved version</button>
          {p.state==='older'&&<button className="text-btn" onClick={()=>d.sources(undefined,{space,file})}>Open current file</button>}</>:
          d.data.spaces.some(s=>s.id===space)?<button className="text-btn" onClick={()=>d.sources(undefined,{space})}>Check files &amp; connections</button>:
            <button className="text-btn" onClick={()=>d.open('shelf')}>Archive &amp; Trash</button>}
    </div>}
  </section>;
}
export function ReadPassage({desk:d,reference:r}:{desk:Desk;reference:NonNullable<Desk['reading']>}) {
  const {value,error,retry}=useChecked(d,{action:'passage',owner:d.data.owner,...r});
  const p=value?.passage;
  const [title,setTitle]=useState('');
  const [due,setDue]=useState('');
  const [task,setTask]=useState('');
  const notes=d.data.notes.filter(n=>n.space===r.space);
  const [note,setNote]=useState(d.current?.space===r.space?d.current.id:'');
  if(!p) return <CheckAgain error={error} retry={retry}/>;
  return <div className="carry-finder">
    <Reference desk={d} space={r.space} item={p}/>
    {p.access==='project'&&<>
      {task?<p role="status">Task linked to this passage. <button className="text-btn" onClick={()=>d.visit(r.space)}>View project</button></p>:
      <form onSubmit={async e=>{
        e.preventDefault();
        const id=crypto.randomUUID();
        if(await d.organize(r.space,{kind:'task',task:{id,title,source:r.source,done:false,due:due||undefined,note:note||undefined}})) setTask(id);
      }}>
        <h3>Link a task</h3>
        <label>New task<input required value={title} maxLength={240} onChange={e=>setTitle(e.target.value)}/></label>
        <div className="field-pair">
          <label>Due date<input type="date" value={due} onChange={e=>setDue(e.target.value)}/></label>
          <label>Related note<select value={note} onChange={e=>setNote(e.target.value)}>
            <option value="">None</option>{notes.map(n=><option key={n.id} value={n.id}>{displayTitle(n)}</option>)}
          </select></label>
        </div>
        <button className="btn primary" disabled={!title.trim()||d.busy}>Link task to passage</button>
      </form>}
      <button className="text-btn" onClick={()=>{
        d.setReading(r);
        if(d.current?.space===r.space&&!d.draft) d.open('savePlace');
        else {d.visit(r.space);d.setProblem('');}
      }}>{d.current?.space===r.space&&!d.draft?'Save my place with this passage':'Keep for my next saved place'}</button>
    </>}
  </div>;
}
