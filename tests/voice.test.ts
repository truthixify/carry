import {accountAction} from '../lib/carry/account-store.ts';
import test,{type TestContext} from 'node:test';
import assert from 'node:assert/strict';
import {createHash,randomUUID as id} from 'node:crypto';
import {workOSLogin} from '../lib/carry/identity.ts';
import {fixture} from './workspace-fixture.ts';
import {silence} from './source-files.ts';
import {voiceRequest,type VoiceRequest} from '../lib/carry/voice.ts';
import {voiceAction,cleanVoice} from '../lib/carry/voice-store.ts';
import {gatewaySpeech,type SpeechConnector} from '../lib/carry/deepgram.ts';
import {availableGateways} from '../lib/carry/partner-gateway.ts';
import type {Proposal} from '../lib/carry/decisions.ts';

const sha=(b:Buffer)=>createHash('sha256').update(b).digest('hex');
const connector='a'.repeat(64);
function sample(t:TestContext){
  const f=fixture(t),phone=f.device('iPhone'),pad=f.device('iPad'),space=phone.create();
  const owner=phone.owner,note=phone.write(space,'First study.'),turn=id();
  const credentials=(subject:string)=>workOSLogin(f.db,{subject,name:'Reader',providerSession:id()},'iPhone');
  const session=credentials('invented-1'),other=credentials('invented-2');
  const prior=process.env.CARRY_SPEECH_BINDINGS;
  const config={owner,connector,dailySeconds:600,dailyCharacters:500,listenMicros:90,speakMicros:20};
  const policy=(patch:Partial<typeof config>)=>{process.env.CARRY_SPEECH_BINDINGS=JSON.stringify([{...config,...patch}])};
  policy({});
  t.after(()=>{if(prior===undefined)delete process.env.CARRY_SPEECH_BINDINGS;else process.env.CARRY_SPEECH_BINDINGS=prior});
  const request=(command:VoiceRequest['command'])=>voiceRequest.parse({owner,space,turn,action:'voice',command});
  const clip=silence(1),target={note:note.note,revision:1,block:note.block,prompt:'What was the result?',evidence:[]};
  const create=request({kind:'submit',operation:id(),consent:true,days:1,target,clip:{
    format:'wav',data:clip.toString('base64'),sha256:sha(clip),language:'en'}});
  const listen=request({kind:'listen',consent:true,operation:id(),version:1});
  let listens=0,speaks=0;
  const provider:SpeechConnector=async key=>{
    assert.equal(key,connector);
    return {
      async listen(data,mime,language){
        listens++;
        assert.deepEqual(data,clip);assert.equal(mime,'audio/wav');assert.equal(language,'en');
        return {text:'Thirty eight',by:'Deepgram',at:Date.now(),parts:[{at:.1,length:.2,words:'Thirty',confidence:.65}]};
      },
      async speak(text){speaks++;assert.equal(text,'Thirty-eight.');return Buffer.from('ID3-test')}
    };
  };
  const call=(value:VoiceRequest,custom=provider,token=session)=>voiceAction(f.db,'workos',token,value,custom);
  const read=request({kind:'read',include:'details'});
  return {f,phone,pad,note,session,other,owner,space,turn,create,listen,request,read,call,provider,policy,target,
    counts:()=>[listens,speaks]};
}

