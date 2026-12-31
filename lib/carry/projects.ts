import { z } from 'zod';
import { sheetRegion } from './paper.ts';
import { sourceSpot, type Checkpoint } from './navigation.ts';
import type { CaptureMeta } from './capture.ts';
import type { Thread } from './sharing.ts';
import type { Claim } from './evidence.ts';
import type { BoxLink, BoxOption } from './box.ts';
import { linkedFile, type SourceFile, type SourceMeta } from './sources.ts';
import type { Decision } from './decisions.ts';
import type { Account, DeviceLabel, Note, Space } from './contract.ts';

const id = z.uuid();
const label = z.string().trim().min(1).max(100);
const due = z.iso.date().optional();
const tags = z.array(z.string().trim().min(1).max(32)).max(24)
  .refine(values=>new Set(values.map(v=>v.toLowerCase())).size===values.length);
const priority = z.enum(['low','normal','high']);
const folder = z.strictObject({id, title:label});
const task = z.strictObject({id, title:z.string().trim().min(1).max(240), due, done:z.boolean(), note:id.optional(),source:sourceSpot.optional(),
  ink:sheetRegion.optional()}).refine(t=>!t.ink||!!t.note);
const filing = z.strictObject({folder:id.optional(),tags,pinned:z.boolean(),private:z.boolean()});
const fields = z.strictObject({title:label,goal:z.string().trim().max(500),priority,due,tags});
export const portableOrganization=fields.omit({title:true}).extend({
  pinned:z.boolean(),folders:z.array(folder).max(200),tasks:z.array(task).max(2000),items:z.record(id,filing),
});
const scope = {space:id, note:id.optional()};
const cursor = z.string().min(1).max(100);
const purpose = z.enum(['copy','move','export','archive','trash','erase']);
const preview = {proof:z.string().regex(/^[a-zA-Z0-9_-]{43}$/)};
export const overview = z.strictObject({action:z.literal('inventory'),owner:id,...scope,purpose,destination:id.optional()});
export const exportRequest = z.strictObject({action:z.literal('exportProject'),owner:id,...scope,cursor,...preview});
export const projectChange = z.strictObject({
  action:z.literal('organize'), owner:id, operation:id, space:id, cursor,
  change:z.discriminatedUnion('kind',[
    z.strictObject({kind:z.literal('details'),...fields.shape}),
    z.strictObject({kind:z.literal('pin'),pinned:z.boolean()}),
    z.strictObject({kind:z.literal('shift'),direction:z.enum(['up','down'])}),
    z.strictObject({kind:z.literal('folder'),folder}),
    z.strictObject({kind:z.literal('unfile'),folder:id}),
    z.strictObject({kind:z.literal('file'),note:id,...filing.shape}),
    z.strictObject({kind:z.literal('task'),task,removeInk:z.literal(true).optional()}),
    z.strictObject({kind:z.literal('dropTask'),task:id}),
    z.strictObject({kind:z.literal('copy'),note:id.optional(),destination:id,title:label,...preview}),
    z.strictObject({kind:z.literal('move'),note:id,destination:id,...preview}),
    z.strictObject({kind:z.literal('archive'),...preview}),
    z.strictObject({kind:z.literal('restore'),note:id.optional()}),
    z.strictObject({kind:z.literal('trash'),note:id.optional(),...preview}),
    z.strictObject({kind:z.literal('erase'),note:id.optional(),confirm:z.literal('DELETE'),...preview}),
    z.strictObject({kind:z.literal('finishRemoval'),note:id.optional()}),
  ]),
});
export type ProjectCommand = z.infer<typeof projectChange>;
export type ProjectChange = ProjectCommand['change'];
export type Overview = z.infer<typeof overview>;
export type ProjectFields = z.infer<typeof fields>;
export type Folder = z.infer<typeof folder>;
export type ProjectTask = z.infer<typeof task>;
export type Filing = z.infer<typeof filing>;
export type Organization = Omit<ProjectFields,'title'> & {
  pinned:boolean; folders:Folder[]; tasks:ProjectTask[]; items:Record<string,Filing>;
};
export type Activity = {
  id:string; space:string; at:number; label:string; by:DeviceLabel; decision?:string; note?:string; revision?:number;calendar?:string;calendarVersion?:number;calendarIndex?:number;
};
export type Closed = {
  space:string; note?:string; title:string; state:'archived'|'trash'|'removing';
  at:number; recoverUntil?:number; count:number;
};
export type Library = {
  inkTasks?:boolean;
  mergeHistory?:boolean;
  profile?:{version:number;values:import('./settings.ts').Preferences};
  tools?:import('./switchbook.ts').Switchbook[];
  paper?:import('./paper-twin.ts').PaperLibrary;
  practice?:import('./practice.ts').PracticeCard[];
  lectures?:import('./lecture.ts').LectureMarker[];
  memory?:import('./memory.ts').MemoryCatalog;
  voice?:import('./voice.ts').VoiceIndex[];speech?:import('./voice.ts').SpeechAccess;
  packs?:import('./offline.ts').PackStatus[];
  alerts?:import('./alerts.ts').AlertBox;
  focus?:import('./focus.ts').FocusRecord[];calendar?:import('./calendar.ts').CalendarEntry[]; schedule?:import('./preparation.ts').Schedule; checkpoints?:Checkpoint[]; pendingInvitations?:number; captures?:CaptureMeta[]; closed:Closed[]; activity:Activity[]; decisions?:Decision[]; files?:SourceFile[]; claims?:Claim[]; box?:BoxLink[]; boxOptions?:BoxOption[];boxInspection?:true;boxVerification?:true};
