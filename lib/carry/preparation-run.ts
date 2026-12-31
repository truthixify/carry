import {remoteWindow,remoteAllowed} from './resource-limits.ts';
import { randomUUID } from 'node:crypto';
import { z } from 'zod';
import type { CheckMode } from './contract.ts';
import type { Database } from './database.ts';
import { boxProvider,BoxUnavailable,checkSize,type BoxAdapter,type RemoteItem,type BoxProvider } from './box-adapter.ts';
import {configuredWorkspaceGrant,workspaceGrant} from './workspace-sprite.ts';
import {selectedPolicy,boxPolicies} from './box-bindings.ts';
import {inspectFile} from './inspect.ts';
import type {BoxLink} from './box.ts';
import {applyBoxReading,holdBox} from './box-store.ts';
import { readBrief,type Brief } from './brief.ts';
import { logActivity } from './library-store.ts';
import { canonical } from './document.ts';
import { reserveInTransaction,type Capacity } from './personal-worker.ts';
import {eligibleBrief,type Attempt} from './preparation.ts';
import { preparationLink as connection,fetchJob,saveJob,stopJob,reconcilePreparations,type Stored } from './preparation-store.ts';
import type { SourceDetails } from './sources.ts';

const id=z.uuid();
const number=z.int().nonnegative();
export const meterSchema=z.strictObject({start:z.number().nonnegative().optional(),end:z.number().nonnegative().optional()});
export const leaseSchema=z.strictObject({owner:id,job:id,key:id,binding:id,attempt:id});
export const workSchema=z.strictObject({
  ticket:id,attempt:id,until:number,brief:z.strictObject({
    lines:z.array(z.string()),outcome:z.string().max(160),minutes:number,today:z.string(),partial:z.boolean(),
  }).optional(),
});
export const responseSchema=z.strictObject({
  ticket:id,attempt:id,cpuMs:number,elapsedMs:number,markerBytes:number.max(200),markerFound:z.boolean(),
  reading:z.strictObject({part:number,start:number,end:number,deadline:z.string().max(10).optional(),
    caution:z.string().max(300).optional(),reason:z.string().max(300),
    steps:z.array(z.strictObject({minutes:number,instruction:z.string().max(450)})).length(3),
  }).optional(),
});
export type Run=z.infer<typeof leaseSchema>;
export type Work=z.infer<typeof workSchema>;
type Result=z.infer<typeof responseSchema>;
const leaseMs=75_000;
const providerStop='The worker is unavailable. Retry when it is reachable.';
const quotaStop='The resource limit was reached. Check capacity before retrying.';
const size=(value:unknown)=>Buffer.byteLength(JSON.stringify(value));
const today=(zone:string)=>new Intl.DateTimeFormat('sv-SE',{timeZone:zone,year:'numeric',month:'2-digit',day:'2-digit'}).format();

