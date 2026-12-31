import { execFile } from 'node:child_process';
import { mkdirSync, readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import type { CountWorker } from './dispatch-count.ts';
import type { Ledger } from './worker-ledger.ts';
import { managedSprites, type SpriteRequest } from './sprite-provider.ts';

const counter=new URL('./count-text.mjs',import.meta.url);
const orgSlug=/^[a-z0-9][a-z0-9-]{0,99}$/;
const workerName=/^carry-[a-f0-9]{22}$/;

// Use pipes for requests, suppress third-party diagnostics and never return
// stderr, command arguments or raw worker output in an error.
export function invoke(file:string,args:string[],payload:unknown,timeout:number,env?:NodeJS.ProcessEnv) {
  return new Promise<string>((resolve,reject)=>{
    const failed=()=>reject(new Error('The private command was not confirmed.'));
    if(timeout<1) return failed();
    const child=execFile(file,args,{timeout,env,maxBuffer:900_000,encoding:'utf8'},(err,out)=>{
      if(err) failed();
      else resolve(out);
    });
    child.stdin?.on('error',failed);
    child.stdin?.end(payload===undefined?undefined:JSON.stringify(payload));
  });
}
export function simulatedCounter(directory:string):CountWorker {
  return {
    mode:'simulation',prepare:async ()=>'ready',
    async run(target,_ceiling,input) {
      if(!workerName.test(target.name)) throw new Error();
      const home=join(directory,target.name);
      mkdirSync(home,{recursive:true,mode:0o700});
      return JSON.parse(await invoke(process.execPath,[fileURLToPath(counter)],input,
        Math.min(10000,input.until-Date.now()),{HOME:home,NODE_ENV:'test'}));
    },
  };
}

type Service={org:string;service:string;directory:string;database:string;boxEnv?:string};
export function hostedLedger({org,service,directory,database,boxEnv}:Service,execute=invoke):Ledger {
  if(!orgSlug.test(org) || !orgSlug.test(service) || workerName.test(service) ||
     !/^\/home\/sprite\/[a-zA-Z0-9_-]+$/.test(directory) ||
     !/^\/home\/sprite\/[a-zA-Z0-9_-]+\/[a-zA-Z0-9_-]+\.sqlite$/.test(database))
    throw new Error('Invalid account service configuration.');
  // The ledger is a new process on the account Sprite. Its Box settings stay
  // there and are never sent to the operator or the personal worker.
  if(boxEnv!==undefined&&boxEnv!==join(dirname(database),'box.env'))
    throw new Error('Use the private Box settings next to the account database.');
  return async command=>JSON.parse(await execute('fly',['sprites','exec','-o',org,'-s',service,'--no-port-forward',
    '--stdin','--dir',directory,'--env','CARRY_ACCOUNTS_DB='+database,'--','node','--no-warnings',
    ...(boxEnv&&command.action==='loadSession'?['--env-file='+boxEnv]:[]),
    'scripts/worker-ledger.ts','--stdin'],command,45000));
}

export function privateCounter(org:string,organization:string,send:SpriteRequest,until:number):CountWorker {
  return privateProgram(org,organization,send,until,readFileSync(counter,'utf8'));
}

export function privateProgram<T extends {until:number}>(org:string,organization:string,send:SpriteRequest,until:number,program:string) {
  if(!orgSlug.test(org) || !organization || !Number.isSafeInteger(until)) throw new Error('Check operator configuration.');
  const prepare=managedSprites(organization,async(method,path,payload)=>{
    if(Date.now()>=until) throw new Error();
    return send(method,path,payload);
  },true);
  // Recheck the existing binding, privacy and cap before sending any text.
  // This inspection cannot create or change a worker.
  const verify=managedSprites(organization,async(method,path)=>{
    if(method!=='GET' || Date.now()>=until) throw new Error();
    return send('GET',path);
  },true);
  const args=(name:string)=>['sprites','exec','-o',org,'-s',name,'--no-port-forward'];
  return {
    mode:'private' as const,
    async prepare(target:Parameters<typeof prepare>[0],ceiling:number) {
      const state=await prepare(target,ceiling);
      if(state!=='sleeping' && state!=='waking') return state;
      await invoke('fly',[...args(target.name),'--no-stdin','--','true'],undefined,Math.min(40000,until-Date.now()));
      return verify(target,ceiling);
    },
    async run(target:Parameters<typeof prepare>[0],ceiling:number,input:T,confirm?:()=>Promise<boolean>) {
      if(!workerName.test(target.name) || input.until>until || await verify(target,ceiling)!=='ready' ||
        (confirm&&!(await confirm()))) throw new Error();
      // Only fixed source code goes on the command line. The text is stdin.
      return JSON.parse(await invoke('fly',[...args(target.name),'--stdin','--','node','--input-type=module',
        '-e',program],input,Math.min(40000,input.until-Date.now())));
    },
  };
}
