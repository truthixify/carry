import {test,type TestContext} from 'node:test';
import {strict as assert} from 'node:assert';
import {createHash,randomUUID as id} from 'node:crypto';
import {scenarios,forecast,worksheet} from '../scripts/capacity-forecast.ts';
import {uploadRequest} from '../lib/carry/capture.ts';
import {stageUpload} from '../lib/carry/upload-store.ts';
import {fixture} from './workspace-fixture.ts';
import {accountAction} from '../lib/carry/account-store.ts';
import {workOSLogin} from '../lib/carry/identity.ts';
import {connectedRequests,midnight,remoteWindow,requestBlock,storageLimits} from '../lib/carry/resource-limits.ts';
import {confirmRemoval,reconcileWorker,retireWorker} from '../lib/carry/personal-worker.ts';
import {meter} from '../lib/carry/usage.ts';
import {applyUsage} from '../lib/carry/preparation-run.ts';

function setup(t:TestContext){
  const f=fixture(t);
  const prior={...process.env};
  const keys=['CARRY_PAUSED_FEATURES','CARRY_REMOTE_WORK','CARRY_REMOTE_UNTIL','CARRY_CONNECTED_REQUESTS_PER_DAY','CARRY_SPEECH_BINDINGS','CARRY_MEMORY_BINDINGS'];
  for(const key of keys)delete process.env[key];
  t.after(()=>{for(const key of keys)if(prior[key]===undefined)delete process.env[key];else process.env[key]=prior[key]});
  const phone=f.device('iPhone'),tablet=f.device('iPad'),owner=phone.owner,space=phone.create();
  phone.write(space,'Invented river notes');
  const login=(label:'iPhone'|'iPad',subject='invented-1')=>workOSLogin(f.db,{name:'Reader',subject,providerSession:id(),authenticatedAt:Date.now()},label);
  const first=login('iPhone'),second=login('iPad'),outsider=login('iPhone','other');
  const read=(session=first)=>accountAction(f.db,'workos',session,{kind:'read'}).reply.accountInfo!;
  const report=(session=first)=>read(session).limits!;
  return {f,phone,tablet,owner,space,first,second,outsider,read,report};
}

test('the Apple account meter follows the enforcing tables, has a UTC reset and never includes other owners or grants',async t=>{
  const s=setup(t),{f,owner,space,report}=s;
  const connector='b'.repeat(64),now=Date.now(),today=midnight(now),day=86400_000,device=s.read().device;
  process.env.CARRY_SPEECH_BINDINGS=JSON.stringify([{owner,connector,dailySeconds:100,dailyCharacters:200,listenMicros:90,speakMicros:24}]);
  process.env.CARRY_MEMORY_BINDINGS=JSON.stringify([{owner,connector,dailyRequests:50,dailyCharacters:5000,index:'river-reads'}]);
  process.env.CARRY_CONNECTED_REQUESTS_PER_DAY='10';
  const payload=Buffer.from('Short illustrated exercise.');
  await s.phone.upload({...s.phone.mutation(),action:'importSource',file:id(),name:'study.txt',space,
    data:payload.toString('base64'),bytes:payload.length});
  f.db.run("INSERT INTO voice_commands VALUES(?,?,?,?,?,?,?,?)",owner,id(),id(),id(),'listen',now,80,0);
  f.db.run("INSERT INTO voice_commands VALUES(?,?,?,?,?,?,?,?)",owner,id(),id(),id(),'speak',now,0,200);
  f.db.run("INSERT INTO voice_commands VALUES(?,?,?,?,?,?,?,?)",owner,id(),id(),id(),'listen',today-1,30,0);
  f.db.run("INSERT INTO memory_commands VALUES(?,?,?,?,?,?)",owner,id(),id(),now,40,6);
  f.db.run("INSERT INTO capture_uploads VALUES(?,?,?,?,?,?,?,?,?)",owner,device,id(),id(),space,'invented',storageLimits.uploads,now+30_000,id());
  const value=report(),pad=report(s.second);
  const get=(kind:string)=>[...value.storage,...value.daily].find(v=>v.kind===kind)!;
  assert.equal(value.reset,today+day);
  assert.equal(get('files').used,payload.length);
  assert.equal(value.projects[0].id,space);
  assert.equal(value.projects[0].files,payload.length);
  assert.equal(get('listen').used,80);
  assert.equal(get('listen').state,'near');
  assert.equal(get('speak').state,'full');
  assert.equal(get('uploads').state,'full');
  assert.equal(get('combined').used,8);
  assert.equal(get('combined').state,'near');
  assert.equal(value.speechEstimateMicros,80*90+200*24);
  assert.equal(value.uploads,1);
  assert.deepEqual(value.daily,pad.daily);
  assert.deepEqual(value.storage,pad.storage);
  assert.deepEqual(value.projects,pad.projects);
  assert(!JSON.stringify(value).includes(connector));
  assert(!JSON.stringify(value).includes('study.txt'));
  assert(!JSON.stringify(value).includes('Invented river notes'));
  assert(!JSON.stringify(value).includes(device));
  assert.deepEqual(report(s.outsider).projects,[]);
  assert(report(s.outsider).daily.every(row=>!row.used&&row.state==='unavailable'));
  assert.equal(connectedRequests(f.db,owner,today+day),0);
  assert.equal(requestBlock(f.db,owner,2),undefined);
  assert.match(requestBlock(f.db,owner,3)!,/midnight/);
  assert.equal(meter('files',79,100,'bytes').state,'available');
  assert.equal(meter('files',0,0,'bytes').state,'full');
  assert.equal(meter('files',115,100,'bytes').used,115);
});

