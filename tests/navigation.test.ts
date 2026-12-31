import { strict as assert } from 'node:assert';
import test,{type TestContext} from 'node:test';
import { randomUUID as id } from 'node:crypto';
import { fixture } from './workspace-fixture.ts';
import { type SearchRequest,type Position,type SourceSpot,type CheckpointRequest } from '../lib/carry/navigation.ts';
import { dueTasks,projectNotes } from '../lib/carry/projects.ts';
import type { Block } from '../lib/carry/contract.ts';

function classes(t:TestContext) {
  const f=fixture(t),a=f.device(),b=f.device('iPhone'),c=f.device('iPad','visitor');
  const west=a.create(undefined,'River'),east=a.create(undefined,'River');
  const note=a.write(west,'§3.1 Introduction','Water samples');
  const same=b.write(east,'Unrelated afternoon readings','Water samples');
  const segment={kind:'text',id:id(),style:'heading',text:'§3.2 Samples at sunrise'};
  const closing={kind:'text',id:id(),style:'heading',text:'§3.3 Analysis'};
  const question={kind:'annotation',id:id(),style:'question',text:'Which measurements?',block:segment.id,revision:2,start:5,end:12,excerpt:'Samples'};
  const current=()=>a.read().notes.find(n=>n.id===note.note)!;
  const change=(blocks:Block[])=>a.send({...note,blocks,operation:id(),base:current().revision,commands:['insert']});
  change([...current().blocks,segment,closing,question]);
  const search=(query:string,options:Partial<SearchRequest>={})=>
    a.send({action:'searchWorkspace',owner:a.owner,query,scope:'active',kind:'all',...options}).results!;
  const mark=(p:Partial<Position>={},previous?:string):CheckpointRequest=>({...b.mutation(),action:'checkpoint',space:west,previous,
    position:{note:note.note,revision:current().revision,block:segment.id,start:5,end:12,
      question:{kind:'annotation',id:question.id},activity:'Reviewing the methods',next:'Check the field sheet.',...p}});
  const follow=(checkpoint:string)=>a.send({action:'resume',owner:a.owner,space:west,checkpoint}).resume!;
  const open=(source:SourceSpot,space=west)=>b.send({action:'passage',owner:b.owner,space,source}).passage!;
  const upload=async(file:string=id(),previous?:string,content='# Procedure\nCheck for bright green reeds.\nReport.')=>{
    const bytes=Buffer.from(content);
    await a.upload({...a.mutation(),action:'importSource',space:west,file,previous,name:'Brief.md',
      bytes:bytes.length,data:bytes.toString('base64')});
    return file;
  };
  const task=(source:SourceSpot)=>({id:id(),title:'Check the method',note:note.note,done:false,source,due:'2026-12-27'});
  return {a,b,c,f,west,east,note,same,segment,closing,question,change,current,search,mark,follow,open,upload,task};
}

test('scope, title, kind, date, comments and archive filters discard excluded projects before returning snippets',t=>{
  const {a,b,c,west,east,note,current,search,change}=classes(t);
  assert.equal(search('Water samples').hits.length,2);
  assert.deepEqual(search('Water samples',{spaces:[west]}).hits.map(h=>h.space),[west]);
  assert.deepEqual(search('Water samples',{spaces:[]}).hits,[]);
  assert.deepEqual(search('Water samples',{from:Date.now()+10000}).hits,[]);
  assert.deepEqual(search('Water samples',{until:Date.now()-10000}).hits,[]);
  assert.equal(search('Which measurements?',{kind:'comment'}).hits[0].note,note.note);
  a.organize(west,{kind:'file',note:note.note,tags:['botany'],pinned:true,private:false});
  assert.equal(search('botany',{kind:'tag'}).hits.length,1);
  assert.equal(search('botany',{kind:'file'}).hits.length,0);
  change([...current().blocks,{id:id(),kind:'link',text:'Field guide',url:'https://example.org/method'}]);
  assert.equal(search('field guide',{kind:'link'}).hits[0].note,note.note);
  assert.deepEqual(search('measurements',{spaces:[east]}).hits,[]);
  assert(!JSON.stringify(c.send({action:'searchWorkspace',owner:c.owner,kind:'all',scope:'both',query:'',spaces:[west]})).includes('Samples'));
  b.archive(west);
  assert.deepEqual(search('Water samples').hits.map(h=>h.space),[east]);
  assert.deepEqual(search('Water samples',{scope:'archived'}).hits.map(h=>h.space),[west]);
  assert.equal(search('Water samples',{scope:'both'}).hits.length,2);
  assert.equal(search('^3.*$',{scope:'both'}).hits.length,0);
});

