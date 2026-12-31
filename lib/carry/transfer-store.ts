import { randomUUID } from 'node:crypto';
import { deserialize,serialize } from 'node:v8';
import { ZodError } from 'zod';
import type { Database } from './database.ts';
import { authorize,type Identity } from './identity.ts';
import type { Note,Receipt } from './contract.ts';
import { CarryError,missing,stale } from './problem.ts';
import { project,saveProject } from './library-store.ts';
import { saveOriginal } from './source-store.ts';
import { maxFileBytes } from './sources.ts';
import { cleanName,invalid,safePath,sha,unpack,type Archive } from './archive.ts';
import { chunkBytes,freshReport,packageLimit,warning,type Transfer,type ImportRequest,
  type TransferCommand,type TransferRequest,type TransferReply } from './transfer.ts';
import { totals,type Bundle } from './portable-model.ts';
import { readFolder } from './portable-folder.ts';
import { restorePackage } from './portable-restore.ts';
import { collectBundle } from './portable-export.ts';
import { editablePackage } from './portable-package.ts';
import { projectStamp } from './transfer-access.ts';
import { submission } from './submission.ts';

type Cmd<K extends TransferCommand['kind']>=Extract<TransferCommand,{kind:K}>;
type Stored={stamp:string;detail:string};
const lifespan=24*60*60*1000;
const expiry=()=>Date.now()+lifespan;
function remove(db:Database,owner:string,id:string) {
  db.run('DELETE FROM project_transfers WHERE owner=? AND id=?',owner,id);
}
// Run on ordinary workspace use too, so an abandoned upload does not depend
// on its original device returning to the import screen.
export function cleanupTransfers(db:Database) {
  db.run('DELETE FROM project_transfers WHERE expires<=?',Date.now());
  db.run('DELETE FROM personal_copies WHERE expires<=?',Date.now());
}
function lookup(db:Database,owner:string,id:string,expected?:string) {
  const row=db.one<Stored>('SELECT stamp,detail FROM project_transfers WHERE owner=? AND id=? AND expires>?',owner,id,Date.now());
  if(!row) missing();
  const item=JSON.parse(row.detail) as Transfer;
  if(expected&&row.stamp!==expected) stale();
  if(item.space&&!row.stamp.startsWith(projectStamp(db,owner,item.space)+'/'))
    throw new CarryError(409,'export_stale','The project changed. Prepare a new copy to review the current selection.');
  return {item,stamp:row.stamp};
}
function reserve(db:Database,owner:string,item:Transfer) {
  if(db.one('SELECT 1 FROM operations WHERE owner=? AND id=?',owner,item.id)||
    db.one('SELECT 1 FROM project_transfers WHERE owner=? AND id=?',owner,item.id))
    throw new CarryError(409,'transfer_exists','Check the list of transfers before starting another copy.');
  const {n}=db.one<{n:number}>('SELECT count(*) n FROM project_transfers WHERE owner=?',owner)!;
  if(n>=6) throw new CarryError(409,'transfer_limit','Remove a previous transfer before starting another. Up to six are kept for a day.');
  const stamp=(item.space?projectStamp(db,owner,item.space):'import')+'/'+randomUUID();
  db.run('INSERT INTO project_transfers(owner,id,space,expires,detail,stamp) VALUES(?,?,?,?,?,?)',
    owner,item.id,item.space??null,item.expires,JSON.stringify(item),stamp);
  return stamp;
}
function writePayload(db:Database,owner:string,item:Transfer,data:Buffer) {
  item.expires=expiry();
  item.proof=sha(randomUUID());
  db.run('UPDATE project_transfers SET detail=?,expires=?,payload=? WHERE owner=? AND id=?',
    JSON.stringify(item),item.expires,data,owner,item.id);
  db.run('DELETE FROM transfer_chunks WHERE owner=? AND transfer=?',owner,item.id);
  return item;
}
function list(db:Database,owner:string) {
  const items:Transfer[]=[];
  for(const row of db.all<Stored>('SELECT stamp,detail FROM project_transfers WHERE owner=? ORDER BY rowid DESC',owner)) {
    const item=JSON.parse(row.detail) as Transfer;
    if(item.space&&!row.stamp.startsWith(projectStamp(db,owner,item.space)+'/')) remove(db,owner,item.id);
    else items.push(item);
  }
  return items;
}
function start(db:Database,owner:string,c:Cmd<'start'>) {
  const parts=c.files.map(f=>({...f,path:safePath(f.path),received:0}));
  if(new Set(parts.map(f=>f.path.toLowerCase())).size!==parts.length)
    invalid('Choose each file once. Keep the folder names to distinguish files with the same name.');
  const bytes=parts.reduce((n,f)=>n+f.bytes,0);
  if(bytes>packageLimit) invalid('Choose up to 32 MB per import.');
  if(!(parts.length===1&&/\.zip$/i.test(parts[0].path))&&parts.some(f=>f.bytes>maxFileBytes))
    invalid('Each original can be up to 8 MB. Import an editable ZIP separately.');
  const item:Transfer={id:c.transfer,kind:'import',title:c.title,expires:expiry(),received:0,bytes,parts,conflict:c.conflict};
  reserve(db,owner,item);
  return item;
}
function upload(db:Database,owner:string,c:Cmd<'upload'>) {
  const {item}=lookup(db,owner,c.transfer);
  const part=item.parts?.[c.part];
  if(!part||item.proof) stale();
  const chunk=Buffer.from(c.data,'base64');
  if(!chunk.length||chunk.length!==Math.min(chunkBytes,part.bytes-c.offset)||chunk.toString('base64')!==c.data)
    invalid('The file changed or the upload is incomplete. Select the original again.');
  if(c.offset!==part.received) {
    const prior=db.one<{bytes:Uint8Array}>('SELECT bytes FROM transfer_chunks WHERE owner=? AND transfer=? AND part=? AND offset=?',
      owner,item.id,c.part,c.offset);
    if(!prior||!chunk.equals(prior.bytes)) stale();
    return item;
  }
  part.received+=chunk.length;
  item.received+=chunk.length;
  item.expires=expiry();
  db.run('INSERT INTO transfer_chunks(owner,transfer,part,offset,bytes) VALUES(?,?,?,?,?)',owner,item.id,c.part,c.offset,chunk);
  db.run('UPDATE project_transfers SET detail=?,expires=? WHERE owner=? AND id=?',JSON.stringify(item),item.expires,owner,item.id);
  return item;
}
function uploaded(db:Database,owner:string,item:Transfer) {
  if(!item.parts||item.received!==item.bytes)
    throw new CarryError(409,'incomplete','Resume the remaining upload before reviewing this project.');
  const files:Archive=new Map();
  for(const [i,part] of item.parts.entries()) {
    const parts=db.all<{bytes:Uint8Array}>('SELECT bytes FROM transfer_chunks WHERE owner=? AND transfer=? AND part=? ORDER BY offset',
      owner,item.id,i);
    const data=Buffer.concat(parts.map(p=>p.bytes));
    if(data.length!==part.bytes||sha(data)!==part.digest)
      invalid('A file did not match the original selection. Remove this transfer and select the original again.');
    files.set(part.path,data);
  }
  return files;
}
function uniqueTitle(db:Database,owner:string,original:string,conflict:Transfer['conflict']) {
  if(conflict==='keep') return original;
  const titles=new Set(db.all<{title:string}>('SELECT title FROM spaces WHERE owner=?',owner).map(r=>r.title.normalize().toLowerCase()));
  let title=original;
  for(let n=2;titles.has(title.normalize().toLowerCase());n++) {
    const suffix=' ('+n+')';
    title=original.slice(0,100-suffix.length).toWellFormed().trimEnd()+suffix;
  }
  return title;
}
function download(db:Database,owner:string,c:Cmd<'download'>):TransferReply {
  const {item}=lookup(db,owner,c.transfer);
  if(!item.space||item.proof!==c.proof||c.offset>=item.bytes) stale();
  const row=db.one<{chunk:Uint8Array}>('SELECT substr(payload,?,?) chunk FROM project_transfers WHERE owner=? AND id=?',
    c.offset+1,chunkBytes,owner,c.transfer)!;
  const offset=c.offset+row.chunk.length;
  return {data:Buffer.from(row.chunk).toString('base64'),offset,done:offset===item.bytes};
}

