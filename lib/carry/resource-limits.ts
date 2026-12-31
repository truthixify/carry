import type {Database} from './database.ts';
import {CarryError} from './problem.ts';

const MiB=1024*1024;
export const storageLimits={
  files:256*MiB,inbox:128*MiB,clips:500,recordings:128*MiB,turns:200,uploads:32*MiB,transfers:20,
} as const;
export const features=['speech','memory','worker','apple','box'] as const;
export type Feature=typeof features[number];
const day=86_400_000;
export const midnight=(now:number)=>Math.floor(now/day)*day;
export const restMessage='Connected work is paused. Keep writing on this device. Saved work and downloads remain available.';
export const dayMessage='The daily allowance for speech and related search is used. Keep the recording here or use typed questions and exact lookup. Check again after midnight UTC.';

// A service operator can reduce access. These settings cannot create an
// entitlement, choose a connector or raise a provider's existing limit.
export function remoteWindow(now=Date.now(),env=process.env){
  const raw=env.CARRY_PAUSED_FEATURES;
  const restricted=new Set(raw===undefined?[]:raw.split(',').map(v=>v.trim()));
  const paused=features.filter(v=>restricted.has(v));
  const flag=env.CARRY_REMOTE_WORK;
  const stop=env.CARRY_REMOTE_UNTIL;
  const cap=env.CARRY_CONNECTED_REQUESTS_PER_DAY;
  const until=stop===undefined?undefined:Date.parse(stop);
  const daily=cap===undefined?undefined:Number(cap);
  const canonical=stop?.includes('.')?stop:stop?.replace(/Z$/,'.000Z');
  if(paused.length!==restricted.size||(flag!==undefined&&flag!=='enabled')||
      (stop!==undefined&&(!/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{3})?Z$/.test(stop)||
        until===undefined||!Number.isSafeInteger(until)||new Date(until).toISOString()!==canonical))||
      (cap!==undefined&&(!/^(?:0|[1-9][0-9]{0,6})$/.test(cap)||daily===undefined||daily>1_000_000))) {
    return {state:'paused' as const,paused,until:undefined,daily:undefined};
  }
  return {state:until!==undefined&&until<=now?'expired' as const:'available' as const,paused,until,daily};
}
export function remoteAllowed(feature:Feature,now=Date.now()){
  const window=remoteWindow(now);
  return window.state==='available'&&!window.paused.includes(feature);
}

export function connectedRequests(db:Database,owner:string,now=Date.now()){
  const start=midnight(now);
  return db.one<{n:number}>(`SELECT
    (SELECT count(*) FROM voice_commands WHERE owner=? AND at>=? AND at<? AND kind IN ('listen','speak'))+
    (SELECT coalesce(sum(requests),0) FROM memory_commands WHERE owner=? AND at>=? AND at<?) n`,
    owner,start,start+day,owner,start,start+day)!.n;
}

// Called inside the same BEGIN IMMEDIATE as the provider-specific operation
// receipt. The original receipt handles retries. Disconnects don't refund
// work which may already have reached a provider.
export function requestBlock(db:Database,owner:string,requests:number,now=Date.now(),feature:Feature='speech'){
  const window=remoteWindow(now);
  if(window.state!=='available')return restMessage;
  if(window.paused.includes(feature))
    return feature==='memory'?'Related search is paused.':'Connected speech is paused. Keep the recording here and try again later.';
  if(window.daily!==undefined&&connectedRequests(db,owner,now)+requests>window.daily)return dayMessage;
}

export function requireConnected(db:Database,owner:string,requests:number,now=Date.now(),feature:Feature='speech'){
  const reason=requestBlock(db,owner,requests,now,feature);
  if(reason)throw new CarryError(429,'connected_limit',reason);
}
