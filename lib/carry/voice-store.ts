import {requireConnected,storageLimits} from './resource-limits.ts';
import {z} from 'zod';
import {createHash} from 'node:crypto';
import {type Database} from './database.ts';
import {authorize,digest,type Identity,type Session} from './identity.ts';
import {canonical,isText} from './document.ts';
import type {Thread} from './sharing.ts';
import type {Note} from './contract.ts';
import {CarryError,missing,stale} from './problem.ts';
import {requireActive} from './library-store.ts';
import {inspectFile,type Prepared} from './inspect.ts';
import {fileKind} from './sources.ts';
import {gatewaySpeech,type SpeechConnector} from './deepgram.ts';
import type {VoiceRequest,VoiceIndex,VoiceReply,VoiceStep,VoiceTarget,VoiceTurn,SpeechAccess,Transcript} from './voice.ts';

const cap=z.int().min(0).max(1_000_000);
const binding=z.strictObject({
  owner:z.uuid(),connector:z.string().regex(/^[0-9a-f]{64}$/),dailySeconds:cap,dailyCharacters:cap,
  listenMicros:z.int().positive().max(1_000_000),speakMicros:z.int().positive().max(1_000_000),
});
type Binding=z.infer<typeof binding>;
type Input=VoiceRequest;
type Row={detail:string;device:string;grant:string};
const day=86_400_000;
const maximum=8*1024*1024;
const sha=(b:Buffer)=>createHash('sha256').update(b).digest('hex');
const running=new Map<string,AbortController>();
const interrupted='The request may have reached the speech service. Carry will not send it again. Keep the audio or type a correction.';
function unavailable():never {throw new CarryError(409,'speech','Connected speech is unavailable. Keep the recording here or type your answer.')}
function over():never {throw new CarryError(429,'speech_limit','This clip exceeds the remaining speech allowance. Keep it here or type your answer.')}
function reused():never {throw new CarryError(409,'id_reused','Check the original voice receipt before starting a new turn.')}
function scope(db:Database,mode:Identity,token:string,input:Input) {
  const client=authorize(db,token,mode);
  if(client.owner!==input.owner||!['iPhone','iPad'].includes(client.label))missing();
  requireActive(db,client.owner,input.space);
  return client;
}
export function speechBinding(client:Session,raw=process.env.CARRY_SPEECH_BINDINGS):Binding|undefined {
  if(client.identity!=='workos'||!raw||Buffer.byteLength(raw)>65_536)return;
  try {
    const rows=z.array(binding).max(200).parse(JSON.parse(raw));
    const choices=rows.filter(v=>v.owner===client.owner);
    if(choices.length===1)return choices[0];
  }catch{}
}
function allowance(db:Database,rule:Binding,now:number):SpeechAccess {
  const used=db.one<{seconds:number;characters:number}>(`SELECT coalesce(sum(seconds),0) seconds,coalesce(sum(characters),0) characters
    FROM voice_commands WHERE owner=? AND at>=? AND at<?`,rule.owner,Math.floor(now/day)*day,(Math.floor(now/day)+1)*day)!;
  return {seconds:Math.max(0,rule.dailySeconds-used.seconds),characters:Math.max(0,rule.dailyCharacters-used.characters),
    listenMicros:rule.listenMicros,speakMicros:rule.speakMicros};
}
export function checkTarget(db:Database,owner:string,space:string,t:VoiceTarget):boolean {
  const row=db.one<{content:string}>(`SELECT v.content FROM notes n JOIN versions v ON v.owner=n.owner AND v.note=n.id
    AND v.revision=n.revision WHERE n.owner=? AND n.space=? AND n.id=? AND n.deleted=0 AND n.revision=?`,owner,space,t.note,t.revision);
  if(!row)return false;
  const note=JSON.parse(row.content) as Note;
  if(!note.blocks.some(b=>isText(b)&&b.id===t.block))return false;
  if(t.thread) {
    const found=db.one<{detail:string}>('SELECT detail FROM feedback_threads WHERE owner=? AND note=? AND id=?',owner,t.note,t.thread.id);
    const discussion:Thread|undefined=found&&JSON.parse(found.detail);
    if(!discussion||discussion.space!==space||discussion.version!==t.thread.version||discussion.resolved||
       discussion.anchor.detached||discussion.anchor.block!==t.block||!discussion.messages.some(m=>m.id===t.thread!.message))return false;
  }
  const links=db.all<{claim:string;file:string;current:string;state:string;revision:string;access:string}>(`SELECT e.claim,e.file,
    json_extract(e.detail,'$.current') AS current,json_extract(e.detail,'$.state') AS state,f.revision,f.access
    FROM evidence_claims e JOIN source_files f ON f.owner=e.owner AND f.space=e.space AND f.id=e.file
    WHERE e.owner=? AND e.space=? AND e.note=? AND json_extract(e.detail,'$.block')=?`,owner,space,t.note,t.block);
  return links.length===t.evidence.length&&links.every(row=>row.current===row.revision&&row.access==='active'&&
    ['valid','kept'].includes(row.state)&&t.evidence.some(ref=>ref.claim===row.claim&&ref.file===row.file&&ref.revision===row.current));
}
function stored(db:Database,input:Pick<Input,'owner'|'space'|'turn'>) {
  return db.one<Row>(`SELECT t.device,t.grant,t.detail FROM voice_turns t JOIN notes n ON n.owner=t.owner AND n.space=t.space
    AND n.id=t.note WHERE t.owner=? AND t.space=? AND t.id=? AND n.deleted=0 AND t.expires>?`,
    input.owner,input.space,input.turn,Date.now());
}
function turn(row:Row):VoiceTurn {return JSON.parse(row.detail)}
function save(db:Database,owner:string,value:VoiceTurn) {
  if(!db.run('UPDATE voice_turns SET detail=? WHERE owner=? AND id=? AND space=?',
      JSON.stringify(value),owner,value.id,value.space).changes)missing();
  db.bump(owner);
}
function summary(t:VoiceTurn):VoiceIndex {
  const {id,space,note,block,revision,version,state,created,expires,seconds,format,language,played,spoken}=t;
  return {id,space,note,block,revision,version,state,created,expires,seconds,format,language,played,spoken};
}

