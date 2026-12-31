import test from 'node:test';
import assert from 'node:assert/strict';
import {randomUUID as id} from 'node:crypto';
import {Database} from '../lib/carry/database.ts';
import type {Account,Write} from '../lib/carry/contract.ts';
import {workOSLogin} from '../lib/carry/identity.ts';
import {execute} from '../lib/carry/workspace.ts';
import {accountAction} from '../lib/carry/account-store.ts';
import {preference} from '../lib/carry/settings.ts';
import {syncHint,type SyncHint} from '../lib/carry/apple-sync.ts';

type Input=Parameters<typeof execute>[3];
function workspace(t:import('node:test').TestContext) {
  const db=new Database(':memory:');
  t.after(()=>db.close());
  const device=(label:'iPad'|'iPhone',subject='learner')=>{
    const session=workOSLogin(db,{subject,name:'Test reader',providerSession:id()},label);
    return (input:Input,header?:SyncHint)=>execute(db,'workos',session,input,undefined,undefined,header).reply;
  };
  const phone=device('iPhone'),tablet=device('iPad'),other=device('iPad','second');
  const initial=phone({action:'read'}).data!;
  const write:Write={action:'save',operation:id(),owner:initial.owner,note:id(),space:id(),spaceTitle:'Class',title:'Weather',block:id(),base:0,text:'Sunny'};
  return {db,phone,tablet,other,initial,write};
}
function hint(account:Account,limit=1_000_000) {
  const {device,cursor,syncTag:tag}=account;
  const recent=account.spaces.flatMap(s=>account.library?.activity.filter(a=>a.space===s.id).slice(0,1).map(a=>a.id)??[]);
  return syncHint(JSON.stringify({version:1,device,cursor,tag,limit,recent}))!;
}
test('opt in on iPhone retains immutable operation identity and sends only changed content',t=>{
  const {phone,tablet,initial,write}=workspace(t);
  const first=phone(write,hint(initial));
  assert.equal(first.sync?.notes.length,1);
  assert.equal(first.sync?.replace?.spaces.length,1);
  assert(!first.data);
  const another=tablet({...write,operation:id(),title:'Volcano',note:id(),spaceTitle:undefined});
  const baseline=phone({action:'read'}).data!;
  const edit={...write,spaceTitle:undefined,operation:id(),base:1,text:'Cloudy'};
  const result=phone(edit,hint(baseline));
  const delta=result.sync!;
  assert.equal(delta.owner,initial.owner);
  assert.equal(delta.device,initial.device);
  assert.equal(delta.from,baseline.cursor);
  assert(!delta.replace);
  assert.equal(delta.notes.length,1);
  assert.equal(delta.notes[0].revision,2);
  assert.equal(delta.activity?.length,1);
  assert.equal(delta.activity?.[0].id,edit.operation);
  assert(!delta.notes.some(n=>n.id===another.receipt?.note));
  const latest=phone({action:'read'}).data!;
  assert.deepEqual(phone({action:'read',cursor:latest.cursor},hint(latest)),{unchanged:true});
  assert.deepEqual(phone(edit).receipt,result.receipt);
  assert.deepEqual(phone(edit,hint(latest)).receipt,result.receipt);
  assert.equal(phone({action:'history',note:write.note}).history?.length,2);
  assert.equal(phone({action:'read',cursor:latest.cursor},{...hint(latest),renew:true}).sync?.notes.length,0);
});
test('wrong device, stale workspace and mixed identity cannot receive a partial update',t=>{
  const {db,initial,write,phone,tablet,other}=workspace(t);
  phone(write);
  const request={action:'read' as const,cursor:initial.cursor};
  for(const send of [tablet,other])assert.throws(()=>send(request,hint(initial)),{code:'unavailable'});
  assert.throws(()=>phone(request,{...hint(initial),cursor:id()+'.0'}));
  db.run('UPDATE owners SET generation=? WHERE id=?',id(),initial.owner);
  const reset=phone(request,hint(initial));
  assert.equal(reset.data?.notes[0].id,write.note);
  assert(!reset.sync);
  assert.throws(()=>syncHint('not json'),{code:'sync_request'});
  assert.throws(()=>syncHint(JSON.stringify({...hint(initial),limit:-1})),{code:'sync_request'});
  tablet({action:'revoke',owner:initial.owner,device:initial.device});
  assert.throws(()=>phone(request,hint(initial)),{code:'signed_out'});
});
test('large catch-up requires approval, a lost save still has exactly one durable receipt',t=>{
  const {phone,tablet,initial,write}=workspace(t);
  const big={...write,text:'A'.repeat(36_000)};
  const offer=phone(big,hint(initial,16_384));
  assert(offer.syncOffer&&offer.syncOffer.bytes>36_000&&!offer.syncOffer.full);
  assert.deepEqual(Object.keys(offer),['syncOffer']);
  const retry=phone(big,hint(initial,50_000));
  assert.equal(retry.receipt?.revision,1);
  assert.equal(phone({action:'receipt',operation:big.operation}).receipt?.revision,1);
  assert.equal(tablet({action:'history',note:write.note}).history?.length,1);
  const current=phone({action:'read'}).data!;
  const view=tablet({action:'inventory',owner:initial.owner,space:write.space,purpose:'archive'}).inventory!;
  tablet({action:'organize',space:write.space,owner:initial.owner,operation:id(),cursor:view.cursor,change:{kind:'archive',proof:view.proof}});
  const patch=phone({action:'read',cursor:current.cursor},hint(current)).sync!;
  assert.deepEqual(patch.hiddenSpaces,[write.space]);
  assert.deepEqual(patch.removed,[write.note]);
  assert.equal(patch.replace?.spaces.length,0);
  assert(!JSON.stringify(patch).includes(big.text));
});

