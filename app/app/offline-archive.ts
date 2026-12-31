import { note,type Account } from '../../lib/carry/contract';
import type {SourceRead,SourceView} from '../../lib/carry/sources';
import {checksum} from './offline-shell';

const encoder=new TextEncoder(),decoder=new TextDecoder('utf-8',{fatal:true});
const encode=(v:unknown)=>encoder.encode(JSON.stringify(v));
const marker='carry:prepared:v1';
const database='carry-prepared-v1';
type Seal={iv:Uint8Array<ArrayBuffer>;data:ArrayBuffer};
type Scope={owner:string;device:string};
export type FilePointer={file:string;revision:string;space:string;digest:string;bytes:number;name:string};
export type Pack={v:1;created:number;until:number;account:Account;required:FilePointer[];goal:string;minutes:number;departure?:number};
type Stored={v:1;id:string;salt:Uint8Array<ArrayBuffer>;content:Seal;references:string[];expires:number};
export type Unlocked={id:string;pack:Pack;key:CryptoKey;missing:FilePointer[]};
let unlocked:Unlocked|undefined;
const same=(a:Scope,b:Scope)=>a.owner===b.owner&&a.device===b.device;
const tag=(id:string,f:Pick<FilePointer,'file'|'revision'>)=>[id,f.file,f.revision].join(':');
const scope=(a:Scope)=>a.owner+':'+a.device;
const valid=(n:number)=>Number.isSafeInteger(n)&&Date.now()<n;
function available() {
  try {
    const v=JSON.parse(localStorage.getItem(marker)??'null') as (Scope&{until:number})|null;
    return v&&typeof v.owner==='string'&&typeof v.device==='string'?v:undefined;
  } catch {return;}
}
export const hasPrepared=()=>!!available();
export function requireOnline() {
  unlocked=undefined;
  try {localStorage.removeItem(marker);} catch {}
}
export function checkEnrollment(account:Scope) {
  const active=available();
  if(active&&!same(active,account)) requireOnline();
}
export function lockLocal() {unlocked=undefined;}
function records<T>(write:boolean,run:(plans:IDBObjectStore,files:IDBObjectStore)=>()=>T) {
  return new Promise<T>((resolve,reject)=>{
    const open=indexedDB.open(database,1);
    open.onupgradeneeded=()=>{
      open.result.createObjectStore('plans');
      open.result.createObjectStore('files');
    };
    open.onerror=open.onblocked=()=>reject(Error('Cannot open offline storage.'));
    open.onsuccess=()=>{
      const db=open.result;
      try {
        const tx=db.transaction(['plans','files'],write?'readwrite':'readonly');
        tx.onabort=()=>reject(tx.error??Error('Another tab changed the prepared project. Reopen it to check.'));
        const result=run(tx.objectStore('plans'),tx.objectStore('files'));
        tx.oncomplete=()=>{try {resolve(result());} catch(e) {reject(e);}};
      } catch(e) {reject(e);} finally {db.close();}
    };
  });
}
export function storedPlan(a:Scope) {
  return records(false,plans=>{
    const read=plans.get(scope(a));
    return ()=>read.result as Stored|undefined;
  });
}
async function derive(phrase:string,salt:Uint8Array<ArrayBuffer>) {
  const material=await crypto.subtle.importKey('raw',encoder.encode(phrase.normalize('NFC')),'PBKDF2',false,['deriveKey']);
  return crypto.subtle.deriveKey({name:'PBKDF2',salt,hash:'SHA-256',iterations:600000},material,
    {name:'AES-GCM',length:256},false,['encrypt','decrypt']);
}
async function seal(key:CryptoKey,value:unknown,context:string):Promise<Seal> {
  const iv=crypto.getRandomValues(new Uint8Array(12));
  const data=await crypto.subtle.encrypt({name:'AES-GCM',iv,additionalData:encoder.encode(context)},key,encode(value));
  return {iv,data};
}
async function read<T>(key:CryptoKey,entry:Seal,context:string):Promise<T> {
  const data=await crypto.subtle.decrypt({name:'AES-GCM',iv:entry.iv,additionalData:encoder.encode(context)},key,entry.data);
  return JSON.parse(decoder.decode(data)) as T;
}
export async function verifySource(view:SourceView,ref:FilePointer) {
  const m=view.meta;
  if(!view.details||!view.data||m.provider!=='local'||m.space!==ref.space||m.file!==ref.file||
    m.revision!==ref.revision||m.bytes!==ref.bytes||m.digest!==ref.digest) throw Error('The selected revision is unavailable.');
  const bytes=Uint8Array.from(atob(view.data),ch=>ch.charCodeAt(0));
  if(bytes.length!==ref.bytes||await checksum(bytes.buffer)!==ref.digest) throw Error('File incomplete.');
  if(m.kind==='pdf') {
    const pdf=await import('pdfjs-dist');
    pdf.GlobalWorkerOptions.workerSrc=new URL('pdfjs-dist/build/pdf.worker.min.mjs',import.meta.url).toString();
    const task=pdf.getDocument({data:bytes,useWorkerFetch:false,useSystemFonts:false,maxImageSize:5000000,verbosity:0});
    try {
      const doc=await task.promise;
      if(!doc.numPages||doc.numPages!==view.details.pages) throw Error('PDF pages are missing.');
      await (await doc.getPage(1)).getOperatorList();
    } finally {await task.destroy();}
  } else if(m.kind==='photo') {
    const image=await createImageBitmap(new Blob([bytes],{type:m.mime}));image.close();
  } else if(m.kind==='audio') {
    const sound=new OfflineAudioContext(1,1,24000);
    if((await sound.decodeAudioData(bytes.buffer)).duration<=0) throw Error('Audio cannot play.');
  } else if(!Array.isArray(view.details.locations)||!view.details.locations.length) throw Error('No readable content.');
  return view;
}
async function sourceOf(id:string,key:CryptoKey,ref:FilePointer) {
  const name=tag(id,ref);
  const entry=await records(false,(_,files)=>{
    const read=files.get(name);return ()=>read.result as Seal|undefined;
  });
  if(!entry) throw Error('Missing original.');
  return verifySource(await read<SourceView>(key,entry,name),ref);
}
export async function inspectPack(a:Scope,phrase:string,entry:Stored):Promise<Unlocked> {
  if(!entry||entry.v!==1) throw Error('This copy needs a newer browser app. Reconnect to check it.');
  if(!valid(entry.expires)) throw Error('This offline copy expired. Reconnect and prepare it again. Your drafts are still here.');
  const key=await derive(phrase,entry.salt);
  let pack:Pack;
  try {pack=await read<Pack>(key,entry.content,entry.id);}
  catch {throw Error('Couldn’t unlock the copy. Check its offline phrase or reconnect.');}
  if(pack.v!==1||!same(a,pack.account)||!valid(pack.until)||pack.account.spaces.length!==1||
    !pack.account.notes.every(n=>n.space===pack.account.spaces[0].id&&note.safeParse(n).success))
    throw Error('This local copy cannot be verified. Reconnect before opening it.');
  const missing:FilePointer[]=[];
  for(const ref of pack.required) {
    try {await sourceOf(entry.id,key,ref);} catch {missing.push(ref);}
  }
  return {pack,id:entry.id,key,missing};
}
export async function unlock(phrase:string) {
  const a=available();
  if(!a||!valid(a.until)) throw Error('Reconnect to check your sign-in and prepare this device again.');
  const entry=await storedPlan(a);
  if(!entry) throw Error('The browser removed the local copy. Reconnect to prepare it again.');
  const opened=await inspectPack(a,phrase,entry);
  const active=available();
  if(!active||!same(a,active)) throw Error('Account changed. Sign in to reopen your drafts.');
  unlocked=opened;
  return opened;
}
export async function localSource(request:SourceRead):Promise<SourceView|undefined> {
  const saved=unlocked,active=available();
  if(!saved||!active||!same(active,saved.pack.account)||active.owner!==request.owner||
    !valid(saved.pack.until)||!valid(active.until)) return;
  const ref=saved.pack.required.find(r=>r.space===request.space&&r.file===request.file&&(!request.revision||r.revision===request.revision));
  if(!ref) return;
  const row=await sourceOf(saved.id,saved.key,ref);
  if(unlocked!==saved) return;
  return {...row,details:request.include==='details'?row.details:undefined,data:request.include==='original'?row.data:undefined};
}
export async function useSource(request:SourceRead) {
  if(!unlocked) return;
  try {return await localSource(request);}
  catch {throw Error('This offline file is missing or damaged. Reconnect and prepare it again.');}
}
export function removePrepared(owner:string,device?:string) {
  const active=available();
  if(active?.owner===owner&&(!device||active.device===device)) requireOnline();
  return records(true,(plans,files)=>{
    const range=device?IDBKeyRange.only(scope({owner,device})):IDBKeyRange.bound(owner+':',owner+':\uffff');
    const scan=plans.openCursor(range);
    scan.onsuccess=()=>{
      const item=scan.result;
      if(!item) return;
      const entry:Stored=item.value;
      for(const id of entry.references) files.delete(id);
      item.delete();item.continue();
    };
    return ()=>undefined;
  });
}
export async function promote(pack:Pack,phrase:string,originals:SourceView[],previous:string|undefined,signal:AbortSignal) {
  const a=pack.account;
  const id=crypto.randomUUID(),salt=crypto.getRandomValues(new Uint8Array(16));
  const key=await derive(phrase,salt);
  const entry:Stored={v:1,id,salt,content:await seal(key,pack,id),references:[],expires:pack.until};
  let committed=false;
  try {
    for(const file of originals) {
      signal.throwIfAborted();
      const name=tag(id,file.meta);
      const encoded=await seal(key,file,name);
      await records(true,(_,files)=>{files.add(encoded,name);return ()=>undefined;});
      entry.references.push(name);
    }
    const candidate=await inspectPack(a,phrase,entry);
    if(candidate.missing.length) throw Error('Could not open '+candidate.missing.map(f=>f.name).join(', ')+'. Your previous copy is unchanged.');
    signal.throwIfAborted();
    await records(true,(plans,files)=>{
      const existing=plans.get(scope(a));
      existing.onsuccess=()=>{
        const current:Stored|undefined=existing.result;
        if(current?.id!==previous||signal.aborted) {plans.transaction.abort();return;}
        for(const old of current?.references??[]) files.delete(old);
        plans.put(entry,scope(a));
      };
      return ()=>undefined;
    });
    committed=true;
    const stored=await storedPlan(a);
    if(stored?.id!==id||signal.aborted) throw Error('Recheck this copy before going offline.');
    const checked=await read<Pack>(key,stored.content,id);
    if(!same(checked.account,a)||!valid(checked.until)) throw Error('Reconnect to verify your sign-in.');
    localStorage.setItem(marker,JSON.stringify({owner:a.owner,device:a.device,until:checked.until}));
    unlocked=candidate;
    return candidate;
  } finally {
    if(!committed) await records(true,(_,files)=>{
      for(const name of entry.references) files.delete(name);
      return ()=>undefined;
    }).catch(()=>{});
  }
}
