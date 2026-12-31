import test,{type TestContext} from 'node:test';
import assert from 'node:assert/strict';
import {randomUUID as id} from 'node:crypto';
import {fixture} from './workspace-fixture.ts';
import {calculate,compute,template,toolDay,type ToolBook,type ToolRequest} from '../lib/carry/switchbook.ts';
import type {AlertPreferences} from '../lib/carry/alerts.ts';

const phrase='David paid for ten lessons and has attended five.';
function register(t:TestContext) {
  const f=fixture(t),phone=f.device('iPhone'),pad=f.device('iPad'),space=phone.create(),owner=phone.owner;
  const note=phone.write(space,phrase);
  const source={note:note.note,revision:1,block:note.block,phrase};
  const day=toolDay('UTC',Date.now()),tool=id();
  const first=template('tutoring');
  first.rows=['Paid','Single'].map((event,i)=>({id:id(),source,day,version:1,rule:1,cells:{name:'David',event,quantity:i?'5':'10'}}));
  function read(client=phone) {return client.read().library?.tools?.find(v=>v.id===tool);}
  function request(kind:ToolRequest['kind'],client=phone,book:ToolBook=read()?.book??first,extras:Partial<ToolRequest>={}):ToolRequest {
    const current=read();
    return {action:'tool',owner,device:client.read().device,space,tool,kind,version:current?.version??0,
      rule:current?.rule??0,sources:current?.sources??[{note:note.note,revision:1}],operation:id(),reason:'Check '+kind,book,
      expected:calculate(book),...extras};
  }
  function change(kind:ToolRequest['kind'],client=phone,book?:ToolBook,extras?:Partial<ToolRequest>){
    const call=request(kind,client,book,extras);
    const receipt=client.send(call).receipt!;
    assert.equal(receipt.tool,tool);
    assert.equal(receipt.toolVersion,call.version+1);
    return call;
  }
  const activate=()=>{change('preview');change('activate',pad);};
  function paired(at=day,retroactive=false,amount='0.5') {
    const book=read()!.book,policy={version:book.policies.length+1,from:at,formulas:{
      credits:'unit(if(eq(event,"Single"),times(-1,quantity),if(eq(event,"Paired"),times(-'+amount+',quantity),quantity)),"credits")'}};
    return compute({op:'revise',book,policy,retroactive}).book!;
  }
  const lesson=(book=read()!.book)=>compute({op:'control',book,row:book.rows[0].id,index:1,id:id(),day}).book!;
  const alerts=()=>pad.read().library?.alerts?.messages.filter(m=>m.source==='tool')??[];
  return {f,phone,pad,space,owner,note,first,read,request,change,activate,paired,lesson,day,alerts};
}

test('owner preview, notice, mute and retry, cancellation and active controls are distinct operations',t=>{
  const s=register(t),{phone,pad}=s;
  assert.equal(s.read(),undefined);
  const op=s.change('preview');
  const preview=s.read(pad)!;
  assert.equal(preview.state,'preview');
  assert.equal(preview.report.totals[0].value,'5');
  assert.equal(s.alerts().filter(m=>m.active).length,1);
  assert.equal(s.alerts()[0].category,'job');
  assert.equal(s.alerts()[0].target,op.tool);
  assert.throws(()=>pad.send(s.request('add',pad,s.lesson())),{code:'tool_changed'});
  const prefs:AlertPreferences={modes:{job:'muted'},quiet:[],zone:'UTC',travels:true,digest:480,lead:10,snooze:5,
    muted:[],grouped:[],devices:[],sound:false,badge:true,center:true,privatePreview:true,alarmTimer:false};
  phone.send({...phone.mutation(),action:'alerts',command:{kind:'preferences',base:0,value:prefs}});
  const retry=s.change('retry',pad);
  const second=pad.send(retry).receipt;
  assert.equal(second?.toolVersion,2);
  assert.equal(s.alerts().length,2);
  assert.equal(s.alerts().filter(m=>m.active).length,1);
  assert.equal(phone.read().library!.alerts!.preferences!.modes.job,'muted');
  s.change('reject');
  assert.equal(s.read(pad),undefined);
  assert.ok(s.alerts().every(m=>!m.active));
  assert.equal(phone.read().notes[0].blocks[0].text,phrase);
  assert.throws(()=>phone.send({...op,operation:id()}));
});

