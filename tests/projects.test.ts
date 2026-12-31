import test from 'node:test';
import assert from 'node:assert/strict';
import { randomUUID as id } from 'node:crypto';
import { firstText } from '../lib/carry/contract.ts';
import { dueTasks, projectNotes } from '../lib/carry/projects.ts';
import { fixture } from './workspace-fixture.ts';

test('titles may collide across owners and projects without mixing files, activity or search results',t=>{
  const f=fixture(t);
  const a=f.device(),b=f.device('iPad','invented-2');
  const west=a.create(),east=a.create();
  const x=a.write(west,'At noon a crane flew west.');
  const y=a.write(east,'A heron in the reeds.');
  b.create(west);
  b.send({...x,owner:b.owner,text:'Night on the lake.'});
  const folder={id:id(),title:'First year'};
  a.organize(west,{kind:'folder',folder});
  a.organize(west,{kind:'file',note:x.note,folder:folder.id,tags:['transect'],pinned:true,private:false});
  a.organize(east,{kind:'details',goal:'Identify plants',priority:'high',due:'2027-01-25',tags:['lab'],title:'River'});
  a.organize(west,{kind:'pin',pinned:true});
  a.organize(east,{kind:'pin',pinned:true});
  a.organize(east,{kind:'shift',direction:'up'});
  f.restart();
  const r=a.read();
  assert.deepEqual(r.spaces.map(s=>s.id),[east,west]);
  assert.deepEqual(projectNotes(r,r.spaces[1],'year transect crane').map(n=>n.id),[x.note]);
  assert.deepEqual(projectNotes(r,r.spaces[0],'plants heron').map(n=>n.id),[y.note]);
  assert.deepEqual(projectNotes(r,r.spaces[1],'heron'),[]);
  assert.equal(r.library!.activity.find(e=>e.note===x.note)?.space,west);
  assert(!r.library!.activity.some(e=>e.space===west&&e.note===y.note));
  assert(!JSON.stringify(r).includes('Night on the lake'));
  assert(!JSON.stringify(b.read()).includes('crane'));
  assert.throws(()=>b.send({...a.command(west,{kind:'pin',pinned:false})}),{code:'wrong_owner'});
  assert.throws(()=>b.inspect(east,'export'),{code:'unavailable'});
  assert.throws(()=>b.organize(west,{kind:'file',note:y.note,tags:[],private:false,pinned:true}),{code:'unavailable'});
  assert(!a.read().spaces[0].organization?.folders.length);
});

test('archive hides work from Today, active search, deltas and history, then restores original organization',t=>{
  const f=fixture(t),a=f.device(),device=f.device('iPhone');
  const space=a.create(),x=a.write(space,'Observe at noon.');
  const blocks=[{kind:'text',id:x.block,text:x.text},{kind:'link',id:id(),text:'Pond',target:x.note},
    {kind:'annotation',id:id(),style:'comment',block:x.block,revision:1,excerpt:'noon',text:'Which time zone?',start:11,end:15}];
  a.send({...a.mutation(),action:'blocks',note:x.note,base:1,blocks});
  a.organize(space,{kind:'task',task:{id:id(),title:'Read',due:'2026-12-12',done:false,note:x.note}});
  const before=a.read();
  assert.equal(dueTasks(before,'2026-12-28').length,1);
  const closed=a.archive(space).data!;
  assert.equal(closed.library!.closed[0].state,'archived');
  assert.deepEqual(closed.spaces,[]);
  assert.deepEqual(closed.notes,[]);
  assert.deepEqual(closed.library!.activity,[]);
  assert.deepEqual(dueTasks(closed,'2026-12-28'),[]);
  const delta=device.send({action:'changes',cursor:before.cursor}).changes!;
  assert.deepEqual(delta.hiddenSpaces,[space]);
  assert.deepEqual(delta.removed,[x.note]);
  assert.throws(()=>device.send({action:'history',note:x.note}),{code:'unavailable'});
  assert.throws(()=>device.send({...x,...device.mutation(),base:1,text:'Late edit'}),{code:'closed'});
  f.restart();
  const restored=device.organize(space,{kind:'restore'}).data!;
  assert.deepEqual(restored.notes,before.notes);
  assert.deepEqual(restored.spaces,before.spaces);
  assert(!restored.library!.closed.length);
  assert.equal(dueTasks(restored,'2026-12-28').length,1);
  assert(before.library!.activity.every(e=>restored.library!.activity.some(a=>a.id===e.id)));
});

