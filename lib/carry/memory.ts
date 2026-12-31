import {z} from 'zod';
import type {Hit} from './navigation.ts';

const id=z.uuid();
const positive=z.int().positive(),offset=z.int().nonnegative();
const span={space:id,start:offset,end:offset};
export const memoryLink=z.discriminatedUnion('kind',[
  z.strictObject({kind:z.literal('note'),...span,note:id,revision:positive,block:id}),
  z.strictObject({kind:z.literal('comment'),...span,note:id,revision:positive,thread:id,version:positive,message:id}),
  z.strictObject({kind:z.literal('file'),...span,file:id,revision:z.string().regex(/^[0-9]{1,30}$/),part:offset}),
]).refine(v=>v.end>v.start&&v.end-v.start<=1200);
const proof=z.string().regex(/^[A-Za-z0-9_-]{43}$/);
const change={operation:id,version:offset};
const project={space:id};
const query={spaces:z.array(id).min(1).max(12),query:z.string().trim().min(1).max(240)};
const keep=z.union([z.literal(1),z.literal(7),z.literal(30),z.literal(90)]);
const duration=z.int().min(5).max(180);
export const memoryRequest=z.strictObject({
  action:z.literal('memory'),owner:id,
  command:z.discriminatedUnion('kind',[
    z.strictObject({kind:z.literal('list')}),
    z.strictObject({kind:z.literal('inspect'),fact:id}),
    z.strictObject({kind:z.literal('exact'),...query}),
    z.strictObject({kind:z.literal('related'),...query,...change,consent:z.literal(true)}),
    z.strictObject({kind:z.literal('pin'),...change,link:memoryLink,proof,days:keep}),
    z.strictObject({kind:z.literal('keep'),...change,fact:id,days:keep}),
    z.strictObject({kind:z.literal('forget'),...change,fact:id}),
    z.strictObject({kind:z.literal('exclude'),...change,...project,excluded:z.boolean()}),
    z.strictObject({kind:z.literal('pause'),...change,paused:z.boolean()}),
    z.strictObject({kind:z.literal('prefer'),...change,...project,minutes:duration.nullable()}),
    z.strictObject({kind:z.literal('index'),...change,fact:id,consent:z.literal(true),storeTextProof:proof.optional()}),
    z.strictObject({kind:z.literal('check'),...change,consent:z.literal(true)}),
  ]),
});
export type MemoryRequest=z.infer<typeof memoryRequest>;
export type MemoryLink=z.infer<typeof memoryLink>;
export type MemoryFact={id:string;link:MemoryLink;proof:string;at:number;expires:number;lastUse?:number};
export type LengthChoice={space:string;minutes:number;at:number};
export type MemoryPolicy={
  version:number;paused:boolean;excluded:string[];preferences:LengthChoice[];facts:MemoryFact[];
};
export type MemoryMark={
  id:string;space:string;kind:MemoryLink['kind'];at:number;expires:number;lastUse?:number;
  state:'current'|'unavailable'|'excluded';index:'off'|'sending'|'sent'|'visible'|'removing';
  title?:string;where?:string;size?:number;indexedAt?:number;checkedAt?:number;mayStoreText?:boolean;
};
export type MemoryCatalog={
  version:number;stamp:string;paused:boolean;excluded:string[];preferences:LengthChoice[];
  answerCitation?:true;connected:boolean;storesText?:true;remainingCharacters?:number;remainingRequests?:number;removing:number;
};
export type MemoryResult={
  hit:Hit;link:MemoryLink;proof:string;fact?:string;reason:string;score?:number;
};
export type MemoryPage={
  owner:string;device:string;catalog:MemoryCatalog;facts:MemoryMark[];results?:MemoryResult[];clarify?:string;
  notice?:string;operation?:string;checked:number;workspaceCursor?:string;
};
