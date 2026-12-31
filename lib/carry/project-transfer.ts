import { noteThreads } from './feedback.ts';
import { randomUUID } from 'node:crypto';
import type { Database } from './database.ts';
import type { Block, Note } from './contract.ts';
import type { Inventory, Overview, ProjectExport } from './projects.ts';
import { isAnnotation, onVisibleSheet, visibleBlocks } from './document.ts';
import { linkedFile } from './sources.ts';
import { currentTranscription, onCurrentPage } from './paper.ts';
import { excludedFiles, fileVersion, sourceList, usedFiles, remapFile, type VersionLimit } from './source-store.ts';
import { pendingDecisions } from './decision-store.ts';
import { digest } from './identity.ts';
import { asSpace, project, projectItems, projectReviews, requireActive, windowMs, type Project, type ProjectItem } from './library-store.ts';
import { CarryError, missing, stale } from './problem.ts';

type Plan = Omit<Overview,'action'>;
function signature(plan:Plan,cursor:string) {
  return digest(JSON.stringify([cursor,plan.owner,plan.space,plan.note,plan.purpose,plan.destination]));
}
export function verified(plan:Plan,cursor:string,proof:string) {
  if(signature(plan,cursor)!==proof) throw new CarryError(409,'preview','Reopen the preview to check its contents and destination.');
}
function transferable(item:ProjectItem,source:Project) {
  return !item.deleted && !source.details.items[item.note.id]?.private;
}
function external(block:Block,inside:Set<string>) {
  if(block.kind==='link') return typeof block.target!=='string'||!inside.has(block.target);
  if(linkedFile(block)) return false;
  if(block.kind==='attachment'||block.source) return true;
  return !['text','heading','list','table','annotation','tag','sticker','divider'].includes(block.kind);
}
// Preview and execution use one selection. An explicit visible reference wins
// when a file also appears on a removed sheet or in a restricted note.
export function transferSources(db:Database,owner:string,p:Project,items:ProjectItem[],
  mode:'copy-project'|'copy-note'|'retain-note') {
  const single=mode!=='copy-project';
  const ready=mode==='retain-note'?items:items.filter(i=>transferable(i,p));
  const inside=new Set(ready.map(i=>i.note.id));
  const library=sourceList(db,owner,p.id);
  const reserved=single||!library.length?new Set<string>():excludedFiles(db,owner,p.id,inside,p.details.tasks);
  const refs=new Map<string,Set<string>>();
  function include({file,revision}:{file:string;revision:string}) {
    const revisions=refs.get(file)??new Set<string>();
    refs.set(file,revisions.add(revision));
  }
  for(const {note} of ready) {
    const sheets=new Set(note.pages?.filter(s=>!s.removed).map(s=>s.id));
    for(const b of note.blocks) {
      if(linkedFile(b)) {
        if(mode==='retain-note'||onVisibleSheet(b,sheets)) include(b);
        else reserved.add(b.file);
      } else if(isAnnotation(b)&&b.evidence) include(b.evidence);
    }
  }
  if(mode!=='copy-note') for(const t of p.details.tasks)
    if(t.source&&(t.note?inside.has(t.note):!single)) include(t.source);
  const limits=new Map<string,VersionLimit>();
  const originals=library.flatMap(m=>{
    if(!single&&!reserved.has(m.file)) return [m];
    const revisions=refs.get(m.file);
    if(!revisions?.size) return [];
    // Local originals have increasing decimal revisions. A newer version may
    // belong solely to a private note, even if both use the same file ID.
    const revision=[...revisions].sort((a,b)=>a.length-b.length||a.localeCompare(b)).at(-1)!;
    limits.set(m.file,{revision,revisions});
    return [{...fileVersion(db,owner,p.id,m.file,revision),versions:revisions.size}];
  });
  return {originals,limits};
}
export function inventory(db:Database,plan:Plan,cursor:string):Inventory {
  const {owner,space,note,purpose,destination}=plan;
  const p=project(db,owner,space);
  const items=projectItems(db,owner,space,note);
  const one=note?items[0]:undefined;
  const state=one?.removing?'removing':one?.deleted===1?'trash':p.state;
  if(note && p.state!=='active') missing();
  if((purpose==='archive' && note) || (purpose==='move' && !note)) stale();
  if(purpose==='erase' ? state!=='trash' : purpose==='trash'? !['active','archived'].includes(state):state!=='active') stale();
  let destinationTitle:string|undefined;
  if(purpose==='move'||purpose==='copy') {
    if(!destination) stale();
    if(note) {
      requireActive(db,owner,destination);
      if(purpose==='move' && (destination===space||p.details.items[note]?.private))
        throw new CarryError(409,'private','Choose a different project and remove the private restriction before moving.');
      destinationTitle=project(db,owner,destination).title;
    } else if(db.one('SELECT 1 FROM spaces WHERE owner=? AND id=?',owner,destination)) stale();
  } else if(destination) stale();
  const inside=new Set(items.filter(i=>transferable(i,p)).map(i=>i.note.id));
  const all=new Set(items.map(i=>i.note.id));
  const filtered=items.filter(i=>purpose==='copy'?inside.has(i.note.id):purpose!=='export'||!i.deleted);
  const descriptions=items.map(i=>({id:i.note.id,title:i.note.title,revision:i.note.revision,
    excluded:!filtered.includes(i),trashed:i.deleted===1}));
  const prep=note?{pending:0,reviews:0}:db.one<{pending:number;reviews:number}>(`SELECT
    count(*) FILTER(WHERE state IN ('waiting','running')) pending,
    count(*) FILTER(WHERE state='review') reviews FROM preparations WHERE owner=? AND space=?`,owner,space)!;
  const reviews=prep.reviews+projectReviews(db,owner).filter(r=>all.has(r.write.note)).length+pendingDecisions(db,owner,space,note).length;
  const pending=prep.pending+db.one<{count:number}>(`SELECT count(*) AS count FROM worker_jobs j JOIN notes n
    ON n.owner=j.owner AND n.id=j.note WHERE j.owner=? AND n.space=? AND (? IS NULL OR n.id=?) AND j.state='waiting'`,
    owner,space,note??null,note??null)!.count;
  const blocks=filtered.flatMap(i=>purpose==='copy'?visibleBlocks(i.note):i.note.blocks);
  const selected=usedFiles([{blocks}]);
  for(const task of p.details.tasks) if(task.source&&task.note===note) selected.add(task.source.file);
  const mode=purpose==='copy'?(note?'copy-note':'copy-project'):
    note&&(purpose==='move'||purpose==='export')?'retain-note':undefined;
  const originals=mode?transferSources(db,owner,p,items,mode).originals:
    sourceList(db,owner,space,true).filter(m=>!note||selected.has(m.file));
  return {cursor,proof:signature(plan,cursor),space,note,purpose,destination,destinationTitle,
    title:one?.note.title??p.title,state,items:descriptions,reviews,pending,
    pages:filtered.reduce((count,i)=>count+(i.note.pages?.filter(page=>!page.removed).length??0),0),
    files:originals.length+blocks.filter(b=>b.kind==='attachment'&&!linkedFile(b)).length,
    ...(originals.length?{originals}:{}),
    tasks:note&&purpose==='copy'?0:p.details.tasks.filter(t=>note?t.note===note:!t.note||(purpose==='copy'?inside:all).has(t.note)).length,
    external:blocks.filter(b=>external(b,inside)).length+originals.filter(m=>m.provider!=='local').length,excluded:items.length-filtered.length,
    ...(state==='trash'&&{recoverUntil:(one?.at??p.at)+windowMs})};
}