// One explicit request on the account Sprite. A suspended Sprite is
// dispatched again on wake. No personal reservation or separate VM exists.
export async function dispatchWorkspaceSession(db:Database,owner:string,job?:string,provider:BoxProvider=boxProvider) {
  const grant=workspaceGrant(owner);
  if(!grant)return 'disabled';
  const run=db.atomic(()=>{
    reconcilePreparations(db,owner);
    const next=job??db.one<{id:string}>(`SELECT id FROM preparations WHERE owner=? AND state='waiting' AND due<=?
      AND json_extract(detail,'$.mode')='workspace' ORDER BY due,rowid LIMIT 1`,owner,Date.now())?.id;
    const j=next&&fetchJob(db,owner,next);
    const now=Date.now();
    if(!j||j.state!=='waiting'||j.mode!=='workspace'||!j.next||j.next>now||
       j.internal.workspaceBinding!==grant.binding||j.ceilingCents!==grant.ceilingCents)return;
    const cutoff=Math.min(grant.until,j.expires,remoteWindow(now).until??grant.until,now+leaseMs);
    if(cutoff<=now)return;
    const a:Attempt={id:randomUUID(),started:now,state:'running',reads:0,inputBytes:0,outputBytes:0,
      storageBytes:0,renewals:0,ceilingCents:j.ceilingCents};
    const run:Run={owner,job:j.id,key:randomUUID(),binding:grant.binding,attempt:a.id};
    j.attempts.push(a);
    j.internal.lease={key:run.key,binding:grant.binding,cutoff,until:cutoff};
    j.state='running';
    j.progress='Preparing on the workspace Sprite.';
    delete j.next;
    saveJob(db,owner,j);
    return run;
  });
  if(!run)return 'idle';
  try {
    const work=await loadWork(db,run,provider);
    if(!work)return 'stopped';
    const start=performance.now(),cpu=process.cpuUsage();
    // Only plain brief fields reach the deterministic reader. It does not
    // receive a database, device session, connector or service credentials.
    const reading=work.brief?readBrief(work.brief):undefined;
    const usage=process.cpuUsage(cpu);
    const result=responseSchema.parse({ticket:work.ticket,attempt:work.attempt,
      markerFound:!work.brief,markerBytes:0,cpuMs:Math.ceil((usage.user+usage.system)/1000),
      elapsedMs:Math.ceil(performance.now()-start),reading});
    if(!recordWork(db,run,result)||!publishWork(db,run)) {
      failJob(db,run,'invalid');
      return 'stopped';
    }
    return 'review';
  }catch{
    failJob(db,run,'unavailable');
    return 'stopped';
  }
}

// Restore the stored requests on a cold start, even when no phone is open.
// One timer per account Sprite is enough. A wake never grants permission,
// creates a provider schedule, or keeps a sleeping machine running.
type Wakeup={owner:string;id:string;due:number;timer:NodeJS.Timeout};
const wakeups=new WeakMap<Database,Wakeup>();
export function restoreWorkspaceSessions(db:Database) {
  const grant=configuredWorkspaceGrant();
  if(grant)armWorkspaceSession(db,grant.owner);
}
export function armWorkspaceSession(db:Database,owner:string) {
  const grant=workspaceGrant(owner);
  if(!grant)return;
  const row=db.one<{id:string;due:number}>(`SELECT id,due FROM preparations WHERE owner=? AND state='waiting'
    AND json_extract(detail,'$.mode')='workspace' AND json_extract(detail,'$.internal.workspaceBinding')=?
    ORDER BY due,rowid LIMIT 1`,owner,grant.binding);
  const old=wakeups.get(db);
  const now=Date.now();
  if(old) {
    // A resumed VM can still have its old monotonic timer even after the
    // wall-clock deadline passed. A fresh read must pick up that request.
    if(old.owner===owner&&old.id===row?.id&&old.due===row.due&&row.due>now)return;
    clearTimeout(old.timer);
    wakeups.delete(db);
  }
  if(!row||row.due>=grant.until)return;
  // A suspended VM can resume with its process and monotonic timers
  // frozen at the instant it slept. Bound the remaining delay after wake.
  // Between checks we read only the clock. No request keeps the VM up.
  const delay=()=>Math.min(15_000,Math.max(0,row.due-Date.now()));
  const check=()=>{
    if(wakeups.get(db)?.timer!==timer)return;
    wakeups.delete(db);
    if(!db.db.isOpen)return;
    if(Date.now()<row.due) {
      timer=setTimeout(check,delay()).unref();
      wakeups.set(db,{owner,...row,timer});
      return;
    }
    // Recheck authorization, revision and lease in dispatch. Only move to
    // the next row after this one has actually left the waiting state.
    void dispatchWorkspaceSession(db,owner,row.id).then(()=>{
      if(!db.db.isOpen)return;
      const next=fetchJob(db,owner,row.id);
      if(next?.state!=='waiting'||next.next&&next.next>Date.now())armWorkspaceSession(db,owner);
    }).catch(()=>{ /* Leave the durable request available after an interruption. */ });
  };
  let timer=setTimeout(check,delay()).unref();
  wakeups.set(db,{owner,...row,timer});
}

