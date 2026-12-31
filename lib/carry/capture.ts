import { z } from 'zod';
import { sheet } from './paper.ts';
import { importSource } from './sources.ts';
import type { DeviceLabel } from './contract.ts';

const id=z.uuid();
const title=z.string().trim().max(200);
const text=z.string().max(100_000);
const file=importSource.pick({name:true,bytes:true,data:true,charset:true,sha256:true});
const content=z.discriminatedUnion('kind',[
  z.strictObject({kind:z.literal('text'),text:text.refine(s=>!!s.trim())}),
  z.strictObject({kind:z.literal('link'),url:z.string().trim().min(1).max(2048),text}),
  z.strictObject({kind:z.literal('file'),original:file,text}),
  z.strictObject({kind:z.literal('ink'),sheet:sheet.refine(p=>!p.removed),text}),
]);
export const clipRequest=z.strictObject({
  action:z.literal('clip'),owner:id,operation:id,clip:id,
  command:z.discriminatedUnion('kind',[
    z.strictObject({kind:z.literal('capture'),title,capturedAt:z.int().positive(),body:content,
      origin:z.enum(['typed','pasted','picked','drawing','camera','microphone','shared']),space:id.optional(),task:id.optional()}),
    z.strictObject({kind:z.literal('file'),space:id,task:id.optional()}),
    z.strictObject({kind:z.literal('delete')}),
  ]),
});
export const readClip=z.strictObject({action:z.literal('readClip'),owner:id,clip:id});
export type ClipRequest=z.infer<typeof clipRequest>;
export type ClipBody=z.infer<typeof content>;
export type Clip=Extract<ClipRequest['command'],{kind:'capture'}>;
export type CaptureMeta={
  id:string;title:string;kind:ClipBody['kind']|'photo'|'audio';origin:Clip['origin'];capturedAt:number;
  receivedAt:number;device:DeviceLabel;name?:string;bytes?:number;note?:string;space?:string;task?:string;
};
export type ClipView={meta:CaptureMeta;body:ClipBody};
export const clipTitle=(c:Clip)=>c.title.trim()||(c.body.kind==='file'?c.body.original.name:
  c.body.kind==='link'?c.body.url:c.body.text.trim().split('\n')[0]||'Handwritten note').slice(0,200).replace(/[\uD800-\uDBFF]$/,'');

const uploadDescriptor=z.strictObject({
  title,capturedAt:z.int().positive(),text,space:id.optional(),task:id.optional(),
  origin:z.enum(['typed','pasted','picked','drawing','camera','microphone','shared']),
  file:file.omit({data:true}).extend({bytes:z.int().positive().max(8*1024*1024),sha256:z.string().regex(/^[a-f0-9]{64}$/)}),
});
export const uploadRequest=z.strictObject({
  action:z.literal('uploadClip'),owner:id,device:id,transfer:id,clip:id,
  command:z.discriminatedUnion('kind',[
    z.strictObject({kind:z.literal('begin'),metadata:uploadDescriptor}),
    z.strictObject({kind:z.literal('part'),offset:z.int().min(0).max(8*1024*1024),hash:z.string().regex(/^[a-f0-9]{64}$/),
      data:z.string().min(4).max(262144)}),
    z.strictObject({kind:z.literal('finish'),metadata:uploadDescriptor}),
    z.strictObject({kind:z.literal('release'),stamp:id,received:z.int().min(0).max(8*1024*1024)}),
    z.strictObject({kind:z.literal('discard')})
  ])
});
export type UploadRequest=z.infer<typeof uploadRequest>;
export type UploadStatus={transfer:string;device:string;clip:string;offset:number;prefix:string;expires:number};
