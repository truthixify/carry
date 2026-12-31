import {test} from 'node:test';
import {strict as assert} from 'node:assert';
import {chmodSync,mkdtempSync,realpathSync,rmSync,symlinkSync,writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {once} from 'node:events';
import {createServer} from 'node:http';
import {registerHooks} from 'node:module';
import {DatabaseSync} from 'node:sqlite';
import {randomBytes,randomUUID as id} from 'node:crypto';
import {NextRequest} from 'next/server.js';
import {accounts} from '../lib/carry/database.ts';
import {type Reply,request} from '../lib/carry/contract.ts';
import {initializeMetrics,metricsReport,openMetrics,recordSample,requestGroup,serviceStatus} from '../lib/carry/health.ts';
import {inspectStore,inspectFiles} from '../scripts/service-health.ts';
import {fixture} from './workspace-fixture.ts';

test('bounded aggregate counts exclude status probes, refused requests and unknown private labels from availability',()=>{
  const db=new DatabaseSync(':memory:');
  try{
    initializeMetrics(db);
    const now=Date.UTC(2026,11,29,8,0);
    assert.equal(metricsReport(db,15,now).success,null);
    assert.equal(requestGroup('personal folder name'),'other');
    recordSample(db,'save',500,2001,now-32*86400_000);
    recordSample(db,'status',200,10,now);
    recordSample(db,'sync',401,3,now);
    recordSample(db,'save',200,13,now);
    recordSample(db,'save',507,2111,now);
    recordSample(db,'save',409,9,now);
    recordSample(db,'wait',200,20_000,now);
    recordSample(db,'save',200,10,now-15*60_000);
    const report=metricsReport(db,15,now);
    assert.equal(report.success,2/3);
    assert.deepEqual(report.byGroup.find(g=>g.group==='save'),
      {group:'save',ok:1,refused:1,failed:1,overTwoSeconds:1,meanMs:711,maxMs:2111});
    assert.equal(metricsReport(db,30*1440,now).ok,3);
    assert.equal(db.prepare('SELECT min(bucket) oldest FROM samples').get()?.oldest,now/60000-15);
    assert.throws(()=>metricsReport(db,32*1440,now));
    assert.throws(()=>initializeMetrics(db));
  }finally{db.close()}
});

test('diagnostics count overdue sessions and alerts without returning user content, names or bindings',t=>{
  const f=fixture(t),phone=f.device('iPhone'),space=phone.create(),owner=phone.owner,now=Date.now();
  const sensitive='Private project note text';
  phone.write(space,sensitive);
  f.db.run('INSERT INTO preparations VALUES(?,?,?,?,?,?)',owner,space,id(),'waiting',now-40000,JSON.stringify({title:sensitive}));
  f.db.run('INSERT INTO preparations VALUES(?,?,?,?,?,?)',owner,space,id(),'running',now-5000,JSON.stringify({attempts:[{started:now-4000}]}));
  f.db.run('INSERT INTO support_requests VALUES(?,?,?,?,?,?,?)',id(),id(),now-100,now+8000,'Access',sensitive,null);
  const d=phone.read().device;
  for(const state of ['rejected','retry','sending'])f.db.run('INSERT INTO apple_submissions VALUES(?,?,?,?,?,?,?,?,?)',
    d,id(),id(),id(),state,1,now-350000,0,now+1000);
  const report=inspectStore(f.db.db,now);
  assert.deepEqual(report.sessions,{due:1,lateMs:40000,running:1,runningMs:4000,textChecks:0});
  assert.deepEqual(report.alerts,{rejected:1,retry:1,uncertain:1});
  assert.equal(report.requests.unanswered,1);
  assert.equal(report.requests.waitingMs,100);
  assert.equal(report.recovery.state,'unverified');
  assert.equal(serviceStatus(f.db,false,now).state,'maintenance');
  for(const secret of [d,space,owner,sensitive])assert(!JSON.stringify(report).includes(secret));
  const status=serviceStatus(f.db,true,now);
  assert.deepEqual(Object.keys(status).sort(),['at','paused','state']);
  assert(!request.safeParse({action:'serviceStatus',owner}).success);
});

test('privately initialized metrics cannot follow a link or write to an unrelated store',t=>{
  const dir=realpathSync(mkdtempSync(join(tmpdir(),'carry-health-')));
  t.after(()=>rmSync(dir,{force:true,recursive:true}));
  const path=join(dir,'counts.sqlite'),link=join(dir,'elsewhere');
  assert.throws(()=>openMetrics(path));
  writeFileSync(path,'',{mode:0o600,flag:'wx'});
  assert.throws(()=>openMetrics(path));
  const db=new DatabaseSync(path);initializeMetrics(db);db.close();
  openMetrics(path).close();
  symlinkSync(path,link);
  assert.throws(()=>openMetrics(link));
  chmodSync(path,0o644);
  assert.throws(()=>openMetrics(path));
});

test('a real loopback outage and a read-only write path recover the same accepted revisions and one retry',async t=>{
  const dir=realpathSync(mkdtempSync(join(tmpdir(),'carry-rehearsal-')));
  const previous={...process.env};
  const file=join(dir,'counts.sqlite');
  writeFileSync(file,'',{mode:0o600,flag:'wx'});
  const db=new DatabaseSync(file);initializeMetrics(db);db.close();
  Object.assign(process.env,{CARRY_METRICS_DB:file,CARRY_APP_ENV:'test',CARRY_IDENTITY:'development',CARRY_ORIGIN:'',
    CARRY_PREVIEW:'0',CARRY_DB:':memory:',CARRY_ACCOUNTS_DB:join(dir,'accounts.sqlite'),WORKOS_API_KEY:'',WORKOS_CLIENT_ID:''});
  for(const key of ['CARRY_RECOVERY_LOG','CARRY_RECOVERY_KEY_FILE','CARRY_REMOTE_WORK','CARRY_REMOTE_UNTIL','CARRY_PAUSED_FEATURES',
    'CARRY_CONNECTED_REQUESTS_PER_DAY','CARRY_SNAPSHOT_COPY','CARRY_RESTORE_RECORD'])delete process.env[key];
  const hooks=registerHooks({resolve(specifier,context,next){
    if(specifier==='next/server')return next('next/server.js',context);
    if(specifier.startsWith('../../../lib/carry/')&&!specifier.endsWith('.ts'))return next(specifier+'.ts',context);
    return next(specifier,context);
  }});
  const {POST}=await import('../app/api/carry/route.ts');
  const server=createServer(async(req,res)=>{
    try{
      const body:Buffer[]=[];
      for await(const chunk of req)body.push(chunk);
      const headers=new Headers();
      for(const [key,value] of Object.entries(req.headers))if(typeof value==='string')headers.set(key,value);
      const result=await POST(new NextRequest('http://'+req.headers.host+'/api/carry',{method:'POST',headers,body:Buffer.concat(body)}));
      res.writeHead(result.status,{'content-type':'application/json'}).end(Buffer.from(await result.arrayBuffer()));
    }catch{res.writeHead(500).end()}
  });
  t.after(()=>{
    server.closeAllConnections();server.close();hooks.deregister();accounts().close();
    for(const key of Object.keys(process.env))if(previous[key]===undefined)delete process.env[key];
    Object.assign(process.env,previous);
    rmSync(dir,{recursive:true,force:true});
  });
  server.listen(0,'127.0.0.1');await once(server,'listening');
  const address=server.address();assert(address&&typeof address==='object');
  const url='http://127.0.0.1:'+address.port+'/api/carry';
  const post=async(body:object,token?:string,expected=200)=>{
    const result=await fetch(url,{method:'POST',redirect:'error',headers:{
      'content-type':'application/json','x-carry':'v1','x-carry-client':'native',connection:'close',...(token&&{authorization:'Bearer '+token})},
      body:JSON.stringify(body),signal:AbortSignal.timeout(5000)});
    assert.equal(result.status,expected);
    return await result.json() as Reply;
  };
  const check=async()=>(await post({action:'serviceStatus'})).serviceStatus!;
  assert.equal((await check()).state,'reachable');
  const handle='river-'+randomBytes(5).toString('hex'),password=randomBytes(16).toString('hex');
  const login=await post({action:'register',label:'iPhone',handle,password});
  assert(login.token&&login.data);
  const token=login.token,owner=login.data.owner,space=id(),note=id();
  await post({action:'space',owner,space,operation:id(),title:'River exercise'},token);
  const value={action:'save',owner,space,operation:id(),note,base:0,title:'On device',block:id(),text:'Invented reading'};
  const first=await post(value,token);
  assert(first.receipt);
  const start=Date.now();
  const stopped=once(server,'close');server.close();await stopped;
  await assert.rejects(check(),TypeError);
  const detected=Date.now();
  process.env.CARRY_PAUSED_FEATURES='worker';
  server.listen(address.port,'127.0.0.1');await once(server,'listening');
  assert.deepEqual((await check()).paused,['worker']);
  const pending={...value,base:1,operation:id(),text:'Still on the device'};
  const store=accounts();
  store.db.exec('PRAGMA query_only=ON');
  try{await post(pending,token,503)}finally{store.db.exec('PRAGMA query_only=OFF')}
  const alarm=inspectFiles();
  assert.equal(alarm.counts?.recent.byGroup.find(v=>v.group==='save')?.failed,1);
  assert.equal(store.one<{n:number}>('SELECT count(*) n FROM operations')?.n,2);
  const acknowledged=Date.now();
  const previousData=(await post({action:'read'},token)).data;
  assert.equal(previousData?.notes[0].revision,1);
  assert.equal(previousData?.notes[0].blocks[0].text,value.text);
  delete process.env.CARRY_PAUSED_FEATURES;
  assert.equal((await check()).state,'reachable');
  const next=await post(pending,token);
  assert(next.receipt);
  assert.deepEqual((await post(pending,token)).receipt,next.receipt);
  assert.equal(store.one<{n:number}>('SELECT count(*) n FROM operations')?.n,3);
  assert.equal((await post({action:'read'},token)).data?.notes[0].revision,2);
  const restored=Date.now(),report=inspectFiles();
  assert(restored-start<3600_000&&detected-start<300_000&&acknowledged-start<900_000);
  for(const item of [value.text,pending.text,owner,note,space,password,handle,token,dir])assert(!JSON.stringify(report).includes(item));
  t.diagnostic('Local drill UTC '+new Date(start).toISOString()+' • detected +'+(detected-start)+'ms • test acknowledgement +'+
    (acknowledged-start)+'ms • restored +'+(restored-start)+'ms • 3 receipts, 2 revisions, 0 lost');
});
