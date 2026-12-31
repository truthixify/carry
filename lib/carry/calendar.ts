import { z } from 'zod';
import {sourceSpot} from './navigation.ts';
import { DateTime, IANAZone } from 'luxon';

const id=z.uuid();
const minute=z.int().min(0).max(1439);
const slot=z.int().min(0).max(100000);
const day=z.iso.date().refine(v=>v>='1900-01-01'&&v<='2199-12-31');
const zone=z.string().max(96).refine(v=>v==='UTC'||IANAZone.isValidZone(v));
export const calendarStamp=z.strictObject({
  day,zone,minute:minute.optional(),late:z.boolean().optional(),
});
export type CalendarStamp=z.infer<typeof calendarStamp>;

// An all-day entry stays a date. Only its boundary in the source time zone
// is needed for ordering or for the end of an all-day deadline.
export function calendarInstant(s:CalendarStamp,deadline=false):number {
  const local=DateTime.fromISO(s.day,{zone:s.zone});
  if(!local.isValid||local.toISODate()!==s.day) return NaN;
  if(s.minute===undefined) return (deadline?local.plus({days:1}):local).toMillis();
  const hour=Math.floor(s.minute/60),minute=s.minute%60;
  const value=local.set({hour,minute,second:0,millisecond:0});
  if(!value.isValid||value.toISODate()!==s.day||value.hour!==hour||value.minute!==minute) return NaN;
  const matches=value.getPossibleOffsets().map(v=>v.toMillis());
  return s.late?Math.max(...matches):Math.min(...matches);
}
const rule=z.strictObject({
  frequency:z.enum(['daily','weekly','monthly','yearly']),interval:z.int().min(1).max(100),
  weekdays:z.array(z.int().min(1).max(7)).max(7),count:z.int().positive().max(10000).optional(),
  until:day.optional(),monthEnd:z.boolean().optional()
}).refine(r=>new Set(r.weekdays).size===r.weekdays.length&&!(r.count&&r.until)
  &&(r.frequency==='weekly'||!r.weekdays.length)&&(!r.monthEnd||r.frequency==='monthly'));
const source=z.strictObject({
  calendar:z.string().trim().min(1).max(120),uid:z.string().trim().min(1).max(420),sequence:z.int().min(0),
  imported:z.int().positive(),fingerprint:z.string().regex(/^[0-9a-f]{64}$/)
});
export const calendarValue=z.strictObject({
  kind:z.enum(['task','class','exam','session','routine','rest','busy']),
  title:z.string().trim().min(1).max(240),goal:z.string().trim().max(1000),priority:z.int().min(0).max(2),
  start:calendarStamp,minutes:z.int().positive().max(10080),estimate:z.int().positive().max(40320),
  available:calendarStamp.optional(),due:calendarStamp.optional(),fixed:z.boolean(),split:z.boolean(),
  reminders:z.array(z.int().min(0).max(40320)).max(8),rule:rule.optional(),
  note:id.optional(),task:id.optional(),parent:id.optional(),needs:z.array(id).max(32),
  source:source.optional(),private:z.boolean()
}).superRefine((v,ctx)=>{
  function reject(message:string){ctx.addIssue({code:'custom',message});}
  for(const s of [v.start,v.available,v.due]) if(s&&!Number.isFinite(calendarInstant(s))) reject('Choose a valid local time.');
  if(v.available&&v.due&&calendarInstant(v.available)>=calendarInstant(v.due,true)) reject('Availability must come before the deadline.');
  if(v.rule?.until&&v.rule.until<v.start.day) reject('The last repeat cannot precede the first.');
  if(new Set(v.reminders).size!==v.reminders.length||new Set(v.needs).size!==v.needs.length) reject('Remove duplicates.');
  if(v.kind==='busy'&&!v.private) reject('Busy time must be private.');
  if(v.private&&(v.note||v.task||v.parent||v.needs.length)) reject('Keep private time separate from project content.');
  if(v.source&&!v.private) reject('Imported events must stay private.');
  if(v.rule?.frequency==='weekly'&&v.rule.weekdays.length&&!v.rule.weekdays.includes(DateTime.fromISO(v.start.day,{zone:'utc'}).weekday))
    reject('Include the first day of this series.');
  if(v.rule?.monthEnd&&DateTime.fromISO(v.start.day,{zone:'utc'}).endOf('month').toISODate()!==v.start.day)
    reject('Start on the last day of the month.');
  if(v.parent&&v.needs.includes(v.parent)) reject('Choose a different dependency from the parent task.');
});
export type CalendarValue=z.infer<typeof calendarValue>;

