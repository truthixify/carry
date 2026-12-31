import { useState } from 'react';
import { Archive, ArrowDown, ArrowUp, Copy, Download, FolderInput, Pin, PinOff, Trash2 } from 'lucide-react';
import { displayTitle, type Note, type Space } from '../../lib/carry/contract';
import { emptyOrganization, filingFor, projectTitle, type Closed, type Inventory,
  type Overview, type ProjectChange, type ProjectFields } from '../../lib/carry/projects';
import { Modal } from '../components/common';
import type { Desk } from './use-desk';

type Plan=Pick<Overview,'space'|'note'|'purpose'|'destination'>;
type Preview=(plan:Plan)=>Promise<void>;
const captions={copy:'Make a copy',move:'Move note',archive:'Archive project',trash:'Move to Trash',erase:'Delete permanently',export:'Download project data'};
function count(value:number,name:string) {return value+' '+name+(value===1?'':'s');}
function splitTags(value:string) {
  return [...new Set(value.split(',').map(tag=>tag.trim().replace(/^#/,'')).filter(Boolean))];
}
function Tags({value,change}:{value:string;change:(value:string)=>void}) {
  return <label>Tags<input maxLength={600} value={value} onChange={e=>change(e.target.value)} placeholder="Biology, week one"/>
    <small>Separate tags with a comma.</small></label>;
}
function Actions({desk:d,space:s,note,preview}:{desk:Desk;space:Space;note?:Note;preview:Preview}) {
  const [destination,setDestination]=useState(s.id);
  const item=note?filingFor(s,note.id):undefined;
  const plan={space:s.id,note:note?.id};
  return <div className="project-operations">
    <h3>{note?'Copies and moves':'Project actions'}</h3>
    {note && !item?.private&&<label>Destination project
      <select value={destination} onChange={e=>setDestination(e.target.value)}>
        {d.data.spaces.map(o=><option key={o.id} value={o.id}>{projectTitle(d.data.spaces,o)}</option>)}
      </select>
    </label>}
    {item?.private&&<p className="muted">This note is private. Remove its copy restriction to move or duplicate it.</p>}
    <div className="desk-actions">
      {!item?.private&&<button disabled={d.busy} className="btn"
        onClick={()=>preview({...plan,purpose:'copy',destination:note?destination:crypto.randomUUID()})}>
        <Copy/>{note?'Duplicate note':'Duplicate project'}</button>}
      {note&&!item?.private&&<button disabled={d.busy||destination===s.id} className="btn"
        onClick={()=>preview({...plan,purpose:'move',destination})}><FolderInput/>Move note</button>}
      <button className="btn" disabled={d.busy} onClick={()=>d.open('portableExport')}><Download/>PDF or editable ZIP</button>
      <button className="btn" disabled={d.busy} onClick={()=>preview({...plan,purpose:'export'})}><Download/>Export {note?'note':'project'}</button>
      {!note&&<button disabled={d.busy} className="btn" onClick={()=>preview({...plan,purpose:'archive'})}><Archive/>Archive</button>}
      <button className="btn danger" disabled={d.busy} onClick={()=>preview({...plan,purpose:'trash'})}><Trash2/>Trash {note?'note':'project'}</button>
    </div>
  </div>;
}

function ProjectSettings({desk:d,space:s,preview,close}:{desk:Desk;space:Space;preview:Preview;close:()=>void}) {
  const org=s.organization??emptyOrganization();
  const [cursor]=useState(d.data.cursor);
  const [name,setName]=useState(s.title);
  const [goal,setGoal]=useState(org.goal);
  const [priority,setPriority]=useState(org.priority);
  const [due,setDue]=useState(org.due??'');
  const [tags,setTags]=useState(org.tags.join(', '));
  const list=d.data.spaces.filter(other=>!!other.organization?.pinned===org.pinned);
  const index=list.findIndex(other=>other.id===s.id);
  const change=async(c:ProjectChange)=>{if(await d.organize(s.id,c,cursor)) close();};
  return <div className="project-form">
    <div className="project-order">
      <button className="btn" disabled={d.busy} onClick={()=>change({kind:'pin',pinned:!org.pinned})}>
        {org.pinned?<><PinOff/>Unpin project</>:<><Pin/>Pin project</>}</button>
      <button aria-label="Move project up" className="icon" disabled={d.busy||index<1}
        onClick={()=>change({kind:'shift',direction:'up'})}><ArrowUp/></button>
      <button aria-label="Move project down" className="icon" disabled={d.busy||index===list.length-1}
        onClick={()=>change({kind:'shift',direction:'down'})}><ArrowDown/></button>
      <small>{index+1} of {list.length} {org.pinned?'pinned':'unpinned'}</small>
    </div>
    <form onSubmit={e=>{
      e.preventDefault();
      void change({kind:'details',title:name,goal,priority,due:due||undefined,tags:splitTags(tags)});
    }}>
      <label>Project name<input required maxLength={100} value={name} onChange={e=>setName(e.target.value)}/></label>
      <label>Goal<textarea rows={2} value={goal} maxLength={500} onChange={e=>setGoal(e.target.value)} placeholder="What do you want to finish?"/></label>
      <div className="field-pair">
        <label>Priority<select value={priority} onChange={e=>setPriority(e.target.value as ProjectFields['priority'])}>
          <option value="low">Low</option><option value="normal">Normal</option><option value="high">High</option>
        </select></label>
        <label>Due date<input type="date" value={due} onChange={e=>setDue(e.target.value)}/></label>
      </div>
      <Tags value={tags} change={setTags}/>
      <button type="submit" className="btn primary" disabled={!name.trim()||d.busy}>Save project</button>
    </form>
    <Actions desk={d} space={s} preview={preview}/>
  </div>;
}

function FileSettings({desk:d,space:s,note,preview,close}:{desk:Desk;space:Space;note:Note;preview:Preview;close:()=>void}) {
  const [cursor]=useState(d.data.cursor);
  const before=filingFor(s,note.id);
  const [folder,setFolder]=useState(before.folder??'');
  const [tags,setTags]=useState(before.tags.join(', '));
  const [pin,setPin]=useState(before.pinned);
  const [restricted,setRestricted]=useState(before.private);
  return <div className="project-form">
    <p className="intro">{displayTitle(note)} · {projectTitle(d.data.spaces,s)}</p>
    <form onSubmit={async e=>{
      e.preventDefault();
      if(await d.organize(s.id,{kind:'file',note:note.id,folder:folder||undefined,
        tags:splitTags(tags),private:restricted,pinned:pin},cursor)) close();
    }}>
      <label>Folder<select value={folder} onChange={e=>setFolder(e.target.value)}>
        <option value="">Unfiled</option>
        {s.organization?.folders.map(f=><option key={f.id} value={f.id}>{f.title}</option>)}
      </select></label>
      <Tags value={tags} change={setTags}/>
      <label className="check-field"><input type="checkbox" checked={pin} onChange={e=>setPin(e.target.checked)}/>Pin this note</label>
      <label className="check-field"><input type="checkbox" checked={restricted} onChange={e=>setRestricted(e.target.checked)}/>
        Private · exclude from copies and moves</label>
      <button className="btn primary" disabled={d.busy} type="submit">Save organization</button>
    </form>
    <Actions desk={d} space={s} note={note} preview={preview}/>
  </div>;
}

function Shelf({desk:d,preview}:{desk:Desk;preview:Preview}) {
  const items=d.data.library?.closed??[];
  const [notice,setNotice]=useState('');
  async function change(item:Closed,kind:'restore'|'finishRemoval') {
    if(await d.organize(item.space,{kind,note:item.note})) setNotice(kind==='restore'?'Restored. Jobs stayed paused.':'Permanent removal complete.');
  }
  return <>
    <p className="intro">Archived projects stay out of Today and search. Restoring a project leaves cancelled jobs stopped.</p>
    {notice&&<p role="status">{notice}</p>}
    {!items.length&&<p>There are no archived or trashed items.</p>}
    {(['archived','trash','removing'] as const).map(state=>{
      const list=items.filter(i=>i.state===state);
      return list.length?<section key={state} className="shelf-section">
        <h3>{state==='archived'?'Archive':state==='trash'?'Trash':'Removal interrupted'}</h3>
        {list.map(item=>{
          const plan={space:item.space,note:item.note};
          return <div className="shelf-item" key={item.note??item.space}>
            <strong>{displayTitle(item)}</strong>
            <small>{item.note?'Note in '+d.data.spaces.find(s=>s.id===item.space)?.title:
              'Project · '+count(item.count,'note')} · {(item.note??item.space).slice(0,6)}</small>
            {item.recoverUntil&&state==='trash'&&<small>Recoverable through {new Date(item.recoverUntil).toLocaleDateString()} unless you delete it permanently.</small>}
            <div className="desk-actions">
              {state==='removing'?<button className="btn danger" disabled={d.busy} onClick={()=>change(item,'finishRemoval')}>Resume removal</button>:<>
                <button className="btn" disabled={d.busy} onClick={()=>change(item,'restore')}>Restore</button>
                <button className="text-btn danger" disabled={d.busy} onClick={()=>preview({...plan,purpose:state==='trash'?'erase':'trash'})}>
                  {state==='trash'?'Delete permanently':'Move to Trash'}</button>
              </>}
            </div>
          </div>;
        })}
      </section>:null;
    })}
  </>;
}

function Confirm({desk:d,plan:p,back,close}:{desk:Desk;plan:Inventory;back:()=>void;close:()=>void}) {
  const [copyTitle,setCopyTitle]=useState((displayTitle(p)+' copy').slice(0,100));
  const [confirm,setConfirm]=useState('');
  const {space,note,cursor,purpose,proof,destination}=p;
  const stale=cursor!==d.data.cursor;
  const pending=d.drafts.filter(v=>v.write.space===space&&(!note||v.write.note===note)).length;
  const restricted=purpose==='copy'&&p.excluded>0&&!!note;
  async function apply() {
    if(stale||d.busy) return;
    if(purpose==='export') {
      const reply=await d.send({action:'exportProject',owner:d.data.owner,space,note,cursor,proof});
      if(!reply?.project) return;
      const url=URL.createObjectURL(new Blob([JSON.stringify(reply.project,null,2)],{type:'application/json'}));
      const link=document.createElement('a');
      link.href=url;link.download=(displayTitle(p).replace(/[\\/:*?"<>|]/g,'-')||'Project')+'.carry.json';
      link.click();setTimeout(()=>URL.revokeObjectURL(url),2000);
      close();return;
    }
    const action:ProjectChange=purpose==='copy'?{kind:'copy',title:copyTitle,destination:destination!,note,proof}:
      purpose==='move'?{kind:'move',note:note!,destination:destination!,proof}:
      purpose==='archive'?{kind:'archive',proof}:purpose==='trash'?{kind:'trash',note,proof}:
      {kind:'erase',note,confirm:'DELETE',proof};
    const reply=await d.organize(space,action,cursor);
    if(!reply?.data) return;
    if(purpose==='erase') {
      const final=await d.organize(space,{kind:'finishRemoval',note},reply.data.cursor);
      if(!final) {back();return;}
      d.go();d.setProblem('Permanent removal complete.');return;
    }
    if(purpose==='copy'&&note&&reply.receipt?.note) d.go(reply.receipt.note);
    else if(purpose==='move') d.go(note);
    else if(purpose==='copy') d.visit(destination!);
    else if(note) d.visit(space);
    else d.go();
  }
  return <div className="project-form">
    <p className="intro">{displayTitle(p)} · {(p.note??p.space).slice(0,6)}</p>
    <div className="inventory">
      <strong>{count(p.items.length-p.excluded,'note')} · {count(p.pages,'page')} · {count(p.files,'file')} · {count(p.tasks,'task')}</strong>
      {p.items.map(item=><div key={item.id}>{displayTitle(item)}
        <small>{item.excluded?'Excluded':item.trashed?'In Trash':'Revision '+item.revision}</small></div>)}
    </div>
    <p>{count(p.pending,'queued job')} · {count(p.reviews,'edit')} awaiting review · {count(pending,'draft')} in this browser</p>
    {pending>0&&<p className="desk-warning">Local drafts will stay on this browser. Only saved revisions are included here.</p>}
    {purpose==='copy'&&<>
      <label>Copy name<input value={copyTitle} maxLength={100} onChange={e=>setCopyTitle(e.target.value)}/></label>
      <p>Only you can open the new copy{p.destinationTitle?' in '+p.destinationTitle:''}. Permissions, invitations, jobs and scheduled actions stay behind.</p>
      <p>{count(p.excluded,'private or trashed note')} excluded. {p.external?count(p.external,'outside link or unsupported object')+' will have placeholders.':'All internal references will point to the new copy.'}</p>
    </>}
    {!!p.originals?.length&&<ul className="source-manifest">{p.originals.map(f=><li key={f.file}>
      {f.name} · Revision {f.revision} · {f.bytes.toLocaleString()} bytes</li>)}</ul>}
    {purpose==='move'&&<p>Move the original into <strong>{p.destinationTitle}</strong> with its history and linked tasks. Its current folder and pin will be cleared. Pending jobs stop.</p>}
    {purpose==='export'&&<p>Download the saved contents as a private JSON file, including private notes and editable drawings. The JSON export includes a source list. Download original files separately. Unsaved drafts, permissions, jobs and revision history stay out.</p>}
    {purpose==='archive'&&<p>Hide this project from Today, search and active notes. Queued work stops. You can restore it from Archive &amp; Trash.</p>}
    {purpose==='trash'&&<p>Stop pending jobs and move to Trash. Recover for at least 30 days unless you confirm permanent deletion.</p>}
    {purpose==='erase'&&<>
      <p className="desk-warning">Permanently remove these files, revisions, related tasks, reviews and job records from Carry. This cannot be undone. Other devices may have local copies.</p>
      <label>Type DELETE to confirm<input value={confirm} autoComplete="off" onChange={e=>setConfirm(e.target.value)}/></label>
    </>}
    {stale&&<p role="alert" className="desk-warning">Changes arrived from another device. Go back and review the latest contents.</p>}
    <div className="desk-actions">
      <button className={'btn '+(['erase','trash'].includes(purpose)?'danger':'primary')} onClick={apply}
        disabled={d.busy||stale||restricted||(purpose==='erase'&&confirm!=='DELETE')||(purpose==='copy'&&!copyTitle.trim())}>
        {purpose==='export'&&note?'Download note data':captions[purpose]}
      </button>
      <button className="btn" disabled={d.busy} onClick={back}>Back</button>
    </div>
  </div>;
}

export function ProjectDialog({desk:d,close}:{desk:Desk;close:()=>void}) {
  const [plan,setPlan]=useState<Inventory>();
  async function preview(p:Plan) {
    const reply=await d.send({action:'inventory',owner:d.data.owner,...p});
    if(reply?.inventory) {
      // A new device can advance the account cursor before our next refresh.
      // Never enable confirmation unless the preview still matches the live data.
      if(reply.inventory.cursor!==d.data.cursor) await d.refresh();
      setPlan(reply.inventory);
    }
  }
  const title=plan?'Review '+(plan.purpose==='erase'?'permanent removal':plan.purpose):
    d.panel==='shelf'?'Archive & Trash':d.panel==='project'?'Manage project':'Organize note';
  return <Modal opener={d.opener.current} title={title} close={close} issue={d.problem} className="desk-dialog project-dialog">
    {plan?<Confirm desk={d} plan={plan} back={()=>{setPlan(undefined);d.setProblem('');}} close={close}/>:
      d.panel==='shelf'?<Shelf desk={d} preview={preview}/>:
      d.panel==='project'&&d.project?<ProjectSettings desk={d} space={d.project} preview={preview} close={close}/>:
      d.panel==='filing'&&d.space&&d.current?<FileSettings desk={d} space={d.space} note={d.current} preview={preview} close={close}/>:
      <p>Refresh the project to see its latest saved contents.</p>}
  </Modal>;
}
