import test,{type TestContext} from 'node:test';
import assert from 'node:assert/strict';
import {randomUUID as id} from 'node:crypto';
import {fixture} from './workspace-fixture.ts';
import {alertKey,messageRef} from '../lib/carry/alert-inbox.ts';
import {occurrenceOn,scheduleOn} from '../lib/carry/alert-store.ts';
import type {CalendarWrite,CalendarValue} from '../lib/carry/calendar.ts';
import type {AlertRequest,AlertSpec,AlertPreferences,AlertReference} from '../lib/carry/alerts.ts';

function example(t:TestContext) {
  const f=fixture(t),phone=f.device('iPhone'),pad=f.device('iPad');
  const owner=phone.owner,device=phone.read().device,space=phone.create(),rule=id();
  const spec:AlertSpec={kind:'wake',title:'Early',day:'2027-03-01',zone:'Africa/Lagos',minute:390,
    late:false,travels:true,weekdays:[1,3,5],devices:[device],spaces:[],snooze:10,alarm:true,overrideQuiet:true};
  const request=(command:AlertRequest['command']):AlertRequest=>({owner,operation:id(),action:'alerts',command});
  const add=()=>pad.send(request({kind:'schedule',id:rule,base:0,future:false,spec}));
  const occurrence:AlertReference={origin:'schedule',id:rule,version:1,index:20270301,lead:0};
  const box=()=>pad.read().library!.alerts!;
  const mark=(action:'snooze'|'read'|'dismiss'|'archive'|'skip'|'stop'|'open'|'observe',ref=occurrence)=>
    request({kind:'mark',action,items:[ref],at:Date.now(),until:action==='snooze'?Date.now()+300_000:undefined});
  return {f,phone,pad,owner,space,device,spec,request,add,rule,occurrence,box,mark};
}
test('account preferences, current device permissions and alarm confirmation remain separate across restart and revocation',t=>{
  const {f,phone,pad,space,device,spec,request,add,box,occurrence,owner}=example(t);
  const prefs:AlertPreferences={modes:{access:'immediate',brief:'muted',question:'digest'},quiet:[{day:1,start:1320,end:430}],
    zone:'UTC',travels:true,digest:480,lead:10,snooze:5,muted:[space],grouped:[],devices:[device],sound:false,badge:true,center:true,privatePreview:true,alarmTimer:false};
  const change=request({kind:'preferences',base:0,value:prefs});
  const receipt=pad.send(change).receipt;
  assert.deepEqual(pad.send(change).receipt,receipt);
  assert.throws(()=>phone.send({...change,operation:id()}));
  add();
  assert.equal(box().windows.length,0);
  const key=alertKey(owner,occurrence);
  const at=Date.parse('2027-03-01T05:30:00Z');
  phone.send(request({kind:'window',report:{checked:Date.now(),permission:'denied',alarms:'allowed',next:at,requests:[{key,at,alarm:true}]}}));
  f.restart();
  assert.deepEqual(box().preferences,prefs);
  assert.equal(box().windows[0].requests[0].key,key);
  assert.equal(box().windows[0].device,device);
  pad.send({owner,action:'revoke',device});
  assert.deepEqual(box().windows,[]);
  assert.deepEqual(box().schedules[0].segments[0],spec);
  assert.throws(()=>pad.send(request({kind:'schedule',id:id(),base:0,spec,future:false})));
});