test('a confirmed project copy rewires internal links, skips restricted notes and detached destinations, and is independent',t=>{
  const f=fixture(t),a=f.device();
  const space=a.create(),x=a.write(space,'One'),y=a.write(space,'Two'),z=a.write(space,'Private manuscript');
  a.organize(space,{kind:'file',note:z.note,tags:['restricted'],private:true,pinned:false});
  a.organize(space,{kind:'task',task:{id:id(),title:'Sensitive task',done:false,note:z.note}});
  a.organize(space,{kind:'task',task:{id:id(),title:'Open book',done:false,note:y.note}});
  a.send({action:'blocks',note:x.note,...a.mutation(),base:1,blocks:[
    {kind:'text',text:'One',id:x.block},{kind:'link',id:id(),target:y.note,text:'Next'},
    {kind:'link',id:id(),target:z.note,text:'Private link'}, {kind:'mystery',id:id(),secret:'Opaque payload'}]});
  const dest=id();
  const preview=a.inspect(space,'copy',undefined,dest);
  assert.equal(preview.excluded,1);
  assert.equal(preview.external,2);
  assert.throws(()=>a.organize(space,{kind:'copy',destination:id(),proof:preview.proof,title:'Copy'}),{code:'preview'});
  const cmd=a.command(space,{kind:'copy',destination:dest,proof:preview.proof,title:'Copy'});
  const result=a.send(cmd);
  f.restart();
  assert.deepEqual(a.send(cmd).receipt,result.receipt);
  const data=a.read();
  const copies=data.notes.filter(n=>n.space===dest);
  assert.equal(copies.length,2);
  const one=copies.find(n=>firstText(n)==='One')!,two=copies.find(n=>firstText(n)==='Two')!;
  assert(![x.note,y.note,z.note].includes(one.id));
  assert.notEqual(one.blocks[0].id,x.block);
  assert.equal(one.blocks[1].target,two.id);
  assert.equal(one.blocks[2].kind,'unavailable');
  const org=data.spaces.find(s=>s.id===dest)!.organization!;
  assert.equal(org.tasks[0].note,two.id);
  for(const word of ['Private manuscript','Private link','Sensitive task','Opaque payload','restricted',z.note])
    assert(!JSON.stringify([copies,org]).includes(word));
  a.send({...x,...a.mutation(),note:one.id,space:dest,block:one.blocks[0].id,base:1,text:'Three'});
  assert.equal(firstText(a.read().notes.find(n=>n.id===x.note)!),'One');
});

test('moves retain note identity, protect a new context from an earlier draft, and invalidate old previews',t=>{
  const f=fixture(t),a=f.device(),b=f.device('iPhone');
  const space=a.create(),target=a.create(),note=a.write(space,'In the reeds.');
  const old=a.inspect(space,'move',note.note,target);
  b.organize(space,{kind:'pin',pinned:true});
  assert.throws(()=>a.organize(space,{kind:'move',note:note.note,destination:target,proof:old.proof},old.cursor),{code:'changed'});
  const {proof}=a.inspect(space,'move',note.note,target);
  const moved=a.organize(space,{kind:'move',note:note.note,destination:target,proof}).data!.notes[0];
  assert.equal(moved.id,note.note);assert.equal(moved.space,target);assert.equal(moved.revision,2);
  assert.throws(()=>b.send({...note,...b.mutation(),base:1,text:'Not for the other project'}),{code:'moved'});
  assert.equal(a.read().notes[0].blocks[0].text,note.text);
  const history=b.send({action:'history',note:note.note}).history!;
  assert.deepEqual(history.map(n=>n.space),[target,space]);
});