export function cleanVoice(db:Database,owner:string,now=Date.now()) {
  if(db.run('DELETE FROM voice_turns WHERE owner=? AND expires<=?',owner,now).changes)db.bump(owner);
  for(const row of db.all<Row>(`SELECT device,grant,detail FROM voice_turns WHERE owner=?
      AND (json_extract(detail,'$.state') IN ('queued','processing') OR json_extract(detail,'$.spoken')='processing')`,owner)) {
    const t=turn(row),job=t.steps.at(-1);
    const device=db.one('SELECT id FROM devices WHERE owner=? AND id=? AND expires>?',owner,row.device,now);
    if(!device||!checkTarget(db,owner,t.space,t.target)){
      running.get(owner+t.id)?.abort();
      t.version++;t.state='changed';t.issue='The sign-in or destination changed. Review the original before recording again.';
      if(job?.state==='processing'){job.state='changed';job.finished=now}
      t.spoken=undefined;
      save(db,owner,t);
    } else if(job?.state==='processing'&&job.at+120_000<=now) {
      job.state='uncertain';job.reason=interrupted;job.finished=now;t.version++;
      if(job.kind==='listen'){t.state='uncertain';t.issue=interrupted}else t.spoken='uncertain';
      save(db,owner,t);
    }
  }
}

export function voiceCatalog(db:Database,client:Session) {
  const rule=speechBinding(client);
  const speech=rule?allowance(db,rule,Date.now()):undefined;
  const voice=db.all<Row>(`SELECT t.detail FROM voice_turns t
    JOIN notes n ON n.owner=t.owner AND n.id=t.note AND n.space=t.space
    LEFT JOIN project_settings p ON p.owner=t.owner AND p.space=t.space
    WHERE t.owner=? AND t.expires>? AND n.deleted=0 AND coalesce(p.state,'active')='active'
    ORDER BY t.rowid DESC`,client.owner,Date.now()).map(row=>summary(turn(row)));
  return {...speech&&{speech},...voice.length&&{voice}};
}

