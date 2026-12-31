import {answerCitation} from './memory-source.ts';
import {checkTarget,voiceAnswerCurrent} from './voice-store.ts';
import type { Thread } from './sharing.ts';
import { randomUUID } from 'node:crypto';
import { taskCalendarChange } from './calendar-store.ts';
import type { Database } from './database.ts';
import type { DeviceLabel, Note, Receipt } from './contract.ts';
import { digest, type Session } from './identity.ts';
import type { Claim, ClaimVersion, EvidenceAlert } from './evidence.ts';
import { validCopy } from './transfer-access.ts';
import type { BoxCopy } from './box.ts';
import type { SourceMeta } from './sources.ts';
import { sourceView } from './source-store.ts';
import type { ProjectTask } from './projects.ts';
import { type Decision, type DecisionRequest, type DecisionState, type Proposal, type Effect, needsReview } from './decisions.ts';
import { canonical, isText, replaceText, trackPassages } from './document.ts';
import { CarryError, missing, stale } from './problem.ts';
import { logActivity, project, requireActive, saveProject } from './library-store.ts';

type Outside=Extract<Effect,{kind:'outside'}>;
type Saved={
  item:Decision; task?:ProjectTask; approval?:{device:string;proof:string};
  delivery?:{key:string;startedAt:number;result?:string};
};
type Writer=(n:Note,base:number)=>Receipt;
type Detail={detail:string};
const retention=7*86400_000;
const awaiting=(state:DecisionState)=>['open','deferred','approved','changed'].includes(state);
const targetID=(e:Effect)=>'target' in e?e.target.note:undefined;

