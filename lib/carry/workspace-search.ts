import type { Database } from './database.ts';
import type { Block,Note } from './contract.ts';
import { excerpt,type SearchRequest,type Hit,type SearchPage } from './navigation.ts';
import { isAnnotation,isText,onVisibleSheet } from './document.ts';
import { project } from './library-store.ts';
import { noteThreads } from './feedback.ts';
import { latestText } from './sharing.ts';
import { sourceHead } from './source-store.ts';
import type { SourceDetails,SourceMeta } from './sources.ts';
import { CarryError } from './problem.ts';

const limit=60;
function sectionContent(b:Block):string[] {
  if(b.kind==='table'&&Array.isArray(b.rows)) return b.rows.flat().filter(v=>typeof v==='string');
  if(b.kind==='list'&&Array.isArray(b.items)) return b.items.filter(v=>typeof v==='string');
  if(['sticker','heading','tag','link'].includes(b.kind))
    return [b.text,b.url].filter((v):v is string=>typeof v==='string');
  return [];
}

// A search is performed over current owner-filtered data. In particular, there
// is no historical snippet index to outlive a connector revocation.
export function searchWorkspace(db:Database,input:SearchRequest):SearchPage {
  const {owner,kind,scope,spaces,from,until,skip=0}=input;
  if(from!=null&&until!=null&&from>=until) throw new CarryError(400,'search_dates','The end date must follow the start date.');
  const query=input.query.replace(/^"(.+)"$/u,'$1');
  const expression=new RegExp(query.replace(/[.*+?^${}()|[\]\\]/g,'\\$&'),'iu');
  const found:Hit[]=[],notices:SearchPage['notices']=[];
  const order=(a:Hit,b:Hit)=>b.at-a.at;
  const allowed=(k:Hit['kind'])=>kind==='all'||kind===k;
  const date=(at:number)=>(from==null||at>=from)&&(until==null||at<until);
  const projects=db.all<{id:string;state:string}>(`SELECT s.id,coalesce(p.state,'active') state FROM spaces s
    LEFT JOIN project_settings p ON p.owner=s.owner AND p.space=s.id WHERE s.owner=?
    AND coalesce(p.state,'active') IN ('active','archived') ORDER BY s.sequence DESC`,owner);
  for(const {id:space,state} of projects) {
    if(spaces&&!spaces.includes(space)||scope!=='both'&&scope!==state) continue;
    const p=project(db,owner,space);
    const archived=state==='archived';
    const label=p.title;
    const deleted=archived?2:0;
    const changed=db.one<{at:number}>('SELECT max(at) at FROM activity WHERE owner=? AND space=?',owner,space)?.at??p.at;
    const fields={space,project:label,archived};
    type Row=Omit<Hit,'excerpt'|'project'|'space'|'archived'>;
    function add(hit:Row,text:string,part?:number) {
      if(!allowed(hit.kind)||!date(hit.at)) return;
      const match=expression.exec(text);
      if(!match) return;
      const {index:start}=match,end=start+match[0].length;
      const span={start,end};
      const source=part!==undefined&&hit.file&&hit.fileRevision&&end>start?
        {part,revision:hit.fileRevision,file:hit.file,...span}:hit.source;
      found.push({...fields,...hit,source,...(hit.block&&span),excerpt:excerpt(text,start,end)});
      if(found.length>=skip+limit*3) {
        found.sort(order);
        found.length=skip+limit+1;
      }
    }
    const notice=(title:string,reason:string)=>{if(notices.length<30) notices.push({space,title,reason});};
    add({kind:'project',at:changed,title:label,where:'Project'},[p.title,p.details.goal].join(' · '));
    for(const tag of p.details.tags) add({kind:'tag',at:changed,title:label,where:'Project tag'},'#'+tag);
    const ids=new Set(db.all<{id:string}>('SELECT id FROM notes WHERE owner=? AND space=? AND deleted=?',owner,space,deleted).map(n=>n.id));
    if(allowed('task')) for(const task of p.details.tasks) {
      if(task.note&&!ids.has(task.note)) continue;
      const at=task.due?Date.parse(task.due+'T12:00:00Z'):changed;
      add({kind:'task',at,title:task.title,task:task.id,where:task.done?'Completed task':task.due??'Open task',
        note:task.note,source:task.source},task.title);
    }
    if(!['file','project','task'].includes(kind)) {
      const notes=db.db.prepare(`SELECT n.id,n.revision,json_extract(v.content,'$.title') title,
        json_extract(v.content,'$.updatedAt') at_time,json_extract(v.content,'$.blocks') blocks,
        (SELECT json_group_array(json_extract(sheet.value,'$.id')) FROM json_each(v.content,'$.pages') sheet
          WHERE json_extract(sheet.value,'$.removed')=0) visiblePages
        FROM notes n JOIN versions v ON v.owner=n.owner AND v.note=n.id AND v.revision=n.revision
        WHERE n.owner=? AND n.space=? AND n.deleted=? ORDER BY n.sequence DESC`);
      for(const row of notes.iterate(owner,space,deleted)) {
        const note=String(row.id),title=String(row.title)||'Untitled note',revision=Number(row.revision),at=Number(row.at_time);
        const n={title,note,revision,at};
        add({...n,kind:'note',where:'Note title'},title);
        for(const tag of p.details.items[note]?.tags??[]) add({...n,kind:'tag',where:'Note tag'},'#'+tag);
        const blocks=JSON.parse(String(row.blocks)) as Note['blocks'];
        const sheets=new Set<string>(JSON.parse(String(row.visiblePages)));
        let index=0;
        for(const b of blocks) {
          if(!onVisibleSheet(b,sheets)) continue;
          if(isText(b)) {
            index++;
            if(query||kind==='note'&&index===1)
              add({...n,kind:'note',where:'Paragraph '+index,block:b.id},b.text);
          } else if(isAnnotation(b)) {
            add({...n,kind:'comment',where:b.style==='citation'?'Citation':b.resolved?'Resolved':'Annotation',comment:b.id},b.text);
          } else if(b.kind==='transcript'&&typeof b.file==='string'&&Array.isArray(b.segments)) {
            const head=sourceHead(db,owner,b.file);
            if(head?.space!==space||head.access!=='active') continue;
            for(const segment of b.segments) {
              const words=segment?.correction??segment?.text;
              if(typeof words==='string') add({...n,kind:'transcript',where:'Transcript'},words);
            }
          } else for(const text of sectionContent(b)) {
            const matchKind=b.kind==='tag'?'tag':b.kind==='link'?'link':'note';
            if(query||kind!=='all') add({...n,kind:matchKind,where:b.kind},matchKind==='tag'?'#'+text:text);
          }
        }
        if(allowed('comment')) for(const t of noteThreads(db,owner,note)) {
          for(const m of t.messages) add({...n,kind:'comment',at:m.corrections?.at(-1)?.at??m.at,thread:t.id,message:m.id,threadVersion:t.version,
            where:m.imported?'Pasted feedback':t.resolved?'Resolved discussion':'Discussion'},latestText(m));
        }
      }
    }
    if(!allowed('file')) continue;
    if(db.one("SELECT 1 FROM source_files WHERE owner=? AND space=? AND access!='active'",owner,space))
      notice('Unavailable source','Access ended. Reconnect the account or select a permitted file.');
    const files=db.db.prepare(`SELECT v.meta,v.details FROM source_files f JOIN source_versions v
      ON f.owner=v.owner AND v.file=f.id AND v.revision=f.revision WHERE f.owner=? AND f.space=?
      AND f.access='active' ORDER BY f.sequence DESC`);
    for(const row of files.iterate(owner,space)) {
      const m=JSON.parse(String(row.meta)) as SourceMeta;
      if(!date(m.capturedAt)) continue;
      const file={at:m.capturedAt,title:m.name,kind:'file' as const,file:m.file,fileRevision:m.revision};
      add({...file,where:'Filename'},m.name);
      const data=JSON.parse(String(row.details)) as SourceDetails;
      if(!data.locations.length||data.scans?.length) notice(m.name,m.searchable);
      if(query) data.locations.forEach((line,part)=>{
        add({...file,where:[line.heading,line.label].filter(Boolean).join(' · ')},line.text,part);
      });
    }
  }
  found.sort(order);
  return {hits:found.slice(skip,skip+limit),more:found.length>skip+limit,notices};
}
