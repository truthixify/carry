import test,{type TestContext} from 'node:test';
import assert from 'node:assert/strict';
import {fixture} from './workspace-fixture.ts';

function paragraph(t:TestContext){
  const f=fixture(t),pad=f.device('iPad'),phone=f.device('iPhone');
  const space=pad.create(),draft=pad.write(space,'The river rose.');
  const {note,block}=draft,owner=pad.owner;
  const west={...draft,...pad.mutation(),base:1,text:'The west bank rose 12 cm.',title:'West'};
  const east={...draft,...phone.mutation(),base:1,text:'The east bank rose 7 cm.',title:'East'};
  assert.equal(pad.send(west).receipt?.revision,2);
  const review=phone.send(east).receipt?.review;
  assert(review);
  const combine={...pad.mutation(),action:'resolve' as const,review,base:2,choice:'combine' as const,
    keepOriginals:true as const,title:'Both banks',text:'The difference was 5 cm.'};
  const read={action:'revision' as const,note,owner,revision:3,originals:true as const};
  return {f,pad,phone,note,space,block,west,east,combine,read};
}

test('one combined revision keeps both exact wordings only on explicit History reads',t=>{
  const {f,pad,phone,note,space,block,west,east,combine,read}=paragraph(t);
  assert.equal(pad.read().library?.mergeHistory,true);
  const result=pad.send(combine);
  assert.equal(result.receipt?.revision,3);
  assert(!JSON.stringify(result).includes(east.text));
  f.restart();
  assert.deepEqual(phone.send(combine).receipt,result.receipt);
  assert.equal(phone.read().reviews.length,0);
  const history=phone.send({action:'history',note}).history!;
  assert.deepEqual(history.map(h=>[h.revision,h.hasOriginals]),[[3,true],[2,undefined],[1,undefined]]);
  assert(!JSON.stringify(history).includes(east.text));
  assert(!JSON.stringify(phone.send({...read,originals:undefined})).includes(east.text));
  const expected={note,space,block,revision:3,
    accepted:{title:west.title,text:west.text,author:'iPad'},
    proposed:{title:east.title,text:east.text,author:'iPhone'}};
  assert.deepEqual(phone.send(read).originals,expected);
  assert.throws(()=>phone.send({...read,revision:2}),{code:'unavailable'});
  const other=f.device('iPad','another-reader');
  assert.throws(()=>other.send(read),{code:'wrong_owner'});
  assert.throws(()=>other.send({...read,owner:other.owner}),{code:'unavailable'});
  for(let j=0;j<26;j++)pad.send({...west,...pad.mutation(),base:3+j,text:'Checkpoint '+j});
  const latest=phone.send({action:'history',note}).history!;
  assert.equal(latest.length,25);
  assert(!latest.some(h=>h.hasOriginals));
  const earlier=phone.send({action:'history',note,before:latest.at(-1)!.revision}).history!;
  assert.deepEqual(earlier.filter(e=>e.hasOriginals).map(e=>e.revision),[3]);
  assert.deepEqual(phone.send(read).originals,expected);
});

test('keeping originals is a review choice, with no extra record after cancellation or stale confirmation',t=>{
  const {f,pad,phone,note,combine,read}=paragraph(t);
  assert.throws(()=>pad.send({...combine,base:1}),{code:'changed'});
  assert.throws(()=>pad.send({...combine,choice:'theirs'}),{code:'changed'});
  assert.equal(pad.read().reviews.length,1);
  assert.equal(f.db.all('SELECT note FROM merge_proposals').length,0);
  assert.equal(pad.send({...combine,keepOriginals:undefined}).receipt?.revision,3);
  assert(!phone.send({action:'history',note}).history!.some(h=>h.hasOriginals));
  assert.throws(()=>phone.send(read),{code:'unavailable'});
  assert.equal(f.db.all('SELECT note FROM merge_proposals').length,0);
});

test('private wording stays in its own project and is removed with the note',t=>{
  const {f,pad,phone,note,space,combine,read}=paragraph(t);
  pad.send(combine);
  const destination=pad.create(),{proof}=pad.inspect(space,'move',note,destination);
  pad.organize(space,{kind:'move',note,destination,proof});
  assert(!phone.send({action:'history',note}).history!.some(h=>h.hasOriginals));
  assert.throws(()=>phone.send(read),{code:'unavailable'});
  pad.remove(destination,note);
  assert.throws(()=>phone.send(read),{code:'unavailable'});
  pad.erase(destination,note);
  pad.organize(destination,{kind:'finishRemoval',note});
  assert.equal(f.db.all('SELECT note FROM merge_proposals').length,0);
  assert.deepEqual(f.db.all('PRAGMA foreign_key_check'),[]);
});
