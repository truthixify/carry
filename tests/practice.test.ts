import test,{type TestContext} from 'node:test';
import assert from 'node:assert/strict';
import {randomUUID as id} from 'node:crypto';
import {fixture} from './workspace-fixture.ts';
import {checkLoop,type PracticeRequest,type PracticeSource,type ExamReference} from '../lib/carry/practice.ts';
import {reconcileInbox,messages} from '../lib/carry/alert-inbox.ts';
import {type CalendarValue} from '../lib/carry/calendar.ts';

function setup(t:TestContext,text='The arithmetic mean is the sum divided by the number of values.') {
  const f=fixture(t),phone=f.device('iPhone'),pad=f.device('iPad'),space=phone.create(),owner=phone.owner;
  const n=phone.write(space,text,'Study source'),note=n.note,card=id();
  const source:PracticeSource={kind:'passage',block:n.block,revision:1,start:0,end:text.length};
  const send=(command:PracticeRequest['command'],device=phone,operation=id())=>
    device.send({owner,operation,action:'practice',space,note,command});
  const make=(style:'card'|'exercise'|'loop'|'check',exam?:ExamReference)=>send({kind:'make',card,style,version:0,source,difficulty:'standard',exam});
  const read=(key=card)=>pad.read().library!.practice!.find(x=>x.id===key)!;
  return {f,phone,pad,owner,n,note,text,space,card,source,send,make,read};
}
test('controlled Second Try checks empty, singleton and multi-element arrays without writing project code',t=>{
  const s=setup(t,'Sum the values in an array using a loop. Test the last element.');
  const c=s.card,before=s.pad.read().notes;
  s.make('loop');
  const initial=s.read().round!;
  assert.deepEqual(initial.tests!.map(x=>x.length),[0,1,4,5]);
  const cmd=(n:number,last:-1|0|1)=>({kind:'answer' as const,card:c,version:n,round:n,seconds:12,
    choice:{kind:'loop' as const,program:{start:0 as const,limit:last,step:'add' as const}}});
  const key=id();
  const first=s.send(cmd(1,-1),s.pad,key);
  s.f.restart();
  assert.deepEqual(s.send(cmd(1,-1),s.pad,key).receipt,first.receipt);
  const miss=s.read();
  assert.equal(miss.attempts.length,1);assert.equal(miss.attempts[0].outcome,'missed');
  const results=miss.attempts[0].checks!;
  assert.equal(results[0].actual,0);assert.equal(results[1].actual,0);assert.equal(results[1].expected,4);
  assert.equal(results[2].actual,2);assert.equal(results[2].expected,7);
  assert.notDeepEqual(miss.round!.tests,initial.tests);
  s.send(cmd(2,0));
  assert(!s.read().mastered);
  s.send(cmd(3,0));
  const done=s.read();
  assert(done.mastered);assert.equal(done.streak,2);
  for(const a of done.attempts.slice(1))for(const v of a.checks!) {
    let result=0;for(const n of v.input)result+=n;
    assert.equal(v.actual,result);
  }
  assert.deepEqual(s.pad.read().notes,before);
  assert.equal(checkLoop({start:0,limit:1,step:'add'},1)[0].problem,'Read past the last element');
  assert.throws(()=>s.send({...cmd(4,0),choice:{kind:'text',text:'run something else'}}),{code:'changed'});
});
test('a corrected exercise retains earlier attempts and ambiguous answers require review',t=>{
  const {make,send,read,card,pad,phone,n}=setup(t);
  make('exercise');
  const r=read().round!;
  assert.equal(r.expected,'4');
  send({kind:'answer',card,version:1,round:1,choice:{kind:'text',text:'Not sure, about four'},seconds:22});
  assert.equal(read().attempts[0].outcome,'compare');
  send({kind:'judge',card,version:2,attempt:read().attempts[0].id,outcome:'correct'},pad);
  assert(!read().mastered);
  const nextPrompt=read().round!.prompt;
  assert.notEqual(nextPrompt,r.prompt);
  send({kind:'edit',version:3,card,concept:'Mean',prompt:'Mean of 2, 3 and 4?',expected:'3',difficulty:'short'});
  const adjusted=read();
  assert.equal(adjusted.round!.origin,'edited');
  assert.equal(adjusted.history.find(h=>h.prompt)?.prompt,nextPrompt);
  assert.equal(adjusted.attempts[0].prompt,r.prompt);
  assert.equal(adjusted.attempts.length,1);
  for(const version of [4,5])send({kind:'answer',version,card,round:version-3,choice:{kind:'text',text:'3'},seconds:11});
  assert.equal(read().mastered,false);
  phone.send({...n,operation:id(),base:1,text:'The current passage no longer teaches this.'});
  const old=read();
  assert.equal(old.state,'changed');assert(!old.excerpt&&!old.round);
  assert.equal(old.attempts.length,3);
  assert(!JSON.stringify(old).includes('Mean of 2'));
  assert.throws(()=>send({kind:'answer',version:old.version,card,round:3,seconds:15,choice:{kind:'text',text:'3'}}),{code:'changed'});
});
test('two exams stay fixed through rescheduling and a date edit affects only the linked card',t=>{
  const s=setup(t);
  function exam(key:string,days:number,version=0) {
    const day=new Date(Date.now()+days*86_400_000).toISOString().slice(0,10);
    const value:CalendarValue={kind:'exam',title:'Statistics',goal:'',start:{day,zone:'UTC',minute:540},priority:2,
      minutes:120,estimate:120,fixed:true,split:false,reminders:[10],needs:[],private:false};
    s.phone.send({...s.phone.mutation(),action:'calendar',command:{kind:'set',id:key,space:s.space,index:0,scope:'series',version,value}});
    return {entry:key,version:version+1,index:0};
  }
  const a=exam(id(),2),b=exam(id(),5),other=id();
  const dates=s.pad.read().library!.calendar;
  s.make('exercise',a);
  s.send({kind:'make',card:other,version:0,source:s.source,style:'card',difficulty:'short',exam:b});
  const due=messages(s.f.db,s.owner).filter(v=>v.source==='practice'&&v.active);
  assert.equal(due.length,2);
  assert.throws(()=>s.send({kind:'postpone',card:s.card,version:1,minutes:7*1440}),{code:'late'});
  s.send({kind:'skip',card:s.card,version:1});
  s.send({kind:'postpone',card:other,version:1,minutes:60});
  assert.deepEqual(s.phone.read().library?.calendar,dates);
  assert.equal(messages(s.f.db,s.owner).filter(v=>v.source==='practice'&&v.active).length,0);
  const revised=exam(a.entry,3,1);
  assert.equal(s.read().state,'reviewExam');
  assert.equal(s.read(other).state,'active');
  s.send({kind:'exam',card:s.card,version:s.read().version,exam:revised});
  assert.equal(s.read().state,'active');
  s.send({kind:'exclude',card:s.card,version:s.read().version,excluded:true});
  assert.equal(s.read().state,'excluded');
  reconcileInbox(s.f.db,s.owner,Date.now()+9*86400_000);
  assert(!messages(s.f.db,s.owner).some(v=>v.source==='practice'&&v.active));
});
test('a lecture mistake seeds one linked fresh check and the original remains unchanged',t=>{
  const s=setup(t),marker=id(),mistake=id();
  const r={...s.phone.mutation(),action:'lecture' as const,note:s.note,space:s.space};
  s.phone.send({...r,command:{kind:'save',marker,version:0,explain:true,value:{title:'Mean',question:'How do I calculate the mean?',
    time:0,before:0,after:1000,revision:1,passage:{block:s.n.block,start:0,end:s.text.length}}}});
  s.phone.send({...r,operation:mistake,command:{kind:'answer',marker,version:1,edition:1,answer:'7'}});
  const source:PracticeSource={kind:'lecture',marker,edition:1,mistake};
  const make={kind:'make' as const,version:0 as const,style:'check' as const,difficulty:'standard' as const,card:s.card,source};
  s.send(make);
  assert.equal(s.read().round?.expected,'5');
  assert.throws(()=>s.send({...make,card:id()}),{code:'exists'});
  assert.equal(s.pad.read().library!.practice?.length,1);
  assert.equal(s.pad.read().notes[0].revision,1);
  s.phone.send({...r,operation:id(),command:{kind:'trash',marker,version:2}});
  assert.equal(s.read().state,'changed');
  assert(!s.read().round);
});

