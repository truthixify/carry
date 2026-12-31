import {remoteWindow} from './resource-limits.ts';
import { reconcilePreparations } from './preparation-store.ts';
import { randomUUID } from 'node:crypto';
import type { Database } from './database.ts';
import type { CheckMode, WorkerStatus } from './contract.ts';
import { allowedChecks, reconcileCounts } from './text-checks.ts';
import { CarryError, missing, stale } from './problem.ts';

export type Capacity = { slots:number; perWorkerCents:number; totalCents:number; until:number };
export type Binding = { name:string; binding:string };
type Assignment = Binding & { owner:string; status:WorkerStatus; lease:string|null; until_ms:number|null };
export type Contact = 'ready'|'sleeping'|'waking'|'capacity'|'unavailable';
export type Provisioner = (scope:Binding, ceiling:number)=>Promise<Contact>;

// This ledger belongs to the operator. The consumer account endpoint exposes
// only the status and last verified contact, never a Sprite name or credential.
function ensureLedger(db:Database) {
  db.db.exec(`
    CREATE TABLE IF NOT EXISTS worker_allocations(
      binding TEXT PRIMARY KEY, owner TEXT NOT NULL REFERENCES owners, name TEXT UNIQUE NOT NULL,
      amount INTEGER NOT NULL, reserved INTEGER NOT NULL, through_ms INTEGER NOT NULL,
      retired INTEGER, released INTEGER
    );
  `);
}

function current(db:Database,owner:string) {
  return db.one<Assignment>('SELECT * FROM workers WHERE owner=?',owner);
}
function fresh():Binding {
  return {name:'carry-'+randomUUID().replaceAll('-','').slice(0,22),binding:randomUUID()};
}
function active(limit:Capacity) {
  return Number.isSafeInteger(limit.slots) && limit.slots>0 &&
    Number.isSafeInteger(limit.perWorkerCents) && limit.perWorkerCents>0 && limit.perWorkerCents<=100_000_000 &&
    Number.isSafeInteger(limit.totalCents) && limit.totalCents>0 &&
    Number.isSafeInteger(limit.until) && limit.until>Date.now();
}

export function reserveWorker(db:Database,owner:string,limit:Capacity,mode?:CheckMode) {
  return db.atomic(()=>reserveInTransaction(db,owner,limit,mode));
}

export function reserveInTransaction(db:Database,owner:string,limit:Capacity,mode?:CheckMode) {
  ensureLedger(db);
  if(!db.one("SELECT 1 FROM owners WHERE id=? AND identity!='retired'",owner)) missing();
  if(mode) {
    reconcileCounts(db,owner);
    if(allowedChecks(db,owner)!==mode || !db.one(`SELECT 1 FROM worker_jobs j JOIN text_checks c USING(owner,operation)
      WHERE j.owner=? AND c.mode=? AND j.state='waiting' AND c.lease IS NULL`,owner,mode))
      return {status:'idle' as const};
  }
  const item=current(db,owner);
  const now=Date.now();
  if(item?.status==='retired') return {status:'retired' as const};
  if(item?.lease && (item.until_ms??0)>now) return {status:'provisioning' as const};
  const window=remoteWindow(now);
  if(window.state!=='available'||window.paused.includes('worker')||!active(limit)) {
    if(item && item.status!=='disabled') {
      db.run("UPDATE workers SET status='disabled',lease=NULL,until_ms=NULL WHERE owner=?",owner);
      db.bump(owner);
    }
    return {status:'disabled' as const};
  }
  const {name,binding}=item??fresh();
  const booked=db.one<{amount:number}>(
    'SELECT amount FROM worker_allocations WHERE binding=? AND owner=? AND name=? AND retired IS NULL',
    binding,owner,name);
  // Removal frees a slot. The old reservation can still represent spend
  // in this window, so it must not immediately replenish the budget.
  const used=db.one<{count:number;total:number}>(
    `SELECT count(*) FILTER (WHERE released IS NULL) AS count,coalesce(sum(amount),0) AS total
      FROM worker_allocations WHERE released IS NULL OR through_ms>?`,now)!;
  const room=used.count+(booked?0:1)<=limit.slots &&
    used.total+(booked?0:limit.perWorkerCents)<=limit.totalCents &&
    (!booked || booked.amount<=limit.perWorkerCents);
  const status=room?'provisioning' as const:'capacity' as const;
  const lease=room?randomUUID():null;
  if(room && !booked) {
    db.run('INSERT INTO worker_allocations(binding,owner,name,amount,reserved,through_ms) VALUES(?,?,?,?,?,?)',
      binding,owner,name,limit.perWorkerCents,now,limit.until);
  } else if(room && booked) {
    db.run('UPDATE worker_allocations SET through_ms=max(through_ms,?) WHERE binding=?',limit.until,binding);
  }
  db.run(`INSERT INTO workers(owner,name,binding,status,lease,until_ms) VALUES(?,?,?,?,?,?)
    ON CONFLICT(owner) DO UPDATE SET status=excluded.status,lease=excluded.lease,until_ms=excluded.until_ms`,
    owner,name,binding,status,lease,lease?now+90_000:null);
  db.bump(owner);
  return lease?{status,request:{name,binding,lease,ceiling:booked?.amount??limit.perWorkerCents}}:{status};
}

