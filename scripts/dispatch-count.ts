import {remoteAllowed} from '../lib/carry/resource-limits.ts';
import { z } from 'zod';
import { maxBody, type CheckMode } from '../lib/carry/contract.ts';
import type { Binding, Capacity, Contact, Provisioner } from '../lib/carry/personal-worker.ts';
import type { Ledger } from './worker-ledger.ts';

const reservation=z.strictObject({
  status:z.enum(['idle','provisioning','capacity','disabled','retired']),
  request:z.strictObject({name:z.string().regex(/^carry-[a-f0-9]{22}$/),binding:z.uuid(),
    lease:z.uuid(),ceiling:z.int().positive()}).optional(),
});
const work=z.strictObject({ticket:z.uuid(),lease:z.uuid(),until:z.int().positive(),text:z.string().min(1).max(maxBody)});
const answer=z.strictObject({ticket:z.uuid(),words:z.int().nonnegative(),characters:z.int().positive()});

export type CountInput={ticket:string;text:string;until:number};
export type CountWorker={
  mode:CheckMode;
  prepare:Provisioner;
  run:(target:Binding,ceiling:number,input:CountInput)=>Promise<unknown>;
};

// The operator holds the provider login. The service picks the assignment,
// filters permissions and owns each revision. Never let the caller supply a
// worker name, a job payload or a checkpoint to a dispatch request.
export async function dispatchCount(ledger:Ledger,owner:string,limits:Capacity,worker:CountWorker) {
  if(!remoteAllowed('worker'))return 'disabled';
  const {mode}=worker;
  const {request,status}=reservation.parse(await ledger({action:'reserve',owner,limits,mode}));
  if(!request) return status;
  const {name,binding,lease,ceiling}=request;
  const target={name,binding};
  let contact:Contact='unavailable';
  if(remoteAllowed('worker') && Date.now()<limits.until && ceiling<=limits.perWorkerCents && ceiling<=limits.totalCents) {
    try {contact=await worker.prepare(target,ceiling);}
    catch {contact='unavailable';}
  }
  const confirmed=await ledger({action:'report',owner,limits,binding,lease,status:contact});
  if(contact!=='ready' || confirmed!=='ready') return contact==='ready'?'unavailable':contact;
  const scope={owner,mode,...target,until:limits.until};
  const job=work.nullable().parse(await ledger({action:'claim',...scope}));
  if(!job) return 'idle';
  const {text,...run}=job;
  let result;
  try {
    if(!remoteAllowed('worker') || Date.now()>=run.until || run.until>limits.until) throw new Error();
    const response=answer.parse(await worker.run(target,ceiling,{ticket:run.ticket,text,until:run.until}));
    if(response.ticket!==run.ticket || response.characters>text.length || response.words>response.characters)
      throw new Error();
    result={words:response.words,characters:response.characters};
  } catch {
    await ledger({action:'finish',...scope,run});
    return 'unavailable';
  }
  const accepted=await ledger({action:'finish',...scope,run,result});
  return accepted===true?'done':'cancelled';
}
