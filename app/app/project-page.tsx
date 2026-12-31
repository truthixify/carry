import { Places } from './places';
import { BookMarked } from 'lucide-react';
import { useState } from 'react';
import { CalendarDays, Check, ChevronRight, Circle, FileText, Folder, FolderPlus, LockKeyhole, MoreHorizontal,
  Pin, Plus, Search, SlidersHorizontal, SquarePen, Upload } from 'lucide-react';
import { displayTitle, firstText, type Space } from '../../lib/carry/contract';
import { dueTasks, filingFor, projectNotes, projectTitle, type ProjectTask, type Folder as Group } from '../../lib/carry/projects';
import { SourceList } from './source-panel';
import type { Desk } from './use-desk';

function day() {
  const now=new Date();
  return [now.getFullYear(),String(now.getMonth()+1).padStart(2,'0'),String(now.getDate()).padStart(2,'0')].join('-');
}
function date(value:string) {
  return new Date(value+'T12:00:00').toLocaleDateString(undefined,{month:'short',day:'numeric',year:'numeric'});
}

function TaskRow({desk:d,space,task,home=false,edit}:{desk:Desk;space:Space;task:ProjectTask;home?:boolean;edit?:()=>void}) {
  const note=d.data.notes.find(n=>n.id===task.note);
  return <><div className={'note-row project-task'+(task.done?' completed':'')}>
    <button className="icon" aria-label={(task.done?'Reopen ':'Complete ')+task.title} disabled={d.busy}
      onClick={()=>d.organize(space.id,{kind:'task',task:{...task,done:!task.done}})}>
      {task.done?<Check/>:<Circle/>}
    </button>
    <button className="project-name" onClick={()=>note?d.go(note.id):home?d.visit(space.id):edit?.()}>
      <span>{task.title}</span>
      {(home||note)&&<small>{home?projectTitle(d.data.spaces,space):note&&displayTitle(note)}</small>}
    </button>
    {task.due&&<small className={!task.done&&task.due<day()?'overdue':''}>{date(task.due)}</small>}
    {task.source&&<button className="icon" aria-label={'Source for '+task.title} onClick={e=>d.readPassage(space.id,task.source!,e.currentTarget)}><BookMarked/></button>}
    {edit&&<button className="icon" aria-label={'Edit task '+task.title} onClick={edit}><MoreHorizontal/></button>}
  </div>
    {!home&&d.data.library?.captures?.filter(c=>c.space===space.id&&c.task===task.id&&c.note).map(c=>
      <button key={c.id} className="note-row" onClick={()=>d.go(c.note!)}>
        <FileText size={16}/> <span>{c.title}</span><small>For {task.title}</small>
      </button>)}</>;
}

export function Today({desk}:{desk:Desk}) {
  const tasks=dueTasks(desk.data,day());
  return tasks.length?<><h2 className="eyebrow">Due today or earlier</h2>
    {tasks.map(({task,space})=><TaskRow key={space.id+task.id} desk={desk} space={space} task={task} home/>)}</>:null;
}

function Tasks({desk:d,space:s}:{desk:Desk;space:Space}) {
  const [edit,setEdit]=useState<ProjectTask>();
  const [cursor,setCursor]=useState('');
  const open=(task:ProjectTask)=>{setEdit(task);setCursor(d.data.cursor);};
  const notes=d.data.notes.filter(n=>n.space===s.id);
  const tasks=(s.organization?.tasks??[]).filter(t=>!t.note||notes.some(n=>n.id===t.note))
    .sort((a,b)=>Number(a.done)-Number(b.done)||(a.due??'z').localeCompare(b.due??'z'));
  return <>
    {edit?<form className="project-form task-form" onSubmit={async e=>{
      e.preventDefault();
      if(await d.organize(s.id,{kind:'task',task:edit},cursor)) setEdit(undefined);
    }}>
      <label>Task<input autoFocus required maxLength={240} value={edit.title} placeholder="Read the second chapter"
        onChange={e=>setEdit({...edit,title:e.target.value})}/></label>
      <div className="field-pair">
        <label>Due date<input type="date" value={edit.due??''} onChange={e=>setEdit({...edit,due:e.target.value||undefined})}/></label>
        <label>Related note<select value={edit.note??''} onChange={e=>setEdit({...edit,note:e.target.value||undefined})}>
          <option value="">None</option>
          {notes.map(n=><option value={n.id} key={n.id}>{displayTitle(n)}</option>)}
        </select></label>
      </div>
      <div className="desk-actions">
        <button type="submit" className="btn primary" disabled={d.busy||!edit.title.trim()}>Save task</button>
        <button className="btn" type="button" onClick={()=>setEdit(undefined)}>Cancel</button>
        {tasks.some(t=>t.id===edit.id)&&<button type="button" className="text-btn danger" disabled={d.busy} onClick={async()=>{
          if(await d.organize(s.id,{kind:'dropTask',task:edit.id},cursor)) setEdit(undefined);
        }}>Remove task</button>}
      </div>
    </form>:<button className="text-btn" onClick={()=>open({id:crypto.randomUUID(),title:'',done:false})}><Plus/>Add task</button>}
    {!tasks.length&&!edit&&<p className="muted project-empty">Give this project a next step. Tasks with a date appear on your home page when due.</p>}
    {tasks.map(task=><TaskRow key={task.id} space={s} desk={d} task={task} edit={()=>open(task)}/>)}
  </>;
}