test('operator hold and expiring access stop new dispatch without preventing a read, save or export',async t=>{
  const s=setup(t),{f,phone,owner,space}=s;
  const now=Date.now(),limit={slots:1,perWorkerCents:5,totalCents:5,until:now+500_000};
  let calls=0;
  const run=()=>reconcileWorker(f.db,owner,limit,async()=>{calls++;return 'ready'});
  for(const invalid of ['invalid','2027-02-31T01:00:00Z','2030-01-01','2030-01-01T00:00:00+01:00']){
    process.env.CARRY_REMOTE_UNTIL=invalid;
    assert.equal(remoteWindow(now).state,'paused');
    assert.equal(await run(),'disabled');
  }
  process.env.CARRY_REMOTE_UNTIL='2030-01-01T00:00:00Z';
  assert.equal(remoteWindow(Date.UTC(2029,11,31)).state,'available');
  assert.equal(remoteWindow(Date.UTC(2030,0,1)).state,'expired');
  process.env.CARRY_REMOTE_UNTIL=new Date(now-5000).toISOString();
  assert.equal(await run(),'disabled');
  assert.equal(s.report().remote,'expired');
  process.env.CARRY_REMOTE_UNTIL=new Date(now+300_000).toISOString();
  process.env.CARRY_REMOTE_WORK='paused';
  assert.equal(await run(),'disabled');
  assert.equal(s.report().remote,'paused');
  assert.equal(calls,0);
  phone.write(space,'Study can continue.');
  assert.equal(s.tablet.read().notes.length,2);
  const {revision}=s.read();
  const result=accountAction(f.db,'workos',s.first,{kind:'personalCopy',owner,revision,spaces:[space],audio:false,inbox:false,history:false});
  assert.equal(result.reply.personalCopy?.notes,2);
  process.env.CARRY_REMOTE_WORK='enabled';
  assert.equal(await run(),'ready');
  assert.equal(calls,1);
  assert.equal(s.report().worker.reserved,5);
  assert.equal(s.report().worker.active,1);
  assert(!JSON.stringify(s.report()).includes('carry-'));
  const other=f.device('iPhone','other');
  assert.equal(await reconcileWorker(f.db,other.owner,limit,async()=>{calls++;return 'ready'}),'capacity');
  const retired=retireWorker(f.db,owner);
  confirmRemoval(f.db,owner,retired);
  assert.equal(s.report().worker.active,0);
  assert.equal(s.report().worker.reserved,5);
  assert.equal(await reconcileWorker(f.db,other.owner,limit,async()=>{calls++;return 'ready'}),'capacity');
  assert.equal(calls,1);
});

