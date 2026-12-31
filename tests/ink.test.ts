import {test} from 'node:test';
import assert from 'node:assert/strict';
import { randomUUID as id } from 'node:crypto';
import { page, png } from './paper-fixture.ts';
import { Database } from '../lib/carry/database.ts';
import { workOSLogin } from '../lib/carry/identity.ts';
import { execute } from '../lib/carry/workspace.ts';
import { type InkPage, type Write, firstText, request } from '../lib/carry/contract.ts';

function setup() {
  const db=new Database(':memory:');
  const token=workOSLogin(db,{subject:'test',name:'Willow',providerSession:id()},'iPad');
  const web=workOSLogin(db,{subject:'test',name:'Willow',providerSession:id()},'Web');
  const run=(command:Parameters<typeof execute>[3],access=token)=>execute(db,'workos',access,command).reply;
  const owner=run({action:'read'}).data!.owner;
  const base:Write={action:'save',owner,operation:id(),space:id(),base:0,block:id(),note:id(),title:'',text:''};
  const sheets=[page(0),page(1)];
  const create={...base,spaceTitle:'Notes',pages:sheets};
  assert(request.safeParse(create).success);
  run(create);
  const edit=(pages?:InkPage[],revision=1)=>({...base,base:revision,operation:id(),pages});
  return {db,web,run,owner,base,edit,sheets};
}

test('typing beside handwriting preserves editable bytes, disjoint pages merge, and retries have one receipt',t=>{
  const {db,web,run,edit,sheets}=setup();t.after(()=>db.close());
  const [one,two]=sheets;
  const typed=run({...edit(),title:'Tide',text:'High water'},web);
  assert.deepEqual(typed.data?.notes[0].pages,sheets);
  const left={...one,stamp:id(),label:'North'};
  const right={...two,stamp:id(),label:'South'};
  const request=edit([left]);
  const first=run(request);
  const last=run(edit([right]));
  assert.equal(first.receipt?.revision,3);
  assert.equal(last.receipt?.revision,4);
  assert.deepEqual(run(request).receipt,first.receipt);
  const note=last.data!.notes[0];
  assert.deepEqual(note.pages,[left,right]);
  assert.equal(firstText(note),'High water');
  assert.equal(note.title,'Tide');
  const deleted={...left,stamp:id(),removed:true};
  const changed=run(edit([deleted],4)).data!.notes[0];
  assert.equal(changed.pages![0].drawing,left.drawing);
  assert(changed.pages![0].removed);
  const restored={...left,stamp:id(),rank:3};
  assert.deepEqual(run(edit([restored],5)).data!.notes[0].pages,[right,restored]);
});

test('a corrected paragraph keeps the exact original writing location on another client',t=>{
  const {db,web,run,edit,base,sheets}=setup();t.after(()=>db.close());
  const first=sheets[0],paragraph=id();
  const inkSource={page:first.id,stamp:first.stamp,x:80,y:144,width:304,height:66};
  const change:Write={...edit(),commands:['insert'],blocks:[
    {kind:'text',id:base.block,text:''},{kind:'text',id:paragraph,text:'River eight',inkSource}
  ]};
  assert.equal(request.safeParse(change).success,true);
  const saved=run(change);
  assert.equal(saved.receipt?.revision,2);
  assert.deepEqual(run(change).receipt,saved.receipt);
  const reopened=run({action:'read'},web).data!.notes[0];
  const linked=reopened.blocks.find(b=>b.id===paragraph);
  assert.deepEqual(linked,change.blocks![1]);
  assert.deepEqual(reopened.pages,sheets);
  const next=run(edit([{...first,stamp:id(),drawing:page(5).drawing}],2)).data!.notes[0];
  assert.deepEqual(next.blocks.find(b=>b.id===paragraph),linked);
  assert.notEqual(next.pages![0].stamp,inkSource.stamp);
});

test('same-page conflict retains both drawings, rejects a text-only resolution, and duplicates exactly once',t=>{
  const {db,run,owner,base,edit,sheets}=setup();t.after(()=>db.close());
  const [one,two]=sheets;
  const accepted={...one,stamp:id(),drawing:page(3).drawing};
  const proposed={...one,stamp:id(),drawing:page(4).drawing};
  run(edit([accepted]));
  const retry=edit([proposed]);
  const conflict=run(retry);
  assert.deepEqual(run(retry).receipt,conflict.receipt);
  assert.equal(conflict.data?.reviews.length,1);
  assert.deepEqual(conflict.data!.reviews[0].write.pages,[proposed]);
  assert.deepEqual(conflict.data?.notes[0].pages,[accepted,two]);
  const resolve={action:'resolve' as const,owner,review:conflict.receipt!.review!,base:2,operation:id(),choice:'copy' as const,copy:id()};
  assert.throws(()=>run({...resolve,choice:'combine',title:'',text:''}),{code:'ink_review'});
  const saved=run(resolve);
  assert.deepEqual(run(resolve).receipt,saved.receipt);
  assert.equal(saved.data?.reviews.length,0);
  assert.equal(saved.data?.notes.length,2);
  const copy=saved.data!.notes.find(n=>n.id===resolve.copy)!;
  const old=saved.data!.notes.find(n=>n.id===base.note)!;
  assert.equal(copy.pages![0].drawing,proposed.drawing);
  assert.equal(copy.pages![1].drawing,two.drawing);
  assert.notEqual(copy.pages![0].id,one.id);
  assert.deepEqual(old.pages,[accepted,two]);
});

test('an ink-only decision cannot undo accepted typing, even after a review is deferred',t=>{
  const {db,web,run,owner,edit,sheets}=setup();t.after(()=>db.close());
  const [one]=sheets;
  run(edit([{...one,stamp:id(),label:'A'}]));
  const conflict=run(edit([{...one,stamp:id(),label:'B'}]));
  run({...edit(undefined,2),title:'New title',text:'New reading'},web);
  const decision={action:'resolve' as const,owner,review:conflict.receipt!.review!,base:2,operation:id(),choice:'mine' as const};
  assert.throws(()=>run(decision),{code:'changed'});
  const note=run({...decision,base:3}).data!.notes[0];
  assert.equal(note.title,'New title');
  assert.equal(firstText(note),'New reading');
  assert.equal(note.pages![0].label,'B');
});

test('invalid ink inputs fail before saving and other owners cannot access ink history',t=>{
  const {db,run,base,edit,sheets}=setup();t.after(()=>db.close());
  const [one]=sheets;
  for(const pages of [[one,one],[{...one,preview:''}],[{...one,preview:one.drawing}],
      [{...one,format:'image/svg+xml'}],[{...one,drawing:'!'}],[{...one,rank:Infinity}],[{...one,paper:'unknown'}]])
    assert.equal(request.safeParse({...edit(),pages}).success,false);
  const other=workOSLogin(db,{subject:'other',name:'Reed',providerSession:id()},'iPhone');
  assert.deepEqual(run({action:'read'},other).data!.notes,[]);
  assert.throws(()=>run({action:'history',note:base.note},other),{code:'unavailable'});
  assert.throws(()=>run(edit(sheets),other),{code:'wrong_owner'});
});
