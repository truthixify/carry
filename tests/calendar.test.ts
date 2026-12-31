import assert from 'node:assert/strict';
import test from 'node:test';
import {randomUUID as key} from 'node:crypto';
import {fixture} from './workspace-fixture.ts';
import {calendarInstant,calendarValue,recurringDay,scheduledStamp,type CalendarValue,type CalendarWrite} from '../lib/carry/calendar.ts';

type Device=ReturnType<ReturnType<typeof fixture>['device']>;
const start={day:'2027-03-01',zone:'America/New_York',minute:9*60};
function value(extra:Partial<CalendarValue>={}):CalendarValue {
  return {kind:'class',title:'Reed ecology',goal:'Measure the river',start,priority:1,minutes:55,estimate:95,
    fixed:true,split:false,reminders:[15],needs:[],private:false,...extra};
}
const request=(d:Device,command:CalendarWrite['command']):CalendarWrite=>({
  ...d.mutation(),action:'calendar',command
});
const entries=(d:Device)=>d.read().library?.calendar??[];
const create=(d:Device,space:string,value:CalendarValue,id:string=key())=>request(d,{kind:'set',id,space,value,index:0,version:0,scope:'series'});

test('wall times keep source zone, distinguish both fall instants and catch gaps and invalid dates',()=>{
  const day={day:'2027-03-14',zone:start.zone};
  assert.equal(new Date(calendarInstant(day)).toISOString(),'2027-03-14T05:00:00.000Z');
  assert.equal(calendarInstant(day,true)-calendarInstant(day),23*3600_000);
  assert(!calendarValue.safeParse(value({start:{...day,minute:125}})).success);
  assert(!calendarValue.safeParse(value({start:{...day,zone:'Unknown/City'}})).success);
  assert(!calendarValue.safeParse(value({start:{...day,day:'2027-02-29'}})).success);
  const repeated={day:'2027-11-07',zone:start.zone,minute:95};
  assert.equal(calendarInstant({...repeated,late:true})-calendarInstant(repeated),3600_000);
  assert(!calendarValue.safeParse(value({available:{...day,day:'2027-03-15'},due:day})).success);
  assert(!calendarValue.safeParse(value({kind:'busy'})).success);
  assert(!calendarValue.safeParse(value({private:true,note:key()})).success);
});

test('weekly intervals, month ends and leap years are computed from their anchor, not drifted dates',()=>{
  const weekly=value({rule:{frequency:'weekly',interval:2,weekdays:[5,1,3],until:'2027-03-17'}});
  assert.deepEqual([0,1,2,3,4,5].map(n=>recurringDay(weekly,n)),['2027-03-01','2027-03-03','2027-03-05','2027-03-15','2027-03-17',undefined]);
  const monthly=value({start:{...start,day:'2028-01-31'},rule:{frequency:'monthly',interval:1,weekdays:[],monthEnd:true,count:4}});
  assert.deepEqual([0,1,2,3,4].map(n=>recurringDay(monthly,n)),['2028-01-31','2028-02-29','2028-03-31','2028-04-30',undefined]);
  const leap=value({start:{...start,day:'2028-02-29'},rule:{frequency:'yearly',interval:1,weekdays:[]}});
  assert.equal(recurringDay(leap,1),'2029-02-28');
  assert.equal(recurringDay(leap,4),'2032-02-29');
});

test('two Apple clients keep completions and exceptions across future edits, retries, conflicts and restart',t=>{
  const f=fixture(t),a=f.device('iPhone'),b=f.device('iPad'),space=a.create(),id=key();
  const one=value({rule:{frequency:'weekly',interval:1,weekdays:[1],count:7}});
  const original=create(a,space,one,id);
  const receipt=a.send(original).receipt!;
  assert.equal(receipt.calendar,id);
  assert.equal(receipt.calendarVersion,1);
  assert.deepEqual(a.send(original).receipt,receipt);
  assert.equal(entries(b).length,1);
  const complete=request(b,{kind:'status',space,id,index:0,version:1,status:'done',next:'Compare the banks',original:start});
  const completed=b.send(complete).receipt;
  assert.deepEqual(b.send(complete).receipt,completed);
  assert.throws(()=>a.send(request(a,{kind:'remove',id,space,version:1})),{code:'changed'});
  const second={...start,day:'2027-03-08'};
  const missed=request(a,{kind:'status',id,space,index:1,version:2,status:'skipped',next:'',original:second});
  a.send(missed);
  const third={...start,day:'2027-03-15'};
  const changed=request(b,{kind:'set',id,space,index:2,version:3,scope:'once',original:third,
    value:value({start:{...start,day:'2027-03-16'}})});
  b.send(changed);
  const fourth={...start,day:'2027-03-22'};
  const moved=request(a,{kind:'set',id,space,index:3,version:4,scope:'future',original:fourth,
    value:{...one,start:{...fourth,minute:720},rule:{...one.rule!,count:4}}});
  a.send(moved);
  f.restart();
  const [copy]=entries(b);
  assert.equal(copy.version,5);
  assert.equal(scheduledStamp(copy,1)!.minute,540);
  assert.equal(scheduledStamp(copy,3)!.minute,720);
  assert.equal(scheduledStamp(copy,7),undefined);
  assert.deepEqual(copy.history.map(h=>[h.index,h.original.day,h.status]),[[0,start.day,'done'],[1,second.day,'skipped']]);
  assert.equal(copy.exceptions[0].value.start.day,'2027-03-16');
  assert.throws(()=>b.send(request(b,{kind:'status',id,space,index:8,original:start,version:5,status:'done',next:''})),{code:'changed'});
  const undo=request(b,{kind:'undo',id,space,version:5,change:moved.operation});
  b.send(undo);
  assert.equal(entries(a)[0].segments.length,1);
  assert.equal(entries(a)[0].exceptions.length,1);
  assert.equal(entries(a)[0].history.length,2);
  assert.throws(()=>a.send(request(a,{kind:'undo',id,space,version:6,change:moved.operation})),{code:'changed'});
});