test('a waiting phone receives only a change signal and revocation wins over a pending return',async t=>{
  const {watchChanges}=await import('../lib/carry/apple-sync.ts');
  const db=new Database(':memory:');t.after(()=>db.close());
  const enroll=(label:'iPhone'|'iPad')=>workOSLogin(db,{subject:'weather',name:'Test',providerSession:id()},label);
  const first=enroll('iPhone'),second=enroll('iPad');
  const read=()=>execute(db,'workos',first,{action:'read'}).reply.data!;
  const account=read();
  const signal=new AbortController();
  const wait=(data:Account,timeout:number)=>watchChanges(db,'workos',first,data,signal.signal,timeout);
  assert.deepEqual(await wait(account,15),{changed:false});
  const arrival=wait(account,120);
  execute(db,'workos',second,{action:'space',owner:account.owner,space:id(),title:'Course',operation:id()});
  assert.deepEqual(await arrival,{changed:true});
  const current=read();
  await assert.rejects(watchChanges(db,'workos',second,account,signal.signal,1),{code:'unavailable'});
  const open=wait(current,150);
  execute(db,'workos',second,{action:'revoke',owner:account.owner,device:account.device});
  await assert.rejects(open,{code:'signed_out'});
});

test('a region change updates only the owner’s Apple catalog without replacing a draft or a project',t=>{
  const {db,phone,tablet,other,write}=workspace(t);
  phone(write);
  const before=tablet({action:'read'}).data!;
  assert.equal(before.library?.profile,undefined);
  const values=preference.parse({displayName:'Léa نور',language:'ar',systemLanguage:false,clock:'h23',
    transcription:'fr',responseLanguage:'en',zone:'Europe/Paris',dateFormat:'long',weekStarts:'Saturday'});
  const client=workOSLogin(db,{subject:'learner',name:'Test reader',providerSession:id()},'iPhone');
  const change={kind:'save',owner:before.owner,version:0,profile:values} as const;
  assert.equal(accountAction(db,'workos',client,change).reply.accountInfo?.version,1);
  const delta=tablet({action:'read',cursor:before.cursor},hint(before)).sync!;
  assert(delta.replace?.library);
  assert.notEqual(delta.tag,before.syncTag);
  assert.deepEqual(delta.notes,[]);
  assert.deepEqual(delta.removed,[]);
  assert.deepEqual(delta.replace.library.profile,{version:1,values});
  const after=tablet({action:'read'}).data!;
  assert.equal(after.name,values.displayName);
  assert.deepEqual(after.notes,before.notes);
  assert.deepEqual(after.spaces,before.spaces);
  assert.deepEqual(after.library?.profile,delta.replace.library.profile);
  assert.equal(other({action:'read'}).data!.library?.profile,undefined);
  const save={...change,profile:{...values,clock:'h12' as const}};
  assert.throws(()=>accountAction(db,'workos',client,save),{code:'changed'});
  assert.equal(accountAction(db,'workos',client,change).reply.accountInfo?.version,1);
  const {responseLanguage,...legacy}=values;
  const replay=accountAction(db,'workos',client,{...change,profile:legacy}).reply.accountInfo!;
  assert.equal(replay.version,1);
  assert.equal(replay.profile.responseLanguage,responseLanguage);
  const updated=accountAction(db,'workos',client,{...change,version:1,profile:{...legacy,clock:'h12'}}).reply.accountInfo!;
  assert.deepEqual(updated.responseLanguages,['en','fr','ar']);
  assert.equal(updated.profile.responseLanguage,responseLanguage);
  assert.equal(updated.profile.clock,'h12');
  assert.equal(updated.version,2);
  const system=accountAction(db,'workos',client,{...change,version:2,profile:{...legacy,responseLanguage:'system',transcription:'system'}}).reply.accountInfo!;
  assert(system.transcriptionLanguages?.includes('system'));
  assert.equal(system.profile.transcription,'system');
  assert.equal(system.profile.responseLanguage,'system');
  assert.equal(tablet({action:'read'}).data!.library?.profile?.values.transcription,'system');
  assert.equal(tablet({action:'read'}).data!.library?.profile?.values.responseLanguage,'system');
  assert.equal(other({action:'read'}).data!.library?.profile,undefined);
  for(const invalid of [{responseLanguage:'de'},{responseLanguage:'auto'},{transcription:'unknown'},{zone:'../bad'},{clock:'99'},{systemLanguage:'en'}]){
    assert(!preference.safeParse({...values,...invalid}).success);
  }
});


test('an older catalog at the same cursor gets new service capabilities without another note download',t=>{
  const {phone,initial,write}=workspace(t);
  phone(write,hint(initial));
  const current=phone({action:'read'}).data!;
  const prior=hint(current);
  const read={action:'read' as const,cursor:current.cursor};
  const changed=phone(read,{...prior,tag:'x'.repeat(43)});
  assert(changed.sync?.replace);
  assert.equal(changed.sync.cursor,current.cursor);
  assert.equal(changed.sync.tag,current.syncTag);
  assert.deepEqual(changed.sync.replace.library?.boxOptions,current.library?.boxOptions);
  assert.equal(changed.sync.replace.library?.boxInspection,current.library?.boxInspection);
  assert.deepEqual(changed.sync.notes,[]);
  assert(!changed.data);
  assert.deepEqual(phone(read,prior),{unchanged:true});
  const renewed=phone(read,{...prior,renew:true});
  assert(renewed.sync&&!renewed.sync.replace&&renewed.sync.offlineUntil>Date.now());
});
