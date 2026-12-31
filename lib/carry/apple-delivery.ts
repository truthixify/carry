import {remoteAllowed} from './resource-limits.ts';
import {randomUUID} from 'node:crypto';
import {DateTime} from 'luxon';
import {alertKey,messageRef,reconcileInbox} from './alert-inbox.ts';
import type {AlertMessage,AlertPreferences,AlertWindow,AlertMark} from './alerts.ts';
import {openToken,type PushConfig,type Endpoint,type AppleOptions} from './apple-registration.ts';
import type {Database} from './database.ts';
import type {FocusRecord} from './focus.ts';

export type Submission={
  token:string;id:string;event:string;expires:number;grouped:boolean;sound:boolean
};
export type ProviderResponse={status:number;reason?:string};
export type Submit=(packet:Submission)=>Promise<ProviderResponse>;
type Prior={event:string;request:string;generation:string;status:string;attempts:number;retry:number};
type Candidate={message:AlertMessage;prior?:Prior;release:number;expires:number;grouped:boolean};
const day=86400_000,minute=60_000;
const detail=<T>(v:{detail:string}|undefined):T|undefined=>v&&JSON.parse(v.detail);

function quiet(now:DateTime,settings:AlertPreferences) {
  const m=now.hour*60+now.minute;
  return settings.quiet.some(q=>q.start<q.end ?
    now.weekday===q.day&&m>=q.start&&m<q.end :
    (now.weekday===q.day&&m>=q.start)||(now.weekday===q.day%7+1&&m<q.end));
}
type FocusWindow=Pick<FocusRecord,'phase'|'released'|'paused'|'limit'|'since'|'spent'>&
  Partial<Pick<FocusRecord,'log'|'intervals'>>;

// A worker may first wake after the student stopped early or paused an
// open-ended session. Use the recorded working stretch for grouping.
// Never attach messages arriving during a break to that stretch.
function lastWork(focus:FocusWindow|undefined) {
  if(!focus||focus.released||!focus.log)return;
  const end=focus.phase==='work'&&focus.paused?focus.since:
    focus.intervals?.findLast(i=>i.phase==='work')?.at;
  if(end===undefined)return;
  const boundary=focus.log.findLastIndex(i=>i.at===end&&['pause','finish','advance'].includes(i.kind));
  if(boundary<1)return;
  const start=focus.log.slice(0,boundary).findLast(i=>['pause','resume','advance','start'].includes(i.kind));
  if(start&&start.kind!=='pause'&&start.at<end)return {start:start.at,end};
}
export function releaseTime(created:number,now:number,digest:boolean,prefs:AlertPreferences,local:string,focus?:FocusWindow) {
  const zone=prefs.travels?local:prefs.zone;
  let earliest=created;
  if(digest) {
    const at=DateTime.fromMillis(earliest,{zone});
    let next=at.startOf('day').set({hour:Math.floor(prefs.digest/60),minute:prefs.digest%60});
    if(next.toMillis()<earliest)next=at.plus({days:1}).startOf('day').set({hour:Math.floor(prefs.digest/60),minute:prefs.digest%60});
    earliest=next.toMillis();
  }
  const prior=lastWork(focus);
  if(prior&&earliest>=prior.start&&earliest<prior.end)earliest=prior.end;
  if(focus?.phase==='work'&&!focus.released&&!focus.paused) {
    if(!focus.limit)return;
    earliest=Math.max(earliest,focus.since+focus.limit-focus.spent);
  }
  if(!Number.isFinite(earliest)||earliest>now)return;
  const check=DateTime.fromMillis(now,{zone});
  if(!check.isValid||quiet(check,prefs))return;
  // Group events that were held for the same quiet period or focus interval.
  // Check again at every retry, including after a time zone change.
  const initial=DateTime.fromMillis(earliest,{zone});
  return {release:earliest,grouped:digest||created!==earliest||quiet(initial,prefs)};
}

