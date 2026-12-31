import { z } from 'zod';
import type { DeviceLabel } from './contract.ts';

const id=z.uuid();
const offset=z.int().nonnegative();
const revision=z.int().positive();
const span={start:offset,end:offset};
export const sourceSpot=z.strictObject({
  file:id,revision:z.string().regex(/^[0-9]{1,30}$/),part:offset,...span,
});
export type SourceSpot=z.infer<typeof sourceSpot>;
export const searchKinds=['all','project','note','tag','task','comment','file','link','transcript'] as const;
export const searchRequest=z.strictObject({
  action:z.literal('searchWorkspace'),owner:id,query:z.string().trim().max(240),
  spaces:z.array(id).max(200).optional(),kind:z.enum(searchKinds),
  scope:z.enum(['active','archived','both']),from:offset.optional(),until:offset.optional(),
  skip:offset.max(1_000_000).optional(),
});
export const passageRequest=z.strictObject({action:z.literal('passage'),owner:id,space:id,source:sourceSpot});
export const checkpointRequest=z.strictObject({
  action:z.literal('checkpoint'),owner:id,space:id,operation:id,previous:id.optional(),
  position:z.strictObject({
    note:id,revision,block:id,...span,source:sourceSpot.optional(),task:id.optional(),
    question:z.strictObject({kind:z.enum(['thread','annotation']),id}).optional(),
    activity:z.string().trim().min(1).max(200),next:z.string().trim().min(1).max(500),
  }).optional(),
});
export const resumeRequest=z.strictObject({action:z.literal('resume'),owner:id,space:id,checkpoint:id});
export type CheckpointRequest=z.infer<typeof checkpointRequest>;
export type Position=NonNullable<CheckpointRequest['position']>;
export type ResumeRequest=z.infer<typeof resumeRequest>;
export type SearchRequest=z.infer<typeof searchRequest>;
export type Phrase={before:string;match:string;after:string};
export type Hit={
  space:string;project:string;archived:boolean;kind:Exclude<SearchRequest['kind'],'all'>;
  title:string;where:string;excerpt:Phrase;at:number;note?:string;revision?:number;
  block?:string;start?:number;end?:number;task?:string;thread?:string;source?:SourceSpot;
  file?:string;fileRevision?:string;comment?:string;message?:string;threadVersion?:number;
};
export type SearchPage={hits:Hit[];more:boolean;notices:{space:string;title:string;reason:string}[]};
export type Passage={
  source:SourceSpot;state:'current'|'older'|'unavailable'|'removed'|'moved'|'unindexed';
  access:'project'|'archive'|'none';reason:string;title?:string;where?:string;excerpt?:Phrase;current?:string;
};
export type Checkpoint={
  id:string;space:string;at:number;device:string;project:string;state:'ready'|'archived'|'removed'|'changed';
  reason:string;title?:string;position?:Position;section?:string;task?:string;question?:string;
};
export type ReturnPoint={checkpoint:Checkpoint;passage?:Passage;excerpt?:Phrase};
export function excerpt(text:string,start:number,end:number,context=60):Phrase {
  let from=Math.max(0,start-context),to=Math.min(text.length,end+context);
  // Keep the requested range intact. Cutting its context between a
  // surrogate pair makes the entire JSON reply unreadable on Apple clients.
  if(from>0 && /[\uDC00-\uDFFF]/.test(text[from]))from--;
  if(to<text.length && /[\uDC00-\uDFFF]/.test(text[to]))to++;
  return {before:(from?'…':'')+text.slice(from,start),match:text.slice(start,end),
    after:text.slice(end,to)+(to<text.length?'…':'')};
}
export function excerptText(value:Phrase) {return value.before+value.match+value.after;}
export function openQuestions(note:import('./contract.ts').Note) {
  return note.blocks.filter(b=>b.kind==='annotation'&&b.style==='question'&&!b.resolved&&!b.detached);
}