export function exportProject(db:Database,owner:string,space:string,note?:string):ProjectExport {
  requireActive(db,owner,space);
  const p=project(db,owner,space);
  const items=projectItems(db,owner,space,note).filter(i=>!i.deleted);
  const notes=items.map(i=>i.note);
  if(note && notes.length!==1) missing();
  const ids=new Set(notes.map(n=>n.id));
  const org=p.details;
  org.items=Object.fromEntries(Object.entries(org.items).filter(([key])=>ids.has(key)));
  org.tasks=org.tasks.filter(t=>t.note?ids.has(t.note):!note);
  if(note) {
    org.folders=org.folders.filter(f=>f.id===org.items[note]?.folder);
    org.goal='';org.tags=[];delete org.due;
  }
  const files=note?transferSources(db,owner,p,items,'retain-note').originals:sourceList(db,owner,space);
  const threads=notes.flatMap(n=>noteThreads(db,owner,n.id));
  return {format:'carry-project',version:1,exportedAt:Date.now(),project:asSpace(p),notes,
    ...(files.length?{files}:{}),...(threads.length?{threads}:{})};
}

// Only content the owner can move to a new context is projected into a copy.
// External destinations and unrecognized objects get a readable, inert marker.
export function copyContents(source:Project,destination:Project,items:ProjectItem[],title?:string,files=new Map<string,string>()) {
  const ready=items.filter(i=>transferable(i,source));
  if(title && !ready.length) throw new CarryError(409,'private','Private notes stay in their original project.');
  const ids=new Map<string,string>(ready.map(i=>[i.note.id,randomUUID()]));
  const folders=new Map<string,string>();
  const org=destination.details;
  if(!title) {
    org.goal=source.details.goal;org.priority=source.details.priority;org.due=source.details.due;
    org.tags=source.details.tags;
    org.folders=source.details.folders.map(f=>{
      const id=randomUUID();
      folders.set(f.id,id);
      return {id,title:f.title};
    });
    org.tasks=source.details.tasks.filter(t=>!t.note||ids.has(t.note))
      .map(t=>({...t,id:randomUUID(),note:t.note?ids.get(t.note):undefined,
        source:t.source&&files.has(t.source.file)?{...t.source,file:files.get(t.source.file)!}:undefined}));
  }
  const notes:Note[]=[];
  for(const {note} of ready) {
    const target=ids.get(note.id)!;
    const item=source.details.items[note.id];
    if(item) org.items[target]={...item,folder:item.folder?folders.get(item.folder):undefined,pinned:false};
    const pages=new Map<string,string>();
    const copies=note.pages?.filter(page=>!page.removed).map(page=>{
      const id=randomUUID();
      pages.set(page.id,id);
      return {...page,id,stamp:randomUUID()};
    });
    const copyRegion=<T extends {page:string;stamp:string}>(region:T)=>{
      const page=copies?.find(p=>p.id===pages.get(region.page));
      if(page&&onCurrentPage(note.pages,region)) return {...region,page:page.id,stamp:page.stamp};
    };
    for(const task of org.tasks) if(task.note===target&&task.ink) task.ink=copyRegion(task.ink);
    const visible=visibleBlocks(note);
    const keys=new Map<string,string>(visible.map(b=>[b.id,randomUUID()]));
    const inside=new Set(ids.keys());
    const blocks=visible.map((b):Block=>{
      const id=keys.get(b.id)!;
      const unavailable={id,kind:'unavailable',text:'Reference excluded from this copy.'};
      if(linkedFile(b)) {
        const link=remapFile(b,files,id);
        if(!b.page) return link;
        const page=pages.get(String(b.page));
        return page&&linkedFile(link)?{...link,page}:unavailable;
      }
      if(external(b,inside)) return unavailable;
      if(b.kind==='link') return {id,kind:'link',text:b.text,target:ids.get(String(b.target))};
      if(b.kind==='annotation') {
        const block=keys.get(String(b.block));
        if(!block) return unavailable;
        if(isAnnotation(b)&&b.evidence) {
          const file=files.get(b.evidence.file);
          return file?{...b,id,block,revision:1,evidence:{...b.evidence,file}}:unavailable;
        }
        return {...b,id,block,revision:1};
      }
      if(b.page) {
        const page=pages.get(String(b.page));
        return page?{...b,id,page}:unavailable;
      }
      if(b.inkSource!==undefined) {
        const source=b.kind==='text'?currentTranscription(note.pages,b.inkSource):undefined;
        const block:Block={...b,id};
        delete block.inkSource;
        if(source) block.inkSource=copyRegion(source);
        return block;
      }
      return {...b,id};
    });
    notes.push({...note,id:target,space:destination.id,title:title??note.title,blocks,pages:copies});
  }
  return notes;
}