test('first occurrence, count, a single skip and future edits keep the earlier rule and ignore stale callbacks',t=>{
  const {phone,pad,spec,add,mark,occurrence,request,rule,box}=example(t);
  add();
  const item=box().schedules[0];
  assert.equal(scheduleOn(item,'2027-03-02'),undefined);
  assert.equal(scheduleOn(item,'2027-03-03')?.minute,390);
  phone.send(mark('skip'));
  pad.send(request({kind:'schedule',id:rule,spec:{...spec,day:'2027-03-05',minute:440,count:2},base:1,future:true}));
  const next=box().schedules[0];
  assert.equal(scheduleOn(next,'2027-03-03')?.minute,390);
  assert.equal(scheduleOn(next,'2027-03-05')?.minute,440);
  assert.equal(scheduleOn(next,'2027-03-08')?.minute,440);
  assert.equal(scheduleOn(next,'2027-03-10'),undefined);
  assert.equal(phone.send(mark('snooze')).receipt?.ignored,true);
  assert.equal(box().marks[0].history.length,1);
  assert.throws(()=>phone.send(request({kind:'cancel',id:rule,base:1})));
  pad.send(request({kind:'cancel',id:rule,base:2}));
  assert.equal(phone.send(mark('snooze',{...occurrence,version:2,index:20270308})).receipt?.ignored,true);
});

test('editing a single wake time only replaces that date and future edits retain other requests across restart',t=>{
  const {f,phone,pad,mark,add,request,rule,spec,box,occurrence,owner}=example(t);
  add();
  const monday=occurrence,wednesday={...occurrence,index:20270303},friday={...occurrence,index:20270305};
  phone.send(mark('skip',monday));
  const single={...spec,minute:495,title:'One late morning',weekdays:[],day:'2027-03-03'};
  const change=request({kind:'schedule',id:rule,base:1,spec:single,single:true,future:false});
  const receipt=pad.send(change).receipt;
  assert.equal(receipt?.alertVersion,2);
  assert.deepEqual(pad.send(change).receipt,receipt);
  const revised=box().schedules[0];
  assert.equal(occurrenceOn(revised,'2027-03-01')?.version,1);
  assert.deepEqual(occurrenceOn(revised,'2027-03-03'),{version:2,spec:single});
  assert.deepEqual(occurrenceOn(revised,'2027-03-05'),{version:1,spec});
  assert.equal(scheduleOn(revised,'2027-03-04'),undefined);
  assert.equal(phone.send(mark('snooze',wednesday)).receipt?.ignored,true);
  assert.equal(phone.send(mark('snooze',{...wednesday,version:2})).receipt?.ignored,undefined);
  assert.equal(phone.send(mark('snooze',{...friday,version:2})).receipt?.ignored,true);
  assert.equal(phone.send(mark('snooze',friday)).receipt?.ignored,undefined);
  assert.throws(()=>phone.send({...change,operation:id()}));
  pad.send(request({kind:'schedule',id:rule,base:2,spec:{...spec,day:'2027-03-08',count:1,minute:420},future:true}));
  f.restart();
  const latest=box().schedules[0];
  assert.deepEqual(latest.segmentVersions,[1,3]);
  assert.deepEqual(occurrenceOn(latest,'2027-03-03'),{version:2,spec:single});
  assert.equal(occurrenceOn(latest,'2027-03-05')?.version,1);
  assert.equal(occurrenceOn(latest,'2027-03-08')?.version,3);
  assert.equal(occurrenceOn(latest,'2027-03-10'),undefined);
  assert.equal(occurrenceOn({...latest,segmentVersions:undefined},'2027-03-05')?.version,3);
  assert.equal(box().marks.find(m=>m.id===alertKey(owner,monday))?.stopped,true);
  assert.equal(box().marks.find(m=>m.id===alertKey(owner,friday))?.history.length,1);
  assert.equal(phone.send(mark('snooze',{...occurrence,index:20270308})).receipt?.ignored,true);
  pad.send(request({kind:'schedule',id:rule,base:3,spec:{...spec,day:'2027-03-03'},future:true}));
  assert.equal(box().schedules[0].exceptions,undefined);
  assert.equal(occurrenceOn(box().schedules[0],'2027-03-03')?.version,4);
  assert.equal(phone.send(mark('snooze',{...wednesday,version:2})).receipt?.ignored,true);
  pad.send(request({kind:'cancel',id:rule,base:4}));
  assert.equal(phone.send(mark('snooze',{...wednesday,version:4})).receipt?.ignored,true);
  assert.equal(scheduleOn(box().schedules[0],'2027-03-03'),undefined);
});

