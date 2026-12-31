import { strict as assert } from 'node:assert';
import test, { type TestContext } from 'node:test';
import { randomUUID as id } from 'node:crypto';
import { PDFDocument } from 'pdf-lib';
import { fixture } from './workspace-fixture.ts';
import type { Block } from '../lib/carry/contract.ts';
import { type EvidencePosition, type EvidenceRef } from '../lib/carry/evidence.ts';
import type { BoxSample } from '../lib/carry/box.ts';

const count={kind:'cell',key:'Place',row:'West',column:'Responses'} as const;
const quote='We received 40 responses.';
function link(target:string,source:EvidenceRef,text='40',start=12,revision=1) {
  return {id:id(),kind:'annotation',block:target,style:'citation',author:'Student',text:'Report',
    revision,start,end:start+text.length,excerpt:text,evidence:source};
}
function study(t:TestContext) {
  const f=fixture(t),a=f.device('Web'),b=f.device('iPad'),p=f.device('iPhone'),space=a.create();
  const current=()=>a.read();
  const note=a.write(space,quote,'Survey');
  const result=()=>current().notes.find(n=>n.id===note.note)!;
  const decisions=()=>current().library!.decisions??[];
  const records=()=>current().library!.claims??[];
  const active=()=>decisions().filter(d=>d.evidence&&['open','deferred'].includes(d.state));
  const insert=(blocks:Block[])=>({...note,blocks,base:1,operation:id(),commands:['annotate' as const]});
  const store=async(name:string,data:string|Buffer,file:string=id(),previous?:string)=>{
    const bytes=Buffer.from(data);
    const saved=await a.upload({...a.mutation(),action:'importSource',space,file,previous,
      name,bytes:bytes.length,data:bytes.toString('base64')});
    return saved.receipt!;
  };
  const request=(decision:string,claim:string)=>({decision,claim,note:note.note,version:1,base:result().revision});
  const respond=(decision:string,choice:'defer'|'approve'|'apply'|'acknowledge')=>b.send({
    ...b.mutation(),action:'decision',space,command:{kind:'respond',version:1,decision,choice},
  });
  const answer=()=>({action:'evidence' as const,space,...b.mutation()});
  return {f,a,b,p,space,note,current,result,decisions,records,active,insert,store,request,respond,answer};
}

async function survey(t:TestContext) {
  const s=study(t);
  const {space,a,note}=s;
  const upload=await a.box(space,{kind:'connect',account:'field',purpose:'Check field survey',exportCopies:true});
  const {file,connection}=upload.receipt!;
  const capturedAt=Date.now();
  const source:EvidenceRef={file:file!,position:count,revision:'101',capturedAt};
  const citation=link(note.block,source);
  const refresh=(operation:string=id())=>s.p.box(space,{kind:'refresh',connection:connection!},undefined,operation);
  const change=async(scenario:BoxSample)=>{
    await s.p.box(space,{kind:'simulate',connection:connection!,scenario});
    return refresh();
  };
  const pending=s.insert([...s.result().blocks,citation]);
  return {...s,source,citation,refresh,change,pending,connection:connection!};
}

