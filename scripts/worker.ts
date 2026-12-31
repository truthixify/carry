import {lstatSync} from 'node:fs';
import {isAbsolute} from 'node:path';
import {z} from 'zod';
import {Database} from '../lib/carry/database.ts';
import {reconcileWorker} from '../lib/carry/personal-worker.ts';
import {spriteProvider,managedSprites} from './sprite-provider.ts';
import {flySpriteRequest} from './sprite-cli.ts';

// A manually invoked operator tool. The account server cannot call it.
async function run() {
  const env=process.env;
  const database=env.CARRY_ACCOUNTS_DB;
  const owner=env.CARRY_WORKER_OWNER;
  const org=env.CARRY_SPRITE_ORG;
  const token=env.SPRITES_TOKEN;
  const cli=env.CARRY_SPRITE_AUTH==='flyctl';
  const limit={
    slots:Number(env.CARRY_SPRITE_LIMIT??0), perWorkerCents:Number(env.CARRY_SPRITE_CENTS??0),
    totalCents:Number(env.CARRY_SPRITE_TOTAL_CENTS??0), until:Date.parse(env.CARRY_SPRITE_WINDOW_END??''),
  };
  if(process.argv.length!==3 || process.argv[2]!=='--provision' || !database || !isAbsolute(database) ||
     !owner || !z.uuid().safeParse(owner).success || !org || (!cli && !token) ||
     !lstatSync(database).isFile() || !database.endsWith('.sqlite') || env.CARRY_DB===database) {
    console.error('No worker requested. Use an authorized operator environment and an existing account store.');
    process.exitCode=2;
    return;
  }
  const db=new Database(database);
  try {
    const provision=cli ? managedSprites(org,flySpriteRequest(org)) : spriteProvider(token!,org);
    const state=await reconcileWorker(db,owner,limit,provision);
    console.log('Worker state · '+state);
    if(!['ready','sleeping','waking'].includes(state)) process.exitCode=1;
  } finally { db.close(); }
}
run().catch(()=>{
  console.error('Unable to confirm a worker assignment. Review the operator configuration and retry.');
  process.exitCode=1;
});