export function takeJob(db:Database,owner:string,mode:CheckMode,limits:Capacity) {
  return db.atomic(()=>{
    reconcilePreparations(db,owner);
    const row=db.one<{detail:string}>(`SELECT detail FROM preparations WHERE owner=? AND state='waiting'
      AND json_extract(detail,'$.mode')=? ORDER BY due,rowid LIMIT 1`,owner,mode);
    if(!row) return {status:'idle' as const};
    const j:Stored=JSON.parse(row.detail);
    const now=Date.now();
    if(!j.next||j.next>now) return {status:'waiting' as const,at:j.next};
    const a:Attempt={id:randomUUID(),started:now,state:'running',reads:0,inputBytes:0,outputBytes:0,
      storageBytes:0,renewals:0,ceilingCents:j.ceilingCents};
    j.attempts.push(a);
    // Never upgrade the agreed worker ceiling in response to a new operator budget.
    const reservation=reserveInTransaction(db,owner,{...limits,perWorkerCents:Math.min(limits.perWorkerCents,j.ceilingCents)});
    const request=reservation.request;
    if(!request) {
      const capacity=reservation.status==='capacity'||reservation.status==='disabled';
      stopJob(db,owner,j,'blocked',capacity?quotaStop:providerStop,true);
      return {status:capacity?'capacity' as const:'unavailable' as const};
    }
    a.ceilingCents=request.ceiling;
    const run:Run={owner,job:j.id,key:randomUUID(),binding:request.binding,attempt:a.id};
    const cutoff=Math.min(j.expires,limits.until,remoteWindow(now).until??limits.until,now+5*60_000);
    j.internal.lease={key:run.key,binding:run.binding,cutoff,until:Math.min(now+leaseMs,cutoff)};
    j.state='running';
    j.progress='Contacting your worker.';
    delete j.next;
    saveJob(db,owner,j);
    return {status:'reserved' as const,run,request,cutoff};
  });
}
function active(db:Database,run:Run,ready=true) {
  const {owner,job,key,binding,attempt}=run;
  reconcilePreparations(db,owner);
  const j=fetchJob(db,owner,job);
  const a=j?.attempts.at(-1);
  const lease=j?.internal.lease;
  if(!j||!a||!lease||lease.key!==key||lease.binding!==binding||a.id!==attempt||j.state!=='running') return;
  if(!remoteAllowed('worker')){stopJob(db,owner,j,'blocked',quotaStop,true);return}
  if(ready&&j.mode!=='workspace'&&!db.one(`SELECT 1 FROM workers w JOIN worker_allocations b USING(owner,binding,name)
    WHERE w.owner=? AND w.binding=? AND w.status='ready' AND b.amount=? AND b.through_ms>?
      AND b.retired IS NULL AND b.released IS NULL`,owner,binding,a.ceilingCents,Date.now())) {
    stopJob(db,owner,j,'blocked',providerStop,true);
    return;
  }
  return {j,a,lease};
}
export function renewJob(db:Database,run:Run) {
  return db.atomic(()=>{
    const current=active(db,run,false);
    if(!current) return false;
    const {lease,j,a}=current;
    lease.until=Math.min(Date.now()+leaseMs,lease.cutoff);
    a.renewals++;
    saveJob(db,run.owner,j);
    return true;
  });
}
export function failJob(db:Database,run:Run,reason:'capacity'|'unavailable'|'invalid') {
  return db.atomic(()=>{
    const current=active(db,run,false);
    if(!current) return false;
    const message=reason==='capacity'?quotaStop:reason==='unavailable'?providerStop:
      'The preparation could not be verified. Retry with the same brief.';
    stopJob(db,run.owner,current.j,reason==='invalid'?'failed':'blocked',message,true);
    return true;
  });
}
function material(db:Database,owner:string,j:Stored) {
  const row=db.one<{details:string}>('SELECT details FROM source_versions WHERE owner=? AND file=? AND revision=?',
    owner,j.file,j.revision);
  if(!row) return;
  const detail:SourceDetails=JSON.parse(row.details);
  const scope=j.selection;
  let lines:string[];
  if(scope) {
    // An exact choice never widens to the entire file, including on retry.
    const loc=detail.locations[scope.part];
    if(scope.file!==j.file||scope.revision!==j.revision||!loc||scope.start<0||scope.start>=scope.end||
       scope.end>loc.text.length||scope.end-scope.start>16_000)return;
    const selected=loc.text.slice(scope.start,scope.end);
    if(!selected.isWellFormed())return;
    lines=[selected];
  } else lines=detail.locations.map(l=>l.text);
  if(!lines.some(line=>line.trim())) return;
  const brief:Brief={lines,outcome:j.outcome,minutes:j.minutes,today:today(j.zone),
    partial:!!scope||!!detail.scans?.length||detail.searchable.startsWith('First ')};
  return {brief,locations:detail.locations};
}

