import assert from 'node:assert/strict';
import test,{type TestContext} from 'node:test';
import {randomUUID as id} from 'node:crypto';
import {fixture} from './workspace-fixture.ts';
import {memoryAction} from '../lib/carry/memory-store.ts';
import {workOSLogin} from '../lib/carry/identity.ts';
import type {CalendarValue,CalendarWrite} from '../lib/carry/calendar.ts';

function setup(t:TestContext) {
  const f=fixture(t),phone=f.device('iPhone'),pad=f.device('iPad'),owner=phone.owner,space=phone.create();
  const entry=id(),utc=new Date(Date.now()).toISOString().slice(0,10),tomorrow=new Date(Date.now()+86400000).toISOString().slice(0,10);
  const value:CalendarValue={kind:'task',title:'Read the survey',goal:'Prepare response',priority:1,
    start:{day:utc,zone:'UTC',minute:570},minutes:30,estimate:30,split:false,reminders:[5],needs:[],private:false,fixed:false};
  const create=(v=value,key:string=entry)=>phone.send({...phone.mutation(),action:'calendar',command:{kind:'set',space,id:key,value:v,index:0,scope:'series',version:0}});
  const move=():CalendarWrite=>({...pad.mutation(),action:'calendar',basis:{[entry]:1},
    assistant:{day:tomorrow,zone:'UTC',reviewed:Date.now(),policy:0},
    command:{kind:'set',space,id:entry,version:1,index:0,scope:'series',value:{...value,start:{day:tomorrow,zone:'UTC',minute:600}}}});
  const read=()=>phone.read().library!.calendar!.find(s=>s.id===entry)!;
  return {f,phone,pad,owner,space,entry,value,create,move,read};
}
test('tomorrow approval follows the exact calendar version and has a reversible activity entry',t=>{
  const s=setup(t);s.create();
  const proposal=s.move();
  const result=s.pad.send(proposal).receipt!;
  assert.equal(result.calendarVersion,2);
  assert.equal(s.read().segments[0].value.start.day,proposal.assistant?.day);
  assert.equal(s.pad.send(proposal).receipt?.operation,result.operation);
  const entry=s.phone.read().library!.activity.find(e=>e.id===result.operation)!;
  assert.equal(entry.calendar,s.entry);assert.equal(entry.calendarVersion,2);assert.equal(entry.calendarIndex,0);
  assert(!JSON.stringify(entry).includes(s.value.title));
  s.phone.send({...s.phone.mutation(),action:'calendar',command:{kind:'undo',id:s.entry,space:s.space,version:2,change:result.operation}});
  assert.equal(s.read().segments[0].value.start.day,s.value.start.day);
});
test('target edits, private appointments, late execution and a new commitment require another review',t=>{
  const s=setup(t);s.create();
  const change=s.move();
  assert(change.command.kind==='set');change.command.value.title='Unapproved replacement';
  assert.throws(()=>s.pad.send(change),{code:'changed'});
  const expired=s.move();expired.assistant!.reviewed-=901_000;
  assert.throws(()=>s.pad.send(expired),{code:'changed'});
  const original=s.move();
  const fixed=id();
  s.create({...s.value,kind:'busy',title:'Unpublished',private:true,fixed:true},fixed);
  assert.throws(()=>s.pad.send(original),{code:'changed'});
  assert.equal(s.read().version,1);
  const wrong=s.move();
  assert(wrong.command.kind==='set');wrong.command.id=fixed;wrong.basis![fixed]=1;
  assert.throws(()=>s.pad.send(wrong),{code:'changed'});
  assert(!s.phone.read().library!.activity.some(a=>a.calendar===fixed));
});
test('withdrawing a project from memory blocks a move even after the earlier preview',async t=>{
  const s=setup(t);s.create();
  const proposed=s.move();
  const session=workOSLogin(s.f.db,{subject:'invented-1',name:'Reader',providerSession:id()},'iPhone');
  await memoryAction(s.f.db,'workos',session,{owner:s.owner,action:'memory',command:{kind:'exclude',space:s.space,
        operation:id(),version:0,excluded:true}});
  assert.throws(()=>s.pad.send(proposed),{code:'changed'});
  proposed.assistant!.policy=1;
  assert.throws(()=>s.pad.send(proposed),{code:'changed'});
  assert.equal(s.read().version,1);
  assert(!s.phone.read().library!.activity.some(v=>v.id===proposed.operation));
});