test('one date requires an active occurrence, current version and authorized device and project',t=>{
  const {f,phone,pad,mark,add,request,rule,spec,box,occurrence}=example(t);
  add();
  const other=f.device('iPad','unrelated'),otherSpace=other.create();
  const once={...spec,day:'2027-03-03',weekdays:[],minute:450};
  const single=(value:AlertSpec,base=1,future=false)=>request({kind:'schedule',id:rule,base,spec:value,future,single:true});
  phone.send(mark('skip'));
  for(const invalid of [spec,{...once,day:spec.day},{...once,day:'2027-03-02'},
    {...once,devices:[other.read().device]},{...once,spaces:[otherSpace]}])assert.throws(()=>pad.send(single(invalid)));
  assert.throws(()=>pad.send(single({...once,kind:'reminder',alarm:false,overrideQuiet:false})));
  assert.throws(()=>pad.send(single(once,1,true)));
  assert.throws(()=>other.send({...single(once),owner:other.owner}));
  assert(!JSON.stringify(other.read()).includes(rule));
  assert.equal(box().schedules[0].version,1);
  pad.send(single(once));
  pad.send(single({...once,minute:470},2));
  assert.equal(box().schedules[0].exceptions?.length,1);
  assert.equal(scheduleOn(box().schedules[0],once.day)?.minute,470);
  pad.send(request({kind:'schedule',id:rule,base:3,spec,future:false}));
  assert.equal(box().schedules[0].exceptions,undefined);
  assert.equal(phone.send(mark('snooze',{...occurrence,version:4})).receipt?.ignored,true);
  assert.throws(()=>pad.send(single({...once,day:spec.day},4)));
  assert.equal(box().marks[0].history.length,1);
});

test('read, dismissal, stop, and offline snooze are independent and duplicate delivery is idempotent',t=>{
  const {phone,pad,mark,add,box}=example(t);
  add();
  phone.send(mark('dismiss'));
  assert.equal(box().marks[0].read,false);
  const snooze=mark('snooze');
  const receipt=phone.send(snooze).receipt;
  assert.deepEqual(pad.send(snooze).receipt,receipt);
  assert(box().marks[0].snoozed);
  pad.send(mark('stop'));
  assert.equal(phone.send(mark('snooze')).receipt?.ignored,true);
  assert.equal(box().marks[0].snoozed,undefined);
  assert.deepEqual(box().marks[0].history.map(h=>h.action),['dismiss','snooze','stop']);
});

test('private class reminders use an opaque reference and a returned date rejects an old snooze',t=>{
  const {f,phone,pad,space,box,mark,owner}=example(t);
  const entry=id(),start={day:'2031-03-03',minute:540,zone:'America/New_York'};
  const source={calendar:'Private class calendar',uid:'7'.repeat(64),sequence:1,imported:Date.now(),fingerprint:'8'.repeat(64)};
  const value:CalendarValue={title:'Private seminar',kind:'class',goal:'',start,minutes:45,priority:1,estimate:45,fixed:true,split:false,
    private:true,reminders:[30],needs:[],source,rule:{frequency:'weekly',weekdays:[1],interval:1,count:4}};
  const write=(command:CalendarWrite['command']):CalendarWrite=>({action:'calendar',owner,operation:id(),command});
  phone.send(write({id:entry,space,version:0,kind:'set',index:0,scope:'series',value}));
  const ref:AlertReference={origin:'agenda',id:entry,version:1,index:1,lead:30};
  const original={...start,day:'2031-03-10'};
  const before=mark('snooze',ref);
  const change=(version:number,status:'cancelled'|'open')=>write({id:entry,space,version,kind:'status',index:1,original,status,next:'Private next step'});
  pad.send(change(1,'cancelled'));
  pad.send(change(2,'open'));
  f.restart();
  assert.equal(phone.send(before).receipt?.ignored,true);
  const active={...ref,version:3};
  const open=mark('open',active);
  const result=phone.send(open).receipt;
  assert.deepEqual(phone.send(open).receipt,result);
  const selected=box().marks.find(m=>m.id===alertKey(owner,active));
  assert(selected?.read);
  assert.equal(selected.history.length,1);
  assert(!box().marks.some(m=>m.id===alertKey(owner,ref)));
  assert.equal(pad.read().library!.calendar![0].history.at(-1)?.status,'open');
  for(const text of [value.title,source.calendar,source.uid,'Private next step'])assert(!JSON.stringify(box()).includes(text));
  assert(!JSON.stringify(f.device('iPad','other').read()).includes(entry));
});

