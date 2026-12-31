import { z } from 'zod';
import {sourceSpot} from './navigation.ts';
import type { ClaimVersion, EvidenceAlert } from './evidence.ts';
import type { BoxCopy } from './box.ts';
import type { DeviceLabel } from './contract.ts';

const id=z.uuid();
const version=z.int().positive();
const reference=z.strictObject({note:id,revision:version});
const label=z.string().trim().min(1).max(240);
const text=z.string().max(100_000);
const action=z.discriminatedUnion('kind',[
  z.strictObject({kind:z.literal('edit'),target:reference,block:id,text,field:z.literal('title').optional()}),
  z.strictObject({kind:z.literal('warning'),target:reference,detail:z.string().trim().min(1).max(2000)}),
  z.strictObject({kind:z.literal('date'),task:id,due:z.iso.date(),previous:z.iso.date().nullable()}),
  z.strictObject({kind:z.literal('outside'),method:z.enum(['send','share','publish','export','overwrite']),
    destination:label,recipients:z.array(label).max(30),message:z.string().max(2000),grant:id.optional()}),
]);
const answer=z.strictObject({
  item:id,format:z.enum(['explanation','headline','citation','exercise','card']),block:id,
  prompt:z.string().trim().min(1).max(1000),response:z.string().max(6000),
  sources:z.array(z.strictObject({claim:id,file:id,revision:z.string().regex(/^[0-9]{1,30}$/)})).max(100).optional(),
  support:z.strictObject({source:sourceSpot,proof:z.string().regex(/^[A-Za-z0-9_-]{43}$/),fact:id.optional()}).optional(),
  voice:z.strictObject({turn:id,edition:z.int().positive().max(40)}).optional(),
  clip:id.optional(),thread:z.strictObject({id,version,message:id}).optional(),
  evidence:z.strictObject({claim:id,file:id,revision:z.string().regex(/^[0-9]{1,30}$/)}).optional(),
  seconds:z.int().min(0).max(86400),
}).refine(a=>!!a.response.trim()||!!a.clip);
const proposal=z.strictObject({source:reference,summary:label,effect:action,answer:answer.optional()}).superRefine((p,ctx)=>{
  const e=p.effect;
  const invalid=()=>ctx.addIssue({code:'custom',message:'Check the answer and its destination.'});
  if(e.kind==='edit'&&e.field==='title'){
    if(!p.answer||p.answer.format!=='headline'||!e.text.trim()||e.text.trim()!==e.text||e.text.length>200)invalid();
  }
  if(!p.answer)return;
  if(p.answer.support&&(p.answer.format!=='explanation'||!p.answer.sources||e.kind!=='edit'||
     !p.answer.response.trim()||p.answer.response!==p.answer.response.trim()))invalid();
  if((e.kind!=='edit'&&e.kind!=='warning')||p.source.note!==e.target.note||p.source.revision!==e.target.revision||
     (e.kind==='edit'&&p.answer.block!==e.block)||(p.answer.format==='headline')!==(e.kind==='edit'&&e.field==='title')||
     (p.answer.format==='citation')!==!!p.answer.evidence)invalid();
});
const expected={decision:id,version};
export const decisionRequest=z.strictObject({
  action:z.literal('decision'),operation:id,owner:id,space:id,
  command:z.discriminatedUnion('kind',[
    z.strictObject({kind:z.literal('prepare'),proposal}),
    z.strictObject({kind:z.literal('amend'),...expected,proposal}),
    z.strictObject({kind:z.literal('respond'),...expected,
      choice:z.enum(['approve','apply','acknowledge','reject','defer','withdraw','undo'])}),
    z.strictObject({kind:z.literal('notice'),decision:id,version,state:z.enum(['read','dismissed','archived','unread'])}),
  ]),
});
export type DecisionRequest=z.infer<typeof decisionRequest>;
export type DecisionCommand=DecisionRequest['command'];
export type DecisionChoice=Extract<DecisionCommand,{kind:'respond'}>['choice'];
export type Proposal=z.infer<typeof proposal>;
export type Effect=Proposal['effect'];
export type Reference=Proposal['source'];
export type DecisionState='open'|'deferred'|'approved'|'applying'|'unknown'|'completed'|'declined'|
  'withdrawn'|'failed'|'expired'|'changed'|'undone';
export type NoticeState='unread'|'read'|'dismissed'|'archived';
export type DecisionEvent={
  id:string; at:number; by:DeviceLabel; label:string; state:DecisionState; version:number;
  revision?:number;
};
export type Decision={
  id:string; owner:string; space:string; version:number; createdAt:number; expiresAt:number;
  proposal:Proposal; before?:string; sourceTitle:string; targetTitle:string; authority:string;
  state:DecisionState; notice:NoticeState; history:DecisionEvent[];
  box?:BoxCopy;
  evidence?:EvidenceAlert; approvedSources?:ClaimVersion[];
  imported?:{file:string;revision:string;name:string;where:string};
  outcome?:string; revision?:number; reversible?:boolean; previewOnly?:boolean;
};

export const decisionStatus:Record<DecisionState,string>={
  open:'Needs review',deferred:'Deferred',approved:'Approved · waiting',applying:'In progress',
  unknown:'Outcome unconfirmed',completed:'Completed',declined:'Declined',withdrawn:'Withdrawn',
  failed:'Failed',expired:'Expired',changed:'Changed · review again',undone:'Reversed',
};
export function needsReview(d:Decision) {
  return ['open','deferred','approved','applying','unknown','changed'].includes(d.state);
}
export function inToday(d:Decision) {
  return ['open','approved','changed','unknown'].includes(d.state);
}
export function decisionTitle(effect:Effect) {
  switch(effect.kind) {
    case 'edit':return effect.field==='title'?'Change title':'Replace paragraph';
    case 'warning':return 'Evidence warning';
    case 'date':return 'Change promised date';
    case 'outside':return effect.method.slice(0,1).toUpperCase()+effect.method.slice(1);
  }
}
