import {maxFileBytes} from '../../lib/carry/sources';

export type MediaKind='microphone'|'camera';
export type Recording={
  owner:string;id:string;operation:string;kind:MediaKind;start:number;sampleRate:number;bytes:number;parts:number;
};
const name='carry-local-recordings-v1';
type Ref=Pick<Recording,'owner'|'id'>;
const key=(r:Ref)=>[r.owner,r.id];
const all=(r:Ref)=>IDBKeyRange.bound([...key(r),0],[...key(r),Number.MAX_SAFE_INTEGER]);

function store<T>(write:boolean,run:(entries:IDBObjectStore,parts:IDBObjectStore)=>()=>T) {
  return new Promise<T>((resolve,reject)=>{
    const open=indexedDB.open(name,1);
    open.onupgradeneeded=()=>{
      open.result.createObjectStore('entries').createIndex('owner','owner');
      open.result.createObjectStore('parts');
    };
    open.onerror=open.onblocked=()=>reject(Error('Browser storage unavailable.'));
    open.onsuccess=()=>{
      const db=open.result;
      try {
        const tx=db.transaction(['entries','parts'],write?'readwrite':'readonly');
        tx.onabort=()=>reject(tx.error??Error('This recording was changed or removed.'));
        const result=run(tx.objectStore('entries'),tx.objectStore('parts'));
        tx.oncomplete=()=>{try {resolve(result());}catch(e){reject(e);}};
      } catch(e){reject(e);} finally {db.close();}
    };
  });
}
export function createRecording(owner:string,kind:MediaKind,sampleRate=0):Recording {
  return {owner,id:crypto.randomUUID(),operation:crypto.randomUUID(),kind,start:Date.now(),sampleRate,parts:0,bytes:0};
}
export function recordings(owner:string) {
  return store(false,entries=>{
    const list=entries.index('owner').getAll(owner);
    return ()=> (list.result as Recording[]).filter(r=>r.owner===owner&&r.bytes>0).sort((a,b)=>b.start-a.start);
  });
}
export function removeRecording(r:Ref) {
  return store(true,(entries,parts)=>{
    entries.delete(key(r));parts.delete(all(r));
    return ()=>undefined;
  });
}
// First part creates the entry. Later writes can only extend the same unbroken
// recording. Removing it while another tab is open cannot bring its tail back.
export function appendChunk(r:Recording,index:number,data:ArrayBuffer) {
  return store(true,(entries,parts)=>{
    const get=entries.get(key(r));
    get.onsuccess=()=>{
      const current:Recording|undefined=get.result??(index===0?{...r,parts:0,bytes:0}:undefined);
      if(!current||current.operation!==r.operation||current.parts!==index||current.kind!==r.kind||
        current.bytes+data.byteLength+44>maxFileBytes||data.byteLength===0) {
        entries.transaction.abort();return;
      }
      parts.add(data,[...key(r),index]);
      entries.put({...current,parts:index+1,bytes:current.bytes+data.byteLength},key(r));
    };
    return ()=>undefined;
  });
}
export function waveHeader(bytes:number,sampleRate:number) {
  if(!Number.isInteger(sampleRate)||sampleRate<8000||sampleRate>192000||bytes%2!==0||bytes<2||bytes>maxFileBytes-44)
    throw Error('This recording is incomplete.');
  const buffer=new ArrayBuffer(44),view=new DataView(buffer);
  function tag(at:number,text:string) {new Uint8Array(buffer,at,text.length).set(new TextEncoder().encode(text));}
  tag(0,'RIFF');view.setUint32(4,bytes+36,true);tag(8,'WAVEfmt ');
  view.setUint32(16,16,true);view.setUint16(20,1,true);view.setUint16(22,1,true);
  view.setUint32(24,sampleRate,true);view.setUint32(28,sampleRate*2,true);
  view.setUint16(32,2,true);view.setUint16(34,16,true);tag(36,'data');view.setUint32(40,bytes,true);
  return buffer;
}
export function mediaFile(r:Recording,data:ArrayBuffer[]) {
  const bytes=data.reduce((n,v)=>n+v.byteLength,0);
  if(!data.length||r.bytes!==bytes||r.parts!==data.length||bytes>maxFileBytes) throw Error('Incomplete file.');
  const audio=r.kind==='microphone';
  const name=(audio?'Voice':'Photo')+' '+new Date(r.start).toISOString().slice(0,19).replace(/[T:]/g,'-')+(audio?'.wav':'.jpg');
  return new File(audio?[waveHeader(bytes,r.sampleRate),...data]:data,name,
    {type:audio?'audio/wav':'image/jpeg',lastModified:r.start});
}
export function recoverRecording(r:Recording) {
  return store(false,(entries,parts)=>{
    const head=entries.get(key(r)),data=parts.getAll(all(r));
    return ()=>{
      const item=head.result as Recording;
      if(!item||item.owner!==r.owner||item.id!==r.id||item.operation!==r.operation||item.parts!==r.parts)
        throw Error('This capture changed in another tab. Reopen the latest copy.');
      return mediaFile(item,data.result);
    };
  });
}
