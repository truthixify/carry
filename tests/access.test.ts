import test from 'node:test';
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { Database } from '../lib/carry/database.ts';
import { isTestSession, createInvitation, digest, localLogin, opaque } from '../lib/carry/identity.ts';
import { existingTestAccess, provider, startLogin, finishLogin, exchange, exchangeAccount, type workos } from '../lib/carry/auth.ts';
import { execute } from '../lib/carry/workspace.ts';
import { safeDestination } from '../lib/carry/contract.ts';

function environment(overrides:Record<string,string|undefined> = {}): NodeJS.ProcessEnv {
  return { NODE_ENV:'production', CARRY_IDENTITY:'invite', CARRY_APP_ENV:'integration',
    CARRY_INVITE_UNTIL:new Date(Date.now()+300000).toISOString(), CARRY_ORIGIN:'https://carry.example', ...overrides };
}

test('sign-in mode fails closed on wrong host, environment, expiry or mixed credentials',()=>{
  assert.equal(provider('carry.example',environment()),'invite');
  assert.equal(provider('wrong.example',environment()),'unavailable');
  for (const change of [
    {CARRY_ORIGIN:'http://carry.example'}, {CARRY_ORIGIN:'https://carry.example/path'}, {CARRY_ORIGIN:'https://'},
    {CARRY_INVITE_UNTIL:'2020-01-01'}, {CARRY_INVITE_UNTIL:''}, {CARRY_APP_ENV:'release'}, {CARRY_PREVIEW:'1'},
    {WORKOS_CLIENT_ID:'fixture'}, {WORKOS_API_KEY:'fixture'},
  ]) assert.equal(provider('carry.example',environment(change)),'unavailable');
  assert.equal(provider('carry.example',{NODE_ENV:'production',CARRY_IDENTITY:'development'}),'unavailable');
  assert.equal(provider('localhost:3000',{NODE_ENV:'development'}),'development');
  const staged={NODE_ENV:'development' as const,WORKOS_CLIENT_ID:'fixture',WORKOS_API_KEY:'fixture'};
  assert.equal(provider('localhost:3000',staged),'development');
  assert.equal(provider('localhost:3000',{...staged,CARRY_APP_ENV:'release'}),'unavailable');
  assert.equal(provider('carry.example',staged),'unavailable');
  assert.equal(provider('carry.example',environment({CARRY_IDENTITY:'workos',WORKOS_CLIENT_ID:'fixture',WORKOS_API_KEY:'fixture'})),'workos');
  assert.equal(safeDestination('//outside.example'),'/app');
  assert.equal(safeDestination('/app/'+'-'.repeat(36)),'/app');
});

test('the WorkOS cutover allows only prior integration sessions for a bounded time',()=>{
  const env=environment({CARRY_IDENTITY:'workos',CARRY_KEEP_TEST_LOGINS:'1',
    WORKOS_CLIENT_ID:'fixture',WORKOS_API_KEY:'sk_test_example'});
  assert(existingTestAccess('carry.example',env));
  assert(!existingTestAccess('elsewhere.example',env));
  for(const entry of [{CARRY_KEEP_TEST_LOGINS:'0'}, {CARRY_APP_ENV:'release'}, {CARRY_INVITE_UNTIL:'2020-01-01'},
      {WORKOS_API_KEY:'other'}, {WORKOS_CLIENT_ID:''}, {CARRY_ORIGIN:'http://carry.example'}])
    assert(!existingTestAccess('carry.example',{...env,...entry}));
});

