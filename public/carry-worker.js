// This worker only serves the application shell and its public assets. It
// never caches a request for a note, a file, sign-in, an API reply or a POST.
const indexName='carry-shell-index-v1', indexPath='/app/__shell-v1';
const shellPath='/app/offline';
self.addEventListener('activate',event=>event.waitUntil(self.clients.claim()));
async function cached(request,shell) {
  const index=await (await caches.open(indexName)).match(indexPath);
  const record=index&&await index.json();
  if(!record||record.v!==1) return;
  for(const build of [record.build,...(shell?[]:record.previous||[])]) {
    if(!/^[a-f0-9]{64}$/.test(build)) continue;
    const cache=await caches.open('carry-shell-v1-'+build);
    const reply=await cache.match(shell?shellPath:request,{ignoreVary:true});
    if(reply) return reply;
  }
}
self.addEventListener('fetch',event=>{
  const req=event.request,url=new URL(req.url);
  if(req.method!=='GET'||url.origin!==self.location.origin) return;
  if(req.mode==='navigate'&&/^\/app(?:\/(?:offline|[0-9a-f-]{36}))?\/?$/.test(url.pathname)) {
    event.respondWith((async()=>{
      try {return await fetch(req);}
      catch {
        return await cached(req,true)||new Response('The offline workspace is not available on this browser. Reconnect to open Carry. Local drafts have not been removed.',{
          status:503,headers:{'Content-Type':'text/plain;charset=utf-8','Cache-Control':'no-store'},
        });
      }
    })());
  } else if(url.pathname.startsWith('/_next/static/')||url.pathname==='/voice-input.js') {
    event.respondWith((async()=>{
      const stored=await cached(req,false).catch(()=>undefined);
      if(stored&&url.pathname!=='/voice-input.js') return stored;
      try {return await fetch(req);} catch {return stored||Response.error();}
    })());
  }
});