test('trash retains preexisting deleted items, restores deliberately and exports only the requested active work',t=>{
  const f=fixture(t),a=f.device();
  const space=a.create(),x=a.write(space,'First'),y=a.write(space,'Second');
  a.remove(space,x.note);
  a.remove(space);
  const closed=a.read().library!.closed;
  assert.equal(closed.length,1);
  assert.equal(closed[0].count,2);
  assert.equal(closed[0].recoverUntil!-closed[0].at,30*86400_000);
  f.restart();
  const restored=a.organize(space,{kind:'restore'}).data!;
  assert.deepEqual(restored.notes.map(n=>n.id),[y.note]);
  assert.equal(restored.library!.closed[0].note,x.note);
  const {cursor,proof}=a.inspect(space,'export');
  const cmd={action:'exportProject' as const,owner:a.owner,space,cursor,proof};
  const exp=a.send(cmd).project!;
  assert.deepEqual(exp.notes.map(n=>n.id),[y.note]);
  assert(!JSON.stringify(exp).includes('First'));
  assert.equal(a.organize(space,{kind:'restore',note:x.note}).data!.notes.length,2);
  assert.throws(()=>a.send(cmd),{code:'changed'});
});

test('permanent removal resumes across restart exactly once and rejects resurrection from an old device',t=>{
  const f=fixture(t),a=f.device(),b=f.device('iPhone');
  const space=a.create(),note=a.write(space,'Erase the manuscript.');
  const before=a.read().cursor;
  const offline={...note,...b.mutation(),base:1,text:'Written after the rain.'};
  a.remove(space);
  a.erase(space);
  f.restart();
  assert.equal(a.read().library!.closed[0].state,'removing');
  assert.throws(()=>a.organize(space,{kind:'restore'}),{code:'changed'});
  const finish=a.command(space,{kind:'finishRemoval'});
  const result=a.send(finish);
  assert.deepEqual(result.data!.library!.closed,[]);
  f.restart();
  assert.deepEqual(a.send(finish).receipt,result.receipt);
  assert.throws(()=>b.send(offline),{code:'retired'});
  assert.throws(()=>b.send({...note,...b.mutation()}),{code:'retired'});
  assert.throws(()=>b.send({action:'history',note:note.note}),{code:'unavailable'});
  const delta=b.send({action:'changes',cursor:before}).changes!;
  assert.deepEqual(delta.removed,[note.note]);
  assert.deepEqual(delta.hiddenSpaces,[space]);
  for(const table of ['versions','reviews','notes','activity','item_trash','project_settings','spaces','worker_jobs'])
    assert.equal(f.db.one<{n:number}>('SELECT count(*) AS n FROM '+table+' WHERE owner=?',a.owner)!.n,0);
  const copy=b.write(b.create(id(),'Recovered'),offline.text);
  assert.notEqual(copy.note,note.note);
  assert.equal(firstText(a.read().notes[0]),offline.text);
});

test('deleting one note removes jobs, review, linked tasks and source receipts while leaving neighboring work intact',t=>{
  const f=fixture(t),a=f.device(),b=f.device('iPad');
  const space=a.create(),x=a.write(space,'Secret'),y=a.write(space,'Keep me');
  const change={...x,...b.mutation(),source:{id:id(),revision:'15',locator:'sensitive-location'},base:1,text:'New secret'};
  a.send(change);
  b.send({...x,...b.mutation(),base:1,text:'Competing secret'});
  a.organize(space,{kind:'task',task:{id:id(),title:'private ref',note:x.note,done:false}});
  f.db.run("INSERT INTO worker_jobs(owner,operation,note,revision,state) VALUES(?,?,?,?,'waiting')",a.owner,id(),x.note,2);
  assert.equal(a.inspect(space,'trash',x.note).pending,1);
  a.remove(space,x.note);
  assert.equal(f.db.one<{state:string}>('SELECT state FROM worker_jobs WHERE owner=?',a.owner)?.state,'cancelled');
  a.erase(space,x.note);
  a.organize(space,{kind:'finishRemoval',note:x.note});
  assert.deepEqual(a.read().reviews,[]);
  assert.deepEqual(a.read().notes.map(n=>n.id),[y.note]);
  assert.deepEqual(a.read().spaces[0].organization!.tasks,[]);
  assert(!a.send({action:'receipt',operation:change.operation}).receipt!.source);
  assert(!f.db.one('SELECT 1 FROM worker_jobs WHERE owner=?',a.owner));
});