test('corrected questions clear missed alerts and replacing withdrawn material cannot revive an old prompt',t=>{
  const s=setup(t);
  s.make('exercise');
  s.send({kind:'answer',card:s.card,version:1,round:1,choice:{kind:'text',text:'20'},seconds:15});
  const first=s.read();
  assert.equal(first.attempts[0].outcome,'missed');
  const prompt=first.attempts[0].prompt;
  s.send({kind:'edit',version:2,card:s.card,concept:'Mean',prompt:'Mean of 9 and 3?',expected:'6',difficulty:'short'});
  const corrected=messages(s.f.db,s.owner).find(v=>v.source==='practice'&&v.active);
  assert(corrected&&!corrected.needed);
  const fresh='Find the percentage by dividing the part by the whole and multiplying by 100.';
  s.phone.send({...s.n,operation:id(),base:1,text:fresh});
  const changed=s.read();assert.equal(changed.state,'changed');
  s.send({kind:'refresh',card:s.card,version:changed.version,source:{kind:'passage',revision:2,block:s.n.block,start:0,end:fresh.length}});
  const next=s.read();
  assert.equal(next.excerpt,fresh);
  assert.equal(next.attempts.length,1);
  assert.equal(next.attempts[0].prompt,undefined);
  assert(!JSON.stringify(next.history).includes(prompt!));
  assert.equal(next.streak,0);
  assert(!next.mastered);
});
