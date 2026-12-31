import { test } from 'node:test';
import assert from 'node:assert/strict';
import { randomUUID as id } from 'node:crypto';
import { execFileSync, spawn } from 'node:child_process';
import { once } from 'node:events';
import { setTimeout as delay } from 'node:timers/promises';
import { mkdtempSync, readFileSync, readdirSync, rmSync } from 'node:fs';
import { join } from 'node:path';
import { tmpdir } from 'node:os';
import { dispatchCount } from '../scripts/dispatch-count.ts';
import { privateCounter, simulatedCounter } from '../scripts/count-process.ts';
import { runLedger, type Ledger } from '../scripts/worker-ledger.ts';
import { Database } from '../lib/carry/database.ts';
import { workOSLogin } from '../lib/carry/identity.ts';
import { execute } from '../lib/carry/workspace.ts';
import { request, type CheckMode, type Write } from '../lib/carry/contract.ts';
import { grantChecks, withdrawChecks, claimText, finishText } from '../lib/carry/text-dispatch.ts';
import { reserveWorker, reportWorker, retireWorker, confirmRemoval, checkpoint } from '../lib/carry/personal-worker.ts';

const limits=()=>({slots:2,perWorkerCents:5,totalCents:10,until:Date.now()+600000});
const result={words:3,characters:14};
function account(db:Database,mode:CheckMode='simulation',text='Blue lake fog.') {
  const token=workOSLogin(db,{subject:id(),name:'Lake',providerSession:id()},'Web');
  const data=()=>execute(db,'workos',token,{action:'read'}).reply.data!;
  const {owner}=data();
  const write:Write={action:'save',owner,operation:id(),base:0,block:id(),note:id(),space:id(),
    spaceTitle:'Inland',title:'Reeds',text};
  const save=(text:string)=>execute(db,'workos',token,{...write,operation:id(),text,base:1,spaceTitle:undefined});
  execute(db,'workos',token,write);
  const count={action:'countText' as const,mode,owner,note:write.note,base:1,operation:id()};
  const queue=()=>execute(db,'workos',token,count).reply;
  const budget=limits();
  const grant=()=>grantChecks(db,owner,mode,budget.until);
  const provision=()=>{
    const {request}=reserveWorker(db,owner,budget,mode);
    assert(request);
    assert.equal(reportWorker(db,owner,budget,request,'ready'),'ready');
    return {owner,mode,name:request.name,binding:request.binding,until:budget.until};
  };
  const start=()=>{grant();queue();return provision();};
  return {owner,mode,token,data,write,save,count,queue,grant,start,provision,budget};
}

test('grant, identity, consent to the right provider and a saved revision are all required',t=>{
  const db=new Database(':memory:');t.after(()=>db.close());
  const a=account(db),b=account(db);
  assert.equal(a.data().worker.checks,undefined);
  assert.throws(a.queue,{code:'check_disabled'});
  assert(!request.safeParse({...a.count,text:'unsaved'}).success);
  assert(!request.safeParse({...a.count,worker:'other'}).success);
  a.grant();
  assert.equal(reserveWorker(db,a.owner,a.budget,a.mode).status,'idle');
  assert.throws(()=>execute(db,'workos',b.token,a.count),{code:'wrong_owner'});
  assert.throws(()=>execute(db,'workos',a.token,{...a.count,note:b.write.note}),{code:'unavailable'});
  assert.throws(()=>execute(db,'workos',a.token,{...a.count,mode:'private'}),{code:'check_disabled'});
  assert.throws(()=>execute(db,'workos',a.token,{...a.count,base:2}),{code:'unavailable'});
  assert.equal(a.data().worker.jobs,undefined);
  const first=a.queue(),again=a.queue();
  assert.deepEqual(first.receipt,again.receipt);
  assert.equal(first.data!.cursor,again.data!.cursor);
  assert.throws(()=>execute(db,'workos',a.token,{...a.count,operation:id()}),{code:'check_exists'});
  assert.equal(a.data().worker.jobs!.length,1);
  assert.equal(b.data().worker.jobs,undefined);
  assert.equal(reserveWorker(db,a.owner,a.budget,'private').status,'idle');
  assert(!db.one('SELECT 1 FROM worker_allocations'));
});

