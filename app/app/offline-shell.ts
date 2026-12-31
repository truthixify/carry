type Asset={url:string;bytes:number;sha:string};
export type Shell={v:1;build:string;files:Asset[]};
const marker='/app/__shell-v1',indexName='carry-shell-index-v1';
const target=(build:string)=>'carry-shell-v1-'+build;
const route='/app/offline';
const note='This browser cannot prepare offline work here. Use a secure connection with browser storage enabled.';
export async function checksum(bytes:ArrayBuffer) {
  const hash=await crypto.subtle.digest('SHA-256',bytes);
  return Array.from(new Uint8Array(hash),n=>n.toString(16).padStart(2,'0')).join('');
}
export async function shellPlan():Promise<Shell> {
  if(!window.isSecureContext||!('serviceWorker' in navigator)||!('caches' in window)||!('indexedDB' in window)||!crypto.subtle) throw Error(note);
  const response=await fetch('/api/offline-shell',{cache:'no-store',credentials:'omit'});
  if(!response.ok) throw Error('This build is unavailable for offline use.');
  const data:Shell=await response.json();
  if(data.v!==1||!/^[a-f0-9]{64}$/.test(data.build)||!data.files.length||
    data.files.some(f=>!Number.isSafeInteger(f.bytes)||f.bytes<1||!/^\/_next\/static\/(chunks|media)\/[a-zA-Z0-9._/-]+$/.test(f.url)&&f.url!=='/voice-input.js'||
      f.url.includes('..')||!/^[0-9a-f]{64}$/.test(f.sha))) throw Error('Reopen the current web app to prepare its files.');
  return data;
}
async function valid(response:Response|undefined,f:Asset) {
  if(!response?.ok||response.redirected) return false;
  const data=await response.arrayBuffer();
  return data.byteLength===f.bytes&&await checksum(data)===f.sha;
}
export async function checkShell() {
  if(!('caches' in window)||!('serviceWorker' in navigator)) return false;
  const index=await (await caches.open(indexName)).match(marker);
  const meta=index&&await index.json() as Shell;
  if(!meta||meta.v!==1||!meta.files?.length||!meta.files.some(f=>f.url===route)) return false;
  const cache=await caches.open(target(meta.build));
  if(!(await navigator.serviceWorker.getRegistration('/app'))?.active) return false;
  for(const file of meta.files) if(!await valid(await cache.match(file.url,{ignoreVary:true}),file)) return false;
  return true;
}
export async function installShell(plan:Shell,progress:(done:number)=>void,signal:AbortSignal) {
  const registration=await navigator.serviceWorker.register('/carry-worker.js',{scope:'/app',updateViaCache:'none'});
  if(registration.waiting&&registration.active) throw Error('A new offline reader is waiting. Save your drafts and close the other Carry tabs before preparing again.');
  await Promise.race([navigator.serviceWorker.ready,new Promise<never>((_,reject)=>
    setTimeout(()=>reject(Error('The offline reader did not activate. Close old Carry tabs and try again.')),12000))]);
  const cache=await caches.open(target(plan.build));
  const index=await caches.open(indexName);
  const previous=await (await index.match(marker))?.json() as (Shell&{previous?:string[]})|undefined;
  let transferred=0;
  for(const f of plan.files) {
    signal.throwIfAborted();
    if(await valid(await cache.match(f.url,{ignoreVary:true}),f)) continue;
    const reply=await fetch(f.url,{credentials:'omit',cache:'no-store',signal});
    if(!await valid(reply.clone(),f)) throw Error('This build changed while downloading. Reopen Carry before trying again.');
    await cache.put(f.url,reply);transferred+=f.bytes;progress(transferred);
  }
  // This generic page renders no user data. It enters the same owner-checked
  // workspace after a fresh service check or a local unlock.
  const response=await fetch(route,{cache:'no-store',signal});
  if(!response.ok||response.redirected||!response.headers.get('content-type')?.includes('text/html')) throw Error('The offline page could not be verified.');
  const data=await response.arrayBuffer();
  const html=new TextDecoder().decode(data);
  const assets=new Set(plan.files.map(f=>f.url));
  const dependencies=[...new DOMParser().parseFromString(html,'text/html').querySelectorAll('script[src],link[rel=stylesheet]')];
  if(!dependencies.length||dependencies.some(e=>!assets.has(new URL(e.getAttribute('src')||e.getAttribute('href')!,location.origin).pathname)))
    throw Error('The web app was updated. Save your draft and reopen it before preparing again.');
  const shell={url:route,sha:await checksum(data),bytes:data.byteLength};
  const headers=new Headers({'Content-Type':'text/html;charset=utf-8','Referrer-Policy':'no-referrer',
    'Cache-Control':'no-store','X-Frame-Options':'DENY','Permissions-Policy':'camera=(self), microphone=(self), geolocation=()'});
  await cache.put(route,new Response(data,{headers}));
  signal.throwIfAborted();
  const ancestors=[...new Set([previous?.build,...previous?.previous??[]].filter((b):b is string=>!!b&&b!==plan.build))].slice(0,2);
  await index.put(marker,Response.json({...plan,files:[...plan.files,shell],previous:ancestors}));
  if(!await checkShell()) throw Error('A browser file is missing. Retry to restore the offline reader.');
  return transferred+shell.bytes;
}
