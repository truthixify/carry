import test,{type TestContext} from 'node:test';
import assert from 'node:assert/strict';
import {randomUUID as id} from 'node:crypto';
import {fixture} from './workspace-fixture.ts';
import {digest,workOSLogin} from '../lib/carry/identity.ts';
import {accountAction,receiptKey} from '../lib/carry/account-store.ts';
import {attestCleanup,finishIdentity,receiptFor,sweepRemovals} from '../lib/carry/removal.ts';
import {managesIdentity} from '../lib/carry/removal-provider.ts';
import {reconcileWorker,confirmRemoval,reserveWorker} from '../lib/carry/personal-worker.ts';
import type {AccountChange} from '../lib/carry/settings.ts';
import {execute} from '../lib/carry/workspace.ts';
import {request} from '../lib/carry/contract.ts';

function sample(t:TestContext){
  const f=fixture(t);
  const student=f.device('iPhone');
  const space=student.create(),note=student.write(space,'River at noon');
  const {owner}=student;
  const sign=(name='invented-1',label:'iPhone'|'iPad'='iPhone')=>workOSLogin(f.db,{
    subject:name,name:'Reed',providerSession:id(),authenticatedAt:Date.now(),
  },label);
  const act=(token:string,c:AccountChange)=>accountAction(f.db,'workos',token,c).reply;
  const original=sign(),offline=sign('invented-1','iPad'),reference=id();
  const check=digest('carry-device-removal:'+owner+':'+digest(offline));
  const proof=receiptKey(reference);
  function confirm(){
    act(original,{kind:'prepare',owner,reference});
    const next=sign();
    const info=act(next,{kind:'review',owner,reference}).accountInfo!;
    assert(info.fresh);
    const command={kind:'remove',owner,reference,revision:info.revision,removeOwnedProjects:true,confirmation:'DELETE'} as const;
    const result=act(next,command);
    assert.deepEqual(act(next,command),result);
    return result.removal!;
  }
  return {f,space,note,owner,sign,act,original,offline,reference,proof,check,confirm};
}

test('the disconnected device learns only that its workspace was removed, never the receipt or other accounts',async t=>{
  const {f,space,owner,act,original,offline,reference,proof,check,confirm}=sample(t);
  const other=f.device('iPad','another');
  const otherSpace=other.create();
  other.write(otherSpace,'Keep this independent version');
  const d=act(offline,{kind:'read'}).accountInfo!.device;
  const {db}=f;
  const now=Date.now(),until=now+60_000,transfer=id(),inbox=id(),ns='carry-'+digest('memory/owner/'+owner);
  db.run("INSERT INTO capture_uploads VALUES(?,?,?,?,?,?,?,?,?)",owner,d,transfer,id(),space,'mock',20,until,id());
  db.run("INSERT INTO capture_parts VALUES(?,?,?,?,?)",d,transfer,0,'part',Buffer.from('queued recording'));
  db.run("INSERT INTO capture_receipts VALUES(?,?,?)",owner,id(),'receipt');
  db.run("INSERT INTO personal_copies VALUES(?,?,?,?,?,?)",d,owner,id(),1,until,Buffer.from('private zip'));
  db.run('INSERT INTO visitor_inboxes VALUES(?,?,?,1)',inbox,owner,until);
  db.run('INSERT INTO visitor_questions VALUES(?,?,?,?)',inbox,id(),now,'When is the walk?');
  db.run("INSERT INTO alert_schedules VALUES(?,?,?)",owner,id(),'{}');
  db.run("INSERT INTO project_shares VALUES(?,?,?,?,'joined',?,1,?)",id(),owner,other.owner,space,until,'{}');
  db.run("INSERT INTO memory_vectors VALUES(?,?,?,?,'accepted',?,?,?)",ns,id(),id(),id(),now,now,now);
  db.run("INSERT INTO offline_packs VALUES(?,?,?,?)",owner,d,id(),'{}');
  db.run("INSERT INTO apple_endpoints VALUES(?,?,?,?,?,?,?,?,?,?)",d,owner,'development',id(),id(),id(),now,now,until,'{}');
  let retired:{binding:string;name:string}|undefined;
  await reconcileWorker(db,owner,{slots:1,perWorkerCents:1,totalCents:1,until},async w=>{
    retired=w;return 'ready';
  });
  assert(retired);
  const probe={kind:'deviceRemoval',check} as const;
  assert(!request.safeParse({action:'account',change:{...probe,check:owner}}).success);
  assert.deepEqual(act('',probe),{deviceRemoved:false});
  act(original,{kind:'prepare',owner,reference});
  act(original,{kind:'cancel',owner,reference});
  assert.deepEqual(act('',probe),{deviceRemoved:false});
  const receipt=confirm();
  assert(receipt.workerReview&&receipt.providerReview&&receipt.backupReview);
  assert(!JSON.stringify(receipt).includes(owner));
  assert(!JSON.stringify(receipt).includes(retired.name));
  assert.deepEqual(act('',probe),{deviceRemoved:true});
  assert.deepEqual(act('',{kind:'deviceRemoval',check:digest(id())}),{deviceRemoved:false});
  assert.throws(()=>execute(db,'workos',offline,{action:'read'}),{code:'signed_out'});
  for(const table of ['capture_uploads','capture_parts','capture_receipts','personal_copies','visitor_inboxes','visitor_questions',
    'apple_endpoints','alert_schedules','offline_packs','project_shares','workers'])
    assert.equal(db.all('SELECT 1 FROM '+table).length,0,table);
  assert.equal(db.one<{state:string}>('SELECT state FROM memory_vectors WHERE namespace=?',ns)?.state,'removing');
  assert.equal(other.read().notes[0].blocks[0].text,'Keep this independent version');
  assert.deepEqual(db.all('PRAGMA foreign_key_check'),[]);
  const evidence='a'.repeat(64);
  assert.throws(()=>attestCleanup(db,proof,'workers',evidence),/outstanding/);
  assert.throws(()=>reserveWorker(db,owner,{slots:2,perWorkerCents:1,totalCents:2,until}));
  confirmRemoval(db,owner,retired);
  sweepRemovals(db,now);
  assert(db.one("SELECT 1 FROM owners WHERE id=? AND identity='retired'",owner));
  sweepRemovals(db,until+1);
  assert(!db.one('SELECT 1 FROM owners WHERE id=?',owner));
  assert(attestCleanup(db,proof,'workers',evidence));
  assert.equal(attestCleanup(db,proof,'workers',evidence),false);
  assert.throws(()=>attestCleanup(db,proof,'backups',''),/destruction/);
  assert(attestCleanup(db,proof,'backups',evidence));
  const indexStatus=()=>db.one<{state:string;location:string|null}>("SELECT state,location FROM removal_steps WHERE proof=? AND part='index'",proof)!;
  assert.equal(indexStatus().state,'waiting');
  db.run("DELETE FROM memory_vectors WHERE namespace=? AND state='removing'",ns);
  sweepRemovals(db,now+1);
  assert.equal(indexStatus().state,'removed');
  assert.equal(indexStatus().location,null);
  f.restart();
  const lookedUp=act('',{kind:'status',reference});
  assert.deepEqual(Object.keys(lookedUp),['removal']);
  const after=lookedUp.removal!;
  assert.deepEqual(Object.keys(after).sort(),['backupReview','expires','providerReview','removedAt','steps','workerReview']);
  for(const step of after.steps??[]) {
    assert.deepEqual(Object.keys(step).sort(),['part','reviewBy','state','updated']);
  }
  assert.throws(()=>act('',{kind:'status',reference:id()}),{code:'unknown'});
  assert(!after.workerReview&&!after.backupReview&&after.providerReview);
  assert.equal(after.steps?.find(s=>s.part==='index')?.state,'removed');
  assert.equal(after.removedAt,receipt.removedAt);
  assert.deepEqual(act('',probe),{deviceRemoved:true});
  sweepRemovals(f.db,receipt.expires+1);
  assert.equal(receiptFor(f.db,proof),undefined);
  assert.throws(()=>act('',{kind:'status',reference}),{code:'unknown'});
  assert.deepEqual(act('',probe),{deviceRemoved:false});
});