function Notes({desk:d,space:s}:{desk:Desk;space:Space}) {
  const [query,setQuery]=useState('');
  const [folder,setFolder]=useState<Group>();
  const [cursor,setCursor]=useState('');
  const open=(group:Group)=>{setFolder(group);setCursor(d.data.cursor);};
  const notes=projectNotes(d.data,s,query);
  const groups=s.organization?.folders??[];
  const local=d.drafts.filter(x=>x.write.space===s.id&&[x.write.title,x.write.text].join(' ').toLowerCase().includes(query.toLowerCase()));
  return <>
    <div className="project-search">
      <div className="desk-search"><Search/><input type="search" aria-label="Search this project" value={query}
        onChange={e=>setQuery(e.target.value)} placeholder="Find a note, folder or tag"/></div>
      <button className="text-btn" onClick={()=>open({id:crypto.randomUUID(),title:''})}><FolderPlus/>New folder</button>
    </div>
    {folder&&<form className="project-form task-form" onSubmit={async e=>{
      e.preventDefault();
      if(await d.organize(s.id,{kind:'folder',folder},cursor)) setFolder(undefined);
    }}>
      <label>Folder name<input required maxLength={100} autoFocus value={folder.title} onChange={e=>setFolder({...folder,title:e.target.value})}/></label>
      <div className="desk-actions">
        <button className="btn primary" type="submit" disabled={d.busy||!folder.title.trim()}>Save folder</button>
        <button className="btn" type="button" onClick={()=>setFolder(undefined)}>Cancel</button>
        {groups.some(g=>g.id===folder.id)&&<button type="button" className="text-btn danger" disabled={d.busy} onClick={async()=>{
          if(await d.organize(s.id,{kind:'unfile',folder:folder.id},cursor)) setFolder(undefined);
        }}>Remove folder and keep notes</button>}
      </div>
    </form>}
    {local.length>0 && <><h2 className="eyebrow">On this browser</h2>
      {local.map(x=><button className="note-row" key={x.write.operation} onClick={()=>d.go(x.write.note,x)}>
        <SquarePen/><span>{displayTitle(x.write)}</span><ChevronRight/>
      </button>)}</>}
    {[...groups,{id:'',title:'Unfiled'}].map(group=>{
      const items=notes.filter(n=>(filingFor(s,n.id).folder??'')===group.id);
      if(!items.length&&(query||!group.id)) return null;
      return <section className="project-group" key={group.id||'unfiled'}>
        {(!!group.id||!!groups.length)&&<div className="project-group-title">
          <Folder/><h2>{group.title}</h2>
          {group.id&&<button className="icon" aria-label={'Edit folder '+group.title} onClick={()=>open(group)}><MoreHorizontal/></button>}
        </div>}
        {!items.length&&<p className="muted">Open a saved note and choose Organize note to file it here.</p>}
        {items.map(n=>{
          const item=filingFor(s,n.id);
          return <button className="note-row" key={n.id} onClick={()=>d.go(n.id)}>
            {item.pinned?<Pin/>:<FileText/>}
            <span><strong>{displayTitle(n)}</strong><small>{item.tags.length?item.tags.map(tag=>'#'+tag).join('  '):firstText(n).slice(0,120)}</small></span>
            {item.private&&<LockKeyhole aria-label="Private"/>}<small>Rev. {n.revision}</small><ChevronRight/>
          </button>;
        })}
      </section>;
    })}
    {!notes.length&&!local.length&&<p className="muted project-empty">{query?'Nothing in this project matches.':'Start your first note in this project.'}</p>}
  </>;
}

export function ProjectPage({desk:d,space:s,importing}:{desk:Desk;space:Space;importing:()=>void}) {
  const [tab,setTab]=useState('Notes');
  const org=s.organization;
  const activity=d.data.library?.activity.filter(a=>a.space===s.id)??[];
  return <section className="desk-home project-page">
    <div className="project-kicker">
      {org?.pinned&&<Pin/>} <span>Project</span> {org?.priority==='high'&&<span>High priority</span>}
      {org?.due&&<span><CalendarDays/> Due {date(org.due)}</span>}
    </div>
    <h1>{projectTitle(d.data.spaces,s)}</h1>
    {org?.goal&&<p>{org.goal}</p>}
    {!!org?.tags.length&&<div className="project-tags">{org.tags.map(tag=><span key={tag}>#{tag}</span>)}</div>}
    <div className="desk-actions">
      <button className="btn primary" onClick={()=>d.create(s.id)}><SquarePen/>New note</button>
      <button className="btn" onClick={e=>d.open('invite',e.currentTarget)}>Share project</button>
      <button className="btn" onClick={importing}><Upload/>Open a file</button>
      <button className="btn" onClick={e=>d.open('project',e.currentTarget)}><SlidersHorizontal/>Manage project</button>
    </div>
    <Places desk={d} space={s.id}/>
    <nav className="project-tabs" aria-label="Project sections">
      {['Notes','Files','Tasks','Activity'].map(name=><button key={name} aria-current={tab===name?'page':undefined} onClick={()=>setTab(name)}>{name}</button>)}
    </nav>
    {tab==='Notes'?<Notes desk={d} space={s}/>:tab==='Files'?<SourceList desk={d} space={s.id}/>:tab==='Tasks'?<Tasks desk={d} space={s}/>:
      <ol className="project-activity">
        {activity.map(event=>{
          const note=d.data.notes.find(n=>n.id===event.note&&n.space===s.id);
          return <li key={event.id}>
            <div>{event.decision?<button className="text-btn" onClick={e=>d.inbox(e.currentTarget,event.decision,'Results')}>{event.label}</button>:event.label}{note&&<> · <button className="text-btn" onClick={()=>d.go(note.id)}>{displayTitle(note)}</button></>}</div>
            <small>{event.by} · {new Date(event.at).toLocaleString()}{event.revision?' · Revision '+event.revision:''}</small>
          </li>;
        })}
        {!activity.length&&<li>New project changes will appear here.</li>}
      </ol>}
  </section>;
}
