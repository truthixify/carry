import {execFile} from 'node:child_process';
import type {SpriteRequest} from './sprite-provider.ts';

// Keep Fly's login inside flyctl. This adapter accepts only the worker routes.
export function flySpriteRequest(org:string):SpriteRequest {
  return async(method,path,payload)=>{
    if (!/^[a-z0-9][a-z0-9-]{0,99}$/.test(org) ||
        !(method==='POST'?path==='':/^\/carry-[a-f0-9]{22}$/.test(path))) {
      throw new Error('Invalid private worker target.');
    }
    const args=['sprites','api','-o',org,'/v1/sprites'+path,'-X',method,
      '-H','Sprites-Api-Version: 2026-12-01','-H','Content-Type: application/json',
      '--max-time','18','-w','\n%{http_code}'];
    if (payload!==undefined) args.push('--data-binary','@-');
    return new Promise<Response>((ok,fail)=>{
      const child=execFile('fly',args,{timeout:25000,maxBuffer:1024*1024},(error,out)=>{
        const i=out.lastIndexOf('\n');
        const status=Number(out.slice(i+1).trim());
        if ((error && error.code!==22) || i<0 || !Number.isInteger(status) || status<200 || status>=600) {
          fail(new Error('Worker status unavailable.'));
          return;
        }
        ok(new Response(status===204?null:out.slice(0,i),{status}));
      });
      child.stdin?.on('error',()=>fail(new Error('Could not submit the worker request.')));
      child.stdin?.end(payload===undefined?undefined:JSON.stringify(payload));
    });
  };
}
