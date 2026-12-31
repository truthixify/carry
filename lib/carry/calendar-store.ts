import type { Database } from './database.ts';
import type { Receipt } from './contract.ts';
import type { Session } from './identity.ts';
import { DateTime } from 'luxon';
import { canonical } from './document.ts';
import { passage } from './passages.ts';
import type { MemoryPolicy } from './memory.ts';
import { calendarInstant,scheduledStamp,sameStamp,type CalendarEntry,type CalendarValue,type CalendarWrite } from './calendar.ts';
import type { ProjectTask } from './projects.ts';
import { logActivity,project,requireActive,saveProject } from './library-store.ts';
import { CarryError,missing,stale } from './problem.ts';

type Row={space:string;version:number;data:string;previous:string|null};
type Command=CalendarWrite['command'];
const invalid=(message:string):never=>{throw new CarryError(400,'calendar',message);};

export function calendarItems(db:Database,owner:string):CalendarEntry[] {
  const hidden=new Set(db.all<{id:string}>('SELECT id FROM notes WHERE owner=? AND deleted!=0',owner).map(row=>row.id));
  return db.all<{data:string}>(`SELECT e.data FROM calendar_entries e
    LEFT JOIN project_settings p ON e.owner=p.owner AND e.space=p.space
    WHERE e.owner=? AND coalesce(p.state,'active')='active' AND e.data IS NOT NULL
    ORDER BY e.changed DESC,e.id`,owner).map<CalendarEntry>(row=>JSON.parse(row.data))
    .filter(e=>![...e.segments,...e.exceptions].some(p=>p.value.note&&hidden.has(p.value.note)));
}
// Another device can import a replacement while the original series is
// removed. Restoring that original must not produce two active copies.
function checkImport(db:Database,owner:string,space:string,id:string,source:CalendarValue['source']) {
  if(source&&calendarItems(db,owner).some(other=>{
    const old=other.segments[0].value.source;
    return other.id!==id&&!other.removed&&other.space===space&&old?.calendar===source.calendar&&old.uid===source.uid;
  })) throw new CarryError(409,'duplicate','This event was already imported. Review the existing copy.');
}
function record(db:Database,owner:string,id:string) {
  return db.one<Row>('SELECT space,version,data,previous FROM calendar_entries WHERE owner=? AND id=?',owner,id);
}
function write(db:Database,owner:string,item:CalendarEntry,previous?:string|null) {
  const data=JSON.stringify(item);
  if(Buffer.byteLength(data)>256*1024)
    throw new CarryError(413,'calendar_size','This series is full. Start a new series to keep its earlier dates.');
  db.run(`INSERT INTO calendar_entries(owner,id,space,version,changed,data,previous) VALUES(?,?,?,?,?,?,?)
    ON CONFLICT(owner,id) DO UPDATE SET version=excluded.version,changed=excluded.changed,data=excluded.data,previous=excluded.previous`,
    owner,item.id,item.space,item.version,item.changed,data,previous??null);
}
function apply(item:CalendarEntry,c:Command,info:Receipt):void {
  if(c.kind==='set') {
    const {index,value,scope}=c;
    if((item.version===0||scope==='series')&&(index!==0||scope!=='series')) stale();
    const prior=item.segments[0]?.value;
    if(prior&&(prior.kind!==value.kind||prior.private!==value.private))
      invalid('Create a new entry to change the event type or privacy.');
    if(prior&&(prior.source?.uid!==value.source?.uid||prior.source?.calendar!==value.source?.calendar))
      invalid('An imported event cannot change its source.');
    if(prior?.source&&value.source&&value.source.sequence<prior.source.sequence) stale();
    if(scope!=='series'&&!sameStamp(scheduledStamp(item,index),c.original)) stale();
    if(scope==='series'&&c.original) invalid('Edit a series from its first date.');
    if(scope==='once') {
      if(!prior?.rule||value.rule||!c.original) invalid('Choose an occurrence of a repeating item.');
      item.exceptions=item.exceptions.filter(a=>a.index!==index);
      item.exceptions.push({index,value,original:c.original});
    } else if(scope==='future') {
      if(!prior?.rule) invalid('Only repeating items have future dates.');
      // The ordinal is independent of the displayed day, even when a class moves.
      item.segments=item.segments.filter(a=>a.index<index);
      item.segments.push({index,value});
      item.exceptions=item.exceptions.filter(part=>part.index!==index);
    } else {
      item.segments=[{index:0,value}];
    }
  } else if(c.kind==='status') {
    if(!sameStamp(scheduledStamp(item,c.index),c.original)) stale();
    const prior=item.history.findLast(event=>event.index===c.index);
    if(prior?.status===c.status&&prior.next===c.next) stale();
    item.history.push({index:c.index,original:c.original,status:c.status,next:c.next,at:info.at});
  } else if(c.kind==='remove') {
    item.removed=true;
  }
}
function validateLinks(db:Database,owner:string,space:string,id:string,v:CalendarValue,tasks:ProjectTask[]) {
  if(v.note&&!db.one('SELECT 1 FROM notes WHERE owner=? AND id=? AND space=? AND deleted=0',owner,v.note,space)) missing();
  const available=new Set(tasks.map(t=>t.id));
  for(const related of [v.task,v.parent,...v.needs]) {
    if(related&&!available.has(related)) missing();
    if(related===id) invalid('A task cannot depend on itself.');
  }
  if(v.kind==='task'&&v.task) invalid('Choose a work session to link another task.');
  if(v.kind==='task'&&(v.parent||v.needs.length)) {
    const byID=new Map(calendarItems(db,owner).filter(e=>e.space===space&&!e.removed).map(e=>[e.id,e.segments[0].value]));
    const waiting=v.parent?[...v.needs,v.parent]:[...v.needs],seen=new Set<string>();
    while(waiting.length) {
      const key=waiting.pop()!;
      if(key===id) invalid('These dependencies would form a loop.');
      if(seen.has(key)) continue;
      seen.add(key);
      const existing=byID.get(key);
      if(existing) waiting.push(...existing.needs,...(existing.parent?[existing.parent]:[]));
    }
  }
}
function checkReviewedMove(db:Database,client:Session,request:CalendarWrite,item:CalendarEntry,now:number) {
  const {assistant:plan,command:c}=request;
  if(!plan)return;
  if(client.label==='Web'||!request.basis||c.kind!=='set'||!c.version||item.removed||c.scope==='future'||c.value.rule)stale();
  const raw=db.one<{detail:string}>('SELECT detail FROM memory_policy WHERE owner=?',client.owner);
  const policy:MemoryPolicy|undefined=raw?JSON.parse(raw.detail):undefined;
  if(plan.policy!==(policy?.version??0)||policy?.excluded.includes(c.space))
    throw new CarryError(409,'changed','Your project access or memory settings changed. Review this move again.');
  const tomorrow=DateTime.fromMillis(now,{zone:plan.zone}).plus({days:1}).toISODate();
  const proposed=calendarInstant(c.value.start);
  if(plan.reviewed>now+60_000||now-plan.reviewed>15*60_000||plan.day!==tomorrow||
    c.value.start.minute===undefined||!Number.isFinite(proposed)||
    DateTime.fromMillis(proposed,{zone:plan.zone}).toISODate()!==tomorrow)stale();
  const series=item.segments.findLast(part=>part.index<=c.index);
  const repeated=!!item.segments[0]?.value.rule||item.segments.length>1;
  const stamp=scheduledStamp(item,c.index);
  if(!stamp||!series||repeated!==(c.scope==='once'))stale();
  const change=item.exceptions.find(v=>v.index===c.index)?.value;
  const current=change??series.value;
  const status=item.history.findLast(v=>v.index===c.index)?.status;
  if(current.fixed||current.private||status&&status!=='open'||!['session','task','routine'].includes(current.kind))stale();
  const shifted=(v:CalendarValue['due'])=>{
    if(!v||change)return v;
    const origin=DateTime.fromISO(series.value.start.day,{zone:'UTC'});
    const offset=DateTime.fromISO(stamp.day,{zone:'UTC'}).diff(origin,'days').days;
    return {...v,day:DateTime.fromISO(v.day,{zone:'UTC'}).plus({days:offset}).toISODate()!};
  };
  const approved:CalendarValue={...current,start:c.value.start,minutes:c.value.minutes};
  delete approved.rule;
  if(current.available)approved.available=shifted(current.available);
  if(current.due)approved.due=shifted(current.due);
  if(canonical(approved)!==canonical(c.value)||approved.available&&calendarInstant(approved.available)>proposed||
     approved.due&&calendarInstant(approved.due,true)<proposed+approved.minutes*60_000)stale();
}

