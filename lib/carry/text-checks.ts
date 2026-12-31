import { randomUUID } from 'node:crypto';
import { firstText, type CheckMode, type Mutation, type Note, type Worker, type WorkerJob } from './contract.ts';
import type { Database } from './database.ts';
import type { Session } from './identity.ts';
import { CarryError, missing, stale } from './problem.ts';

type Check = Extract<Mutation,{action:'countText'}>;
type JobRow = Pick<WorkerJob,'note'|'operation'|'revision'|'state'> & {
  saved:number; mode:CheckMode|null; running:number; words:number|null; characters:number|null;
};

// All changes here run inside the caller's transaction. No provider operation
// can be started from the account endpoint.
export function allowedChecks(db:Database,owner:string) {
  return db.one<{mode:CheckMode}>(`SELECT mode FROM text_grants WHERE owner=? AND expires>?
    AND NOT EXISTS(SELECT 1 FROM workers WHERE owner=? AND status='retired')`,owner,Date.now(),owner)?.mode;
}
export function acceptedText(db:Database,owner:string,note:string,revision:number) {
  const row=db.one<{content:string}>(`SELECT v.content FROM notes n JOIN versions v
    ON v.owner=n.owner AND v.note=n.id AND v.revision=n.revision
    WHERE n.owner=? AND n.id=? AND n.revision=? AND n.deleted=0`,owner,note,revision);
  if(!row) missing();
  const text=firstText(JSON.parse(row.content) as Note);
  if(!text.trim()) throw new CarryError(400,'empty','Save some typed text before requesting a count.');
  return text;
}
export function queueCount(db:Database,client:Session,change:Check) {
  const {owner,device}=client;
  if(allowedChecks(db,owner)!==change.mode)
    throw new CarryError(403,'check_disabled','Text checks are unavailable. You can still save and download notes.');
  acceptedText(db,owner,change.note,change.base);
  if(db.one(`SELECT 1 FROM worker_jobs j JOIN text_checks c USING(owner,operation)
      WHERE j.owner=? AND (j.state='waiting' OR
        (j.note=? AND j.revision=? AND j.state='done' AND c.mode=?))`,
      owner,change.note,change.base,change.mode))
    throw new CarryError(409,'check_exists','Check your recent jobs before requesting another count.');
  if(db.one('SELECT 1 FROM worker_jobs WHERE owner=? AND operation=?',owner,change.operation)) stale();
  db.run("INSERT INTO worker_jobs(owner,operation,note,revision,state) VALUES(?,?,?,?,'waiting')",
    owner,change.operation,change.note,change.base);
  db.run('INSERT INTO text_checks(owner,operation,device,mode,ticket) VALUES(?,?,?,?,?)',
    owner,change.operation,device,change.mode,randomUUID());
}
export function cancelCount(db:Database,owner:string,operation:string) {
  const result=db.run(`UPDATE worker_jobs SET state='cancelled' WHERE owner=? AND operation=? AND state='waiting'
    AND EXISTS(SELECT 1 FROM text_checks WHERE owner=? AND operation=?)`,owner,operation,owner,operation);
  if(!result.changes) stale();
}

export function reconcileCounts(db:Database,owner:string) {
  const now=Date.now();
  const expired=db.run('UPDATE text_grants SET expires=0 WHERE owner=? AND expires>0 AND expires<=?',owner,now);
  // Revoking the requesting device (including sign-out), editing the note or
  // withdrawing a grant must also invalidate any result still in transit.
  const cancelled=db.run(`UPDATE worker_jobs AS j SET state='cancelled' WHERE j.owner=? AND j.state='waiting'
    AND j.operation IN (SELECT operation FROM text_checks WHERE owner=j.owner)
    AND NOT EXISTS(
      SELECT 1 FROM text_checks c JOIN text_grants g ON g.owner=c.owner AND g.mode=c.mode AND g.expires>0
      JOIN devices d ON d.owner=c.owner AND d.id=c.device AND d.expires>?
      JOIN notes n ON n.owner=c.owner AND n.id=j.note AND n.deleted=0 AND n.revision=j.revision
      WHERE c.owner=j.owner AND c.operation=j.operation
    )`,owner,now);
  const released=db.run(`UPDATE text_checks SET lease=NULL,until_ms=NULL WHERE owner=? AND lease IS NOT NULL
    AND (until_ms<=? OR operation IN (SELECT operation FROM worker_jobs WHERE owner=? AND state!='waiting'))`,
    owner,now,owner);
  if(expired.changes || cancelled.changes || released.changes) db.bump(owner);
}

export function workerSummary(db:Database,owner:string):Worker {
  const assignment=db.one<{status:Worker['status'];checked:number|null}>(
    'SELECT status,checked FROM workers WHERE owner=?',owner);
  const checks=allowedChecks(db,owner);
  const worker:Worker={status:assignment?.status ?? (checks?'waiting':'disabled')};
  if(checks) worker.checks=checks;
  if(assignment?.checked!=null) worker.checkedAt=assignment.checked;
  // Only return counts and the status of accessible revisions. Never expose
  // worker addresses, checkpoints, tickets, device grants or execution leases.
  const jobs=db.all<JobRow>(`SELECT j.operation,j.note,j.revision,
    CASE WHEN j.state='waiting' AND j.revision!=n.revision THEN 'cancelled' ELSE j.state END AS state,
    j.checkpoint IS NOT NULL AS saved,c.mode,c.lease IS NOT NULL AS running,c.words,c.characters
    FROM worker_jobs j JOIN notes n ON n.owner=j.owner AND n.id=j.note
    LEFT JOIN text_checks c ON c.operation=j.operation AND c.owner=j.owner
    WHERE j.owner=? AND n.deleted=0 ORDER BY j.rowid DESC LIMIT 10`,owner);
  if(jobs.length) worker.jobs=jobs.map(({operation,note,revision,state,saved,mode,running,words,characters})=>{
    const job:WorkerJob={operation,note,revision,state,saved:!!saved};
    if(mode) job.check=mode;
    if(running && state==='waiting') job.running=true;
    if(state==='done' && words!==null && characters!==null) job.result={words,characters};
    return job;
  });
  return worker;
}
