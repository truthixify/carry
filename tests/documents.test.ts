import test from 'node:test';
import assert from 'node:assert/strict';
import { randomUUID as id } from 'node:crypto';
import type { Block, Note, Write } from '../lib/carry/contract.ts';
import { canonical, isText, replaceText, shifted, textOf, textSummary } from '../lib/carry/document.ts';
import { fixture } from './workspace-fixture.ts';

function edit(n:Note,owner:string,blocks:Block[]):Write {
  const focus=blocks.find(isText)!;
  return {action:'save',owner,operation:id(),space:n.space,note:n.id,base:n.revision,block:focus.id,
    title:n.title,text:focus.text,blocks,commands:['edit']};
}
const amend=(n:Note,key:string,text:string)=>n.blocks.map(b=>b.id===key?replaceText(b,text):b);
function mixed(f:ReturnType<typeof fixture>) {
  const a=f.device(),space=a.create(),x=a.write(space,'River study');
  const n=a.read().notes[0];
  const blocks:Block[]=[
    {...n.blocks[0],style:'heading',marks:[{id:id(),start:0,end:5,style:'bold'}]},
    {kind:'text',id:id(),text:'Counted 40 responses at noon.'},
    {kind:'list',id:id(),ordered:false,items:['East bank','West bank']},
    {kind:'table',id:id(),rows:[['Day','Total'],['Monday','40']]},
    {kind:'link',id:id(),text:'Field guide',url:'https://example.org/field'},
    {kind:'attachment',id:id(),file:id(),name:'Notes.md',bytes:20},
    {kind:'tag',id:id(),text:'survey'},
    {kind:'unknown.v8',id:id(),payload:{original:[0.25,null,false,['A','Ω']]}},
  ];
  blocks.push({id:id(),kind:'annotation',style:'question',text:'Was that all of them?',block:blocks[1].id,
    start:8,end:20,excerpt:'40 responses',revision:2,author:'Field tutor'});
  const first=a.send({...edit(n,a.owner,blocks),commands:['format','insert','annotate']}).data!.notes[0];
  assert.equal(first.revision,2);
  assert.deepEqual(first.blocks,blocks);
  return {a,space,x,first,blocks};
}

test('mixed sections cross four sessions and a restart, keeping opaque data through a legacy one-paragraph save',t=>{
  const f=fixture(t),{a,x,first,blocks}=mixed(f);
  for(const label of ['iPad','iPhone','iPhone','Web'] as const) {
    const d=f.device(label),n=d.read().notes[0];
    assert.deepEqual(n.blocks.slice(1),blocks.slice(1));
    const receipt=d.send({...x,base:n.revision,text:n.blocks[0].text+' '+label,operation:id()}).receipt!;
    assert.equal(receipt.revision,n.revision+1);
    f.restart();
  }
  const last=a.read().notes[0];
  assert.equal(last.revision,6);
  assert.equal(last.blocks[0].text,'River study iPad iPhone iPhone Web');
  assert.deepEqual(last.blocks[0].marks,first.blocks[0].marks);
  assert.deepEqual(last.blocks.slice(1),blocks.slice(1));
  const partial=edit(last,a.owner,last.blocks.filter(b=>b.kind!=='unknown.v8'));
  assert.throws(()=>a.send(partial),{code:'unsupported_block'});
  assert.equal(a.read().notes[0].revision,6);
  assert.match(textSummary(last.blocks),/Monday\t40/);
});

test('move and insert before a question, then split inside its excerpt and explicitly reattach after deleting the target',t=>{
  const f=fixture(t),{a,first,blocks}=mixed(f);
  const passage=blocks[1],anchor=blocks.at(-1)!;
  const move=[blocks[0],...blocks.slice(2,4),passage,...blocks.slice(4)];
  const moved=a.send({...edit(first,a.owner,move),commands:['move']}).data!.notes[0];
  assert.deepEqual(moved.blocks.at(-1),anchor);
  const prefixed=a.send(edit(moved,a.owner,amend(moved,passage.id,'Today: '+passage.text))).data!.notes[0];
  assert.equal(prefixed.blocks.at(-1)!.start,15);
  const tail={kind:'text',id:id(),text:'responses at noon.'};
  const split=amend(prefixed,passage.id,'Today: Counted 40 ');
  split.splice(4,0,tail);
  const divided=a.send({...edit(prefixed,a.owner,split),commands:['split']}).data!.notes[0];
  assert.equal(divided.blocks.at(-1)!.detached,true);
  assert.equal(divided.blocks.at(-1)!.excerpt,anchor.excerpt);
  const removed=a.send(edit(divided,a.owner,divided.blocks.filter(b=>b.id!==passage.id))).data!.notes[0];
  assert.equal(removed.blocks.at(-1)!.detached,true);
  const attach=removed.blocks.map(b=>b.id===anchor.id?{...b,block:tail.id,start:0,end:9,excerpt:'responses',revision:removed.revision,detached:false}:b);
  const updated=a.send({...edit(removed,a.owner,attach),commands:['reattach']}).data!.notes[0];
  assert.equal(updated.blocks.at(-1)!.detached,false);
  assert.equal(updated.blocks.at(-1)!.id,anchor.id);
  const old=a.send({action:'revision',owner:a.owner,note:first.id,revision:2}).versionNote!;
  assert.deepEqual(old.blocks.at(-1),anchor);
  assert.deepEqual(old.blocks[1],passage);
});

