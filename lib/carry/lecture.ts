import {z} from 'zod';
import { sheetRegion as ink } from './paper.ts';

const id=z.uuid(),offset=z.int().nonnegative(),revision=z.int().positive();
const version={file:id,revision:z.string().regex(/^\d{1,30}$/)};
const span=z.strictObject({block:id,start:offset,end:offset}).refine(v=>v.end>v.start&&v.end-v.start<=4000);
export const markerValue=z.strictObject({
  title:z.string().trim().min(1).max(140),question:z.string().trim().max(1000),revision,
  time:offset.max(86_400_000),before:offset.max(120_000),after:revision.max(120_000),
  passage:span.optional(),ink:ink.optional(),
  slide:z.strictObject({...version,part:offset}).optional(),page:revision.max(100_000).optional(),
  audio:z.strictObject({...version}).optional(),recordedHere:z.boolean().optional(),
  transcript:z.string().trim().min(1).max(3500).optional(),
}).refine(v=>!v.transcript||!!v.audio||v.recordedHere===true);
const base={version:offset,marker:id};
const active={...base,version:revision};
export const lectureRequest=z.strictObject({
  action:z.literal('lecture'),owner:id,operation:id,space:id,note:id,
  command:z.discriminatedUnion('kind',[
    z.strictObject({kind:z.literal('save'),...base,value:markerValue,explain:z.boolean()}),
    z.strictObject({kind:z.literal('merge'),...active,other:id,otherVersion:revision}),
    z.strictObject({kind:z.literal('undo'),...active}),
    z.strictObject({kind:z.literal('trash'),...active}),
    z.strictObject({kind:z.literal('restore'),...active}),
    z.strictObject({kind:z.literal('erase'),...active}),
    z.strictObject({kind:z.literal('explain'),...active}),
    z.strictObject({kind:z.literal('answer'),...active,edition:revision,answer:z.string().trim().min(1).max(1000)}),
  ]),
});
export type LectureRequest=z.infer<typeof lectureRequest>;
export type MarkerValue=z.infer<typeof markerValue>;
export type LessonProof={kind:'passage'|'slide'|'transcript';text:string;location:string};
export type Lesson={
  engine:string;edition:number;at:number;source:LessonProof;concept:string;
  prerequisite:string;explanation:string;example:string;prompt:string;expected:string;
  check:'numeric'|'words';prior?:{block:string;text:string};
};
export type LessonAttempt={
  operation:string;edition:number;at:number;answer:string;outcome:'correct'|'missed'|'compare';feedback:string;
};
export type MarkerState='saved'|'ready'|'attention'|'changed'|'answered'|'trash';
export type LectureMarker={
  id:string;note:string;space:string;version:number;created:number;updated:number;state:MarkerState;
  value:MarkerValue;original:string;edition:number;lesson?:Lesson;attempts:LessonAttempt[];
  problem?:string;merged?:string;undo:boolean;transcripts?:{at:number;text:string;time:number}[];
};