test('isolated speech adapter sends one authorized clip, preserves correction history and plays one buffered response',async t=>{
  const s=sample(t);
  await assert.rejects(s.call(s.create,s.provider,s.other),{code:'unavailable'});
  assert.equal((await s.call(s.create)).turn?.state,'queued');
  await s.call(s.create);
  const run=await s.call(s.listen);
  assert.equal(run.turn?.state,'ready');
  assert.equal(run.turn?.steps[0].estimatedMicros,90);
  assert.equal(run.turn?.transcripts[0].parts?.[0].confidence,.65);
  s.f.restart();
  assert.equal((await s.call(s.listen)).operation,run.operation);
  assert.deepEqual(s.counts(),[1,0]);
  const events=s.pad.read().library!.alerts!.messages.filter(m=>m.source==='voice'&&m.active);
  assert.equal(events.length,1);
  assert.equal(events[0].target,s.turn);
  assert(!JSON.stringify(s.pad.read()).includes('Thirty eight'));
  const correction=s.request({kind:'correct',version:run.turn!.version,operation:id(),text:'Thirty-eight.'});
  const edited=await s.call(correction);
  assert.deepEqual(edited.turn?.transcripts.map(v=>v.text),['Thirty eight','Thirty-eight.']);
  const speak=s.request({kind:'speak',part:'answer',version:edited.turn!.version,operation:id(),consent:true});
  const playback=await s.call(speak);
  assert.equal(playback.turn?.spoken,'ready');
  await s.call(speak);
  assert.deepEqual(s.counts(),[1,1]);
  const audio=await s.call(s.request({kind:'read',include:'playback'}));
  assert.equal(audio.sha256,sha(Buffer.from(audio.data!,'base64')));
  const original=await s.call(s.request({kind:'read',include:'recording'}));
  assert.equal(original.sha256,sha(silence()));
  assert(!s.pad.read().library!.alerts!.messages.some(m=>m.source==='voice'&&m.active));
  const source={note:s.note.note,revision:1};
  const proposal:Proposal={source,summary:'Review voice answer',
    effect:{kind:'edit',target:source,block:s.note.block,text:'First study. Thirty-eight.'},
    answer:{item:s.turn,format:'explanation',block:s.note.block,prompt:s.target.prompt,seconds:1,
      response:'Thirty-eight.',voice:{turn:s.turn,edition:2}}};
  const prepare=s.phone.send({...s.phone.mutation(),action:'decision',space:s.space,command:{kind:'prepare',proposal}});
  const decision=prepare.receipt!.decision!;
  assert.equal(s.pad.read().notes[0].revision,1);
  s.pad.send({...s.pad.mutation(),action:'decision',space:s.space,command:{kind:'respond',decision,version:1,choice:'approve'}});
  const remove=s.request({kind:'delete',operation:id()});
  assert((await s.call(remove)).deleted);
  assert((await s.call(remove)).deleted);
  assert((await s.call(s.create)).deleted);
  assert(!s.pad.read().library!.voice);
  await assert.rejects(s.call(s.read),{code:'unavailable'});
  assert.equal(s.pad.read().library!.decisions!.find(d=>d.id===decision)!.state,'changed');
  assert.throws(()=>s.pad.send({...s.pad.mutation(),action:'decision',space:s.space,command:{kind:'respond',decision,version:1,choice:'apply'}}));
  assert.equal(s.pad.read().notes[0].revision,1);
});

test('revocation while discovering the connector and a changed target stop delivery',async t=>{
  const s=sample(t);
  await s.call(s.create);
  const wait=Promise.withResolvers<void>();
  const entered=Promise.withResolvers<void>();
  const run=s.call(s.listen,async key=>{entered.resolve();await wait.promise;return s.provider(key)});
  await entered.promise;
  await s.call(s.request({kind:'withdraw',operation:id()}));
  wait.resolve();
  await assert.rejects(run,{code:'unavailable'});
  assert.deepEqual(s.counts(),[0,0]);
  assert(!s.f.db.one('SELECT 1 FROM voice_turns WHERE owner=?',s.owner));
  s.pad.send({...s.note,base:1,operation:id(),text:'New account of the survey.'});
  const newTurn={...s.create,turn:id(),command:{...s.create.command,operation:id()}};
  await assert.rejects(s.call(newTurn),{code:'changed'});
});
test('unsupported speech, missing capacity and lost provider replies never retry or expose a different account',async t=>{
  const s=sample(t);
  s.policy({dailySeconds:0});
  await assert.rejects(s.call(s.create),{code:'speech_limit'});
  s.policy({});
  await s.call(s.create);
  s.policy({connector:'b'.repeat(64)});
  await assert.rejects(s.call(s.listen),{code:'speech'});
  s.policy({});
  let n=0;
  const lost:SpeechConnector=async()=>({
    async listen(){n++;throw new Error('test connection gone')},
    async speak(){throw new Error('unused')},
  });
  const response=await s.call(s.listen,lost);
  assert.equal(response.turn?.state,'uncertain');
  await s.call(s.listen,lost);
  await assert.rejects(s.call(s.request({kind:'listen',consent:true,version:response.turn!.version,operation:id()}),lost),{code:'changed'});
  assert.equal(n,1);
  await assert.rejects(s.call(s.read,s.provider,s.other),{code:'unavailable'});
  cleanVoice(s.f.db,s.owner,Date.now()+2*86_400_000);
  assert(!s.f.db.one('SELECT 1 FROM voice_turns WHERE owner=?',s.owner));
});
test('silence and revoked sign-in do not produce a usable transcript',async t=>{
  const s=sample(t);
  await s.call(s.create);
  const result=await s.call(s.listen,async()=>({
    async listen(){return {text:'',by:'Deepgram',at:Date.now()}},async speak(){return Buffer.alloc(0)}
  }));
  assert.equal(result.turn?.state,'failed');
  assert.equal(result.turn?.transcripts.length,0);
  assert(s.pad.read().library!.alerts!.messages.some(v=>v.target===s.turn&&v.needed));
  s.f.db.run('DELETE FROM devices WHERE owner=?',s.owner);
  await assert.rejects(s.call(s.read),{code:'signed_out'});
});
test('gateway contract pins one provider, sends binary audio and never forwards redirects or provider keys',async()=>{
  const link={provider:'deepgram',gateway_base_url:'https://gateway.invalid/speech/v1'};
  assert.equal(availableGateways({connections:[link,link]},'deepgram').size,0);
  assert.equal(availableGateways({connections:[link]},'pinecone').size,0);
  let steps=0;
  const gateway=gatewaySpeech(async provider=>{
    assert.equal(provider,'deepgram');return 'https://gateway.invalid/speech';
  },async(input,init)=>{
    const url=new URL(String(input));
    assert.equal(url.searchParams.get('mip_opt_out'),'true');
    assert.equal(init?.redirect,'error');
    assert.equal(new Headers(init?.headers).get('authorization'),null);
    steps++;
    if(steps===1){
      assert.equal(url.pathname,'/speech/v1/listen');assert.equal(url.searchParams.get('model'),'nova-3');
      assert.deepEqual(Buffer.from(init!.body as Uint8Array),silence());
      return Response.json({metadata:{duration:1},results:{channels:[{alternatives:[{transcript:'Sample.',
        words:[{word:'sample',punctuated_word:'Sample.',start:.1,end:.7,confidence:.8}]}]}]}});
    }
    assert.equal(url.pathname,'/speech/v1/speak');
    assert.deepEqual(JSON.parse(String(init?.body)),{text:'Sample.'});
    return new Response('ID3-fixture');
  });
  const adapter=await gateway(connector),signal=new AbortController().signal;
  const transcript=await adapter.listen(silence(),'audio/wav','en',signal);
  assert.equal(transcript.parts?.[0].words,'Sample.');
  await adapter.speak(transcript.text,signal);
  assert.equal(steps,2);
});

