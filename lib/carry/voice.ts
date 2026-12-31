import {z} from 'zod';

const id=z.uuid();
const revision=z.int().positive();
const answer=z.string().trim().min(1).max(6000);
const target=z.strictObject({
  note:id,revision,block:id,prompt:z.string().trim().min(1).max(1000),
  thread:z.strictObject({id,message:id,version:revision}).optional(),
  evidence:z.array(z.strictObject({claim:id,file:id,revision:z.string().regex(/^\d{1,30}$/)})).max(100),
});
const clip=z.strictObject({
  sha256:z.string().regex(/^[a-f0-9]{64}$/),format:z.enum(['m4a','wav','mp3','flac','aac','ogg']),
  data:z.string().min(4).max(11_184_812),language:z.enum(['en','es','fr','de','it','pt','nl','multi']),
});
export const voiceRequest=z.strictObject({
  action:z.literal('voice'),owner:id,space:id,turn:id,
  command:z.discriminatedUnion('kind',[
    z.strictObject({kind:z.literal('submit'),operation:id,consent:z.literal(true),target,clip,days:z.union([z.literal(1),z.literal(7),z.literal(30)])}),
    z.strictObject({kind:z.literal('listen'),operation:id,version:revision,consent:z.literal(true)}),
    z.strictObject({kind:z.literal('speak'),operation:id,version:revision,consent:z.literal(true),part:z.enum(['question','answer'])}),
    z.strictObject({kind:z.literal('correct'),operation:id,version:revision,text:answer}),
    z.strictObject({kind:z.literal('withdraw'),operation:id}),
    z.strictObject({kind:z.literal('delete'),operation:id}),
    z.strictObject({kind:z.literal('read'),include:z.enum(['details','recording','playback'])}),
  ]),
});
export type VoiceRequest=z.infer<typeof voiceRequest>;
export type VoiceTarget=z.infer<typeof target>;
export type VoiceClip=z.infer<typeof clip>;
export type Word={words:string;at:number;length:number;confidence:number};
export type Transcript={text:string;by:'Deepgram'|'iPhone'|'iPad';at:number;parts?:Word[]};
export type VoiceState='queued'|'processing'|'ready'|'failed'|'uncertain'|'withdrawn'|'changed';
export type VoiceStep={
  operation:string;kind:'listen'|'speak';state:VoiceState;at:number;finished?:number;
  seconds?:number;characters?:number;estimatedMicros?:number;bytes?:number;reason?:string;
  part?:'question'|'answer';edition?:number;
};
export type VoiceIndex={
  id:string;space:string;note:string;block:string;revision:number;version:number;state:VoiceState;
  created:number;expires:number;seconds:number;format:VoiceClip['format'];language:VoiceClip['language'];
  played?:boolean;spoken?:VoiceState;
};
export type VoiceTurn=VoiceIndex & {
  target:VoiceTarget;sha256:string;transcripts:Transcript[];steps:VoiceStep[];issue?:string;
};
export type VoiceReply={turn?:VoiceTurn;data?:string;sha256?:string;operation?:string;deleted?:boolean};
export type SpeechAccess={seconds:number;characters:number;listenMicros:number;speakMicros:number};
