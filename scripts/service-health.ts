// Operator-only aggregate checks. No network requests and no workspace writes.
import {closeSync,lstatSync,openSync} from 'node:fs';
import {isAbsolute} from 'node:path';
import {DatabaseSync} from 'node:sqlite';
import {configuredPath} from '../lib/carry/database.ts';
import {initializeMetrics,metricsReport,openMetrics} from '../lib/carry/health.ts';
import {remoteWindow} from '../lib/carry/resource-limits.ts';

export function inspectStore(db:DatabaseSync,now=Date.now()) {
  const one=(sql:string,...args:number[])=>db.prepare(sql).get(...args)!;
  const has=(name:string)=>!!db.prepare("SELECT 1 FROM sqlite_schema WHERE type='table' AND name=?").get(name);
  const age=(at:unknown)=>typeof at==='number'?Math.max(0,now-at):null;
  const due=one(`SELECT count(*) n,min(due) first FROM preparations WHERE state='waiting' AND due<=?`,now);
  const active=one(`SELECT count(*) n,min(json_extract(detail,'$.attempts[#-1].started')) oldest
    FROM preparations WHERE state='running'`);
  const workers=one(`SELECT count(*) FILTER(WHERE status='capacity') capacity,
      count(*) FILTER(WHERE status='provisioning' AND until_ms<=?) expiredClaims FROM workers`,now);
  const allocations=has('worker_allocations')?
    one(`SELECT coalesce(sum(amount),0) cents,count(*) FILTER (WHERE released IS NULL) active
      FROM worker_allocations WHERE released IS NULL OR through_ms>?`,now):{cents:0,active:0};
  const text=one("SELECT count(*) n FROM worker_jobs WHERE state IN ('waiting','running')");
  const alerts=one(`SELECT count(*) FILTER(WHERE status='rejected') rejected,
      count(*) FILTER (WHERE status='retry') retry,
      count(*) FILTER (WHERE status='sending' AND changed<?) uncertain
    FROM apple_submissions WHERE expires>?`,now-300_000,now);
  const pending=one(`SELECT count(*) n,min(at_ms) oldest FROM support_requests
    WHERE response IS NULL AND until_ms>?`,now);
  const overdue=has('removal_steps')?one(`SELECT count(*) n FROM removal_steps
    WHERE state NOT IN ('removed','retained') AND review_by<=?`,now).n:null;
  const log=has('carry_recovery')?one('SELECT phase,position FROM carry_recovery WHERE singleton=1'):null;
  const limits=remoteWindow(now);
  return {at:now,connected:limits.state,paused:limits.paused,until:limits.until??null,
    sessions:{due:due.n,lateMs:age(due.first),running:active.n,runningMs:age(active.oldest),textChecks:text.n},
    workers:{capacity:workers.capacity,staleClaims:workers.expiredClaims,reservedCents:allocations.cents,slots:allocations.active},
    alerts:{rejected:alerts.rejected,retry:alerts.retry,uncertain:alerts.uncertain},
    requests:{unanswered:pending.n,waitingMs:age(pending.oldest),overdueRemovalSteps:overdue},
    recovery:{state:log?.phase==='active'?'active':log?.phase==='held'?'held':'unverified',
      journalPosition:typeof log?.position==='number'?log.position:null}};
}

export function inspectFiles(now=Date.now()){
  const file=configuredPath();
  if(!lstatSync(file).isFile())throw Error('Missing account store.');
  const db=new DatabaseSync(file,{readOnly:true});
  const store=(()=>{try{db.exec('BEGIN');return inspectStore(db,now)}finally{db.close()}})();
  let counts=null;
  if(process.env.CARRY_METRICS_DB){
    const metrics=openMetrics(process.env.CARRY_METRICS_DB,true);
    try{counts={recent:metricsReport(metrics,15,now),thirtyDays:metricsReport(metrics,30*1440,now)}}
    finally{metrics.close()}
  }
  const age=(file?:string)=>{
    if(!file)return null;
    const stat=lstatSync(file);
    return stat.isFile()&&stat.size>0&&stat.mtimeMs<=now?Math.round(now-stat.mtimeMs):null;
  };
  return {...store,counts,operatorEvidence:{
    snapshotCopyAgeMs:age(process.env.CARRY_SNAPSHOT_COPY),
    restoreCheckAgeMs:age(process.env.CARRY_RESTORE_RECORD),
  }};
}

if(import.meta.main){
  process.umask(0o077);
  try {
    const [action,...other]=process.argv.slice(2);
    if(other.length)throw Error();
    if(action==='init'){
      const path=process.env.CARRY_METRICS_DB;
      if(!path||!isAbsolute(path))throw Error();
      closeSync(openSync(path,'wx',0o600));
      const db=new DatabaseSync(path);
      try{initializeMetrics(db)}finally{db.close()}
      openMetrics(path,true).close();
      console.log('Created private metrics store.');
    } else if(action==='inspect')console.log(JSON.stringify(inspectFiles()));
    else throw Error();
  } catch {
    console.error('Carry health check unavailable. Check the operation, private files and service access.');
    process.exitCode=1;
  }
}
