import {workspaceDevice,workspaceGrant} from './workspace-sprite.ts';
import {calendarInstant,calendarValue,type CalendarEntry,type CalendarWrite} from './calendar.ts';
import type {ProjectTask} from './projects.ts';
import type {BoxLink} from './box.ts';
import {canonical} from './document.ts';
import { randomUUID } from 'node:crypto';
import type { CheckMode,Receipt } from './contract.ts';
import type { Database } from './database.ts';
import type { Session } from './identity.ts';
import { logActivity,project,requireActive } from './library-store.ts';
import { readable,requirePassage } from './passages.ts';
import { eligibleBrief,type Preparation,type PreparationMode,type Plan,type PreparationRequest,type Schedule } from './preparation.ts';
import { CarryError,missing,stale } from './problem.ts';
import { fileVersion,sourceHead } from './source-store.ts';

type Policy={enabled:number;version:number;mode:PreparationMode|null;binding?:string;until_ms:number|null;ceiling:number|null};
type Internal={
  pendingUsage?:Record<string,{binding:string;start?:number}>;
  workspaceBinding?:string;
  device:string;digest:string;ticket:string;policy:number;draft?:Plan;lease?:{key:string;until:number;binding:string;cutoff:number};
};
export type Stored=Preparation&{internal:Internal};
const hour=3600000;

export function authority(db:Database,owner:string) {
  const policy=db.one<Policy>('SELECT * FROM preparation_policy WHERE owner=?',owner);
  // A window with no personal worker mode is inert on older services, in
  // recovery, and anywhere the matching operator binding is unavailable.
  if(policy&&policy.mode===null&&policy.until_ms&&policy.ceiling) {
    const grant=workspaceGrant(owner);
    if(grant&&grant.until===policy.until_ms&&grant.ceilingCents===policy.ceiling)
      return {...policy,mode:'workspace' as const,binding:grant.binding};
  }
  return policy;
}
export function fetchJob(db:Database,owner:string,id:string):Stored|undefined {
  const row=db.one<{detail:string}>('SELECT detail FROM preparations WHERE owner=? AND id=?',owner,id);
  if(row) return JSON.parse(row.detail);
}
export function saveJob(db:Database,owner:string,j:Stored) {
  j.version++;
  db.run(`INSERT INTO preparations(owner,space,id,state,due,detail) VALUES(?,?,?,?,?,?)
    ON CONFLICT(owner,id) DO UPDATE SET state=excluded.state,due=excluded.due,detail=excluded.detail`,
    owner,j.space,j.id,j.state,j.next??j.runAt,JSON.stringify(j));
  db.bump(owner);
}
export function scheduleView(db:Database,owner:string,active:Set<string>):Schedule|undefined {
  const p=authority(db,owner);
  if(!p) return;
  const jobs=db.all<{detail:string;space:string}>('SELECT detail,space FROM preparations WHERE owner=? ORDER BY rowid DESC',owner)
    .filter(row=>active.has(row.space)).map(row=>{
      const {internal,...view}=JSON.parse(row.detail) as Stored;
      return view;
    });
  return {enabled:!!p.enabled,version:p.version,jobs,taskCreation:true,...p.mode==='workspace'&&{taskRevision:true as const,taskLink:true as const,deadlineRevision:true as const},deadlineChoice:true,passageChoice:true,...p.mode&&p.until_ms&&p.ceiling&&p.until_ms>Date.now()?
    {mode:p.mode,until:p.until_ms,ceilingCents:p.ceiling}:{}};
}
export function stopJob(db:Database,owner:string,j:Stored,state:'cancelled'|'blocked'|'failed',message:string,retryable=false) {
  const a=j.attempts.at(-1);
  if(a?.state==='running'||a?.state==='prepared') Object.assign(a,{ended:Date.now(),state:'stopped',message});
  delete j.internal.lease;
  if(!retryable) delete j.internal.draft;
  delete j.plan;
  delete j.choice;
  delete j.next;
  Object.assign(j,{state,progress:message,retryable:retryable&&j.attempts.length<12});
  saveJob(db,owner,j);
}
export function preparationLink(db:Database,owner:string,j:Stored):BoxLink|undefined {
  const h=sourceHead(db,owner,j.file);
  if(!h?.connection||h.provider!==j.provider||h.space!==j.space||h.access!=='active'||h.revision!==j.revision) return;
  const row=db.one<{detail:string}>('SELECT detail FROM box_connections WHERE owner=? AND space=? AND id=?',
    owner,j.space,h.connection);
  if(!row) return;
  const link=JSON.parse(row.detail) as BoxLink;
  if(link.id===h.connection&&link.space===j.space&&link.sample===(h.provider==='box-sample')&&
    link.file===j.file&&link.revision===j.revision&&h.provider_item===link.item&&
    ['active','renamed','moved'].includes(link.status)) return link;
}
// Only the server can supply this short-lived observation to the commit.
export type ReviewProof={reviewed:string;owner:string;operation:string;version:number;binding:string;at:number};

