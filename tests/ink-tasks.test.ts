import { test, type TestContext } from 'node:test';
import assert from 'node:assert/strict';
import { randomUUID as id } from 'node:crypto';
import { request, type Account } from '../lib/carry/contract.ts';
import { fixture } from './workspace-fixture.ts';
import { page } from './paper-fixture.ts';
import { apply,download,prepare,review } from './interchange.ts';
import { unpack,pack } from '../lib/carry/archive.ts';

function example(t:TestContext) {
  const f=fixture(t),phone=f.device('iPhone'),pad=f.device('iPad');
  const space=pad.create(),write=pad.write(space,'Measure the inlet');
  const first=page(0),second=page(1);
  const region={page:first.id,stamp:first.stamp,x:73,y:160,width:320,height:80};
  const source={page:first.id,stamp:first.stamp,x:56,y:164,width:246,height:82};
  const blocks=[{id:write.block,kind:'text',text:write.text},{id:id(),kind:'text',text:'At noon',inkSource:source}];
  pad.send({...write,...pad.mutation(),base:1,pages:[first,second],blocks,commands:['insert']});
  const task={id:id(),title:'Check tide',note:write.note,done:false,ink:region};
  return {f,phone,pad,space,write,first,second,region,task,source};
}

test('a project task keeps the exact sheet version on a second device, retry and unrelated edits',t=>{
  const {f,phone,pad,space,task,region,first,write}=example(t);
  assert.equal(pad.read().library?.inkTasks,true);
  const command=pad.command(space,{kind:'task',task});
  const receipt=pad.send(command).receipt;
  f.restart();
  assert.deepEqual(phone.send(command).receipt,receipt);
  const tasks=()=>phone.read().spaces.find(s=>s.id===space)!.organization!.tasks;
  assert.deepEqual(tasks(),[task]);
  const {ink:_,...oldClient}=task;
  phone.organize(space,{kind:'task',task:{...oldClient,done:true}});
  assert.deepEqual(tasks(),[{...task,done:true}]);
  const revised={...first,stamp:id(),drawing:page(5).drawing};
  pad.send({...write,...pad.mutation(),base:2,pages:[revised]});
  assert.equal(tasks()[0].ink?.stamp,region.stamp);
  assert.throws(()=>phone.organize(space,{kind:'task',task:{...task,id:id()}}),{code:'changed'});
  phone.organize(space,{kind:'task',task:{...task,ink:{...region,stamp:revised.stamp}}});
  assert.equal(tasks()[0].ink?.stamp,revised.stamp);
  phone.organize(space,{kind:'task',task:oldClient,removeInk:true});
  assert.deepEqual(tasks(),[oldClient]);
});

test('wrong owner, note, sheet, removed pages and out-of-range boxes never create a task link',t=>{
  const {f,phone,pad,space,task,region,first,write}=example(t);
  const other=f.device('iPad','unrelated');
  const elsewhere=phone.create(),different=phone.write(space,'Different sheet');
  assert.throws(()=>other.organize(space,{kind:'task',task}),{code:'unavailable'});
  assert.throws(()=>pad.organize(elsewhere,{kind:'task',task}),{code:'unavailable'});
  assert.throws(()=>phone.organize(space,{kind:'task',task:{...task,note:different.note}}),{code:'changed'});
  assert.throws(()=>phone.organize(space,{kind:'task',task:{...task,ink:{...region,page:id()}}}),{code:'changed'});
  for(const patch of [{width:0},{x:-1},{y:960},{height:900},{width:1.5},{raw:'x'}]) {
    const input=phone.command(space,{kind:'task',task:{...task,ink:{...region,...patch}}});
    assert.equal(request.safeParse(input).success,false);
  }
  assert.equal(request.safeParse(phone.command(space,{kind:'task',task:{...task,note:undefined}})).success,false);
  const removed={...first,stamp:id(),removed:true};
  pad.send({...write,...pad.mutation(),base:2,pages:[removed]});
  assert.throws(()=>phone.organize(space,{kind:'task',task:{...task,ink:{...region,stamp:removed.stamp}}}),{code:'changed'});
  assert.equal(pad.read().spaces.find(s=>s.id===space)!.organization?.tasks.length??0,0);
  assert(!JSON.stringify(other.read()).includes(first.id));
});

test('copy and editable export rebind tasks and approved transcriptions only to included handwriting',async t=>{
  const {f,phone,pad,space,task,region,source,first,write}=example(t);
  phone.organize(space,{kind:'task',task});
  const check=(state:Account,project:string)=>{
    const copied=state.notes.find(n=>n.space===project)!;
    const sheet=copied.pages!.find(p=>p.drawing===first.drawing)!;
    const rebound=state.spaces.find(s=>s.id===project)!.organization!.tasks[0];
    assert.notEqual(rebound.id,task.id);
    assert.notEqual(rebound.note,write.note);
    assert.equal(rebound.note,copied.id);
    assert.notEqual(sheet.id,first.id);
    assert.notEqual(sheet.stamp,first.stamp);
    assert.deepEqual(rebound.ink,{...region,page:sheet.id,stamp:sheet.stamp});
    assert.deepEqual(copied.blocks[1].inkSource,{...source,page:sheet.id,stamp:sheet.stamp});
  };
  const copy=()=>{
    const destination=id();
    const {proof}=phone.inspect(space,'copy',undefined,destination);
    pad.organize(space,{kind:'copy',destination,proof,title:'Independent fieldwork'});
    return destination;
  };
  const dest=copy();
  check(phone.read(),dest);
  const restored=f.device('iPhone','restored');
  const zip=await download(pad,await prepare(pad,space,{history:true}));
  const result=apply(restored,await review(restored,new Map([['Fieldwork.zip',zip]])));
  check(restored.read(),result.space!);
  const entries=await unpack(zip);
  const manifest=JSON.parse(entries.get('manifest.json')!.toString());
  manifest.organization.tasks[0].ink.stamp=id();
  entries.set('manifest.json',Buffer.from(JSON.stringify(manifest)));
  await assert.rejects(review(restored,new Map([['Missing.zip',pack(entries)]])),/handwritten region/);
  assert.equal(restored.read().spaces.length,1);
  pad.send({...write,...pad.mutation(),base:2,pages:[{...first,removed:true,stamp:id()}]});
  const limited=copy(),state=pad.read();
  const redacted=[state.notes.find(n=>n.space===limited),state.spaces.find(s=>s.id===limited)];
  assert(!JSON.stringify(redacted).includes(first.id));
  assert(!JSON.stringify(redacted).includes(first.stamp));
  const selected=await unpack(await download(pad,await prepare(pad,space,{history:false})));
  assert(!selected.get('manifest.json')!.toString().includes(first.id));
});