function load(db:Database,owner:string,id:string):Saved {
  const row=db.one<Detail>('SELECT detail FROM decisions WHERE owner=? AND id=?',owner,id);
  if(!row) missing();
  return JSON.parse(row.detail);
}
function save(db:Database,s:Saved) {
  const d=s.item;
  db.run(`INSERT INTO decisions(owner,id,space,source,target,state,expires,detail) VALUES(?,?,?,?,?,?,?,?)
    ON CONFLICT(owner,id) DO UPDATE SET source=excluded.source,target=excluded.target,
    state=excluded.state,expires=excluded.expires,detail=excluded.detail`,
    d.owner,d.id,d.space,d.proposal.source.note,targetID(d.proposal.effect)??null,d.state,d.expiresAt,JSON.stringify(s));
}
function activeNote(db:Database,owner:string,space:string,note:string,revision?:number) {
  const row=db.one<{content:string}>(`SELECT v.content FROM notes n JOIN versions v ON
    v.owner=n.owner AND v.note=n.id AND v.revision=coalesce(?,n.revision)
    WHERE n.owner=? AND n.space=? AND n.id=? AND n.deleted=0`,revision??null,owner,space,note);
  if(!row) return;
  const value=JSON.parse(row.content) as Note;
  return value.space===space?value:undefined;
}
function effectScope(e:Outside) {
  return canonical({method:e.method,destination:e.destination,recipients:e.recipients});
}
function authorized(db:Database,d:Pick<Decision,'owner'|'space'>,e:Outside,at:number) {
  return !!e.grant && !!db.one(`SELECT 1 FROM delivery_grants WHERE owner=? AND space=?
    AND id=? AND expires>? AND scope=?`,d.owner,d.space,e.grant,at,effectScope(e));
}
function proof({item:d,task}:Saved) {
  return digest(canonical({owner:d.owner,space:d.space,id:d.id,version:d.version,proposal:d.proposal,
    authority:d.authority,before:d.before,task,...(d.approvedSources?{atApproval:d.approvedSources}:{}),...(d.box?{box:d.box}:{}),expiresAt:d.expiresAt}));
}
function issued(db:Database,owner:string,space:string,proposal:Proposal,at:number,previous?:Decision):Saved {
  const {source,effect:e}=proposal;
  const original=activeNote(db,owner,space,source.note,proposal.answer?source.revision:undefined);
  if(!original) missing();
  if(original.revision!==source.revision) stale();
  const title=(n:Note)=>n.title||'Untitled note';
  const d:Decision={
    id:previous?.id??randomUUID(),owner,space,proposal,sourceTitle:title(original),targetTitle:title(original),
    createdAt:previous?.createdAt??at,expiresAt:at+retention,version:(previous?.version??0)+1,authority:'',
    history:previous?.history??[],state:'open',notice:'unread',
  };
  if('target' in e) {
    const n=activeNote(db,owner,space,e.target.note,proposal.answer?e.target.revision:undefined);
    if(!n) missing();
    if(e.target.revision!==n.revision) stale();
    d.targetTitle=title(n);
    if(proposal.answer&&!n.blocks.some(b=>b.id===proposal.answer!.block&&isText(b)))missing();
    if(e.kind==='edit'&&e.field==='title') {
      if(n.title===e.text)stale();
      d.before=n.title;
      d.authority='Replace only the title. Leave paragraphs, notes and other fields as they are.';
    } else if(e.kind==='edit') {
      const b=n.blocks.find(b=>b.id===e.block);
      if(!b||!isText(b)||b.text===e.text) stale();
      d.before=b.text;
      if(proposal.answer?.support) {
        if(e.text!==b.text+' '+proposal.answer.response)stale();
        d.authority='Append the answer and add its citation to the new words. Keep the previous version in History.';
      } else d.authority='Replace one paragraph in this note. Keep the previous version in History.';
    } else d.authority='Acknowledge this warning. The notes and tasks stay unchanged.';
  } else if(e.kind==='date') {
    const task=project(db,owner,space).details.tasks.find(t=>t.id===e.task);
    if(!task||task.done||(task.due??null)!==e.previous||e.previous===e.due) stale();
    if(task.note&&!activeNote(db,owner,space,task.note)) missing();
    d.targetTitle=task.title;
    d.authority='Change this task’s due date. No message will be sent.';
    return {item:d,task};
  } else {
    if(e.grant&&!authorized(db,d,e,at)) missing();
    d.previewOnly=!e.grant;
    d.targetTitle=e.destination;
    d.authority=e.grant?'Allow one '+e.method+' of the listed revision to the exact destination shown.':
      'Suggestion only. No connected destination has permission to do this.';
  }
  return {item:d};
}
// A contribution keeps the author's words even when the proposed wording
// is rejected. Only an unchanged destination and evidence can be approved.
function answerChanged(db:Database,d:Decision) {
  const {answer:a,source}=d.proposal;
  if(!a)return;
  if(a.support&&!answerCitation(db,d.owner,d.space,a.support))
    return 'The selected passage changed or is no longer available. Check the original before citing it.';
  if(a.sources&&!checkTarget(db,d.owner,d.space,{...source,prompt:a.prompt,block:a.block,evidence:a.sources}))
    return 'The answer’s passage or its sources changed. Compare them before reviewing this answer.';
  if(a.voice&&!voiceAnswerCurrent(db,d.owner,d.space,a.voice,source.note,source.revision,a.block,a.prompt,a.response))
    return 'The recording, transcript or destination changed. Compare the latest answer before using it.';
  if(a.clip){
    const found=db.one(`SELECT 1 FROM captures c JOIN notes n ON c.owner=n.owner AND c.space=n.space AND c.note=n.id
      WHERE c.owner=? AND c.id=? AND c.space=? AND n.deleted=0 AND c.state='filed' AND json_extract(c.meta,'$.kind')='audio'`,
      d.owner,a.clip,d.space);
    if(!found)return 'The original recording is unavailable.';
  }
  if(a.thread){
    const row=db.one<Detail>('SELECT detail FROM feedback_threads WHERE owner=? AND note=? AND id=?',d.owner,source.note,a.thread.id);
    const thread:Thread|undefined=row&&JSON.parse(row.detail);
    if(!thread||thread.space!==d.space||thread.version!==a.thread.version||thread.resolved||thread.anchor.detached||
       thread.anchor.block!==a.block||!thread.messages.some(m=>m.id===a.thread!.message))return 'The question or its passage changed.';
  }
  if(a.evidence) {
    const {claim,file,revision}=a.evidence;
    const row=db.one<Detail>(`SELECT e.detail FROM evidence_claims e JOIN source_files f ON f.owner=e.owner AND f.id=e.file AND f.space=e.space
      WHERE e.owner=? AND e.space=? AND e.note=? AND e.claim=? AND e.file=? AND f.revision=? AND f.access='active'`,
      d.owner,d.space,source.note,claim,file,revision);
    const current:Claim|undefined=row&&JSON.parse(row.detail);
    if(!current||current.block!==a.block||current.source.revision!==revision||!['valid','kept'].includes(current.state))
      return 'The citation changed or is unavailable. Review the source comparison.';
  }
}
function prevented(db:Database,s:Saved,at:number) {
  const {item:d,approval,task}=s;
  const {source,effect:e}=d.proposal;
  if(approval) {
    if(proof(s)!==approval.proof) return 'The approved proposal changed.';
    if(!db.one('SELECT 1 FROM devices WHERE owner=? AND id=? AND expires>?',d.owner,approval.device,at))
      return 'The approving device no longer has access.';
  }
  const p=project(db,d.owner,d.space);
  if(p.state!=='active') return 'The project was closed.';
  const current=(id:string)=>activeNote(db,d.owner,d.space,id);
  const blocked=answerChanged(db,d);
  if(blocked)return blocked;
  if(e.kind==='edit'&&e.field==='title'){
    if(current(source.note)?.title!==d.before)return 'The title changed. Review both versions.';
  } else {
    if(current(source.note)?.revision!==source.revision) return 'The source changed or is unavailable.';
    if('target' in e&&current(e.target.note)?.revision!==e.target.revision) return 'The target changed or is unavailable.';
  }
  if(e.kind!=='warning'&&claimRecords(db,d).some(c=>!!c.decision||!['valid','kept'].includes(c.state)))
    return 'Review the linked evidence before approving this version.';
  if(e.kind==='date'&&(!task||canonical(p.details.tasks.find(t=>t.id===e.task))!==canonical(task)||
    task.note&&!current(task.note))) return 'The task or its date changed.';
  if(d.box?.portable&&!validCopy(db,d.owner,d.space,d.box.portable))
    return 'The reviewed file expired, was removed or the project changed. Prepare another copy.';
  if(e.kind==='outside'&&!authorized(db,d,e,at)) return 'Permission for this destination is unavailable.';
}
function reversible(db:Database,s:Saved) {
  const d=s.item,e=d.proposal.effect;
  if(d.state!=='completed') return false;
  if(e.kind==='edit') return !!d.revision&&activeNote(db,d.owner,d.space,e.target.note)?.revision===d.revision;
  if(e.kind==='date'&&s.task) {
    const tasks=project(db,d.owner,d.space).details.tasks;
    return canonical(tasks.find(t=>t.id===e.task))===canonical({...s.task,due:e.due});
  }
  return false;
}