test('two simultaneous assignments with identical names keep inputs, tickets and results isolated',t=>{
  const db=new Database(':memory:');t.after(()=>db.close());
  const a=account(db),b=account(db,'simulation','Five reeds.');
  const sa=a.start(),sb=b.start();
  assert.notEqual(sa.binding,sb.binding);
  assert.notEqual(sa.name,sb.name);
  const one=claimText(db,sa)!,two=claimText(db,sb)!;
  assert.equal(one.text,'Blue lake fog.');
  assert.equal(two.text,'Five reeds.');
  assert.notEqual(one.ticket,two.ticket);
  assert.equal(claimText(db,sa),undefined);
  assert.equal(claimText(db,{...sa,owner:b.owner}),undefined);
  assert.equal(claimText(db,{...sa,name:sb.name}),undefined);
  assert.equal(reserveWorker(db,a.owner,a.budget,a.mode).status,'idle');
  assert.equal(a.data().worker.jobs![0].running,true);
  assert.throws(()=>checkpoint(db,a.owner,sa.binding,a.count.operation,'fake',true),{code:'changed'});
  assert.throws(()=>finishText(db,sa,one,{words:40000,characters:2}),{code:'changed'});
  assert(!finishText(db,sb,one,result));
  assert(!finishText(db,{...sa,binding:sb.binding},one,result));
  assert(finishText(db,sa,one,result));
  assert(!finishText(db,sa,one,result));
  assert.equal(b.data().worker.jobs![0].state,'waiting');
  assert(finishText(db,sb,two,{words:2,characters:11}));
  assert.deepEqual(a.data().worker.jobs![0].result,result);
  assert.equal(b.data().worker.jobs![0].result?.words,2);
  assert.equal(a.data().notes[0].revision,1);
  const visible=JSON.stringify(a.data().worker);
  for(const secret of [sa.name,sa.binding,a.write.text,two.text,one.ticket,one.lease,'count_v1']) assert(!visible.includes(secret));
});

test('edits, removal, withdrawal, cancellation, sign-out and expiry discard in-flight results',t=>{
  const db=new Database(':memory:');t.after(()=>db.close());
  for(const cause of ['edit','remove','withdraw','cancel','signout','expiry']) {
    const a=account(db),scope=a.start(),work=claimText(db,scope)!;
    switch(cause) {
      case 'edit':a.save('Reeds by the shore.');break;
      case 'remove':execute(db,'workos',a.token,{action:'remove',operation:id(),owner:a.owner,note:a.write.note,base:1});break;
      case 'withdraw':withdrawChecks(db,a.owner);break;
      case 'cancel':{
        const cmd={action:'cancelCount' as const,operation:id(),owner:a.owner,job:a.count.operation};
        const first=execute(db,'workos',a.token,cmd).reply;
        assert.deepEqual(execute(db,'workos',a.token,cmd).reply.receipt,first.receipt);
        break;
      }
      case 'signout':execute(db,'workos',a.token,{action:'signOut'});break;
      case 'expiry':db.run('UPDATE text_grants SET expires=? WHERE owner=?',Date.now()-1,a.owner);break;
    }
    assert.equal(finishText(db,scope,work,result),false,cause);
    assert.equal(db.one<{state:string}>('SELECT state FROM worker_jobs WHERE owner=?',a.owner)!.state,'cancelled',cause);
    assert.equal(claimText(db,scope),undefined);
    confirmRemoval(db,a.owner,retireWorker(db,a.owner));
    db.run('UPDATE worker_allocations SET through_ms=0 WHERE owner=?',a.owner);
  }
});

test('a lost response reuses the ticket, expires the lease and excludes retired assignments',t=>{
  const db=new Database(':memory:');t.after(()=>db.close());
  const a=account(db),scope=a.start(),one=claimText(db,scope)!;
  t.mock.timers.enable({apis:['Date'],now:one.until+1});
  const retry=claimText(db,scope)!;
  assert.equal(one.ticket,retry.ticket);
  assert.notEqual(one.lease,retry.lease);
  assert(!finishText(db,scope,one,result));
  assert(finishText(db,scope,retry));
  assert.equal(a.data().worker.status,'unavailable');
  const original=claimText(db,a.provision())!;
  confirmRemoval(db,a.owner,retireWorker(db,a.owner,true));
  assert(!finishText(db,scope,original,result));
  const next=a.provision(),resumed=claimText(db,next)!;
  assert.notEqual(scope.binding,next.binding);
  assert.equal(resumed.ticket,one.ticket);
  assert(finishText(db,next,resumed,result));
  assert.deepEqual(a.data().worker.jobs![0].result,result);
});