function fingerprint(input:Input) {return digest(canonical(input))}
function old(db:Database,input:Input):VoiceReply|undefined {
  const c=input.command;
  if(c.kind==='read')return;
  const command=db.one<{fingerprint:string}>('SELECT fingerprint FROM voice_commands WHERE owner=? AND id=?',input.owner,c.operation);
  if(!command)return;
  if(command.fingerprint!==fingerprint(input))reused();
  const row=stored(db,input);
  return row?{turn:turn(row),operation:c.operation}:{deleted:true,operation:c.operation};
}
function remember(db:Database,input:Input,now:number,seconds=0,characters=0) {
  const c=input.command;
  if(c.kind==='read')return;
  db.run('INSERT INTO voice_commands VALUES(?,?,?,?,?,?,?,?)',input.owner,c.operation,input.turn,fingerprint(input),c.kind,now,seconds,characters);
}
function bind(db:Database,client:Session,input:Input,row?:Row) {
  const rule=speechBinding(client);
  if(!rule||row&&row.grant!==digest(rule.connector))unavailable();
  if(row&&row.device!==client.device)throw new CarryError(403,'device','Return to the device that consented to processing.');
  return rule;
}
function submit(db:Database,client:Session,input:Input,prepared:Prepared):VoiceReply {
  const {space,owner,turn:id,command:c}=input,now=Date.now();
  if(c.kind!=='submit')missing();
  const rule=bind(db,client,input);
  if(db.one('SELECT id FROM voice_commands WHERE owner=? AND turn=? AND kind IN (?,?,?)',owner,id,'submit','delete','withdraw'))reused();
  if(!checkTarget(db,owner,space,c.target))stale();
  const seconds=prepared.details.duration;
  if(prepared.details.kind!=='audio'||!seconds||seconds>601||seconds<0.2||prepared.digest!==c.clip.sha256)
    throw new CarryError(422,'voice_clip','Choose a playable recording up to ten minutes long.');
  if(Math.ceil(seconds)>allowance(db,rule,now).seconds)over();
  const used=db.one<{bytes:number;count:number}>(`SELECT coalesce(sum(length(recording)),0) bytes,count(*) count
    FROM voice_turns WHERE owner=?`,owner)!;
  if(used.bytes+prepared.input.length>storageLimits.recordings||used.count>=storageLimits.turns)
    throw new CarryError(409,'voice_full','Remove an older service copy or wait for it to expire. Your local recording stays here.');
  const t:VoiceTurn={id,space,note:c.target.note,block:c.target.block,revision:c.target.revision,version:1,
    target:c.target,sha256:c.clip.sha256,language:c.clip.language,format:c.clip.format,expires:now+c.days*day,
    created:now,state:'queued',seconds,transcripts:[],steps:[]};
  db.run('INSERT INTO voice_turns VALUES(?,?,?,?,?,?,?,?,?,NULL)',owner,space,t.note,id,client.device,
    digest(rule.connector),t.expires,JSON.stringify(t),prepared.input);
  remember(db,input,now);db.bump(owner);
  return {turn:t,operation:c.operation};
}
function copy(db:Database,input:Input,row:Row):VoiceReply {
  const c=input.command,value=turn(row);
  if(c.kind!=='read')missing();
  if(c.include==='details')return {turn:value};
  const column=c.include==='recording'?'recording':'playback';
  const data=db.one<{b:Uint8Array|null}>('SELECT '+column+' AS b FROM voice_turns WHERE owner=? AND id=?',input.owner,input.turn)?.b;
  if(!data)missing();
  const b=Buffer.from(data);
  return {turn:value,data:b.toString('base64'),sha256:sha(b)};
}
function change(db:Database,client:Session,input:Input,row:Row):VoiceReply {
  const {owner,turn:id,command:c}=input;
  const t=turn(row),now=Date.now();
  if(c.kind==='read')return copy(db,input,row);
  if(c.kind==='delete'||c.kind==='withdraw') {
    running.get(owner+id)?.abort();
    remember(db,input,now);
    db.run('DELETE FROM voice_turns WHERE owner=? AND id=?',owner,id);
    db.bump(owner);
    return {operation:c.operation,deleted:true};
  }
  if(c.kind!=='correct'||t.version!==c.version||!['ready','failed','uncertain'].includes(t.state)||
    t.spoken==='processing'||!checkTarget(db,owner,input.space,t.target))stale();
  if(t.transcripts.length>=40)throw new CarryError(409,'limit','Keep at most forty versions. Save your latest wording separately.');
  t.transcripts.push({by:client.label==='iPad'?'iPad':'iPhone',text:c.text,at:now});
  t.state='ready';t.issue=undefined;t.version++;t.played=false;t.spoken=undefined;
  db.run('UPDATE voice_turns SET playback=NULL WHERE owner=? AND id=?',owner,id);
  remember(db,input,now);save(db,owner,t);
  return {turn:t,operation:c.operation};
}

