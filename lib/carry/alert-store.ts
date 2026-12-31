import {DateTime} from 'luxon';
import type {Database} from './database.ts';
import type {Session} from './identity.ts';
import type {Receipt} from './contract.ts';
import {requireActive} from './library-store.ts';
import {calendarItems} from './calendar-store.ts';
import {scheduledStamp} from './calendar.ts';
import {alertKey,messages} from './alert-inbox.ts';
import type {AlertBox,AlertMark,AlertReference,AlertRequest,AlertSchedule,AlertSpec,AlertWindow} from './alerts.ts';
import {CarryError,missing,stale} from './problem.ts';

type Detail={detail:string};
type Command=AlertRequest['command'];
function savedRule(db:Database,owner:string,id:string):AlertSchedule|undefined {
  const row=db.one<Detail>('SELECT detail FROM alert_schedules WHERE owner=? AND id=?',owner,id);
  return row&&JSON.parse(row.detail);
}

// The revision used for compare-and-set spans the whole rule. A notification
// belongs to the segment or individual date that actually scheduled it.
export function occurrenceOn(s:AlertSchedule,date:string) {
  if(s.cancelled||!/^\d{4}-\d{2}-\d{2}$/.test(date))return;
  const index=s.segments.findLastIndex(a=>a.day<=date);
  const spec=s.segments[index];
  const version=s.segmentVersions?.[index]??s.version;
  if(!spec||spec.until&&date>spec.until)return;
  if(!spec.weekdays.length)return spec.day===date?{spec,version}:undefined;
  const when=DateTime.fromISO(date,{zone:'UTC'}),first=DateTime.fromISO(spec.day,{zone:'UTC'});
  if(!when.isValid||!spec.weekdays.includes(when.weekday))return;
  if(spec.count) {
    const n=when.diff(first,'days').days;
    let prior=Math.floor(n/7)*spec.weekdays.length;
    for(let i=0;i<n%7;i++)if(spec.weekdays.includes((first.weekday-1+i)%7+1))prior++;
    if(prior>=spec.count)return;
  }
  return s.exceptions?.find(e=>e.spec.day===date)??{spec,version};
}
export function scheduleOn(s:AlertSchedule,date:string):AlertSpec|undefined {
  return occurrenceOn(s,date)?.spec;
}
function alreadyStopped(db:Database,owner:string,id:string,index:number):boolean {
  return !!db.one(`SELECT 1 AS present FROM alert_marks WHERE owner=?
    AND json_extract(detail,'$.stopped')=1 AND json_extract(detail,'$.ref.origin')='schedule'
    AND json_extract(detail,'$.ref.id')=? AND json_extract(detail,'$.ref.index')=? LIMIT 1`,owner,id,index);
}
function current(db:Database,owner:string,r:AlertReference,now:number) {
  if(r.origin==='message')return !!db.one(`SELECT id FROM alert_inbox WHERE owner=? AND id=? AND active=1
      AND expires>? AND json_extract(detail,'$.version')=?`,owner,r.id,now,r.version)&&r.index===0&&r.lead===0;
  if(r.origin==='schedule'){
    const rule=savedRule(db,owner,r.id);
    const digits=String(r.index);
    const day=digits.slice(0,4)+'-'+digits.slice(4,6)+'-'+digits.slice(6);
    return !!rule&&r.lead===0&&occurrenceOn(rule,day)?.version===r.version&&!alreadyStopped(db,owner,r.id,r.index);
  }
  if(r.origin==='timer')return false; // timers have their own versioned controls
  const entry=calendarItems(db,owner).find(i=>i.id===r.id&&!i.removed);
  if(!entry||entry.version!==r.version||!scheduledStamp(entry,r.index))return false;
  const item=entry.exceptions.find(e=>e.index===r.index)?.value??entry.segments.findLast(e=>e.index<=r.index)?.value;
  if(!item||!item.reminders.includes(r.lead)||(item.private&&!(item.kind==='class'&&item.source)))return false;
  const origin=item.due!==undefined||item.kind==='exam'?'deadline':'agenda';
  return r.origin===origin&&(entry.history.findLast(e=>e.index===r.index)?.status??'open')==='open';
}

