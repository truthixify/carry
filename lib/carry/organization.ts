import type { Database } from './database.ts';
import type { Note, Receipt } from './contract.ts';
import type { ProjectCommand } from './projects.ts';
import type { Session } from './identity.ts';
import { CarryError, missing, stale } from './problem.ts';
import { activeProjects, guardRetired, logActivity, project, projectItems, projectReviews,
  requireActive, saveProject, stopJobs, trashItem, type Project } from './library-store.ts';
import { forgetDecisions, pendingDecisions, stopDecisions } from './decision-store.ts';
import { taskCalendarChange,unlinkCalendarTask,unlinkCalendarNote } from './calendar-store.ts';
import { detachTaskClips, forgetCapture } from './capture-store.ts';
import { copyFiles, eraseSources, remapFile, usedFiles } from './source-store.ts';
import { requirePassage } from './passages.ts';
import { canonical,isAnnotation } from './document.ts';
import { onCurrentPage } from './paper.ts';
import { linkedFile } from './sources.ts';
import { copyContents, transferSources, verified } from './project-transfer.ts';

type Writer={
  addSpace:(id:string,title:string)=>void;
  commit:(n:Pick<Note,'id'|'space'|'title'|'blocks'|'pages'>,base:number)=>Receipt;
};

function eraseNote(db:Database,owner:string,note:string,seq:number) {
  forgetCapture(db,owner,note);
  forgetDecisions(db,owner,note);
  // Retain the operation fingerprint, never a source excerpt or pending content.
  db.run(`DELETE FROM text_checks WHERE owner=? AND operation IN
    (SELECT operation FROM worker_jobs WHERE owner=? AND note=?)`,owner,owner,note);
  db.run('DELETE FROM worker_jobs WHERE owner=? AND note=?',owner,note);
  db.run("DELETE FROM reviews WHERE owner=? AND json_extract(detail,'$.write.note')=?",owner,note);
  db.run(`UPDATE operations SET receipt=json_remove(receipt,'$.source','$.review')
    WHERE owner=? AND json_extract(receipt,'$.note')=?`,owner,note);
  db.run('DELETE FROM activity WHERE owner=? AND note=?',owner,note);
  db.run('DELETE FROM item_trash WHERE owner=? AND note=?',owner,note);
  db.run('DELETE FROM versions WHERE owner=? AND note=?',owner,note);
  db.run('DELETE FROM notes WHERE owner=? AND id=?',owner,note);
  db.run("INSERT INTO retired VALUES(?,'note',?,?)",owner,note,seq);
}