type Dispatch={source:VoiceTurn;key:string;recording?:Buffer;text?:string;step:VoiceStep};

function reserve(db:Database,client:Session,input:Input,row:Row,key:string):Dispatch {
  const {owner,space,command:c}=input;
  if(c.kind!=='listen'&&c.kind!=='speak')missing();
  const value=turn(row),now=Date.now();
  const rule=bind(db,client,input,row);
  if(key!==rule.connector||value.version!==c.version||!checkTarget(db,owner,space,value.target))stale();
  const remaining=allowance(db,rule,now);
  const step:VoiceStep={operation:c.operation,kind:c.kind,state:'processing',at:now};
  const dispatch:Dispatch={source:value,key,step};
  if(c.kind==='listen'){
    if(value.state!=='queued'||value.steps.some(s=>s.kind==='listen'))stale();
    const data=db.one<{recording:Uint8Array}>('SELECT recording FROM voice_turns WHERE owner=? AND id=?',owner,value.id);
    if(!data?.recording)missing();
    const audio=Buffer.from(data.recording);
    if(sha(audio)!==value.sha256)stale();
    step.seconds=Math.ceil(value.seconds);
    if(step.seconds>remaining.seconds)over();
    step.estimatedMicros=step.seconds*rule.listenMicros;step.bytes=audio.length;
    value.state='processing';dispatch.recording=audio;
  }else{
    if(value.state!=='ready'||value.spoken==='processing')stale();
    const edition=c.part==='answer'?value.transcripts.length:0;
    const text=c.part==='answer'?value.transcripts.at(-1)?.text:value.target.prompt;
    if(!text||text.length>2000||value.language!=='en')
      throw new CarryError(422,'speech_language','Choose English audio and up to 2,000 characters for spoken playback.');
    if(value.steps.some(s=>s.kind==='speak'&&s.edition===edition&&s.part===c.part))
      throw new CarryError(409,'spoken','This edition already has a playback request. Open its receipt.');
    if(text.length>remaining.characters)over();
    step.part=c.part;step.edition=edition;step.characters=text.length;step.estimatedMicros=text.length*rule.speakMicros;
    value.spoken='processing';value.played=false;dispatch.text=text;
    db.run('UPDATE voice_turns SET playback=NULL WHERE owner=? AND id=?',owner,value.id);
  }
  requireConnected(db,owner,1,now);
  remember(db,input,now,step.seconds,step.characters);
  value.steps.push(step);value.version++;
  save(db,owner,value);
  return dispatch;
}