const preparing=new Set<string>();
export async function transfer(db:Database,mode:Identity,token:string,input:TransferRequest):Promise<TransferReply> {
  const {owner,command:c}=input;
  function authenticate() {
    if(authorize(db,token,mode).owner!==owner) throw new CarryError(403,'wrong_owner','Return to the original account to continue.');
  }
  db.atomic(()=>{authenticate();cleanupTransfers(db);});
  switch(c.kind) {
    case 'list':return db.atomic(()=>({transfers:list(db,owner)}));
    case 'start':return db.atomic(()=>({transfer:start(db,owner,c)}));
    case 'upload':return db.atomic(()=>({transfer:upload(db,owner,c)}));
    case 'discard':return db.atomic(()=>{remove(db,owner,c.transfer);return {done:true};});
    case 'download':return db.atomic(()=>download(db,owner,c));
  }
  const key=owner+'/'+c.transfer;
  if(preparing.has(key)||preparing.size>=2)
    throw new CarryError(409,'preparing_copy','Another copy is being prepared. Refresh in a moment. Your saved files are unchanged.');
  preparing.add(key);
  let reserved:string|undefined;
  try {
    const report=freshReport();
    if(c.kind==='preview') {
      const {item,stamp,files}=db.atomic(()=>{
        const state=lookup(db,owner,c.transfer);
        if(state.item.kind!=='import') missing();
        return {...state,files:state.item.proof?undefined:uploaded(db,owner,state.item)};
      });
      if(!files) return {transfer:item};
      const check=()=>{authenticate();lookup(db,owner,item.id,stamp);};
      const zip=files.size===1&&/\.zip$/i.test([...files.keys()][0]);
      const contents=zip?await unpack([...files.values()][0],check):files;
      const portable=zip&&contents.has('manifest.json');
      const bundle=await (portable?restorePackage:readFolder)(contents,item.title,report,check);
      if(!bundle.notes.length&&!bundle.originals.length&&!portable) invalid('Choose a document or a folder containing files.');
      item.report=totals(bundle,report);
      const data=serialize(bundle);
      if(data.length>80*1024*1024) invalid('Split this project into smaller parts before importing.');
      return db.atomic(()=>{
        check();
        const title=uniqueTitle(db,owner,item.title,item.conflict);
        if(title!==item.title) warning(report,'A project with this name already exists. The new project will be called '+title+'.');
        item.title=title;
        return {transfer:writePayload(db,owner,item,data)};
      });
    }
    const {item,stamp,bundle}=db.atomic(()=>{
      const {options}=c;
      const bundle=collectBundle(db,owner,options,report);
      const item:Transfer={id:c.transfer,kind:options.format,title:bundle.title,space:options.space,anchor:bundle.notes[0]?.id,
        bytes:0,received:0,expires:expiry(),options};
      reserved=reserve(db,owner,item);
      return {item,stamp:reserved,bundle};
    });
    const check=()=>{authenticate();lookup(db,owner,item.id,stamp);};
    const output=item.kind==='editable'?editablePackage(bundle,report):await submission(bundle,report,check);
    if(!output.length||output.length>packageLimit) invalid('The finished file exceeds 32 MB. Try exporting a single note.');
    return db.atomic(()=>{
      check();
      item.name=cleanName(item.title)+(c.options.annotations?' (annotated)':'')+(item.kind==='pdf'?'.pdf':'.zip');
      item.report=report;
      item.bytes=item.received=output.length;
      item.digest=sha(output);
      return {transfer:writePayload(db,owner,item,output)};
    });
  } catch(error) {
    if(reserved) db.run('DELETE FROM project_transfers WHERE owner=? AND id=? AND stamp=?',owner,c.transfer,reserved);
    if(error instanceof ZodError) invalid('This copy includes a value that cannot be restored. Review the original files.');
    throw error;
  } finally {preparing.delete(key);}
}