export type Inventory = {
  space:string; title:string; state:'active'|Closed['state']; note?:string; purpose:Overview['purpose'];
  cursor:string; proof:string; destination?:string; destinationTitle?:string;
  items:{id:string;title:string;revision:number;excluded:boolean;trashed:boolean}[];
  pages:number; files:number; originals?:SourceMeta[]; tasks:number; reviews:number; pending:number;
  external:number; excluded:number; recoverUntil?:number;
};
export type ProjectExport = {
  format:'carry-project'; version:1; exportedAt:number; project:Space; notes:Note[]; files?:SourceMeta[]; threads?:Thread[];
};

export function emptyOrganization():Organization {
  return {goal:'',priority:'normal',tags:[],pinned:false,folders:[],tasks:[],items:{}};
}
export function filingFor(space:Space|undefined,note:string):Filing {
  return space?.organization?.items[note] ?? {tags:[],pinned:false,private:false};
}

export function projectTitle(spaces:Space[],s:Space) {
  return spaces.some(other=>other.id!==s.id && other.title===s.title) ? s.title+' · '+s.id.slice(0,6) : s.title;
}

export function projectNotes(data:Account,space:Space,query='') {
  const terms=query.trim().toLocaleLowerCase().split(/\s+/);
  const folders=new Map(space.organization?.folders.map(f=>[f.id,f.title]));
  return data.notes.filter(n=>{
    if(n.space!==space.id) return false;
    const item=filingFor(space,n.id);
    const text=[n.title,space.title,space.organization?.goal,...(space.organization?.tags??[]),
      folders.get(item.folder??''),...item.tags,...n.blocks.flatMap(b=>linkedFile(b)&&!data.library?.files?.some(m=>m.space===space.id&&m.file===b.file)?[]:searchBlock(b)),
      ...n.pages?.filter(p=>!p.removed).map(p=>p.label)??[]].join(' ').toLocaleLowerCase();
    return terms.every(term=>text.includes(term));
  }).sort((a,b)=>Number(filingFor(space,b.id).pinned)-Number(filingFor(space,a.id).pinned)||b.updatedAt-a.updatedAt);
}

export function searchBlock(b:Note['blocks'][number]):string[] {
  const values = [b.text,b.name,b.title,b.caption,b.excerpt];
  if(b.kind==='table' && Array.isArray(b.rows)) values.push(...b.rows.flat());
  if(b.kind==='list' && Array.isArray(b.items)) values.push(...b.items);
  return values.filter((x):x is string=>typeof x==='string');
}

export function dueTasks(data:Account,day:string,space?:string) {
  return data.spaces.filter(s=>!space||s.id===space).flatMap(s=>
    (s.organization?.tasks??[]).filter(t=>!t.done && t.due && t.due<=day &&
      (!t.note||data.notes.some(n=>n.id===t.note && n.space===s.id))).map(task=>({space:s,task}))
  ).sort((a,b)=>a.task.due!.localeCompare(b.task.due!));
}
