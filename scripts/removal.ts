import {isAbsolute} from 'node:path';
import {existsSync} from 'node:fs';
import {Database} from '../lib/carry/database.ts';
import {attestCleanup,finishIdentity,receiptFor,sweepRemovals} from '../lib/carry/removal.ts';
import {managesIdentity,removeProviderUser} from '../lib/carry/removal-provider.ts';

const [mode,proof,record,...extra]=process.argv.slice(2);
async function run(){
  const file=process.env.CARRY_ACCOUNTS_DB;
  if(!file||!isAbsolute(file)||!existsSync(file)||extra.length)throw Error();
  const db=new Database(file);
  try {
    if(mode==='pending'&&!proof&&!record){
      const jobs=db.atomic(()=>{
        sweepRemovals(db,Date.now());
        return db.all<{proof:string;part:string;state:string;review_by:number}>(`SELECT proof,part,state,review_by FROM removal_steps
          WHERE state NOT IN ('removed','retained') ORDER BY review_by,proof,part`);
      });
      // Opaque job IDs are private operator references. No credential,
      // account name, worker locator or provider subject is printed.
      for(const job of jobs)console.log(job.proof,job.part,job.state,new Date(job.review_by).toISOString());
      console.log(jobs.length,'pending cleanup steps.');
      return;
    }
    if(!proof||!/^[A-Za-z0-9_-]{43}$/.test(proof))throw Error();
    if(mode==='retry-identity'&&!record&&managesIdentity()){
      if(!await finishIdentity(db,proof,removeProviderUser))throw Error();
    }else if((mode==='workers'||mode==='backups')&&record){
      if(!attestCleanup(db,proof,mode,record))throw Error();
    }else if(mode!=='check'||record)throw Error();
    const result=db.atomic(()=>receiptFor(db,proof));
    if(!result)console.log('The public receipt is unavailable. Check the private queue.');
    else for(const step of result.steps??[])console.log(step.part,step.state,new Date(step.updated).toISOString());
  } finally {db.close()}
}
run().catch(()=>{
  console.error('No completion confirmed. Check the private database, outstanding job, retention hold and authorized provider configuration.');
  process.exitCode=1;
});
