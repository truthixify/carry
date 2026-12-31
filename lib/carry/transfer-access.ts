import type { Database } from './database.ts';
import type { Transfer } from './transfer.ts';
import type { PortableCopy } from './box.ts';
import { sha } from './archive.ts';
import { CarryError,stale } from './problem.ts';

// Signing in on a second device bumps the account cursor. Only changes in
// this project (including withdrawal of a provider grant) invalidate its copy.
export function projectStamp(db:Database,owner:string,space:string) {
  const project=db.one(`SELECT o.generation,s.sequence,p.state FROM spaces s JOIN owners o ON o.id=s.owner
    LEFT JOIN project_settings p ON p.owner=s.owner AND p.space=s.id WHERE s.owner=? AND s.id=?`,owner,space);
  const notes=db.all('SELECT id,sequence,revision,deleted FROM notes WHERE owner=? AND space=? ORDER BY id',owner,space);
  const files=db.all('SELECT id,sequence,revision,access FROM source_files WHERE owner=? AND space=? ORDER BY id',owner,space);
  return sha(JSON.stringify({project,notes,files}));
}

export function reviewedExport(db:Database,owner:string,space:string,id:string) {
  const state=db.one<{detail:string;stamp:string}>(`SELECT detail,stamp FROM project_transfers
    WHERE owner=? AND id=? AND space=? AND expires>?`,owner,id,space,Date.now());
  if(!state||!state.stamp.startsWith(projectStamp(db,owner,space)+'/')) return;
  const item=JSON.parse(state.detail) as Transfer;
  if(item.kind==='import'||!item.name||!item.digest||!item.proof||!item.report||!item.options||!item.bytes) return;
  return {...item,kind:item.kind,name:item.name,digest:item.digest,proof:item.proof,report:item.report,options:item.options};
}

export function validCopy(db:Database,owner:string,space:string,copy:PortableCopy) {
  const item=reviewedExport(db,owner,space,copy.id);
  return !!item&&item.digest===copy.digest&&item.kind===copy.kind&&item.expires===copy.expires&&item.bytes===copy.bytes;
}

export function copyBytes(db:Database,owner:string,space:string,copy:PortableCopy) {
  if(!validCopy(db,owner,space,copy))
    throw new CarryError(409,'export_stale','The reviewed file is no longer available. Prepare a new copy before approving.');
  const row=db.one<{payload:Uint8Array}>('SELECT payload FROM project_transfers WHERE owner=? AND space=? AND id=?',
    owner,space,copy.id);
  if(!row||row.payload.byteLength!==copy.bytes||sha(row.payload)!==copy.digest) stale();
  return Buffer.from(row.payload);
}
