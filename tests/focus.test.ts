import assert from 'node:assert/strict';
import test,{type TestContext} from 'node:test';
import {randomUUID as key} from 'node:crypto';
import {fixture} from './workspace-fixture.ts';
import type {FocusWrite,Program} from '../lib/carry/focus.ts';
import {focusElapsed} from '../lib/carry/focus.ts';

function timer(t:TestContext) {
  t.mock.timers.enable({apis:['Date'],now:Date.now()});
  const f=fixture(t),phone=f.device('iPhone'),pad=f.device('iPad');
  const space=phone.create(),note=phone.write(space,'River map').note,entry=key(),id=key();
  const value={kind:'task' as const,note,title:'Review the map',goal:'Map the bend',
    start:{day:'2027-03-01',zone:'America/New_York',minute:9*60},priority:1,minutes:30,estimate:60,
    fixed:false,split:false,reminders:[],needs:[],private:false};
  phone.send({...phone.mutation(),action:'calendar',command:{kind:'set',id:entry,space,value,index:0,version:0,scope:'series'}});
  const program:Program={entry,space,note,index:0,entryVersion:1,mode:'pomodoro',goal:value.goal,work:25,short:5,long:15,cycles:2};
  const call=(version:number,command:FocusWrite['command']):FocusWrite=>({...phone.mutation(),id,action:'focus',at:Date.now(),command,version});
  const start=(p=program)=>call(0,{kind:'start',program:p});
  const get=(d=phone)=>d.read().library?.focus?.find(s=>s.id===id)!;
  const tick=(minutes:number)=>t.mock.timers.tick(minutes*60000);
  return {f,phone,pad,start,program,call,get,tick};
}
const next={progress:'Found marker two',next:'Check scale'};

test('durable work, pause and two break lengths never complete the linked task',t=>{
  const {phone,pad,f,start,get,tick,call}=timer(t);
  const first=start(),receipt=phone.send(first).receipt;
  assert.deepEqual(phone.send(first).receipt,receipt);
  assert.throws(()=>pad.send({...start(),id:key()}));
  tick(9);
  phone.send(call(1,{kind:'pause'}));
  f.restart();tick(10);
  assert.equal(focusElapsed(get(pad),Date.now()),9*60000);
  phone.send(call(2,{kind:'resume'}));tick(17);
  assert.equal(focusElapsed(get(),Date.now()),25*60000);
  assert.equal(get().phase,'work');
  phone.send(call(3,{kind:'advance',...next}));tick(3);
  assert.equal(get().phase,'shortBreak');
  phone.send(call(4,{kind:'advance',...next}));tick(25);
  phone.send(call(5,{kind:'advance',...next}));tick(15);
  assert.equal(get().phase,'longBreak');
  phone.send(call(6,{kind:'finish',...next}));
  assert.deepEqual(get().intervals.map(i=>i.elapsed/60000),[25,3,25,15]);
  assert.equal(get(pad).next,next.next);
  assert.deepEqual(phone.read().library!.calendar![0].history,[]);
});

test('focus checkpoints keep their words across receipt loss, transfer and finish without counting another interval',t=>{
  const {f,phone,pad,start,call,get,tick,program}=timer(t);
  phone.send(start());
  tick(1);
  const first=call(1,{kind:'checkpoint',progress:'Marker at bridge',next:'Walk east'});
  const saved=phone.send(first).receipt!;
  assert.deepEqual(phone.send(first).receipt,saved);
  tick(2);
  const second=call(2,{kind:'checkpoint',progress:'Water at 30 cm',next:'Check units'});
  phone.send(second);
  assert.deepEqual(get(pad).checkpoints?.map(c=>[c.id,c.elapsed,c.progress]),[
    [first.operation,60000,'Marker at bridge'],[second.operation,180000,'Water at 30 cm']]);
  assert.equal(get(pad).intervals.length,0);
  assert.equal(JSON.stringify(get().log).includes('Marker at bridge'),false);
  const original=phone.read().device;
  phone.send(call(3,{kind:'offer',to:pad.read().device}));
  const late=call(4,{kind:'checkpoint',progress:'Offline draft',next:'Private local next step'});
  pad.send(call(4,{kind:'accept'}));
  const third=call(5,{kind:'checkpoint',progress:'Checked centimetres',next:'Try another site'});
  pad.send(third);
  tick(1);
  pad.send(call(6,{kind:'finish',...next}));
  const ignored=phone.send(late).receipt!;
  assert.equal(ignored.ignored,true);
  assert.deepEqual(phone.send(late).receipt,ignored);
  f.restart();
  const ended=get(phone);
  assert.deepEqual(ended.checkpoints?.map(c=>[c.id,c.device,c.next]),[
    [first.operation,original,'Walk east'],[second.operation,original,'Check units'],
    [third.operation,pad.read().device,'Try another site']]);
  assert.equal(ended.intervals.length,1);
  assert.equal(ended.intervals[0].elapsed,240000);
  assert.equal(ended.next,next.next);
  assert.equal(ended.log.at(-1)?.kind,'late-checkpoint');
  assert.equal(JSON.stringify(ended).includes('Offline draft'),false);
  assert.equal(phone.read().library?.calendar?.find(e=>e.id===program.entry)?.history.length,0);
  assert.equal(f.device('iPhone','invented-focus-other').read().library?.focus?.length??0,0);
  phone.archive(program.space);
  assert.equal(phone.read().library?.focus?.length??0,0);
});

