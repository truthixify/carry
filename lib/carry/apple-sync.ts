import {z} from 'zod';
import {setTimeout as delay} from 'node:timers/promises';
import type {Database} from './database.ts';
import {authorize,digest,type Identity,type Session} from './identity.ts';
import {CarryError,missing} from './problem.ts';
import type {Account,Delta,Reply} from './contract.ts';
import type {Activity} from './projects.ts';

// Negotiating a smaller response must never change the queued operation or
// the fingerprint used to recognize a retry after another device has edited.
const id=z.uuid();
const hint=z.strictObject({
  version:z.literal(1),device:id,cursor:z.string().regex(/^[a-zA-Z0-9_-]{1,70}\.[0-9]{1,18}$/),
  tag:z.string().regex(/^[a-zA-Z0-9_-]{43}$/).optional(),
  recent:z.array(id).max(48).optional(),limit:z.int().min(16384).max(100_000_000),
  renew:z.boolean().optional(),
});
export type SyncHint=z.infer<typeof hint>;
export function syncHint(value:string|null):SyncHint|undefined {
  if(value===null)return;
  if(value.length<4096) {
    try{return hint.parse(JSON.parse(value));}catch{}
  }
  throw new CarryError(400,'sync_request','Reopen the workspace to check for changes.');
}

type Catalog=Pick<Delta,'spaces'|'worker'|'reviews'|'library'>;
export type SyncPatch={
  version:1;owner:string;device:string;from:string;cursor:string;tag:string;
  notes:Delta['notes'];removed:string[];devices:Delta['devices'];hiddenSpaces: string[];offlineUntil:number;
  replace?:Catalog;activity?:Activity[];reset?:string[];
};
export type SyncOffer={owner:string;device:string;from:string;cursor:string;bytes:number;full:boolean};

export function catalogTag(client:Session,data:Catalog){
  const {spaces,worker,reviews,library}=data;
  return digest(JSON.stringify([client.owner,client.device,spaces,worker,reviews,{...library,activity:undefined}]));
}
export function offsetFor(client:Session,input:SyncHint,head:{generation:string;sequence:number}) {
  if(client.device!==input.device||!['iPhone','iPad'].includes(client.label))missing();
  const [generation,offset]=input.cursor.split('.');
  const n=Number(offset);
  return generation===head.generation&&Number.isSafeInteger(n)&&n<=head.sequence?n:undefined;
}

export function incremental(client:Session,input:SyncHint,data:Delta,offlineUntil:number):SyncPatch {
  const {cursor,spaces,worker,reviews,library,notes,removed,devices,hiddenSpaces=[]}=data;
  const tag=catalogTag(client,data);
  const patch:SyncPatch={version:1,owner:client.owner,device:client.device,from:input.cursor,cursor,tag,
    notes,removed,devices,hiddenSpaces,offlineUntil};
  if(input.tag!==tag||!library) {
    patch.replace={spaces,worker,reviews,library};
  } else {
    // The index keeps the last thirty events per project. If the first event
    // we saw has fallen out, replace just that project's strip.
    const seen=new Set(input.recent);
    const byProject=new Map<string,Activity[]>();
    for(const item of library.activity) {
      const list=byProject.get(item.space)??[];
      list.push(item);byProject.set(item.space,list);
    }
    patch.activity=[];patch.reset=[];
    for(const space of spaces) {
      const rows=byProject.get(space.id)??[];
      const next=rows.findIndex(row=>seen.has(row.id));
      if(next<0) {
        patch.reset.push(space.id);
        patch.activity.push(...rows);
      } else if(next>0)patch.activity.push(...rows.slice(0,next));
    }
  }
  return patch;
}
export function limited(input:SyncHint,reply:Reply):Reply {
  const target:Account|SyncPatch|undefined=reply.data??reply.sync;
  if(!target)return reply;
  const bytes=Buffer.byteLength(JSON.stringify(reply));
  if(bytes<=input.limit)return reply;
  return {syncOffer:{owner:target.owner,device:target.device,from:input.cursor,cursor:target.cursor,bytes,full:!!reply.data}};
}

// Wait only while the app is active. Each response is a signal to make
// a fresh authorized read. Nothing from the workspace goes into a signal.
const waiting=new Map<string,number>();
export async function watchChanges(db:Database,mode:Identity,token:string,input:{device:string;cursor:string},
                                   signal:AbortSignal,timeout=15_000):Promise<Reply> {
  const client=authorize(db,token,mode);
  if(input.device!==client.device||!['iPhone','iPad'].includes(client.label))missing();
  const device=client.device;
  if((waiting.get(device)??0)>=3)throw new CarryError(429,'busy','A foreground check is already running.');
  waiting.set(device,(waiting.get(device)??0)+1);
  try{
    const end=performance.now()+Math.min(timeout,15000);
    while(true) {
      const row=db.one<{cursor:string}>("SELECT generation||'.'||sequence AS cursor FROM owners WHERE id=?",client.owner);
      const changed=!row||row.cursor!==input.cursor;
      const left=end-performance.now();
      if(changed||left<=0||signal.aborted) {
        const checked=authorize(db,token,mode);
        if(checked.owner!==client.owner||checked.device!==device)missing();
        return {changed};
      }
      try {await delay(Math.min(900,left),undefined,{signal})}catch(error){if(!signal.aborted)throw error}
    }
  } finally {
    const count=(waiting.get(device)??1)-1;
    if(count<=0)waiting.delete(device);
    else waiting.set(device,count);
  }
}