test('a durable review alert opens the right decision without copying private text into delivery metadata',t=>{
  const {f,phone,pad,space,box,mark}=example(t);
  const note=phone.write(space,'Do not send this line','Private river');
  const source={note:note.note,revision:1};
  const decision=phone.send({...phone.mutation(),action:'decision',space,command:{kind:'prepare',proposal:{
    source,summary:'Check the river',effect:{kind:'warning',target:source,detail:'Read the source list'}}}}).receipt!.decision!;
  const m=box().messages.find(m=>m.source==='decision')!;
  assert.equal(m.target,decision);
  assert(!/river|source list|send this line/i.test(JSON.stringify(m)));
  pad.send(mark('archive',messageRef(m)));
  f.restart();
  assert.equal(phone.read().library?.decisions?.[0].state,'open');
  assert(box().marks.some(r=>r.ref.id===m.id&&r.archived));
  phone.send({...phone.mutation(),space,action:'decision',command:{kind:'respond',decision,choice:'acknowledge',version:1}});
  assert.equal(box().messages.find(v=>v.id===m.id)?.active,false);
  assert.equal(pad.send(mark('snooze',messageRef(m))).receipt?.ignored,true);
  assert.equal(f.device('iPhone','someone-else').read().library?.alerts,undefined);
});

test('a completed reminder stays closed after a disconnected snooze and duplicate replay',t=>{
  const {f,phone,pad,space,box,mark,owner}=example(t);
  const entry=id(),start={day:'2031-03-03',minute:540,zone:'UTC'};
  const value:CalendarValue={title:'Plot the readings',kind:'task',goal:'',start,minutes:25,priority:1,
    estimate:25,fixed:false,split:false,private:false,reminders:[10],needs:[]};
  const write=(command:CalendarWrite['command']):CalendarWrite=>({action:'calendar',owner,operation:id(),command});
  phone.send(write({id:entry,space,version:0,kind:'set',index:0,scope:'series',value}));
  const ref:AlertReference={origin:'agenda',id:entry,version:1,index:0,lead:10};
  const pending=mark('snooze',ref);
  assert.equal(phone.send(mark('snooze',{...ref,lead:15})).receipt?.ignored,true);
  assert.equal(phone.send(mark('snooze',{...ref,origin:'deadline'})).receipt?.ignored,true);
  pad.send(write({id:entry,space,version:1,kind:'status',index:0,original:start,status:'done',next:''}));
  f.restart();
  const ignored=phone.send(pending).receipt;
  assert.equal(ignored?.ignored,true);
  assert.deepEqual(phone.send(pending).receipt,ignored);
  assert.equal(phone.send(mark('snooze',{...ref,version:2})).receipt?.ignored,true);
  assert(!box().marks.some(m=>m.ref.id===entry&&m.snoozed));
  const target=pad.read().library?.calendar?.find(row=>row.id===entry);
  assert.equal(target?.history.at(-1)?.status,'done');
  assert.equal(target?.version,2);
});
