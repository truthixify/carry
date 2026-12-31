import { z } from 'zod';
const id=z.uuid();
const bytes=z.int().min(0).max(32*1024*1024);
const hash=z.string().regex(/^[a-f0-9]{64}$/);
const transfer={transfer:id};
const proof={proof:hash};
export const chunkBytes=768*1024;
export const packageLimit=32*1024*1024;
export const packageItems=200;
const file=z.strictObject({path:z.string().min(1).max(900),bytes,digest:hash});
export const exportOptions=z.strictObject({
  format:z.enum(['pdf','editable']),space:id,note:id.optional(),revision:z.int().positive().optional(),
  annotations:z.boolean(),history:z.boolean(),audio:z.boolean(),transcripts:z.boolean(),privateNotes:z.boolean(),
}).refine(s=>(!s.revision||s.note)&&!(s.revision&&s.history)&&
  (s.format!=='pdf'||(!s.history&&!s.audio&&!s.transcripts))&&(!s.transcripts||s.audio));
export const transferRequest=z.strictObject({
  action:z.literal('portable'),owner:id,command:z.discriminatedUnion('kind',[
    z.strictObject({kind:z.literal('list')}),
    z.strictObject({kind:z.literal('start'),...transfer,title:z.string().trim().min(1).max(100),
      conflict:z.enum(['rename','keep']),files:z.array(file).min(1).max(packageItems)}),
    z.strictObject({kind:z.literal('upload'),...transfer,part:z.int().nonnegative().max(packageItems-1),
      offset:bytes,data:z.string().min(4).max(chunkBytes*4/3)}),
    z.strictObject({kind:z.literal('preview'),...transfer}),
    z.strictObject({kind:z.literal('export'),...transfer,options:exportOptions}),
    z.strictObject({kind:z.literal('download'),...transfer,...proof,offset:bytes}),
    z.strictObject({kind:z.literal('discard'),...transfer}),
  ]),
});
export const importRequest=z.strictObject({
  action:z.literal('importProject'),owner:id,operation:id,...transfer,...proof,
});
export type ImportRequest=z.infer<typeof importRequest>;
export type TransferRequest=z.infer<typeof transferRequest>;
export type ExportOptions=z.infer<typeof exportOptions>;
export type TransferCommand=TransferRequest['command'];
export type TransferPart=z.infer<typeof file>&{received:number};
export type Entry={path:string;result:string};
export type Report={
  entries:Entry[];warnings:string[];omissions:{reason:string;count:number}[];
  notes:number;versions:number;files:number;folders:number;tasks:number;citations:number;
  priorOmissions?:number;printPages?:number;pages:number;tables:number;annotations:number;links:number;
};
export type Transfer={
  id:string;kind:'import'|'pdf'|'editable';title:string;expires:number;received:number;bytes:number;
  space?:string;anchor?:string;conflict?:'keep'|'rename';parts?:TransferPart[];report?:Report;proof?:string;
  name?:string;digest?:string;options?:ExportOptions;
};
export type TransferReply={transfers?:Transfer[];transfer?:Transfer;data?:string;offset?:number;done?:boolean};
export function freshReport():Report {
  return {entries:[],warnings:[],omissions:[],notes:0,versions:0,files:0,folders:0,tasks:0,citations:0,pages:0,tables:0,annotations:0,links:0};
}
export function omit(report:Report,reason:string,count=1) {
  if(count<1) return;
  const item=report.omissions.find(o=>o.reason===reason);
  if(item) item.count+=count;
  else report.omissions.push({reason,count});
}
export function warning(report:Report,detail:string) {
  if(!report.warnings.includes(detail)) report.warnings.push(detail);
}
export function transferTitle(name:string) {
  return name.replace(/\.[^.]+$/,'').trim().slice(0,100)||'Imported project';
}