// The single event ID ties the receipt, Activity entry and decision history
// together. Reading, dismissing or archiving an alert is not a decision event.
function record(db:Database,s:Saved,info:Receipt,by:DeviceLabel,state:DecisionState,label:string,reason?:string):Receipt {
  const d=s.item;
  const receipt={...info,space:d.space,decision:d.id,note:info.note??targetID(d.proposal.effect)??d.proposal.source.note};
  d.state=state;
  d.outcome=reason;
  d.revision=info.revision;
  if(!needsReview(d)&&d.notice==='unread') d.notice='read';
  if(state!=='approved'&&state!=='applying'&&state!=='unknown') delete s.approval;
  d.history.push({id:receipt.operation,at:info.at,by,label,state,version:d.version,revision:info.revision});
  save(db,s);
  logActivity(db,d.owner,d.space,receipt,by,label);
  return receipt;
}
export function decisionList(db:Database,owner:string,spaces:Set<string>) {
  const list:Decision[]=[];
  for(const row of db.all<Detail&{space:string}>('SELECT detail,space FROM decisions WHERE owner=? ORDER BY rowid DESC',owner)) {
    if(!spaces.has(row.space)) continue;
    const s=JSON.parse(row.detail) as Saved;
    list.push({...s.item,reversible:reversible(db,s)});
  }
  return list;
}
export function reconcileDecisions(db:Database,client:Session,now=Date.now()) {
  const {owner,label,device}=client;
  const rows=db.all<Detail>(`SELECT detail FROM decisions WHERE owner=? AND expires<=?
    AND json_extract(detail,'$.item.evidence') IS NULL
    AND state IN ('open','deferred','approved','changed')`,owner,now);
  if(rows.length) db.bump(owner);
  for(const row of rows) {
    const s=JSON.parse(row.detail) as Saved;
    record(db,s,{at:now,device,action:'decision',operation:randomUUID()},label,'expired','Decision expired',
      'The review period ended. Nothing was applied.');
  }
  const linked=db.all<Detail>(`SELECT detail FROM decisions WHERE owner=? AND state IN ('open','deferred','approved')
    AND (json_extract(detail,'$.item.proposal.answer.voice') IS NOT NULL OR json_extract(detail,'$.item.proposal.answer.sources') IS NOT NULL)`,owner);
  for(const row of linked) {
    const s=JSON.parse(row.detail) as Saved;
    const reason=answerChanged(db,s.item);
    if(!reason) continue;
    db.bump(owner);
    record(db,s,{at:now,device,action:'decision',operation:randomUUID()},label,'changed','Answer changed',reason);
  }
}