test('transfer is acknowledged once, a late offline pause does not reopen a finished session',t=>{
  const {phone,pad,start,get,tick,call,program}=timer(t);
  const to=pad.read().device,from=phone.read().device;
  phone.send(start({...program,mode:'open',work:0}));tick(7);
  phone.send(call(1,{kind:'offer',to}));
  assert.equal(get(pad).device,from);
  const late=call(2,{kind:'pause'});
  assert.throws(()=>pad.send(call(2,{kind:'pause'})));
  pad.send(call(2,{kind:'accept'}));
  assert.equal(get().device,to);
  assert.throws(()=>phone.send(call(3,{kind:'pause'})));
  tick(2);
  pad.send(call(3,{kind:'finish',...next}));
  const r=phone.send(late).receipt!;
  assert.equal(r.ignored,true);
  assert.deepEqual(phone.send(late).receipt,r);
  assert.equal(get().log.at(-1)?.kind,'late-pause');
  assert.equal(get().phase,'finished');
  assert.equal(get().intervals[0].elapsed,9*60000);
  assert.equal(get().version,4);
  assert.equal(get().program.note,program.note);
});

test('declines, timeout, disappearing recipient and revoked controller require explicit recovery',t=>{
  const {phone,pad,start,get,tick,call,f}=timer(t);
  const to=pad.read().device,from=phone.read().device;
  phone.send(start());
  phone.send(call(1,{kind:'offer',to}));
  pad.send(call(2,{kind:'decline'}));
  phone.send(call(3,{kind:'offer',to}));
  tick(3);
  assert.equal(get().log.at(-1)?.kind,'timeout');
  assert.throws(()=>pad.send(call(4,{kind:'accept'})));
  assert.equal(get().device,from);
  phone.send(call(5,{kind:'offer',to}));
  phone.send({action:'revoke',device:to,owner:phone.owner});
  assert.equal(get().log.at(-1)?.kind,'unavailable');
  const peer=f.device('iPad');
  peer.send({action:'revoke',device:from,owner:peer.owner});
  assert.equal(get(peer).released,true);
  const paused=get(peer);
  tick(2);
  peer.send(call(paused.version,{kind:'recover'}));
  assert.equal(get(peer).device,peer.read().device);
  assert.equal(get(peer).paused,true);
  assert.equal(get(peer).spent,3*60000);
});

test('bind timers to visible materials, one account and a matching open task revision',t=>{
  const {f,phone,start,call,get,program}=timer(t);
  const stranger=f.device('iPhone','invented-2');
  assert.throws(()=>stranger.send({...start(),owner:stranger.owner}));
  assert.throws(()=>phone.send(start({...program,entryVersion:2})));
  const other=phone.write(program.space,'Other').note;
  assert.throws(()=>phone.send(start({...program,note:other})));
  phone.send(start());
  assert.equal(stranger.read().library?.focus,undefined);
  assert.throws(()=>phone.send(call(1,{kind:'offer',to:stranger.read().device})));
  phone.remove(program.space,program.note);
  assert.equal(get(),undefined);
  assert.throws(()=>phone.send(call(1,{kind:'pause'})));
});


test('focus carries the exact task passage through handoff and history, even after replacement, with no stored excerpt',async t=>{
  const {phone,pad,program,start,call,get,f}=timer(t);
  const {space,entry}=program,file=key(),data=Buffer.from('Find marker two. Find marker three.');
  await phone.upload({action:'importSource',...phone.mutation(),space,file,name:'Map.txt',bytes:data.length,data:data.toString('base64')});
  const task=pad.read().spaces.find(s=>s.id===space)!.organization!.tasks.find(x=>x.id===entry)!;
  const source={file,revision:'1',part:0,start:0,end:16};
  pad.organize(space,{kind:'task',task:{...task,source}});
  assert.throws(()=>phone.send(start()),{code:'changed'});
  const p={...program,entryVersion:2};
  phone.send(start(p));
  assert.deepEqual(get(pad).source,source);
  assert(!JSON.stringify(get(pad)).includes('Find marker two'));
  phone.send(call(1,{kind:'offer',to:pad.read().device}));
  pad.send(call(2,{kind:'accept'}));
  pad.organize(space,{kind:'task',task:{...task,source:{...source,start:17,end:35}}});
  f.restart();
  assert.deepEqual(get(pad).source,source);
  assert.equal(pad.send({action:'passage',owner:pad.owner,space,source:get(pad).source!}).passage?.excerpt?.match,'Find marker two.');
  pad.send(call(3,{kind:'finish',...next}));
  assert.equal(get().phase,'finished');
  assert.deepEqual(get().source,source);
  const other=f.device('iPad','other-class');
  assert(!JSON.stringify(other.read()).includes(file));
  assert.equal(other.send({action:'passage',owner:other.owner,space,source}).passage?.excerpt,undefined);
  assert.equal(phone.read().spaces.find(s=>s.id===space)!.organization!.tasks.find(x=>x.id===entry)!.done,false);
});
