// Local checks only. The real SDK composes the authorization URL without
// connecting to a WorkOS environment. Never read an account or follow this URL.
import test from 'node:test';
import assert from 'node:assert/strict';
import { WorkOS } from '@workos-inc/node';
import { Database } from '../../lib/carry/database.ts';
import { startLogin, finishLogin, expiredNativeReturn } from '../../lib/carry/auth.ts';
import { digest, opaque } from '../../lib/carry/identity.ts';
import { request } from '../../lib/carry/contract.ts';

test('native starts use the hosted SDK, PKCE, the registered callback and a unique return state',async t=>{
  const db=new Database(':memory:');
  t.after(()=>db.close());
  const clientId='client_carry_local_test';
  const origin='https://carry.example.invalid';
  const env={CARRY_ORIGIN:origin,CARRY_APP_ENV:'integration',WORKOS_CLIENT_ID:clientId};
  const prior=Object.fromEntries(Object.keys(env).map(key=>[key,process.env[key]]));
  Object.assign(process.env,env);
  t.after(()=>{for(const [key,value] of Object.entries(prior)){
    if(value===undefined)delete process.env[key];else process.env[key]=value;
  }});
  const sdk=new WorkOS('sk_test_local_only',{clientId}).userManagement;
  const seen=new Set<string>();
  for(const client of ['iPhone','iPad']) {
    for(let attempt=0;attempt<2;attempt++) {
      const proof=opaque(),appState=opaque();
      const start=await startLogin(db,new URLSearchParams({client,appState,challenge:digest(proof)}),sdk);
      const url=new URL(start.url);
      assert.equal(url.origin,'https://api.workos.com');
      assert.equal(url.pathname,'/user_management/authorize');
      assert.equal(url.searchParams.get('provider'),'authkit');
      assert.equal(url.searchParams.get('screen_hint'),'sign-in');
      assert.equal(url.searchParams.get('redirect_uri'),origin+'/auth/callback');
      assert.equal(url.searchParams.get('client_id'),clientId);
      assert.equal(url.searchParams.get('code_challenge_method'),'S256');
      assert(url.searchParams.get('code_challenge'));
      assert(!url.href.includes(proof)&&!url.href.includes(appState));
      const state=url.searchParams.get('state')!;
      assert(state && !seen.has(state));
      seen.add(state);
      const denied=new URLSearchParams({state,error:'access_denied'});
      const result=await finishLogin(db,start.key,denied,sdk);
      assert.equal(result.token,undefined);
      const back=new URL(result.next);
      assert.equal(back.protocol,'carrynotes-dev:');
      assert.equal(back.host,'signin');
      assert.equal(back.searchParams.get('state'),appState);
      assert.equal(back.searchParams.get('error'),'cancelled');
      assert(!back.searchParams.has('ticket'));
      assert.equal(expiredNativeReturn(db,denied),undefined);
      await assert.rejects(finishLogin(db,start.key,denied,sdk),{code:'expired'});
    }
  }
  const appState=opaque();
  const start=await startLogin(db,new URLSearchParams({client:'iPad',appState,challenge:digest(opaque())}),sdk);
  const state=new URL(start.url).searchParams.get('state')!;
  const query=new URLSearchParams({state,code:'unused'});
  assert.equal(expiredNativeReturn(db,new URLSearchParams({state:opaque()})),undefined);
  assert.equal(expiredNativeReturn(db,new URLSearchParams([['state',state],['state',state]])),undefined);
  const back=new URL(expiredNativeReturn(db,query)!);
  assert.equal(back.protocol,'carrynotes-dev:');
  assert.equal(back.host,'signin');
  assert.equal(back.searchParams.get('state'),appState);
  assert.equal(back.searchParams.get('error'),'expired');
  assert(!back.searchParams.has('ticket'));
  assert.equal(expiredNativeReturn(db,query),undefined);
  await assert.rejects(finishLogin(db,start.key,query,sdk),{code:'expired'});
  assert(!db.one('SELECT id FROM owners'));
  assert(!db.one('SELECT id FROM devices'));
});

test('the native credential and provider selection API has been retired',()=>{
  assert(!request.safeParse({action:'options',nativeEmail:1}).success);
  assert(!request.safeParse({action:'email',label:'iPad',command:{
    kind:'password',email:'test@example.invalid',password:'invented',challenge:opaque(),
  }}).success);
  assert(request.safeParse({action:'exchange',ticket:opaque(),label:'iPhone',verifier:opaque()}).success);
});