test('withdrawing a pending upload first leaves a durable stop and never dispatches it',async t=>{
  const s=sample(t);
  const stop=s.request({kind:'withdraw',operation:id()});
  assert.equal((await s.call(stop)).deleted,true);
  s.f.restart();
  assert.equal((await s.call(stop)).deleted,true);
  await assert.rejects(s.call(s.create),{code:'id_reused'});
  assert.deepEqual(s.counts(),[0,0]);
});

test('a hold before speech discovery or during discovery keeps the clip and prevents dispatch',async t=>{
  const s=sample(t);
  const old=process.env.CARRY_CONNECTED_REQUESTS_PER_DAY;
  t.after(()=>{if(old===undefined)delete process.env.CARRY_CONNECTED_REQUESTS_PER_DAY;else process.env.CARRY_CONNECTED_REQUESTS_PER_DAY=old});
  process.env.CARRY_CONNECTED_REQUESTS_PER_DAY='1';
  assert.equal((await s.call(s.create)).turn?.state,'queued');
  const report=()=>accountAction(s.f.db,'workos',s.session,{kind:'read'}).reply.accountInfo!.limits!;
  assert.equal(report().voiceQueued,1);
  process.env.CARRY_CONNECTED_REQUESTS_PER_DAY='0';
  let discovery=0;
  const blocked:SpeechConnector=async key=>{discovery++;process.env.CARRY_CONNECTED_REQUESTS_PER_DAY='0';return s.provider(key)};
  await assert.rejects(s.call(s.listen,blocked),{code:'connected_limit'});
  assert.equal(discovery,0);
  process.env.CARRY_CONNECTED_REQUESTS_PER_DAY='1';
  await assert.rejects(s.call(s.listen,blocked),{code:'connected_limit'});
  assert.equal(discovery,1);
  assert.deepEqual(s.counts(),[0,0]);
  assert.equal((await s.call(s.read)).turn?.state,'queued');
  process.env.CARRY_CONNECTED_REQUESTS_PER_DAY='1';
  await s.call(s.listen);
  await s.call(s.listen);
  assert.equal(report().voiceQueued,0);
  assert.deepEqual(s.counts(),[1,0]);
  assert.equal(report().speechEstimateMicros,90);
  assert.equal(report().daily.find(v=>v.kind==='combined')?.state,'full');
  await s.call(s.request({kind:'delete',operation:id()}));
  assert.equal(report().storage.find(v=>v.kind==='recordings')?.used,0);
  assert.equal(report().daily.find(v=>v.kind==='combined')?.used,1);
});