export function changeCalendar(db:Database,client:Session,req:CalendarWrite,seq:number,info:Receipt):Receipt {
  const {owner}=client,c=req.command;
  requireActive(db,owner,c.space);
  // A suggestion was made around the entire busy schedule. Compare inside
  // the write transaction, after replay lookup, including newly added events.
  if(req.basis) {
    const active=calendarItems(db,owner).filter(entry=>!entry.removed);
    if(active.length!==Object.keys(req.basis).length||active.some(entry=>req.basis?.[entry.id]!==entry.version))
      throw new CarryError(409,'changed','The calendar changed. Check the new commitments before replanning.');
  }
  const row=record(db,owner,c.id);
  if(row&&row.space!==c.space) missing();
  if((row?.version??0)!==c.version||!row&&c.kind!=='set') stale();
  const p=project(db,owner,c.space),tasks=p.details.tasks;
  let item:CalendarEntry=row?JSON.parse(row.data):{id:c.id,space:c.space,version:0,segments:[],exceptions:[],history:[],changed:info.at};
  checkReviewedMove(db,client,req,item,info.at);
  const task=tasks.find(t=>t.id===c.id);
  if(c.kind==='undo') {
    if(!row?.previous||item.last!==c.change) stale();
    // Undo a split in one transaction. A revised continuation must never
    // disappear when another device undoes only the original time change.
    if(c.companion) {
      const other=record(db,owner,c.companion);
      if(!other||other.space!==c.space||other.version!==1||c.companion===c.id) stale();
      const follow:CalendarEntry=JSON.parse(other.data);
      const value=follow.segments[0]?.value,first=item.segments[0]?.value;
      if(!value||!first||follow.removed||value.kind!=='session'||value.private||value.source||value.rule||
         value.title!==first.title||value.note!==first.note||value.task!==(first.kind==='task'?item.id:first.task)) stale();
      follow.removed=true;follow.changed=info.at;follow.version++;
      write(db,owner,follow,other.data);
    }
    item=JSON.parse(row.previous);
    if(item.id!==c.id||item.space!==c.space) stale();
    checkImport(db,owner,c.space,c.id,item.segments[0]?.value.source);
    for(const s of [...item.segments,...item.exceptions]) validateLinks(db,owner,c.space,c.id,s.value,tasks);
    delete item.last;
  } else {
    if(item.removed) stale();
    if(c.kind==='set') {
      if(c.existingTask&&(row||!task)) stale();
      if(task&&!row&&(!c.existingTask||c.value.kind!=='task'||c.value.private||c.existingTask.title!==task.title||
          c.existingTask.note!==task.note||c.existingTask.due!==task.due||task.done||
          c.existingTask.source&&canonical(c.existingTask.source)!==canonical(task.source)))
        throw new CarryError(409,'changed','Review the current task before adding it to the calendar.');
      if(c.value.kind==='task'&&row&&c.scope!=='once'&&!!item.segments[0].value.rule!==!!c.value.rule)
        invalid('Use a separate series for repeating work.');
      if(c.value.kind==='task'&&c.value.rule&&task) invalid('Use a separate routine for repeating work.');
      if(!row||c.index===0&&c.scope!=='once')
        checkImport(db,owner,c.space,c.id,c.value.source);
      validateLinks(db,owner,c.space,c.id,c.value,tasks);
      if(!row) {
        const size=db.one<{count:number}>('SELECT count(*) AS count FROM calendar_entries WHERE owner=?',owner)!;
        if(size.count>=4000) invalid('The calendar limit is 4,000 entries. Shorten the import or use a repeat rule.');
      }
    }
    apply(item,c,info);
    if(row) item.last=info.operation;
  }
  item.version=c.version+1;
  item.changed=info.at;
  const v=item.segments[0].value;
  if(v.kind==='task'&&!v.private&&!v.rule&&!item.removed) {
    if(!task&&c.version>0) stale();
    if(!task&&tasks.length>=1000) invalid('This project already has 1,000 tasks.');
    const updated:ProjectTask={id:item.id,title:v.title,note:v.note,due:v.due?.day,source:task?.source,
      ink:task?.note===v.note?task?.ink:undefined,
      done:item.history.findLast(h=>h.index===0)?.status==='done'};
    if(task) Object.assign(task,updated);
    else tasks.push(updated);
    saveProject(db,owner,p,seq);
  }
  write(db,owner,item,c.kind==='undo'?null:row?.data);
  const receipt={...info,space:c.space,calendar:c.id,calendarVersion:item.version,
    ...req.assistant&&c.kind==='set'&&{calendarIndex:c.index}};
  // The activity feed can be scoped to a project. Do not include commitment titles.
  if(!v.private) logActivity(db,owner,c.space,receipt,client.label,req.assistant?'Moved work with Ask Carry':c.kind==='status'?'Updated calendar progress':'Updated calendar');
  return receipt;
}