export async function reconcileWorker(db:Database,owner:string,limit:Capacity,contact:Provisioner):Promise<WorkerStatus> {
  const {request,status}=reserveWorker(db,owner,limit);
  if(!request) return status==='idle'?'disabled':status;
  const {name,binding,lease,ceiling}=request;
  let response:Contact;
  try {
    response=await contact({name,binding},ceiling);
  } catch { response='unavailable'; }
  return reportWorker(db,owner,limit,{binding,lease},response);
}

export function reportWorker(db:Database,owner:string,limit:Capacity,request:{binding:string;lease:string},response:Contact) {
  const {binding,lease}=request;
  return db.atomic(()=>{
    if(!active(limit)) response='unavailable';
    const verified=['ready','sleeping','waking'].includes(response);
    const result=db.run(`UPDATE workers SET status=?,lease=NULL,until_ms=NULL,checked=coalesce(?,checked)
      WHERE owner=? AND binding=? AND lease=? AND until_ms>?`,
      response,verified?Date.now():null,owner,binding,lease,Date.now());
    if(!result.changes) return current(db,owner)?.status??'disabled';
    db.bump(owner);
    return response;
  });
}

// Retiring a binding cuts off accepted work immediately. Its allocation still
// counts against the budget until the operator confirms provider removal.
export function retireWorker(db:Database,owner:string,replace=false) {
  ensureLedger(db);
  return db.atomic(()=>{
    const old=current(db,owner);
    if(!old || old.status==='retired') stale();
    const next=replace?fresh():old;
    db.run('UPDATE worker_allocations SET retired=? WHERE owner=? AND binding=?',Date.now(),owner,old.binding);
    db.run(`UPDATE workers SET name=?,binding=?,status=?,checked=NULL,lease=NULL,until_ms=NULL WHERE owner=?`,
      next.name,next.binding,replace?'waiting':'retired',owner);
    db.run('UPDATE text_checks SET lease=NULL,until_ms=NULL WHERE owner=?',owner);
    if(!replace) {
      db.run("UPDATE worker_jobs SET state='cancelled' WHERE owner=? AND state='waiting'",owner);
      db.run('DELETE FROM text_grants WHERE owner=?',owner);
      db.run('UPDATE preparation_policy SET enabled=0,mode=NULL,until_ms=NULL,ceiling=NULL,version=version+1 WHERE owner=?',owner);
    }
    reconcilePreparations(db,owner);
    db.bump(owner);
    return {name:old.name,binding:old.binding};
  });
}

export function confirmRemoval(db:Database,owner:string,retired:Binding) {
  ensureLedger(db);
  const result=db.run(`UPDATE worker_allocations SET released=? WHERE owner=? AND binding=? AND name=?
    AND retired IS NOT NULL AND released IS NULL`,Date.now(),owner,retired.binding,retired.name);
  if(!result.changes) stale();
}

type Job = { operation:string; note:string; revision:number };
type Checkpoint = Job & { state:'waiting'|'cancelled'|'done';checkpoint:string|null };
function revisionExists(db:Database,owner:string,job:Job) {
  return !!db.one('SELECT 1 FROM notes WHERE owner=? AND id=? AND revision=? AND deleted=0',
    owner,job.note,job.revision);
}
export function queueJob(db:Database,owner:string,job:Job) {
  ensureLedger(db);
  return db.atomic(()=>{
    const prior=db.one<Checkpoint>('SELECT * FROM worker_jobs WHERE owner=? AND operation=?',owner,job.operation);
    if(prior) {
      if(prior.note!==job.note || prior.revision!==job.revision) stale();
      return prior.state;
    }
    if(!revisionExists(db,owner,job)) missing();
    if(current(db,owner)?.status==='retired') stale();
    db.run("INSERT INTO worker_jobs(owner,operation,note,revision,state) VALUES(?,?,?,?,'waiting')",
      owner,job.operation,job.note,job.revision);
    db.bump(owner);
    return 'waiting';
  });
}

export function checkpoint(db:Database,owner:string,binding:string,operation:string,progress?:string,done=false) {
  const result=db.atomic(()=>{
    const scope=current(db,owner);
    if(scope?.binding!==binding || scope.status!=='ready' ||
       !db.one(`SELECT 1 FROM worker_allocations WHERE binding=? AND owner=?
            AND retired IS NULL AND released IS NULL AND through_ms>?`,binding,owner,Date.now()))
      throw new CarryError(403,'worker_inactive','This worker is no longer active.');
    const job=db.one<Checkpoint>(`SELECT note,operation,revision,state,checkpoint FROM worker_jobs
      WHERE owner=? AND operation=?`,owner,operation);
    if(!job) missing();
    // Text checks require a live execution lease and an explicit result.
    if(db.one('SELECT 1 FROM text_checks WHERE owner=? AND operation=?',owner,operation)) stale();
    if(job.state!=='waiting' || !revisionExists(db,owner,job)) {
      if(job.state==='waiting') {
        db.run("UPDATE worker_jobs SET state='cancelled' WHERE owner=? AND operation=?",owner,operation);
        db.bump(owner);
      }
      return undefined;
    }
    if(done && !progress) throw new CarryError(400,'invalid','Missing final checkpoint.');
    if(progress!==undefined) {
      if(!/^[A-Za-z0-9_-]{1,128}$/.test(progress)) throw new CarryError(400,'invalid','Invalid checkpoint.');
      db.run('UPDATE worker_jobs SET checkpoint=?,state=? WHERE owner=? AND operation=?',
        progress,done?'done':'waiting',owner,operation);
      if (done || progress!==job.checkpoint) db.bump(owner);
    }
    return job;
  });
  if(!result) stale();
  return result;
}
