import {Database} from '../lib/carry/database.ts';
import {removeRetiredMemory} from '../lib/carry/memory-store.ts';

async function run(){
  const former=process.env.CARRY_RETIRED_MEMORY_BINDING;
  if(!former||!process.env.CARRY_ACCOUNTS_DB||process.argv[2]!=='--confirm-two-requests')throw Error('Disabled');
  const db=new Database();
  try {
    const {attempted,remaining}=await removeRetiredMemory(db,former);
    console.log('Removal receipts checked',attempted,'still pending for this binding',remaining);
    if(remaining)process.exitCode=1;
  } finally {db.close()}
}
run().catch(()=>{console.error('Could not verify removal. Check the former binding and approved connector.');process.exitCode=1});
