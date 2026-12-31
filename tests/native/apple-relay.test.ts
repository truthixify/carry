import {strict as assert} from 'node:assert';
import {randomUUID} from 'node:crypto';
import {mkdtempSync,rmSync} from 'node:fs';
import {join} from 'node:path';
import {tmpdir} from 'node:os';
import {test} from 'node:test';
import {setTimeout as delay} from 'node:timers/promises';
import {RecoveryRelay} from './relay.ts';
import {loopback} from './apple-simulators.ts';
import {sampleUser} from './devices.ts';
import type {Reply} from '../../lib/carry/contract.ts';

test('closing the app or service releases suspended foreground checks and still delivers the next edit',async()=>{
  const root=mkdtempSync(join(tmpdir(),'carry-relay-'));
  const relay=new RecoveryRelay(root);
  async function call(input:object,token?:string,signal?:AbortSignal){
    const response=await fetch(loopback+'/api/carry',{method:'POST',redirect:'error',signal,
      headers:{'x-carry-client':'native','x-carry':'v1','content-type':'application/json',...(token&&{authorization:'Bearer '+token})},
      body:JSON.stringify(input)});
    assert.equal(response.status,200);
    return await response.json() as Reply;
  }
  try{
    await relay.startServiceOnly();
    const account=await call({action:'register',label:'iPad',...sampleUser()});
    assert(account.token&&account.data);
    const {device,cursor,owner}=account.data;
    const watch={action:'watchChanges',device,cursor};
    async function until(count:number){
      for(let i=0;i<100&&relay.watching!==count;i++)await delay(20);
      assert.equal(relay.watching,count);
    }
    for(let i=0;i<4;i++){
      const controller=new AbortController();
      const pending=call(watch,account.token,controller.signal);
      await until(1);
      const aborted=assert.rejects(pending,{name:'AbortError'});
      controller.abort();
      await aborted;
      await until(0);
    }
    const shutdown=assert.rejects(call(watch,account.token),{name:'TypeError'});
    await until(1);
    await relay.close();
    await shutdown;
    assert.equal(relay.watching,0);
    assert.deepEqual(relay.errors,[]);
    await relay.startServiceOnly();
    const waiting=call(watch,account.token);
    await until(1);
    await call({action:'space',owner,operation:randomUUID(),space:randomUUID(),title:'Stream'},account.token);
    assert.equal((await waiting).changed,true);
    assert.equal(relay.watching,0);
    assert.deepEqual(relay.errors,[]);
  }finally{await relay.close();rmSync(root,{recursive:true,force:true})}
});
