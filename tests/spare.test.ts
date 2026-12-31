import test,{type TestContext} from 'node:test';
import assert from 'node:assert/strict';
import {randomUUID as id} from 'node:crypto';
import {fixture} from './workspace-fixture.ts';
import type {DecisionCommand,DecisionChoice,Proposal} from '../lib/carry/decisions.ts';
import {firstText} from '../lib/carry/contract.ts';

function draft(t:TestContext){
  const f=fixture(t),a=f.device('iPhone'),b=f.device('iPad'),space=a.create();
  const note=a.write(space,'We recorded 40 responses.','Fieldwork'),block=note.block;
  const source={note:note.note,revision:1};
  const answer:NonNullable<Proposal['answer']>={item:id(),format:'headline',block,seconds:57,prompt:'Which title fits?',response:'Responses by site'};
  const proposal:Proposal={source,summary:'Review title',effect:{kind:'edit',field:'title',target:source,block,text:'Responses by site'},answer};
  const request=(command:DecisionCommand)=>({...a.mutation(),action:'decision' as const,space,command});
  const prepare=(p=proposal)=>a.send(request({kind:'prepare',proposal:p})).receipt!.decision!;
  const respond=(decision:string,choice:DecisionChoice)=>b.send(request({kind:'respond',decision,choice,version:1}));
  const get=(decision:string)=>b.read().library!.decisions!.find(d=>d.id===decision)!;
  const current=()=>a.read().notes.find(n=>n.id===note.note)!;
  return {f,a,b,space,note,block,source,answer,proposal,request,prepare,respond,get,current};
}

test('one exact headline across devices preserves unrelated edits through apply and undo',t=>{
  const {a,note,prepare,respond,get,current}=draft(t);
  const key=prepare();
  a.send({...note,base:1,text:'Forty responses from the east bank.',operation:id()});
  respond(key,'approve');
  assert.equal(get(key).state,'approved');
  a.send({...note,base:2,text:'Forty responses from two sites.',operation:id()});
  respond(key,'apply');
  assert.equal(current().title,'Responses by site');
  assert.equal(firstText(current()),'Forty responses from two sites.');
  respond(key,'undo');
  assert.equal(current().title,'Fieldwork');
  assert.equal(firstText(current()),'Forty responses from two sites.');
});

test('a changed title before receipt or approval retains both versions and the original answer',t=>{
  const {a,note,prepare,respond,get,current,proposal,request,answer}=draft(t);
  const key=prepare();
  a.send({...note,base:1,title:'Updated heading',operation:id()});
  respond(key,'approve');
  const delayed=prepare({...proposal,answer:{...answer,item:id()}});
  for(const id of [key,delayed]){
    assert.equal(get(id).state,'changed');
    assert.equal(get(id).before,'Fieldwork');
    assert.equal(get(id).proposal.answer?.response,'Responses by site');
    assert.throws(()=>respond(id,'apply'));
  }
  assert.throws(()=>a.send(request({kind:'amend',decision:key,version:1,proposal:{...proposal,answer:{...answer,response:'Lost'}}})));
  respond(key,'reject');
  assert.equal(get(key).proposal.answer?.response,'Responses by site');
  assert.equal(current().title,'Updated heading');
});

test('an answer attaches to a single question, preserves the author’s words and never posts a reply',t=>{
  const {f,a,b,space,note,source,block,answer,prepare,respond,get,current}=draft(t);
  a.send({...a.mutation(),action:'collaborate',command:{kind:'question',space,note:note.note,
    anchor:{block,revision:1,start:12,end:14,quote:'40'},text:'Where?',publish:false}});
  const room=()=>a.send({action:'sharedContent',owner:a.owner,space,note:note.note}).room!;
  const question=room().selected!.threads[0];
  const p:Proposal={source,summary:'Check response',effect:{kind:'edit',target:source,block,text:'We recorded 40 responses at the river.'},
    answer:{...answer,format:'explanation',response:'By the river',thread:{id:question.id,version:question.version,message:question.messages[0].id}}};
  const key=prepare(p);
  assert.equal(get(key).state,'open');
  b.send({...b.mutation(),action:'collaborate',command:{kind:'reply',space,note:source.note,thread:question.id,text:'Did you mean the river?'}});
  respond(key,'approve');
  assert.equal(get(key).state,'changed');
  assert.equal(get(key).proposal.answer?.response,'By the river');
  assert.equal(room().selected!.threads[0].messages.length,2);
  assert.equal(firstText(current()),note.text);
  assert.equal(f.device('iPad','other').read().library?.decisions,undefined);
});

test('reviewing a citation checks its specific file revision at action time',async t=>{
  const {a,note,space,block,answer,prepare,get,respond,current}=draft(t);
  const file=id(),store=async(text:string,previous?:string)=>{
    const bytes=Buffer.from(text);
    return a.upload({...a.mutation(),action:'importSource',space,file,previous,
      name:'answers.txt',bytes:bytes.length,data:bytes.toString('base64')});
  };
  await store('Forty');
  const claim=id();
  a.send({...note,base:1,operation:id(),commands:['annotate'],blocks:[...current().blocks,{
    id:claim,kind:'annotation',block,style:'citation',author:'Student',text:'Count',
    revision:1,start:12,end:14,excerpt:'40',evidence:{file,revision:'1',capturedAt:Date.now(),
      position:{kind:'passage',at:'line',number:1,start:0,end:5}}}]});
  const source={note:note.note,revision:2};
  const key=prepare({source,summary:'Compare citation',effect:{kind:'warning',target:source,detail:'Check written count'},
    answer:{...answer,format:'citation',response:'Matches',evidence:{file,revision:'1',claim}}});
  assert.equal(get(key).state,'open');
  await store('Sixty','1');
  respond(key,'acknowledge');
  assert.equal(get(key).state,'changed');
  assert.equal(get(key).proposal.answer?.response,'Matches');
  assert.equal(get(key).proposal.answer?.evidence?.revision,'1');
});

test('a filed original stays linked when its rewrite is declined and cannot be reused across spaces',async t=>{
  const {a,note,block,prepare,respond,get,source,space,answer}=draft(t);
  const {silence}=await import('./source-files.ts');
  const bytes=silence();
  const audio=async (space:string)=>{
    const clip=id();
    await a.clip({...a.mutation(),action:'clip',clip,command:{kind:'capture',title:'Answer',capturedAt:Date.now(),
      origin:'microphone',space,body:{kind:'file',text:'',original:{name:'response.wav',bytes:bytes.length,data:bytes.toString('base64')}}}});
    return clip;
  };
  const proposal=(clip:string):Proposal=>({source,summary:'Spoken answer',effect:{kind:'edit',target:source,block,text:'Proposed answer'},
    answer:{...answer,format:'explanation',clip,response:'Author’s answer'}});
  const clip=await audio(space),key=prepare(proposal(clip));
  assert.equal(get(key).state,'open');
  respond(key,'reject');
  assert.equal(get(key).proposal.answer?.clip,clip);
  assert.equal(get(key).proposal.answer?.response,'Author’s answer');
  assert.equal(a.read().library?.captures?.find(x=>x.id===clip)?.space,space);
  assert.equal(firstText(a.read().notes.find(n=>n.id===note.note)!),note.text);
  const foreign=prepare(proposal(await audio(a.create(id(),'Estuary'))));
  assert.equal(get(foreign).state,'changed');
  assert.throws(()=>respond(foreign,'apply'));
});
