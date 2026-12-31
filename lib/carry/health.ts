import {DatabaseSync} from 'node:sqlite';
import {lstatSync,realpathSync} from 'node:fs';
import {isAbsolute,normalize} from 'node:path';
import type {Database} from './database.ts';
import {remoteWindow,type Feature} from './resource-limits.ts';

export type ServiceStatus={
  state:'reachable'|'limited'|'paused'|'maintenance';at:number;paused:Feature[];
};
export function serviceStatus(db:Database,configured:boolean,now=Date.now()):ServiceStatus {
  // This anonymous check verifies read access to the workspace store. It
  // never confirms a user's account, a completed write or a partner grant.
  if(!configured||!db.one("SELECT 1 FROM sqlite_schema WHERE type='table' AND name='operations'"))
    return {state:'maintenance',at:now,paused:[]};
  const scope=remoteWindow(now);
  const state=scope.state!=='available'?'paused':scope.paused.length?'limited':'reachable';
  return {state,at:now,paused:scope.paused};
}

const minute=60_000;
const application=1128354385;
const groups=['save','sync','signIn','support','status','wait','other'] as const;
export type Group=typeof groups[number];
export function requestGroup(action:string):Group {
  switch(action){
    case 'save':case 'blocks':case 'revise':case 'resolve':case 'uploadClip':case 'importSource':return 'save';
    case 'changes':case 'read':return 'sync';
    case 'exchange':case 'signIn':case 'register':case 'recover':return 'signIn';
    case 'support':return 'support';
    case 'serviceStatus':return 'status';
    case 'watchChanges':return 'wait';
    default:return 'other';
  }
}

export function initializeMetrics(db:DatabaseSync){
  if(db.prepare('SELECT 1 FROM sqlite_schema LIMIT 1').get())throw Error('Use an empty private metrics file.');
  db.exec(`PRAGMA application_id=${application};
    CREATE TABLE samples(bucket INTEGER NOT NULL,category TEXT NOT NULL,
      ok INTEGER NOT NULL,refused INTEGER NOT NULL,failed INTEGER NOT NULL,
      slow INTEGER NOT NULL,total_ms INTEGER NOT NULL,max_ms INTEGER NOT NULL,
      PRIMARY KEY(bucket,category)) WITHOUT ROWID;`);
}

// Metering is opt-in. Never create a database from a request, and never
// write into a workspace, symlink or operator file with broader permissions.
export function openMetrics(file:string,readOnly=false){
  const info=lstatSync(file);
  if(!isAbsolute(file)||!info.isFile()||info.nlink!==1||(info.mode&0o077)!==0||
     process.getuid?.()!==info.uid||realpathSync(file)!==normalize(file))
    throw Error('The metrics file must be private and owned by this service.');
  const db=new DatabaseSync(file,{readOnly});
  try{
    if(db.prepare('PRAGMA application_id').get()?.application_id!==application)throw Error('Unexpected metrics store.');
    db.exec('PRAGMA busy_timeout=10;');
    return db;
  }catch(error){db.close();throw error}
}

export function recordSample(db:DatabaseSync,category:Group,status:number,duration:number,now=Date.now()) {
  if(!groups.includes(category)||!Number.isSafeInteger(now)||!Number.isFinite(duration))return;
  const ms=Math.max(0,Math.min(3_600_000,Math.round(duration)));
  const ok=status>=200&&status<300,refused=status>=400&&status<500;
  const bucket=Math.floor(now/minute);
  db.prepare(`INSERT INTO samples VALUES(?,?,?,?,?,?,?,?)
    ON CONFLICT(bucket,category) DO UPDATE SET ok=ok+excluded.ok,refused=refused+excluded.refused,
    failed=failed+excluded.failed,slow=slow+excluded.slow,
    total_ms=total_ms+excluded.total_ms,max_ms=max(max_ms,excluded.max_ms)`)
    .run(bucket,category,+ok,+refused,+(!ok&&!refused),+(ms>2000),ms,ms);
  db.prepare('DELETE FROM samples WHERE bucket<=?').run(bucket-31*1440);
}

export function metricsReport(db:DatabaseSync,minutes=15,now=Date.now()){
  if(!Number.isSafeInteger(minutes)||minutes<1||minutes>31*1440)throw Error('Invalid interval.');
  const bucket=Math.floor(now/minute);
  const samples=db.prepare(`SELECT category,sum(ok) ok,sum(refused) refused,sum(failed) failed,
      sum(slow) slow,sum(total_ms) elapsed,max(max_ms) longest FROM samples
      WHERE bucket>? AND bucket<=? GROUP BY category ORDER BY category`).all(bucket-minutes,bucket);
  const byGroup=samples.flatMap(v=>{
    if(!groups.includes(v.category as Group))return [];
    const ok=Number(v.ok),failed=Number(v.failed),refused=Number(v.refused),total=ok+failed+refused;
    return [{group:v.category as Group,ok,failed,refused,overTwoSeconds:Number(v.slow),
      meanMs:Math.round(Number(v.elapsed)/Math.max(1,total)),maxMs:Number(v.longest)}];
  });
  const eligible=byGroup.filter(v=>v.group!=='status');
  const ok=eligible.reduce((n,v)=>n+v.ok,0),failed=eligible.reduce((n,v)=>n+v.failed,0);
  return {minutes,ok,failed,success:ok+failed?ok/(ok+failed):null,byGroup};
}

let sink:{file:string;db:DatabaseSync}|undefined;
let lastWarning:number|undefined;
export function observe(category:Group,status:number,duration:number) {
  const file=process.env.CARRY_METRICS_DB;
  if(!file)return;
  try {
    if(!sink||sink.file!==file){
      sink?.db.close();
      sink=undefined;
      sink={file,db:openMetrics(file)};
    }
    recordSample(sink.db,category,status,duration);
  } catch {
    // A metrics error cannot invalidate a service receipt, leak the file
    // name, or block an offline queue. Emit a fixed, rate-limited signal.
    if(!lastWarning||Date.now()-lastWarning>minute){
      lastWarning=Date.now();
      console.warn('Carry service metrics unavailable.');
    }
  }
}