test('restoring an imported series on iPad preserves history, reopens just one date and rejects a competing copy',t=>{
  const f=fixture(t),phone=f.device('iPhone'),pad=f.device('iPad'),other=f.device('iPad','other');
  const space=phone.create(),id=key();
  const source={uid:'a'.repeat(64),calendar:'Rivers',sequence:1,imported:Date.now(),fingerprint:'b'.repeat(64)};
  const lesson=value({private:true,rule:{frequency:'weekly',interval:1,count:6,weekdays:[1]},source});
  const activity=phone.read().library?.activity;
  phone.send(create(phone,space,lesson,id));
  const mark=(index:number,version:number,status:'done'|'cancelled'|'open',day:string)=>request(pad,{
    kind:'status',space,id,index,version,original:{...start,day},status,next:'Read chapter two',
  });
  pad.send(mark(0,1,'done',start.day));
  pad.send(mark(1,2,'cancelled','2027-03-08'));
  pad.send(mark(2,3,'cancelled','2027-03-15'));
  const remove=request(phone,{kind:'remove',id,space,version:4});
  phone.send(remove);
  f.restart();
  assert.equal(entries(pad)[0].removed,true);
  const restore=request(pad,{kind:'undo',id,space,version:5,change:remove.operation});
  assert.throws(()=>pad.send(request(pad,{kind:'undo',id,space,version:5,change:key()})),{code:'changed'});
  const receipt=pad.send(restore).receipt;
  assert.deepEqual(pad.send(restore).receipt,receipt);
  const revised={...lesson,source:{...source,sequence:3}};
  pad.send(request(pad,{kind:'set',id,space,index:0,scope:'series',version:6,value:revised}));
  const reopen=mark(1,7,'open','2027-03-08');
  const opened=pad.send(reopen).receipt;
  f.restart();
  assert.deepEqual(pad.send(reopen).receipt,opened);
  const [saved]=entries(phone);
  assert.equal(entries(phone).length,1);
  assert.equal(saved.version,8);
  assert.equal(saved.removed,undefined);
  assert.equal(saved.segments[0].value.source?.sequence,3);
  assert.deepEqual(saved.history.map(h=>[h.index,h.status]),[[0,'done'],[1,'cancelled'],[2,'cancelled'],[1,'open']]);
  assert.equal(saved.history.at(-1)?.next,'Read chapter two');
  assert.deepEqual(saved.segments[0].value.reminders,[15]);
  assert.deepEqual(entries(other),[]);
  assert.deepEqual(phone.read().library?.activity,activity);

  const again=request(phone,{kind:'remove',id,space,version:8});
  phone.send(again);
  const replacement=key();
  pad.send(create(pad,space,revised,replacement));
  assert.throws(()=>phone.send(request(phone,{kind:'undo',id,space,version:9,change:again.operation})),{code:'duplicate'});
  assert.deepEqual(entries(phone).filter(v=>!v.removed).map(v=>v.id),[replacement]);
  assert.deepEqual(entries(phone).find(v=>v.id===id)?.history,saved.history);
});

