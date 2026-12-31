import type {CalendarWrite} from './calendar.ts';
import type {Database} from './database.ts';
import {authorize,type Identity} from './identity.ts';
import {canonical} from './document.ts';
import {projectItems,requireActive} from './library-store.ts';
import {boxProvider,BoxUnavailable,type BoxProvider} from './box-adapter.ts';
import {boxPolicies,selectedPolicy} from './box-bindings.ts';
import {holdBox} from './box-store.ts';
import {fileVersion} from './source-store.ts';
import type {PreparationRequest} from './preparation.ts';
import {deadlineSource,fetchJob,preparationLink,reconcilePreparations,revisedTask,linkedTask,revisedDeadline,stopJob,validSource,type ReviewProof} from './preparation-store.ts';
import {CarryError,missing,stale} from './problem.ts';

// Review can happen days after the worker's read. Check metadata, never the
// file body, and verify the same owner, operation, job and connection again
// at commit. Dismissal and exact delivery retries need no provider access.
export async function prepareSessionReview(db:Database,mode:Identity,token:string,req:PreparationRequest|CalendarWrite,
  provider:BoxProvider=boxProvider):Promise<ReviewProof|undefined> {
  const {owner,operation,command}=req;
  if(command.kind!=='set'&&command.kind!=='makeTask'&&command.kind!=='reviseTask'&&command.kind!=='linkTask'&&command.kind!=='reviseDeadline'&&(command.kind!=='review'||command.choice==='dismiss'))return;
  if(command.kind==='set'&&!command.existingTask?.suggestion)return;
  const c=command;
  function observe() {
    const client=authorize(db,token,mode);
    if(client.owner!==owner)missing();
    if(db.one('SELECT 1 FROM operations WHERE owner=? AND id=?',owner,operation))return;
    const job=c.kind==='set'?deadlineSource(db,owner,c):fetchJob(db,owner,c.job);
    if(!job)missing();
    if(c.kind!=='set') {
      requireActive(db,owner,job.space);
      if(job.version!==c.version||!job.plan||!validSource(db,owner,job))stale();
      if(c.kind==='reviseTask'||c.kind==='linkTask'||c.kind==='reviseDeadline') {
        if(client.identity!=='workos'||!['iPhone','iPad'].includes(client.label))missing();
        if(c.kind==='linkTask')linkedTask(db,owner,job,c);
        else if(c.kind==='reviseDeadline')revisedDeadline(db,owner,job,c);
        else revisedTask(db,owner,job,c);
      } else if(c.kind==='makeTask') {
        if(job.state!=='finished'||job.choice!=='keep'||job.task)stale();
        if(c.note&&projectItems(db,owner,job.space,c.note)[0].deleted)missing();
      } else if(job.state!==(c.choice==='reopen'?'finished':'review'))stale();
    }
    if(job.provider==='local')return;
    const link=preparationLink(db,owner,job);
    if(!link||(!link.sample&&client.identity!=='workos'))missing();
    return {client,job,link,bytes:fileVersion(db,owner,job.space,job.file,job.revision).bytes};
  }
  const initial=db.atomic(observe);
  if(!initial)return;
  const {link}=initial,binding=canonical(link);
  function recheck() {
    const current=observe();
    if(current&&binding!==canonical(current.link))stale();
    return current;
  }
  const permitted=()=>link.sample||!!selectedPolicy(boxPolicies(owner),link);
  let problem:BoxUnavailable['reason']|'changed'|undefined;
  try {
    if(!permitted())throw new BoxUnavailable('revoked');
    const remote=await provider(db,owner,link);
    if(!db.atomic(recheck))return;
    if(!permitted())throw new BoxUnavailable('revoked');
    const item=await remote.inspect();
    if(item.item!==link.item||item.revision!==link.revision||item.size!==initial.bytes)problem='changed';
  } catch(error) {
    if(error instanceof CarryError)throw error;
    problem=error instanceof BoxUnavailable?error.reason:'unavailable';
  }
  if(!permitted())problem='revoked';
  const reason=problem;
  const live=db.atomic(()=>{
    const current=recheck();
    if(!current)return false;
    if(reason==='changed') {
      stopJob(db,owner,current.job,'blocked','The Box file changed after preparation. Refresh and compare before making a new request.');
    } else if(reason&&reason!=='unavailable') {
      holdBox(db,current.client,current.link,reason);
      reconcilePreparations(db,owner);
    }
    return true;
  });
  if(!live)return;
  if(reason==='unavailable')throw new CarryError(503,'box_unavailable','Box could not confirm this revision. Your review is still open. Try again.');
  if(reason)throw new CarryError(409,'brief_changed','The Box file or access changed. Refresh the brief before making a new request.');
  return {reviewed:initial.job.id,version:initial.job.version,operation,owner,binding,at:Date.now()};
}
