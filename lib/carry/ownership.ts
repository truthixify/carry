import type { Database } from './database.ts';
import type { Session } from './identity.ts';
import { forgetCapture } from './capture-store.ts';
import { guardRetired, project, projectItems, saveProject, stopJobs } from './library-store.ts';
import { type Grant, planShare, restrictAccess } from './share-scope.ts';
import { CarryError, stale } from './problem.ts';

// The surrounding collaboration transaction rechecks the original plan. Copy
// parent rows first and retire the old IDs last. No provider/session rows cross
// accounts and any failure rolls back both workspaces.
export function takeOwnership(db:Database,client:Session,g:Grant,seq:number,formerSeq:number,at:number) {
  const {owner,space,recipient:next}=g;
  if(g.plan.scope.role!=='transfer'||client.owner!==next||g.state!=='invited') stale();
  const {plan,contact}=planShare(db,{...client,owner},g.plan.scope);
  if(plan.proof!==g.plan.proof||contact!==next)
    throw new CarryError(409,'transfer_changed','The project changed after the invitation. Ask its owner to review and send a fresh transfer.');
  const p=project(db,owner,space);
  const rows=projectItems(db,owner,space);
  const files=db.all<{id:string}>('SELECT id FROM source_files WHERE owner=? AND space=?',owner,space);
  const collision=()=>new CarryError(409,'transfer_id','A project or item already uses this identifier. Transfer a new independent copy instead.');
  guardRetired(db,next,'space',space);
  if(db.one('SELECT 1 FROM spaces WHERE owner=? AND id=?',next,space)) throw collision();
  for(const {note:n} of rows) {
    guardRetired(db,next,'note',n.id);
    if(db.one('SELECT 1 FROM notes WHERE owner=? AND id=?',next,n.id)) throw collision();
  }
  for(const f of files) if(db.one(`SELECT 1 FROM source_files WHERE owner=? AND id=?
    UNION SELECT 1 FROM retired WHERE owner=? AND kind='source' AND id=?`,next,f.id,next,f.id)) throw collision();
  const already=db.one<{bytes:number}>('SELECT coalesce(sum(length(original)),0) bytes FROM source_versions WHERE owner=?',next)!.bytes;
  if(already+plan.attachments.reduce((sum,m)=>sum+m.bytes,0)>256*1024*1024)
    throw new CarryError(413,'file_capacity','There is not enough room to receive these files. Ownership is unchanged.');
  restrictAccess(db,owner,space);
  p.position=db.one<{n:number}>('SELECT coalesce(max(position),0)+1 n FROM project_settings WHERE owner=?',next)!.n;
  p.at=at;
  db.run('INSERT INTO spaces VALUES(?,?,?,?)',next,space,p.title,seq);
  saveProject(db,next,p,seq);
  for(const {id} of files) {
    db.run(`INSERT INTO source_files(owner,id,space,revision,sequence,provider)
      SELECT ?,id,space,revision,?,'local' FROM source_files WHERE owner=? AND id=?`,next,seq,owner,id);
    db.run('UPDATE source_versions SET owner=? WHERE owner=? AND file=?',next,owner,id);
  }
  for(const {note:n} of rows) {
    const {id}=n;
    forgetCapture(db,owner,id);
    stopJobs(db,owner,id);
    db.run(`DELETE FROM text_checks WHERE owner=? AND operation IN
      (SELECT operation FROM worker_jobs WHERE owner=? AND note=?)`,owner,owner,id);
    db.run('DELETE FROM worker_jobs WHERE owner=? AND note=?',owner,id);
    db.run('INSERT INTO notes VALUES(?,?,?,?,?,0)',next,id,space,n.revision,seq);
    // Private proposals do not follow the accepted note to another person.
    if(db.mergeHistory)db.run('DELETE FROM merge_proposals WHERE owner=? AND note=?',owner,id);
    db.run('UPDATE versions SET owner=? WHERE owner=? AND note=?',next,owner,id);
    db.run('UPDATE feedback_threads SET owner=? WHERE owner=? AND note=?',next,owner,id);
    db.run('UPDATE contributions SET owner=? WHERE owner=? AND note=?',next,owner,id);
    db.run(`UPDATE evidence_claims SET owner=?,detail=json_remove(detail,'$.decision') WHERE owner=? AND note=?`,next,owner,id);
    db.run('DELETE FROM notes WHERE owner=? AND id=?',owner,id);
    db.run("INSERT INTO retired VALUES(?,'note',?,?)",owner,id,formerSeq);
  }
  for(const {id} of files) {
    db.run('DELETE FROM source_files WHERE owner=? AND id=?',owner,id);
    db.run("INSERT INTO retired VALUES(?,'source',?,?)",owner,id,formerSeq);
  }
  db.run('DELETE FROM project_settings WHERE owner=? AND space=?',owner,space);
  db.run('DELETE FROM decisions WHERE owner=? AND space=?',owner,space);
  db.run('DELETE FROM delivery_grants WHERE owner=? AND space=?',owner,space);
  db.run('DELETE FROM activity WHERE owner=? AND space=?',owner,space);
  db.run('DELETE FROM spaces WHERE owner=? AND id=?',owner,space);
  db.run("INSERT INTO retired VALUES(?,'space',?,?)",owner,space,formerSeq);
}