export function validSource(db:Database,owner:string,j:Stored) {
  const h=sourceHead(db,owner,j.file);
  return h&&h.space===j.space&&h.revision===j.revision&&h.access==='active'&&h.provider===j.provider&&
    db.one<{digest:string}>(`SELECT json_extract(meta,'$.digest') digest FROM source_versions WHERE owner=? AND file=? AND revision=?`,
      owner,j.file,j.revision)?.digest===j.internal.digest;
}
export function validPolicy(p:Policy|undefined,j:Stored) {
  return !!(p?.enabled&&p.version===j.internal.policy&&p.mode===j.mode&&p.until_ms&&p.until_ms>Date.now()&&
    p.binding===j.internal.workspaceBinding&&p.ceiling&&p.ceiling===j.ceilingCents);
}
export function reconcilePreparations(db:Database,owner:string) {
  let p=authority(db,owner);
  if(!p) return;
  const now=Date.now();
  if(p.until_ms&&p.until_ms<=now) {
    db.run('UPDATE preparation_policy SET mode=NULL,ceiling=NULL,until_ms=NULL,version=version+1 WHERE owner=?',owner);
    p=authority(db,owner);
    db.bump(owner);
  }
  for(const row of db.all<{detail:string}>(`SELECT detail FROM preparations WHERE owner=? AND state!='cancelled'
    AND (state NOT IN ('blocked','failed') OR json_extract(detail,'$.retryable')=1)`,owner)) {
    const j:Stored=JSON.parse(row.detail);
    const active=j.state==='waiting'||j.state==='running';
    const pending=active||j.retryable;
    if(!validSource(db,owner,j)) {
      stopJob(db,owner,j,'blocked','The file or permission changed. Check the current file and request a new session.');
    } else if(pending&&readable(db,owner,j.space)!=='active') {
      stopJob(db,owner,j,'cancelled','The project closed. Restoring it does not restart work.');
    } else if(pending&&j.expires<=now) {
      stopJob(db,owner,j,'blocked','This request expired. Schedule a new session if it is still useful.');
    } else if(active&&!validPolicy(p,j)) {
      stopJob(db,owner,j,'cancelled','Scheduling permission ended. No more work will run.');
    } else if(active&&j.mode==='workspace') {
      const lease=j.internal.lease;
      if(!workspaceDevice(db,owner,j.internal.device))
        stopJob(db,owner,j,'cancelled','The requesting device lost access or preparation was paused.');
      else if(lease&&(lease.binding!==p?.binding||lease.until<=now))
        stopJob(db,owner,j,'blocked','Preparation stopped. Retry to resume from the last confirmed step.',true);
    } else if(j.internal.lease) {
      const lease=j.internal.lease;
      const binding=db.one<{binding:string;status:string}>('SELECT binding,status FROM workers WHERE owner=?',owner);
      if(!binding||binding.status==='retired'||binding.binding!==lease.binding||lease.until<=now)
        stopJob(db,owner,j,'blocked','The worker stopped responding. Retry to resume from the last confirmed step.',true);
    }
  }
}