test('save after refresh preserves the draft and its exact evidence, one live issue survives replay and restart',async t=>{
  const s=await survey(t);
  const task={id:id(),title:'Check citations',done:false,note:s.note.note};
  s.a.organize(s.space,{kind:'task',task});
  await s.change('revised');
  assert.equal(s.active().length,0);
  const initial=s.a.send(s.pending);
  assert.deepEqual(s.a.send(s.pending).receipt,initial.receipt);
  s.f.restart();
  const op=id();
  await s.refresh(op);await s.refresh(op);
  assert.equal(s.active().length,1);
  assert.equal(s.result().blocks[0].text,quote);
  const [record]=s.records();
  assert.equal(record.source.revision,'101');
  assert.equal(record.source.capturedAt,s.source.capturedAt);
  assert.equal(record.atSave,'102');
  assert.equal(record.task,task.id);
  assert.equal(record.documentRevision,2);
  assert.equal(record.before?.value,'40');
  assert.equal(record.after?.value,'38');
  assert.equal(record.decision,s.active()[0].id);
  assert.match(record.before!.where,/Row 2, column 2/);
  assert.match(record.after!.where,/Row 3, column 3/);
  assert.equal(s.current().library!.activity.filter(x=>x.decision===record.decision&&/101.*102/.test(x.label)).length,1);
  s.respond(record.decision!,'defer');
  assert.equal(s.active()[0].state,'deferred');
  s.f.restart();
  assert.equal(s.p.read().library!.decisions!.find(d=>d.id===record.decision)!.state,'deferred');
  const answer={...s.answer(),command:{...s.request(record.decision!,record.claim),kind:'keep' as const,reason:'Reporting the earlier sample.'}};
  const saved=s.b.send(answer);
  assert.deepEqual(s.b.send(answer).receipt,saved.receipt);
  assert.equal(s.active().length,0);
  await s.refresh();
  assert.equal(s.records()[0].state,'kept');
  assert.equal(s.records()[0].atSave,'102');
  assert.equal(s.result().revision,2);
  await s.change('corrected');
  assert.equal(s.active().length,1);
  assert.notEqual(s.active()[0].id,record.decision);
  assert.equal(s.records()[0].after!.value,'36');
  assert.throws(()=>s.b.send({...answer,operation:id()}));
  assert.equal(s.active().length,1);
});

test('refresh after approval stops that approval, re-citation changes only the selected text and old actions cannot overwrite it',async t=>{
  const s=await survey(t);
  s.a.send(s.pending);
  const ref={note:s.note.note,revision:2};
  const op=s.b.send({...s.b.mutation(),action:'decision',space:s.space,command:{kind:'prepare',
    proposal:{summary:'Check the count',source:ref,effect:{kind:'edit',target:ref,block:s.note.block,text:'We received 40 early responses.'}}}});
  const job=op.receipt!.decision!;
  s.respond(job,'approve');
  assert.deepEqual(s.decisions()[0].approvedSources,[{claim:s.citation.id,file:s.source.file,revision:'101'}]);
  await s.change('renamed');
  assert.equal(s.active().length,0);
  await s.change('revised');
  const [claim]=s.records(),alert=claim.decision!;
  assert.equal(claim.atSave,'101');
  assert.equal(s.decisions().find(d=>d.id===job)!.state,'changed');
  assert.throws(()=>s.respond(job,'apply'));
  assert.throws(()=>s.respond(alert,'acknowledge'));
  const c={...s.request(alert,claim.claim),kind:'edit' as const,text:'38',
    evidence:{...s.source,revision:'102',capturedAt:Date.now()}};
  const old={...s.answer(),command:c};
  const request={...s.answer(),command:c};
  s.b.send(request);s.b.send(request);
  assert.equal(s.active().length,0);
  assert.equal(s.result().revision,3);
  assert.equal(s.result().blocks[0].text,'We received 38 responses.');
  assert.equal(s.result().blocks[1].excerpt,'38');
  assert.equal(s.records()[0].state,'valid');
  assert.equal(s.records()[0].source.revision,'102');
  assert.equal(s.a.send({action:'revision',owner:s.a.owner,note:s.note.note,revision:2}).versionNote!.blocks[0].text,quote);
  assert.throws(()=>s.b.send(old));
});