export function decide(db:Database,client:Session,req:DecisionRequest,seq:number,info:Receipt,commit:Writer):Receipt {
  const {owner,label,device}=client;
  const {space,command:c}=req;
  requireActive(db,owner,space);
  const at=info.at;
  if(c.kind==='prepare') {
    const s=issued(db,owner,space,c.proposal,at);
    const blocked=c.proposal.answer&&prevented(db,s,at);
    if(blocked)return record(db,s,info,label,'changed','Saved answer for comparison',blocked);
    return record(db,s,info,label,'open',s.item.proposal.effect.kind==='warning'?'Raised evidence warning':'Prepared a proposal');
  }
  const s=load(db,owner,c.decision),d=s.item,e=d.proposal.effect;
  if(d.space!==space) missing();
  if(c.version!==d.version) throw new CarryError(409,'version','The proposal changed. Read the new version before deciding.');
  const log=(state:DecisionState,description:string,reason?:string)=>record(db,s,info,label,state,description,reason);
  if(c.kind==='notice') {
    d.notice=c.state;
    save(db,s);
    return {...info,space,decision:d.id};
  }
  if(d.evidence&&(c.kind!=='respond'||c.choice!=='defer'))
    throw new CarryError(409,'claim','Resolve this claim with the evidence comparison.');
  if(c.kind==='amend') {
    if(d.box) throw new CarryError(409,'box_copy','Withdraw this copy and prepare a new preview in Files & sources.');
    if(!awaiting(d.state)) stale();
    if(d.imported&&(c.proposal.source.note!==d.proposal.source.note||c.proposal.effect.kind!=='outside'||
        c.proposal.effect.grant||c.proposal.effect.method!==(e.kind==='outside'?e.method:undefined)))
      throw new CarryError(409,'suggestion','File instructions can only be reviewed as suggestions.');
    if(d.proposal.answer&&(canonical(c.proposal.answer??null)!==canonical(d.proposal.answer)||c.proposal.source.note!==d.proposal.source.note))
      throw new CarryError(409,'answer','Keep the original answer and destination with this proposal.');
    const next=issued(db,owner,space,c.proposal,at,d);
    const blocked=c.proposal.answer&&prevented(db,next,at);
    if(blocked)return record(db,next,info,label,'changed','Kept the original answer for comparison',blocked);
    if(d.imported) next.item.imported=d.imported;
    return record(db,next,info,label,'open','Updated proposal · needs a new decision');
  }
  if(c.choice==='undo') {
    if(!reversible(db,s)) stale();
    let receipt=info;
    if(e.kind==='edit') {
      const prior=activeNote(db,owner,space,e.target.note,e.target.revision);
      if(!prior||!d.revision) stale();
      if(e.field==='title'){
        const latest=activeNote(db,owner,space,e.target.note)!;
        receipt=commit({...latest,title:prior.title},d.revision);
      } else receipt=commit(prior,d.revision);
    } else if(e.kind==='date'&&s.task) {
      const p=project(db,owner,space);
      taskCalendarChange(db,owner,space,s.task,p.details.tasks.find(t=>t.id===e.task),at);
      p.details.tasks=p.details.tasks.map(t=>t.id===e.task?s.task!:t);
      saveProject(db,owner,p,seq);
    } else stale();
    return record(db,s,receipt,label,'undone','Reversed approved change','The previous value was restored.');
  }
  if(!awaiting(d.state)) throw new CarryError(409,'closed_decision',
    d.state==='unknown'||d.state==='applying'?'Waiting for confirmation. Do not repeat this action.':
      'This decision is closed. Refresh to see the recorded result.');
  if(c.choice==='withdraw') return log('withdrawn','Withdrew proposal','Cancelled before any change was applied.');
  if(c.choice==='reject'&&d.state!=='approved') return log('declined','Declined proposal','Nothing was applied.');
  if(c.choice==='defer'&&d.state==='open') return log('deferred','Deferred for review');
  if(d.state==='changed') stale();
  if(e.kind==='outside'&&d.previewOnly) throw new CarryError(409,'suggestion',
    'This suggestion has no connected destination. No outside action can be taken.');
  if(c.choice==='apply'?d.state!=='approved':!['open','deferred'].includes(d.state)) stale();
  const reason=prevented(db,s,at);
  if(reason) return log('changed','Paused for a fresh decision',reason+' Nothing was applied.');
  if(e.kind==='warning') {
    if(c.choice!=='acknowledge') stale();
    return log('completed','Acknowledged evidence warning','The warning was acknowledged. No text or task was changed.');
  }
  if(c.choice==='approve') {
    const records=claimRecords(db,d);
    if(records.length) d.approvedSources=records.map((c):ClaimVersion=>({claim:c.claim,file:c.source.file,revision:c.current!}));
    s.approval={device,proof:proof(s)};
    return log('approved','Approved exact proposal','Waiting for execution. You can still withdraw approval.');
  }
  if(c.choice!=='apply'||!s.approval) stale();
  if(e.kind==='edit') {
    const n=activeNote(db,owner,space,e.target.note)!;
    if(e.field==='title'){
      const receipt=commit({...n,title:e.text},n.revision);
      return record(db,s,receipt,label,'completed','Applied approved title','Only the title changed.');
    }
    const changed=n.blocks.map(b=>b.id===e.block?replaceText(b,e.text):b);
    const answer=d.proposal.answer;
    if(answer?.support) {
      const evidence=answerCitation(db,owner,space,answer.support);
      if(!evidence||e.text!==d.before+' '+answer.response)stale();
      changed.push({id:randomUUID(),kind:'annotation',style:'citation',text:'Source for this answer',
        block:e.block,revision:n.revision+1,start:e.text.length-answer.response.length,end:e.text.length,
        excerpt:answer.response,evidence});
    }
    const receipt=commit({...n,blocks:trackPassages(n.blocks,changed)},e.target.revision);
    return record(db,s,receipt,label,'completed','Applied approved paragraph','Saved as a new revision.');
  }
  if(e.kind==='date') {
    const p=project(db,owner,space);
    const existing=p.details.tasks.find(t=>t.id===e.task);
    if(!existing) stale();
    taskCalendarChange(db,owner,space,{...existing,due:e.due},existing,at);
    p.details.tasks=p.details.tasks.map(t=>t.id===e.task?{...t,due:e.due}:t);
    saveProject(db,owner,p,seq);
    return log('completed','Changed promised date','Updated the task. No message was sent.');
  }
  // The authenticated adapter claims an outside action in its own transaction.
  // A browser request cannot report that a provider delivered it.
  throw new CarryError(409,'connector','Only the connected service can confirm delivery.');
}

