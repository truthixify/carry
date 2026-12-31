import {storageLimits} from './resource-limits.ts';
import { createHash, randomUUID } from 'node:crypto';
import { canonical, isAnnotation } from './document.ts';
import type { Database } from './database.ts';
import type { Block, Note, Receipt } from './contract.ts';
import { authorize, type Identity } from './identity.ts';
import { CarryError, missing, stale } from './problem.ts';
import type { Organization } from './projects.ts';
import { requireActive } from './library-store.ts';
import { decodeOriginal, inspectFile, type Prepared } from './inspect.ts';
import { attachmentMarker, linkedFile, type SourceDetails, type SourceFile, type SourceImport, type SourceMatch,
  type SourceMeta, type SourceRead, type SourceView } from './sources.ts';

type Stored={meta:string;details:string;original:Uint8Array;preview:Uint8Array|null};
type FileRow={revision:string;space:string;provider:SourceMeta['provider'];connection:string|null;provider_item:string|null;access:string};
type Provider={provider:Exclude<SourceMeta['provider'],'local'>;item:string;connection:string;revision:string};
export function sourceHead(db:Database,owner:string,file:string) {
  return db.one<FileRow>('SELECT space,revision,provider,connection,provider_item,access FROM source_files WHERE owner=? AND id=?',
    owner,file);
}
function checkLocal(db:Database,input:SourceImport) {
  const {owner,file,space,previous}=input;
  requireActive(db,owner,space);
  const head=sourceHead(db,owner,file);
  if(head&&(head.space!==space||head.provider!=='local'||head.access!=='active')) missing();
  if(head?.revision!==previous) throw new CarryError(409,'source_changed','A newer file is available. Compare the versions before adding another.');
  if(!head&&db.one("SELECT 1 FROM retired WHERE owner=? AND kind='source' AND id=?",owner,file)) missing();
}
export async function prepareImport(db:Database,identity:Identity,token:string,input:SourceImport) {
  const already=db.atomic(()=>{
    const client=authorize(db,token,identity);
    if(client.owner!==input.owner) missing();
    if(db.one('SELECT 1 FROM operations WHERE owner=? AND id=?',client.owner,input.operation)) return true;
    checkLocal(db,input);
    return false;
  });
  if(already) return;
  const bytes=decodeOriginal(input.data);
  if(bytes.length!==input.bytes||(input.sha256&&createHash('sha256').update(bytes).digest('hex')!==input.sha256))
    throw new CarryError(400,'interrupted','The selected file did not arrive intact. Its saved version was kept. Retry with the same original.');
  return inspectFile(input.name,bytes,input.charset);
}

export function sourceList(db:Database,owner:string,space?:string,includeClosed=false):SourceFile[] {
  return db.all<{meta:string;versions:number}>(`SELECT v.meta,
    (SELECT count(*) FROM source_versions h WHERE h.owner=f.owner AND h.file=f.id) AS versions
    FROM source_files f JOIN source_versions v ON v.owner=f.owner AND v.file=f.id AND v.revision=f.revision
    LEFT JOIN project_settings p ON f.owner=p.owner AND f.space=p.space
    WHERE f.owner=? AND f.access='active' AND (? OR coalesce(p.state,'active')='active')
    AND (? IS NULL OR f.space=?) ORDER BY f.sequence DESC,f.rowid DESC`,
    owner,includeClosed?1:0,space??null,space??null).map(row=>({...JSON.parse(row.meta),versions:row.versions}));
}
export function saveOriginal(db:Database,scope:{owner:string;space:string;file:string},value:Prepared,sequence:number,
  at:number,provider?:Provider):SourceMeta {
  const {owner,file,space}=scope;
  requireActive(db,owner,space);
  const previous=sourceHead(db,owner,file);
  if(previous&&(previous.space!==space||previous.access!=='active'||previous.provider!==(provider?.provider??'local')
    ||previous.provider_item!==(provider?.item??null)||previous.connection!==(provider?.connection??null))) missing();
  const revision=provider?.revision??String(Number(previous?.revision??'0')+1);
  if(!/^[0-9]{1,30}$/.test(revision)) stale();
  const {name,input,mime,digest,details,thumbnail}=value;
  const meta:SourceMeta={name,file,space,revision,bytes:input.length,digest,mime,kind:details.kind,preview:!!thumbnail,
    searchable:details.searchable,capturedAt:at,provider:provider?.provider??'local',
    ...(provider&&{providerItem:provider.item,connection:provider.connection}),...(value.importPath?{importPath:value.importPath}:{})};
  const size=db.one<{bytes:number}>(`SELECT coalesce(sum(length(original)),0) bytes FROM source_versions WHERE owner=?`,owner)!;
  if(size.bytes+input.length>storageLimits.files)
    throw new CarryError(413,'file_capacity','The workspace has reached its 256 MB file limit. Existing files were kept.');
  db.run(`INSERT INTO source_files(owner,id,space,revision,sequence,provider,connection,provider_item) VALUES(?,?,?,?,?,?,?,?)
    ON CONFLICT(owner,id) DO UPDATE SET revision=excluded.revision,sequence=excluded.sequence`,
    owner,file,space,revision,sequence,meta.provider,meta.connection??null,meta.providerItem??null);
  db.run('INSERT INTO source_versions(owner,file,revision,meta,details,original,preview) VALUES(?,?,?,?,?,?,?)',
    owner,file,revision,JSON.stringify(meta),JSON.stringify(details),input,thumbnail??null);
  return meta;
}
export function storeImport(db:Database,req:SourceImport,prepared:Prepared|undefined,seq:number,info:Receipt):Receipt {
  checkLocal(db,req);
  if(!prepared||prepared.name!==req.name||prepared.input.toString('base64')!==req.data)
    throw new CarryError(409,'inspection','File inspection is incomplete. Select the original and try again.');
  const result=saveOriginal(db,req,prepared,seq,info.at);
  return {...info,space:req.space,file:req.file,fileRevision:result.revision};
}

