import {z} from 'zod';
import {assistanceAllowed} from './assistant-policy.ts';

const id=z.uuid(),version=z.int().positive();
const text=(n:number)=>z.string().trim().min(1).max(n).refine(s=>s.isWellFormed());
const retention=z.union([z.literal(1),z.literal(7),z.literal(30)]);
const fact=z.strictObject({
  id,question:text(240),aliases:z.array(text(240)).max(5),statement:text(1200),source:text(240),
});
const publication=z.strictObject({
  title:text(100),facts:z.array(fact).min(1).max(20).refine(a=>new Set(a.map(v=>v.id)).size===a.length),
  expires:z.int().positive(),policy:z.enum(['published','owner']),days:retention,
});
const guest={code:id,edition:version,operation:id};
const writer={room:id,version,operation:id};
const recipients=z.array(id).min(1).max(50).refine(a=>new Set(a).size===a.length);
const decision={...writer,group:id,revision:version,recipients};
export const officeRequest=z.strictObject({
  action:z.literal('office'),owner:id,command:z.discriminatedUnion('kind',[
    z.strictObject({kind:z.literal('list')}),
    z.strictObject({kind:z.literal('studio'),room:id}),
    z.strictObject({kind:z.literal('locate'),group:id,revision:version}),
    z.strictObject({kind:z.literal('visit'),code:id}),
    z.strictObject({kind:z.literal('publish'),operation:id,room:id,space:id,version:z.int().nonnegative(),value:publication}),
    z.strictObject({kind:z.literal('pause'),...writer}),
    z.strictObject({kind:z.literal('revoke'),...writer}),
    z.strictObject({kind:z.literal('ask'),...guest,question:text(1600),days:retention,personal:z.boolean()}),
    z.strictObject({kind:z.literal('forget'),...guest,question:id}),
    z.strictObject({kind:z.literal('flag'),...guest,question:id}),
    z.strictObject({kind:z.literal('remove'),...writer,question:id}),
    z.strictObject({kind:z.literal('moderate'),...writer,member:id,base:version,choice:z.enum(['block','unblock','mute','unmute','report','clear'])}),
    z.strictObject({kind:z.literal('draft'),...decision,answer:text(1600),source:id.optional()}),
    z.strictObject({kind:z.literal('split'),...decision}),
    z.strictObject({kind:z.literal('approve'),...decision}),
    z.strictObject({kind:z.literal('send'),...decision}),
    z.strictObject({kind:z.literal('decline'),...decision}),
  ]),
});
export type OfficeRequest=z.infer<typeof officeRequest>;
export type OfficeCommand=OfficeRequest['command'];
export type OfficeFacts=z.infer<typeof publication>;
export type OfficeFact=OfficeFacts['facts'][number];
export type Published=OfficeFacts&{edition:number};
export type VisitorAnswer={
  id:string;at:number;expires:number;question:string;state:'queued'|'cited'|'answered'|'declined';
  reply?:string;source?:string;fact?:string;sent?:number;flag?:boolean;
};
export type VisitorPage={code:string;board:Published;own:VisitorAnswer[]};
export type Participant={id:string;version:number;label:string;blocked:boolean;muted:boolean;reported:boolean};
export type OfficeQuestion=VisitorAnswer&{member:string;group?:string};
export type OfficeGroup={
  id:string;revision:number;state:'open'|'draft'|'approved'|'partial'|'sent'|'declined';
  answer?:string;source?:string;approved?:number;questions:OfficeQuestion[];
};
export type OfficeRoom={
  id:string;space:string;version:number;edition:number;state:'active'|'paused'|'revoked'|'expired';
  title:string;expires:number;open:number;
};
export type OfficeStudio=OfficeRoom&{
  code?:string;board?:Published;members:Participant[];groups:OfficeGroup[];individual:OfficeQuestion[];held:boolean;
};
export type OfficeReply={
  owner:string;device:string;at:number;operation?:string;
  rooms?:OfficeRoom[];studio?:OfficeStudio;visit?:VisitorPage;
};
export function phrase(q:string) {
  return q.normalize('NFC').trim().replace(/\s+/gu,' ').replace(/[?？]+$/u,'').trim();
}
// A designated question or alias must match the published wording. Requests
// about an individual's circumstances always wait for a person.
export function answerFrom(board:Published,question:string,personal:boolean) {
  if(!assistanceAllowed('office')||personal||board.policy!=='published'||/\b(exception|extensions?|extend|late|waiv\w*|unless|if|permission|excused?|my|me|i|we|our|change|accommodation)\b/iu.test(question))return;
  const key=phrase(question);
  if(!key)return;
  const matches=board.facts.filter(f=>[f.question,...f.aliases].some(q=>phrase(q)===key));
  if(matches.length===1)return matches[0];
}
