import {z} from 'zod';

const id=z.uuid(),positive=z.int().positive(),offset=z.int().nonnegative();
const source=z.discriminatedUnion('kind',[
  z.strictObject({kind:z.literal('lecture'),marker:id,edition:positive,mistake:id.optional()}),
  z.strictObject({kind:z.literal('passage'),revision:positive,block:id,start:offset,end:positive})
    .refine(s=>s.end>s.start&&s.end-s.start<=4000),
]);
const exam=z.strictObject({entry:id,version:positive,index:offset.max(10000)});
const difficulty=z.enum(['short','standard','stretch']);
const style=z.enum(['card','check','exercise','loop']);
const base={card:id,version:positive};
const program=z.strictObject({start:z.union([z.literal(0),z.literal(1)]),limit:z.union([z.literal(-1),z.literal(0),z.literal(1)]),
  step:z.enum(['add','subtract','count'])});
const choice=z.discriminatedUnion('kind',[
  z.strictObject({kind:z.literal('text'),text:z.string().trim().min(1).max(2000)}),
  z.strictObject({kind:z.literal('loop'),program}),
]);
const text=z.string().trim().min(1).max(1000);
export const practiceRequest=z.strictObject({
  action:z.literal('practice'),operation:id,owner:id,space:id,note:id,
  command:z.discriminatedUnion('kind',[
    z.strictObject({kind:z.literal('make'),card:id,version:z.literal(0),source,style,difficulty,exam:exam.optional()}),
    z.strictObject({kind:z.literal('answer'),...base,round:positive,choice,seconds:offset.max(86400)}),
    z.strictObject({kind:z.literal('judge'),...base,attempt:id,outcome:z.enum(['correct','missed'])}),
    z.strictObject({kind:z.literal('edit'),...base,concept:text,prompt:text,expected:text,difficulty}),
    z.strictObject({kind:z.literal('refresh'),...base,source}),
    z.strictObject({kind:z.literal('postpone'),...base,minutes:positive.max(43200)}),
    z.strictObject({kind:z.literal('skip'),...base}),
    z.strictObject({kind:z.literal('exclude'),...base,excluded:z.boolean()}),
    z.strictObject({kind:z.literal('exam'),...base,exam:exam.optional()}),
    z.strictObject({kind:z.literal('forget'),...base}),
  ]),
});
export type PracticeRequest=z.infer<typeof practiceRequest>;
export type PracticeSource=z.infer<typeof source>;
export type ExamReference=z.infer<typeof exam>;
export type LoopProgram=z.infer<typeof program>;
export type PracticeChoice=z.infer<typeof choice>;
export type LoopCase={input:number[];expected:number;actual?:number;problem?:string};
export type Round={
  edition:number;number:number;concept:string;prompt:string;expected:string;explanation:string;example?:string;
  check:'words'|'numeric'|'loop';origin:'generated'|'edited'|'controlled';tests?:number[][];
};
export type PracticeAttempt={
  id:string;at:number;seconds:number;edition:number;round:number;choice:PracticeChoice;prompt?:string;expected?:string;
  outcome:'correct'|'missed'|'compare';checks?:LoopCase[];feedback:string;judged?:number;
};
export type PracticeCard={
  id:string;space:string;note:string;version:number;created:number;updated:number;style:z.infer<typeof style>;
  source:PracticeSource;exam?:ExamReference;deadline?:number;difficulty:z.infer<typeof difficulty>;
  state:'active'|'excluded'|'changed'|'reviewExam'|'expired';problem?:string;
  revision:number;title:string;where?:string;excerpt?:string;edition:number;round?:Round;
  attempts:PracticeAttempt[];streak:number;mastered:boolean;next:number;reason:string;
  history:{at:number;action:string;next:number;edition:number;prompt?:string;expected?:string}[];
};

// The lesson is a fixed array traversal, never a general language runtime.
// Every option operates only on these bounded integer cases.
export function loopCases(n:number):number[][] {
  const k=Math.max(1,Math.min(1000,Math.trunc(n)));
  return [[],[k+3],[k,2,-1,k+4],[0,-k,0,2-k,7+k]];
}
export function checkLoop(p:LoopProgram,n:number):LoopCase[] {
  return loopCases(n).map(input=>{
    const expected=input.reduce((sum,x)=>sum+x,0);
    let value=0;
    for(let index=p.start;index<input.length+p.limit;index++){
      if(index>=input.length)return {input,expected,problem:'Read past the last element'};
      value+=p.step==='add'?input[index]:p.step==='subtract'?-input[index]:1;
    }
    return {input,expected,actual:value};
  });
}