function mark(db:Database,client:Session,c:Extract<Command,{kind:'mark'}>,receipt:Receipt) {
  const {owner,device}=client;
  if(c.at>receipt.at+300_000||c.at<receipt.at-60*86400_000)stale();
  let ignored=false;
  const handled=new Set<string>();
  for(const ref of c.items){
    const id=alertKey(owner,ref);
    if(handled.has(id))continue;
    handled.add(id);
    const row=db.one<Detail>('SELECT detail FROM alert_marks WHERE owner=? AND id=?',owner,id);
    const m:AlertMark=row?JSON.parse(row.detail):{id,ref,history:[],read:false,archived:false};
    const action=c.action;
    if(['snooze','skip','stop'].includes(action)&&(!current(db,owner,ref,receipt.at)||m.stopped)){
      ignored=true;
      continue;
    }
    if(action==='snooze'){
      if(!c.until||c.until<=receipt.at||c.until>c.at+86400_000){ignored=true;continue;}
      m.snoozed=c.until;
    }
    if(action==='stop'||action==='skip'){m.stopped=true;m.read=true;delete m.snoozed;}
    if(action==='read'||action==='open')m.read=true;
    if(action==='unread')m.read=false;
    if(action==='archive')m.archived=true;
    if(action==='restore')m.archived=false;
    m.history.push({device,operation:receipt.operation,at:c.at,action});
    m.history=m.history.slice(-40);
    db.run(`INSERT INTO alert_marks VALUES(?,?,?,?) ON CONFLICT(owner,id) DO UPDATE SET
      changed=excluded.changed,detail=excluded.detail`,owner,id,receipt.at,JSON.stringify(m));
  }
  return {...receipt,...(ignored&&{ignored:true})};
}
export function setAlerts(db:Database,client:Session,req:AlertRequest,receipt:Receipt):Receipt {
  const {owner,device}=client;
  if(!['iPhone','iPad'].includes(client.label))missing();
  const c=req.command;
  function authorizeRoutes(devices:string[],spaces:string[]){
    for(const id of devices)if(!db.one("SELECT id FROM devices WHERE owner=? AND id=? AND expires>? AND label IN ('iPad','iPhone')",owner,id,receipt.at))missing();
    for(const space of new Set(spaces))requireActive(db,owner,space);
  }
  if(c.kind==='mark')return mark(db,client,c,receipt);
  if(c.kind==='window'){
    if(c.report.checked>receipt.at+300000||c.report.checked<receipt.at-86400000)stale();
    const report:AlertWindow={...c.report,device};
    db.run(`INSERT INTO alert_windows VALUES(?,?,?,?) ON CONFLICT(device) DO UPDATE SET
      checked=excluded.checked,detail=excluded.detail WHERE excluded.checked>checked`,
      owner,device,c.report.checked,JSON.stringify(report));
    return receipt;
  }
  if(c.kind==='preferences') {
    const last=db.one<{version:number}>('SELECT version FROM alert_settings WHERE owner=?',owner);
    if((last?.version??0)!==c.base)stale();
    authorizeRoutes(c.value.devices,[...c.value.muted,...c.value.grouped]);
    db.run(`INSERT INTO alert_settings VALUES(?,?,?) ON CONFLICT(owner) DO UPDATE SET
      version=excluded.version,detail=excluded.detail`,owner,c.base+1,JSON.stringify(c.value));
    return {...receipt,alertVersion:c.base+1};
  }
  const last=savedRule(db,owner,c.id);
  if(last?.cancelled||(last?.version??0)!==c.base)stale();
  let next:AlertSchedule;
  if(c.kind==='cancel'){
    if(!last)missing();
    next={...last,cancelled:true,version:last.version+1};
  } else {
    authorizeRoutes(c.spec.devices,c.spec.spaces);
    const version=c.base+1;
    const versions=last?.segments.map((_,i)=>last.segmentVersions?.[i]??last.version)??[];
    if(c.single) {
      if(!last)missing();
      const source=last.segments.findLast(s=>s.day<=c.spec.day);
      if(!source?.weekdays.length||source.kind!==c.spec.kind||!scheduleOn(last,c.spec.day)||
          alreadyStopped(db,owner,c.id,Number(c.spec.day.replaceAll('-',''))))stale();
      const retained=last.exceptions?.filter(e=>e.spec.day!==c.spec.day)??[];
      if(retained.length>=100)throw new CarryError(409,'limit','Create a separate schedule for this date.');
      next={...last,version,segmentVersions:versions,exceptions:[...retained,{version,spec:c.spec}]};
    } else {
      const previous=c.future&&last?last.segments.filter(a=>a.day<c.spec.day):[];
      if(c.future&&(!last||last.segments[0].kind!==c.spec.kind||c.spec.day<last.segments[0].day))stale();
      if(previous.length>=100)throw new CarryError(409,'limit','Create a separate series for future dates.');
      const exceptions=c.future?last?.exceptions?.filter(e=>e.spec.day<c.spec.day):undefined;
      next={id:c.id,version,segments:[...previous,c.spec],segmentVersions:[...versions.slice(0,previous.length),version],
        ...(exceptions?.length&&{exceptions})};
    }
  }
  db.run(`INSERT INTO alert_schedules VALUES(?,?,?) ON CONFLICT(owner,id) DO UPDATE SET detail=excluded.detail`,
    owner,next.id,JSON.stringify(next));
  return {...receipt,alertVersion:next.version};
}
export function alertBox(db:Database,owner:string,device:string):AlertBox|undefined {
  const settings=db.one<Detail&{version:number}>('SELECT version,detail FROM alert_settings WHERE owner=?',owner);
  const schedules=db.all<Detail>('SELECT detail FROM alert_schedules WHERE owner=?',owner).map(r=>JSON.parse(r.detail));
  const marks=db.all<Detail>('SELECT detail FROM alert_marks WHERE owner=? ORDER BY changed DESC LIMIT 3000',owner).map(r=>JSON.parse(r.detail));
  const windows=db.all<Detail>('SELECT w.detail FROM alert_windows w JOIN devices d ON w.device=d.id WHERE w.owner=? AND d.expires>?',owner,Date.now()).map(r=>JSON.parse(r.detail));
  const list=messages(db,owner);
  if(!settings&&!list.length&&!marks.length&&!windows.length&&!schedules.length)return;
  const rows=db.all<{keys:string}>(`SELECT json_group_array(s.event) AS keys FROM apple_submissions s
    JOIN devices d ON s.device=d.id JOIN alert_inbox a ON a.id=s.event AND a.owner=d.owner
    WHERE d.owner=? AND d.id=? AND s.status IN ('sending','submitted') AND s.expires>?
    GROUP BY s.request HAVING count(*)>1 LIMIT 100`,owner,device,Date.now());
  const groups=rows.length?rows.map(r=>JSON.parse(r.keys) as string[]):undefined;
  return {groups,version:settings?.version??0,preferences:settings&&JSON.parse(settings.detail),schedules,marks,messages:list,windows};
}
