// Local Apple tests exercise the actual /api/carry handler without starting
// any web pages, a Next build, WorkOS, an external connector or a worker.
import { strict as assert } from 'node:assert';
import { createServer } from 'node:http';
import { registerHooks } from 'node:module';
import { NextRequest } from 'next/server.js';

const origin='http://127.0.0.1:42772';
assert.equal(process.env.CARRY_APP_ENV,'test');
assert.equal(process.env.CARRY_IDENTITY,'development');
assert(!process.env.CARRY_ORIGIN && !process.env.WORKOS_API_KEY && !process.env.WORKOS_CLIENT_ID);
assert(process.env.CARRY_ACCOUNTS_DB && process.env.CARRY_ACCOUNTS_DB.endsWith('/accounts.sqlite'));
registerHooks({resolve(specifier,context,next) {
  // Node's TypeScript loader needs the explicit extensions omitted by Next.
  if(specifier==='next/server') return next('next/server.js',context);
  if(specifier.startsWith('../../../lib/carry/') && !specifier.endsWith('.ts'))
    return next(specifier+'.ts',context);
  return next(specifier,context);
}});
const { POST }=await import('../../app/api/carry/route.ts');
const server=createServer(async(req,res)=>{
  if(req.headers.host!=='127.0.0.1:42772'||req.method!=='POST'||req.url!=='/api/carry') {
    res.writeHead(404).end();return;
  }
  try {
    const raw:Buffer[]=[];
    let n=0;
    for await(const chunk of req) {
      n+=chunk.length;
      if(n>12_000_000){res.writeHead(413).end();return;}
      raw.push(chunk);
    }
    const headers=new Headers();
    for(const [key,value] of Object.entries(req.headers)) if(typeof value==='string') headers.set(key,value);
    const controller=new AbortController();
    res.once('close',()=>{if(!res.writableEnded)controller.abort()});
    if(res.destroyed)controller.abort();
    const result=await POST(new NextRequest(origin+'/api/carry',{method:'POST',headers,body:Buffer.concat(raw),signal:controller.signal}));
    res.writeHead(result.status,{'cache-control':'no-store','content-type':'application/json'});
    res.end(Buffer.from(await result.arrayBuffer()));
  } catch {res.writeHead(500).end();}
});
server.listen(42772,'127.0.0.1',()=>console.log('Ready'));
