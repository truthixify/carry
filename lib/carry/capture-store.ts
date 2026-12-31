import {storageLimits} from './resource-limits.ts';
import { createHash,randomUUID } from 'node:crypto';
import type { Database } from './database.ts';
import type { Note,Receipt } from './contract.ts';
import { type Clip,type ClipBody,type ClipRequest,type ClipView,type CaptureMeta,clipTitle } from './capture.ts';
import { type Session,authorize,type Identity } from './identity.ts';
import { decodeOriginal,inspectFile,validateFileSize,type Prepared } from './inspect.ts';
import { safeLink } from './document.ts';
import { fileBlock,fileKind } from './sources.ts';
import { saveOriginal } from './source-store.ts';
import { logActivity,project,requireActive } from './library-store.ts';
import { CarryError,missing,stale } from './problem.ts';

type Row={state:string;meta:string;body:string;original:Uint8Array|null;details:string|null;preview:Uint8Array|null;
  note:string|null;space:string|null};
type Write=(note:Pick<Note,'id'|'title'|'blocks'|'space'|'pages'>,base:number)=>Receipt;
function row(db:Database,owner:string,id:string) {
  return db.one<Row>('SELECT * FROM captures WHERE owner=? AND id=?',owner,id);
}
function getOriginal(body:ClipBody) {
  if(body.kind!=='file') return;
  const {name,bytes,data,sha256}=body.original;
  validateFileSize(bytes);
  const input=decodeOriginal(data);
  const digest=createHash('sha256').update(input).digest('hex');
  if(input.length!==bytes||sha256&&sha256!==digest)
    throw new CarryError(400,'interrupted','The file did not arrive intact. Try the same original again.');
  return {name,bytes,digest,input};
}
export async function prepareClip(db:Database,identity:Identity,token:string,input:ClipRequest) {
  const c=input.command;
  if(c.kind!=='capture'||c.body.kind!=='file') return;
  const previous=db.atomic(()=>{
    const client=authorize(db,token,identity);
    if(client.owner!==input.owner) missing();
    if(db.one('SELECT 1 FROM operations WHERE owner=? AND id=?',client.owner,input.operation)) return true;
    if(c.space) requireActive(db,input.owner,c.space);
    if(row(db,input.owner,input.clip)) stale();
    return false;
  });
  if(previous) return;
  const original=getOriginal(c.body)!;
  return inspectFile(original.name,original.input,c.body.original.charset);
}
export function captureList(db:Database,owner:string) {
  const rows=db.all<{meta:string;space:string|null;note:string|null}>(`SELECT c.meta,n.space,n.id note
    FROM captures c LEFT JOIN notes n ON c.owner=n.owner AND c.note=n.id
    LEFT JOIN project_settings p ON n.owner=p.owner AND n.space=p.space
    WHERE c.owner=? AND (c.state='unfiled' OR c.state='filed' AND n.deleted=0 AND coalesce(p.state,'active')='active')
    ORDER BY c.rowid DESC`,owner);
  return rows.map(r=>({...JSON.parse(r.meta),...r.note&&{space:r.space,note:r.note}} as CaptureMeta));
}
function clipBody(stored:Row) {
  const body=JSON.parse(stored.body) as ClipBody;
  if(body.kind==='file') body.original.data=Buffer.from(stored.original!).toString('base64');
  return body;
}
export function clipView(db:Database,owner:string,id:string):ClipView {
  const stored=row(db,owner,id);
  if(!stored||stored.state!=='unfiled') missing();
  return {meta:JSON.parse(stored.meta),body:clipBody(stored)};
}
function capture(db:Database,client:Session,id:string,c:Clip,now:number,prepared?:Prepared) {
  const {owner}=client;
  if(row(db,owner,id)) stale();
  if(c.space) requireActive(db,owner,c.space);
  if(c.body.kind==='link'&&!safeLink(c.body.url))
    throw new CarryError(400,'link','Use an HTTP or HTTPS link without account credentials.');
  const original=getOriginal(c.body);
  if(original&&(!prepared||prepared.name!==original.name||original.digest!==prepared.digest||
     !prepared.input.equals(original.input))) stale();
  const content=c.body.kind==='file'?{...c.body,original:{...c.body.original,data:undefined,sha256:original?.digest}}:c.body;
  const body=JSON.stringify(content);
  const size=db.one<{n:number;used:number}>(`SELECT count(*) n,
    coalesce(sum(length(CAST(body AS BLOB))+coalesce(length(original),0)),0) used
    FROM captures WHERE owner=? AND state='unfiled'`,owner)!;
  if(!c.space&&(size.n>=storageLimits.clips||size.used+Buffer.byteLength(body)+(original?.bytes??0)>storageLimits.inbox))
    throw new CarryError(413,'inbox_full','Your private inbox is full. File or delete a clip first. This capture can stay on the device.');
  const kind=prepared?.details.kind;
  const meta:CaptureMeta={id,kind:kind==='photo'||kind==='audio'?kind:c.body.kind,title:clipTitle(c),
    device:client.label,origin:c.origin,capturedAt:c.capturedAt,receivedAt:now,name:original?.name,bytes:original?.bytes};
  db.run(`INSERT INTO captures(owner,id,state,meta,body,original,details,preview)
    VALUES(?,?,'unfiled',?,?,?,?,?)`,owner,id,JSON.stringify(meta),body,original?.input??null,
    prepared?JSON.stringify(prepared.details):null,prepared?.thumbnail??null);
}
export function clipMutation(db:Database,client:Session,req:ClipRequest,seq:number,info:Receipt,commit:Write,prepared?:Prepared) {
  const {owner,command:c,clip}=req;
  if(c.kind==='capture') capture(db,client,clip,c,info.at,prepared);
  const item=row(db,owner,clip);
  if(!item) missing();
  if(c.kind==='delete') {
    if(item.state!=='unfiled') stale();
    db.run(`UPDATE captures SET state='deleted',meta=NULL,body=NULL,original=NULL,details=NULL,preview=NULL
      WHERE owner=? AND id=?`,owner,clip);
    return {...info,clip};
  }
  if(!c.space) {
    if(c.task) throw new CarryError(400,'destination','Choose a project for this task.');
    return {...info,clip};
  }
  const space=c.space;
  requireActive(db,owner,space);
  if(c.task) {
    const task=project(db,owner,space).details.tasks.find(t=>t.id===c.task);
    if(!task||task.note&&!db.one('SELECT 1 FROM notes WHERE owner=? AND space=? AND id=? AND deleted=0',owner,space,task.note))
      throw new CarryError(409,'destination','That task is unavailable. Choose a current task or keep the capture unfiled.');
  }
  if(item.state==='filed') {
    if(c.task!==(JSON.parse(item.meta) as CaptureMeta).task) stale();
    if(space!==item.space||!item.note||!db.one('SELECT 1 FROM notes WHERE owner=? AND id=? AND space=? AND deleted=0',
       owner,item.note,space)) stale();
    return {...info,clip,space,note:item.note,revision:1};
  }
  if(item.state!=='unfiled') stale();
  const body=clipBody(item),meta=JSON.parse(item.meta) as CaptureMeta;
  if(c.task) {
    meta.task=c.task;
    db.run('UPDATE captures SET meta=? WHERE owner=? AND id=?',JSON.stringify(meta),owner,clip);
  }
  const blocks:Note['blocks']=[{kind:'text',id:randomUUID(),text:body.text}];
  if(body.kind==='link') blocks.push({id:randomUUID(),kind:'link',url:body.url,text:meta.title||body.url});
  let file:string|undefined;
  if(body.kind==='file') {
    const raw=getOriginal(body)!;
    const ready:Prepared={name:raw.name,mime:fileKind(raw.name),input:raw.input,digest:raw.digest,
      details:JSON.parse(item.details!),thumbnail:item.preview?Buffer.from(item.preview):undefined};
    file=randomUUID();
    const source=saveOriginal(db,{owner,space,file},ready,seq,meta.capturedAt);
    blocks.push(fileBlock(source,randomUUID()));
  }
  const note=randomUUID();
  const result=commit({id:note,space,title:meta.title,blocks,pages:body.kind==='ink'?[body.sheet]:undefined},0);
  db.run(`UPDATE captures SET state='filed',note=?,space=?,body=NULL,original=NULL,details=NULL,preview=NULL
    WHERE owner=? AND id=?`,note,space,owner,clip);
  const receipt={...result,clip,space,file,...file&&{fileRevision:'1'}};
  logActivity(db,owner,space,receipt,client.label,'Filed a private capture');
  return receipt;
}
// Preserve the filed note when its task moves or goes away. A recycled task ID
// in either project must never acquire attachments from the previous task.
export function detachTaskClips(db:Database,owner:string,space:string,task:string) {
  db.run(`UPDATE captures SET meta=json_remove(meta,'$.task') WHERE owner=? AND space=?
    AND state='filed' AND json_extract(meta,'$.task')=?`,owner,space,task);
}
export function forgetCapture(db:Database,owner:string,note:string) {
  db.run(`UPDATE captures SET state='deleted',meta=NULL,space=NULL,note=NULL WHERE owner=? AND note=?`,owner,note);
}