export function organize(db:Database,client:Session,input:ProjectCommand,seq:number,info:Receipt,writer:Writer):Receipt {
  const {owner,space,cursor,change:c}=input;
  const {at}=info;
  const p=project(db,owner,space);
  const org=p.details;
  const note='note' in c ? c.note : undefined;
  const item=note ? projectItems(db,owner,space,note)[0] : undefined;
  if(note && p.state!=='active') stale();
  const state=item?.removing?'removing':item?.deleted?'trash':p.state;
  if(c.kind==='restore' || c.kind==='trash' || c.kind==='erase' || c.kind==='finishRemoval') {
    if(c.kind==='restore'?!['trash','archived'].includes(state):
       c.kind==='trash'?!['archived','active'].includes(state):
       c.kind==='finishRemoval'?state!=='removing':state!=='trash') stale();
  } else if(state!=='active') stale();
  if('proof' in c) verified({owner,space,note,purpose:c.kind,
    destination:'destination' in c ? c.destination : undefined},cursor,c.proof);

  function record(label:string,target:Project=p,receipt:Receipt={...info,space:target.id,note}) {
    saveProject(db,owner,target,seq);
    logActivity(db,owner,target.id,receipt,client.label,label);
    return receipt;
  }
  function detach(id:string) {
    delete org.items[id];
    for(const task of org.tasks) if(task.note===id) {
      detachTaskClips(db,owner,space,task.id);
      unlinkCalendarTask(db,owner,space,task.id);
    }
    unlinkCalendarNote(db,owner,space,id);
    db.run(`UPDATE captures SET meta=json_remove(meta,'$.task') WHERE owner=? AND space=? AND note=? AND state='filed'`,owner,space,id);
    org.tasks=org.tasks.filter(t=>t.note!==id);
  }
  switch(c.kind) {
    case 'details':
      p.title=c.title;org.goal=c.goal;org.tags=c.tags;org.priority=c.priority;org.due=c.due;
      return record('Updated project details');
    case 'pin':
      org.pinned=c.pinned;
      return record(c.pinned?'Pinned project':'Unpinned project');
    case 'shift': {
      const projects=activeProjects(db,owner);
      const index=projects.findIndex(s=>s.id===space);
      const next=index+(c.direction==='up'?-1:1);
      if(!projects[next] || projects[next].details.pinned!==org.pinned) stale();
      [projects[index],projects[next]]=[projects[next],projects[index]];
      projects.forEach((s,i)=>{
        if(s.id===p.id) p.position=i+1;
        else if(s.position!==i+1) saveProject(db,owner,{...s,position:i+1},seq);
      });
      return record('Reordered projects');
    }
    case 'folder': {
      const index=org.folders.findIndex(f=>f.id===c.folder.id);
      if(index>=0) org.folders[index]=c.folder;
      else {
        if(org.folders.length>=200) throw new CarryError(400,'limit','This project already has 200 folders.');
        org.folders.push(c.folder);
      }
      return record(index>=0?'Renamed folder':'Added folder');
    }
    case 'unfile': {
      if(!org.folders.some(f=>f.id===c.folder)) stale();
      org.folders=org.folders.filter(f=>f.id!==c.folder);
      for(const item of Object.values(org.items)) if(item.folder===c.folder) delete item.folder;
      return record('Removed folder and kept its notes');
    }
    case 'file':
      if(c.folder && !org.folders.some(f=>f.id===c.folder)) missing();
      org.items[c.note]={folder:c.folder,pinned:c.pinned,tags:c.tags,private:c.private};
      return record('Organized note');
    case 'task': {
      const related=c.task.note?projectItems(db,owner,space,c.task.note)[0]:undefined;
      if(related?.deleted) missing();
      const index=org.tasks.findIndex(t=>t.id===c.task.id);
      const previous=org.tasks[index];
      const old=previous?.source;
      if(c.task.source&&canonical(c.task.source)!==canonical(old)) requirePassage(db,owner,space,c.task.source);
      // Older clients can still complete the task. Keep a stale reference
      // as unavailable until the user explicitly replaces or detaches it.
      const prior=previous?.note===c.task.note?previous?.ink:undefined;
      if(c.task.ink&&(c.removeInk||!related||
          (canonical(c.task.ink)!==canonical(prior)&&!onCurrentPage(related.note.pages,c.task.ink)))) stale();
      const updated={...c.task,source:c.task.source??old,ink:c.removeInk?undefined:c.task.ink??prior};
      taskCalendarChange(db,owner,space,updated,previous,at);
      if(index>=0) org.tasks[index]=updated;
      else {
        if(org.tasks.length>=1000) throw new CarryError(400,'limit','This project already has 1,000 tasks.');
        org.tasks.push(updated);
      }
      return record(index===-1?'Added task':c.task.done?'Completed task':'Updated task');
    }
    case 'dropTask':
      if(!org.tasks.some(t=>t.id===c.task)) stale();
      detachTaskClips(db,owner,space,c.task);
      unlinkCalendarTask(db,owner,space,c.task);
      org.tasks=org.tasks.filter(t=>t.id!==c.task);
      return record('Removed task');
    case 'copy': {
      if(!note) writer.addSpace(c.destination,c.title);
      requireActive(db,owner,c.destination);
      const destination=project(db,owner,c.destination);
      const originals=item?[item]:projectItems(db,owner,space);
      const sources=transferSources(db,owner,p,originals,item?'copy-note':'copy-project');
      const selected=new Set(sources.originals.map(m=>m.file));
      const files=copyFiles(db,owner,space,c.destination,selected,seq,sources.limits);
      const copies=copyContents(p,destination,originals,note?c.title:undefined,files);
      let receipt:Receipt={...info,space:c.destination};
      for(const copy of copies) {
        const result=writer.commit(copy,0);
        if(note) receipt={...result,space:c.destination};
      }
      return record(note?'Copied a note':'Created an independent project copy',destination,receipt);
    }
    case 'move': {
      if(!item||c.destination===space||org.items[c.note]?.private) stale();
      requireActive(db,owner,c.destination);
      if(pendingDecisions(db,owner,space,c.note).length)
        throw new CarryError(409,'pending','Finish reviewing this note’s proposals before moving it.');
      forgetDecisions(db,owner,c.note);
      if(projectReviews(db,owner).some(r=>r.write.note===c.note))
        throw new CarryError(409,'pending','Resolve this note’s competing changes before moving it.');
      const destination=project(db,owner,c.destination);
      const filing=org.items[c.note];
      if(filing) destination.details.items[c.note]={...filing,folder:undefined,pinned:false};
      const tasks=org.tasks.filter(t=>t.note===c.note);
      if(tasks.some(t=>destination.details.tasks.some(other=>other.id===t.id))) stale();
      destination.details.tasks.push(...tasks);
      const {limits}=transferSources(db,owner,p,[item],'retain-note');
      detach(c.note);
      stopJobs(db,owner,c.note);
      const selected=usedFiles([item.note]);
      for(const task of tasks) if(task.source) selected.add(task.source.file);
      const files=copyFiles(db,owner,space,c.destination,selected,seq,limits);
      if(files.size!==selected.size) throw new CarryError(409,'source_scope','Keep linked provider files in their original project or remove the attachment before moving.');
      for(const task of tasks) if(task.source) task.source={...task.source,file:files.get(task.source.file)!};
      const blocks=item.note.blocks.map(b=>linkedFile(b)?remapFile(b,files):
        isAnnotation(b)&&b.evidence?{...b,evidence:{...b.evidence,file:files.get(b.evidence.file)!}}:b);
      const result=writer.commit({...item.note,space:c.destination,blocks},item.note.revision);
      record('Moved note out of project');
      return record('Moved note into project',destination,{...result,space:c.destination});
    }
    case 'archive':
    case 'trash': {
      stopDecisions(db,client,space,note);
      if(note&&item) {
        trashItem(db,owner,note,item.note.revision,seq,at);
        return record('Moved note to Trash');
      }
      if(db.one(`SELECT 1 FROM item_trash t JOIN notes n ON n.owner=t.owner AND n.id=t.note
        WHERE t.owner=? AND n.space=? AND t.removing=1`,owner,space))
        throw new CarryError(409,'pending','Finish the pending removal first.');
      p.state=c.kind==='archive'?'archived':'trash';
      p.at=at;
      for(const i of projectItems(db,owner,space)) stopJobs(db,owner,i.note.id);
      db.run('UPDATE notes SET deleted=2,sequence=? WHERE owner=? AND space=? AND deleted=0',seq,owner,space);
      return record(c.kind==='archive'?'Archived project':'Moved project to Trash');
    }
    case 'restore':
      if(note) {
        if(!db.run('UPDATE notes SET deleted=0,sequence=? WHERE owner=? AND id=? AND deleted=1',seq,owner,note).changes) stale();
        db.run('DELETE FROM item_trash WHERE owner=? AND note=?',owner,note);
        return record('Restored note');
      }
      p.state='active';p.at=at;
      db.run('UPDATE notes SET deleted=0,sequence=? WHERE owner=? AND space=? AND deleted=2',seq,owner,space);
      return record('Restored project with jobs paused');
    case 'erase':
      if(note) {
        db.run(`INSERT INTO item_trash VALUES(?,?,?,1)
          ON CONFLICT(owner,note) DO UPDATE SET removing=1`,owner,note,at);
      } else {p.state='removing';p.at=at;}
      return record('Confirmed permanent removal');
    case 'finishRemoval':
      if(note) {
        eraseNote(db,owner,note,seq);
        detach(note);
        return record('Permanently removed a note',p,{...info,space});
      }
      for(const i of projectItems(db,owner,space)) eraseNote(db,owner,i.note.id,seq);
      db.run('DELETE FROM project_settings WHERE owner=? AND space=?',owner,space);
      eraseSources(db,owner,space,seq);
      db.run('DELETE FROM decisions WHERE owner=? AND space=?',owner,space);
      db.run('DELETE FROM delivery_grants WHERE owner=? AND space=?',owner,space);
      db.run('DELETE FROM activity WHERE owner=? AND space=?',owner,space);
      db.run('DELETE FROM spaces WHERE owner=? AND id=?',owner,space);
      guardRetired(db,owner,'space',space);
      db.run("INSERT INTO retired VALUES(?,'space',?,?)",owner,space,seq);
      return {...info,space};
  }
}