// Only a trusted operator can grant compute. A grant does not turn on
// scheduling for the owner. Changing a grant invalidates old requests.
export function allowPreparations(db:Database,owner:string,grant?:{mode:CheckMode;until:number;ceilingCents:number}) {
  db.atomic(()=>{
    if(!db.one('SELECT 1 FROM owners WHERE id=?',owner)) missing();
    if(grant&&(!Number.isSafeInteger(grant.until)||grant.until<=Date.now()||!Number.isSafeInteger(grant.ceilingCents)||
      grant.ceilingCents<1||grant.ceilingCents>100_000_000||!['private','simulation'].includes(grant.mode))) stale();
    db.run(`INSERT INTO preparation_policy(owner,enabled,version,mode,until_ms,ceiling) VALUES(?,0,1,?,?,?)
      ON CONFLICT(owner) DO UPDATE SET version=version+1,enabled=0,mode=excluded.mode,
      until_ms=excluded.until_ms,ceiling=excluded.ceiling`,owner,grant?.mode??null,grant?.until??null,grant?.ceilingCents??null);
    reconcilePreparations(db,owner);
    db.bump(owner);
  });
}
// Grant only a preconfigured WorkOS owner. Repeated provisioning cannot
// silently switch an existing personal worker or turn scheduling on.
export function allowWorkspacePreparations(db:Database,owner:string) {
  db.atomic(()=>{
    const grant=workspaceGrant(owner);
    if(!grant||!db.one("SELECT 1 FROM owners WHERE id=? AND identity='workos'",owner))missing();
    const old=authority(db,owner);
    if(old?.mode==='workspace')return;
    if(old?.mode)stale();
    db.run(`INSERT INTO preparation_policy(owner,enabled,version,mode,until_ms,ceiling) VALUES(?,0,1,NULL,?,?)
      ON CONFLICT(owner) DO UPDATE SET version=version+1,enabled=0,mode=NULL,
      until_ms=excluded.until_ms,ceiling=excluded.ceiling`,owner,grant.until,grant.ceilingCents);
    reconcilePreparations(db,owner);
    db.bump(owner);
  });
}
function checkPolicy(p:Policy|undefined,version:number) {
  if(!p||p.version!==version) stale();
  if(!p.enabled||!p.mode||!p.until_ms||p.until_ms<=Date.now()||!p.ceiling)
    throw new CarryError(409,'scheduling_disabled','Scheduling is off or the worker window ended.');
  return {mode:p.mode,ceilingCents:p.ceiling,until:p.until_ms};
}
// An all-day suggestion can only be carried into a new calendar entry
// for the task created from or explicitly linked to this exact plan.
// The task may cite a requirement on a different line than the date.
export function deadlineSource(db:Database,owner:string,c:CalendarWrite['command']):Stored|undefined {
  if(c.kind!=='set'||!c.existingTask?.suggestion)return;
  const {job,version}=c.existingTask.suggestion;
  const j=fetchJob(db,owner,job);
  if(!j||j.space!==c.space)missing();
  requireActive(db,owner,j.space);
  const due=c.value.due;
  if(c.version!==0||c.scope!=='series'||c.index!==0||c.value.kind!=='task'||c.value.private||c.value.rule||
      j.version!==version||j.state!=='finished'||j.choice!=='keep'||j.task!==c.id||
      !j.plan||!validSource(db,owner,j)||!due||due.minute!==undefined||due.late!==undefined||
      c.existingTask.due!==undefined||j.plan.deadline!==due.day||due.zone!==j.zone||
      canonical(c.existingTask.source)!==canonical(j.linkedSource??j.plan.source))stale();
  return j;
}

function requireReview(db:Database,owner:string,j:Stored,operation:string,proof?:ReviewProof) {
  if(j.provider==='local')return;
  const now=Date.now(),link=preparationLink(db,owner,j);
  if(!link||!proof||proof.reviewed!==j.id||proof.version!==j.version||proof.owner!==owner||
      proof.operation!==operation||proof.binding!==canonical(link)||proof.at>now||now-proof.at>30000)
    throw new CarryError(409,'brief_unchecked','Check the current Box file again before using this plan.');
}

export function checkDeadline(db:Database,owner:string,req:CalendarWrite,proof?:ReviewProof) {
  const job=deadlineSource(db,owner,req.command);
  if(job)requireReview(db,owner,job,req.operation,proof);
}

// A changed file can affect several tasks. The user picks one open task
// and a new passage. All other fields come from the current stored task.
export function revisedTask(db:Database,owner:string,j:Stored,
  c:Extract<PreparationRequest['command'],{kind:'reviseTask'}>):ProjectTask {
  if(j.mode!=='workspace'||j.provider!=='box'||!j.followRevision||!j.previousRevision||
     !j.plan||!(j.state==='review'||j.state==='finished'&&j.choice==='keep')||
     c.previous.file!==j.file||c.previous.revision!==j.previousRevision||
     c.source.file!==j.file||c.source.revision!==j.revision||!validSource(db,owner,j))stale();
  const task=project(db,owner,j.space).details.tasks.find(t=>t.id===c.task);
  if(!task||task.done||!task.source||canonical(task.source)!==canonical(c.previous))stale();
  requirePassage(db,owner,j.space,c.previous);
  requirePassage(db,owner,j.space,c.source);
  return {...task,title:c.title,source:c.source};
}