test('moving the paragraph and reordering rows and columns leave an unrelated claim and uncited files alone',async t=>{
  const s=study(t);
  const first=await s.store('Counts.csv','Place,Responses,Voluntary\nWest,40,Yes\nNorth,12,Yes');
  const original=s.result().blocks[0];
  const paragraph={id:id(),kind:'text',text:'Participation was voluntary.'};
  const point=(position:EvidencePosition):EvidenceRef=>({file:first.file!,revision:'1',capturedAt:Date.now(),position});
  const response=link(s.note.block,point(count));
  const other=link(paragraph.id,point({...count,column:'Voluntary'}),'voluntary',18,2);
  s.a.send(s.insert([original,paragraph,response,other]));
  s.a.send({...s.note,operation:id(),base:2,blocks:[paragraph,original,response,other],commands:['move']});
  await s.store('Uncited.csv','Place,Responses\nWest,39');
  await s.store('Counts.csv','Voluntary,Place,Responses\nYes,North,8\nYes,West,40',first.file,'1');
  assert.equal(s.active().length,0);
  assert.equal(s.records().length,2);
  await s.store('Counts.csv','Voluntary,Place,Responses\nYes,North,8\nYes,West,38',first.file,'2');
  assert.deepEqual(s.active().map(d=>d.evidence!.claim),[response.id]);
  assert.equal(s.records().find(c=>c.claim===other.id)?.state,'valid');
  assert.equal(s.result().blocks[0].id,paragraph.id);
  const dest=id(),preview=s.a.inspect(s.space,'copy',undefined,dest);
  const cloned=s.a.organize(s.space,{kind:'copy',title:'Independent',destination:dest,proof:preview.proof}).data!;
  const duplicate=cloned.library!.claims!.filter(c=>c.space===dest);
  assert.equal(duplicate.length,2);
  assert(duplicate.every(c=>c.source.file!==first.file && c.note!==s.note.note));
});

test('duplicate row labels and revoked access never guess a value or return a retained source excerpt',async t=>{
  const s=await survey(t);
  s.a.send(s.pending);
  await s.change('ambiguous');
  const ambiguous=s.records()[0];
  assert.equal(ambiguous.state,'uncertain');
  assert.match(ambiguous.reason,/more than once/);
  assert.equal(ambiguous.after,undefined);
  await s.change('revoked');
  assert.equal(s.active().length,1);
  const record=s.records()[0];
  assert.equal(record.state,'unavailable');
  assert.equal(record.before,undefined);
  assert.equal(record.after,undefined);
  assert.equal(record.fileName,undefined);
  assert.equal(s.current().library!.files,undefined);
  assert.equal(s.active()[0].proposal.effect.kind,'warning');
  s.b.send({...s.answer(),command:{...s.request(record.decision!,record.claim),kind:'remove'}});
  assert.equal(s.result().blocks.length,1);
  assert.equal(s.result().blocks[0].text,quote);
  assert.equal(s.records().length,0);
});

test('removed PDF page, renamed heading and different unit require a deliberate new reference',async t=>{
  const s=study(t);
  const pdf=async(second:boolean)=>{
    const doc=await PDFDocument.create();
    doc.addPage().drawText('Survey');
    if(second) doc.addPage().drawText('40 responses');
    return Buffer.from(await doc.save());
  };
  const page=await s.store('Results.pdf',await pdf(true));
  const markdown=await s.store('Totals.md','# Summary\n40 responses');
  const csv=await s.store('Counts.csv','Place,Responses,Unit\nWest,40,people');
  const add=(file:string,position:EvidencePosition)=>link(s.note.block,{file,revision:'1',position,capturedAt:Date.now()});
  const references=[add(page.file!,{kind:'passage',at:'page',number:2,start:0,end:2}),
    add(markdown.file!,{kind:'passage',at:'line',number:2,start:0,end:2,heading:'Summary'}),
    add(csv.file!,{...count,unitColumn:'Unit'})];
  s.a.send(s.insert([...s.result().blocks,...references]));
  await s.store('Results.pdf',await pdf(false),page.file,'1');
  await s.store('Totals.md','# Revised\n40 responses',markdown.file,'1');
  await s.store('Counts.csv','Place,Responses,Unit\nWest,40,households',csv.file,'1');
  const claims=s.records();
  assert.equal(claims.filter(c=>c.state==='uncertain').length,3);
  assert.equal(s.active().length,3);
  for(const reason of [/page was removed/,/heading changed/,/units changed/]) assert(claims.some(c=>reason.test(c.reason)));
  const repair=claims.find(c=>c.source.file===markdown.file)!;
  s.b.send({...s.answer(),command:{...s.request(repair.decision!,repair.claim),kind:'reattach',
    evidence:{file:markdown.file!,position:{kind:'passage',at:'line',number:2,start:0,end:2,heading:'Revised'},
    revision:'2',capturedAt:Date.now()}}});
  assert.equal(s.active().length,2);
  assert.equal(s.records().find(c=>c.claim===repair.claim)!.state,'valid');
  s.a.archive(s.space);
  assert.equal(s.records().length,0);
  s.a.organize(s.space,{kind:'restore'});
  assert.equal(s.active().length,2);
  assert.equal(s.records().length,3);
});