test('independent offline sections merge, same-section competition survives deferral, and resolution is replayable',t=>{
  const f=fixture(t),{a,first,blocks}=mixed(f),b=f.device('iPhone'),c=f.device('iPad');
  const title=edit(first,a.owner,amend(first,blocks[0].id,'Western survey'));
  const list=edit(first,a.owner,blocks.map(item=>item.kind==='list'?{...item,items:['Pond at dawn']}:item));
  const a1=a.send(title);
  const b1=b.send(list);
  assert.equal(a1.receipt!.revision,3);
  assert.equal(b1.receipt!.revision,4);
  const merged=b1.data!.notes[0];
  assert.equal(merged.blocks[0].text,'Western survey');
  assert.deepEqual(merged.blocks[2].items,['Pond at dawn']);
  const text=edit(first,a.owner,amend(first,blocks[0].id,'Census'));
  const clash=c.send(text);
  assert.equal(clash.data!.reviews[0].author,'iPad');
  assert.equal(clash.data!.reviews[0].write.blocks![0].text,'Census');
  f.restart();
  assert.deepEqual(c.send(text).receipt,clash.receipt);
  assert.equal(a.read().reviews.length,1);
  const review=clash.receipt!.review!;
  const preview={action:'comparison' as const,owner:a.owner,review,base:4};
  assert.throws(()=>a.send({...preview,base:3}),{code:'changed'});
  const plan=a.send(preview).comparison!;
  assert.equal(plan.revision,4);
  assert.equal(plan.blocks[0].text,'Census');
  assert.deepEqual(plan.blocks[2].items,['Pond at dawn']);
  assert.equal(a.read().reviews.length,1);
  const combine={action:'resolve' as const,choice:'combine' as const,...a.mutation(),review,base:4,document:true,
    title:'New report',blocks:amend(merged,blocks[0].id,'Western census')};
  assert.throws(()=>a.send({...combine,document:false}),{code:'document_review'});
  const resolution=a.send(combine);
  assert.equal(resolution.receipt!.revision,5);
  assert.equal(resolution.data!.notes[0].blocks[0].text,'Western census');
  assert.deepEqual(resolution.data!.notes[0].blocks[2].items,['Pond at dawn']);
  assert.deepEqual(b.send(combine).receipt,resolution.receipt);
  assert.equal(c.read().reviews.length,0);
  assert.throws(()=>b.send(preview),{code:'changed'});
  assert.throws(()=>b.send({...combine,...b.mutation()}),{code:'changed'});
});

test('selective undo keeps accepted changes by a different device, and restore is a new full revision',t=>{
  const f=fixture(t),{a,first,blocks}=mixed(f),b=f.device('iPhone');
  const edited=blocks.map(item=>item.kind==='table'?{...item,rows:[['Day','Total'],['Monday','38']]}:item);
  const change=a.send(edit(first,a.owner,edited));
  const other=b.send(edit(first,b.owner,amend(first,blocks[0].id,'South bank')));
  assert.equal(other.receipt!.revision,4);
  const undo={action:'revise' as const,command:'undo' as const,note:first.id,...a.mutation(),revision:change.receipt!.revision!,base:4};
  assert.throws(()=>b.send(undo),{code:'undo'});
  const undone=a.send(undo).data!.notes[0];
  assert.equal(undone.revision,5);
  assert.equal(undone.blocks[0].text,'South bank');
  assert.deepEqual(undone.blocks[3].rows,blocks[3].rows);
  const restored=b.send({...undo,...b.mutation(),command:'restore',revision:2,base:5}).data!.notes[0];
  assert.deepEqual(restored.blocks,blocks);
  assert.equal(restored.fromRevision,2);
  assert.equal(restored.revision,6);
  assert.equal(b.send({action:'history',note:first.id}).history!.length,6);
  assert.throws(()=>a.send({...undo,...a.mutation(),base:6,command:'restore',revision:99}),{code:'unavailable'});
});