test('an interrupted identity deletion retries exactly that pending item and never targets another login',async t=>{
  const {f,proof,reference,sign,act,confirm}=sample(t);
  const initial=confirm();
  const jobs:string[]=[];
  let enrollment:unknown,duplicate:boolean|undefined,extra=0;
  assert.equal(await finishIdentity(f.db,proof,async subject=>{
    jobs.push(subject);
    try {sign()} catch(error){enrollment=error}
    duplicate=await finishIdentity(f.db,proof,async()=>{extra++});
    throw Error('invented interruption');
  }),false);
  assert(enrollment && typeof enrollment==='object'&&'code' in enrollment&&enrollment.code==='removing');
  assert.equal(duplicate,false);
  assert.equal(extra,0);
  f.restart();
  const pending=act('',{kind:'status',reference}).removal!;
  assert.equal(pending.steps?.find(s=>s.part==='provider')?.state,'retry');
  assert.deepEqual(pending.steps?.find(s=>s.part==='backups'),initial.steps?.find(s=>s.part==='backups'));
  assert(await finishIdentity(f.db,proof,async subject=>{jobs.push(subject)}));
  assert(!await finishIdentity(f.db,proof,async subject=>{jobs.push(subject)}));
  assert.deepEqual(jobs,['invented-1','invented-1']);
  assert.equal(act('',{kind:'status',reference}).removal?.providerReview,false);
  assert.equal(f.db.one<{provider:string|null}>('SELECT provider FROM removal_followup WHERE proof=?',proof)?.provider,null);
  const next=sign('new-verified-id');
  assert.equal(act(next,{kind:'read'}).accountInfo?.usage.notes,0);
});

test('a reused provider ID starts empty and cannot be removed by an older cleanup request',async t=>{
  const {f,proof,owner,sign,act,confirm}=sample(t);
  confirm();
  const fresh=act(sign(),{kind:'read'}).accountInfo!;
  assert.notEqual(fresh.owner,owner);
  assert.equal(fresh.usage.notes,0);
  let calls=0;
  assert(!await finishIdentity(f.db,proof,async()=>{calls++}));
  assert.equal(calls,0);
  assert.equal(receiptFor(f.db,proof)?.steps?.find(s=>s.part==='provider')?.state,'retained');
  const isolated={NODE_ENV:'test' as const,WORKOS_API_KEY:'test',WORKOS_CLIENT_ID:'client_test'};
  assert(!managesIdentity(isolated));
  assert(!managesIdentity({...isolated,CARRY_REMOVAL_WORKOS_CLIENT_ID:'another'}));
  assert(managesIdentity({...isolated,CARRY_REMOVAL_WORKOS_CLIENT_ID:isolated.WORKOS_CLIENT_ID}));
});
