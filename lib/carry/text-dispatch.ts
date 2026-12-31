import {remoteAllowed,remoteWindow} from './resource-limits.ts';
import { randomUUID } from 'node:crypto';
import type { CheckMode, TextCount } from './contract.ts';
import type { Database } from './database.ts';
import type { Binding } from './personal-worker.ts';
import { missing, stale } from './problem.ts';
import { acceptedText, allowedChecks, reconcileCounts } from './text-checks.ts';

// Private ledger commands. A grant only makes the action available. It
// doesn't allocate a Sprite or permit sending a note without a user request.
export function grantChecks(db:Database,owner:string,mode:CheckMode,expires:number) {
  db.atomic(()=>{
    if(!Number.isSafeInteger(expires) || expires<=Date.now()) stale();
    if(!db.one('SELECT 1 FROM owners WHERE id=?',owner)) missing();
    reconcileCounts(db,owner);
    const prior=db.one<{mode:CheckMode}>('SELECT mode FROM text_grants WHERE owner=?',owner);
    // An expired permission can be explicitly renewed, but never switch a
    // simulated assignment onto a live provider or reopen a retired binding.
    if(prior && prior.mode!==mode) stale();
    const worker=db.one<{status:string}>('SELECT status FROM workers WHERE owner=?',owner);
    if(worker && (!prior || worker.status==='retired')) stale();
    db.run(`INSERT INTO text_grants(owner,mode,expires) VALUES(?,?,?)
      ON CONFLICT(owner) DO UPDATE SET expires=excluded.expires`,owner,mode,expires);
    db.bump(owner);
  });
}

export function withdrawChecks(db:Database,owner:string) {
  db.atomic(()=>{
    if(db.run('UPDATE text_grants SET expires=0 WHERE owner=? AND expires>0',owner).changes) db.bump(owner);
    reconcileCounts(db,owner);
  });
}

type Waiting={operation:string; note:string; revision:number; ticket:string; lease:string|null; until_ms:number|null};
type Scope=Binding & {owner:string; mode:CheckMode; until:number};
export type Execution={ticket:string; lease:string; until:number};
export type PendingText=Execution & {text:string};

function eligible(db:Database,scope:Scope) {
  const {owner,name,binding,mode}=scope;
  reconcileCounts(db,owner);
  if(!remoteAllowed('worker') || scope.until<=Date.now() || allowedChecks(db,owner)!==mode) return;
  const row=db.one<{through_ms:number;expires:number}>(`SELECT a.through_ms,g.expires FROM workers w
    JOIN worker_allocations a USING(owner,name,binding) JOIN text_grants g USING(owner)
    WHERE w.owner=? AND w.name=? AND w.binding=? AND w.status='ready'
    AND a.retired IS NULL AND a.released IS NULL AND a.through_ms>?`,owner,name,binding,Date.now());
  if(!row) return;
  const job=db.one<Waiting>(`SELECT j.operation,j.note,j.revision,c.ticket,c.lease,c.until_ms
    FROM worker_jobs j JOIN text_checks c USING(owner,operation)
    WHERE j.owner=? AND c.mode=? AND j.state='waiting' ORDER BY j.rowid LIMIT 1`,owner,mode);
  if(job) return {job,until:Math.min(scope.until,row.expires,row.through_ms)};
}

export function claimText(db:Database,scope:Scope):PendingText|undefined {
  return db.atomic(()=>{
    const ready=eligible(db,scope);
    if(!ready || ready.job.lease) return;
    const {owner}=scope;
    const {note,revision,operation,ticket}=ready.job;
    const text=acceptedText(db,owner,note,revision);
    const lease=randomUUID(),until=Math.min(ready.until,remoteWindow().until??ready.until,Date.now()+90_000);
    if(until<=Date.now()) return;
    db.run('UPDATE text_checks SET lease=?,until_ms=? WHERE owner=? AND operation=?',lease,until,owner,operation);
    db.bump(owner);
    return {ticket,lease,until,text};
  });
}

// An interrupted run releases its lease. A retry keeps the opaque ticket,
// so the same worker can return a completed count after a lost response.
export function finishText(db:Database,scope:Scope,run:Execution,result?:TextCount) {
  return db.atomic(()=>{
    const ready=eligible(db,scope);
    if(!ready || ready.until<=Date.now()) return false;
    const {owner}=scope;
    const {operation,note,revision,ticket,lease,until_ms}=ready.job;
    if(!lease || lease!==run.lease || ticket!==run.ticket || until_ms!==run.until || run.until<=Date.now()) return false;
    if(result) {
      const max=acceptedText(db,owner,note,revision).length;
      if(!Number.isSafeInteger(result.words) || !Number.isSafeInteger(result.characters) ||
         result.characters<1 || result.characters>max || result.words<0 || result.words>result.characters) stale();
      db.run("UPDATE worker_jobs SET state='done',checkpoint='count_v1' WHERE owner=? AND operation=?",owner,operation);
    }
    db.run(`UPDATE text_checks SET words=?,characters=?,lease=NULL,until_ms=NULL
      WHERE owner=? AND operation=?`,result?.words??null,result?.characters??null,owner,operation);
    db.run('UPDATE workers SET status=?, checked=coalesce(?,checked) WHERE owner=?',
      result?'ready':'unavailable',result?Date.now():null,owner);
    db.bump(owner);
    return true;
  });
}
