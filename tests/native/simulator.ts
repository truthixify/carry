import { strict as assert } from 'node:assert';
import { existsSync, realpathSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { setTimeout as delay } from 'node:timers/promises';
import type { Devices } from './devices.ts';
import {container,freshStore,handoffRunner,store,type AppleTarget} from './apple-simulators.ts';

// XCUITest and the host synchronize through files in the runner's own temporary
// folder. The app and account service have no special test routes.
export async function coordinate(devices:Devices,target:AppleTarget,method:string,fresh=false) {
  await devices.checkApple([target]);
  const id=process.env[target==='iPad'?'CARRY_RECOVERY_PAD':'CARRY_RECOVERY_PHONE']!;
  const handle=devices.user.handle;
  assert.match(handle,/^river-[a-f0-9]{12}$/);
  if (fresh) freshStore(id,devices.run);
  let ended=false;
  const test=devices.apple(target,method)
    .catch((err:Error)=>err).finally(()=>{ ended=true; });
  async function signal(step:string) {
    assert.match(step,/^[a-z]+$/);
    const until=Date.now()+110_000;
    while (!ended && Date.now()<until) {
      const root=container(id,handoffRunner);
      if (root) {
        const marker=join(root,'tmp',handle+'-'+step);
        if (existsSync(marker)) {
          assert.equal(realpathSync(marker),marker);
          return ()=>writeFileSync(marker+'-ready','',{flag:'wx',mode:0o600});
        }
      }
      await delay(450);
    }
    if (ended) {
      const error=await test;
      if (error) throw error;
    }
    throw new Error(target+' did not reach '+step+' in '+method);
  }
  async function finish() {
    const error=await test;
    if(error) throw error;
  }
  return {signal,finish,storeRoot:()=>store(id,devices.run)};
}
