import {createHash} from 'node:crypto';
import type {Database} from './database.ts';
import type {Session} from './identity.ts';
import {fileVersion} from './source-store.ts';
import {requireActive} from './library-store.ts';
import type {FilePartRequest,FilePart,PackReport,PackStatus} from './offline.ts';
import {CarryError,missing,stale} from './problem.ts';

function requireDevice(client:Session,owner:string,device=client.device) {
  if(client.owner!==owner||device!==client.device||!['iPhone','iPad'].includes(client.label))
    throw new CarryError(403,'device','Use this signed-in device.');
}

// Read a bounded BLOB slice after every authorization and source check. No
// signed download URL or connector credential is issued to the device.
export function filePart(db:Database,client:Session,input:FilePartRequest):FilePart {
  const {owner,space,file,revision,offset,length}=input;
  requireDevice(client,owner);
  requireActive(db,owner,space);
  const meta=fileVersion(db,owner,space,file,revision);
  if(meta.digest!==input.digest||meta.bytes<offset+length)stale();
  const row=db.one<{bytes:Uint8Array}>(`SELECT substr(original,?,?) bytes FROM source_versions
      WHERE owner=? AND file=? AND revision=? AND length(original)=?`,offset+1,length,owner,file,revision,meta.bytes);
  if(!row||row.bytes.length!==length)missing();
  return {file,revision,offset,total:meta.bytes,hash:createHash('sha256').update(row.bytes).digest('hex'),data:Buffer.from(row.bytes).toString('base64')};
}

export function recordPack(db:Database,client:Session,input:PackReport):PackStatus {
  const {owner,space,device,note,revision,pack,sequence,state}=input;
  requireDevice(client,owner,device);
  const existing=db.one<{detail:string}>('SELECT detail FROM offline_packs WHERE device=? AND pack=? AND owner=?',device,pack,owner);
  const prior:PackStatus|undefined=existing&&JSON.parse(existing.detail);
  if(prior&&(prior.space!==space||prior.note!==note||prior.revision!==revision))stale();
  if(state!=='removed'){
    requireActive(db,owner,space);
    const current=db.one<{revision:number}>('SELECT revision FROM notes WHERE id=? AND space=? AND owner=? AND deleted=0',note,space,owner);
    if(!current)missing();
    if(state==='ready'&&current.revision!==revision)stale();
  }
  if(prior&&sequence<=prior.sequence) {
    if(sequence===prior.sequence&&state===prior.state)return prior;
    stale();
  }
  if(prior?.state==='removed')stale();
  const next:PackStatus={space,device,note,revision,pack,sequence,state,at:Date.now()};
  db.run(`INSERT INTO offline_packs(owner,device,pack,detail) VALUES(?,?,?,?)
    ON CONFLICT(device,pack) DO UPDATE SET detail=excluded.detail`,owner,device,pack,JSON.stringify(next));
  db.bump(owner);
  return next;
}
export function packStatus(db:Database,owner:string,active:Set<string>) {
  return db.all<{detail:string;current:number}>(`SELECT p.detail,n.revision AS current FROM offline_packs p
    JOIN devices d ON d.id=p.device AND d.owner=p.owner
    JOIN notes n ON n.owner=p.owner AND n.id=json_extract(p.detail,'$.note') AND n.space=json_extract(p.detail,'$.space')
    WHERE p.owner=? AND d.expires>? AND n.deleted=0 AND json_extract(p.detail,'$.state')!='removed'
    ORDER BY json_extract(p.detail,'$.at') DESC LIMIT 80`,owner,Date.now()).flatMap(row=>{
    const value:PackStatus=JSON.parse(row.detail);
    if(!active.has(value.space))return [];
    if(value.state==='ready'&&value.revision!==row.current)value.state='outdated';
    return [value];
  });
}