// The link belongs to the plan. It never edits the task or replaces the
// plan’s date citation with the task’s requirement citation.
export function linkedTask(db:Database,owner:string,j:Stored,
  c:Extract<PreparationRequest['command'],{kind:'linkTask'}>):ProjectTask {
  if(j.mode!=='workspace'||j.provider!=='box'||!j.followRevision||!j.previousRevision||
     j.state!=='finished'||j.choice!=='keep'||!j.plan||j.task||j.linkedSource||
     c.source.file!==j.file||c.source.revision!==j.revision||!validSource(db,owner,j))stale();
  const task=project(db,owner,j.space).details.tasks.find(t=>t.id===c.task);
  if(!task||task.done||!task.source||canonical(task.source)!==canonical(c.source))stale();
  requirePassage(db,owner,j.space,c.source);
  return task;
}

// A changed brief can suggest a replacement day. The client confirms both
// dates and the date passage, never a replacement calendar record.
export function revisedDeadline(db:Database,owner:string,j:Stored,
    c:Extract<PreparationRequest['command'],{kind:'reviseDeadline'}>):CalendarWrite['command'] {
  if(j.mode!=='workspace'||j.provider!=='box'||!j.followRevision||!j.previousRevision||
     j.state!=='finished'||j.choice!=='keep'||!j.plan||j.task!==c.task||!j.linkedSource||
     !validSource(db,owner,j)||c.previous===c.day||c.day!==j.plan.deadline||
     canonical(c.source)!==canonical(j.plan.source))stale();
  const task=project(db,owner,j.space).details.tasks.find(t=>t.id===c.task);
  if(!task||task.done||!task.source||canonical(task.source)!==canonical(j.linkedSource)||task.due!==c.previous)stale();
  requirePassage(db,owner,j.space,c.source);
  requirePassage(db,owner,j.space,task.source);
  const row=db.one<{data:string}>(`SELECT data FROM calendar_entries
    WHERE owner=? AND space=? AND id=? AND version=?`,owner,j.space,c.task,c.calendarVersion);
  if(!row)stale();
  const item:CalendarEntry=JSON.parse(row.data),old=item.segments[0]?.value;
  if(item.removed||item.segments.length!==1||item.exceptions.length||!old||old.kind!=='task'||old.private||
     old.rule||old.source||old.title!==task.title||old.note!==task.note||old.due?.day!==c.previous||
     old.due.minute!==undefined||old.due.late!==undefined||old.due.zone!==j.zone||
     (item.history.findLast(h=>h.index===0)?.status??'open')!=='open')stale();
  const due={day:c.day,zone:j.zone};
  const checked=calendarValue.safeParse({...old,due});
  if(!checked.success||calendarInstant(due,true)<calendarInstant(old.start)+old.minutes*60_000)
    throw new CarryError(409,'calendar','Review the scheduled work before moving this deadline.');
  return {kind:'set',space:j.space,id:c.task,version:item.version,scope:'series',index:0,value:checked.data};
}