test('planned time and exact deadline are independent, project edits and deletion reconcile',t=>{
  const f=fixture(t),a=f.device('iPhone'),b=f.device('iPad'),space=a.create(),id=key();
  const due={...start,zone:'Africa/Lagos',day:'2027-04-06',minute:720};
  const task=value({kind:'task',fixed:false,due,split:true});
  a.send(create(a,space,task,id));
  const original=b.read().spaces[0].organization!.tasks[0];
  assert.equal(original.due,due.day);
  assert.equal(original.id,id);
  const edit=request(a,{kind:'set',id,space,index:0,scope:'series',version:1,value:{...task,start:{...start,minute:775}}});
  a.send(edit);
  assert.deepEqual(entries(b)[0].segments[0].value.due,due);
  b.organize(space,{kind:'task',task:{...original,title:'New reading',done:true}});
  assert.equal(entries(a)[0].segments[0].value.title,'New reading');
  assert.equal(entries(a)[0].history.at(-1)?.status,'done');
  assert.throws(()=>a.send(request(a,{kind:'undo',space,id,version:3,change:edit.operation})),{code:'changed'});
  a.send(request(a,{kind:'status',id,space,index:0,original:{...start,minute:775},version:3,status:'open',next:''}));
  assert(!b.read().spaces[0].organization!.tasks[0].done);
  const next=value({kind:'session',task:id});
  b.send(create(b,space,next));
  b.organize(space,{kind:'dropTask',task:id});
  assert.equal(entries(a).length,1);
  assert.equal(entries(a)[0].segments[0].value.task,undefined);
});

test('an attached task must still match, dependencies cannot loop, removed links cannot be revived',t=>{
  const f=fixture(t),a=f.device('iPhone'),space=a.create(),id=key(),other=key();
  const n=a.write(space,'Sample notebook');
  const existing={title:'First',id,note:n.note,done:false,due:'2027-05-01'};
  a.organize(space,{kind:'task',task:existing});
  const linked={kind:'set' as const,id,space,index:0,version:0,scope:'series' as const,
    value:value({kind:'task',title:'First',note:n.note,due:{day:existing.due,zone:'UTC'}})};
  assert.throws(()=>a.send(request(a,linked)),{code:'changed'});
  assert.throws(()=>a.send(request(a,{...linked,existingTask:{title:existing.title}})),{code:'changed'});
  const proof={title:existing.title,due:existing.due,note:n.note};
  a.send(request(a,{...linked,existingTask:proof}));
  a.send(create(a,space,value({kind:'task',needs:[id]}),other));
  assert.throws(()=>a.send(request(a,{...linked,version:1,value:{...linked.value,parent:other}})),{code:'calendar'});
  a.send(create(a,space,value({kind:'routine',note:n.note})));
  a.remove(space,n.note);
  assert(!entries(a).some(e=>e.id===id));
  a.erase(space,n.note);
  a.organize(space,{kind:'finishRemoval',note:n.note});
  const remaining=entries(a);
  assert(!JSON.stringify(remaining).includes(n.note));
  assert(!remaining.some(e=>e.id===id));
  assert.deepEqual(remaining.find(e=>e.id===other)?.segments[0].value.needs,[]);
});

test('private commitments stay out of exports, activity and other accounts, and survive archive/restore',t=>{
  const f=fixture(t),a=f.device('iPad'),b=f.device('iPhone','other'),space=a.create(),id=key();
  const content=value({kind:'busy',private:true,title:'Private reading slot'});
  const before=a.read().library!.activity;
  a.send(create(a,space,content,id));
  assert.deepEqual(b.read().library?.calendar,undefined);
  assert.deepEqual(a.read().library!.activity,before);
  const {cursor,proof}=a.inspect(space,'export');
  assert(!JSON.stringify(a.send({action:'exportProject',owner:a.owner,space,cursor,proof}).project).includes(content.title));
  assert.throws(()=>b.send(create(b,space,content,id)),{code:'unavailable'});
  const unrelated=a.create();
  assert.throws(()=>a.send(create(a,unrelated,content,id)),{code:'unavailable'});
  a.archive(space);
  assert.deepEqual(entries(a),[]);
  assert.throws(()=>a.send(request(a,{kind:'remove',id,space,version:1})),{code:'closed'});
  a.organize(space,{kind:'restore'});
  assert.equal(entries(a)[0].segments[0].value.title,content.title);
  a.remove(space);a.erase(space);
  assert.deepEqual(entries(a),[]);
  a.organize(space,{kind:'finishRemoval'});
  assert.equal(f.db.all('SELECT id FROM calendar_entries WHERE owner=?',a.owner).length,0);
});