async function processTurn(db:Database,mode:Identity,token:string,input:Input,key:string,connect:SpeechConnector):Promise<VoiceReply>{
  // Resolve the authorized gateway before consuming the clip's single send.
  // Consent, the operation, budget and target are checked again after discovery.
  const processor=await connect(key).catch(unavailable);
  const job=db.atomic(()=>{
    const client=scope(db,mode,token,input);
    const cached=old(db,input);
    if(cached)return cached;
    const row=stored(db,input);
    if(!row)missing();
    return reserve(db,client,input,row,key);
  });
  if(!('step' in job))return job;
  const {owner,turn:id}=input;
  const control=new AbortController();
  running.set(owner+id,control);
  const signal=AbortSignal.any([control.signal,AbortSignal.timeout(90_000)]);
  let transcript:Transcript|undefined,sound:Buffer|undefined;
  try {
    if(job.recording)transcript=await processor.listen(job.recording,fileKind('clip.'+job.source.format)!,job.source.language,signal);
    else sound=await processor.speak(job.text!,signal);
  }catch{
    // A lost response cannot prove the provider did not charge the request.
  }finally{
    running.delete(owner+id);
  }
  return db.atomic(()=>{
    const client=scope(db,mode,token,input);
    const row=stored(db,input);
    if(!row)missing();
    const value=turn(row);
    const step=value.steps.find(x=>x.operation===job.step.operation);
    if(!step||step.state!=='processing'||value.version!==job.source.version)stale();
    step.finished=Date.now();
    if(signal.aborted||row.device!==client.device||speechBinding(client)?.connector!==key||
        !checkTarget(db,owner,input.space,value.target)){
      step.state='changed';value.state='changed';value.spoken=undefined;
      step.reason=value.issue='The destination or consent changed. The response was discarded.';
    }else if(transcript){
      if(!transcript.text.trim()||transcript.text.length>6000||
        transcript.parts?.some(p=>p.at+p.length>value.seconds+2)) {
        step.state=value.state='failed';
        step.reason=value.issue=transcript.text.trim()?'The transcript needs a shorter or clearer recording.':'No clear words were detected. Type an answer or retake the clip.';
      } else {
        step.state=value.state='ready';
        value.transcripts.push(transcript);
      }
    }else if(sound){
      step.state=value.spoken='ready';step.bytes=sound.length;value.played=true;
      if(!db.run('UPDATE voice_turns SET playback=? WHERE owner=? AND id=?',sound,owner,id).changes)missing();
    }else{
      step.state='uncertain';step.reason=interrupted;
      if(step.kind==='listen'){value.state='uncertain';value.issue=interrupted}
      else value.spoken='uncertain';
    }
    value.version++;save(db,owner,value);
    return {turn:value,operation:step.operation};
  });
}

export async function voiceAction(db:Database,mode:Identity,token:string,input:Input,connect:SpeechConnector=gatewaySpeech()):Promise<VoiceReply> {
  const c=input.command;
  const first=db.atomic(()=>{
    const client=scope(db,mode,token,input);
    cleanVoice(db,client.owner);
    const cached=old(db,input);
    if(cached)return {reply:cached};
    if(c.kind==='submit'){
      const rule=bind(db,client,input);
      if(!checkTarget(db,input.owner,input.space,c.target))stale();
      if(!allowance(db,rule,Date.now()).seconds)over();
      requireConnected(db,input.owner,1);
      return {submit:true};
    }
    const row=stored(db,input);
    if(!row&&c.kind==='withdraw'&&!db.one('SELECT id FROM voice_turns WHERE owner=? AND id=?',input.owner,input.turn)){
      // A withdrawal may overtake the original upload while media is being inspected.
      remember(db,input,Date.now());
      return {reply:{deleted:true,operation:c.operation}};
    }
    if(!row)missing();
    if(c.kind==='listen'||c.kind==='speak'){
      const t=turn(row);
      if(c.version!==t.version||c.kind==='listen'&&t.state!=='queued'||c.kind==='speak'&&t.state!=='ready')stale();
      const key=bind(db,client,input,row).connector;
      requireConnected(db,input.owner,1);
      return {key};
    }
    return {reply:change(db,client,input,row)};
  });
  if(first.reply)return first.reply;
  if(first.submit&&c.kind==='submit') {
    const audio=Buffer.from(c.clip.data,'base64');
    if(audio.length>maximum||audio.toString('base64')!==c.clip.data||sha(audio)!==c.clip.sha256)
      throw new CarryError(422,'voice_clip','The submitted audio is incomplete. Check the original recording.');
    const prepared=await inspectFile('Voice.'+c.clip.format,audio);
    return db.atomic(()=>{
      const client=scope(db,mode,token,input);
      return old(db,input)??submit(db,client,input,prepared);
    });
  }
  if(!first.key)unavailable();
  return processTurn(db,mode,token,input,first.key,connect);
}

export function voiceAnswerCurrent(db:Database,owner:string,space:string,ref:{turn:string;edition:number},
                                   note:string,revision:number,block:string,prompt:string,response:string) {
  const row=stored(db,{owner,space,turn:ref.turn});
  if(!row)return false;
  const t=turn(row);
  return t.state==='ready'&&t.transcripts.length===ref.edition&&t.transcripts.at(-1)?.text===response&&
    t.note===note&&t.revision===revision&&t.block===block&&t.target.prompt===prompt&&checkTarget(db,owner,space,t.target);
}
