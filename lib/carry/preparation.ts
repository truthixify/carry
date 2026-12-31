import { z } from 'zod';
import {sourceSpot,type SourceSpot} from './navigation.ts';
import type { CheckMode, DeviceLabel } from './contract.ts';
import type { SourceMeta } from './sources.ts';

const version=z.int().nonnegative();
const job={job:z.uuid(),version};
const zone=z.string().min(1).max(80).refine(value=>{
  if(!/^[A-Za-z][A-Za-z_+\-/0-9]*$/.test(value)) return false;
  try {new Intl.DateTimeFormat('en',{timeZone:value});return true;} catch {return false;}
});
export const preparationRequest=z.strictObject({
  action:z.literal('prepareSession'),owner:z.uuid(),operation:z.uuid(),
  command:z.discriminatedUnion('kind',[
    z.strictObject({kind:z.literal('schedule'),space:z.uuid(),file:z.uuid(),revision:z.string().regex(/^\d{1,30}$/),
      selection:sourceSpot.optional(),followRevision:z.literal(true).optional(),policy:version,runAt:z.int().nonnegative(),zone,minutes:z.int().min(10).max(120),
      outcome:z.string().trim().min(1).max(160).regex(/^[^\x00-\x1F\x7F]+$/)}),
    z.strictObject({kind:z.literal('permission'),version,enabled:z.boolean()}),
    z.strictObject({kind:z.literal('cancel'),...job}),
    z.strictObject({kind:z.literal('makeTask'),...job,note:z.uuid().optional()}),
    z.strictObject({kind:z.literal('linkTask'),...job,cursor:z.string().min(1).max(100),task:z.uuid(),source:sourceSpot}),
    z.strictObject({kind:z.literal('reviseDeadline'),...job,cursor:z.string().min(1).max(100),
      task:z.uuid(),calendarVersion:z.int().positive(),previous:z.iso.date(),day:z.iso.date(),source:sourceSpot}),
    z.strictObject({kind:z.literal('reviseTask'),...job,cursor:z.string().min(1).max(100),
      task:z.uuid(),previous:sourceSpot,source:sourceSpot,title:z.string().trim().min(1).max(240).regex(/^[^\x00-\x1F\x7F]+$/)}),
    z.strictObject({kind:z.literal('retry'),...job,policy:version}),
    z.strictObject({kind:z.literal('review'),...job,choice:z.enum(['keep','dismiss','reopen'])}),
  ]),
});
export type PreparationRequest=z.infer<typeof preparationRequest>;
export type Plan={steps:{minutes:number;instruction:string}[]; reason:string;
  source:SourceSpot;where:string;quote:string;deadline?:string;caution?:string};
export type Attempt={
  id:string;started:number;ended?:number;contact?:number;checkpointAt?:number;
  state:'running'|'stopped'|'prepared'|'committed';message?:string;
  ceilingCents:number;inputBytes:number;outputBytes:number;storageBytes:number;
  meter?:{start?:number;end:number;observedAt:number;later:boolean};
  reads:number;cpuMs?:number;elapsedMs?:number;renewals:number;resumed?:boolean;
};
export type PreparationMode=CheckMode|'workspace';
export type Preparation={
  id:string;version:number;space:string;file:string;revision:string;provider:SourceMeta['provider'];
  selection?:SourceSpot;followRevision?:true;previousRevision?:string;
  mode:PreparationMode;minutes:number;outcome:string;scheduledAt:number;requestedBy:DeviceLabel;
  runAt:number;zone:string;expires:number;next?:number;ceilingCents:number;attempts:Attempt[];
  state:'waiting'|'running'|'blocked'|'cancelled'|'failed'|'review'|'finished';
  progress:string;retryable?:boolean;plan?:Plan;completedAt?:number;choice?:'keep'|'dismiss';task?:string;linkedSource?:SourceSpot;
};
export type Schedule={
  enabled:boolean;version:number;mode?:PreparationMode;until?:number;ceilingCents?:number;jobs:Preparation[];taskCreation?:true;taskRevision?:true;taskLink?:true;deadlineRevision?:true;deadlineChoice?:true;passageChoice?:true;
};

export const statusNames:Record<Preparation['state'],string>={
  waiting:'Scheduled',running:'Preparing',blocked:'On hold',cancelled:'Cancelled',failed:'Couldn’t prepare',
  review:'Ready for review',finished:'Finished',
};
export function eligibleBrief(file:Pick<SourceMeta,'kind'>) {
  return ['markdown','text','pdf','csv'].includes(file.kind);
}