test('keeping a historical value applies only to that wording when the author selects another range',async t=>{
  const s=await survey(t);
  await s.change('revised');
  s.a.send(s.pending);
  const [old]=s.records();
  s.b.send({...s.answer(),command:{...s.request(old.decision!,old.claim),kind:'keep' as const,reason:'Historical count in the abstract.'}});
  assert.equal(s.records()[0].state,'kept');
  const next={...s.citation,revision:2,excerpt:'40 responses',end:24};
  s.a.send({...s.pending,operation:id(),base:2,blocks:[s.result().blocks[0],next]});
  assert.equal(s.active().length,1);
  assert.equal(s.records()[0].state,'changed');
  assert.notEqual(s.records()[0].decision,old.decision);
});

test('one disputed sentence and one changed cell remain separate across an iPhone and iPad',async t=>{
  const s=await survey(t);
  s.b.send(s.pending);
  const original=s.result();
  const offline={...s.note,base:original.revision,operation:id(),text:'Our first 40 responses arrived on Monday.'};
  s.p.send({...s.note,operation:id(),base:original.revision,text:'Our first 40 responses arrived on Tuesday.'});
  await s.change('revised');
  const saved=s.b.send(offline);
  assert.deepEqual(s.b.send(offline).receipt,saved.receipt);
  const before=s.p.read();
  assert.equal(before.reviews.length,1);
  const proposed=before.reviews[0];
  assert.equal(proposed.write.text,offline.text);
  assert.equal(proposed.author,'iPad');
  assert.equal(proposed.reason,'overlap');
  const claim=s.records()[0];
  assert.equal(claim.savedBy,'iPad');
  assert.equal(claim.documentRevision,2);
  assert.equal(claim.current,'102');
  assert.equal(claim.before?.value,'40');
  assert.equal(claim.after?.value,'38');
  assert(claim.beforeDigest&&claim.afterDigest&&claim.beforeDigest!==claim.afterDigest);
  assert.equal(s.active().length,1);
  const answer={...s.answer(),command:{...s.request(claim.decision!,claim.claim),
    kind:'keep' as const,reason:'The earlier survey is part of the comparison.',comparedRevision:'102'}};
  assert.throws(()=>s.b.send({...answer,command:{...answer.command,comparedRevision:'101'}}),{code:'changed'});
  await s.change('corrected');
  assert.throws(()=>s.b.send(answer),{code:'changed'});
  const latest=s.records()[0];
  assert.equal(latest.current,'104');
  assert.equal(latest.after?.value,'36');
  assert.equal(s.active().length,1);
  const confirmed={...answer,operation:id(),command:{...answer.command,decision:latest.decision!,comparedRevision:'104'}};
  const receipt=s.b.send(confirmed).receipt;
  s.f.restart();
  assert.deepEqual(s.b.send(confirmed).receipt,receipt);
  assert.equal(s.active().length,0);
  assert.deepEqual(s.p.read().reviews,before.reviews);
  assert.equal(s.result().blocks[0].text,'Our first 40 responses arrived on Tuesday.');
  assert.equal(s.p.read().reviews[0].write.text,offline.text);
  const merged=s.p.send({...s.p.mutation(),action:'resolve',review:proposed.id,choice:'combine',
    title:'Survey',base:s.result().revision,text:'Our first 40 responses arrived across Monday and Tuesday.'});
  assert.equal(merged.data!.reviews.length,0);
  assert.equal(s.records()[0].state,'kept');
  assert.equal(s.result().blocks[0].text,'Our first 40 responses arrived across Monday and Tuesday.');
});