test('late cumulative worker readings are not added to each other or to a simulation',async t=>{
  const {f,owner,space,report}=setup(t),now=Date.now();
  const limit={slots:1,perWorkerCents:5,totalCents:5,until:now+500_000};
  let binding='';
  await reconcileWorker(f.db,owner,limit,async v=>{binding=v.binding;return 'ready'});
  const add=(mode:'simulation'|'private')=>{
    const job=id(),attempt=id();
    const item={id:job,space,mode,version:1,state:'cancelled',attempts:[{id:attempt,started:now,state:'stopped',inputBytes:40,outputBytes:60,
      cpuMs:45,elapsedMs:90,reads:1,storageBytes:10}],internal:mode==='private'?{pendingUsage:{[attempt]:{binding,start:0.1}}}:{}};
    f.db.run("INSERT INTO preparations VALUES(?,?,?,'cancelled',?,?)",owner,space,job,now,JSON.stringify(item));
  };
  add('simulation');add('private');add('private');
  const before=report();
  assert.equal(before.attempts.find(a=>a.mode==='private')?.pending,2);
  assert.equal(before.attempts.find(a=>a.mode==='simulation')?.pending,0);
  assert.equal(before.projects[0].transfer,300);
  assert.equal(before.projects[0].cpuMs,135);
  assert.equal(applyUsage(f.db,owner,id(),1.50),0);
  assert.equal(applyUsage(f.db,owner,binding,0.01),0);
  assert.equal(applyUsage(f.db,owner,binding,1.50),2);
  assert.equal(applyUsage(f.db,owner,binding,1.50),0);
  const after=report();
  assert.equal(after.attempts.find(a=>a.mode==='private')?.estimate,1.50);
  assert.equal(after.attempts.find(a=>a.mode==='private')?.pending,0);
  assert.equal(after.attempts.find(a=>a.mode==='simulation')?.estimate,undefined);
  assert.equal(after.worker.reserved,5);
  assert.equal(after.queued,0);
});

test('the full reservation blocks a second device, accepts cancellation and admits its untouched copy once',t=>{
  const s=setup(t),{f,first,second,owner,space,report}=s,at=Date.now();
  const device=s.read(first).device,transfer=id(),clip=id();
  f.db.run("INSERT INTO capture_uploads VALUES(?,?,?,?,?,?,?,?,?)",owner,device,transfer,clip,space,'invented',storageLimits.uploads,at+60_000,id());
  const title='River bank',text='Read again',data=Buffer.from('Local copy: 23');
  const metadata={title,origin:'picked',capturedAt:at,text,space,
    file:{name:'Survey.txt',bytes:data.length,sha256:createHash('sha256').update(data).digest('hex')}};
  const input=uploadRequest.parse({action:'uploadClip',owner,device:s.read(second).device,clip:id(),transfer:id(),command:{kind:'begin',metadata}});
  const start=()=>stageUpload(f.db,'workos',second,input,at);
  const meter=()=>report().storage.find(v=>v.kind==='uploads')!;
  assert.throws(start,{code:'quota'});
  assert.equal(meter().used,storageLimits.uploads);
  assert.equal(meter().state,'full');
  assert.equal(s.tablet.read().notes[0].blocks[0].text,'Invented river notes');
  const credit=uploadRequest.parse({action:'uploadClip',owner,device,clip,transfer,command:{kind:'discard'}});
  assert.throws(()=>stageUpload(f.db,'workos',second,credit,at));
  assert.equal(meter().state,'full');
  stageUpload(f.db,'workos',first,credit,at);
  assert.equal(meter().used,0);
  const status=start();
  assert.deepEqual(start(),status);
  assert.equal(meter().used,data.length);
  assert.equal(report(second).uploads,1);
  assert.equal(data.toString(),'Local copy: 23');
});

test('individual holds appear on both devices and leave unrelated connections available',async t=>{
  const s=setup(t),{owner,report,f,second}=s,connector='d'.repeat(64);
  process.env.CARRY_SPEECH_BINDINGS=JSON.stringify([{owner,connector,dailySeconds:100,dailyCharacters:200,listenMicros:90,speakMicros:24}]);
  process.env.CARRY_MEMORY_BINDINGS=JSON.stringify([{owner,connector,dailyRequests:50,dailyCharacters:5000,index:'river-reads'}]);
  process.env.CARRY_PAUSED_FEATURES='worker, speech';
  const limited=report();
  assert.deepEqual(limited.paused,['speech','worker']);
  assert.deepEqual(report(second).paused,limited.paused);
  assert.equal(limited.remote,'available');
  assert.equal(limited.daily.find(v=>v.kind==='listen')?.state,'unavailable');
  assert.equal(limited.daily.find(v=>v.kind==='search')?.state,'available');
  assert.match(requestBlock(f.db,owner,1)!,/speech is paused/);
  assert.equal(requestBlock(f.db,owner,1,Date.now(),'memory'),undefined);
  let calls=0;
  const limit={slots:1,perWorkerCents:5,totalCents:5,until:Date.now()+500_000};
  assert.equal(await reconcileWorker(f.db,owner,limit,async()=>{calls++;return 'ready'}),'disabled');
  assert.equal(calls,0);
  process.env.CARRY_PAUSED_FEATURES='speech,unknown';
  assert.equal(report().remote,'paused');
  delete process.env.CARRY_PAUSED_FEATURES;
  assert.equal(report().daily.find(v=>v.kind==='listen')?.state,'available');
});

