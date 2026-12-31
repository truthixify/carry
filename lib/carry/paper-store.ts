import {randomUUID} from 'node:crypto';
import type {Database} from './database.ts';
import type {Session} from './identity.ts';
import type {Receipt} from './contract.ts';
import type {ProjectTask} from './projects.ts';
import type {SourceMeta} from './sources.ts';
import {taskCalendarChange} from './calendar-store.ts';
import {project,requireActive,saveProject,logActivity,type Project} from './library-store.ts';
import {CarryError,missing,stale} from './problem.ts';
import {rowsOnPaper,type ComparedRow,type PaperLibrary,type PaperRequest,type PaperRow,type PrintPage,type PaperScan} from './paper-twin.ts';

type Entry={detail:string};
type ScanInput=Extract<PaperRequest['command'],{kind:'scan'}>;
type Editing=Exclude<PaperRequest['command'],{kind:'issue'|'scan'}>;
function invalid(message:string):never {throw new CarryError(400,'paper',message)}
function source(db:Database,owner:string,space:string,s:Pick<PaperScan,'file'|'revision'|'digest'>) {
  const original=db.one<{meta:string}>(`SELECT v.meta FROM source_versions v JOIN source_files f
    ON f.owner=v.owner AND f.id=v.file WHERE f.owner=? AND f.space=? AND f.id=? AND v.revision=?
    AND f.access='active' AND f.provider='local'`,owner,space,s.file,s.revision);
  if(!original)missing();
  const meta=JSON.parse(original.meta) as SourceMeta;
  if(meta.kind!=='photo'||meta.digest!==s.digest)missing();
}
export function paperList(db:Database,owner:string):PaperLibrary {
  const pages=db.all<Entry>(`SELECT t.detail FROM paper_pages t JOIN project_settings p
    ON p.owner=t.owner AND p.space=t.space WHERE t.owner=? AND p.state='active'
    ORDER BY t.day DESC,t.edition DESC,t.number`,owner).map(x=>JSON.parse(x.detail) as PrintPage);
  const scans=db.all<Entry>(`SELECT t.detail FROM paper_scans t JOIN project_settings p
    ON p.owner=t.owner AND p.space=t.space JOIN source_files f ON f.owner=t.owner AND f.id=t.file AND f.space=t.space
    WHERE t.owner=? AND p.state='active' AND f.access='active' ORDER BY t.rowid DESC`,owner)
    .map(x=>JSON.parse(x.detail) as PaperScan);
  if(scans.some(s=>s.page)){
    const index=new Map(pages.map(p=>[p.id,p]));
    const versions=new Map(db.all<{task:string;space:string;version:number}>(
      'SELECT * FROM paper_task_revisions WHERE owner=?',owner).map(t=>[t.space+t.task,t.version]));
    const schedules=new Map(db.all<{task:string;space:string;version:number}>(
      'SELECT space,id task,version FROM calendar_entries WHERE owner=?',owner).map(t=>[t.space+t.task,t.version]));
    for(const s of scans){
      const page=s.page?index.get(s.page):undefined;
      if(page)for(const r of s.rows){
        const key=s.space+page.rows[r.index].task;
        if(r.current!==undefined&&(r.current!==(versions.get(key)??1)||r.schedule!==(schedules.get(key)??0)))r.outdated=true;
      }
    }
  }
  return {pages,scans};
}
function current(db:Database,owner:string,space:string,task:ProjectTask){
  const revision=db.one<{version:number}>('SELECT version FROM paper_task_revisions WHERE owner=? AND space=? AND task=?',
    owner,space,task.id)?.version??1;
  const schedule=db.one<{version:number}>('SELECT version FROM calendar_entries WHERE owner=? AND space=? AND id=?',
    owner,space,task.id)?.version??0;
  const generation=db.one<{generation:number}>('SELECT generation FROM paper_departures WHERE owner=? AND space=? AND task=?',
    owner,space,task.id)?.generation??0;
  return {revision,schedule,generation};
}
function present(db:Database,owner:string,space:string,t?:ProjectTask):t is ProjectTask {
  return !!t&&(!t.note||!!db.one('SELECT 1 FROM notes WHERE owner=? AND space=? AND id=? AND deleted=0',owner,space,t.note));
}
function issue(db:Database,owner:string,p:Project,c:Extract<PaperRequest['command'],{kind:'issue'}>,at:number) {
  const space=p.id;
  if(db.one('SELECT 1 FROM paper_pages WHERE owner=? AND batch=?',owner,c.batch))stale();
  const edition=db.one<{v:number}>('SELECT coalesce(max(edition),0)+1 v FROM paper_pages WHERE owner=? AND space=? AND day=?',
    owner,space,c.day)!.v;
  const selected=c.tasks.map((id):PaperRow=>{
    const t=p.details.tasks.find(row=>row.id===id);
    if(!present(db,owner,space,t)||t.done)stale();
    return {task:t.id,title:t.title,due:t.due,note:t.note,done:false,...current(db,owner,space,t)};
  });
  const total=Math.ceil(selected.length/rowsOnPaper);
  for(let i=0;i<total;i++){
    const page:PrintPage={id:randomUUID(),batch:c.batch,space,day:c.day,edition,at,number:i+1,total,
      rows:selected.slice(i*rowsOnPaper,(i+1)*rowsOnPaper)};
    db.run('INSERT INTO paper_pages VALUES(?,?,?,?,?,?,?,?)',owner,page.id,space,page.batch,page.day,
      edition,page.number,JSON.stringify(page));
  }
}
function retrieve(db:Database,owner:string,space:string,id:string) {
  const row=db.one<Entry>('SELECT detail FROM paper_pages WHERE owner=? AND space=? AND id=?',owner,space,id);
  if(!row)missing();
  return JSON.parse(row.detail) as PrintPage;
}
function progress(db:Database,owner:string,p:Project,t:ProjectTask,done:boolean,at:number) {
  taskCalendarChange(db,owner,p.id,{...t,done},t,at);
  t.done=done;
}
function compare(db:Database,owner:string,p:Project,page:PrintPage,c:ScanInput,at:number) {
  if(c.marks.length!==page.rows.length)invalid('Review every printed row, including empty boxes.');
  return page.rows.map((old,index):ComparedRow=>{
    const mark=c.marks.find(m=>m.index===index);
    if(!mark)invalid('One or more paper rows are missing.');
    const t=p.details.tasks.find(task=>task.id===old.task);
    if(!present(db,owner,p.id,t))return {...mark,state:'removed',reason:'No longer in this project. The original stays on the scan.'};
    const {revision,schedule,generation}=current(db,owner,p.id,t);
    if(generation!==(old.generation??0)||old.note!==t.note)return {...mark,state:'removed',
      reason:'Reassigned or replaced after printing. The mark stays with the original task.'};
    const currentRow={...mark,current:revision,schedule,title:t.title};
    if(t.done)return {...currentRow,state:'already',reason:'Already completed. No change.'};
    if(mark.choice==='skip')return {...currentRow,state:mark.seen==='blank'?'blank':'ignored',reason:'Left unchanged.'};
    if(revision!==old.revision||t.title!==old.title||t.due!==old.due||schedule!==old.schedule){
      return {...currentRow,state:'review',reason:'The task, source or calendar changed after printing.'};
    }
    const clear=c.mapping==='markers'&&mark.seen==='tick'&&mark.confidence>=900&&mark.choice==='accept';
    if(!clear&&mark.choice!=='confirmed')return {...currentRow,state:'review',reason:'Check the photo and row before completing.'};
    progress(db,owner,p,t,true,at);
    return {...currentRow,state:'completed',reason:clear?'Matched the printed task and a clear tick.':'You confirmed this row.',
      byHand:!clear};
  });
}
function start(db:Database,owner:string,p:Project,c:ScanInput,info:Receipt):PaperScan {
  const space=p.id;
  source(db,owner,space,c);
  if(db.one('SELECT 1 FROM paper_scans WHERE owner=? AND (id=? OR (space=? AND digest=?))',owner,c.scan,space,c.digest))
    throw new CarryError(409,'already_scanned','This photo already has a comparison. Open the existing scan to review it.');
  if(c.mapping==='notebook'?c.page||c.marks.length:!c.page)invalid('Choose a printed page or keep this as a notebook.');
  const page=c.page?retrieve(db,owner,space,c.page):undefined;
  return {id:c.scan,version:1,space,file:c.file,revision:c.revision,digest:c.digest,at:info.at,
    mapping:c.mapping,page:page?.id,rows:page?compare(db,owner,p,page,c,info.at):[],suggestions:c.suggestions,
    added:[],history:[]};
}
function edit(db:Database,owner:string,p:Project,c:Editing,info:Receipt) {
  const found=db.one<Entry>('SELECT detail FROM paper_scans WHERE owner=? AND space=? AND id=?',owner,p.id,c.scan);
  if(!found)missing();
  const s=JSON.parse(found.detail) as PaperScan;
  source(db,owner,p.id,s);
  if(s.version!==c.version)stale();
  s.version++;
  if(c.kind==='add') {
    if(c.suggestion!==undefined&&(!s.suggestions[c.suggestion]||s.added.some(t=>t.suggestion===c.suggestion)))stale();
    if(p.details.tasks.length>=1000||s.added.length>=100)invalid('Review existing tasks before adding more.');
    if(p.details.tasks.some(t=>t.id===c.task)||db.one('SELECT 1 FROM calendar_entries WHERE owner=? AND id=?',owner,c.task))stale();
    p.details.tasks.push({id:c.task,title:c.title,due:c.due,done:false});
    s.added.push({task:c.task,title:c.title,suggestion:c.suggestion});
    return s;
  }
  const r=s.rows.find(v=>v.index===c.index);
  if(!s.page||!r)missing();
  const snapshot=retrieve(db,owner,p.id,s.page).rows[c.index];
  const t=p.details.tasks.find(v=>v.id===snapshot.task);
  if(c.kind==='resolve'&&c.choice==='ignore'){
    if(r.state==='completed'||r.state==='already'||r.state==='ignored')stale();
    Object.assign(r,{state:'ignored',reason:'You left this row unchanged.'});
    return s;
  }
  if(!present(db,owner,p.id,t)||r.state==='removed')stale();
  const {revision,schedule,generation}=current(db,owner,p.id,t);
  if(c.kind==='recheck'){
    if(r.state==='completed'||r.state==='already')stale();
    if(generation!==(snapshot.generation??0)||snapshot.note!==t.note){
      Object.assign(r,{state:'removed',reason:'Replaced or reassigned. This mark only belongs to the original task.'});
      delete r.current;delete r.schedule;delete r.title;
    }else{
      Object.assign(r,{current:revision,schedule,title:t.title,state:t.done?'already':'review',
        reason:t.done?'Already completed. No change.':'Compared again. Check the latest task and photo before confirming.'});
    }
    return s;
  }
  if(generation!==(snapshot.generation??0)||snapshot.note!==t.note)stale();
  if(c.kind==='undo'){
    if(r.state!=='completed'||!t.done||revision!==r.current||schedule!==r.schedule)stale();
    progress(db,owner,p,t,false,info.at);
    Object.assign(r,{state:'undone',reason:'Reopened without changing other rows.'});
  }else{
    // A review is a fresh, explicit selection of the current task, never
    // authority to apply an old tick to a replacement or moved task.
    if(t.done||c.current!==revision||r.current!==revision||schedule!==c.schedule||r.schedule!==schedule||
       c.title!==t.title||r.title!==t.title||snapshot.note!==t.note||r.state==='completed'||r.state==='already')stale();
    progress(db,owner,p,t,true,info.at);
    Object.assign(r,{state:'completed',byHand:true,reason:'You reviewed and confirmed this task.'});
  }
  return s;
}
export function changePaper(db:Database,client:Session,req:PaperRequest,seq:number,info:Receipt):Receipt {
  const {owner,space,command:c}=req;
  if(owner!==client.owner||client.label==='Web')missing();
  requireActive(db,owner,space);
  const p=project(db,owner,space);
  if(c.kind==='issue'){
    issue(db,owner,p,c,info.at);
    const receipt={...info,space,pageBatch:c.batch};
    logActivity(db,owner,space,receipt,client.label,'Prepared a paper plan');
    return receipt;
  }
  const before=JSON.stringify(p.details.tasks);
  const s=c.kind==='scan'?start(db,owner,p,c,info):edit(db,owner,p,c,info);
  if(JSON.stringify(p.details.tasks)!==before) {
    saveProject(db,owner,p,seq);
    const page=s.page&&retrieve(db,owner,p.id,s.page);
    if(page)for(const r of s.rows) {
      if(c.kind==='scan'?r.state!=='completed':c.kind==='add'||r.index!==c.index)continue;
      const task=p.details.tasks.find(t=>t.id===page.rows[r.index].task);
      if(task) {
        const {revision,schedule}=current(db,owner,space,task);
        r.current=revision;r.schedule=schedule;r.title=task.title;
      }
    }
  }
  const label=c.kind==='scan'?s.rows.some(v=>v.state==='completed')?'Compared paper and completed matching tasks':'Saved a paper comparison':
    c.kind==='undo'?'Undid a paper completion':c.kind==='add'?'Added a task from handwriting':
    c.kind==='recheck'?'Compared a mark with the latest task':c.choice==='ignore'?'Kept the digital task':'Confirmed one paper task';
  s.history.push({at:info.at,operation:info.operation,label,...'index' in c&&{index:c.index},...c.kind==='add'&&{task:c.task}});
  const data=JSON.stringify(s);
  if(c.kind==='scan')db.run('INSERT INTO paper_scans VALUES(?,?,?,?,?,?,?,?)',owner,s.id,space,s.page??null,s.file,s.digest,1,data);
  else if(!db.run('UPDATE paper_scans SET version=?,detail=? WHERE owner=? AND space=? AND id=? AND version=?',
    s.version,data,owner,space,s.id,c.version).changes)stale();
  const receipt={...info,space,paperScan:s.id,paperVersion:s.version};
  logActivity(db,owner,space,receipt,client.label,label);
  return receipt;
}
