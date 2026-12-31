import type {Database} from './database.ts';
import type {Session} from './identity.ts';
import {type FocusRecord,type FocusWrite,focusElapsed} from './focus.ts';
import type {Receipt} from './contract.ts';
import {project,requireActive} from './library-store.ts';
import {calendarItems} from './calendar-store.ts';
import {scheduledStamp} from './calendar.ts';
import {CarryError,missing,stale} from './problem.ts';

const minute=60_000;
type Row={data:string};
function current(db:Database,owner:string) {
  const row=db.one<Row>('SELECT data FROM focus_sessions WHERE owner=? AND ended=0',owner);
  return row?JSON.parse(row.data) as FocusRecord:undefined;
}
function write(db:Database,owner:string,state:FocusRecord,at:number) {
  const data=JSON.stringify(state);
  if(Buffer.byteLength(data)>512*1024) reject('This session is too long. Save a final checkpoint.');
  db.run('INSERT INTO focus_sessions VALUES(?,?,?,?,?,?) ON CONFLICT(owner,id) DO UPDATE SET ended=excluded.ended,changed=excluded.changed,data=excluded.data',
    owner,state.id,state.program.space,state.phase==='finished'?1:0,at,data);
}
function reject(message:string):never {throw new CarryError(409,'focus',message);}
function enrolled(db:Database,owner:string,device:string,now:number) {
  return !!db.one("SELECT id FROM devices WHERE owner=? AND id=? AND expires>? AND label IN ('iPhone','iPad')",owner,device,now);
}
function journal(s:FocusRecord,kind:string,at:number,device:string,operation?:string) {
  s.log.push({kind,at,device,operation});
  if(s.log.length>240)s.log.splice(0,s.log.length-240);
}
function available(db:Database,owner:string,s:FocusRecord) {
  const entry=calendarItems(db,owner).find(v=>v.id===s.program.entry&&v.space===s.program.space&&!v.removed);
  return !!entry&&(!s.program.note||!!db.one('SELECT 1 FROM notes WHERE owner=? AND space=? AND id=? AND deleted=0',owner,s.program.space,s.program.note));
}

export function focusList(db:Database,owner:string) {
  const allowed=new Map(calendarItems(db,owner).filter(e=>!e.removed).map(e=>[e.id,e.space]));
  return db.all<Row>('SELECT data FROM focus_sessions WHERE owner=? ORDER BY ended,changed DESC LIMIT 40',owner)
    .map(row=>JSON.parse(row.data) as FocusRecord)
    .filter(s=>allowed.get(s.program.entry)===s.program.space&&(!s.program.note||db.one('SELECT 1 FROM notes WHERE owner=? AND space=? AND id=? AND deleted=0',owner,s.program.space,s.program.note)));
}

// Caller is already inside the workspace transaction. Expiry, device loss
// and archiving never manufacture a task completion or transfer ownership.
export function reconcileFocus(db:Database,owner:string) {
  const s=current(db,owner);
  if(!s)return;
  const now=Date.now();
  let reason:string;
  if(!available(db,owner,s)) {
    s.intervals.push({phase:s.phase,elapsed:focusElapsed(s,now),at:now,progress:s.progress,next:s.next});
    s.phase='finished';s.paused=true;s.spent=0;s.limit=0;s.since=now;
    reason='retired';
  } else if(!s.released&&!enrolled(db,owner,s.device,now)) {
    s.spent=focusElapsed(s,now);s.since=now;s.paused=true;s.released=true;
    reason='released';
  } else if(s.offer&&(s.offer.until<=now||!enrolled(db,owner,s.offer.to,now))) {
    reason=s.offer.until<=now?'timeout':'unavailable';
  } else return;
  delete s.offer;s.version++;
  journal(s,reason,now,s.device);
  write(db,owner,s,now);db.bump(owner);
}