test('the offline forecast prices persistent storage when sleeping and counts shared service exactly once',()=>{
  assert.equal(worksheet().split('\n').length,17);
  assert.equal(new Set(worksheet().split('\n').map(row=>row.split('|').length)).size,1);
  for(const scenario of scenarios){
    const one=forecast(scenario,1),ten=forecast(scenario,10),hundred=forecast(scenario,100);
    assert(one.shared>0&&one.variable>0);
    assert.equal(hundred.shared,one.shared);
    assert.equal(one.total,one.perOwner);
    assert.equal(hundred.total,one.shared+100*one.variable);
    assert.equal(ten.perActiveDay,ten.total/(10*scenario.activeDays));
    assert.equal(hundred.workerSlots,100);
    assert.equal(hundred.attempts,100*scenario.attempts);
    assert(one.perOwner>ten.perOwner&&ten.perOwner>hundred.perOwner);
  }
  const asleep=forecast({...scenarios[0],cpuSeconds:0,awakeMinutes:0,outboundMB:0},1);
  assert.equal(asleep.hot,0);assert.equal(asleep.cold,asleep.variable);assert(asleep.cold>0);
  for(const invalid of [0,0.5,NaN,100_001])assert.throws(()=>forecast(scenarios[0],invalid));
  assert.throws(()=>forecast({...scenarios[0],activeDays:8},1));
  assert.throws(()=>forecast({...scenarios[0],awakeMinutes:5_000},1));
});

test('only the starting Apple device can release the exact reviewed temporary upload without losing its original',t=>{
  const s=setup(t),{f,space,owner,first,second,outsider,report}=s;
  const device=s.read().device,now=Date.now(),clip=id(),transfer=id(),bytes=Buffer.from('Local only · لن يتغير');
  const hash=createHash('sha256').update(bytes).digest('hex');
  const meta={title:'Private selection',space,origin:'picked',capturedAt:now,text:'Invented text',
    file:{name:'Private field notes.txt',bytes:bytes.length,sha256:hash}};
  const cmd=(command:object)=>uploadRequest.parse({action:'uploadClip',owner,device,clip,transfer,command});
  const begin=cmd({kind:'begin',metadata:meta}),stage=(value:typeof begin,session=first)=>stageUpload(f.db,'workos',session,value,now);
  stage(begin);
  const [row]=report().reservations;
  assert.equal(row.transfer,transfer);
  assert.equal(row.clip,clip);
  assert.equal(row.size,bytes.length);
  assert.equal(row.received,0);
  assert(!JSON.stringify(report()).includes(meta.file.name));
  const sibling=report(second);
  assert.equal(sibling.uploads,1);
  assert.equal(sibling.nextOtherExpiry,row.expires);
  assert.deepEqual(sibling.reservations,[]);
  assert(![row.transfer,row.clip,row.stamp,device,hash].some(id=>JSON.stringify(sibling).includes(id)));
  assert.deepEqual(report(outsider).reservations,[]);
  assert.equal(report(outsider).nextOtherExpiry,null);
  const pending=cmd({kind:'release',stamp:row.stamp,received:0});
  assert.throws(()=>stage(pending,second));
  assert.throws(()=>stage(pending,outsider));
  assert.throws(()=>stage(cmd({kind:'release',stamp:id(),received:0})),{code:'changed'});
  stage(cmd({kind:'part',offset:0,hash,data:bytes.toString('base64')}));
  assert.throws(()=>stage(pending),{code:'changed'});
  assert.equal(report().reservations[0].received,bytes.length);
  const release=cmd({kind:'release',stamp:row.stamp,received:bytes.length});
  stage(release);
  stage(release); // A lost response cannot charge or release another transfer.
  assert.equal(report().uploads,0);
  assert.equal(report(second).nextOtherExpiry,null);
  assert(!f.db.one('SELECT 1 FROM capture_parts WHERE transfer=?',transfer));
  stage(begin);
  stage(cmd({kind:'part',offset:0,hash,data:bytes.toString('base64')}));
  assert.throws(()=>stage(release),{code:'changed'});
  assert.notEqual(report().reservations[0].stamp,row.stamp);
  assert.equal(report().reservations[0].received,bytes.length);
  assert.equal(s.phone.read().notes[0].blocks[0].text,'Invented river notes');
  assert.equal(bytes.toString(),'Local only · لن يتغير');
});