function nextBatch(db:Database,entry:Endpoint,now:number) {
  const {owner,device}=entry;
  const options:AppleOptions=JSON.parse(entry.settings);
  const prefs=detail<AlertPreferences>(db.one('SELECT detail FROM alert_settings WHERE owner=?',owner));
  if(!prefs||(prefs.devices.length&&!prefs.devices.includes(device)))return;
  const window=detail<AlertWindow>(db.one('SELECT detail FROM alert_windows WHERE owner=? AND device=?',owner,device));
  if(window&&window.checked>=entry.refreshed&&
      (window.permission==='denied'||window.permission==='unavailable'))return;
  const focus=db.one<{data:string}>(`SELECT data FROM focus_sessions
    WHERE owner=? AND (ended=0 OR changed>=?) ORDER BY ended,changed DESC LIMIT 1`,owner,now-day);
  const timer:FocusRecord|undefined=focus?JSON.parse(focus.data):undefined;
  const rows=db.all<{detail:string}>(`SELECT detail FROM alert_inbox
     WHERE owner=? AND active=1 AND expires>? AND created>=? AND created>? ORDER BY created ASC,id`,
    owner,now,entry.created,now-day);
  const ready:Candidate[]=[];
  for(const row of rows) {
    const message:AlertMessage=JSON.parse(row.detail);
    if((message.source==='device'&&message.target===device)||options.disabled.includes(message.category))continue;
    const mode=prefs.modes[message.category]||'inbox';
    if(mode==='muted'||mode==='inbox'||(message.space&&prefs.muted.includes(message.space)))continue;
    const prior=db.one<Prior>('SELECT event,request,status,generation,attempts,retry FROM apple_submissions WHERE device=? AND event=?',device,message.id);
    if(prior&&(prior.status==='submitted'||prior.retry>now||prior.attempts>=5||
       (prior.status==='rejected'&&prior.generation===entry.generation)))continue;
    const key=alertKey(owner,messageRef(message));
    if(window?.requests.some(r=>r.key===key))continue;
    const mark=detail<AlertMark>(db.one('SELECT detail FROM alert_marks WHERE owner=? AND id=?',owner,key));
    if(mark&&(mark.stopped||mark.read||mark.archived||mark.snoozed||mark.history.some(h=>h.device===device&&['observe','dismiss','open'].includes(h.action))))continue;
    const release=releaseTime(message.created,now,mode==='digest'||!!(message.space&&prefs.grouped.includes(message.space)),prefs,options.zone,timer);
    if(!release)continue;
    const expires=Math.min(message.expires,message.created+day,entry.expires);
    if(expires>now+1000)ready.push({message,prior,expires,...release});
    if(ready.length>=100)break;
  }
  const first=ready[0];
  if(!first)return;
  const batch=first.grouped?ready.filter(c=>c.grouped):[first];
  return {batch,sound:options.permission==='allowed'&&options.sound&&prefs.sound};
}

function claim(db:Database,config:PushConfig,device:string,now:number) {
  const endpoint=db.one<Endpoint>(`SELECT e.* FROM apple_endpoints e JOIN devices d ON e.device=d.id AND d.owner=e.owner
      WHERE e.device=? AND d.label IN ('iPad','iPhone') AND e.environment=? AND e.expires>? AND d.expires>?`,
    device,config.environment,now,now);
  if(!endpoint)return;
  reconcileInbox(db,endpoint.owner,now);
  const pending=nextBatch(db,endpoint,now);
  if(!pending)return;
  const {batch,sound}=pending;
  const lead=batch[0];
  const id=lead.prior?.request??randomUUID();
  const token=openToken(config,endpoint);
  for(const c of batch) {
    db.run(`INSERT INTO apple_submissions(device,event,generation,request,status,attempts,changed,retry,expires)
      VALUES(?,?,?,?,'sending',1,?,?,?) ON CONFLICT(device,event) DO UPDATE SET generation=excluded.generation,
      request=excluded.request,status='sending',attempts=attempts+1,changed=excluded.changed,retry=excluded.retry,expires=excluded.expires`,
      device,c.message.id,endpoint.generation,id,now,now+minute,c.expires);
  }
  const packet:Submission={token,id,event:lead.message.id,grouped:batch.length>1,sound,expires:Math.min(...batch.map(x=>x.expires))};
  return {packet,generation:endpoint.generation,attempts:Math.max(...batch.map(c=>(c.prior?.attempts??0)+1))};
}

function finish(db:Database,device:string,claimant:NonNullable<ReturnType<typeof claim>>,result:ProviderResponse,now:number) {
  const {packet,generation,attempts}=claimant;
  const invalid=result.status===410||['BadDeviceToken','DeviceTokenNotForTopic','Unregistered'].includes(result.reason||'');
  const retryable=result.status===0||result.status===429||result.status>=500||result.reason==='ExpiredProviderToken';
  const delay=Math.max(result.status>=500?15*minute:minute,minute*2**(attempts-1));
  const status=result.status===200?'submitted':retryable&&attempts<5&&now+delay<packet.expires?'retry':'rejected';
  db.run(`UPDATE apple_submissions SET status=?,changed=?,retry=? WHERE device=? AND generation=? AND request=? AND status='sending'`,
    status,now,status==='retry'?now+delay:0,device,generation,packet.id);
  if(invalid)db.run('DELETE FROM apple_endpoints WHERE device=? AND generation=?',device,generation);
  return status;
}

// Claim in a short SQLite transaction. Never hold the database through I/O.
// A late provider response cannot remove a rotated endpoint or touch a task.
export async function deliverApple(db:Database,config:PushConfig,submit:Submit,clock=Date.now) {
  const totals={submitted:0,retry:0,rejected:0,unavailable:0};
  const now=clock();
  const devices=db.atomic(()=>{
    db.run('DELETE FROM apple_endpoints WHERE expires<=?',now);
    db.run('DELETE FROM apple_submissions WHERE expires<=?',now);
    return db.all<{device:string}>('SELECT device FROM apple_endpoints WHERE environment=? ORDER BY refreshed',config.environment);
  });
  for(const {device} of devices) {
    if(!remoteAllowed('apple',clock())){totals.unavailable++;continue;}
    let current:ReturnType<typeof claim>;
    try {current=db.atomic(()=>claim(db,config,device,clock()));}
    catch {totals.unavailable++;continue;}
    if(!current)continue;
    let response:ProviderResponse;
    try {response=await submit(current.packet);}
    catch {response={status:0};}
    totals[db.atomic(()=>finish(db,device,current,response,clock()))]++;
  }
  return totals;
}
