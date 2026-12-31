import type { Account } from '../../lib/carry/contract';
import { clipRequest, clipTitle, type Clip, type ClipRequest } from '../../lib/carry/capture';

export type PendingClip={
  owner:string;device:string;operation:string;id:string;at:number;origin:Clip['origin'];
  kind:Clip['body']['kind'];space?:string;title:string;problem?:string;
};
const queue='carry-captures-v1';
const signal='carry:clips-changed';
const key=(item:Pick<PendingClip,'owner'|'operation'>)=>[item.owner,item.operation];

// Keep the outbox index separate so polling never loads binary originals into memory.
function transact<T>(write:boolean,perform:(index:IDBObjectStore,content:IDBObjectStore)=>()=>T) {
  return new Promise<T>((resolve,reject)=>{
    const open=indexedDB.open(queue,1);
    open.onupgradeneeded=()=>{
      open.result.createObjectStore('queue').createIndex('account','owner');
      open.result.createObjectStore('originals');
    };
    open.onerror=()=>reject(open.error);
    open.onblocked=()=>reject(new Error('Another tab is using storage.'));
    open.onsuccess=()=>{
      const db=open.result;
      try {
        const tx=db.transaction(['queue','originals'],write?'readwrite':'readonly');
        const read=perform(tx.objectStore('queue'),tx.objectStore('originals'));
        tx.onabort=()=>reject(tx.error);
        tx.oncomplete=()=>{
          try {resolve(read());} catch(e) {reject(e);}
          if(write) {
            window.dispatchEvent(new Event(signal));
            try {localStorage.setItem(signal,crypto.randomUUID());} catch {}
          }
        };
      } catch(e) {reject(e);}
      finally {db.close();}
    };
  });
}
export function listenClips(refresh:()=>void) {
  function storage(e:StorageEvent) {if(e.key===signal) refresh();}
  window.addEventListener(signal,refresh);
  window.addEventListener('storage',storage);
  return ()=>{window.removeEventListener(signal,refresh);window.removeEventListener('storage',storage);};
}
export function saveClip(a:Account,c:Clip,keyed?:Pick<PendingClip,'id'|'operation'>) {
  const item:PendingClip={device:a.device,owner:a.owner,operation:keyed?.operation??crypto.randomUUID(),id:keyed?.id??crypto.randomUUID(),
    title:clipTitle(c),origin:c.origin,space:c.space,kind:c.body.kind,at:c.capturedAt};
  const value=clipRequest.parse({action:'clip',owner:a.owner,operation:item.operation,clip:item.id,command:c});
  return transact(true,(index,content)=>{
    index.add(item,key(item));content.add(value,key(item));
    return ()=>item;
  });
}
export function listClips(a:Pick<Account,'owner'>) {
  return transact(false,index=>{
    const get=index.index('account').getAll(a.owner);
    return ()=> (get.result as PendingClip[]).filter(i=>i.owner===a.owner).sort((x,y)=>x.at-y.at);
  });
}
export function pendingClip(a:Account,item:PendingClip) {
  return transact(false,(_,content)=>{
    const get=content.get(key(item));
    return ():ClipRequest|undefined=>{
      if(!get.result) return;
      const req=clipRequest.parse(get.result);
      if(req.command.kind!=='capture'||req.operation!==item.operation||req.owner!==a.owner||req.clip!==item.id)
        throw new Error('Wrong capture');
      return req;
    };
  });
}
export function holdClip(item:PendingClip,message:string) {
  return transact(true,index=>{
    const get=index.get(key(item));
    get.onsuccess=()=>{if(get.result) index.put({...item,problem:message},key(item));};
    return ()=>undefined;
  });
}
export function forgetClip(item:PendingClip) {
  return transact(true,(index,content)=>{
    index.delete(key(item));content.delete(key(item));
    return ()=>undefined;
  });
}
