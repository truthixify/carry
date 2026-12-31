// Run with the dedicated simulator pair. The recovery scheme supplies
// a local development account only. Hosted AuthKit is checked independently.
import {strict as assert} from 'node:assert';
import {freshStore} from './apple-simulators.ts';
import {join,resolve} from 'node:path';
import {readFileSync,unlinkSync,writeFileSync} from 'node:fs';
import {Devices} from './devices.ts';
import {RecoveryRelay,origin} from './relay.ts';
import type {Account,Reply} from '../../lib/carry/contract.ts';

type Stage=readonly ['iPhone'|'iPad',string];
type Setup={
  noSearchText?:true;
  initialNotes?:(owner:string)=>readonly object[];
  initialWork?:(directory:string,account:Account,apply:(request:object)=>Promise<Account>)=>Promise<void>;
  beforeStage?:Record<string,(account:Account,device:{id:string;run:string})=>readonly object[]>;
  interruptUploadDuring?:readonly string[];
  afterStage?:(method:string,directory:string)=>void|Promise<void>;
};

export async function isolatedUI(stages:readonly Stage[],verify:((account:Account)=>string)|{removed:true},options:Setup={}){
  process.umask(0o077);
  const source=resolve(process.env.CARRY_RECOVERY_XCTESTRUN||'');
  assert(source.endsWith('.xctestrun'));
  const ids=[process.env.CARRY_RECOVERY_PHONE!,process.env.CARRY_RECOVERY_PAD!];
  const resume=process.argv[2];
  const lane=new Devices(source,resume);
  await lane.check();
  const saved=join(lane.directory,'isolated-test.json');
  if(!resume)for(const id of ids)freshStore(id,lane.run);
  let completed=0,earlierQueries=0;
  if(resume){
    const state=JSON.parse(readFileSync(saved,'utf8'));
    assert.deepEqual(state.ids,ids);
    assert.equal(state.run,lane.run);
    assert.deepEqual(state.stages,stages);
    assert(Number.isInteger(state.completed)&&state.completed>=0&&state.completed<=stages.length);
    lane.user=state.user;
    completed=state.completed;
    earlierQueries=state.workspaceQueries??0;
    assert(Number.isSafeInteger(earlierQueries)&&earlierQueries>=0);
  }
  const relay=new RecoveryRelay(lane.directory);
  async function call(input:object,token?:string,expected=200){
    const response=await fetch(origin+'/api/carry',{method:'POST',redirect:'error',body:JSON.stringify(input),
      headers:{'content-type':'application/json','x-carry':'v1','x-carry-client':'native',...(token&&{authorization:'Bearer '+token})}});
    assert.equal(response.status,expected);
    return await response.json() as Reply;
  }
  function save(){
    writeFileSync(saved,JSON.stringify({ids,stages,run:lane.run,user:lane.user,completed,workspaceQueries:earlierQueries+relay.workspaceQueries}),{mode:0o600});
  }
  console.log('Isolated run',lane.directory.split('/').at(-1));
  try{
    await relay.startServiceOnly();
    if(!resume){
      const registered=await call({action:'register',label:'iPhone',...lane.user});
      assert(registered.token&&registered.data?.identity==='development');
      for(const request of options.initialNotes?.(registered.data.owner) ?? []){
        const result=await call(request,registered.token);
        assert(result.receipt && !result.code);
      }
      if(options.initialWork) {
        const apply=async(input:object)=>{
          const r=await call(input,registered.token);
          assert(!r.code&&r.data?.owner===registered.data!.owner&&r.data?.identity==='development');
          return r.data;
        };
        await options.initialWork(lane.directory,await apply({action:'read'}),apply);
      }
      await call({action:'signOut',everywhere:false},registered.token);
      save();
    }
    for(const [device,method] of stages.slice(completed)){
      const prepare=options.beforeStage?.[method];
      if(prepare){
        const peer=await call({action:'signIn',label:'iPhone',...lane.user});
        assert(peer.token&&peer.data?.identity==='development');
        try{
          for(const request of prepare(peer.data,{id:ids[device==='iPhone'?0:1],run:lane.run})){
            const result=await call(request,peer.token);
            assert(result.receipt&&!result.code);
          }
        }finally{await call({action:'signOut',everywhere:false},peer.token)}
      }
      try{
        relay.interruptUpload=options.interruptUploadDuring?.includes(method)??false;
        await lane.apple(device,method);
        await options.afterStage?.(method,lane.directory);
        completed++;
      }finally{save()}
    }
    if(typeof verify!=='function'){
      const denied=await call({action:'signIn',label:'iPad',...lane.user},undefined,401);
      assert.equal(denied.code,'login_failed');
      assert(!denied.data&&!denied.token);
      const counts=(kind:string)=>relay.removals.filter(c=>c.kind===kind&&c.status===200);
      assert.equal(counts('cancel').length,1);
      assert.equal(counts('review').length,2);
      assert.equal(counts('remove').length,1);
      assert(counts('remove')[0].confirmed);
      assert(counts('status').some(c=>c.confirmed));
      assert.equal(counts('status').length,2,'Expected a saved receipt refresh and a separate private reference lookup.');
      assert(counts('status').every(c=>c.confirmed&&!c.authenticated));
      assert.deepEqual(relay.errors,[]);
      unlinkSync(saved);
      console.log('Cancelled once. A fresh review removed one local account. Relaunched and checked the receipt. Previous access denied.');
      return;
    }
    const who=await call({action:'signIn',label:'iPad',...lane.user});
    assert(who.token&&who.data?.identity==='development');
    if(options.noSearchText)assert.equal(earlierQueries+relay.workspaceQueries,0,'A device-only search went to the service.');
    const outcome=verify(who.data);
    await call({action:'signOut',everywhere:true},who.token);
    assert.deepEqual(relay.errors,[]);
    unlinkSync(saved);
    console.log(outcome,'All test sessions revoked.');
  }finally{await relay.close();}
}