export function fileVersion(db:Database,owner:string,space:string,file:string,revision?:string) {
  const head=sourceHead(db,owner,file);
  if(!head||head.space!==space) missing();
  if(head.access!=='active') throw new CarryError(403,'file_access','Access to this source is no longer available.');
  const meta=db.one<{meta:string}>('SELECT meta FROM source_versions WHERE owner=? AND file=? AND revision=?',
    owner,file,revision??head.revision);
  if(!meta) throw new CarryError(404,'source_version','That source revision was not retained. The current version has not been substituted.');
  return JSON.parse(meta.meta) as SourceMeta;
}
export function sourceView(db:Database,input:SourceRead):SourceView {
  const {owner,file,space,revision,include}=input;
  requireActive(db,owner,space);
  const meta=fileVersion(db,owner,space,file,revision);
  // A provider may restore a previously seen revision. Insertion order then
  // differs from the selected version. Keep that version first even when
  // opening an older reference, and never substitute it for a missing one.
  const versions=db.all<{meta:string}>(`SELECT v.meta FROM source_versions v
    JOIN source_files f ON f.owner=v.owner AND f.id=v.file AND f.space=?
    WHERE v.owner=? AND v.file=? ORDER BY (v.revision=f.revision) DESC,v.rowid DESC`,
    space,owner,file).map(v=>JSON.parse(v.meta) as SourceMeta);
  const view:SourceView={meta,versions};
  const args=[owner,file,meta.revision];
  if(include==='original') {
    const row=db.one<Stored>('SELECT original FROM source_versions WHERE owner=? AND file=? AND revision=?',...args)!;
    view.data=Buffer.from(row.original).toString('base64');
  } else if(include==='details'||include==='preview') {
    const row=db.one<Stored>('SELECT details,preview FROM source_versions WHERE owner=? AND file=? AND revision=?',...args)!;
    if(include==='details') view.details=JSON.parse(row.details);
    if(row.preview) view.thumbnail=Buffer.from(row.preview).toString('base64');
  }
  return view;
}
export function findFiles(db:Database,owner:string,space:string,query:string):SourceMatch[] {
  requireActive(db,owner,space);
  const results:SourceMatch[]=[];
  const term=query.trim().toLowerCase();
  const sql=`SELECT v.meta,v.details FROM source_files f JOIN source_versions v ON
    f.owner=v.owner AND v.file=f.id AND v.revision=f.revision WHERE f.owner=? AND f.space=? AND f.access='active'
    ORDER BY f.sequence DESC`;
  for(const r of db.db.prepare(sql).iterate(owner,space)) {
    const {file,name,revision}=JSON.parse(String(r.meta)) as SourceMeta;
    const data=JSON.parse(String(r.details)) as SourceDetails;
    function hit(text:string,where:string) {
      const at=text.toLowerCase().indexOf(term);
      if(at>=0) results.push({file,revision,name,where,excerpt:text.slice(Math.max(0,at-48),at+term.length+80)});
    }
    hit(name,'Filename');
    if(data.headers) hit(data.headers.join(' · '),'Row 1');
    for(const l of data.locations) {
      if(results.length>=50) break;
      hit(l.text,l.label);
    }
    if(results.length>=50) break;
  }
  return results.slice(0,50);
}
export function validateLinks(db:Database,owner:string,n:Pick<Note,'id'|'space'|'blocks'|'pages'>,base=0) {
  for(const b of n.blocks) {
    if(b.kind!=='attachment'||b.format!==attachmentMarker) continue;
    if(!linkedFile(b)) missing();
    const current=sourceHead(db,owner,b.file);
    if(current?.space===n.space&&current.access!=='active'&&base>0) {
      // Keep the opaque pointer exactly where it already exists. Losing a
      // provider grant must not lock a student out of unrelated paragraphs.
      const old=db.one<{value:string}>(`SELECT blocks.value FROM versions v,json_each(v.content,'$.blocks') blocks
        WHERE v.owner=? AND v.note=? AND v.revision=? AND json_extract(v.content,'$.space')=?
        AND json_extract(blocks.value,'$.id')=?`,owner,n.id,base,n.space,b.id);
      if(old&&canonical(JSON.parse(old.value))===canonical(b)) continue;
    }
    const m=fileVersion(db,owner,n.space,b.file,b.revision);
    if(m.digest!==b.digest||m.bytes!==b.bytes||m.mime!==b.mime||m.name!==b.name) stale();
    if(b.page!==undefined) {
      const {x,y,width,height}=b;
      if(m.kind!=='photo'||!n.pages?.some(p=>p.id===b.page)||
         typeof x!=='number'||typeof y!=='number'||typeof width!=='number'||typeof height!=='number'||
         x<0||y<0||width<28||height<28||x+width>768||y+height>1024)
        throw new CarryError(400,'photo','Place the image inside the sheet.');
    }
  }
}

