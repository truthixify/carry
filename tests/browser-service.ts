import { spawn } from 'node:child_process';
import { once } from 'node:events';
import { mkdtempSync,rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join,resolve } from 'node:path';
import { setTimeout as delay } from 'node:timers/promises';
import { Database } from '../lib/carry/database.ts';

// Keep the operator and browser on the same disposable database. The
// production web server must have no special test route or provider login.
export async function browserService() {
  const folder=mkdtempSync(join(tmpdir(),'carry-e2e-'));
  const file=join(folder,'accounts.sqlite');
  const db=new Database(file);
  const tag=process.env.CARRY_QA_PACKAGE;
  if(tag&&!/^[a-z0-9-]+$/.test(tag)) throw Error('Invalid build');
  const server=spawn(process.execPath,['node_modules/next/dist/bin/next','start','--hostname','127.0.0.1','--port','0'],{
    cwd:tag?resolve('tmp/m2',tag):process.cwd(),
    env:{PATH:process.env.PATH,HOME:folder,NODE_ENV:'production',CARRY_APP_ENV:'test',CARRY_PREVIEW:'0',
      CARRY_IDENTITY:'development',CARRY_DB:':memory:',CARRY_ACCOUNTS_DB:file,CARRY_ORIGIN:'',
      NEXT_TELEMETRY_DISABLED:'1',WORKOS_API_KEY:'',WORKOS_CLIENT_ID:''},
    stdio:['ignore','pipe','ignore'],
  });
  async function close() {
    if(server.exitCode===null&&server.signalCode===null) {
      const ended=once(server,'exit');server.kill('SIGTERM');await ended;
    }
    db.close();rmSync(folder,{recursive:true});
  }
  let output='';
  server.stdout.on('data',chunk=>{if(output.length<2500) output+=chunk;});
  for(let i=0;i<175&&!output.includes('Ready')&&server.exitCode===null;i++) await delay(100);
  const baseURL=output.match(/http:\/\/127\.0\.0\.1:\d+/)?.[0];
  if(!baseURL||!output.includes('Ready')) {await close();throw Error('Isolated service did not start.');}
  return {db,folder,baseURL,close};
}