export function changeFocus(db:Database,client:Session,req:FocusWrite,receipt:Receipt):Receipt {
  const {owner,device}=client,now=receipt.at,c=req.command;
  if(client.label!=='iPhone'&&client.label!=='iPad') missing();
  const row=db.one<Row>('SELECT data FROM focus_sessions WHERE owner=? AND id=?',owner,req.id);
  let s:FocusRecord|undefined=row?JSON.parse(row.data):undefined;
  if(req.at>now+5*minute||req.at<now-31*86400_000) reject('Check this device’s clock before syncing the timer.');
  const time=req.at;
  let ignored=false;
  if(c.kind==='start') {
    if(s||current(db,owner)||req.version!==0) reject('A session is already in progress. Return to the active timer.');
    const p=c.program;
    requireActive(db,owner,p.space);
    const entry=calendarItems(db,owner).find(e=>e.space===p.space&&e.id===p.entry&&!e.removed);
    if(!entry) missing();
    if(entry.version!==p.entryVersion||!scheduledStamp(entry,p.index))stale();
    const value=entry.exceptions.find(e=>e.index===p.index)?.value??entry.segments.findLast(e=>e.index<=p.index)?.value;
    if(!value||value.private||!['task','routine','session'].includes(value.kind))missing();
    if((entry.history.findLast(h=>h.index===p.index)?.status??'open')!=='open')stale();
    if(p.note&&(!db.one('SELECT id FROM notes WHERE owner=? AND space=? AND id=? AND deleted=0',owner,p.space,p.note)||value.note!==p.note))missing();
    s={id:req.id,version:1,device,program:p,phase:'work',started:time,since:time,spent:0,limit:p.work*minute,
      paused:false,completed:0,progress:'',next:'',intervals:[],log:[]};
    // Record only the original location. Read permission and the excerpt
    // are checked by the passage endpoint each time either device opens it.
    const task=value.kind==='task'?p.entry:value.task;
    if(task) {
      const source=project(db,owner,p.space).details.tasks.find(t=>t.id===task)?.source;
      if(source)s.source=source;
    }
  } else {
    if(!s||!available(db,owner,s))missing();
    requireActive(db,owner,s.program.space);
    if(s.phase==='finished') {
      if(req.version>=s.version||!s.log.some(e=>e.device===device))stale();
      ignored=true;
    } else {
      if(s.version!==req.version)stale();
      if(c.kind==='accept'||c.kind==='decline') {
        if(!s.offer||s.offer.to!==device||s.offer.until<=now)stale();
        if(c.kind==='accept')s.device=device;
        delete s.offer;
      } else if(c.kind==='recover') {
        if(!s.released||enrolled(db,owner,s.device,now))stale();
        s.device=device;delete s.released;
      } else {
        if(s.device!==device||s.released)reject('This timer is controlled on another device.');
        if(time<s.since)reject('Check the clock. This action predates the active interval.');
        const elapsed=focusElapsed(s,time);
        const ended=s.limit>0&&elapsed>=s.limit;
        if(c.kind==='offer') {
          if(c.to===device||s.offer||!enrolled(db,owner,c.to,now)) reject('Choose another signed-in device.');
          s.offer={to:c.to,until:now+2*minute};
        } else if(c.kind==='cancel') {
          if(!s.offer)stale();
          delete s.offer;
        } else if(c.kind==='pause') {
          if(s.paused||ended)stale();
          s.spent=elapsed;s.since=time;s.paused=true;
        } else if(c.kind==='resume') {
          if(!s.paused||ended)stale();
          s.since=time;s.paused=false;
        } else if(c.kind==='extend') {
          if(!s.limit||s.limit+c.minutes*minute>1440*minute)reject('Choose a shorter extension.');
          s.limit+=c.minutes*minute;s.spent=elapsed;s.since=time;
        } else if(c.kind==='checkpoint'||c.kind==='advance'||c.kind==='finish') {
          s.progress=c.progress;s.next=c.next;
          if(c.kind==='checkpoint') {
            // Checkpoints are private session content. They never close an
            // interval, add time, change the task or log a user’s words.
            const saved={id:req.operation,device,phase:s.phase,elapsed,at:time,progress:c.progress,next:c.next};
            s.checkpoints=[...(s.checkpoints??[]),saved].slice(-40);
          } else {
            if(c.kind!=='finish'&&s.intervals.length>=240)reject('Finish this session before adding more intervals.');
            s.intervals.push({phase:s.phase,elapsed,at:time,progress:c.progress,next:c.next});
            s.spent=0;s.since=time;s.paused=false;
            if(c.kind==='finish') {
              s.phase='finished';s.paused=true;s.limit=0;delete s.offer;
            } else if(s.phase==='work') {
              s.completed++;
              const long=s.completed%s.program.cycles===0;
              s.phase=long?'longBreak':'shortBreak';
              s.limit=(long?s.program.long:s.program.short)*minute;
            } else {
              s.phase='work';s.limit=s.program.work*minute;
            }
          }
        }
      }
      s.version++;
    }
  }
  journal(s,ignored?'late-'+c.kind:c.kind,now,device,req.operation);
  write(db,owner,s,now);
  return {...receipt,space:s.program.space,focus:req.id,focusVersion:s.version,...(ignored&&{ignored:true})};
}
