import {test} from 'node:test';
import assert from 'node:assert/strict';
import {randomUUID as id} from 'node:crypto';
import {mkdtempSync,rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {Database} from '../lib/carry/database.ts';
import {workOSLogin} from '../lib/carry/identity.ts';
import {execute} from '../lib/carry/workspace.ts';
import type {Write} from '../lib/carry/contract.ts';
import {
  queueJob,checkpoint,reconcileWorker,retireWorker,confirmRemoval,
  type Binding,type Capacity,type Provisioner,
} from '../lib/carry/personal-worker.ts';
import {spriteProvider} from '../scripts/sprite-provider.ts';

const budget=():Capacity=>({slots:2,perWorkerCents:3,totalCents:6,until:Date.now()+3600000});
function author(db:Database) {
  const token=workOSLogin(db,{subject:id(),name:'River',providerSession:id()},'Web');
  const data=()=>execute(db,'workos',token,{action:'read'}).reply.data!;
  const {owner}=data();
  const write:Write={action:'save',owner,operation:id(),base:0,note:id(),block:id(),space:id(),
    spaceTitle:'Study',title:'Field notes',text:'A bird by the water'};
  execute(db,'workos',token,write);
  const job={operation:id(),note:write.note,revision:1};
  return {owner,data,token,write,job};
}
const active=(db:Database,owner:string)=>db.one<Binding>('SELECT name,binding FROM workers WHERE owner=?',owner)!;
test('no consent or exhausted capacity never contacts the provider and notes stay available',async t=>{
  const db=new Database(':memory:');t.after(()=>db.close());
  const a=author(db),b=author(db);
  let calls=0;
  const contact:Provisioner=async ()=>{ calls++;return 'sleeping'; };
  for(const item of [{slots:0},{perWorkerCents:0},{totalCents:0},{until:Date.now()-1}]) {
    assert.equal(await reconcileWorker(db,a.owner,{...budget(),...item},contact),'disabled');
  }
  assert.equal(calls,0);
  assert.deepEqual(a.data().worker,{status:'disabled'});
  assert.equal(await reconcileWorker(db,a.owner,budget(),contact),'sleeping');
  assert.equal(await reconcileWorker(db,b.owner,{...budget(),slots:1},contact),'capacity');
  assert.equal(await reconcileWorker(db,b.owner,{...budget(),totalCents:5},contact),'capacity');
  assert.equal(calls,1);
  assert.deepEqual(b.data().worker,{status:'capacity'});
  assert.equal(b.data().notes[0].id,b.job.note);
  assert.equal(await reconcileWorker(db,b.owner,budget(),contact),'sleeping');
  assert.equal(calls,2);
  assert.notEqual(active(db,a.owner).binding,active(db,b.owner).binding);
  assert.deepEqual(Object.keys(a.data().worker).sort(),['checkedAt','status']);
});

test('a lost create result, parallel retries and a service restart preserve a single reservation',async t=>{
  const folder=mkdtempSync(join(tmpdir(),'carry-ledger-'));
  const path=join(folder,'operator.sqlite');
  let db=new Database(path);t.after(()=>{db.close();rmSync(folder,{recursive:true});});
  const a=author(db);
  let lost!:Binding;
  const limit=budget();
  assert.equal(await reconcileWorker(db,a.owner,limit,async scope=>{
    lost=scope;
    throw new Error('Connection interrupted after create.');
  }),'unavailable');
  db.close();
  db=new Database(path);
  const seen:Binding[]=[];
  const contact:Provisioner=async scope=>{seen.push(scope);return 'waking';};
  const [first,other]=await Promise.all([
    reconcileWorker(db,a.owner,limit,contact),reconcileWorker(db,a.owner,limit,contact),
  ]);
  assert.equal(first,'waking');
  assert.equal(other,'provisioning');
  assert.deepEqual(seen,[lost]);
  assert.equal(await reconcileWorker(db,a.owner,limit,contact),'waking');
  assert.deepEqual(seen,[lost,lost]);
  assert.equal(db.one<{n:number}>('SELECT count(*) n FROM worker_allocations')!.n,1);
});

test('replacement preserves current checkpoints, isolates owners and cancels obsolete work',async t=>{
  const db=new Database(':memory:');t.after(()=>db.close());
  const a=author(db),b=author(db);
  const limit={...budget(),slots:1};
  const ready:Provisioner=async ()=>'ready';
  assert.equal(queueJob(db,a.owner,a.job),'waiting');
  assert.equal(queueJob(db,a.owner,a.job),'waiting');
  assert.throws(()=>queueJob(db,b.owner,a.job),{code:'unavailable'});
  await reconcileWorker(db,a.owner,limit,ready);
  const first=active(db,a.owner);
  const progress=(binding:string,mark?:string)=>checkpoint(db,a.owner,binding,a.job.operation,mark);
  progress(first.binding,'step_1');
  assert.throws(()=>checkpoint(db,b.owner,first.binding,a.job.operation),{code:'worker_inactive'});
  const old=retireWorker(db,a.owner,true);
  assert.throws(()=>progress(old.binding),{code:'worker_inactive'});
  assert.equal(await reconcileWorker(db,a.owner,limit,ready),'capacity');
  assert.throws(()=>confirmRemoval(db,b.owner,old),{code:'changed'});
  confirmRemoval(db,a.owner,old);
  assert.equal(await reconcileWorker(db,a.owner,{...limit,totalCents:3},ready),'capacity');
  assert.equal(await reconcileWorker(db,a.owner,limit,ready),'ready');
  const next=active(db,a.owner);
  assert.notEqual(first.binding,next.binding);
  assert.throws(()=>progress(first.binding,'late'),{code:'worker_inactive'});
  assert.equal(progress(next.binding).checkpoint,'step_1');
  execute(db,'workos',a.token,{...a.write,base:1,operation:id(),text:'A second sighting.'});
  assert.throws(()=>progress(next.binding,'stale'),{code:'changed'});
  assert.equal(queueJob(db,a.owner,a.job),'cancelled');
  const fresh={...a.job,operation:id(),revision:2};
  queueJob(db,a.owner,fresh);
  checkpoint(db,a.owner,next.binding,fresh.operation,'done',true);
  assert.equal(queueJob(db,a.owner,fresh),'done');
  assert.throws(()=>checkpoint(db,a.owner,next.binding,fresh.operation,'again'),{code:'changed'});
});

test('late responses and expired authorization cannot revive a retired assignment or its work',async t=>{
  const db=new Database(':memory:');t.after(()=>db.close());
  const a=author(db), b=author(db);
  const limit=budget();
  const pending=reconcileWorker(db,a.owner,limit,async ()=>'ready');
  retireWorker(db,a.owner);
  assert.equal(await pending,'retired');
  assert.equal(a.data().worker.status,'retired');
  assert.throws(()=>queueJob(db,a.owner,a.job),{code:'changed'});
  await reconcileWorker(db,b.owner,limit,async ()=>'ready');
  queueJob(db,b.owner,b.job);
  t.mock.timers.enable({apis:['Date'],now:limit.until+1});
  assert.throws(()=>checkpoint(db,b.owner,active(db,b.owner).binding,b.job.operation),{code:'worker_inactive'});
  assert.equal(await reconcileWorker(db,b.owner,limit,async ()=>'ready'),'disabled');
});

test('simulated Sprites API creates cold and private, verifies the cap, and rejects unrelated responses',async()=>{
  const scope={name:'carry-'+'a'.repeat(22),binding:id()};
  const valid={name:scope.name,external_group_id:scope.binding,backend:'sprites_2',organization:'test',
    status:'cold',url_settings:{auth:'sprite'}};
  const capped={...valid,spend_limit:{amount_cents:3,reached:false}};
  const replies=[new Response(null,{status:404}),Response.json(valid,{status:201}),
    Response.json(valid),Response.json(capped),Response.json({data:capped})];
  const methods:string[]=[];
  const calls:{url:string;options:RequestInit}[]=[];
  const connect=spriteProvider('fixture','test',async(url,options)=>{
    methods.push(options.method!);
    calls.push({url,options});
    return replies.shift()!;
  });
  assert.equal(await connect(scope,3),'sleeping');
  assert.deepEqual(methods,['GET','POST','GET','PUT','GET']);
  assert.equal(calls[1].url,'https://api.sprites.dev/v1/sprites');
  const create=JSON.parse(String(calls[1].options.body));
  assert.equal(create.start,false);
  assert.equal(create.external_group_id,scope.binding);
  assert.equal(create.url_settings.auth,'sprite');
  assert.deepEqual(JSON.parse(String(calls[3].options.body)),{spend_limit:{amount_cents:3}});
  for(const {options} of calls) {
    assert.equal(options.redirect,'error');
    assert.equal(new Headers(options.headers).get('Sprites-Api-Version'),'2026-12-01');
  }
  for (const bad of [{external_group_id:id()},{organization:'other'},{name:'other'},{backend:'sprites_1'},
    {config:{ephemeral_disk:true}},{url_settings:{auth:'public'}},{spend_limit:{amount_cents:4}}]) {
    const guarded=spriteProvider('fixture','test',async (_,init)=>{
      assert.equal(init.method,'GET');
      return Response.json({...capped,...bad});
    });
    assert.equal(await guarded(scope,3),'unavailable');
  }
  const exhausted=spriteProvider('fixture','test',async()=>Response.json({...valid,spend_limit:{amount_cents:1,reached:true}}));
  assert.equal(await exhausted(scope,3),'capacity');
});

test('job summaries update the owner cursor without returning the checkpoint or private binding',async t=>{
  const db=new Database(':memory:'); t.after(()=>db.close());
  const first=author(db), second=author(db);
  const ready:Provisioner=async()=>'ready';
  await reconcileWorker(db,first.owner,budget(),ready);
  const binding=active(db,first.owner);
  const before=first.data().cursor;
  assert.equal(queueJob(db,first.owner,first.job),'waiting');
  const queued=first.data();
  assert.notEqual(queued.cursor,before);
  assert.deepEqual(queued.worker.jobs,[{...first.job,state:'waiting',saved:false}]);
  queueJob(db,first.owner,first.job);
  assert.equal(first.data().cursor,queued.cursor);
  const marker='local_only_checkpoint';
  checkpoint(db,first.owner,binding.binding,first.job.operation,marker);
  const saved=first.data();
  assert.notEqual(queued.cursor,saved.cursor);
  assert.deepEqual(saved.worker.jobs,[{...first.job,state:'waiting',saved:true}]);
  assert.equal(second.data().worker.jobs,undefined);
  for(const secret of [marker,binding.name,binding.binding]) assert(!JSON.stringify(saved).includes(secret));
  checkpoint(db,first.owner,binding.binding,first.job.operation,marker,true);
  const done=first.data();
  assert.equal(done.worker.jobs?.[0].state,'done');
  assert.notEqual(done.cursor,saved.cursor);
  const another={...first.job,operation:id()};
  queueJob(db,first.owner,another);
  execute(db,'workos',first.token,{...first.write,base:1,operation:id(),text:'A new reading'});
  assert.equal(first.data().worker.jobs?.[0].state,'cancelled');
  execute(db,'workos',first.token,{action:'remove',owner:first.owner,operation:id(),note:first.job.note,base:2});
  assert.equal(first.data().worker.jobs,undefined);
});

test('idle and starting states match the operator API without claiming contact on unknown states',async()=>{
  const scope={name:'carry-'+'a'.repeat(22),binding:id()};
  for (const [status,expected] of Object.entries({cold:'sleeping',warm:'sleeping',suspended:'sleeping',
    booting:'waking',resuming:'waking',running:'ready',unknown:'unavailable'})) {
    const connect=spriteProvider('fixture','test',async()=>Response.json({
      name:scope.name,external_group_id:scope.binding,backend:'sprites_2',organization:'test',
      status,url_settings:{auth:'sprite'},spend_limit:{amount_cents:3,reached:false}
    }));
    assert.equal(await connect(scope,3),expected);
  }
});