test('a search phrase points to its exact revision, links a task and survives source revisions, archive and restore',async t=>{
  const {a,b,f,west,east,note,search,open,upload,task}=classes(t);
  const file=await upload();
  const [hit]=search('"BRIGHT GREEN"',{kind:'file'}).hits;
  assert.equal(hit.excerpt.match,'bright green');
  assert.equal(hit.where,'Procedure · Line 2');
  const target=hit.source!;
  assert.deepEqual(target,{part:1,file,revision:'1',start:10,end:22});
  assert.equal(open(target).excerpt?.match,'bright green');
  assert.equal(open(target,east).excerpt,undefined);
  const work=task(target);
  assert.throws(()=>a.organize(east,{kind:'task',task:{...work,note:undefined}}),/another project/);
  a.organize(west,{kind:'task',task:work});
  assert.equal(dueTasks(a.read(),'2026-12-29').length,1);
  const before=b.send({action:'history',note:note.note}).history;
  await upload(file,'1','# Procedure\nCheck for dry reeds.');
  f.restart();
  assert.equal(search('bright green').hits.length,0);
  const past=open(search('method',{kind:'task'}).hits[0].source!);
  assert.equal(past.state,'older');
  assert.equal(past.current,'2');
  assert.equal(past.excerpt?.match,'bright green');
  b.archive(west);
  assert.equal(dueTasks(a.read(),'2026-12-29').length,0);
  assert.deepEqual(search('dry reeds').hits,[]);
  assert.deepEqual(search('Check the method').hits,[]);
  const stored=search('dry reeds',{scope:'archived'}).hits[0];
  assert.equal(open(stored.source!).access,'archive');
  assert.equal(open(stored.source!).excerpt?.match,'dry reeds');
  a.organize(west,{kind:'restore'});
  assert.deepEqual(b.send({action:'history',note:note.note}).history,before);
  assert.deepEqual(dueTasks(b.read(),'2026-12-29').map(s=>s.task),[work]);
  assert.equal(search('dry reeds').hits.length,1);
});

test('a source can move, change or disappear without leaving a stale reading, device hint or suggestion',async t=>{
  const {a,b,c,west,search,open,mark,follow}=classes(t);
  const linked=await a.box(west,{kind:'connect',account:'field',purpose:'Review counts',exportCopies:false});
  const connection=linked.receipt!.connection!;
  const source=search('West',{kind:'file'}).hits[0].source!;
  const input=mark({source});
  b.send(input);
  const state=async(scenario:'moved'|'revoked')=>{
    await a.box(west,{kind:'simulate',scenario,connection});await a.box(west,{kind:'refresh',connection});
  };
  await state('moved');
  assert.equal(open(source).excerpt?.match,'West');
  assert.match(open(source).reason,/moved/);
  assert.equal(open(source).current,'102');
  await state('revoked');
  const gone=search('West',{kind:'file'});
  assert.deepEqual(gone.hits,[]);
  assert.equal(gone.notices.length,1);
  assert(!JSON.stringify(gone).includes('West'));
  assert(!JSON.stringify(follow(input.operation)).includes('West'));
  assert.equal(open(source).access,'none');
  assert.equal(open(source).excerpt,undefined);
  assert.equal(open(source).source.revision,'101');
  assert.match(open(source).reason,/Reconnect/);
  assert.equal(c.send({action:'passage',owner:c.owner,space:west,source}).passage?.excerpt,undefined);
  assert.equal(projectNotes(a.read(),a.read().spaces.find(s=>s.id===west)!,'West').length,0);
});