// Older task controls still operate on the same project task. Apply edits to
// its calendar record in the same database transaction and invalidate stale undo.
export function taskCalendarChange(db:Database,owner:string,space:string,task:ProjectTask,old:ProjectTask|undefined,at:number) {
  const row=record(db,owner,task.id);
  if(!row) return;
  if(row.space!==space||!old) stale();
  const item:CalendarEntry=JSON.parse(row.data),value=item.segments[0].value;
  if(value.kind!=='task'||value.rule||value.private) stale();
  // A verified revision-only citation refresh is a project edit. The
  // calendar does not store that citation. Rewriting the same time here
  // would erase Undo and make another device's schedule stale.
  if(!item.removed&&!task.done&&old.source&&task.source&&old.source.revision!==task.source.revision&&
      value.title===task.title&&value.note===task.note&&value.due?.day===task.due&&
      canonical({...old,source:{...old.source,revision:task.source.revision}})===canonical(task)) {
    const before=passage(db,owner,space,old.source),after=passage(db,owner,space,task.source);
    if(before.access==='project'&&after.access==='project'&&before.state==='older'&&after.state==='current'&&
        before.where===after.where&&before.excerpt?.match.trim()&&canonical(before.excerpt)===canonical(after.excerpt)) return;
  }
  value.title=task.title;
  value.note=task.note;
  if(task.due!==old.due) value.due=task.due?{...value.due,zone:value.due?.zone??value.start.zone,day:task.due}:undefined;
  if(task.done!==old.done)
    item.history.push({index:0,at,status:task.done?'done':'open',next:'',original:value.start});
  delete item.last;
  item.changed=at;item.version++;
  write(db,owner,item);
}
export function unlinkCalendarTask(db:Database,owner:string,space:string,id:string) {
  for(const entry of projectEntries(db,owner,space)) {
    if(entry.id===id&&entry.segments[0].value.kind==='task') {
      db.run('DELETE FROM calendar_entries WHERE owner=? AND space=? AND id=?',owner,space,id);
      continue;
    }
    let changed=!!entry.last&&!!record(db,owner,entry.id)?.previous?.includes(id);
    for(const {value} of [...entry.segments,...entry.exceptions]) {
      if(value.task===id) {delete value.task;changed=true;}
      if(value.parent===id) {delete value.parent;changed=true;}
      if(value.needs.includes(id)) {value.needs=value.needs.filter(v=>v!==id);changed=true;}
    }
    if(changed) {
      entry.version++;entry.changed=Date.now();delete entry.last;
      write(db,owner,entry);
    }
  }
}

function projectEntries(db:Database,owner:string,space:string):CalendarEntry[] {
  return db.all<{data:string}>('SELECT data FROM calendar_entries WHERE owner=? AND space=?',owner,space)
    .map(row=>JSON.parse(row.data));
}

export function unlinkCalendarNote(db:Database,owner:string,space:string,id:string) {
  for(const entry of projectEntries(db,owner,space)) {
    let changed=!!entry.last&&!!record(db,owner,entry.id)?.previous?.includes(id);
    for(const part of [...entry.segments,...entry.exceptions]) {
      if(part.value.note===id){delete part.value.note;changed=true;}
    }
    if(changed) {
      entry.version++;entry.changed=Date.now();delete entry.last;
      write(db,owner,entry);
    }
  }
}
