import {z} from 'zod';
import type {SourceSpot} from './navigation.ts';

const id=z.uuid();
const version=z.int().positive();
const setup=z.strictObject({
  space:id,entry:id,index:z.int().min(0).max(100000),entryVersion:version,
  mode:z.enum(['pomodoro','custom','open']),work:z.int().min(0).max(720),
  short:z.int().min(1).max(120),long:z.int().min(1).max(240),cycles:z.int().min(1).max(12),
  goal:z.string().trim().min(1).max(500),note:id.optional(),
}).refine(s=>s.mode==='open'?s.work===0:s.work>0);
const text=z.string().trim().max(500);
const command=z.discriminatedUnion('kind',[
  z.strictObject({kind:z.literal('start'),program:setup}),
  z.strictObject({kind:z.literal('pause')}),
  z.strictObject({kind:z.literal('resume')}),
  z.strictObject({kind:z.literal('extend'),minutes:z.int().min(1).max(120)}),
  z.strictObject({kind:z.literal('advance'),progress:text,next:text}),
  z.strictObject({kind:z.literal('finish'),progress:text,next:text}),
  z.strictObject({kind:z.literal('checkpoint'),progress:text,next:text}),
  z.strictObject({kind:z.literal('offer'),to:id}),
  z.strictObject({kind:z.literal('accept')}),
  z.strictObject({kind:z.literal('decline')}),
  z.strictObject({kind:z.literal('cancel')}),
  z.strictObject({kind:z.literal('recover')}),
]);
export const focusRequest=z.strictObject({
  action:z.literal('focus'),owner:id,operation:id,id,version:z.int().nonnegative(),
  at:z.int().positive(),command,
});
export type FocusWrite=z.infer<typeof focusRequest>;
export type Program=z.infer<typeof setup>;
export type FocusPhase='work'|'shortBreak'|'longBreak'|'finished';
type Turn={phase:FocusPhase;elapsed:number;at:number;progress:string;next:string};
export type FocusCheckpoint=Turn & {id:string;device:string};
export type FocusRecord={
  id:string;version:number;device:string;program:Program;phase:FocusPhase;
  started:number;since:number;spent:number;limit:number;paused:boolean;completed:number;
  progress:string;next:string;intervals:Turn[];
  checkpoints?:FocusCheckpoint[];
  source?:SourceSpot;
  offer?:{to:string;until:number};released?:boolean;
  log:{kind:string;at:number;device:string;operation?:string}[];
};

export function focusElapsed(s:FocusRecord,at:number) {
  const elapsed=s.spent+(s.paused?0:Math.max(0,at-s.since));
  return s.limit===0?elapsed:Math.min(s.limit,elapsed);
}
