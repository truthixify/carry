import { randomUUID } from 'node:crypto';
import { currentTranscription, onCurrentPage, paperAppearance } from './paper.ts';
import type { Database } from './database.ts';
import type { Block,Note } from './contract.ts';
import { isAnnotation,isText,validateDocument,onVisibleSheet } from './document.ts';
import { pendingDecisions } from './decision-store.ts';
import { project,projectItems,projectReviews,requireActive } from './library-store.ts';
import { excludedFiles,sourceList,sourceHead } from './source-store.ts';
import { linkedFile,placedPhoto,type SourceMeta } from './sources.ts';
import { type Bundle,type Version,paragraph,ref,totals } from './portable-model.ts';
import { invalid,sha } from './archive.ts';
import { CarryError,missing } from './problem.ts';
import { omit,warning,type ExportOptions,type Report } from './transfer.ts';

// Carry objects have an open extension surface. File formats are an allowlist.
// Never serialize an account, a complete raw block or provider credentials.
export function visibleBlock(b:Block):Block|undefined {
  const {id,kind}=b;
  if(isText(b)) return {id,kind,text:b.text,style:b.style,marks:b.marks?.map(({id,start,end,style})=>({id,start,end,style}))};
  if(isAnnotation(b)) {
    const {style,text,block,start,end,excerpt,resolved,revision,detached,evidence}=b;
    return {id,kind,style,text,block,start,end,excerpt,resolved,revision,detached,evidence,
      ...(style!=='citation'&&{unverified:true})};
  }
  if(kind==='list') return {id,kind,items:b.items,ordered:b.ordered};
  if(kind==='table') return {id,kind,rows:b.rows};
  if(kind==='link') return {id,kind,text:b.text,target:b.target,url:b.url};
  if(kind==='tag') return {id,kind,text:b.text};
  if(kind==='sticker') return {id,kind,page:b.page,text:b.text,x:b.x,y:b.y,width:b.width,height:b.height,...paperAppearance(b)};
  if(linkedFile(b)) return {id,kind,format:b.format,name:b.name,bytes:b.bytes,digest:b.digest,
    mime:b.mime,file:b.file,revision:b.revision,...placedPhoto(b)&&{page:b.page,x:b.x,y:b.y,width:b.width,height:b.height,...paperAppearance(b)}};
  if(kind==='transcript'&&typeof b.file==='string'&&Array.isArray(b.segments)) {
    const segments=b.segments.flatMap(s=>{
      if(!s||typeof s!=='object'||(typeof s.text!=='string'&&typeof s.correction!=='string')) return [];
      return [{text:typeof s.text==='string'?s.text:'',...(typeof s.correction==='string'&&{correction:s.correction})}];
    });
    if(segments.length) return {id,kind,file:b.file,segments};
  }
}
function verifyScope(db:Database,owner:string,note:string,space:string,revision:number) {
  const row=db.one<{content:string}>('SELECT content FROM versions WHERE owner=? AND note=? AND revision=?',owner,note,revision);
  if(!row) missing();
  const n=JSON.parse(row.content) as Note;
  if(n.space!==space) missing();
  return n;
}