type SaveNote=(n:Pick<Note,'id'|'space'|'title'|'blocks'|'pages'>,base:number)=>Receipt;
export function applyImport(db:Database,req:ImportRequest,seq:number,info:Receipt,addSpace:(id:string,title:string)=>void,commit:SaveNote) {
  const {owner,operation,transfer:id}=req;
  const {item}=lookup(db,owner,id);
  if(operation!==id||item.kind!=='import'||item.proof!==req.proof) stale();
  // Only service-created, validated models reach this column. Raw upload
  // chunks and all user-supplied ZIP contents pass through the parsers first.
  const record=db.one<{payload:Uint8Array}>('SELECT payload FROM project_transfers WHERE owner=? AND id=?',owner,id)!;
  let bundle:Bundle;
  try {bundle=deserialize(record.payload);}
  catch {invalid('This preview has expired. Import the original files again.');}
  const space=randomUUID();
  const title=uniqueTitle(db,owner,item.title,item.conflict);
  if(title!==item.title) throw new CarryError(409,'duplicate_title','The project name was taken after review. Remove this preview and import again with a new name.');
  addSpace(space,title);
  const p=project(db,owner,space);
  p.details=bundle.organization;
  saveProject(db,owner,p,seq);
  for(const o of bundle.originals) {
    const saved=saveOriginal(db,{owner,space,file:o.file},o.value,seq,o.capturedAt);
    if(saved.revision!==o.revision) stale();
  }
  for(const n of bundle.notes) for(const [base,v] of n.versions.entries())
    commit({id:n.id,space,title:v.title,blocks:v.blocks,pages:v.pages},base);
  remove(db,owner,id);
  return {...info,space};
}
