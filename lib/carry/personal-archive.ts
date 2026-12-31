import {randomUUID} from 'node:crypto';
import type {Database} from './database.ts';
import type {Session} from './identity.ts';
import type {AccountChange,AccountInfo,PersonalCopy,PersonalPart} from './settings.ts';
import {CarryError,missing,stale} from './problem.ts';
import {chunkBytes} from './transfer.ts';
import {pack,sha} from './archive.ts';
import {personalContent} from './personal-content.ts';

export type Selection=Extract<AccountChange,{kind:'personalCopy'}>;
export function availableForCopy(db:Database,owner:string){
  return db.all<{id:string;title:string;sequence:number}>(`SELECT s.id,s.title,s.sequence FROM spaces s
    LEFT JOIN project_settings p ON s.owner=p.owner AND s.id=p.space
    WHERE s.owner=? AND coalesce(p.state,'active')='active' ORDER BY s.title,s.id`,owner);
}

export function verifiedUntil(db:Database,device:string){
  const verified=db.one<{verified_at:number}>('SELECT verified_at FROM device_auth WHERE device=?',device)?.verified_at;
  return verified && verified<=Date.now()+30_000 ? verified+300_000:0;
}

// One transaction captures the reviewed owner revision. No scheduled job,
// connector request or downloadable bearer URL is involved.
export function makePersonalCopy(db:Database,client:Session,selection:Selection,account:AccountInfo):PersonalCopy {
  const {device,owner}=client;
  const created=Date.now();
  if(verifiedUntil(db,device)<=created)throw new CarryError(403,'verify','Sign in again to prepare a personal copy.');
  if(selection.owner!==owner||selection.revision!==account.revision)stale();
  const available=new Set(account.available?.map(p=>p.id));
  if(!selection.spaces.every(id=>available.has(id)))missing();
  const {files,summary,expires,inventory}=personalContent(db,client,selection,account,created);
  const payload=pack(files);
  if(Date.now()>=expires)stale();
  const id=randomUUID();
  db.run(`INSERT INTO personal_copies(device,owner,id,revision,expires,payload) VALUES(?,?,?,?,?,?)
    ON CONFLICT(device) DO UPDATE SET id=excluded.id,revision=excluded.revision,expires=excluded.expires,payload=excluded.payload`,
    device,owner,id,account.revision,expires,payload);
  return {id,created,expires,bytes:payload.length,digest:sha(payload),...summary,inventory};
}
export function copyPart(db:Database,client:Session,c:Extract<AccountChange,{kind:'copyBytes'}>):PersonalPart {
  const row=db.one<{chunk:Uint8Array;n:number}>(`SELECT substr(p.payload,?,?) chunk,length(p.payload) n
    FROM personal_copies p JOIN owners o ON p.owner=o.id AND p.revision=o.sequence
    WHERE p.owner=? AND p.device=? AND p.id=? AND p.expires>?`,c.offset+1,chunkBytes,client.owner,client.device,c.copy,Date.now());
  if(!row||!row.chunk.length)throw new CarryError(409,'copy_stale','This copy expired or the workspace changed. Check the selection and prepare a new copy.');
  const offset=c.offset+row.chunk.length;
  return {data:Buffer.from(row.chunk).toString('base64'),offset,done:offset===row.n};
}
export function discardCopy(db:Database,client:Session,id:string){
  db.run('DELETE FROM personal_copies WHERE owner=? AND device=? AND id=?',client.owner,client.device,id);
}