export function changePreparation(db:Database,client:Session,req:PreparationRequest,info:Receipt,
  addTask:(space:string,task:ProjectTask)=>Receipt,updateCalendar:(command:CalendarWrite['command'])=>Receipt,proof?:ReviewProof):Receipt {
  const {owner,label}=client;
  const c=req.command;
  const p=authority(db,owner);
  if(c.kind==='permission') {
    if(!p||p.version!==c.version||(c.enabled&&!p.mode)) stale();
    db.run('UPDATE preparation_policy SET version=version+1,enabled=? WHERE owner=?',Number(c.enabled),owner);
    reconcilePreparations(db,owner);
    return info;
  }
  const now=Date.now();
  let j:Stored;
  let event:string;
  if(c.kind==='schedule') {
    const {space,file,revision,minutes,outcome,zone,selection,followRevision}=c;
    const {mode,ceilingCents,until}=checkPolicy(p,c.policy);
    requireActive(db,owner,space);
    const meta=fileVersion(db,owner,space,file);
    if(meta.revision!==revision) stale();
    if(mode==='workspace'&&(!p?.binding||!workspaceDevice(db,owner,client.device)||
        client.identity!=='workos'||meta.provider==='box-sample'))missing();
    if(followRevision&&(mode!=='workspace'||meta.provider!=='box'||selection))missing();
    if(selection) {
      if(!['iPhone','iPad'].includes(label)||selection.file!==file||selection.revision!==revision)missing();
      requirePassage(db,owner,space,selection);
    }
    if(!eligibleBrief(meta)) throw new CarryError(400,'unreadable','Choose a brief with searchable text.');
    const runAt=c.runAt||now;
    if(runAt<now-60000||runAt>=until||runAt>now+30*24*hour)
      throw new CarryError(409,'outside_window','Choose a time within the next 30 days and before the worker window ends.');
    j={id:randomUUID(),version:0,space,file,revision,provider:meta.provider,mode,minutes,outcome,...selection&&{selection},...followRevision&&{followRevision},
      scheduledAt:now,requestedBy:label,runAt,zone,expires:Math.min(until,runAt+24*hour),next:runAt,ceilingCents,
      attempts:[],state:'waiting',progress:mode==='workspace'?'Waiting for the workspace Sprite. Nothing has been added to your calendar.':
        'Waiting for a worker. No deadline has been added.',
      internal:{...p?.binding&&{workspaceBinding:p.binding},device:client.device,digest:meta.digest,ticket:randomUUID(),policy:c.policy}};
    event='Requested a session from one brief';
  } else {
    const found=fetchJob(db,owner,c.job);
    if(!found) missing();
    j=found;
    requireActive(db,owner,j.space);
    if(j.version!==c.version) stale();
    if(c.kind==='cancel') {
      if(!['waiting','running'].includes(j.state)&&!j.retryable) stale();
      stopJob(db,owner,j,'cancelled','Cancelled by you. No further work will run.');
      event='Cancelled session preparation';
    } else if(c.kind==='retry') {
      const policy=checkPolicy(p,c.policy);
      if(!j.retryable||j.mode!==policy.mode||j.ceilingCents!==policy.ceilingCents||j.expires<=now||
          !validSource(db,owner,j)||j.attempts.length>=12) stale();
      if(j.mode==='workspace') {
        if(!p?.binding||j.internal.workspaceBinding!==p.binding||!workspaceDevice(db,owner,client.device))stale();
        j.internal.device=client.device;
        j.requestedBy=client.label;
      }
      j.internal.policy=c.policy;
      j.next=now;
      j.state='waiting';
      delete j.retryable;
      j.progress=j.internal.draft?'Waiting to confirm the saved preparation.':'Waiting for a new attempt.';
      event='Retried session preparation';
    } else {
      if(!j.plan||!validSource(db,owner,j)) stale();
      if(c.kind!=='review'||c.choice!=='dismiss')requireReview(db,owner,j,req.operation,proof);
      if(c.kind==='reviseDeadline') {
        if(client.identity!=='workos'||!['iPhone','iPad'].includes(label))missing();
        const receipt=updateCalendar(revisedDeadline(db,owner,j,c));
        saveJob(db,owner,j);
        return {...receipt,preparation:j.id};
      }
      if(c.kind==='reviseTask') {
        if(client.identity!=='workos'||!['iPhone','iPad'].includes(client.label))missing();
        const updated=revisedTask(db,owner,j,c);
        const receipt=addTask(j.space,updated);
        saveJob(db,owner,j);
        return {...receipt,preparation:j.id};
      }
      if(c.kind==='linkTask') {
        if(client.identity!=='workos'||!['iPhone','iPad'].includes(client.label))missing();
        const task=linkedTask(db,owner,j,c);
        j.task=task.id;
        j.linkedSource=task.source;
        saveJob(db,owner,j);
        logActivity(db,owner,j.space,info,label,'Linked the session to an existing task');
        return {...info,space:j.space,preparation:j.id};
      }
      if(c.kind==='makeTask') {
        if(j.state!=='finished'||j.choice!=='keep'||j.task) stale();
        // Only the user initiates this. The reviewed goal and passage come
        // from the plan. A proposed deadline never becomes a due date here.
        const id=randomUUID();
        const receipt=addTask(j.space,{id,title:j.outcome,done:false,source:j.plan.source,...c.note&&{note:c.note}});
        j.task=id;
        saveJob(db,owner,j);
        return {...receipt,preparation:j.id};
      }
      if(c.choice==='reopen') {
        if(j.state!=='finished') stale();
        j.state='review';
        delete j.choice;
        j.progress='Returned to review.';
        event='Reopened the prepared session';
      } else {
        if(j.state!=='review') stale();
        j.state='finished';
        j.choice=c.choice;
        event=c.choice==='keep'?'Kept the session plan':'Dismissed the session plan';
        j.progress=event+'. No calendar or deadline changed.';
      }
    }
  }
  if(c.kind!=='cancel') saveJob(db,owner,j);
  logActivity(db,owner,j.space,info,label,event);
  return {...info,space:j.space,preparation:j.id};
}
