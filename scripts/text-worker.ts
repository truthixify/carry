import { lstatSync } from 'node:fs';
import { dirname, isAbsolute, join } from 'node:path';
import { z } from 'zod';
import { Database } from '../lib/carry/database.ts';
import { runLedger, type Ledger } from './worker-ledger.ts';
import { hostedLedger, privateCounter, simulatedCounter } from './count-process.ts';
import { dispatchCount } from './dispatch-count.ts';
import { flySpriteRequest } from './sprite-cli.ts';

// Run in the operator environment only. Grants are per account and the
// dispatcher performs at most one queued operation per invocation.
async function main() {
  const env=process.env;
  const [action]=process.argv.slice(2);
  const owner=z.uuid().parse(env.CARRY_WORKER_OWNER);
  const mode=z.enum(['private','simulation']).parse(env.CARRY_CHECK_MODE);
  const database=env.CARRY_ACCOUNTS_DB;
  if(process.argv.length!==3 || !['--grant','--withdraw','--dispatch'].includes(action) ||
     !database || !isAbsolute(database) || !database.endsWith('.sqlite') || env.CARRY_DB===database)
    throw new Error();
  const org=env.CARRY_FLY_ORG??'';
  const ledgerConfig={org,database,service:env.CARRY_ACCOUNT_SERVICE??'',directory:env.CARRY_SERVICE_DIR??''};
  const limits={slots:Number(env.CARRY_SPRITE_LIMIT),perWorkerCents:Number(env.CARRY_SPRITE_CENTS),
    totalCents:Number(env.CARRY_SPRITE_TOTAL_CENTS),until:Date.parse(env.CARRY_SPRITE_WINDOW_END??'')};
  if(action!=='--withdraw' && (!Number.isSafeInteger(limits.until) || limits.until<=Date.now())) throw new Error();
  if(mode==='simulation' && (!lstatSync(database).isFile() || env.CARRY_ACCOUNT_SERVICE)) throw new Error();
  const db=mode==='simulation'?new Database(database):undefined;
  try {
    const ledger:Ledger=db?async command=>runLedger(db,command):hostedLedger(ledgerConfig);
    if(action==='--grant') {
      if(await ledger({action:'grant',owner,mode,expires:limits.until})!==true) throw new Error();
      console.log('Text checks enabled for the selected account. No job requested.');
    } else if(action==='--withdraw') {
      if(await ledger({action:'withdraw',owner})!==true) throw new Error();
      console.log('Access withdrawn. Any existing Sprite must be retired separately.');
    } else {
      const worker=db?simulatedCounter(join(dirname(database),'simulated-workers')):
        privateCounter(org,env.CARRY_SPRITE_ORG??'',flySpriteRequest(org),limits.until);
      const state=await dispatchCount(ledger,owner,limits,worker);
      console.log('Text check · '+state);
      if(!['done','idle','cancelled'].includes(state)) process.exitCode=1;
    }
  } finally {db?.close();}
}
main().catch(()=>{
  console.error('Check the operator settings, authorized account and private ledger. No result confirmed.');
  process.exitCode=1;
});
