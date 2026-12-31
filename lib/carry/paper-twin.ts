import {z} from 'zod';

const id=z.uuid(),integer=z.int().nonnegative(),revision=integer.positive();
export const rowsOnPaper=8;
const index=integer.max(rowsOnPaper-1);
const mark=z.strictObject({
  index,seen:z.enum(['blank','tick','unclear']),confidence:integer.max(1000),
  choice:z.enum(['accept','review','skip','confirmed']),
});
const name=z.string().trim().min(1).max(240);
const scan={scan:id,version:revision};
const row={...scan,index};
export const paperRequest=z.strictObject({
  action:z.literal('paper'),owner:id,operation:id,space:id,
  command:z.discriminatedUnion('kind',[
    z.strictObject({kind:z.literal('issue'),batch:id,day:z.iso.date(),cursor:z.string().min(1).max(100),
      tasks:z.array(id).min(1).max(1000).refine(a=>new Set(a).size===a.length)}),
    z.strictObject({kind:z.literal('scan'),scan:id,page:id.optional(),file:id,revision:z.string().regex(/^[1-9]\d{0,29}$/),
      digest:z.string().regex(/^[a-f0-9]{64}$/),mapping:z.enum(['markers','manual','notebook']),
      marks:z.array(mark).max(rowsOnPaper).refine(a=>new Set(a.map(v=>v.index)).size===a.length),
      suggestions:z.array(name).max(30)}),
    z.strictObject({kind:z.literal('resolve'),...row,choice:z.enum(['complete','ignore']),
      current:revision.optional(),schedule:integer.optional(),title:name.optional()}),
    z.strictObject({kind:z.literal('undo'),...row}),
    z.strictObject({kind:z.literal('recheck'),...row}),
    z.strictObject({kind:z.literal('add'),...scan,task:id,title:name,
      due:z.iso.date().optional(),suggestion:integer.max(29).optional()}),
  ]),
});
export type PaperRequest=z.infer<typeof paperRequest>;
export type PaperRow={task:string;title:string;due?:string;note?:string;done:false;revision:number;schedule:number;generation?:number};
export type PrintPage={id:string;batch:string;space:string;day:string;edition:number;number:number;total:number;at:number;rows:PaperRow[]};
export type ComparedRow=z.infer<typeof mark>&{
  state:'blank'|'completed'|'already'|'removed'|'review'|'ignored'|'undone';
  reason:string;current?:number;schedule?:number;title?:string;byHand?:boolean;outdated?:boolean;
};
export type PaperChange={at:number;operation:string;label:string;index?:number;task?:string};
export type PaperScan={
  id:string;space:string;version:number;file:string;revision:string;digest:string;
  mapping:'markers'|'manual'|'notebook';page?:string;at:number;rows:ComparedRow[];
  suggestions:string[];added:{task:string;title:string;suggestion?:number}[];history:PaperChange[];
};
export type PaperLibrary={pages:PrintPage[];scans:PaperScan[]};