test('a plan preview expires on a new commitment but survives unrelated note edits and receipt retries',t=>{
  const f=fixture(t);
  const phone=f.device('iPhone'),pad=f.device('iPad');
  const space=key();
  phone.send({...phone.mutation(),action:'space',space,title:'Review'});
  const item=key(),work=value({kind:'session',fixed:false,reminders:[10],due:{...start,minute:720}});
  phone.send(create(phone,space,work,item));
  const move={...request(phone,{kind:'set',id:item,space,version:1,index:0,scope:'series',value:{...work,start:{...start,minute:640}}}),basis:{[item]:1}};
  const appointment=key();
  pad.send(create(pad,space,value({kind:'busy',private:true,start:{...start,minute:640}}),appointment));
  assert.throws(()=>phone.send(move),{code:'changed'});
  assert.equal(entries(phone).find(e=>e.id===item)?.version,1);
  const checked={...move,operation:key(),basis:{[item]:1,[appointment]:1},
    command:{...move.command,kind:'set' as const,id:item,space,version:1,index:0,scope:'series' as const,value:{...work,start:{...start,minute:585}}}};
  pad.send({...pad.mutation(),action:'save',space,note:key(),block:key(),base:0,title:'Notes',text:'No calendar change'});
  const receipt=phone.send(checked).receipt!;
  assert.equal(receipt.calendarVersion,2);
  assert.deepEqual(phone.send(checked).receipt,receipt);
  const current=entries(pad).find(e=>e.id===item)!;
  assert.deepEqual(current.segments[0].value.due,work.due);
  assert.deepEqual(current.segments[0].value.reminders,[10]);
  assert.equal(entries(pad).find(e=>e.id===appointment)?.version,1);
});

test('reviewing one overlap keeps sibling dates and rejects a newly occupied private slot',t=>{
  const f=fixture(t),phone=f.device('iPhone'),pad=f.device('iPad'),space=phone.create();
  const item=key(),exam=key(),extra=key();
  const session=value({kind:'session',fixed:false,minutes:45,reminders:[15],
    due:{...start,minute:795},rule:{frequency:'daily',interval:1,weekdays:[],count:3}});
  pad.send(create(pad,space,session,item));
  phone.send(request(phone,{kind:'status',id:item,space,index:0,version:1,status:'done',next:'',original:start}));
  const stamp={...start,day:'2027-03-02'};
  phone.send(create(phone,space,value({kind:'exam',start:stamp}),exam));
  const proposal=(minute:number,basis:Record<string,number>)=>{
    const changed={...session,start:{...stamp,minute},due:{...stamp,minute:795}};
    delete changed.rule;
    return {...request(pad,{kind:'set',id:item,space,index:1,version:2,scope:'once',original:stamp,value:changed}),basis};
  };
  const earlier=proposal(600,{[item]:2,[exam]:1});
  const busy=value({kind:'busy',title:'Private interval',private:true,start:{...stamp,minute:600},minutes:30});
  phone.send(create(phone,space,busy,extra));
  assert.throws(()=>pad.send(earlier),{code:'changed'});
  assert.equal(entries(phone).find(e=>e.id===item)?.exceptions.length,0);
  const approved=proposal(635,{[item]:2,[exam]:1,[extra]:1});
  const receipt=pad.send(approved).receipt!;
  f.restart();
  assert.deepEqual(pad.send(approved).receipt,receipt);
  const saved=entries(phone).find(e=>e.id===item)!;
  assert.equal(saved.version,3);
  assert.equal(saved.history[0].status,'done');
  assert.equal(saved.exceptions.length,1);
  assert.equal(saved.exceptions[0].index,1);
  assert.equal(saved.exceptions[0].value.start.minute,635);
  assert.deepEqual(saved.exceptions[0].value.reminders,[15]);
  assert.deepEqual(saved.exceptions[0].value.due,{...stamp,minute:795});
  assert.equal(scheduledStamp(saved,2)?.minute,540);
  assert.equal(entries(phone).find(e=>e.id===extra)?.version,1);
});

test('split undo restores both pieces atomically and refuses changed reminders',t=>{
  const f=fixture(t),a=f.device('iPhone'),b=f.device('iPad'),space=a.create();
  for(const alter of [false,true]) {
    const id=key(),companion=key();
    const task=value({kind:'task',title:'Prepare a reading',minutes:55,estimate:55,fixed:false,split:true});
    a.send(create(a,space,task,id));
    const first=request(a,{kind:'set',id,space,version:1,index:0,scope:'series',value:{...task,minutes:25}});
    a.send(first);
    const next={...task,kind:'session' as const,minutes:30,task:id,start:{...task.start,minute:700}};
    a.send(create(a,space,next,companion));
    const undo=request(a,{kind:'undo',id,space,version:2,change:first.operation,companion});
    if(alter) {
      b.send(request(b,{kind:'set',id:companion,space,version:1,index:0,scope:'series',
        value:{...next,reminders:[30]}}));
      assert.throws(()=>a.send(undo),{code:'changed'});
      assert.equal(entries(a).find(e=>e.id===id)?.segments[0].value.minutes,25);
      assert.deepEqual(entries(a).find(e=>e.id===companion)?.segments[0].value.reminders,[30]);
    } else {
      const changed=a.send(undo);
      assert.deepEqual(a.send(undo).receipt,changed.receipt);
      assert.equal(entries(b).find(e=>e.id===id)?.segments[0].value.minutes,55);
      assert(!entries(b).some(e=>e.id===companion&&!e.removed));
    }
  }
});