export function eraseSources(db:Database,owner:string,space:string,seq:number) {
  db.run(`INSERT OR IGNORE INTO retired(owner,kind,id,sequence)
    SELECT owner,'source',id,? FROM source_files WHERE owner=? AND space=?`,seq,owner,space);
  db.run('DELETE FROM source_files WHERE owner=? AND space=?',owner,space);
}

export function usedFiles(notes:Pick<Note,'blocks'>[]):Set<string> {
  return new Set(notes.flatMap(n=>n.blocks.flatMap(b=>linkedFile(b)?[b.file]:isAnnotation(b)&&b.evidence?[b.evidence.file]:[])));
}
// File originals have their own lifetime. A project-wide selection must not
// rediscover an excluded note's former files as independent library items.
export function excludedFiles(db:Database,owner:string,space:string,included:ReadonlySet<string>,tasks:Organization['tasks']) {
  const reserved=new Set<string>();
  for(const row of db.db.prepare(`SELECT json_extract(content,'$.blocks') blocks FROM versions
    WHERE owner=? AND note NOT IN (SELECT value FROM json_each(?))
      AND json_extract(content,'$.space')=?`).iterate(owner,JSON.stringify([...included]),space)) {
    for(const b of JSON.parse(String(row.blocks)) as Block[]) {
      if(linkedFile(b)) reserved.add(b.file);
      else if(isAnnotation(b)&&b.evidence) reserved.add(b.evidence.file);
      else if(b.kind==='transcript'&&typeof b.file==='string') reserved.add(b.file);
    }
  }
  for(const t of tasks) if(t.note&&!included.has(t.note)&&t.source) reserved.add(t.source.file);
  return reserved;
}
export type VersionLimit={revision:string;revisions:ReadonlySet<string>};
export function copyFiles(db:Database,owner:string,from:string,to:string,selected:Set<string>,seq:number,
  limits?:ReadonlyMap<string,VersionLimit>) {
  const ids=new Map<string,string>();
  if(from===to) {for(const f of selected) ids.set(f,f);return ids;}
  let size=db.one<{bytes:number}>('SELECT coalesce(sum(length(original)),0) bytes FROM source_versions WHERE owner=?',owner)!.bytes;
  for(const file of selected) {
    const head=sourceHead(db,owner,file);
    if(head?.space!==from||head.provider!=='local'||head.access!=='active') continue;
    const target=randomUUID(),limit=limits?.get(file);
    ids.set(file,target);
    db.run('INSERT INTO source_files(owner,id,space,revision,sequence,provider) VALUES(?,?,?,?,?,?)',
      owner,target,to,limit?.revision??head.revision,seq,'local');
    for(const row of db.db.prepare('SELECT * FROM source_versions WHERE owner=? AND file=? ORDER BY rowid').iterate(owner,file)) {
      if(limit&&!limit.revisions.has(String(row.revision))) continue;
      const meta:SourceMeta={...JSON.parse(String(row.meta)),file:target,space:to};
      size+=meta.bytes;
      if(size>storageLimits.files) throw new CarryError(413,'file_capacity','This copy would exceed the 256 MB file limit.');
      db.run('INSERT INTO source_versions VALUES(?,?,?,?,?,?,?)',owner,target,meta.revision,JSON.stringify(meta),
        row.details,row.original,row.preview);
    }
  }
  return ids;
}
export function remapFile(b:Block,files:Map<string,string>,id=b.id) {
  const file=linkedFile(b)&&files.get(b.file);
  return file?{...b,id,file}:{id,kind:'unavailable',text:'Reference excluded from this copy.'};
}