// Following one newer version is a distinct consent. Never extend a
// passage selection, follow a different item or consume a saved plan twice.
async function followRevision(db:Database,run:Run,link:BoxLink,remote:RemoteItem,adapter:BoxAdapter) {
  const {owner}=run;
  const permitted=()=>{
    const current=active(db,run);
    if(!current||!remoteAllowed('box'))return;
    const {j}=current;
    if(j.mode==='workspace'&&j.provider==='box'&&j.followRevision&&!j.previousRevision&&!j.selection&&
        !j.internal.draft&&!link.sample&&link.item===remote.item&&selectedPolicy(boxPolicies(owner),link)&&
        canonical(connection(db,owner,j))===canonical(link))return current;
  };
  const mayRead=()=>db.atomic(()=>{
    const current=permitted();
    if(!current)return false;
    current.a.reads++;
    saveJob(db,owner,current.j);
    return true;
  });
  if(!mayRead())return;
  checkSize(remote);
  const bytes=await adapter.download(remote);
  checkSize(remote,bytes);
  if(!db.atomic(permitted))return;
  const value=await inspectFile(remote.name,bytes);
  if(!eligibleBrief(value.details)||!mayRead())return;
  const confirmed=await adapter.inspect();
  if(canonical(confirmed)!==canonical(remote))return;
  return db.atomic(()=>{
    const current=permitted();
    if(!current)return;
    const {j}=current;
    const fresh={...link};
    const client={owner,device:j.internal.device,label:j.requestedBy};
    applyBoxReading(db,client,j.space,{kind:'refresh',connection:link.id},
      {operation:randomUUID(),action:'box',at:Date.now(),device:client.device},db.bump(owner),
      {link:fresh,prior:canonical(link),remote,value});
    j.previousRevision=j.revision;
    j.revision=remote.revision;
    j.internal.digest=value.digest;
    j.progress='Box changed. Preparing the revised assignment for review.';
    saveJob(db,owner,j);
    reconcilePreparations(db,owner);
    return fresh;
  });
}

