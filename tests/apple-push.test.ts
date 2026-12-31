import test,{type TestContext} from 'node:test';
import assert from 'node:assert/strict';
import {randomBytes,randomUUID as id} from 'node:crypto';
import {fixture} from './workspace-fixture.ts';
import {alertKey,messageRef} from '../lib/carry/alert-inbox.ts';
import type {AlertPreferences,ApplePushRequest} from '../lib/carry/alerts.ts';
import {deliverApple,releaseTime,type Submission} from '../lib/carry/apple-delivery.ts';
import {pushConfig} from '../lib/carry/apple-registration.ts';
import {payload} from '../lib/carry/apns.ts';

function sample(t:TestContext) {
  const keys=['CARRY_APNS_ENVIRONMENT','CARRY_APNS_STORAGE_KEY'] as const;
  const saved=keys.map(k=>process.env[k]);
  t.after(()=>keys.forEach((k,i)=>{if(saved[i]===undefined)delete process.env[k];else process.env[k]=saved[i];}));
  process.env.CARRY_APNS_ENVIRONMENT='development';
  process.env.CARRY_APNS_STORAGE_KEY=randomBytes(32).toString('hex');
  const config=pushConfig()!;
  const f=fixture(t),phone=f.device('iPhone'),pad=f.device('iPad');
  const space=pad.create(),owner=phone.owner,device=phone.read().device,tablet=pad.read().device;
  const prefs:AlertPreferences={modes:{sync:'immediate',job:'immediate'},quiet:[],zone:'UTC',travels:true,digest:480,
    lead:10,snooze:10,muted:[],grouped:[],devices:[device,tablet],sound:true,badge:true,center:true,privatePreview:true,alarmTimer:false};
  const settings=(value:AlertPreferences,base:number)=>pad.send({...pad.mutation(),action:'alerts',command:{kind:'preferences',value,base}});
  settings(prefs,0);
  const token=randomBytes(40).toString('hex');
  const enroll=(raw=token,target=device):ApplePushRequest=>({action:'applePush',owner,device:target,
    command:{kind:'enroll',environment:'development',token:raw,zone:'UTC',permission:'allowed',sound:true,disabled:[]}});
  assert.equal(phone.send(enroll()).applePush?.state,'registered');
  const alert=()=>{
    const note=pad.write(space,'Sensitive course text','Private paragraph');
    const source={note:note.note,revision:1};
    const decision=pad.send({...pad.mutation(),action:'decision',space,command:{kind:'prepare',proposal:{
      source,summary:'Review draft',effect:{kind:'warning',target:source,detail:'Check statement'}}}}).receipt!.decision!;
    return phone.read().library!.alerts!.messages.find(m=>m.target===decision)!;
  };
  const sent:Submission[]=[];
  const submit=async(packet:Submission)=>{sent.push(packet);return {status:200};};
  const tick=(when=Date.now())=>deliverApple(f.db,config,submit,()=>when);
  return {f,phone,pad,config,owner,space,device,tablet,token,prefs,settings,enroll,alert,sent,tick};
}
test('registration belongs only to the active Apple device and never enters notes, public payloads or receipts',async t=>{
  const {f,phone,pad,device,owner,token,enroll,alert,tick,sent}=sample(t);
  assert.throws(()=>pad.send(enroll()));
  assert.throws(()=>f.device('iPhone','other').send(enroll()));
  assert.throws(()=>phone.send(enroll('invalid')));
  const web=f.device('Web');
  assert.throws(()=>web.send(enroll(token,web.read().device)));
  const item=alert();
  const stored=JSON.stringify([phone.read(),f.db.all('SELECT * FROM apple_endpoints'),f.db.all('SELECT * FROM operations')]);
  assert(!stored.includes(token));
  assert.equal((await tick()).submitted,1);
  assert.equal(sent[0].token,token);
  assert.equal(sent[0].event,item.id);
  assert.deepEqual(Object.keys(JSON.parse(payload(sent[0]))).sort(),['aps','event','expires','grouped']);
  for(const value of [token,owner,device,item.target,'Sensitive','Private','Review draft'])assert(!payload(sent[0]).includes(value));
  f.restart();
  assert.equal((await tick()).submitted,0);
  assert(!phone.read().library!.alerts!.marks.some(m=>m.ref.id===item.id));
  assert.equal(phone.send({action:'applePush',owner,device,command:{kind:'remove'}}).applePush?.state,'removed');
  alert();await tick();assert.equal(sent.length,1);
});
test('rotation during a late rejection keeps the new token and revocation cancels a pending retry',async t=>{
  const {f,config,phone,pad,device,tablet,owner,token,enroll,alert,tick,sent}=sample(t);
  const next=randomBytes(32).toString('hex'),other=randomBytes(35).toString('hex');
  const item=alert();
  await deliverApple(f.db,config,async packet=>{
    assert.equal(packet.token,token);
    phone.send(enroll(next));
    return {status:410};
  });
  await tick();
  assert.equal(sent[0].token,next);
  assert.equal(sent[0].event,item.id);
  pad.send(enroll(other,tablet));
  alert();
  const now=Date.now();
  const result=await deliverApple(f.db,config,async()=>({status:503}),()=>now);
  assert.equal(result.retry,2);
  assert.equal((await tick(now+30000)).submitted,0);
  pad.send({action:'revoke',owner,device});
  assert.equal((await tick(now+16*60_000)).submitted,1);
  assert.equal(sent.at(-1)?.token,other);
  assert(!f.db.one('SELECT device FROM apple_endpoints WHERE device=?',device));
  pad.send({action:'signOut'});
  assert.equal(f.db.all('SELECT device FROM apple_endpoints').length,0);
});
test('denial, project mute, local ownership, stale changes, read actions and expiry suppress submission',async t=>{
  const {phone,owner,space,prefs,settings,alert,tick,sent}=sample(t);
  const item=alert(),now=Date.now();
  settings({...prefs,muted:[space]},1);await tick();
  settings(prefs,2);
  const key=alertKey(owner,messageRef(item));
  const window=(permission:'denied'|'allowed',requests:{key:string;at:number;alarm:boolean}[]=[])=>phone.send({
    ...phone.mutation(),action:'alerts',command:{kind:'window',report:{checked:Date.now(),permission,alarms:'denied',requests}}});
  window('denied');await tick();
  window('allowed',[{key,at:now+60_000,alarm:false}]);await tick();
  window('allowed');
  phone.send({...phone.mutation(),action:'alerts',command:{kind:'mark',items:[messageRef(item)],at:now,action:'read'}});
  await tick();
  const stale=alert();
  phone.send({...phone.mutation(),space,action:'decision',command:{kind:'respond',decision:stale.target,choice:'acknowledge',version:1}});
  await tick();alert();await tick(now+25*3600_000);
  assert.equal(sent.length,0);
});
test('quiet hours, local time, daily groups and uninterrupted focus hold routine events',async t=>{
  const {prefs,settings,alert,tick,sent,phone,pad}=sample(t);
  const at=Date.parse('2027-01-04T23:00:00Z'),wake=Date.parse('2027-01-05T07:00:00Z');
  const q={...prefs,quiet:[{day:1,start:22*60,end:420}]};
  assert(!releaseTime(at,at,false,q,'UTC'));
  assert(!releaseTime(at,wake-1,false,q,'UTC'));
  assert(releaseTime(at,wake,false,q,'UTC')?.grouped);
  assert(!releaseTime(at,wake,true,q,'UTC'));
  assert(releaseTime(at,wake,true,q,'Africa/Lagos')?.grouped);
  assert(!releaseTime(at,wake,false,q,'UTC',{paused:false,phase:'work',limit:0,since:at,spent:0}));
  const now=new Date(),minute=(now.getUTCHours()*60+now.getUTCMinutes()+3)%1440;
  settings({...prefs,grouped:[alert().space!],digest:minute},1);
  alert();await tick();assert.equal(sent.length,0);
  await tick(now.valueOf()+4*60_000);
  assert.equal(sent.length,1);assert(sent[0].grouped);
  assert.equal(phone.read().library?.alerts?.groups?.[0].length,2);
  assert.equal(pad.read().library?.alerts?.groups,undefined);
});
test('isolated Box sample revision opens the exact evidence issue and retiring a token leaves the inbox intact',async t=>{
  const {f,config,phone,pad,space,device}=sample(t);
  const note=pad.write(space,'We received 40 responses.','Survey');
  const info=await pad.box(space,{kind:'connect',account:'field',purpose:'Check field survey',exportCopies:true});
  const {connection,file}=info.receipt!;
  const source={file:file!,position:{kind:'cell' as const,key:'Place',row:'West',column:'Responses'},revision:'101',capturedAt:Date.now()};
  const citation={id:id(),kind:'annotation',block:note.block,style:'citation',author:'Student',text:'Report',
    revision:1,start:12,end:14,excerpt:'40',evidence:source};
  const blocks=pad.read().notes.find(n=>n.id===note.note)!.blocks;
  pad.send({...note,blocks:[...blocks,citation],base:1,operation:id(),commands:['annotate']});
  await pad.box(space,{kind:'simulate',connection:connection!,scenario:'revised'});
  await pad.box(space,{kind:'refresh',connection:connection!});
  const sent:Submission[]=[];
  await deliverApple(f.db,config,async packet=>{sent.push(packet);return {status:400,reason:'BadDeviceToken'};});
  assert.equal(sent.length,1);
  assert(!f.db.one('SELECT device FROM apple_endpoints WHERE device=?',device));
  f.restart();
  const state=phone.read().library!;
  const m=state.alerts!.messages.find(x=>x.id===sent[0].event)!;
  assert.equal(m.category,'sync');
  assert.equal(m.note,note.note);
  assert(state.decisions!.some(d=>d.id===m.target&&d.space===space&&d.version===m.version&&d.evidence));
  for(const value of ['Survey','West','Responses',source.file,note.note])assert(!payload(sent[0]).includes(value));
});