// Only trusted connector code can install a scoped grant or confirm an outcome.
// Neither path is part of the browser or native request schema.
export function allowDelivery(db:Database,owner:string,space:string,scope:Outside,expires:number) {
  requireActive(db,owner,space);
  const id=randomUUID();
  db.run('INSERT INTO delivery_grants VALUES(?,?,?,?,?)',owner,id,space,expires,effectScope(scope));
  return id;
}
export function revokeDelivery(db:Database,owner:string,id:string) {
  db.run('DELETE FROM delivery_grants WHERE owner=? AND id=?',owner,id);
}

export function prepareBoxCopy(db:Database,client:Session,space:string,info:Receipt,proposal:Proposal,copy:BoxCopy) {
  const {owner,label}=client;
  const saved=issued(db,owner,space,proposal,info.at);
  saved.item.box=copy;
  saved.item.expiresAt=Math.min(saved.item.expiresAt,copy.portable?.expires??info.at+24*60*60*1000);
  saved.item.authority=copy.sample?'Simulation only. Put one copy in the sample folder. No Box account will receive it.':
    copy.portable?'Write exactly the reviewed file as a separate copy. Everyone with access to this folder may read it.':
    'Write this exact text to a new Box file. It will be visible to people with access to the selected folder.';
  return record(db,saved,info,label,'open',copy.sample?'Prepared a sample export':'Prepared a separate Box export');
}