const target={id,space:id,version:z.int().nonnegative()};
export const calendarCommand=z.discriminatedUnion('kind',[
  z.strictObject({kind:z.literal('set'),...target,scope:z.enum(['series','once','future']),index:slot,
    value:calendarValue,original:calendarStamp.optional(),
    existingTask:z.strictObject({title:z.string().min(1).max(240),note:id.optional(),due:day.optional(),source:sourceSpot.optional(),
      suggestion:z.strictObject({job:id,version:z.int().positive()}).optional()}).optional()}),
  z.strictObject({kind:z.literal('status'),...target,index:slot,original:calendarStamp,
    status:z.enum(['open','done','skipped','cancelled']),next:z.string().trim().max(500)}),
  z.strictObject({kind:z.literal('remove'),...target}),
  z.strictObject({kind:z.literal('undo'),...target,change:id,companion:id.optional()}),
]);
export const calendarRequest=z.strictObject({
  action:z.literal('calendar'),owner:id,operation:id,command:calendarCommand,
  assistant:z.strictObject({policy:z.int().nonnegative(),reviewed:z.int().positive(),zone,day}).optional(),
  basis:z.record(id,z.int().positive()).refine(value=>Object.keys(value).length<=4000).optional()
});
export type CalendarWrite=z.infer<typeof calendarRequest>;
export type CalendarSegment={index:number;value:CalendarValue;original?:CalendarStamp};
export type CalendarStatus={index:number;original:CalendarStamp;at:number;status:'open'|'done'|'skipped'|'cancelled';next:string};
export type CalendarEntry={
  id:string;space:string;version:number;segments:CalendarSegment[];exceptions:CalendarSegment[];
  history:CalendarStatus[];changed:number;last?:string;removed?:boolean;
};

// Occurrence indices survive changes to the displayed time or date. Compute
// from the start of the segment, avoiding cumulative drift after February.
export function recurringDay(v:CalendarValue,n:number):string|undefined {
  if(n<0||!Number.isInteger(n)) return;
  if(n===0) return v.start.day;
  const r=v.rule;
  if(!r||r.count!==undefined&&n>=r.count) return;
  const start=DateTime.fromISO(v.start.day,{zone:'utc'});
  let when:DateTime;
  switch(r.frequency){
    case 'daily':when=start.plus({days:n*r.interval});break;
    case 'weekly':{
      const days=r.weekdays.length?[...r.weekdays].sort((a,b)=>a-b):[start.weekday];
      const startIndex=days.indexOf(start.weekday);
      if(startIndex<0)return;
      const ordinal=startIndex+n;
      const offset=Math.floor(ordinal/days.length)*7*r.interval+days[ordinal%days.length]-start.weekday;
      when=start.plus({days:offset});break;
    }
    case 'monthly':
      when=start.plus({months:n*r.interval});
      if(r.monthEnd)when=when.endOf('month');
      break;
    case 'yearly':when=start.plus({years:n*r.interval});break;
  }
  if(!when.isValid||when.year>2199)return;
  const date=when.toISODate()!;
  if(r.until&&date>r.until)return;
  return date;
}
export function scheduledStamp(item:CalendarEntry,index:number):CalendarStamp|undefined {
  const segment=item.segments.findLast(part=>part.index<=index);
  if(!segment) return;
  const day=recurringDay(segment.value,index-segment.index);
  if(day) return {...segment.value.start,day};
}
export function sameStamp(a:CalendarStamp|undefined,b:CalendarStamp|undefined){
  return !!a&&!!b&&a.day===b.day&&a.minute===b.minute&&a.zone===b.zone&&!!a.late===!!b.late;
}