test('prospective change, interrupted delivery, independent row and compensating reversal preserve the ledger',t=>{
  const s=register(t);
  s.activate();
  const policy=s.paired();
  assert.deepEqual(policy.rows,s.first.rows);
  s.change('policy',s.phone,policy);
  const entry=s.request('add',s.pad,s.lesson());
  const receipt=s.pad.send(entry).receipt;
  s.f.restart();
  assert.deepEqual(s.pad.send(entry).receipt,receipt);
  const v=s.read()!;
  assert.equal(v.report.totals[0].value,'4.5');
  assert.deepEqual(v.book.rows.map(r=>r.rule),[1,1,2]);
  assert.equal(v.history.at(-1)?.after[0].value,'4.5');
  assert.equal(v.history.at(-1)?.rows[0].next?.cells.credits,'-0.5');
  assert.equal(v.history.at(-1)?.operation,receipt?.operation);
  const extra=structuredClone(v.book);
  extra.rows.push({id:id(),version:1,day:s.day,rule:2,cells:{event:'Paid',quantity:'3',name:'Noor'}});
  s.change('add',s.phone,extra);
  const old=s.read()!,event=old.history.find(e=>e.kind==='policy')!;
  const undo=compute({op:'reverse',book:old.book,event}).book!;
  assert.throws(()=>s.pad.send(s.request('reverse',s.pad,undo,{reverseOf:event.version})),{code:'tool'});
  s.change('reverse',s.pad,undo,{reverseOf:event.version,retroactive:true});
  const current=s.read()!;
  assert.deepEqual(current.report.totals.map(v=>[v.group,v.value]),[['David','4'],['Noor','3']]);
  assert.equal(current.rule,3);
  assert.equal(current.history[3].rule,2);
  assert.equal(current.history.at(-1)?.reverseOf,3);
  assert.equal(current.book.rows.length,4);
  assert.deepEqual(current.history.at(-1)?.before.map(s=>s.value),['4.5','3']);
  assert.equal(s.lesson().rows.at(-1)?.rule,1);
  assert.throws(()=>s.phone.send(s.request('reverse',s.phone,undo,{reverseOf:event.version,retroactive:true})),{code:'tool_changed'});
});

test('a retroactive preview requires separate approval and a stale offline lesson cannot be charged twice',t=>{
  const s=register(t);s.activate();
  s.change('add',s.phone,s.lesson());
  const base=s.read()!;
  const offline=s.request('add',s.phone,s.lesson());
  const earlier='2020-01-01',preview=s.paired(earlier,true);
  assert.equal(calculate(preview).totals[0].value,'4.5');
  assert.equal(preview.rows.filter(r=>r.rule===2).length,3);
  assert.deepEqual(s.read(),base);
  assert.throws(()=>s.phone.send(s.request('policy',s.phone,preview)),{code:'tool'});
  const forged=s.request('policy',s.pad,preview,{retroactive:true});
  forged.expected.totals[0].value='0';
  assert.throws(()=>s.pad.send(forged),{code:'tool_changed'});
  assert.deepEqual(s.read(),base);
  s.change('policy',s.pad,preview,{retroactive:true});
  for(let i=0;i<2;i++)assert.throws(()=>s.phone.send(offline),{code:'tool_changed'});
  assert.equal(offline.book.rows.at(-1)?.rule,1);
  const accepted=s.read()!;
  assert.equal(accepted.history.at(-1)?.rows.length,3);
  assert.equal(accepted.report.totals[0].value,'4.5');
  assert.equal(accepted.book.rows.length,3);
  const retry=s.change('add',s.phone,s.lesson());
  s.phone.send(retry);
  assert.equal(s.read()!.report.totals[0].value,'4');
  assert.equal(s.read()!.book.rows.length,4);
});

test('source edits pause approval, remapping preserves independent records and detach leaves the words intact',t=>{
  const s=register(t);s.change('preview');
  const activate=s.request('activate',s.phone);
  const text=phrase+' Also one notebook.';
  s.pad.send({...s.note,operation:id(),base:1,text});
  assert.equal(s.read()?.changed,true);
  assert.throws(()=>s.phone.send(activate),{code:'tool_changed'});
  const book=s.read()!.book;
  book.rows[0].source!.revision=2;book.rows[0].version++;
  s.change('remap',s.pad,book,{sources:[{note:s.note.note,revision:2}]});
  assert.ok(!s.read()?.changed);
  s.change('activate',s.phone);
  s.change('pause');
  assert.throws(()=>s.phone.send(s.request('add',s.phone,s.lesson())));
  s.change('resume');
  s.change('add',s.pad,s.lesson());
  s.change('detach');
  assert.equal(s.read()?.state,'detached');
  assert.equal(s.read()?.book.rows.length,3);
  assert.equal(s.phone.read().notes[0].blocks[0].text,text);
  s.change('resume',s.pad);
  assert.equal(s.read()?.report.totals[0].value,'4');
  s.phone.remove(s.space,s.note.note);
  assert.equal(s.read(),undefined);
  assert.ok(s.alerts().every(m=>!m.active));
});