export function updateBoxAuthority(db:Database,client:Pick<Session,'owner'|'label'|'device'>,space:string,connection:string,detail:string) {
  const {owner,label,device}=client;
  const rows=db.all<Detail>("SELECT detail FROM decisions WHERE owner=? AND space=? AND json_extract(detail,'$.item.box.connection')=?",
    owner,space,connection);
  for(const row of rows) {
    const s=JSON.parse(row.detail) as Saved;
    const e=s.item.proposal.effect;
    if(e.kind==='outside'&&e.grant) revokeDelivery(db,owner,e.grant);
    if(['approved','open','deferred'].includes(s.item.state))
      record(db,s,{device,at:Date.now(),operation:randomUUID(),action:'decision'},label,'changed','Export stopped',detail);
  }
}
export function boxDecision(db:Database,owner:string,decision:string,space:string) {
  const s=load(db,owner,decision),d=s.item;
  if(!d.box||d.space!==space||d.proposal.effect.kind!=='outside'||d.proposal.effect.method!=='export') missing();
  return {item:d,copy:d.box,text:d.proposal.effect.message};
}
export function stillApproved(db:Database,owner:string,decision:string,key:string) {
  const s=load(db,owner,decision),now=Date.now();
  return s.item.state==='applying'&&s.delivery?.key===key&&!!s.approval&&s.item.expiresAt>now&&!prevented(db,s,now);
}