test('an undo with later overlapping edits cannot erase them',t=>{
  const f=fixture(t),{a,first,blocks}=mixed(f),b=f.device('iPad');
  const change=a.send(edit(first,a.owner,amend(first,blocks[0].id,'North bank'))).data!.notes[0];
  b.send(edit(change,b.owner,amend(change,blocks[0].id,'South bank')));
  assert.throws(()=>a.send({action:'revise',command:'undo',note:first.id,...a.mutation(),revision:3,base:4}),{code:'changed'});
  assert.equal(a.read().notes[0].blocks[0].text,'South bank');
});

test('an exact reference survives 36 edits, limited activity, re-login and restore, and remains private',t=>{
  const f=fixture(t),{a,first,x,blocks}=mixed(f);
  for(let i=1;i<=36;i++) a.send({...x,...a.mutation(),text:'Observation '+i,base:i+1});
  f.restart();
  const d=f.device('iPhone');
  assert.equal(d.read().library?.activity.length,30);
  assert.equal(d.send({action:'history',note:first.id}).history!.length,25);
  const link={action:'revision' as const,owner:a.owner,note:first.id,revision:2};
  assert.deepEqual(d.send(link).versionNote?.blocks,blocks);
  const outsider=f.device('iPhone','invented-2');
  assert.throws(()=>outsider.send(link),{code:'wrong_owner'});
  assert.throws(()=>outsider.send({...link,owner:outsider.owner}),{code:'unavailable'});
  a.archive(x.space);
  assert.throws(()=>d.send(link),{code:'unavailable'});
  a.organize(x.space,{kind:'restore'});
  assert.deepEqual(d.send(link).versionNote?.blocks,blocks);
});

test('invalid ranges, unsafe destinations, ragged cells and unseen excerpts never get accepted',t=>{
  const f=fixture(t),{a,first,blocks}=mixed(f);
  for(const bad of [
    {kind:'link',text:'Bad',url:'javascript:void(0)'},
    {kind:'link',text:'Hidden identity',url:'https://someone@example.org'},
    {kind:'table',rows:[['one'],['a','b']]},
    {kind:'text',text:'🌅',marks:[{id:id(),style:'bold',start:0,end:1}]},
    {...blocks.at(-1)!,excerpt:'Not a match',revision:2},
    {...blocks.at(-1)!,revision:41},
    {kind:'sticker',page:id(),text:'No sheet',x:0,y:0,width:100,height:60},
  ]) assert.throws(()=>a.send(edit(first,a.owner,[...blocks,{...bad,id:id()}])),{code:'document_invalid'});
  assert.equal(a.read().notes[0].revision,2);
  assert.equal(shifted('🌅','x🌅',0,1),undefined);
  assert.equal(textOf(blocks[2]),'');
  assert.equal(canonical({b:1,a:[2]}),canonical({a:[2],b:1}));
});

test('local excerpts stay detached without a fictitious source until the exact passage is restored',t=>{
  const f=fixture(t),{a,first,blocks}=mixed(f);
  const target=blocks[1];
  const quote:Block={id:id(),kind:'annotation',style:'citation',text:'Field report',block:target.id,
    start:0,end:4,excerpt:'Lost',revision:3,detached:true};
  const result=a.send(edit(first,a.owner,[...blocks,quote])).data!.notes[0];
  assert.equal(result.blocks.at(-1)?.unverified,true);
  assert.equal(result.blocks.at(-1)?.detached,true);
  const attached={...quote,detached:false,excerpt:'Counted',end:7};
  const recovered=a.send(edit(result,a.owner,[...blocks,attached])).data!.notes[0];
  assert.equal(recovered.blocks.at(-1)?.unverified,undefined);
  assert.equal(recovered.blocks.at(-1)?.revision,3);
  assert.equal(recovered.blocks.at(-1)?.detached,false);
});

test('a new question can cite an unchanged suffix even after typing a prefix before save',t=>{
  const f=fixture(t),{a,first,blocks}=mixed(f);
  const moved=amend(first,blocks[1].id,'West. '+blocks[1].text);
  const source=blocks.at(-1)!;
  const more={...source,id:id(),start:14,end:26,text:'Which area?'};
  const result=a.send(edit(first,a.owner,[...moved.slice(0,-1),{...source,start:14,end:26},more])).data!.notes[0];
  assert.equal(result.blocks.at(-1)?.revision,2);
  assert.equal(result.blocks.at(-1)?.excerpt,'40 responses');
});