test('an isolated process counts Unicode graphemes and only retains a ticket and counts after a lost reply',async t=>{
  const folder=mkdtempSync(join(tmpdir(),'carry-counts-'));
  const file=join(folder,'accounts.sqlite');
  const db=new Database(file);
  t.after(()=>{db.close();rmSync(folder,{recursive:true});});
  const a=account(db,'simulation','Blue cafe\u0301 🌊');
  const ledger:Ledger=async command=>JSON.parse(execFileSync(process.execPath,['--no-warnings',
    'scripts/worker-ledger.ts','--stdin'],{env:{NODE_ENV:'test',CARRY_ACCOUNTS_DB:file},input:JSON.stringify(command),
    stdio:['pipe','pipe','pipe'],encoding:'utf8'}));
  await ledger({action:'grant',owner:a.owner,mode:'simulation',expires:a.budget.until});
  const worker=simulatedCounter(folder);
  assert.equal(await dispatchCount(ledger,a.owner,a.budget,worker),'idle');
  a.queue();
  let calls=0;
  const lost={...worker,run:async (...args:Parameters<typeof worker.run>)=>{
    const payload=args[2];
    assert.deepEqual(Object.keys(payload).sort(),['text','ticket','until']);
    const reply=await worker.run(...args);
    if(!calls++) throw new Error('Interrupted.');
    return reply;
  }};
  assert.equal(await dispatchCount(ledger,a.owner,a.budget,lost),'unavailable');
  assert.equal(a.data().worker.jobs![0].running,undefined);
  assert.equal(await dispatchCount(ledger,a.owner,a.budget,lost),'done');
  assert.equal(await dispatchCount(ledger,a.owner,a.budget,lost),'idle');
  const counts={words:2,characters:11};
  assert.deepEqual(a.data().worker.jobs![0].result,counts);
  const homes=readdirSync(folder).filter(name=>name.startsWith('carry-'));
  assert.equal(homes.length,1);
  const root=join(folder,homes[0],'.carry-counts');
  const files=readdirSync(root);
  assert.equal(files.length,1);
  const ticket=files[0].slice(0,-5);
  assert.deepEqual(JSON.parse(readFileSync(join(root,files[0]),'utf8')),{ticket,...counts});
  assert.equal(calls,2);
});

test('the dispatcher refuses an unsolicited result, an incorrect ticket and an invalid lease',async t=>{
  const db=new Database(':memory:');t.after(()=>db.close());
  const a=account(db),b=account(db);
  a.grant();b.grant();a.queue();b.queue();
  const ledger:Ledger=async input=>runLedger(db,input);
  const make=(payload:Record<string,unknown>)=>({
    mode:'simulation' as const,prepare:async ()=>'ready' as const,
    run:async()=>payload,
  });
  for(const payload of [{ticket:id(),...result},{ticket:id(),words:3,characters:14,extra:'private'}]) {
    assert.equal(await dispatchCount(ledger,a.owner,a.budget,make(payload)),'unavailable');
    assert.equal(a.data().worker.jobs![0].state,'waiting');
  }
  const cap={...a.budget,slots:1};
  assert.equal(await dispatchCount(ledger,b.owner,cap,make({})),'capacity');
  assert.equal(b.data().worker.status,'capacity');
  const staleWorker={...make({}),run:async()=>{a.save('New revision');return {ticket:id(),...result};}};
  assert.equal(await dispatchCount(ledger,a.owner,cap,staleWorker),'unavailable');
  assert.equal(a.data().worker.jobs![0].state,'cancelled');
  assert.equal(b.data().worker.jobs![0].result,undefined);
  assert.throws(()=>runLedger(db,{action:'grant',owner:b.owner,mode:'private',expires:a.budget.until}));
  assert.throws(()=>runLedger(db,{action:'reserve',owner:b.owner,mode:'simulation',limits:cap,lease:id()}));
});

test('private checks require the verified owner binding, persistent disk and administrator-only access',async()=>{
  const scope={name:'carry-'+'c'.repeat(22),binding:id()};
  const ok={name:scope.name,external_group_id:scope.binding,organization:'lab',backend:'sprites_2',
    status:'running',spend_limit:{amount_cents:5,reached:false},url_settings:{auth:'sprite',private_access:'admins'},
    config:{ephemeral_disk:false}};
  const worker=(fields:object)=>privateCounter('lab','lab',async(method,path)=>{
    assert.equal(method,'GET');assert.equal(path,'/'+scope.name);
    return Response.json({...ok,...fields});
  },Date.now()+30000);
  assert.equal(await worker({}).prepare(scope,5),'ready');
  for(const invalid of [{external_group_id:id()},{config:{}},{url_settings:{auth:'sprite'}},
    {url_settings:{auth:'sprite',private_access:'org_users'}},{config:{ephemeral_disk:true}},{spend_limit:{amount_cents:8}}]) {
    assert.equal(await worker(invalid).prepare(scope,5),'unavailable');
  }
});

