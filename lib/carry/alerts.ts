import {z} from 'zod';
import {IANAZone} from 'luxon';

const id=z.uuid(),number=z.int().nonnegative(),version=number.min(1);
const zone=z.string().max(96).refine(v=>v==='UTC'||IANAZone.isValidZone(v));
const day=z.iso.date().refine(v=>v>='1900-01-01'&&v<='2199-12-31');
const minute=number.max(1439),snooze=version.max(180);
const weekdays=z.array(version.max(7)).max(7).refine(v=>new Set(v).size===v.length);
const devices=z.array(id).max(20).refine(v=>new Set(v).size===v.length);
const categories=z.enum(['wake','brief','task','calendar','deadline','focus','practice','offline','sync','job','question','access']);
const delivery=z.enum(['inbox','immediate','digest','muted']);
const preference=z.strictObject({
  modes:z.partialRecord(categories,delivery),devices,
  quiet:z.array(z.strictObject({day:version.max(7),start:minute,end:minute}).refine(v=>v.start!==v.end)).max(7)
    .refine(v=>new Set(v.map(q=>q.day)).size===v.length),
  zone,travels:z.boolean(),digest:minute,lead:number.max(40320),snooze,
  muted:z.array(id).max(500),grouped:z.array(id).max(500),privatePreview:z.boolean(),sound:z.boolean(),
  badge:z.boolean(),center:z.boolean(),alarmTimer:z.boolean(),
}).refine(v=>!v.grouped.some(k=>v.muted.includes(k)));
const schedule=z.strictObject({
  kind:z.enum(['wake','morning','evening','reminder','departure']),
  title:z.string().trim().min(1).max(140),day,minute,zone,late:z.boolean(),travels:z.boolean(),
  weekdays,count:version.max(3650).optional(),until:day.optional(),snooze,devices,
  spaces:z.array(id).max(100),alarm:z.boolean(),overrideQuiet:z.boolean(),
}).refine(s=>s.devices.length>0&&(!s.until||s.until>=s.day)&&
  (!s.alarm||s.kind==='wake')&&(!s.overrideQuiet||s.alarm)&&
  (!(s.until||s.count)||!!s.weekdays.length));
export const occurrence=z.strictObject({
  origin:z.enum(['message','schedule','agenda','deadline','timer']),id,version,index:number.max(21991231),lead:number.max(40320),
});
const report=z.strictObject({
  checked:version,permission:z.enum(['undecided','denied','allowed','quiet','unavailable']),
  alarms:z.enum(['undecided','denied','allowed','unavailable']),next:version.optional(),gap:version.optional(),
  requests:z.array(z.strictObject({key:z.string().regex(/^[0-9a-f]{64}$/),at:version,alarm:z.boolean()})).max(256),
});
export const applePushRequest=z.strictObject({
  action:z.literal('applePush'),owner:id,device:id,
  command:z.discriminatedUnion('kind',[
    z.strictObject({kind:z.literal('remove')}),
    z.strictObject({kind:z.literal('enroll'),environment:z.enum(['development','production']),
      token:z.string().min(16).max(512).regex(/^(?:[0-9a-f]{2})+$/),zone,
      permission:z.enum(['allowed','quiet']),disabled:z.array(categories).max(12),sound:z.boolean()})
  ])
});
export type ApplePushRequest=z.infer<typeof applePushRequest>;
export type ApplePushReceipt={owner:string;device:string;state:'registered'|'removed'|'unavailable';until?:number};
export const alertRequest=z.strictObject({
  action:z.literal('alerts'),owner:id,operation:id,
  command:z.discriminatedUnion('kind',[
    z.strictObject({kind:z.literal('preferences'),base:number,value:preference}),
    z.strictObject({kind:z.literal('schedule'),id,base:number,spec:schedule,future:z.boolean(),single:z.literal(true).optional()})
      .refine(c=>!c.single||(!c.future&&c.base>0&&!c.spec.weekdays.length)),
    z.strictObject({kind:z.literal('cancel'),id,base:version}),
    z.strictObject({kind:z.literal('mark'),items:z.array(occurrence).min(1).max(100),
      action:z.enum(['read','unread','archive','restore','dismiss','open','skip','stop','snooze','observe']),
      until:version.optional(),at:version}).refine(c=>(c.action==='snooze')===(c.until!==undefined)),
    z.strictObject({kind:z.literal('window'),report}),
  ])
});
export type AlertRequest=z.infer<typeof alertRequest>;
export type AlertReference=z.infer<typeof occurrence>;
export type AlertPreferences=z.infer<typeof preference>;
export type AlertSpec=z.infer<typeof schedule>;
export type AlertCategory=z.infer<typeof categories>;
export type AlertWindow=z.infer<typeof report>&{device:string};
export type AlertSchedule={
  id:string;version:number;segments:AlertSpec[];cancelled?:boolean;
  segmentVersions?:number[];exceptions?:{version:number;spec:AlertSpec}[];
};
export type AlertMark={
  id:string;ref:AlertReference;read:boolean;archived:boolean;stopped?:boolean;snoozed?:number;
  history:{at:number;device:string;action:string;operation:string}[];
};
export type AlertMessage={
  id:string;category:AlertCategory;source:'tool'|'office'|'practice'|'lecture'|'voice'|'decision'|'review'|'preparation'|'worker'|'device'|'invitation'|'thread'|'connector';
  target:string;space?:string;note?:string;version:number;created:number;expires:number;needed:boolean;active:boolean;
};
export type AlertBox={
  groups?:string[][];version:number;preferences?:AlertPreferences;schedules:AlertSchedule[];marks:AlertMark[];messages:AlertMessage[];windows:AlertWindow[];
};