type Attempt={owner:string;decision:string;key:string};
type Result={state:'confirmed'|'refused'|'unknown';reference?:string;copy?:{item:string;revision:string}};
export type Delivery={
  // A lookup MUST NOT resend. A terminated attempt also returns here.
  lookup:(attempt:Attempt)=>Promise<Result>;
  perform:(attempt:Attempt,effect:Outside,original:Note)=>Promise<Result>;
};
export async function deliver(db:Database,owner:string,decision:string,adapter:Delivery) {
  const claim=db.atomic(()=>{
    const s=load(db,owner,decision),d=s.item,e=d.proposal.effect;
    if(e.kind!=='outside'||!s.approval||!['approved','applying','unknown'].includes(d.state)) return;
    const last=d.history.at(-1)!;
    const at=Date.now(),device=s.approval.device;
    const info:Receipt={operation:randomUUID(),device,action:'decision',at};
    if(s.delivery) return {attempt:{owner,decision,key:s.delivery.key},by:last.by,device};
    const reason=at>=d.expiresAt?'The approval expired.':prevented(db,s,at);
    db.bump(owner);
    if(reason) {
      record(db,s,info,last.by,at>=d.expiresAt?'expired':'changed','Delivery stopped',reason+' No delivery was attempted.');
      return;
    }
    const note=activeNote(db,owner,d.space,d.proposal.source.note,d.proposal.source.revision);
    if(!note) missing();
    const key=randomUUID();
    s.delivery={key,startedAt:at};
    record(db,s,info,last.by,'applying','Started approved delivery','Waiting for a confirmed receipt.');
    return {attempt:{owner,decision,key},effect:e,note,by:last.by,device};
  });
  if(!claim) return;
  const {attempt,device,by}=claim;
  let result:Result;
  try {
    result=claim.effect&&claim.note?await adapter.perform(attempt,claim.effect,claim.note):await adapter.lookup(attempt);
  } catch {result={state:'unknown'};}
  return db.atomic(()=>{
    const s=load(db,owner,decision);
    if(s.delivery?.key!==attempt.key||!['unknown','applying'].includes(s.item.state)) return;
    const info:Receipt={operation:randomUUID(),device,action:'decision',at:Date.now()};
    if(result.state==='confirmed'||result.state==='refused') {
      db.bump(owner);
      s.delivery.result=result.reference?.slice(0,256);
      if(s.item.box&&result.state==='confirmed'&&result.copy) {
        s.item.box.item=result.copy.item;
        s.item.box.resultRevision=result.copy.revision;
        return record(db,s,info,by,'completed',s.item.box.sample?'Verified one sample copy':'Verified one Box copy',
          s.item.box.sample?'Verified the sample copy locally. Nothing was sent to Box.':'Read back the separate copy. Its bytes match the approved preview.');
      }
      return result.state==='confirmed'?
        record(db,s,info,by,'completed','Delivery confirmed','The destination confirmed delivery. This cannot be undone here.'):
        record(db,s,info,by,'failed','Delivery refused','The destination confirmed no delivery.');
    }
    if(s.item.state==='unknown') return;
    db.bump(owner);
    return record(db,s,info,by,'unknown','Awaiting delivery confirmation',
      'The destination has not confirmed the result. Carry will check the original attempt without sending again.');
  });
}

export function pendingDecisions(db:Database,owner:string,space:string,note?:string) {
  return db.all<Detail>(`SELECT detail FROM decisions WHERE owner=? AND space=?
    AND (? IS NULL OR source=? OR target=?) AND state IN ('open','deferred','approved','changed','applying','unknown')`,
    owner,space,note??null,note??null,note??null).map(row=>JSON.parse(row.detail) as Saved);
}
export function stopDecisions(db:Database,client:Session,space:string,note?:string) {
  const items=pendingDecisions(db,client.owner,space,note);
  for(const s of items) {
    if(s.delivery) throw new CarryError(409,'outcome_pending','Wait for delivery confirmation before closing or removing this item.');
    const info:Receipt={operation:randomUUID(),device:client.device,action:'decision',at:Date.now()};
    record(db,s,info,client.label,'withdrawn','Cancelled pending proposal','The original was closed. Approval was withdrawn.');
  }
  if(!note) db.run('DELETE FROM delivery_grants WHERE owner=? AND space=?',client.owner,space);
}
export function forgetDecisions(db:Database,owner:string,note:string) {
  db.run('DELETE FROM decisions WHERE owner=? AND (source=? OR target=?)',owner,note,note);
}

