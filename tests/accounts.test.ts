import test from 'node:test';
import assert from 'node:assert/strict';
import { randomUUID as id } from 'node:crypto';
import { readFileSync, mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { firstText, note, request, type DeviceLabel, type Write } from '../lib/carry/contract.ts';
import { Database } from '../lib/carry/database.ts';
import { execute } from '../lib/carry/workspace.ts';
import { localLogin, workOSLogin, putHandoff, takeHandoff } from '../lib/carry/identity.ts';

const mixed = JSON.parse(readFileSync('contracts/v1/mixed.json','utf8'));
const login = (db: Database, label: DeviceLabel = 'Web', subject='user_example') =>
  workOSLogin(db,{subject,name:'River',providerSession:id()},label);
function run(db: Database, token: string, command: Parameters<typeof execute>[3]) {
  return execute(db,'workos',token,command).reply;
}
function fresh(owner: string): Write {
  return {action:'save',operation:id(),owner,space:id(),spaceTitle:'Water',note:id(),base:0,block:id(),title:'Depth',text:'1.5 m'};
}
test('v1 round-trips the cross-runtime document and rejects incomplete commands', () => {
  assert.deepEqual(note.parse(mixed),mixed);
  assert(!request.safeParse({action:'save',text:'partial'}).success);
  assert(!request.safeParse({...fresh(id()),device:'iPad'}).success);
});
test('four sessions on one note, lost acknowledgement and restart produce one revision per edit', t => {
  const dir = mkdtempSync(join(tmpdir(),'carry-test-'));
  const path = join(dir,'accounts.sqlite');
  let db = new Database(path);
  t.after(()=>{ db.close(); rmSync(dir,{recursive:true}); });
  const devices: DeviceLabel[] = ['iPhone','iPad','Web','iPhone'];
  const tokens = devices.map(d=>login(db,d));
  const data = run(db,tokens[0],{action:'read'}).data!;
  assert.deepEqual(data.notes,[]);
  assert.deepEqual(data.spaces,[]);
  const create = fresh(data.owner);
  const saved = run(db,tokens[0],create);
  assert.equal(saved.data!.notes.length,1);
  const retry = run(db,tokens[0],create);
  assert.deepEqual(saved.receipt,retry.receipt);
  assert.throws(()=>run(db,tokens[0],{...create,text:'different'}),{code:'id_reused'});
  const {spaceTitle,...baseChange} = create;
  for (const i of [1,2,3]) {
    const change = {...baseChange,base:i,text:create.text + ' · ' + devices[i],operation:id()};
    const outcome = run(db,tokens[i],change);
    if (i === 2) {
      db.close();
      db = new Database(path);
    }
    assert.deepEqual(run(db,tokens[i],change).receipt,outcome.receipt);
    assert.equal(run(db,tokens[i],{action:'receipt',operation:change.operation}).receipt?.revision,i+1);
  }
  for (const token of [...tokens,login(db)]) {
    const item = run(db,token,{action:'read'}).data!.notes[0];
    assert.equal(item.id,create.note);
    assert.equal(firstText(item),'1.5 m · iPhone');
    assert.equal(item.revision,4);
    const versions = run(db,token,{action:'history',note:item.id}).history!;
    assert.deepEqual(versions.map(n=>n.updatedBy),[...devices].reverse());
  }
});
test('two independent writers preserve competing versions through defer and one deliberate resolution',t=>{
  const db = new Database(':memory:'); t.after(()=>db.close());
  const left=login(db,'iPhone'), right=login(db,'iPad');
  const initial=fresh(run(db,left,{action:'read'}).data!.owner);
  run(db,left,initial);
  const a={...initial,operation:id(),text:'from the dock',base:1};
  const b={...a,operation:id(),text:'from shore'};
  run(db,left,a);
  const review=run(db,right,b);
  assert.equal(run(db,right,b).receipt?.review,review.receipt?.review);
  const data=run(db,left,{action:'read'}).data!;
  assert.equal(data.reviews.length,1);
  assert.equal(data.reviews[0].write.text,b.text);
  assert.equal(firstText(data.notes[0]),a.text);
  const resolve = {action:'resolve',owner:data.owner,operation:id(),base:2,review:data.reviews[0].id,
    choice:'combine',title:initial.title,text:'from the dock and shore'} as const;
  assert.throws(()=>run(db,left,{...resolve,base:1}),{code:'changed'});
  const result=run(db,left,resolve);
  assert.equal(firstText(result.data!.notes[0]),resolve.text);
  assert.deepEqual(result.data!.reviews,[]);
  assert.deepEqual(run(db,left,resolve).receipt,result.receipt);
  assert.throws(()=>run(db,right,{...resolve,operation:id()}),{code:'changed'});
});
test('a moved block follows its id, unknown content survives and removed targets become copies',t=>{
  const db=new Database(':memory:'); t.after(()=>db.close());
  const web=login(db),phone=login(db,'iPhone');
  const {owner,cursor}=run(db,web,{action:'read'}).data!;
  const initial={...fresh(owner),note:mixed.id,space:mixed.space,block:mixed.blocks[0].id,text:mixed.blocks[0].text};
  run(db,web,initial);
  const move={action:'blocks',operation:id(),owner,note:mixed.id,base:1,blocks:[...mixed.blocks].reverse()} as const;
  run(db,web,move);
  const write={...initial,base:1,operation:id(),text:'after reordering',source:{id:id(),revision:'101',locator:'row-2/count'}};
  const merged=run(db,phone,write);
  assert.equal(merged.data!.reviews.length,0);
  const updated=merged.data!.notes[0];
  assert.deepEqual(updated.blocks.slice(0,3),move.blocks.slice(0,3));
  assert.equal(updated.blocks.at(-1)?.text,write.text);
  assert.deepEqual(merged.receipt?.source,write.source);
  assert.throws(()=>run(db,web,{...move,base:3,operation:id(),blocks:[mixed.blocks[0]]}),{code:'unsupported_block'});
  run(db,web,{...move,base:3,operation:id(),blocks:move.blocks.slice(0,-1)});
  const detached=run(db,phone,{...write,base:3,operation:id(),text:'offline annotation'});
  assert.equal(detached.data?.reviews[0].reason,'removed');
  run(db,web,{action:'remove',owner,note:mixed.id,base:4,operation:id()});
  assert.deepEqual(run(db,phone,{action:'changes',cursor}).changes?.removed,[mixed.id]);
  const copy=id();
  const recovery=run(db,phone,{action:'resolve',owner,operation:id(),base:0,review:detached.receipt!.review!,choice:'copy',copy});
  assert.equal(recovery.data!.notes[0].id,copy);
  assert.equal(firstText(recovery.data!.notes[0]),'offline annotation');
  assert.equal(recovery.data!.notes.length,1);
});
test('same names cannot redirect writes or confer access, and revocation stops the next request',t=>{
  const db=new Database(':memory:'); t.after(()=>db.close());
  const a=login(db),b=login(db,'Web','user_b'),peer=login(db,'iPad');
  const first=run(db,a,{action:'read'}).data!;
  const second=run(db,b,{action:'read'}).data!;
  const c=fresh(first.owner);
  run(db,a,c);
  assert.deepEqual(run(db,b,{action:'read'}).data!.notes,[]);
  assert.throws(()=>run(db,b,c),{code:'wrong_owner'});
  assert.throws(()=>run(db,b,{action:'history',note:c.note}),{code:'unavailable'});
  assert.throws(()=>run(db,b,{action:'receipt',operation:c.operation}),{code:'unconfirmed'});
  assert.throws(()=>run(db,b,{action:'changes',cursor:first.cursor}),{code:'refresh'});
  run(db,b,{...c,owner:second.owner,text:'only B'});
  assert.equal(firstText(run(db,a,{action:'read'}).data!.notes[0]),c.text);
  run(db,a,{action:'revoke',owner:first.owner,device:run(db,peer,{action:'read'}).data!.device});
  assert.throws(()=>run(db,peer,c),{code:'signed_out'});
  assert.throws(()=>run(db,peer,{action:'read'}),{code:'signed_out'});
  const after=run(db,a,{action:'read'}).data!;
  assert.equal(run(db,a,{action:'read',cursor:after.cursor}).unchanged,true);
  db.run('UPDATE owners SET generation=? WHERE id=?',id(),first.owner);
  assert.throws(()=>run(db,a,{action:'changes',cursor:after.cursor}),{code:'refresh'});
  assert.equal(run(db,a,{action:'read'}).data?.notes.length,1);
});
test('local recovery replaces the one-use code, removes old devices and preserves accepted work',async t=>{
  const db=new Database(':memory:'); t.after(()=>db.close());
  const creds={handle:'reader',password:id(),label:'Web' as const};
  const enrolled=await localLogin(db,{action:'register',...creds});
  const reader=execute(db,'development',enrolled.token,{action:'read'}).reply.data!;
  execute(db,'development',enrolled.token,fresh(reader.owner));
  const other=await localLogin(db,{action:'signIn',...creds,label:'iPhone'});
  const recovery={action:'recover' as const,...creds,password:id(),recovery:enrolled.recovery!};
  const renewed=await localLogin(db,recovery);
  assert.notEqual(enrolled.recovery,renewed.recovery);
  assert.throws(()=>execute(db,'development',other.token,{action:'read'}),{code:'signed_out'});
  await assert.rejects(localLogin(db,recovery),{code:'recovery_failed'});
  await assert.rejects(localLogin(db,{action:'signIn',...creds}),{code:'login_failed'});
  assert.equal(execute(db,'development',renewed.token,{action:'read'}).reply.data!.notes.length,1);
  assert.throws(()=>execute(db,'workos',renewed.token,{action:'read'}),{code:'signed_out'});
});
test('sign-in handoffs expire and are consumed once',t=>{
  const db=new Database(':memory:'); t.after(()=>db.close());
  putHandoff(db,'a',{next:'/app'},2000);
  putHandoff(db,'b',{next:'/app'},-1);
  assert.deepEqual(takeHandoff(db,'a'),{next:'/app'});
  assert.throws(()=>takeHandoff(db,'a'),{code:'expired'});
  assert.throws(()=>takeHandoff(db,'b'),{code:'expired'});
});

test('a replay supplies the exact acknowledged text without sending other blocks or deleted content',t=>{
  const db=new Database(':memory:'); t.after(()=>db.close());
  const left=login(db,'iPhone'),right=login(db,'Web');
  const initial=fresh(run(db,left,{action:'read'}).data!.owner);
  run(db,left,initial);
  const contribution={...initial,base:1,operation:id(),text:'1.6 m'};
  const ack=run(db,left,contribution);
  assert.equal(ack.saveBase,undefined);
  run(db,right,{...contribution,base:2,operation:id(),title:'After rainfall'});
  const replay=run(db,left,contribution);
  assert.deepEqual(replay.receipt,ack.receipt);
  assert.equal(replay.data?.notes[0].revision,3);
  assert.deepEqual(replay.saveBase,{note:initial.note,block:initial.block,revision:2,title:initial.title,text:contribution.text});
  run(db,right,{action:'remove',note:initial.note,owner:initial.owner,operation:id(),base:3});
  assert.equal(run(db,left,contribution).saveBase,undefined);
});