test('one invitation can create only one owner, including concurrent redemption',async t=>{
  const db=new Database(':memory:'); t.after(()=>db.close());
  const registration={action:'register' as const,handle:'field',password:randomUUID(),label:'Web' as const};
  await assert.rejects(localLogin(db,registration,'invite'),{code:'invitation'});
  const invite=createInvitation(db,Date.now()+60000);
  assert.equal(db.one<{digest:string}>('SELECT digest FROM invitations')?.digest,digest(invite.value));
  const short={...registration,invitation:invite.value,password:'short'};
  await assert.rejects(localLogin(db,short,'invite'),{code:'passphrase'});
  const entries=await Promise.allSettled(['pond','coast'].map(handle=>
    localLogin(db,{...registration,handle,invitation:invite.value},'invite')));
  assert.equal(entries.filter(v=>v.status==='fulfilled').length,1);
  const granted=entries.find(v=>v.status==='fulfilled')!;
  const rejected=entries.find(v=>v.status==='rejected')!;
  assert.equal(rejected.reason.code,'invitation');
  const result=execute(db,'invite',granted.value.token,{action:'read'}).reply.data!;
  assert.equal(result.identity,'invite');
  assert(isTestSession(db,granted.value.token));
  assert(!isTestSession(db,opaque()));
  assert.throws(()=>execute(db,'workos',granted.value.token,{action:'read'}),{code:'signed_out'});
  assert.deepEqual(result.spaces,[]);
  assert.throws(()=>execute(db,'development',granted.value.token,{action:'read'}),{code:'signed_out'});
  const other=createInvitation(db,Date.now()+60000);
  db.run('UPDATE invitations SET expires=1 WHERE digest=?',digest(other.value));
  await assert.rejects(localLogin(db,{...registration,invitation:other.value},'invite'),{code:'invitation'});
  assert.throws(()=>createInvitation(db,0));
});

test('simulated AuthKit returns preserve destination and require one matching device proof',async t=>{
  const db=new Database(':memory:');t.after(()=>db.close());
  const state=opaque(),verifier=opaque();
  let verified=true;
  const sdk={
    async getAuthorizationUrlWithPKCE() { return {state,codeVerifier:verifier,url:'https://auth.example/'}; },
    async authenticateWithCode(input:{code:string;codeVerifier:string}) {
      assert.equal(input.codeVerifier,verifier);
      assert.equal(input.code,'example');
      return {authenticationMethod:'GoogleOAuth',user:{emailVerified:verified,id:'fiction',email:'reader@example.invalid',firstName:'Lily'},
        accessToken:'test.'+Buffer.from(JSON.stringify({sid:'fixture'})).toString('base64url')+'.fixture'};
    }
  } as unknown as ReturnType<typeof workos>;
  const destination='/app/'+randomUUID();
  const query=new URLSearchParams({state,code:'example'});
  const browser=()=>startLogin(db,new URLSearchParams({next:destination}),sdk);
  const start=await browser();
  const returned=await finishLogin(db,start.key,query,sdk);
  assert.equal(returned.next,destination);
  const original=execute(db,'workos',returned.token!,{action:'read'}).reply.data!;
  await assert.rejects(finishLogin(db,start.key,query,sdk),{code:'expired'});
  assert.equal(db.one<{n:number}>('SELECT count(*) AS n FROM owners')!.n,1);
  assert.equal(db.one<{n:number}>('SELECT count(*) AS n FROM devices')!.n,1);
  const cancelled=await browser();
  assert.match((await finishLogin(db,cancelled.key,new URLSearchParams({error:'cancelled'}),sdk)).next,/cancelled/);
  verified=false;
  assert.match((await finishLogin(db,(await browser()).key,query,sdk)).next,/verify/);
  verified=true;
  const appVerifier=opaque(),appState=opaque();
  const ticket=async()=>{
    const start=await startLogin(db,new URLSearchParams({client:'iPad',appState,challenge:digest(appVerifier)}),sdk);
    const result=await finishLogin(db,start.key,query,sdk);
    const url=new URL(result.next);
    assert.equal(url.host,'signin');
    assert.equal(url.searchParams.get('state'),appState);
    assert.equal(result.token,undefined);
    return url.searchParams.get('ticket')!;
  };
  const first=await ticket();
  assert.throws(()=>exchange(db,first,appVerifier,'iPhone'),{code:'expired'});
  const second=await ticket();
  assert.throws(()=>exchange(db,second,opaque(),'iPad'),{code:'expired'});
  const third=await ticket();
  const token=exchange(db,third,appVerifier,'iPad');
  assert.throws(()=>exchange(db,third,appVerifier,'iPad'),{code:'expired'});
  const tablet=execute(db,'workos',token,{action:'read'}).reply.data!;
  assert.equal(original.owner,tablet.owner);
  assert.notEqual(original.device,tablet.device);
  assert.equal(tablet.devices.length,2);

  // The browser intent and the native handoff have distinct lifetimes.
  t.mock.timers.enable({apis:['Date'],now:Date.now()});
  const expired=await browser();
  t.mock.timers.tick(600_001);
  await assert.rejects(finishLogin(db,expired.key,query,sdk),{code:'expired'});
  await assert.rejects(finishLogin(db,expired.key,query,sdk),{code:'expired'});
  const stale=await ticket();
  t.mock.timers.tick(60_001);
  assert.throws(()=>exchange(db,stale,appVerifier,'iPad'),{code:'expired'});
  const retried=await finishLogin(db,(await browser()).key,query,sdk);
  const resumed=execute(db,'workos',retried.token!,{action:'read'}).reply.data!;
  assert.equal(resumed.owner,original.owner);
  assert.equal(resumed.devices.length,3);
  assert.equal(db.one<{n:number}>('SELECT count(*) AS n FROM owners')!.n,1);
  assert.deepEqual(resumed.spaces,original.spaces);
});

