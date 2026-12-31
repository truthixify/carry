import {z} from 'zod';
import run from './tool-runtime.cjs';
import {CarryError} from './problem.ts';

const id=z.uuid().refine(v=>v===v.toLowerCase()),version=z.int().positive().max(2147483647);
const key=z.string().regex(/^[a-z][a-z0-9_]{0,31}$/).refine(v=>!['constructor','prototype'].includes(v));
const name=z.string().min(1).max(80),value=z.string().max(600),day=z.iso.date();
const note=z.strictObject({note:id,revision:version});
const source=note.extend({block:id,phrase:z.string().min(1).max(1000)});
const field=z.strictObject({id:key,label:name,type:z.enum(['text','date','time','integer','decimal','money','choice','link','flag']),
  required:z.boolean(),computed:z.boolean(),unit:z.string().max(16).optional(),unitFrom:key.optional(),
  choices:z.array(name).max(30).optional()});
const row=z.strictObject({id,version,day,rule:version,cells:z.record(key,value),source:source.optional()});
const rule=z.strictObject({version,from:day,cancels:version.optional(),formulas:z.record(key,z.string().min(1).max(320))});
const controls=z.strictObject({label:name,kind:z.enum(['set','toggle','add','multiply','append','duplicate']),
  field:key,value:value.optional()});
const view=z.strictObject({label:name,style:z.enum(['list','table','schedule']),sort:key,descending:z.boolean(),
  field:key.optional(),value:value.optional()});
const total=z.strictObject({label:name,field:key,group:key.optional()});
export const toolBook=z.strictObject({
  format:z.literal(1),title:z.string().min(1).max(120),kind:z.enum(['coursework','training','tutoring','orders','exams',
    'invoices','production','expenses','packing','applications','list']),zone:name,
  fields:z.array(field).min(1).max(24),rows:z.array(row).max(160),policies:z.array(rule).min(1).max(32),
  totals:z.array(total).max(12),actions:z.array(controls).max(12),views:z.array(view).max(12),
});
const result=z.strictObject({id,cells:z.record(key,value),notes:z.array(z.string().max(1400)).max(160)});
const sum=z.strictObject({label:name,group:value,unit:z.string().max(16),value:z.string().max(25)});
export const toolReport=z.strictObject({
  moves:z.array(z.strictObject({id,day,start:value.optional(),end:value.optional(),available:value.optional()})).max(160).optional(),
  rows:z.array(result).max(160),totals:z.array(sum).max(1920),
  dependencies:z.record(key,z.array(key).max(25)),advice:z.array(z.string().max(12_000)).max(320),
});
export const toolRequest=z.strictObject({
  action:z.literal('tool'),owner:id,operation:id,space:id,tool:id,device:id,
  version:z.int().nonnegative(),rule:z.int().nonnegative(),
  kind:z.enum(['preview','import','retry','reject','activate','edit','add','correct','remove','schema','policy','remap','reverse',
    'pause','resume','detach']),
  sources:z.array(note).min(1).max(12).refine(a=>new Set(a.map(x=>x.note)).size===a.length),
  book:toolBook,expected:toolReport,reason:z.string().trim().min(1).max(240),
  retroactive:z.literal(true).optional(),reverseOf:version.optional(),
});
export type ToolRequest=z.infer<typeof toolRequest>;
export type ToolBook=z.infer<typeof toolBook>;
export type ToolRow=z.infer<typeof row>;
export type ToolReport=z.infer<typeof toolReport>;
export type ToolLayout=Omit<ToolBook,'rows'>;
export type ToolState='preview'|'active'|'paused'|'detached';
export type ToolLine=ToolReport['rows'][number];
export type ToolDifference={id:string;before?:ToolRow;after?:ToolRow;prior?:ToolLine;next?:ToolLine};
export type ToolEvent={
  version:number;kind:ToolRequest['kind'];author:string;device:string;label:string;
  operation:string;at:number;reason:string;schema:number;rule:number;effective:string;zone:string;
  state:ToolState;retroactive:boolean;reverseOf?:number;rows:ToolDifference[];
  previous?:ToolLayout;oldSources?:ToolRequest['sources'];before:ToolReport['totals'];after:ToolReport['totals'];
};
export type Switchbook={
  id:string;space:string;state:ToolState;version:number;schema:number;rule:number;
  sources:ToolRequest['sources'];book:ToolBook;report:ToolReport;history:ToolEvent[];changed?:boolean;
};
type Result={ok:boolean;book?:ToolBook;report?:ToolReport;references?:Record<string,string[]>;issue?:{code:string;message:string;field?:string;row?:string}};
export function toolDay(zone:string,at:number) {
  try {
    const parts=new Intl.DateTimeFormat('en-CA',{timeZone:zone,calendar:'gregory',year:'numeric',month:'2-digit',day:'2-digit'}).formatToParts(at);
    return ['year','month','day'].map(t=>parts.find(p=>p.type===t)?.value).join('-');
  } catch {throw new CarryError(400,'tool','Choose a valid time zone for the register.');}
}
export function compute(input:unknown):Result {
  const result:Result=JSON.parse(run(JSON.stringify(input)));
  if(!result.ok)throw new CarryError(400,'tool',result.issue?.message??'Check this calculation.');
  return result;
}
export function calculate(book:ToolBook,mode:'calculate'|'review'='calculate'):ToolReport {
  toolDay(book.zone,Date.now());
  return toolReport.parse(compute({op:mode,book}).report);
}
export function template(kind:ToolBook['kind'],zone='UTC') {
  return toolBook.parse(compute({op:'blank',kind,zone}).book);
}
export function effective(book:ToolBook,day:string) {
  const cancelled=new Set(book.policies.map(p=>p.cancels));
  return book.policies.findLast(p=>!p.cancels&&!cancelled.has(p.version)&&p.from<=day)?.version??0;
}
