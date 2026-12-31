import { z } from 'zod';
import type { SourceMeta, SourceView } from './sources.ts';

const id=z.uuid();
const rev=z.int().min(1);
const role=z.enum(['viewer','commenter','editor']);
const text=z.string().min(1).max(6000).refine(s=>!!s.trim());
const cutoff=z.int().positive();
const imported=z.strictObject({
  label:z.string().trim().min(1).max(100),origin:z.string().trim().min(1).max(240),when:cutoff.optional(),
});
const scope=z.strictObject({
  space:id,note:id.optional(),recipient:id,role:z.enum(['viewer','commenter','editor','transfer']),
  expires:cutoff,files:z.boolean(),downloads:z.boolean(),recordings:z.boolean(),history:z.boolean(),feedback:z.boolean(),
});
const access=z.strictObject({invitation:id,version:rev});
const aim={space:id,note:id,access:access.optional()};
const anchor=z.strictObject({block:id,revision:rev,start:z.int().min(0),end:rev,quote:z.string().min(1).max(16000)});
const item={...aim,thread:id};
export const previewShare=z.strictObject({action:z.literal('previewShare'),owner:id,scope});
export const sharingList=z.strictObject({action:z.literal('sharing'),owner:id});
export const sharedContent=z.strictObject({
  action:z.literal('sharedContent'),owner:id,space:id,access:access.optional(),note:id.optional(),
  revision:rev.optional(),file:z.strictObject({id,revision:z.string().min(1).max(160),download:z.boolean()}).optional(),
});
export const collaborate=z.strictObject({
  action:z.literal('collaborate'),owner:id,operation:id,
  command:z.discriminatedUnion('kind',[
    z.strictObject({kind:z.literal('invite'),scope,proof:z.string().regex(/^[a-zA-Z0-9_-]{43}$/)}),
    z.strictObject({kind:z.literal('respond'),access,choice:z.enum(['accept','decline','takeOwnership'])}),
    z.strictObject({kind:z.literal('role'),access,role}),
    z.strictObject({kind:z.literal('withdraw'),access}),
    z.strictObject({kind:z.literal('leave'),access}),
    z.strictObject({kind:z.literal('question'),...aim,anchor,text,imported:imported.optional(),publish:z.boolean()}),
    z.strictObject({kind:z.literal('reply'),...item,text}),
    z.strictObject({kind:z.literal('correct'),...item,message:id,version:rev,text}),
    z.strictObject({kind:z.literal('status'),...item,version:rev,resolved:z.boolean()}),
    z.strictObject({kind:z.literal('reattach'),...item,version:rev,anchor}),
    z.strictObject({kind:z.literal('edit'),...aim,access,block:id,base:rev,text:z.string().max(100000)}),
  ]),
});
export type Scope=z.infer<typeof scope>;
export type Role=Scope['role'];
export type Access=z.infer<typeof access>;
export type SharedRead=z.infer<typeof sharedContent>;
export type Collaboration=z.infer<typeof collaborate>;
export type Command=Collaboration['command'];
export type Anchor=z.infer<typeof anchor>&{detached?:boolean};
export type Post={
  id:string;by:string;at:number;text:string;imported?:z.infer<typeof imported>;
  corrections?:{at:number;text:string}[];
};
export type ThreadEvent={
  at:number;by:string;label:string;anchor?:Anchor;
};
export type Thread={
  id:string;note:string;space:string;anchor:Anchor;resolved:boolean;version:number;publish:boolean;
  messages:Post[];history:ThreadEvent[];
};
export type State='invited'|'joined'|'declined'|'withdrawn'|'left'|'expired'|'transferred';
export type SharePlan={
  scope:Scope;title:string;items:{id:string;title:string;revision:number}[];
  attachments:Pick<SourceMeta,'file'|'name'|'revision'|'kind'|'bytes'>[];excluded:number;
  threads:number;proof:string;
};
export type Invitation=Access&{
  direction:'sent'|'received';address:string;state:State;role:Role;expires:number;
  space:string;note?:string;summary?:string;permissions?:Pick<Scope,'files'|'downloads'|'recordings'|'history'|'feedback'>;
  counts?:{notes:number;files:number;threads:number};
};
export type Sharing={address:string;invitations:Invitation[]};
export type SharedParagraph={id:string;kind:'text'|'section';text:string};
export type Room={
  title:string;role:Role|'owner';me:string;space:string;items:SharePlan['items'];
  selected?:{
    id:string;title:string;revision:number;latest:number;versions:number[];blocks:SharedParagraph[];
    sheets:{label:string;preview:string}[];threads:Thread[];
    attachments:SharePlan['attachments'];hidden:number;history:boolean;downloads:boolean;
    editedBy?:string;
  };
  source?:SourceView;
};
export const roleNames={viewer:'Viewer',commenter:'Commenter',editor:'Editor',transfer:'New owner',owner:'Owner'};
export function canComment(role:Room['role']) {return ['owner','editor','commenter'].includes(role);}
export function sharingDefaults() {
  return {files:false,downloads:false,recordings:false,history:false,feedback:false};
}
export function latestText(post:Post) {return post.corrections?.at(-1)?.text??post.text;}
export function selectAnchor(paragraph:SharedParagraph,revision:number,start:number,end:number):Anchor {
  const quote=paragraph.text.slice(start,end);
  return {block:paragraph.id,revision,start,end,quote};
}