test('a different client can follow a saved selection, source, open question, next step and activity without publishing unsent text',async t=>{
  const {f,a,b,c,west,segment,closing,note,search,mark,follow,upload,task}=classes(t);
  await upload();
  const source=search('green',{kind:'file'}).hits[0].source!;
  const work=task(source);
  a.organize(west,{kind:'task',task:work});
  const here=mark({task:work.id,source});
  const ack=b.send(here);
  assert.deepEqual(b.send(here).receipt,ack.receipt);
  f.restart();
  const first=follow(here.operation);
  assert.equal(first.excerpt!.match,'Samples');
  assert.equal(first.checkpoint.position!.block,segment.id);
  assert.equal(first.checkpoint.position!.activity,'Reviewing the methods');
  assert.equal(first.checkpoint.position!.next,'Check the field sheet.');
  assert.equal(first.checkpoint.task,work.title);
  assert.equal(first.checkpoint.question,'Which measurements?');
  assert.equal(first.passage?.excerpt?.match,'green');
  assert.equal(first.checkpoint.device,'iPhone');
  assert(!JSON.stringify(c.read()).includes('Reviewing the methods'));
  assert.throws(()=>c.send({action:'resume',owner:c.owner,space:west,checkpoint:here.operation}),/place changed/);
  assert.throws(()=>a.send(mark({next:'Stale checkpoint'})),/newer place/);
  const next=mark({block:closing.id,start:0,end:4,next:'Draft interpretation',question:undefined},here.operation);
  a.send(next);
  assert.equal(follow(next.operation).excerpt!.match,'§3.3');
  assert.throws(()=>follow(here.operation),/place changed/);
  assert.equal(b.read().library!.checkpoints![0].device,'Web');
  assert.equal(b.read().library!.checkpoints![0].position!.block,closing.id);
  assert.equal(b.read().notes.find(n=>n.id===note.note)!.revision,2);
  assert.equal(b.read().library!.activity.filter(event=>event.label==='Saved a place to continue').length,2);
  b.send({...b.mutation(),action:'checkpoint',space:west,previous:next.operation});
  assert.equal(a.read().library!.checkpoints,undefined);
});

test('a moved block and inserted prefix preserve the exact passage, but a replacement paragraph does not inherit a checkpoint',t=>{
  const {b,current,change,segment,mark,follow}=classes(t);
  const pin=mark();
  b.send(pin);
  const [first,,last,q]=current().blocks;
  change([first,last,{...segment,text:'Updated · '+segment.text},q]);
  const updated=follow(pin.operation);
  assert.equal(updated.checkpoint.position?.revision,3);
  assert.equal(updated.excerpt?.match,'Samples');
  assert.equal(updated.checkpoint.position?.start,15);
  const copy={...segment,id:id()};
  change([first,last,copy,{...q,detached:true}]);
  const missing=follow(pin.operation);
  assert.equal(missing.checkpoint.state,'changed');
  assert.equal(missing.checkpoint.position,undefined);
  assert.equal(missing.excerpt,undefined);
});

test('a deleted target falls back to its exact permitted project, never an identical title, with no stale preview',t=>{
  const {f,a,b,note,west,mark,follow}=classes(t);
  const input=mark();
  b.send(input);
  const duplicate=a.write(west,'§3.2 Samples at sunrise','Water samples');
  a.remove(west,note.note);
  f.restart();
  const lost=follow(input.operation);
  assert.equal(lost.checkpoint.state,'removed');
  assert.equal(lost.checkpoint.space,west);
  assert.match(lost.checkpoint.reason,/recover a draft/);
  assert.equal(lost.checkpoint.position,undefined);
  assert(!JSON.stringify(lost).includes(duplicate.note));
  assert(!JSON.stringify(lost).includes('sunrise'));
  a.organize(west,{kind:'restore',note:note.note});
  assert.equal(follow(input.operation).checkpoint.position!.note,note.note);
  a.archive(west);
  assert.equal(b.read().library!.checkpoints,undefined);
  assert.equal(follow(input.operation).checkpoint.state,'archived');
});

test('tagged passages reject forged ranges and filenames and search uses only the latest correction',async t=>{
  const {a,b,note,west,search,mark,upload}=classes(t);
  const file=await upload();
  assert.throws(()=>a.send(mark({source:{file,revision:'1',part:500,start:0,end:3}})),/unavailable/);
  assert.throws(()=>a.send(mark({start:0,end:500})),/latest saved note/);
  const thread=b.send({...b.mutation(),action:'collaborate',command:{kind:'question',space:west,note:note.note,
    anchor:{block:note.block,revision:2,start:5,end:17,quote:'Introduction'},text:'Review this at nine?',publish:false}}).receipt!.thread!;
  const room=b.send({action:'sharedContent',owner:b.owner,space:west,note:note.note}).room!;
  const message=room.selected!.threads[0].messages[0].id;
  a.send({...a.mutation(),action:'collaborate',command:{kind:'correct',space:west,note:note.note,thread,message,version:1,text:'Review this at ten?'}});
  assert.deepEqual(search('at nine').hits,[]);
  assert.equal(search('at ten').hits[0].thread,thread);
  const pin=mark({question:{kind:'thread',id:thread}});
  b.send(pin);
  assert.equal(a.read().library!.checkpoints![0].question,'Review this at ten?');
});