export function collectBundle(db:Database,owner:string,o:ExportOptions,report:Report):Bundle {
  const {space,note}=o;
  requireActive(db,owner,space);
  const p=project(db,owner,space),org=p.details;
  const current=projectItems(db,owner,space);
  const chosen=current.filter(i=>!i.deleted&&(!note||i.note.id===note));
  if(note&&!chosen.length) missing();
  const included=chosen.filter(i=>o.privateNotes||!org.items[i.note.id]?.private);
  omit(report,'Private notes',chosen.length-included.length);
  if(note&&!included.length) throw new CarryError(409,'private_note','This note is private. Choose to include private notes before exporting it.');
  if(!included.length&&o.format==='pdf') invalid('Choose a saved note that can be included in the PDF.');
  const ids=new Set(included.map(i=>i.note.id));
  const reserved=!note&&o.format==='editable'?excludedFiles(db,owner,space,ids,org.tasks):new Set<string>();
  omit(report,'Unaccepted edits',projectReviews(db,owner).filter(r=>ids.has(r.write.note)).length);
  omit(report,'Pending decisions',pendingDecisions(db,owner,space,note).length);
  if(!note) {
    omit(report,'Access grants and invitations',db.one<{n:number}>(
      "SELECT count(*) n FROM project_shares WHERE owner=? AND space=? AND state IN ('invited','joined') AND expires>?",owner,space,Date.now())!.n);
    omit(report,'Scheduled work and preparation history',db.one<{n:number}>(
      'SELECT count(*) n FROM preparations WHERE owner=? AND space=?',owner,space)!.n);
    omit(report,'Notes in Trash',current.filter(i=>i.deleted).length);
  }
  const files=sourceList(db,owner,space);
  const available=new Map(files.map(f=>[f.file,f]));
  const selected=new Map<string,Set<string>>();
  const recordings=new Set<string>();
  function excludeRecording(file:string,revision:string) {
    const key=ref(file,revision);
    if(!recordings.has(key)) omit(report,'Recordings');
    recordings.add(key);
  }
  function use(file:string,revision:string) {
    const meta=available.get(file);
    if(!meta||!db.one('SELECT 1 FROM source_versions WHERE owner=? AND file=? AND revision=?',owner,file,revision)) {
      omit(report,'Unavailable source references');
      return false;
    }
    if(meta.kind==='audio'&&!o.audio) {excludeRecording(file,revision);return false;}
    const refs=selected.get(file)??new Set<string>();
    refs.add(revision);
    selected.set(file,refs);
    return true;
  }
  let total=0;
  const count=(amount:number)=>{
    if((total+=amount)>42*1024*1024) invalid('This selection is too large for one transfer. Choose one document or exclude history and media.');
  };
  function snapshot(n:Note):Version {
    const pages=n.pages?.filter(sheet=>!sheet.removed);
    const sheets=new Set(pages?.map(p=>p.id));
    const blocks:Block[]=[];
    for(const b of n.blocks) {
      if(!onVisibleSheet(b,sheets)) {
        if(linkedFile(b)) reserved.add(b.file);
        omit(report,'Removed page objects');
        continue;
      }
      if(isAnnotation(b)) {
        if(b.style!=='citation'&&!o.annotations) {omit(report,'Comments and questions');continue;}
        if(b.detached&&o.format==='pdf') {omit(report,'Detached annotations');continue;}
        if(b.evidence&&!use(b.evidence.file,b.evidence.revision)) continue;
      } else if(b.kind==='link'&&b.target&&!ids.has(String(b.target))) {
        omit(report,'Links outside this selection');
        blocks.push(paragraph('Related note outside this selection'));
        continue;
      } else if(linkedFile(b)) {
        if(!use(b.file,b.revision)) continue;
        if(o.format==='pdf'&&!b.mime.startsWith('image/')) {omit(report,'Non-image attachments');continue;}
      } else if(b.kind==='transcript') {
        if(!o.transcripts) {omit(report,'Transcripts');continue;}
        const audio=available.get(String(b.file));
        if(!audio||audio.kind!=='audio'||!use(audio.file,audio.revision)) {omit(report,'Unconfirmed transcripts');continue;}
      }
      const block=visibleBlock(b);
      if(block&&isText(b)&&o.format==='editable') {
        const source=currentTranscription(pages,b.inkSource);
        if(source) block.inkSource=source;
      }
      if(block) blocks.push(block);
      else omit(report,'Unsupported objects');
    }
    if(!blocks.some(isText)) blocks.unshift(paragraph(''));
    validateDocument(blocks,pages);
    const version={title:n.title,revision:n.revision,blocks,...pages?.length&&{pages}};
    count(Buffer.byteLength(JSON.stringify(version)));
    return version;
  }
  org.items=Object.fromEntries(Object.entries(org.items).filter(([n])=>ids.has(n)));
  org.folders=org.folders.filter(f=>Object.values(org.items).some(i=>i.folder===f.id)||(!note&&o.privateNotes));
  org.tasks=org.tasks.filter(t=>t.note?ids.has(t.note):!note).map(t=>{
    if(o.format==='pdf') return t;
    if(t.source&&!use(t.source.file,t.source.revision)) return {...t,source:undefined};
    return t;
  });
  if(o.format==='pdf') {
    omit(report,'Tasks',org.tasks.length);
    org.tasks=[];
    org.folders=[];
  }
  if(note) {org.goal='';org.tags=[];delete org.due;}
  const bundle:Bundle={title:p.title,organization:org,notes:[],originals:[]};
  for(const {note:n} of included) {
    const feedback=db.one<{n:number}>('SELECT count(*) n FROM feedback_threads WHERE owner=? AND note=?',owner,n.id)!.n;
    omit(report,'Feedback threads and participant data',feedback);
    const versions:Version[]=[];
    if(o.history) {
      for(const row of db.db.prepare(`SELECT content FROM versions WHERE owner=? AND note=? AND
        json_extract(content,'$.space')=? ORDER BY revision`).iterate(owner,n.id,space)) {
        versions.push(snapshot(JSON.parse(row.content as string)));
      }
    } else versions.push(snapshot(o.revision?verifyScope(db,owner,n.id,space,o.revision):n));
    const v=versions.at(-1)!;
    for(const task of org.tasks) if(task.note===n.id&&task.ink&&!onCurrentPage(v.pages,task.ink)) {
      delete task.ink;
      omit(report,'Unavailable handwriting links');
    }
    report.entries.push({path:v.title||'Untitled note',result:'Saved revision '+v.revision+(o.history?' · '+versions.length+' versions':'')});
    bundle.notes.push({id:n.id,versions});
    if(note) bundle.title=v.title||'Untitled note';
  }
  if(!note&&o.format==='editable') {
    for(const f of files) {
      if(reserved.has(f.file)&&!selected.get(f.file)?.has(f.revision)) {omit(report,'Files from excluded notes');continue;}
      if(!selected.get(f.file)?.has(f.revision)) use(f.file,f.revision);
    }
    const lost=db.one<{n:number}>("SELECT count(*) n FROM source_files WHERE owner=? AND space=? AND access!='active'",owner,space)!.n;
    omit(report,'Inaccessible originals',lost);
  }
  for(const [file,revisions] of selected) {
    const head=sourceHead(db,owner,file);
    if(!head||head.space!==space||head.access!=='active') missing();
    const versions=db.all<{revision:string}>('SELECT revision FROM source_versions WHERE owner=? AND file=? ORDER BY rowid',owner,file)
      .map(r=>r.revision).filter(r=>revisions.has(r)||(o.history&&!reserved.has(file)));
    if(versions.includes(head.revision)) versions.push(...versions.splice(versions.indexOf(head.revision),1));
    for(const revision of versions) {
      const row=db.one<{meta:string;original:Uint8Array;details:string;preview:Uint8Array|null}>(`SELECT meta,original,details,preview
        FROM source_versions WHERE owner=? AND file=? AND revision=?`,owner,file,revision);
      if(!row) missing();
      const {name,mime,digest,capturedAt,kind,importPath}=JSON.parse(row.meta) as SourceMeta;
      if(kind==='audio'&&!o.audio) {excludeRecording(file,revision);continue;}
      if(o.format==='pdf'&&kind!=='photo') {
        // Only citation metadata is needed for non-image files in the PDF.
        bundle.originals.push({file,revision,capturedAt,value:{name,mime,digest,input:Buffer.alloc(0),
          details:JSON.parse(row.details)}});
        continue;
      }
      if(kind==='markdown'&&!o.annotations&&/<!--\s*(comment|question)\s*:/i.test(
        (JSON.parse(row.details) as {locations:{text:string}[]}).locations.map(l=>l.text).join('\n')+
        '\n'+Buffer.from(row.original).toString().replaceAll('\u0000',''))) {
        omit(report,'Markdown originals with embedded comments');
        warning(report,'To include Markdown originals with inline comments, select annotations. The editable text is still included.');
        continue;
      }
      count(row.original.length);
      if(sha(row.original)!==digest) invalid('A saved original could not be verified. Reimport it before trying again.');
      bundle.originals.push({file,revision,capturedAt,value:{name,mime,digest,input:Buffer.from(row.original),
        details:JSON.parse(row.details),importPath}});
      if(o.format==='editable') report.entries.push({path:importPath??name,result:'Original · revision '+revision});
    }
  }
  const refs=new Set(bundle.originals.map(f=>ref(f.file,f.revision)));
  for(const task of org.tasks) if(task.source&&!refs.has(ref(task.source.file,task.source.revision))) delete task.source;
  for(const n of bundle.notes) for(const v of n.versions) {
    v.blocks=v.blocks.filter(b=>{
      if(linkedFile(b)&&!refs.has(ref(b.file,b.revision))) return false;
      if(isAnnotation(b)&&b.evidence&&!refs.has(ref(b.evidence.file,b.evidence.revision))) return false;
      return true;
    });
  }
  if(o.history) warning(report,'Earlier revisions may contain text and drawings that you later removed.');
  if(o.format==='editable') warning(report,'Original files can contain personal information. Check the file list before sharing this ZIP.');
  totals(bundle,report);
  return bundle;
}
