import {randomUUID} from 'node:crypto';
import type {Database} from './database.ts';
import type {RemovalReceipt,RemovalStep} from './settings.ts';
import {CarryError} from './problem.ts';

const day=86_400_000;
type Step=RemovalStep&{location:string|null};
type Followup={proof:string;owner_marker:string;worker:string|null;provider:string|null;requested:number};
type OperatorPart='workers'|'backups';

function has(db:Database,table:string){
  return !!db.one("SELECT 1 FROM sqlite_master WHERE type='table' AND name=?",table);
}

export function beginCleanup(db:Database,proof:string,receipt:RemovalReceipt,index:string|null){
  const now=receipt.removedAt;
  const step=(part:RemovalStep['part'],days:number,location?:string|null)=>{
    db.run('INSERT INTO removal_steps(proof,part,state,updated,review_by,location) VALUES(?,?,?,?,?,?)',
      proof,part,days?'waiting':'removed',now,now+day*days,location??null);
  };
  step('workspace',0);
  if(receipt.providerReview)step('provider',1);
  if(receipt.workerReview)step('workers',7);
  if(index)step('index',7,index);
  const series=has(db,'carry_recovery')?db.one<{series:string}>('SELECT series FROM carry_recovery WHERE singleton=1')?.series:null;
  step('backups',30,series);
}

function change(db:Database,proof:string,part:RemovalStep['part'],state:RemovalStep['state'],evidence:string|null=null) {
  db.run('UPDATE removal_steps SET state=?,updated=?,claim=NULL,evidence=?,location=NULL WHERE proof=? AND part=?',
    state,Date.now(),evidence,proof,part);
  if(part==='provider' && (state==='removed'||state==='retained'))
    db.run('UPDATE removal_followup SET provider=NULL WHERE proof=?',proof);
  if(part==='workers'&&state==='removed')db.run('UPDATE removal_followup SET worker=NULL WHERE proof=?',proof);
}

// A new enrollment must never let an outstanding deletion target its identity.
// Serialize this decision with the claim before issuing any new session.
export function reusingIdentity(db:Database,subject:string){
  for(const {proof} of db.all<{proof:string}>('SELECT proof FROM removal_followup WHERE provider=?',subject)){
    const action=db.one<{state:string}>("SELECT state FROM removal_steps WHERE proof=? AND part='provider'",proof);
    if(action?.state==='running')throw new CarryError(409,'removing','Finishing a previous account request. Try again shortly.');
    if(action)change(db,proof,'provider','retained');
  }
}

export function receiptFor(db:Database,proof:string):RemovalReceipt|undefined {
  const row=db.one<{detail:string}>('SELECT detail FROM removal_receipts WHERE proof=? AND expires>?',proof,Date.now());
  if(!row)return;
  const receipt=JSON.parse(row.detail) as RemovalReceipt;
  const index=db.one<{location:string}>("SELECT location FROM removal_steps WHERE proof=? AND part='index' AND state='waiting'",proof);
  if(index?.location&&!db.one('SELECT 1 FROM memory_vectors WHERE namespace=?',index.location))
    change(db,proof,'index','removed');
  const steps=db.all<RemovalStep>('SELECT part,state,updated,review_by AS reviewBy FROM removal_steps WHERE proof=? ORDER BY review_by,part',proof)
    .map(row=>({...row}));
  if(!steps.length)return receipt;
  const pending=(part:RemovalStep['part'])=>steps.some(s=>s.part===part&&!['removed','retained'].includes(s.state));
  return {...receipt,steps,workerReview:pending('workers'),providerReview:pending('provider'),backupReview:pending('backups')};
}