// No network call holds a database transaction. Each disclosure follows a
// fresh check of lease, project, grant, file revision and provider authority.
export async function loadWork(db:Database,run:Run,provider:BoxProvider=boxProvider):Promise<Work|undefined> {
  const {owner}=run;
  const start=db.atomic(()=>{
    const current=active(db,run);
    if(!current) return;
    const {j,a}=current;
    if(a.contact) return;
    a.contact=Date.now();
    const link=connection(db,owner,j);
    if(j.provider!=='local'&&!link) {
      stopJob(db,owner,j,'blocked','Reconnect the selected file and schedule a new session.');
      return;
    }
    j.progress=link?'Checking access to the selected version.':'Reading the approved brief.';
    saveJob(db,owner,j);
    return {link};
  });
  if(!start) return;
  const {link}=start;
  if(link) {
    let reason:BoxUnavailable['reason']|'changed'|undefined;
    try {
      const adapter=await provider(db,owner,link);
      const allowed=db.atomic(()=>{
        const current=active(db,run);
        if(!current) return false;
        if(canonical(connection(db,owner,current.j))!==canonical(link)) {
          stopJob(db,owner,current.j,'blocked','The connection changed. Refresh the brief before retrying.',true);
          return false;
        }
        current.a.reads++;
        saveJob(db,owner,current.j);
        return true;
      });
      if(!allowed) return;
      const remote=await adapter.inspect();
      if(remote.item!==link.item)reason='changed';
      else if(remote.revision!==link.revision) {
        const advanced=await followRevision(db,run,link,remote,adapter);
        if(!advanced)reason='changed';
        else Object.assign(link,advanced);
      }
    } catch(error) {reason=error instanceof BoxUnavailable?error.reason:'unavailable';}
    if(reason) {
      const r=reason;
      db.atomic(()=>{
        const current=active(db,run);
        if(!current) return;
        const {j}=current;
        if(r!=='changed'&&r!=='unavailable'&&canonical(connection(db,owner,j))===canonical(link))
          holdBox(db,{owner,label:j.requestedBy,device:j.internal.device},link,r);
        stopJob(db,owner,j,'blocked',r==='unavailable'?'The connector is unavailable. Check the connection and retry.':
          'The provider changed the selected file or permission. Refresh the source before a new request.',r==='unavailable');
        reconcilePreparations(db,owner);
      });
      return;
    }
  }
  return db.atomic(()=>{
    const current=active(db,run);
    if(!current) return;
    const {j,a,lease}=current;
    if(link&&canonical(connection(db,owner,j))!==canonical(link)) {
      stopJob(db,owner,j,'blocked','The connection changed before the reading. Review the file first.');
      return;
    }
    const source=material(db,owner,j);
    if(!source) {
      stopJob(db,owner,j,'blocked','No readable text was found. Choose a searchable copy of the brief.');
      return;
    }
    const input:Work={ticket:j.internal.ticket,attempt:a.id,until:lease.until,
      ...j.internal.draft?{}:{brief:source.brief}};
    if(size(input)>600_000) {
      stopJob(db,owner,j,'blocked','This text is too large for one preparation. Select a shorter brief.');
      return;
    }
    a.inputBytes=size(input);
    j.progress=j.internal.draft?'Checking a saved preparation.':'Preparing a session from this file.';
    saveJob(db,owner,j);
    return input;
  });
}
export function recordWork(db:Database,run:Run,result:Result,meter?:z.infer<typeof meterSchema>) {
  const {owner}=run;
  return db.atomic(()=>{
    const current=active(db,run);
    if(!current) return false;
    const {j,a}=current;
    if(!a.inputBytes||a.checkpointAt||a.id!==result.attempt||result.ticket!==j.internal.ticket) return false;
    const source=material(db,owner,j);
    const {reading,cpuMs,elapsedMs,markerBytes,markerFound}=result;
    Object.assign(a,{cpuMs,elapsedMs,outputBytes:size(result),storageBytes:markerBytes});
    if(j.mode==='private') {
      const start=meter?.start,end=meter?.end;
      if(end!==undefined&&(start===undefined||end>=start)) a.meter={start,end,observedAt:Date.now(),later:false};
      else (j.internal.pendingUsage??={})[a.id]={binding:run.binding,start};
    }
    // A response can contain only the deterministic plan justified by this
    // exact brief. Do not trust a worker to nominate a different reference.
    if(!source||(!j.internal.draft&&(!reading||canonical(readBrief(source.brief))!==canonical(reading)))||
      (j.internal.draft&&reading)) {
      stopJob(db,owner,j,'failed','The returned plan did not match the approved reading. Retry to check again.',true);
      return false;
    }
    if(!j.internal.draft&&reading) {
      const {part:index,start:from,end:to,...proposal}=reading;
      const part=j.selection?.part??index,offset=j.selection?.start??0;
      const loc=source.locations[part],start=from+offset,end=to+offset;
      if(j.selection) {
        delete proposal.deadline;
        proposal.caution='Only the selected passage was read. Check the full brief before setting a deadline.';
      }
      j.internal.draft={...proposal,source:{file:j.file,revision:j.revision,part,start,end},
        where:loc.label,quote:loc.text.slice(start,end)};
    } else a.resumed=markerFound;
    a.storageBytes+=size(j.internal.draft);
    a.checkpointAt=Date.now();
    a.state='prepared';
    j.progress='Plan saved. Checking access before adding it to Review.';
    saveJob(db,owner,j);
    return true;
  });
}
export function publishWork(db:Database,run:Run) {
  const {owner}=run;
  return db.atomic(()=>{
    const existing=fetchJob(db,owner,run.job);
    const last=existing?.attempts.at(-1);
    if(existing&&last?.id===run.attempt&&last.state==='committed') return true;
    const current=active(db,run);
    if(!current) return false;
    const {j,a}=current;
    if(!j.internal.draft||!a.checkpointAt||a.state!=='prepared') return false;
    const now=Date.now();
    j.plan=j.internal.draft;
    if(j.plan.deadline&&j.plan.deadline<today(j.zone)) {
      delete j.plan.deadline;
      j.plan.caution='The date passed during preparation. Check the date with the author.';
    }
    delete j.internal.draft;
    delete j.internal.lease;
    j.progress='Review the plan and its source. Nothing was scheduled on your calendar.';
    j.state='review';
    j.completedAt=now;
    a.ended=now;
    a.state='committed';
    saveJob(db,owner,j);
    logActivity(db,owner,j.space,{operation:j.id,at:now,device:j.internal.device,action:'prepareSession'},j.requestedBy,
      (j.mode==='workspace'?'Workspace Sprite':j.mode==='private'?'Private worker':'Simulation')+' prepared a session for review');
    return true;
  });
}