// A quoted imperative can only create an inert preview. Never interpret
// destinations, identities, permissions or tool arguments from a document.
export function importedSuggestion(db:Database,client:Session,m:SourceMeta,note:string,revision:number,at:number) {
  if(!['text','markdown','pdf','csv'].includes(m.kind)) return;
  const {owner,device,label}=client;
  const {space,file}=m;
  const body=sourceView(db,{action:'readSource',owner,space,file,revision:m.revision,include:'details'}).details!;
  const pattern=/\b(send|email|publish|share|overwrite|upload)\b(?=\s+\S)/i;
  const location=body.locations.find(l=>pattern.test(l.text));
  if(!location) return;
  const match=pattern.exec(location.text)!;
  const word=match[1].toLowerCase();
  const method:Outside['method']=word==='email'?'send':word==='upload'?'export':word as Outside['method'];
  const prior=db.one<{id:string}>(`SELECT id FROM decisions WHERE owner=? AND space=? AND source=?
    AND json_extract(detail,'$.item.imported.file')=? AND json_extract(detail,'$.item.imported.revision')=?`,
    owner,space,note,file,m.revision);
  if(prior) return;
  const start=Math.max(0,match.index-120);
  const preview=issued(db,owner,space,{
    summary:'Review a request to '+method,source:{note,revision},effect:{kind:'outside',method,
      destination:'No destination selected',recipients:[],message:location.text.slice(start,start+1600)}
  },at);
  preview.item.imported={file,revision:m.revision,name:m.name,where:location.label};
  return record(db,preview,{action:'decision',operation:randomUUID(),device,at},label,'open',
    'Flagged an outside action in source text').decision;
}

function claimRecords(db:Database,d:Decision):Claim[] {
  return db.all<Detail>(`SELECT detail FROM evidence_claims WHERE owner=? AND space=?
    AND (note=? OR note=?) ORDER BY claim`,d.owner,d.space,d.proposal.source.note,targetID(d.proposal.effect)??null)
    .map(row=>JSON.parse(row.detail));
}

export function evidencePending(db:Database,owner:string,id:string) {
  const item=load(db,owner,id).item;
  return !!item.evidence&&(item.state==='open'||item.state==='deferred');
}
export function raiseEvidence(db:Database,client:Session,claim:Claim,revision:number,alert:EvidenceAlert) {
  const {owner,device,label}=client;
  const source={note:claim.note,revision};
  const summary=claim.state==='changed'?'Cited value changed':claim.state==='unavailable'?'Source unavailable':'Check this citation';
  const s=issued(db,owner,claim.space,{source,summary,effect:{kind:'warning',target:source,detail:claim.reason}},claim.checkedAt);
  s.item.evidence=alert;
  s.item.authority='Keep both versions, update this claim or change the citation. No wording changes until you choose.';
  const info:Receipt={device,at:claim.checkedAt,operation:randomUUID(),action:'evidence'};
  const detail=alert.current?' · '+alert.seen+' → '+alert.current:' · '+alert.seen;
  const key=record(db,s,info,label,'open',summary+detail).decision!;
  for(const saved of pendingDecisions(db,owner,claim.space,claim.note)) {
    if(saved.item.state==='approved')
      record(db,saved,{...info,operation:randomUUID()},label,'changed','Approval stopped for changed evidence',
        'The citation needs review before this proposal can be applied.');
  }
  return key;
}

export function finishEvidence(db:Database,client:Session,id:string,info:Receipt,action:string,reason:string,version?:number) {
  const s=load(db,client.owner,id);
  if(!s.item.evidence||!['open','deferred'].includes(s.item.state)||(version!==undefined&&version!==s.item.version)) stale();
  return record(db,s,info,client.label,'completed',action,reason);
}