test('the operator command processes only an enabled account and cannot change a simulation into a live dispatch',t=>{
  const folder=mkdtempSync(join(tmpdir(),'carry-counter-'));
  const file=join(folder,'accounts.sqlite'),db=new Database(file);
  t.after(()=>{db.close();rmSync(folder,{recursive:true});});
  const a=account(db);
  const run=(action:string)=>execFileSync(process.execPath,['--no-warnings','scripts/text-worker.ts',action],{
    env:{NODE_ENV:'test',CARRY_ACCOUNTS_DB:file,CARRY_WORKER_OWNER:a.owner,CARRY_CHECK_MODE:'simulation',
      CARRY_SPRITE_LIMIT:'1',CARRY_SPRITE_CENTS:'5',CARRY_SPRITE_TOTAL_CENTS:'5',CARRY_SPRITE_WINDOW_END:new Date(a.budget.until).toISOString()},
    stdio:['pipe','pipe','pipe'],encoding:'utf8',
  });
  assert.match(run('--grant'),/No job requested/);
  assert.equal(a.data().worker.checks,'simulation');
  assert.match(run('--dispatch'),/idle/);
  a.queue();
  assert.match(run('--dispatch'),/done/);
  assert.deepEqual(a.data().worker.jobs![0].result,result);
  assert.match(run('--withdraw'),/Access withdrawn/);
  assert.equal(a.data().worker.checks,undefined);
  assert.throws(()=>grantChecks(db,a.owner,'private',a.budget.until));
});

test('delayed, split pipes carry complete commands and preserve multibyte text through the private process',async t=>{
  const folder=mkdtempSync(join(tmpdir(),'carry-stdin-'));
  const file=join(folder,'accounts.sqlite'),db=new Database(file);
  t.after(()=>{db.close();rmSync(folder,{recursive:true});});
  const a=account(db);
  async function split(args:string[],command:object) {
    const proc=spawn(process.execPath,['--no-warnings',...args],{
      env:{NODE_ENV:'test',HOME:folder,CARRY_ACCOUNTS_DB:file},stdio:['pipe','pipe','pipe']});
    let output='';
    proc.stdout.on('data',chunk=>output+=chunk);
    proc.stdin.on('error',()=>{});
    const ended=once(proc,'close');
    // A synchronous stdin read on a nonblocking pipe could throw EAGAIN.
    await delay(350);
    const input=Buffer.from(JSON.stringify(command));
    const split=input.includes('🌿')?input.indexOf('🌿')+2:20;
    proc.stdin.write(input.subarray(0,split));
    await delay(35);
    proc.stdin.end(input.subarray(split));
    assert.equal((await ended)[0],0);
    return JSON.parse(output);
  }
  assert.equal(await split(['scripts/worker-ledger.ts','--stdin'],
    {action:'grant',owner:a.owner,mode:a.mode,expires:a.budget.until}),true);
  const ticket=id();
  assert.deepEqual(await split(['scripts/count-text.mjs'],{ticket,text:'Reeds 🌿',until:a.budget.until}),
    {ticket,words:1,characters:7});
});

test('renewal after revocation or expiry requires a new request, and retirement is final',t=>{
  const db=new Database(':memory:');t.after(()=>db.close());
  const a=account(db),scope=a.start();
  const first=claimText(db,scope)!;
  withdrawChecks(db,a.owner);
  a.grant();
  assert.equal(a.data().worker.jobs![0].state,'cancelled');
  assert(!finishText(db,scope,first,result));
  assert.equal(reserveWorker(db,a.owner,a.budget,a.mode).status,'idle');
  execute(db,'workos',a.token,{...a.count,operation:id()});
  db.run('UPDATE text_grants SET expires=? WHERE owner=?',Date.now()-1,a.owner);
  assert.equal(a.data().worker.checks,undefined);
  a.grant();
  assert.equal(a.data().worker.checks,a.mode);
  assert.equal(a.data().worker.jobs![0].state,'cancelled');
  retireWorker(db,a.owner);
  assert.throws(a.grant,{code:'changed'});
});