// Fly can attach a usage estimate after the request has finished. This
// read-only provider check is separate from dispatch and cannot wake a Sprite.
export function usageTarget(db:Database,owner:string) {
  const w=db.one<{name:string;binding:string}>("SELECT name,binding FROM workers WHERE owner=? AND status!='retired'",owner);
  if(!w) return;
  const cap=db.one<{amount:number}>('SELECT amount FROM worker_allocations WHERE binding=? AND owner=? AND retired IS NULL AND released IS NULL',w.binding,owner);
  if(cap) return {...w,ceiling:cap.amount};
}
export function applyUsage(db:Database,owner:string,binding:string,end:number) {
  return db.atomic(()=>{
    if(usageTarget(db,owner)?.binding!==binding) return 0;
    let updated=0;
    for(const row of db.all<{detail:string}>(`SELECT detail FROM preparations WHERE owner=?
      AND json_extract(detail,'$.internal.pendingUsage') IS NOT NULL`,owner)) {
      const j:Stored=JSON.parse(row.detail);
      const missing=j.internal.pendingUsage!;
      let changed=false;
      for(const a of j.attempts) {
        const prior=missing[a.id];
        if(!prior||prior.binding!==binding||a.meter||a.state==='running'||a.state==='prepared'||
           (prior.start!==undefined&&end<prior.start)) continue;
        a.meter={start:prior.start,end,observedAt:Date.now(),later:true};
        delete missing[a.id];
        changed=true;updated++;
      }
      if(changed) {
        if(!Object.keys(missing).length) delete j.internal.pendingUsage;
        // Usage cannot invalidate a review that the owner has open.
        db.run('UPDATE preparations SET detail=? WHERE owner=? AND id=?',JSON.stringify(j),owner,j.id);
        db.bump(owner);
      }
    }
    return updated;
  });
}

