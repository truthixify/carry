import {setTimeout as delay} from 'node:timers/promises';
import {Database} from '../lib/carry/database.ts';
import {appleProvider} from '../lib/carry/apns.ts';
import {pushConfig} from '../lib/carry/apple-registration.ts';
import {deliverApple} from '../lib/carry/apple-delivery.ts';

async function main() {
  const config=pushConfig();
  if(!config||!process.env.CARRY_ACCOUNTS_DB||process.argv[2]!=='--serve')throw Error('Disabled.');
  const provider=appleProvider(config);
  const db=new Database();
  let stopped=false;
  process.once('SIGTERM',()=>{stopped=true;});
  process.once('SIGINT',()=>{stopped=true;});
  try {
    while(!stopped){
      const counts=await deliverApple(db,config,provider.send);
      if(Object.values(counts).some(Boolean))console.log('Apple provider submissions',counts);
      if(!stopped)await delay(15000);
    }
  } finally {provider.close();db.close();}
}
main().catch(()=>{console.error('Apple delivery has stopped. Check configuration and private storage.');process.exitCode=1;});