// Only an operator or the confirmed removal transaction can start this.
// The provider ID comes from the verified workspace. No email matching.
export async function finishIdentity(db:Database,proof:string,remove:(subject:string)=>Promise<void>){
  const claim=randomUUID();
  const subject=db.atomic(()=>{
    const row=db.one<Followup>('SELECT * FROM removal_followup WHERE proof=?',proof);
    if(!row?.provider)return;
    if(db.one("SELECT 1 FROM owners WHERE subject=? AND identity='workos'",row.provider)) {
      change(db,proof,'provider','retained');
      return;
    }
    const result=db.run(`UPDATE removal_steps SET state='running',updated=?,claim=? WHERE proof=? AND part='provider'
      AND (state IN ('waiting','retry') OR (state='running' AND updated<?))`,Date.now(),claim,proof,Date.now()-10*60_000);
    return result.changes===1 ? row.provider:undefined;
  });
  if(!subject)return false;
  let done=false;
  try {
    await remove(subject);
    done=true;
  } catch {
    // An interrupted request stays visible. Retry verifies the same subject.
  }
  return db.atomic(()=>{
    if(!db.one("SELECT 1 FROM removal_steps WHERE proof=? AND part='provider' AND claim=?",proof,claim))return false;
    change(db,proof,'provider',done?'removed':'retry');
    return done;
  });
}

// This is an operator attestation after separate storage verification. An
// elapsed target date is never evidence that a copy has disappeared.
export function attestCleanup(db:Database,proof:string,part:OperatorPart,evidence:string) {
  if(!/^[a-f0-9]{64}$/.test(evidence))throw Error('Supply the digest of a verified destruction record.');
  return db.atomic(()=>{
    const row=db.one<Followup>('SELECT * FROM removal_followup WHERE proof=?',proof);
    const item=db.one<Step>('SELECT state,location FROM removal_steps WHERE proof=? AND part=?',proof,part);
    if(!row||!item||item.state==='removed')return false;
    if(part==='workers'){
      const names=JSON.parse(row.worker||'[]') as string[];
      if(!names.length)throw Error('No confirmed worker inventory.');
      if(has(db,'worker_allocations')&&names.some(name=>db.one(
        'SELECT 1 FROM worker_allocations WHERE name=? AND released IS NULL',name)))
        throw Error('Reconcile the outstanding worker allocations first.');
    }else if(part==='backups'){
      if(item.location&&(!has(db,'carry_recovery')||db.one('SELECT 1 FROM carry_recovery WHERE series=?',item.location)))
        throw Error('Rotate and retire the older recovery series first.');
    }else throw Error('Unknown storage category.');
    change(db,proof,part,'removed',evidence);
    return true;
  });
}

export function sweepRemovals(db:Database,now:number){
  if(has(db,'worker_allocations')) {
    db.run(`DELETE FROM worker_allocations WHERE released IS NOT NULL AND through_ms<=?
      AND owner IN (SELECT id FROM owners WHERE identity='retired')`,now);
    db.run(`DELETE FROM owners WHERE identity='retired' AND NOT EXISTS
      (SELECT 1 FROM worker_allocations WHERE worker_allocations.owner=owners.id)`);
  }
  // Connector cleanup can finish after the last status check, including
  // after the public receipt expires. Drop the opaque namespace then too.
  if(has(db,'memory_vectors'))db.run(`UPDATE removal_steps SET state='removed',updated=?,location=NULL
    WHERE part='index' AND state='waiting' AND location IS NOT NULL
    AND NOT EXISTS(SELECT 1 FROM memory_vectors v WHERE v.namespace=removal_steps.location)`,now);
  db.run('DELETE FROM removal_devices WHERE expires<=?',now);
  db.run('DELETE FROM removal_receipts WHERE expires<=?',now);
  db.run(`DELETE FROM removal_followup WHERE requested<=? AND provider IS NULL AND worker IS NULL
    AND EXISTS(SELECT 1 FROM removal_steps WHERE removal_steps.proof=removal_followup.proof)
    AND NOT EXISTS(SELECT 1 FROM removal_steps WHERE removal_steps.proof=removal_followup.proof AND state NOT IN ('removed','retained'))`,now-90*day);
}
