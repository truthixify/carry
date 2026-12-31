import type {CalendarWrite} from '../lib/carry/calendar.ts';
import type {FocusWrite,Program} from '../lib/carry/focus.ts';
import {BoxUnavailable,sampleBox,type BoxProvider} from '../lib/carry/box-adapter.ts';
import { strict as assert } from 'node:assert';
import { randomUUID as id } from 'node:crypto';
import test,{type TestContext} from 'node:test';
import { mkdtempSync,readFileSync,readdirSync,rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { readBrief } from '../lib/carry/brief.ts';
import type { PreparationRequest } from '../lib/carry/preparation.ts';
import {dispatchWorkspaceSession,restoreWorkspaceSessions,armWorkspaceSession} from '../lib/carry/preparation-run.ts';
import {allowWorkspacePreparations,allowPreparations} from '../lib/carry/preparation-store.ts';
import { retireWorker,confirmRemoval } from '../lib/carry/personal-worker.ts';
import { fixture } from './workspace-fixture.ts';
import { execFileSync } from 'node:child_process';
import { dispatchSession,simulatedPlanner,privatePlanner } from '../scripts/dispatch-session.ts';
import { runLedger,type Ledger } from '../scripts/worker-ledger.ts';
import { hostedLedger,type invoke } from '../scripts/count-process.ts';

const content='# Stream report\nObjective: Contrast the silt readings downstream.\n📅 Final submission due 18 March 2037.';
async function setup(t:TestContext,connected=false) {
  const f=fixture(t),a=f.device(),b=f.device('iPhone'),other=f.device('iPad','another-account');
  const space=a.create(undefined,'River'),twin=a.create(undefined,'River');
  const {owner}=a;
  const dir=mkdtempSync(join(tmpdir(),'carry-planner-'));
  t.after(()=>rmSync(dir,{recursive:true}));
  const ledger:Ledger=async c=>runLedger(f.db,c);
  const limits={slots:1,perWorkerCents:5,totalCents:10,until:Date.now()+3600000};
  const worker=simulatedPlanner(dir);
  const send=(command:PreparationRequest['command'],op:string=id())=>
    a.send({owner,action:'prepareSession',operation:op,command});
  const schedule=()=>b.read().library!.schedule!;
  const grant=()=>allowPreparations(f.db,owner,{mode:'simulation',ceilingCents:5,until:limits.until});
  const permission=(enabled:boolean)=>send({kind:'permission',version:schedule().version,enabled});
  grant();
  assert.equal(schedule().enabled,false);
  permission(true);
  let file:string=id(),revision='1',connection='';
  const upload=async(previous?:string,text=content)=>{
    const bytes=Buffer.from(text);
    return a.upload({action:'importSource',...a.mutation(),space,file,previous,name:'Field report.md',
      bytes:bytes.length,data:bytes.toString('base64')});
  };
  if(connected) {
    const r=await a.box(space,{kind:'connect',account:'field',purpose:'Read a field sheet',exportCopies:false});
    const link=r.data!.library!.box![0];
    file=link.file;revision=link.revision!;connection=link.id;
  } else await upload();
  const input=(runAt=0)=>({kind:'schedule' as const,space,file,revision,policy:schedule().version,runAt,
    minutes:35,zone:'Africa/Lagos',outcome:'Compare two silt readings'});
  const request=(runAt=0)=>send(input(runAt)).receipt!.preparation!;
  const get=(job:string)=>schedule().jobs.find(j=>j.id===job)!;
  const scope=(job:string)=>({job,version:get(job).version});
  const retry=(job:string)=>send({kind:'retry',...scope(job),policy:schedule().version});
  const cancel=(job:string)=>send({kind:'cancel',...scope(job)});
  const run=(via=ledger,wait=false)=>dispatchSession(via,owner,limits,worker,wait);
  const events=()=>b.read().library!.activity.filter(x=>x.label.endsWith('prepared a session for review'));
  return {f,a,b,owner,dir,other,space,twin,worker,send,schedule,get,scope,request,grant,permission,retry,cancel,
    input,upload,limits,ledger,run,events,connection};
}

test('only unambiguous labelled calendar dates produce proposals and the quote uses original offsets',()=>{
  const plan=(text:string,partial=false)=>readBrief({lines:[text],today:'2030-10-04',outcome:'Draft an outline',minutes:20,partial});
  for(const [line,expected] of [['Due 2032-02-29','2032-02-29'],['Submit by April 12, 2033','2033-04-12'],
    ['Deadline: 17th Sep 2032','2032-09-17'],['Submission date 12 March 2034','2034-03-12']]) {
    const result=plan(line);
    assert.equal(result.deadline,expected,line);
    assert.equal(line.slice(result.start,result.end),line);
  }
  for(const line of ['Due 2031-02-29','Due 2031-13-01','Due 01/03/40','Due 1 Feb','Due next Tuesday','Due 2029-01-01',
    'Due 2031-03-01 or 2031-04-02','Due 2031-03-01\nDeadline TBD','Draft 2032-01-02','Not due 2033-05-10',
    'Due 2032-01-03, tentative','Due date: 2031-03-13 or April 1']) {
    assert(!plan(line).deadline,line);
    assert(plan(line).caution);
  }
  assert(!plan('Deadline 2033-08-08',true).deadline);
  assert.throws(()=>plan('  '));
});

test('time, project, cost and consent bind a request, scheduled duplicate commits survive a lost response and restart',async t=>{
  const {f,a,b,owner,other,twin,space,dir,input,send,request,get,scope,ledger,run,schedule,events}=await setup(t);
  assert.throws(()=>send({...input(),zone:'bad-time-zone'}));
  assert.throws(()=>send({...input(),runAt:Date.now()+7200000}),/time/);
  assert.throws(()=>send({...input(),space:twin}),/unavailable/);
  const command=input(Date.now()+600),op=id();
  const job=send(command,op).receipt!.preparation!;
  assert.equal(send(command,op).receipt!.preparation,job);
  assert.equal(schedule().jobs.length,1);
  assert.equal(await run(),'waiting');
  assert(!f.db.one('SELECT 1 FROM workers WHERE owner=?',owner));
  assert.equal(a.inspect(space,'archive').pending,1);
  f.restart();
  let times=0;
  const state=await run(async c=>{
    const result=await ledger(c);
    if(c.action==='publishSession'&&++times===1) {f.restart();throw new Error('lost receipt');}
    return result;
  },true);
  assert.equal(state,'review');
  assert.equal(times,2);
  assert.equal(await run(),'idle');
  const j=get(job),attempt=j.attempts[0];
  assert.equal(j.attempts.length,1);
  assert(attempt.started>=command.runAt);
  assert.equal(j.state,'review');
  assert.equal(j.plan?.deadline,'2037-03-18');
  assert.equal(j.plan?.steps.reduce((n,s)=>n+s.minutes,0),35);
  assert(j.plan?.steps[0].instruction.includes('downstream'));
  assert.equal(j.plan?.quote,content.split('\n')[2]);
  assert.equal(j.plan?.where,'Line 3');
  assert.equal(b.send({action:'passage',owner,space,source:j.plan!.source}).passage?.excerpt?.match,j.plan!.quote);
  assert.equal(events().length,1);
  assert.equal(a.inspect(space,'archive').reviews,1);
  assert(!('internal' in j));
  assert(!JSON.stringify(j).includes('ticket'));
  assert(attempt.renewals>=3&&attempt.inputBytes>0&&attempt.outputBytes>0&&attempt.storageBytes>36);
  assert.equal(attempt.reads,0);
  const home=join(dir,readdirSync(dir)[0],'.carry-preparations');
  const keys=readdirSync(home);
  assert.equal(keys.length,1);
  assert.equal(readFileSync(join(home,keys[0]),'utf8'),keys[0]);
  assert(!JSON.stringify(other.read()).includes('silt'));
  assert(!other.read().library?.schedule);
  assert.throws(()=>other.send({action:'prepareSession',...other.mutation(),command:{kind:'cancel',...scope(job)}}),/unavailable/);
  const review={kind:'review' as const,...scope(job),choice:'keep' as const};
  send(review);
  assert.equal(get(job).choice,'keep');
  assert.throws(()=>send(review),/changed/);
  send({kind:'review',...scope(job),choice:'reopen'});
  send({kind:'review',...scope(job),choice:'dismiss'});
  assert.equal(get(job).state,'finished');
  assert.equal(events().length,1);
  assert.equal(a.inspect(space,'archive').reviews,0);
  assert(!a.read().spaces.find(x=>x.id===space)!.organization?.tasks.length);
});

test('queued cancellation, withdrawn permission and archival do not replay after recovery',async t=>{
  const {a,get,request,cancel,run,permission,send,input,space,schedule,f,owner,grant}=await setup(t);
  const first=request(),second=request();
  cancel(first);
  permission(false);
  assert.equal(get(first).state,'cancelled');
  assert.equal(get(second).state,'cancelled');
  assert.throws(()=>send(input()),/off/);
  permission(true);
  assert.equal(await run(),'idle');
  const third=request();
  a.archive(space);
  assert.deepEqual(schedule().jobs,[]);
  a.organize(space,{kind:'restore'});
  assert.equal(get(third).state,'cancelled');
  assert.equal(await run(),'idle');
  const fourth=request();
  allowPreparations(f.db,owner);
  assert(!schedule().enabled);
  assert.equal(get(fourth).state,'cancelled');
  grant();
  permission(true);
  assert.equal(await run(),'idle');
  a.remove(space);
  a.erase(space);
  f.restart();
  assert.equal(a.read().library!.closed.find(x=>x.space===space)?.state,'removing');
  a.organize(space,{kind:'finishRemoval'});
  assert(!f.db.one('SELECT 1 FROM preparations WHERE owner=?',owner));
  assert.deepEqual(f.db.all('PRAGMA foreign_key_check'),[]);
});

test('quota refusal and provider failure hold only the selected attempt until explicit retry',async t=>{
  const {get,request,run,worker,cancel,retry,events}=await setup(t);
  const a=request(),b=request();
  worker.prepare=async()=>'capacity';
  assert.equal(await run(),'capacity');
  assert.equal(get(a).state,'blocked');
  assert.equal(get(a).attempts[0].inputBytes,0);
  assert.match(get(a).progress,/resource limit/);
  cancel(b);
  worker.prepare=async()=>{throw Error('unavailable');};
  assert.equal(await run(),'idle');
  retry(a);
  assert.equal(await run(),'unavailable');
  assert.equal(get(a).state,'blocked');
  worker.prepare=async()=>'ready';
  assert.equal(await run(),'idle');
  retry(a);
  assert.equal(await run(),'review');
  assert.deepEqual(get(a).attempts.map(a=>a.state),['stopped','stopped','committed']);
  assert(get(a).attempts.every(a=>a.ceilingCents===5&&a.ended));
  assert.equal(get(b).attempts.length,0);
  assert.equal(events().length,1);
});

test('process loss after checkpoint resumes without a second file transfer and records one result',async t=>{
  const {f,get,request,run,ledger,worker,retry,events}=await setup(t);
  const job=request();
  let previous;
  await assert.rejects(run(async c=>{
    const result=await ledger(c);
    if(c.action==='recordSession') {
      assert.equal(result,true);previous=c.run;
      throw Error('process stopped');
    }
    return result;
  }),/stopped/);
  assert.equal(events().length,0);
  assert(!get(job).plan);
  assert.equal(get(job).attempts[0].state,'prepared');
  f.restart();
  t.mock.timers.enable({apis:['Date'],now:Date.now()+90000});
  assert.equal(get(job).state,'blocked');
  retry(job);
  assert(previous);
  assert.equal(await ledger({action:'publishSession',run:previous}),false);
  const original=worker.run;
  worker.run=async (...args)=>{
    assert(!args[2].brief);
    return original(...args);
  };
  assert.equal(await run(),'review');
  const j=get(job);
  assert.equal(j.attempts.length,2);
  assert.equal(j.attempts[1].resumed,true);
  assert(j.attempts[1].inputBytes<j.attempts[0].inputBytes);
  assert.equal(j.plan?.deadline,'2037-03-18');
  assert.equal(events().length,1);
  assert.equal(await run(),'idle');
});

test('a retired worker cannot publish and a verified replacement can resume the accepted checkpoint',async t=>{
  const {f,owner,get,request,run,ledger,retry,events}=await setup(t);
  const job=request();
  const result=await run(async c=>{
    if(c.action==='publishSession') {
      const retired=retireWorker(f.db,owner,true);
      confirmRemoval(f.db,owner,retired);
    }
    return ledger(c);
  });
  assert.equal(result,'held');
  assert.equal(get(job).state,'blocked');
  retry(job);
  assert.equal(await run(),'review');
  assert.equal(get(job).attempts.at(-1)?.resumed,false);
  assert.equal(events().length,1);
  const next=request();
  retireWorker(f.db,owner);
  assert.equal(get(next).state,'cancelled');
});

test('permission and cancellation are effective after contact, between reading and committing and after review',async t=>{
  const {get,request,run,ledger,permission,cancel,events,upload}=await setup(t);
  const first=request();
  assert.equal(await run(async c=>{
    if(c.action==='loadSession') cancel(first);
    return ledger(c);
  }),'held');
  assert.equal(get(first).attempts[0].inputBytes,0);
  assert.equal(get(first).state,'cancelled');
  const second=request();
  assert.equal(await run(async c=>{
    if(c.action==='publishSession') permission(false);
    return ledger(c);
  }),'held');
  assert.equal(get(second).state,'cancelled');
  assert(!get(second).plan);
  assert.equal(events().length,0);
  permission(true);
  const third=request();
  assert.equal(await run(),'review');
  const fourth=request();
  const delayed=request(Date.now()+20000);
  assert.equal(await run(async c=>{
    if(c.action==='recordSession') await upload('1','Due 9 August 2038');
    return ledger(c);
  }),'held');
  for(const job of [third,fourth,delayed]) {
    assert.equal(get(job).state,'blocked');
    assert(!get(job).plan);
    assert(!get(job).retryable);
  }
  assert.equal(events().length,1);
});

test('one simulated connector inspection checks the original file and a later revocation removes all plans',async t=>{
  const {a,get,request,run,space,connection,events}=await setup(t,true);
  const first=request();
  assert.equal(await run(),'review');
  assert.equal(get(first).attempts[0].reads,1);
  assert.equal(get(first).provider,'box-sample');
  assert(get(first).plan?.caution);
  assert(!get(first).plan?.deadline);
  const second=request();
  await a.box(space,{kind:'simulate',connection,scenario:'revised'});
  assert.equal(await run(),'held');
  assert.equal(get(second).state,'blocked');
  assert.equal(get(second).attempts[0].inputBytes,0);
  await a.box(space,{kind:'simulate',connection,scenario:'revoked'});
  const third=request();
  assert.equal(await run(),'held');
  assert.equal(get(third).state,'blocked');
  assert.equal(get(first).state,'blocked');
  assert(!get(first).plan);
  assert(!a.read().library?.files?.length);
  assert.equal(events().length,1);
});

test('Box review rechecks the selected revision, handles a lost receipt and resumes from a new explicit request',async t=>{
  const {a,b,other,owner,space,request,run,connection,get,scope,send,input,f}=await setup(t,true);
  const job=request();
  assert.equal(await run(),'review');
  const keep:PreparationRequest={action:'prepareSession',owner,operation:id(),command:{kind:'review',...scope(job),choice:'keep'}};
  let inspections=0;
  const check:BoxProvider=async(...args)=>{
    const provider=await sampleBox(...args);
    return {...provider,async inspect(){inspections++;return provider.inspect()},download:async()=>assert.fail()};
  };
  assert.throws(()=>send(keep.command),{code:'brief_unchecked'});
  await assert.rejects(other.reviewPlan(keep,check),{status:404});
  assert.equal(inspections,0);
  const first=await b.reviewPlan(keep,check);
  assert.equal(get(job).choice,'keep');
  f.restart();
  assert.deepEqual((await b.reviewPlan(keep,check)).receipt,first.receipt);
  assert.equal(inspections,1);
  await a.box(space,{kind:'simulate',connection,scenario:'revised'});
  const reopen:PreparationRequest={...keep,operation:id(),command:{kind:'review',...scope(job),choice:'reopen'}};
  await assert.rejects(a.reviewPlan(reopen,check),{code:'brief_changed'});
  assert.equal(inspections,2);
  assert.equal(get(job).state,'blocked');
  assert(!get(job).plan);
  const refreshed=await a.box(space,{kind:'refresh',connection});
  assert.equal(refreshed.receipt?.fileRevision,'102');
  assert.equal(await run(),'idle');
  assert.throws(()=>request(),{code:'changed'});
  const next=send({...input(),revision:'102'}).receipt!.preparation!;
  assert.notEqual(next,job);
  assert.equal(await run(),'review');
  assert.equal(get(next).plan?.source.revision,'102');
  await b.reviewPlan({...keep,operation:id(),command:{kind:'review',...scope(next),choice:'keep'}},check);
  assert.equal(get(next).choice,'keep');
  assert.equal(get(job).state,'blocked');
  assert.equal(inspections,3);
});

test('Box review cannot keep a stale plan after an unseen revision or revoked grant',async t=>{
  const {a,b,owner,space,request,run,connection,get,scope}=await setup(t,true);
  const job=request();
  assert.equal(await run(),'review');
  const command=():PreparationRequest=>({action:'prepareSession',owner,operation:id(),command:{kind:'review',...scope(job),choice:'keep'}});
  await assert.rejects(b.reviewPlan(command(),async()=>{throw new BoxUnavailable('unavailable')}),{code:'box_unavailable'});
  assert.equal(get(job).state,'review');
  await a.box(space,{kind:'simulate',connection,scenario:'revised'});
  await assert.rejects(b.reviewPlan(command()),{code:'brief_changed'});
  assert(!get(job).plan&&!get(job).choice);
  assert.equal(get(job).state,'blocked');
  await a.box(space,{kind:'simulate',connection,scenario:'original'});
  const ready=request(),queued=request(Date.now()+50000);
  assert.equal(await run(),'review');
  await a.box(space,{kind:'simulate',connection,scenario:'revoked'});
  await assert.rejects(b.reviewPlan({action:'prepareSession',owner,operation:id(),
    command:{kind:'review',...scope(ready),choice:'keep'}}),{code:'brief_changed'});
  for(const key of [ready,queued]){
    assert.equal(get(key).state,'blocked');
    assert(!get(key).plan&&!get(key).choice);
  }
  assert(!a.read().library?.files?.length);
});

test('Box review rechecks permission across metadata lookup without holding a transaction',async t=>{
  const {a,b,owner,space,request,run,connection,get,scope}=await setup(t,true);
  const job=request();
  assert.equal(await run(),'review');
  const command:PreparationRequest={action:'prepareSession',owner,operation:id(),command:{kind:'review',...scope(job),choice:'keep'}};
  const disconnect:BoxProvider=async(...args)=>{
    const provider=await sampleBox(...args);
    return {...provider,async inspect(){
      const observation=await provider.inspect();
      await a.box(space,{kind:'disconnect',connection});
      return observation;
    }};
  };
  await assert.rejects(b.reviewPlan(command,disconnect),{code:'changed'});
  assert.equal(get(job).state,'blocked');
  assert(!get(job).plan&&!get(job).choice);
});

test('parallel operators cannot duplicate work and a forged output cannot add a deadline',async t=>{
  const {request,run,worker,get,events,retry,ledger}=await setup(t);
  const job=request();
  const original=worker.run;
  worker.run=async (...args)=>{
    const value=await original(...args) as {reading:{deadline:string}};
    value.reading.deadline='2035-01-01';
    return value;
  };
  const states=await Promise.all([run(),run()]);
  assert.deepEqual(states.sort(),['held','idle']);
  assert.equal(get(job).attempts.length,1);
  assert.equal(get(job).state,'failed');
  assert.equal(events().length,0);
  worker.run=original;
  retry(job);
  assert.equal(await run(ledger),'review');
  assert.equal(get(job).plan?.deadline,'2037-03-18');
});

test('expired requests never wake a worker, even when a new grant arrives later',async t=>{
  const {request,get,limits,run,f,owner}=await setup(t);
  const job=request();
  t.mock.timers.enable({apis:['Date'],now:limits.until+1});
  assert.equal(await run(),'idle');
  assert.match(get(job).progress,/expired/);
  assert(!f.db.one('SELECT 1 FROM workers WHERE owner=?',owner));
  allowPreparations(f.db,owner,{mode:'simulation',until:Date.now()+60000,ceilingCents:5});
  assert.equal(await run(),'idle');
});

test('provider cost snapshots belong to the exact private worker and unknown or mismatched meters stay absent',async()=>{
  const scope={name:'carry-'+id().replaceAll('-','').slice(0,22),binding:id()};
  const meter=(values:object={})=>privatePlanner('example','org',async(method,path)=>{
    assert.equal(method,'GET');assert.equal(path,'/'+scope.name);
    return Response.json({data:{name:scope.name,external_group_id:scope.binding,organization:'org',
      url_settings:{auth:'sprite',private_access:'admins'},spend_limit:{amount_cents:5,month_spend_cents:0.2},...values}});
  },Date.now()+80000).meter!(scope,5);
  assert.equal(await meter(),0.2);
  assert.equal(await meter({external_group_id:id()}),undefined);
  assert.equal(await meter({organization:'elsewhere'}),undefined);
  assert.equal(await meter({spend_limit:{amount_cents:6,month_spend_cents:0}}),undefined);
  assert.equal(await meter({spend_limit:{amount_cents:5}}),undefined);
});
test('the one-shot operator process waits for a due request with clients closed and can withdraw access',async t=>{
  const {f,owner,limits,request,get,permission,schedule}=await setup(t);
  const file=f.db.one<{file:string}>('PRAGMA database_list')!.file;
  const operator=(command:string)=>execFileSync(process.execPath,['--no-warnings','scripts/session-worker.ts',command],{
    env:{NODE_ENV:'test',CARRY_WORKER_OWNER:owner,CARRY_ACCOUNTS_DB:file,CARRY_CHECK_MODE:'simulation',
      CARRY_SPRITE_LIMIT:'1',CARRY_SPRITE_CENTS:'5',CARRY_SPRITE_TOTAL_CENTS:'5',CARRY_SPRITE_WINDOW_END:new Date(limits.until).toISOString()},
    timeout:12000,encoding:'utf8',
  });
  assert.match(operator('--grant'),/granted/);
  assert.equal(schedule().enabled,false);
  permission(true);
  const job=request(Date.now()+950);
  assert.match(operator('--wait'),/review/);
  assert.equal(get(job).state,'review');
  assert(get(job).attempts[0].started>=get(job).runAt);
  assert.match(operator('--dispatch'),/idle/);
  assert.match(operator('--withdraw'),/withdrawn/);
  assert(!schedule().enabled);
});

test('the hosted ledger loads the account Sprite’s private Box settings only for a scheduled read',async()=>{
  const config={org:'example',service:'carry-integration',directory:'/home/sprite/build',database:'/home/sprite/data/test.sqlite'};
  const boxEnv='/home/sprite/data/box.env';
  const run={owner:id(),job:id(),key:id(),binding:id(),attempt:id()};
  const calls:{args:string[];input:unknown}[]=[];
  const execute:typeof invoke=async(file,args,input)=>{
    assert.equal(file,'fly');
    calls.push({args,input});
    return 'true';
  };
  const remote=hostedLedger({...config,boxEnv},execute);
  for(const path of ['/home/sprite/data/workos.env','/home/sprite/other/box.env','box.env',''])
    assert.throws(()=>hostedLedger({...config,boxEnv:path},execute),/Box settings/);
  const read={action:'loadSession' as const,run};
  await remote(read);
  await remote({action:'renewSession',run});
  await hostedLedger(config,execute)(read);
  assert.equal(calls.length,3);
  assert.deepEqual(calls[0].input,read);
  assert.deepEqual(calls[0].args.slice(-4),['--no-warnings','--env-file='+boxEnv,'scripts/worker-ledger.ts','--stdin']);
  for(const c of calls) {
    assert.equal(c.args[c.args.indexOf('-s')+1],config.service);
    assert(!c.args.join(' ').includes(run.owner));
    assert(!JSON.stringify(c.input).includes('box.env'));
  }
  for(const c of calls.slice(1)) assert(!c.args.some(arg=>arg.includes('--env-file')));
});


test('a kept plan creates one undated task at the exact passage on explicit request, including after lost delivery',async t=>{
  const {a,b,other,owner,space,twin,request,run,get,scope,send,schedule,f}=await setup(t);
  const note=a.write(space,'Field work').note;
  const another=a.write(twin,'Field work').note;
  const job=request();
  assert.equal(await run(),'review');
  const tasks=()=>b.read().spaces.find(s=>s.id===space)!.organization!.tasks;
  const make=():PreparationRequest=>({action:'prepareSession',owner,operation:id(),command:{kind:'makeTask',...scope(job),note}});
  assert.equal(schedule().taskCreation,true);
  await assert.rejects(b.reviewPlan(make()),{code:'changed'});
  send({kind:'review',choice:'dismiss',...scope(job)});
  await assert.rejects(b.reviewPlan(make()),{code:'changed'});
  send({kind:'review',choice:'reopen',...scope(job)});
  send({kind:'review',choice:'keep',...scope(job)});
  assert.equal(get(job).plan?.deadline,'2037-03-18');
  assert.equal(tasks().length,0);
  await assert.rejects(other.reviewPlan(make()),{status:404});
  await assert.rejects(a.reviewPlan({...make(),command:{kind:'makeTask',...scope(job),note:another}}),{status:404});
  const requestTask=make(),first=await b.reviewPlan(requestTask);
  assert.equal(first.receipt?.preparation,job);
  assert.equal(first.receipt?.space,space);
  f.restart();
  assert.deepEqual((await a.reviewPlan(requestTask)).receipt,first.receipt);
  assert.equal(tasks().length,1);
  const [task]=tasks(),kept=get(job);
  assert.equal(kept.task,task.id);
  assert.deepEqual(task,{id:task.id,title:kept.outcome,note,done:false,source:kept.plan!.source});
  assert.equal(a.send({action:'passage',owner,space,source:task.source}).passage?.excerpt?.match,kept.plan!.quote);
  assert.equal(b.read().library?.calendar,undefined);
  assert.equal(b.read().library!.activity.filter(x=>x.id===requestTask.operation).length,1);
  assert(!JSON.stringify(other.read()).includes(task.id));
  assert.equal(await run(),'idle');
  await assert.rejects(a.reviewPlan(make()),{code:'changed'});
  send({kind:'review',choice:'reopen',...scope(job)});
  send({kind:'review',choice:'keep',...scope(job)});
  assert.deepEqual(tasks(),[task]);
  a.organize(space,{kind:'dropTask',task:task.id});
  await assert.rejects(b.reviewPlan(make()),{code:'changed'});
  assert.equal(tasks().length,0);
});

test('adding a kept Box task verifies the current grant and revision again without downloading or creating duplicates',async t=>{
  const {a,b,owner,other,space,twin,request,run,connection,get,scope,send}=await setup(t,true);
  const job=request();
  assert.equal(await run(),'review');
  await b.reviewPlan({action:'prepareSession',owner,operation:id(),command:{kind:'review',choice:'keep',...scope(job)}});
  const make:PreparationRequest={action:'prepareSession',owner,operation:id(),command:{kind:'makeTask',...scope(job)}};
  let inspections=0;
  const check:BoxProvider=async(...args)=>{
    const provider=await sampleBox(...args);
    return {...provider,async inspect(){inspections++;return provider.inspect()},download:async()=>assert.fail()};
  };
  assert.throws(()=>send(make.command),{code:'brief_unchecked'});
  await assert.rejects(other.reviewPlan(make,check),{status:404});
  const note=a.write(twin,'unrelated').note;
  await assert.rejects(a.reviewPlan({...make,command:{kind:'makeTask',...scope(job),note}},check),{status:404});
  assert.equal(inspections,0);
  const first=await a.reviewPlan(make,check);
  assert.deepEqual((await b.reviewPlan(make,check)).receipt,first.receipt);
  assert.equal(inspections,1);
  const tasks=()=>a.read().spaces.find(s=>s.id===space)!.organization!.tasks;
  assert.deepEqual(tasks(),[{id:get(job).task,source:get(job).plan!.source,title:get(job).outcome,done:false}]);
  const next=request();
  assert.equal(await run(),'review');
  await b.reviewPlan({action:'prepareSession',owner,operation:id(),command:{kind:'review',choice:'keep',...scope(next)}});
  await a.box(space,{kind:'simulate',connection,scenario:'revised'});
  await assert.rejects(b.reviewPlan({...make,operation:id(),command:{kind:'makeTask',...scope(next)}},check),{code:'brief_changed'});
  assert.equal(inspections,2);
  assert.equal(get(next).state,'blocked');
  assert(!get(next).task);
  assert.equal(tasks().length,1);
});


test('a selected Box session becomes a scheduled task and a transferable timer with fresh access at every open',async t=>{
  const {a,b,f,owner,space,request,run,scope,get,connection}=await setup(t,true);
  const pad=f.device('iPad');
  const job=request(),note=pad.write(space,'Check the readings.').note;
  assert.equal(await run(),'review');
  await b.reviewPlan({action:'prepareSession',owner,operation:id(),command:{kind:'review',choice:'keep',...scope(job)}});
  await pad.reviewPlan({action:'prepareSession',owner,operation:id(),command:{kind:'makeTask',note,...scope(job)}});
  const kept=get(job),entry=kept.task!,source=kept.plan!.source;
  const minutes=kept.minutes,title=kept.outcome;
  const value={kind:'task' as const,note,title,goal:title,start:{day:'2030-05-21',zone:'UTC',minute:900},
    priority:1,minutes,estimate:minutes,fixed:false,split:false,reminders:[],needs:[],private:false};
  const cmd={kind:'set' as const,id:entry,space,value,index:0,version:0,scope:'series' as const};
  const attach=(spot:typeof source)=>({action:'calendar' as const,...a.mutation(),command:{...cmd,existingTask:{title,note,source:spot}}});
  assert.throws(()=>a.send(attach({...source,start:source.start+1})),{code:'changed'});
  assert(!a.read().library?.calendar);
  const calendar=attach(source);
  const receipt=b.send(calendar).receipt;
  assert.deepEqual(b.send(calendar).receipt,receipt);
  assert.equal(a.read().library?.calendar?.[0].segments[0].value.due,undefined);
  const program:Program={entry,space,note,index:0,entryVersion:1,mode:'custom',goal:title,work:minutes,short:5,long:15,cycles:4};
  const timer={action:'focus' as const,owner,id:id()};
  const control=(version:number,command:FocusWrite['command']):FocusWrite=>({...timer,operation:id(),at:Date.now(),version,command});
  assert.throws(()=>a.send(control(0,{kind:'start',program})),{status:404});
  pad.send(control(0,{kind:'start',program}));
  pad.send(control(1,{kind:'offer',to:b.read().device}));
  b.send(control(2,{kind:'accept'}));
  f.restart();
  const focus=()=>pad.read().library!.focus!.find(x=>x.id===timer.id)!;
  assert.equal(focus().device,b.read().device);
  assert.equal(focus().limit,minutes*60_000);
  assert.deepEqual(focus().source,source);
  const open=()=>b.send({action:'passage',owner,space,source:focus().source!}).passage!;
  assert.equal(open().excerpt?.match,kept.plan?.quote);
  await a.box(space,{kind:'simulate',connection,scenario:'revoked'});
  await a.box(space,{kind:'refresh',connection});
  assert.equal(open().access,'none');
  assert(!open().excerpt&&!get(job).plan);
  assert(!JSON.stringify(focus()).includes(kept.plan!.quote));
  b.send(control(3,{kind:'finish',progress:'Checked field count',next:'Confirm access'}));
  assert.equal(focus().phase,'finished');
  assert.equal(a.read().spaces.find(s=>s.id===space)!.organization!.tasks.find(t=>t.id===entry)!.done,false);
});


test('an explicitly selected all-day suggestion keeps its original zone, job and passage through save and replay',async t=>{
  const {a,b,f,other,owner,space,request,run,get,send,scope,schedule}=await setup(t);
  const job=request();
  assert.equal(await run(),'review');
  send({kind:'review',choice:'keep',...scope(job)});
  send({kind:'makeTask',...scope(job)});
  const kept=get(job),task=kept.task!,source=kept.plan!.source;
  assert.equal(schedule().deadlineChoice,true);
  const due={day:'2037-03-18',zone:kept.zone};
  const existingTask={title:kept.outcome,source,suggestion:scope(job)};
  const value={kind:'task' as const,title:kept.outcome,goal:kept.outcome,start:{day:'2037-03-15',zone:'America/New_York',minute:600},
    priority:1,minutes:35,estimate:35,fixed:false,split:false,reminders:[],needs:[],private:false,due};
  const command={kind:'set' as const,id:task,space,value,index:0,scope:'series' as const,version:0,existingTask};
  const req=(c:CalendarWrite['command']):CalendarWrite=>({action:'calendar',operation:id(),owner,command:c});
  await assert.rejects(other.reviewPlan(req(command)),{status:404});
  await assert.rejects(b.reviewPlan(req({...command,id:id()})),{code:'changed'});
  await assert.rejects(b.reviewPlan(req({...command,existingTask:{...existingTask,source:{...source,revision:'22'}}})),{code:'changed'});
  for(const wrong of [{...due,day:'2037-03-19'},{...due,minute:45},{...due,zone:'UTC'},undefined]) {
    await assert.rejects(b.reviewPlan(req({...command,value:{...value,due:wrong}})),{code:'changed'});
  }
  assert.equal(b.read().library?.calendar,undefined);
  assert.equal(b.read().spaces.find(s=>s.id===space)!.organization!.tasks[0].due,undefined);
  const write=req(command);
  const receipt=(await b.reviewPlan(write)).receipt;
  f.restart();
  assert.deepEqual((await a.reviewPlan(write)).receipt,receipt);
  const [record]=a.read().library!.calendar!;
  assert.equal(record.id,task);
  assert.deepEqual(record.segments[0].value.due,due);
  assert.equal(record.segments[0].value.start.zone,'America/New_York');
  assert.deepEqual(record.segments[0].value.reminders,[]);
  const saved=b.read().spaces.find(s=>s.id===space)!.organization!.tasks[0];
  assert.equal(saved.due,due.day);
  assert.equal(saved.done,false);
  assert.deepEqual(saved.source,source);
  assert.equal(a.read().library!.calendar!.length,1);
});

test('a reopened or revised brief invalidates an unsent suggested deadline without dropping its task',async t=>{
  const {a,b,owner,space,request,run,get,send,scope,upload}=await setup(t);
  const job=request();
  assert.equal(await run(),'review');
  send({kind:'review',choice:'keep',...scope(job)});
  send({kind:'makeTask',...scope(job)});
  const kept=get(job),title=kept.outcome;
  const req=():CalendarWrite=>({action:'calendar',operation:id(),owner,command:{kind:'set',id:kept.task!,space,
    index:0,scope:'series',version:0,existingTask:{title,source:kept.plan!.source,suggestion:scope(job)},
    value:{kind:'task',title,goal:title,start:{day:'2037-03-08',zone:'UTC',minute:540},due:{day:'2037-03-18',zone:kept.zone},
      priority:1,minutes:35,estimate:35,fixed:false,split:false,reminders:[],needs:[],private:false}}});
  const before=req();
  send({kind:'review',choice:'reopen',...scope(job)});
  await assert.rejects(b.reviewPlan(before),{code:'changed'});
  send({kind:'review',choice:'keep',...scope(job)});
  await assert.rejects(b.reviewPlan(before),{code:'changed'});
  const after=req();
  await upload('1','No deadline');
  await assert.rejects(b.reviewPlan(after),{code:'changed'});
  const task=a.read().spaces.find(s=>s.id===space)!.organization!.tasks[0];
  assert.equal(task.id,kept.task);
  assert.equal(task.due,undefined);
  assert(!b.read().library?.calendar);
});


test('a selected Box cell sends only the chosen text and maps a recovered result back to that row',async t=>{
  const {a,b,owner,space,twin,other,input,worker,get,run,ledger,retry,f,scope}=await setup(t,true);
  const {file,revision}=input(),start='West · '.length;
  const selection={file,revision,part:0,start,end:start+2};
  const request=(spot=selection,project=space):PreparationRequest=>({action:'prepareSession',owner,operation:id(),
    command:{...input(),space:project,outcome:'Confirm this result',selection:spot}});
  assert.throws(()=>a.send(request()),{status:404});
  assert.throws(()=>other.send(request()),{status:403});
  assert.throws(()=>b.send(request(selection,twin)),{status:404});
  for(const invalid of [{...selection,file:id()},{...selection,revision:'102'},{...selection,part:17},
    {...selection,start:-1},{...selection,end:1000},{...selection,end:start}])assert.throws(()=>b.send(request(invalid)));
  const call=request();
  const job=b.send(call).receipt!.preparation!;
  assert.equal(b.send(call).receipt?.preparation,job);
  const perform=worker.run;
  let reads=0;
  worker.run=async(...args)=>{
    const payload=args[2];
    if(++reads===1) {
      assert.deepEqual(payload.brief!.lines,['40']);
      assert.equal(payload.brief!.partial,true);
      for(const word of ['North','West','Yes','Responses.csv',file,owner,space])assert(!JSON.stringify(payload).includes(word));
    } else assert(!payload.brief);
    return perform(...args);
  };
  await assert.rejects(run(async c=>{
    const result=await ledger(c);
    if(c.action==='recordSession'){assert.equal(result,true);throw Error('lost checkpoint reply')}
    return result;
  }),/lost checkpoint reply/);
  f.restart();
  t.mock.timers.enable({apis:['Date'],now:Date.now()+90000});
  assert.equal(get(job).state,'blocked');
  retry(job);
  assert.equal(await run(),'review');
  assert.equal(reads,2);
  const result=get(job);
  assert.deepEqual(result.selection,selection);
  assert.deepEqual(result.plan?.source,selection);
  assert.equal(result.plan?.quote,'40');
  assert.equal(result.plan?.where,'Row 2');
  assert.match(result.plan?.caution??'',/selected passage/);
  assert(!result.plan?.deadline);
  await b.reviewPlan({action:'prepareSession',owner,operation:id(),command:{kind:'review',choice:'keep',...scope(job)}});
  await b.reviewPlan({action:'prepareSession',owner,operation:id(),command:{kind:'makeTask',...scope(job)}});
  assert.deepEqual(a.read().spaces.find(s=>s.id===space)!.organization!.tasks[0].source,selection);
});

test('a brief selection preserves UTF-16 positions, excludes adjoining text and cannot infer a deadline for the whole file',async t=>{
  const {a,b,owner,space,input,worker,get,run}=await setup(t);
  const {file,revision}=input();
  const command=input(),label='Final submission due 18 March 2037.',part=2;
  const selected=content.split('\n')[part],start=selected.indexOf(label);
  const scope={file,revision,part,start,end:start+label.length};
  const request=(from:number):PreparationRequest=>({action:'prepareSession',owner,operation:id(),command:{
    ...command,selection:{...scope,start:from}}});
  assert.throws(()=>b.send(request(1)),{code:'passage_unavailable'});
  const job=b.send(request(start)).receipt!.preparation!;
  const process=worker.run;
  worker.run=async(...args)=>{
    assert.deepEqual(args[2].brief?.lines,[label]);
    assert(!JSON.stringify(args[2]).includes('downstream'));
    return process(...args);
  };
  assert.equal(await run(),'review');
  assert.equal(get(job).plan?.deadline,undefined);
  assert.equal(get(job).plan?.quote,label);
  assert.deepEqual(get(job).plan?.source,scope);
  assert.equal(a.send({action:'passage',owner,space,source:scope}).passage?.excerpt?.match,label);
});

test('workspace Sprite requires the bound owner and device, preserves consent and commits a single cited result',async t=>{
  const f=fixture(t),pad=f.device('iPad'),phone=f.device('iPhone'),other=f.device('iPad','other-workspace');
  const {owner}=pad,space=pad.create(undefined,'Tributary'),file=id();
  const grant={owner,origin:'https://reading-test.sprites.app',binding:id(),until:Date.now()+90_000,ceilingCents:5};
  const overrides={CARRY_IDENTITY:'workos',CARRY_APP_ENV:'integration',CARRY_ORIGIN:grant.origin,
    CARRY_WORKSPACE_PREPARATION:JSON.stringify(grant)};
  for(const [key,value] of Object.entries(overrides)){
    const before=process.env[key];
    t.after(()=>{if(before===undefined)delete process.env[key];else process.env[key]=before;});
    process.env[key]=value;
  }
  const send=(command:PreparationRequest['command'])=>pad.send({action:'prepareSession',...pad.mutation(),command});
  const schedule=()=>phone.read().library!.schedule!;
  assert.throws(()=>allowWorkspacePreparations(f.db,other.owner));
  allowWorkspacePreparations(f.db,owner);
  assert.equal(schedule().enabled,false);
  assert.equal(schedule().mode,'workspace');
  assert.equal(other.read().library?.schedule,undefined);
  const bytes=Buffer.from(content);
  await pad.upload({action:'importSource',...pad.mutation(),space,file,name:'Brief.md',bytes:bytes.length,data:bytes.toString('base64')});
  const start=()=>({kind:'schedule' as const,space,file,revision:'1',policy:schedule().version,runAt:0,
    minutes:25,zone:'UTC',outcome:'Compare the silt readings'});
  assert.throws(()=>send(start()));
  send({kind:'permission',version:schedule().version,enabled:true});
  assert.throws(()=>send({...start(),followRevision:true}));
  const first=send(start()).receipt!.preparation!;
  assert.equal(await dispatchWorkspaceSession(f.db,other.owner,first),'disabled');
  const results=await Promise.all([dispatchWorkspaceSession(f.db,owner,first),dispatchWorkspaceSession(f.db,owner,first)]);
  assert.deepEqual(results.sort(),['idle','review']);
  const plan=schedule().jobs[0];
  assert.equal(plan.attempts.length,1);
  assert.equal(plan.plan?.source.file,file);
  assert.equal(plan.plan?.deadline,'2037-03-18');
  assert.equal(plan.task,undefined);
  assert.equal(f.db.one('SELECT 1 FROM workers WHERE owner=?',owner),undefined);
  const second=send(start()).receipt!.preparation!;
  process.env.CARRY_WORKSPACE_PREPARATION=JSON.stringify({...grant,binding:id()});
  assert.equal(await dispatchWorkspaceSession(f.db,owner,second),'idle');
  assert.equal(schedule().jobs[0].state,'cancelled');
  assert.equal(schedule().jobs[0].attempts.length,0);
  process.env.CARRY_WORKSPACE_PREPARATION=overrides.CARRY_WORKSPACE_PREPARATION;
  const last=send(start()).receipt!.preparation!;
  f.db.run("DELETE FROM devices WHERE owner=? AND label='iPad'",owner);
  assert.equal(await dispatchWorkspaceSession(f.db,owner,last),'idle');
  assert.equal(schedule().jobs[0].state,'cancelled');
  assert.equal(schedule().jobs[1].state,'cancelled');
  assert.equal(schedule().jobs[2].state,'review');
});

test('a resumed workspace notices elapsed wall time without a client, restart or early dispatch',async t=>{
  const f=fixture(t),pad=f.device('iPad'),{owner}=pad,space=pad.create(undefined,'Fieldwork'),file=id();
  const grant={owner,origin:'https://reading-test.sprites.app',binding:id(),until:Date.now()+3_600_000,ceilingCents:5};
  const config={CARRY_IDENTITY:'workos',CARRY_APP_ENV:'integration',CARRY_ORIGIN:grant.origin,
    CARRY_WORKSPACE_PREPARATION:JSON.stringify(grant)};
  for(const [key,value] of Object.entries(config)){
    const before=process.env[key];
    t.after(()=>{if(before===undefined)delete process.env[key];else process.env[key]=before;});
    process.env[key]=value;
  }
  allowWorkspacePreparations(f.db,owner);
  const send=(command:PreparationRequest['command'])=>pad.send({action:'prepareSession',...pad.mutation(),command});
  const policy=()=>pad.read().library!.schedule!.version;
  send({kind:'permission',version:policy(),enabled:true});
  const bytes=Buffer.from(content);
  await pad.upload({action:'importSource',...pad.mutation(),space,file,name:'Brief.md',bytes:bytes.length,data:bytes.toString('base64')});
  // Elapsed JS timer time pauses with the VM. Wall time advances while
  // asleep. No client access occurs after the request is armed.
  let now=Date.now();
  t.mock.method(Date,'now',()=>now);
  t.mock.timers.enable({apis:['setTimeout']});
  const runAt=now+600_000;
  const key=send({kind:'schedule',space,file,revision:'1',policy:policy(),runAt,minutes:25,
    zone:'UTC',outcome:'Check the revised due date'}).receipt!.preparation!;
  const read=()=>JSON.parse(f.db.one<{detail:string}>('SELECT detail FROM preparations WHERE owner=? AND id=?',owner,key)!.detail);
  armWorkspaceSession(f.db,owner);
  now+=15_000;
  t.mock.timers.tick(15_000);
  assert.equal(read().state,'waiting');
  assert.equal(read().attempts.length,0);
  now=runAt+1_000;
  t.mock.timers.tick(15_000);
  await new Promise<void>(done=>setImmediate(done));
  const completed=read();
  assert.equal(completed.state,'review');
  assert.equal(completed.attempts.length,1);
  assert(completed.attempts[0].started>=runAt);
  assert.equal(completed.plan.source.file,file);
  t.mock.timers.tick(600_000);
  await new Promise<void>(done=>setImmediate(done));
  assert.equal(read().attempts.length,1);
});

test('cold workspace restart restores due plans once and keeps cancelled or unbound requests inert',async t=>{
  const f=fixture(t),pad=f.device('iPad'),phone=f.device('iPhone'),other=f.device('iPhone','different-workspace');
  const {owner}=pad,space=pad.create(undefined,'Fieldwork'),file=id();
  const grant={owner,origin:'https://reading-test.sprites.app',binding:id(),until:Date.now()+90_000,ceilingCents:5};
  const config={CARRY_IDENTITY:'workos',CARRY_APP_ENV:'integration',CARRY_ORIGIN:grant.origin,
    CARRY_WORKSPACE_PREPARATION:JSON.stringify(grant)};
  for(const [key,value] of Object.entries(config)){
    const before=process.env[key];
    t.after(()=>{if(before===undefined)delete process.env[key];else process.env[key]=before;});
    process.env[key]=value;
  }
  const send=(command:PreparationRequest['command'])=>pad.send({action:'prepareSession',...pad.mutation(),command});
  const schedule=()=>phone.read().library!.schedule!;
  const job=(key:string)=>schedule().jobs.find(v=>v.id===key)!;
  allowWorkspacePreparations(f.db,owner);
  send({kind:'permission',version:schedule().version,enabled:true});
  const bytes=Buffer.from(content);
  await pad.upload({action:'importSource',...pad.mutation(),space,file,name:'Brief.md',bytes:bytes.length,data:bytes.toString('base64')});
  const start=(outcome:string)=>send({kind:'schedule',space,file,revision:'1',policy:schedule().version,runAt:0,
    minutes:25,zone:'UTC',outcome}).receipt!.preparation!;
  const first=start('Compare both samples'),second=start('Check the deadline'),cancelled=start('Old request');
  send({kind:'cancel',job:cancelled,version:job(cancelled).version});
  f.restart();
  armWorkspaceSession(f.db,other.owner);
  process.env.CARRY_WORKSPACE_PREPARATION=JSON.stringify({...grant,binding:id()});
  restoreWorkspaceSessions(f.db);
  process.env.CARRY_WORKSPACE_PREPARATION=config.CARRY_WORKSPACE_PREPARATION;
  await new Promise(done=>setTimeout(done,20));
  assert.equal(job(first).attempts.length,0);
  restoreWorkspaceSessions(f.db);
  armWorkspaceSession(f.db,owner);
  await new Promise(done=>setTimeout(done,100));
  for(const key of [first,second]) {
    const restored=job(key);
    assert.equal(restored.state,'review');
    assert.equal(restored.attempts.length,1);
    assert.equal(restored.plan?.source.file,file);
    assert.equal(restored.task,undefined);
  }
  assert.equal(job(cancelled).state,'cancelled');
  assert.deepEqual(job(cancelled).attempts,[]);
  // Start a new server process with just the integration database and
  // grant. No sync request or operator dispatch should be necessary.
  const next=start('Read the next assignment');
  const path=f.db.db.location();
  assert.ok(path);
  execFileSync(process.execPath,['--input-type=module','-e',`
    import {register} from './instrumentation.ts';
    import {Database} from './lib/carry/database.ts';
    import assert from 'node:assert/strict';
    const db=new Database();
    const state=()=>db.one('SELECT state FROM preparations WHERE id=?',process.env.TEST_JOB).state;
    for(const flag of ['CARRY_PREVIEW','NEXT_PHASE']) {
      process.env[flag]=flag==='CARRY_PREVIEW'?'1':'phase-production-build';
      await register();
      await new Promise(done=>setTimeout(done,20));
      assert.equal(state(),'waiting');
      delete process.env[flag];
    }
    await register();
    await register();
    const timeout=Date.now()+3000;
    while(state()!=='review'&&Date.now()<timeout)await new Promise(done=>setTimeout(done,10));
    assert.equal(state(),'review');
    db.close();
  `],{env:{...config,NODE_ENV:'test',CARRY_ACCOUNTS_DB:path,NEXT_RUNTIME:'nodejs',TEST_JOB:next},timeout:15000});
  assert.equal(job(next).attempts.length,1);
  assert.equal(job(next).plan?.source.file,file);
  assert.equal(job(cancelled).attempts.length,0);
});
