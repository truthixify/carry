import type {UsageReport} from './usage.ts';
import { z } from 'zod';
import type { Account,Device } from './contract.ts';

const id=z.uuid(), reference=z.uuidv4();
export const languages=['en','fr','es','de','it','pt','ar','ja','zh','hi','yo'] as const;
export const transcriptionLanguages=['system','en','fr','de','es','it','pt','nl','multi'] as const;
export const responseLanguages=['en','fr','ar'] as const;
export const preference=z.strictObject({
  displayName:z.string().trim().min(1).max(80),
  zone:z.string().min(1).max(80).refine(value=>{
    try {return !!new Intl.DateTimeFormat('en',{timeZone:value}).resolvedOptions().timeZone}
    catch {return false}
  }),
  language:z.enum(languages),
  systemLanguage:z.boolean().optional(),
  clock:z.enum(['system','h12','h23']).optional(),
  responseLanguage:z.enum(['system',...responseLanguages]).optional(),
  transcription:z.enum(transcriptionLanguages).optional(),
  weekStarts:z.enum(['Monday','Sunday','Saturday']),
  dateFormat:z.enum(['medium','short','long']),
});
export type Preferences=z.infer<typeof preference>;
export const settingsRequest=z.strictObject({
  action:z.literal('account'),
  change:z.discriminatedUnion('kind',[
    z.strictObject({kind:z.literal('status'),reference}),
    z.strictObject({kind:z.literal('deviceRemoval'),check:z.string().regex(/^[A-Za-z0-9_-]{43}$/)}),
    z.strictObject({kind:z.literal('read')}),
    z.strictObject({kind:z.literal('export'),owner:id}),
    z.strictObject({kind:z.literal('personalCopy'),owner:id,revision:z.int().nonnegative(),
      spaces:z.array(id).max(200).refine(ids=>new Set(ids).size===ids.length),
      history:z.boolean(),audio:z.boolean(),inbox:z.boolean()}),
    z.strictObject({kind:z.literal('copyBytes'),owner:id,copy:id,offset:z.int().nonnegative().max(32*1024*1024)}),
    z.strictObject({kind:z.literal('discardCopy'),owner:id,copy:id}),
    z.strictObject({kind:z.literal('save'),owner:id,version:z.int().min(0),profile:preference}),
    z.strictObject({kind:z.literal('prepare'),owner:id,reference}),
    z.strictObject({kind:z.literal('cancel'),owner:id,reference}),
    z.strictObject({kind:z.literal('review'),owner:id,reference}),
    z.strictObject({kind:z.literal('remove'),owner:id,reference,revision:z.int().min(0),
      removeOwnedProjects:z.literal(true),confirmation:z.literal('DELETE')}),
  ]),
});
export type AccountChange=z.infer<typeof settingsRequest>['change'];
export type RemovalStep={
  part:'workspace'|'provider'|'workers'|'index'|'backups';
  state:'removed'|'waiting'|'running'|'retry'|'retained';
  updated:number;
  reviewBy:number;
};
export type RemovalReceipt={
  removedAt:number;expires:number;workerReview:boolean;providerReview:boolean;backupReview:boolean;
  steps?:RemovalStep[];
};
export type PersonalInventory={
  revision:number;includes:{history:boolean;audio:boolean;inbox:boolean};
  projects:{id:string;counts:{
    notes:number;versions:number;annotations:number;citations:number;pages:number;originals:number;recordings:number;
    calendar:number;focus:number;tools:number;voice:number;practice:number;lecture:number;decisions:number;
    sheets:number;scans:number;latestNote?:number;
  }}[];
  unfiled:{items:number;originals:number;recordings:number};
};
export type PersonalCopy={
  inventory?:PersonalInventory;
  id:string;expires:number;created:number;bytes:number;digest:string;
  projects:number;notes:number;versions:number;originals:number;recordings:number;tools:number;pages:number;
  omissions:{reason:string;count:number}[];
};
export type PersonalPart={offset:number;data:string;done:boolean};
export type AccountInfo={
  transcriptionLanguages?:typeof transcriptionLanguages;
  responseLanguages?:typeof responseLanguages;
  limits?:UsageReport;
  available?:{id:string;title:string;sequence:number}[];verifiedUntil?:number;
  owner:string;identity:Account['identity'];device:string;revision:number;version:number;profile:Preferences;
  devices:Device[];usage:{projects:number;notes:number;versions:number;files:number;fileBytes:number;clips:number;
    reviews:number;pending:number;shared:number;guest:number;offers:number;transfers:number;connections:number};
  fresh?:boolean;
  personal?:{createdAt:string;spaces:{title:string;notes:number}[];files:{name:string;bytes:number;mime:string}[]};
};