test('ending or pausing open work releases a single current group even when the worker was asleep',async t=>{
  t.mock.timers.enable({apis:['Date'],now:Date.now()});
  const {phone,pad,space,alert,sent,tick}=sample(t);
  const entry=id(),session=id();
  const value={kind:'task' as const,title:'Field report',goal:'Look at one graph',priority:1,
    start:{day:'2027-03-01',zone:'UTC',minute:540},minutes:30,estimate:45,
    fixed:false,split:false,reminders:[],needs:[],private:false};
  phone.send({...phone.mutation(),action:'calendar',command:{kind:'set',id:entry,space,value,index:0,version:0,scope:'series'}});
  const program={space,entry,entryVersion:1,index:0,mode:'open' as const,goal:value.goal,work:0,short:5,long:15,cycles:2};
  const control=(version:number,command:import('../lib/carry/focus.ts').FocusWrite['command'])=>
    phone.send({...phone.mutation(),action:'focus',id:session,at:Date.now(),command,version});
  control(0,{kind:'start',program});
  for(const round of [0,1]) {
    t.mock.timers.tick(1_000);
    const a=alert(),b=alert(),read=alert();
    pad.send({...pad.mutation(),action:'alerts',command:{kind:'mark',items:[messageRef(read)],at:Date.now(),action:'read'}});
    t.mock.timers.tick(120_000);
    if(!round){await tick();assert.equal(sent.length,0);}
    if(round)control(3,{kind:'finish',progress:'Updated',next:'Check next page'});
    else control(1,{kind:'pause'});
    t.mock.timers.tick(30_000);
    await tick();
    assert.equal(sent.length,round+1);
    assert(sent[round].grouped);
    const groups=phone.read().library!.alerts!.groups!;
    assert(groups.some(items=>items.length===2&&items.includes(a.id)&&items.includes(b.id)));
    assert(!groups.some(items=>items.includes(read.id)));
    assert(!pad.read().library!.alerts!.groups);
    await tick();
    assert.equal(sent.length,round+1);
    if(!round)control(2,{kind:'resume'});
  }
});
test('a daily group held by focus releases when the current session ends, including a quiet boundary',t=>{
  const {prefs}=sample(t);
  const at=Date.parse('2027-01-04T07:30:00Z'),end=Date.parse('2027-01-04T08:05:00Z');
  const timer={phase:'work' as const,paused:false,since:at,limit:35*60_000,spent:0};
  assert.equal(releaseTime(at,end-1,true,prefs,'UTC',timer),undefined);
  assert.deepEqual(releaseTime(at,end,true,prefs,'UTC',timer),{release:end,grouped:true});
  const quiet={...prefs,quiet:[{day:1,start:480,end:510}]};
  assert.equal(releaseTime(at,end,true,quiet,'UTC',timer),undefined);
  assert(releaseTime(at,end+25*60_000,true,quiet,'UTC',timer)?.grouped);
});