test('sign-in keeps project, question and revision routes strictly bounded to this workspace',()=>{
  const note=randomUUID(),space=randomUUID(),thread=randomUUID();
  for(const link of ['/app/'+note,'/app?space='+space,'/app/'+note+'?revision=7','/app/'+note+'?question='+thread+'&space='+space]) {
    assert.equal(safeDestination(link),link);
    for(const attachment of ['\n','?next=//external.example','&next=//external.example','#bad','%2f..','/../']) {
      assert.equal(safeDestination(link+attachment),'/app');
    }
  }
  for(const key of ['revision=-1','revision=1.5','revision=0','question='+thread,'space='+space]) {
    assert.equal(safeDestination('/app/'+note+'?'+key),'/app');
  }
});

test('both device sizes use hosted AuthKit and refuse native provider overrides',async t=>{
  const db=new Database(':memory:');t.after(()=>db.close());
  const sdk={
    async getAuthorizationUrlWithPKCE(input:Record<string,unknown>){
      assert.equal(input.provider,'authkit');
      assert.equal(input.screenHint,'sign-in');
      assert.equal(input.providerQueryParams,undefined);
      return {state:opaque(),codeVerifier:opaque(),url:'https://auth.example/'};
    },
  } as unknown as ReturnType<typeof workos>;
  for(const client of ['iPhone','iPad']) {
    const fields={client,appState:opaque(),challenge:digest(opaque())};
    await startLogin(db,new URLSearchParams(fields),sdk);
    for(const method of ['apple','email','google','https://other.example']) {
      await assert.rejects(startLogin(db,new URLSearchParams({...fields,method}),sdk),{code:'method'});
    }
    for(const name of ['appState','challenge','client','provider']) {
      const more=new URLSearchParams(fields);more.append(name,'GoogleOAuth');
      await assert.rejects(startLogin(db,more,sdk),{code:'method'});
    }
  }
  await assert.rejects(startLogin(db,new URLSearchParams({client:'Web',method:'email'}),sdk),{code:'method'});
});

