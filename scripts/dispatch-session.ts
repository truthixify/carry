import {remoteAllowed} from '../lib/carry/resource-limits.ts';
import { readFileSync,mkdirSync } from 'node:fs';
import { join } from 'node:path';
import { stripTypeScriptTypes } from 'node:module';
import { setTimeout as delay } from 'node:timers/promises';
import { z } from 'zod';
import type { Binding,Capacity,Contact,Provisioner } from '../lib/carry/personal-worker.ts';
import type { CheckMode } from '../lib/carry/contract.ts';
import { leaseSchema,workSchema,responseSchema,type Work } from '../lib/carry/preparation-run.ts';
import { invoke,privateProgram } from './count-process.ts';
import type { SpriteRequest } from './sprite-provider.ts';
import type { Ledger } from './worker-ledger.ts';

const taken=z.discriminatedUnion('status',[
  z.strictObject({status:z.enum(['idle','capacity','unavailable'])}),
  z.strictObject({status:z.literal('waiting'),at:z.int().positive()}),
  z.strictObject({status:z.literal('reserved'),run:leaseSchema,cutoff:z.int().positive(),
    request:z.strictObject({name:z.string().regex(/^carry-[0-9a-f]{22}$/),binding:z.uuid(),lease:z.uuid(),ceiling:z.int().positive()})}),
]);
export type SessionWorker={
  mode:CheckMode;prepare:Provisioner;
  meter?:(scope:Binding,ceiling:number)=>Promise<number|undefined>;
  run:(scope:Binding,ceiling:number,input:Work,confirm:()=>Promise<boolean>)=>Promise<unknown>;
};
function program() {
  const file=(path:string)=>readFileSync(new URL(path,import.meta.url),'utf8');
  return stripTypeScriptTypes(file('../lib/carry/brief.ts'))+'\n'+file('./prepare-brief.mjs');
}
export function privatePlanner(org:string,organization:string,send:SpriteRequest,until:number):SessionWorker {
  return {...privateProgram<Work>(org,organization,send,until,program()),async meter(scope,ceiling) {
    if(Date.now()>=until||!/^carry-[a-f0-9]{22}$/.test(scope.name)) return;
    const r=await send('GET','/'+scope.name);
    if(r.status===404) return;
    if(!r.ok) return;
    const raw=await r.json(),v=raw.data??raw;
    if(v.name!==scope.name||v.external_group_id!==scope.binding||v.organization!==organization||
       v.url_settings?.auth!=='sprite'||v.url_settings?.private_access!=='admins'||
       v.spend_limit?.amount_cents!==ceiling) return;
    const value=v.spend_limit.month_spend_cents;
    return typeof value==='number'&&Number.isFinite(value)&&value>=0?value:undefined;
  }};
}
export function simulatedPlanner(directory:string):SessionWorker {
  const code=program();
  return {
    mode:'simulation',prepare:async()=>'ready',
    async run(scope,_,input,confirm) {
      if(!/^carry-[a-f0-9]{22}$/.test(scope.name)||!(await confirm())) throw new Error();
      const home=join(directory,scope.name);
      mkdirSync(home,{recursive:true,mode:0o700});
      return JSON.parse(await invoke(process.execPath,['--input-type=module','-e',code],input,
        Math.min(15_000,input.until-Date.now()),{HOME:home,NODE_ENV:'test'}));
    },
  };
}

export async function reconcileUsage(ledger:Ledger,owner:string,worker:SessionWorker) {
  if(worker.mode!=='private'||!worker.meter) return 'idle';
  const scope=z.strictObject({name:z.string().regex(/^carry-[a-f0-9]{22}$/),binding:z.uuid(),ceiling:z.int().positive()})
    .nullable().parse(await ledger({action:'usageTarget',owner}));
  if(!scope) return 'idle';
  const end=await worker.meter(scope,scope.ceiling);
  if(end===undefined) return 'waiting';
  return await ledger({action:'sessionUsage',owner,binding:scope.binding,end})?'updated':'idle';
}

// Bounded one-shot process. No Fly login is installed on the public service.
// Waiting never provisions a worker. Recheck the due item after each wake.
export async function dispatchSession(ledger:Ledger,owner:string,limits:Capacity,worker:SessionWorker,wait=false) {
  if(!remoteAllowed('worker'))return 'capacity';
  const take=async()=>taken.parse(await ledger({action:'takeSession',owner,mode:worker.mode,limits}));
  let picked=await take();
  while(picked.status==='waiting'&&wait) {
    if(picked.at>=limits.until||Date.now()>=limits.until) return 'waiting';
    await delay(Math.max(10,Math.min(picked.at-Date.now(),60000)));
    if(!remoteAllowed('worker'))return 'capacity';
    picked=await take();
  }
  if(picked.status!=='reserved') return picked.status;
  const {run,request,cutoff}=picked;
  const {name,binding,lease,ceiling}=request;
  const scope={name,binding};
  if(run.owner!==owner||run.binding!==binding||ceiling>limits.perWorkerCents||ceiling>limits.totalCents||cutoff>limits.until)
    throw new Error('The selected worker exceeds its authorization.');
  const renew=async()=>remoteAllowed('worker')&&Date.now()<cutoff&&await ledger({action:'renewSession',run})===true;
  const stop=async(reason:'capacity'|'unavailable'|'invalid')=>
    await ledger({action:'failSession',run,reason})===true?reason:'cancelled';
  const timer=setInterval(()=>{void renew().catch(()=>{});},20000);
  try {
    // Fly only exposes an estimated aggregate. Keep both readings so the
    // client never presents their difference as an itemized invoice.
    const measure=()=>worker.meter?.(scope,ceiling).catch(()=>undefined);
    const before=await measure();
    let status:Contact='unavailable';
    if(await renew()) {
      try {status=await worker.prepare(scope,ceiling);} catch {status='unavailable';}
    }
    const confirmed=await ledger({action:'report',owner,limits,binding,lease,status});
    if(status!=='ready'||confirmed!=='ready') return stop(status==='capacity'?'capacity':'unavailable');
    if(!(await renew())) return 'cancelled';
    const input=workSchema.nullable().parse(await ledger({action:'loadSession',run}));
    if(!input) return 'held';
    if(input.attempt!==run.attempt||input.until>cutoff||input.until<=Date.now()) return stop('invalid');
    let response;
    if(!remoteAllowed('worker')||Date.now()>=cutoff)return stop('capacity');
    try {response=await worker.run(scope,ceiling,input,renew);} catch {return stop('unavailable');}
    const value=responseSchema.safeParse(response);
    if(!value.success||value.data.ticket!==input.ticket||value.data.attempt!==run.attempt) return stop('invalid');
    if(!(await renew())) return 'cancelled';
    const after=await measure();
    const meter=worker.mode==='private'?{start:before,end:after}:undefined;
    if(await ledger({action:'recordSession',run,result:value.data,meter})!==true) return 'held';
    // On transport loss repeat only the idempotent commit. Never rerun a
    // paid operation to infer whether its receipt was lost.
    const publish=()=>ledger({action:'publishSession',run});
    let accepted;
    try {accepted=await publish();} catch {accepted=await publish();}
    return accepted===true?'review':'held';
  } finally {clearInterval(timer);}
}