test('current device, account, original phrases, project and local-only controls are enforced',t=>{
  const s=register(t),call=s.request('preview'),guest=s.f.device('iPhone','other');
  assert.throws(()=>guest.send(call),{code:'wrong_owner'});
  assert.throws(()=>s.pad.send(call),{code:'unavailable'});
  assert.throws(()=>s.phone.send({...call,space:s.phone.create()}),{code:'unavailable'});
  const altered=structuredClone(call);
  altered.book.rows[0].source!.phrase='Outside the selected passage';
  assert.throws(()=>s.phone.send(altered),{code:'tool_changed'});
  assert.throws(()=>s.phone.send({...call,book:{...call.book,sendTo:'external'}} as ToolRequest));
  assert.equal(s.read(),undefined);
  s.activate();
  const elsewhere=s.f.device('Web');
  assert.equal(elsewhere.read().library?.tools,undefined);
  assert.equal(guest.read().library?.tools,undefined);
  const correction=s.read()!.book;
  correction.rows[0].version++;correction.rows[0].cells.quantity='9';
  correction.rows[1].version++;correction.rows[1].cells.quantity='3';
  assert.throws(()=>s.phone.send(s.request('correct',s.phone,correction)),{code:'tool'});
  const attempt=s.request('add',s.phone,s.lesson());
  s.pad.send({action:'revoke',owner:s.owner,device:call.device});
  assert.throws(()=>s.phone.send(attempt),{code:'signed_out'});
  assert.equal(s.read(s.pad)?.book.rows.length,2);
  s.pad.archive(s.space);assert.equal(s.read(s.pad),undefined);
});

test('a record reversal preserves later work, detects incompatible corrections and survives a failed layout change',t=>{
  const s=register(t);s.activate();
  const revision=s.read()!.book;
  revision.rows[0].version++;revision.rows[0].cells.quantity='12';
  s.change('correct',s.phone,revision);
  s.change('add',s.pad,s.lesson());
  const latest=s.read()!,event=latest.history[2];
  const reversed=compute({op:'reverse',book:latest.book,event}).book!;
  assert.equal(reversed.rows.length,3);
  assert.equal(calculate(reversed).totals[0].value,'4');
  const bad=structuredClone(latest.book);
  bad.fields[0].id='replacement';
  assert.throws(()=>s.phone.send(s.request('schema',s.phone,bad)));
  assert.deepEqual(s.read(),latest);
  const later=structuredClone(latest.book);
  later.rows[0].cells.quantity='15';later.rows[0].version++;
  s.change('correct',s.pad,later);
  assert.throws(()=>compute({op:'reverse',book:later,event}),/changed later/);
  assert.throws(()=>s.phone.send(s.request('reverse',s.phone,reversed,{reverseOf:3})));
  assert.equal(s.read()?.report.totals[0].value,'9');
});

test('imported working copies keep dated values and cannot import provenance or permissions',t=>{
  const s=register(t);s.activate();
  s.change('policy',s.pad,s.paired());
  s.change('add',s.phone,s.lesson());
  const source=s.read()!;
  const base=s.request('preview',s.pad);
  const value={...base,kind:'import' as const,tool:id(),version:0,rule:0,reason:'Reopen an exported register.'};
  assert.throws(()=>s.pad.send(value),{code:'tool'});
  for(const r of value.book.rows)delete r.source;
  s.pad.send(value);
  const copy=s.phone.read().library!.tools!.find(t=>t.id===value.tool)!;
  assert.equal(copy.state,'preview');
  assert.equal(copy.history.length,1);
  assert.equal(copy.history[0].operation,value.operation);
  assert.deepEqual(copy.report.totals,source.report.totals);
  assert.equal(copy.report.totals[0].value,'4.5');
  assert.equal(copy.rule,2);
  assert.deepEqual(s.read(),source);
});