test('bound AuthKit returns reuse the verified owner, never join identities by email and allow retry',async t=>{
  const db=new Database(':memory:');t.after(()=>db.close());
  type Label='iPhone'|'iPad';
  let subject='invented-identity',verified=true,method='GoogleOAuth',impersonated=false;
  let state='',verifier='';
  const sdk={
    async getAuthorizationUrlWithPKCE(){
      state=opaque();verifier=opaque();
      return {state,codeVerifier:verifier,url:'https://auth.example/'};
    },
    async authenticateWithCode(input:{code:string;codeVerifier:string}){
      assert.equal(input.codeVerifier,verifier);
      if(input.code==='expired') throw Error('expired');
      const sub=input.code==='mismatched-subject'?'different':subject;
      const sid=opaque(),auth_time=Math.floor(Date.now()/1000);
      return {authenticationMethod:method,impersonator:impersonated?{email:'untrusted@example.invalid'}:undefined,
        user:{emailVerified:verified,id:subject,firstName:'Reader',email:'reader@example.invalid'},
        accessToken:'test.'+Buffer.from(JSON.stringify({sid,sub,auth_time})).toString('base64url')+'.test'};
    }
  } as unknown as ReturnType<typeof workos>;
  const begin=async(client:Label)=>{
    const proof=opaque(),appState=opaque();
    const params=new URLSearchParams({client,appState,challenge:digest(proof)});
    const start=await startLogin(db,params,sdk);
    return {...start,proof,appState};
  };
  const login=async(label:Label)=>{
    const start=await begin(label);
    const result=await finishLogin(db,start.key,new URLSearchParams({state,code:'returned'}),sdk);
    const url=new URL(result.next);
    assert.equal(url.host,'signin');
    assert.equal(url.searchParams.get('state'),start.appState);
    assert.equal(result.token,undefined);
    assert(!result.next.includes('reader'));
    const ticket=url.searchParams.get('ticket')!;
    const {token,accountHint,sessionExpiresAt}=exchangeAccount(db,ticket,start.proof,label);
    assert.equal(accountHint,'reader@example.invalid');
    assert.equal(sessionExpiresAt,db.one<{expires:number}>('SELECT expires FROM devices WHERE token=?',digest(token))?.expires);
    assert((sessionExpiresAt??0)>Date.now());
    assert.throws(()=>exchangeAccount(db,ticket,start.proof,label),{code:'expired'});
    return {info:execute(db,'workos',token,{action:'read'}).reply.data!,token};
  };
  for (const [outcome,expected] of [['cancelled','cancelled'],['expired','expired'],['unverified','verify'],
    ['impersonator','verify'],['mismatched-subject','expired'],['apple','unavailable'],['wrong-state','cancelled']]) {
    verified=outcome!=='unverified';
    impersonated=outcome==='impersonator';
    method=outcome==='apple'?'AppleOAuth':'Password';
    const start=await begin('iPhone');
    const query=new URLSearchParams({state:outcome==='wrong-state'?opaque():state,code:outcome});
    if(outcome==='cancelled') query.set('error','access_denied');
    const url=new URL((await finishLogin(db,start.key,query,sdk)).next);
    assert.equal(url.host,'signin');
    assert.equal(url.searchParams.get('state'),start.appState);
    assert.equal(url.searchParams.get('error'),expected);
    assert(!url.searchParams.has('ticket'));
    await assert.rejects(finishLogin(db,start.key,query,sdk),{code:'expired'});
  }
  t.mock.timers.enable({apis:['Date'],now:Date.now()});
  const late=await begin('iPad');
  t.mock.timers.tick(600_001);
  const lateReturn=new URL((await finishLogin(db,late.key,new URLSearchParams({state,code:'returned'}),sdk)).next);
  assert.equal(lateReturn.searchParams.get('error'),'expired');
  assert.equal(lateReturn.searchParams.get('state'),late.appState);
  assert.equal(db.one('SELECT id FROM devices'),undefined);
  const phone=await login('iPhone');
  method='GoogleOAuth';
  const pad=await login('iPad');
  assert.equal(phone.info.owner,pad.info.owner);
  assert.notEqual(phone.info.device,pad.info.device);
  const restored=execute(db,'workos',phone.token,{action:'read'}).reply.data!;
  assert.equal(restored.device,phone.info.device);
  assert.equal(restored.devices.length,2);
  subject='different-identity-with-the-same-email';
  const other=await login('iPad');
  assert.notEqual(other.info.owner,phone.info.owner);
  assert.equal(other.info.devices.length,1);
  execute(db,'workos',phone.token,{action:'revoke',owner:phone.info.owner,device:pad.info.device});
  assert.throws(()=>execute(db,'workos',pad.token,{action:'read'}),{code:'signed_out'});
  execute(db,'workos',phone.token,{action:'signOut',everywhere:false});
  assert.throws(()=>execute(db,'workos',phone.token,{action:'read'}),{code:'signed_out'});
  assert.equal(execute(db,'workos',other.token,{action:'read'}).reply.data?.owner,other.info.owner);
});
