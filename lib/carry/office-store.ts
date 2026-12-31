import {randomUUID} from 'node:crypto';
import type {Database} from './database.ts';
import {digest,type Session} from './identity.ts';
import {canonical} from './document.ts';
import {focusElapsed,type FocusRecord} from './focus.ts';
import {allowedSpace} from './memory-source.ts';
import {CarryError,missing,stale} from './problem.ts';
import {answerFrom,phrase,type OfficeCommand,type OfficeReply,type OfficeRequest,type OfficeRoom,type OfficeStudio,
        type Published,type VisitorPage} from './office.ts';
import {inboxFor,moderate,myQuestions,recheck,removeQuestion,review} from './office-review.ts';

const day=86_400_000;
type Room=Omit<OfficeRoom,'title'|'open'>&{owner:string;code:string|null;board:string|null};
type Visitor=Extract<OfficeCommand,{code:string}>;
type Mutation=Extract<OfficeCommand,{operation:string}>;
type Ask=Extract<OfficeCommand,{kind:'ask'}>;
function detail(r:Room):Published|undefined {return r.board?JSON.parse(r.board):undefined}
function active(r:Room,now:number) {
  const value=detail(r);
  if(!value||r.state!=='active'||!r.code||r.expires<=now)missing();
  return value;
}
function roomFor(db:Database,owner:string,id:string) {
  const r=db.one<Room>('SELECT * FROM office_rooms WHERE owner=? AND id=?',owner,id);
  if(!r||!allowedSpace(db,owner,r.space))missing();
  return r;
}
function listItem(db:Database,r:Room):OfficeRoom {
  const {id,space,version,edition,state,expires}=r;
  const open=db.one<{n:number}>("SELECT count(*) n FROM office_groups WHERE room=? AND state NOT IN ('sent','declined')",id)!.n;
  return {id,space,version,edition,state,expires,open,title:detail(r)?.title??'Withdrawn office hours'};
}
function studio(db:Database,r:Room,now:number):OfficeStudio {
  return {...listItem(db,r),code:r.state==='active'?r.code??undefined:undefined,
    board:detail(r),held:officeHeld(db,r.owner,now),...inboxFor(db,r.id)};
}
function retireContent(db:Database,room:string,wipeMembers:boolean) {
  db.run('DELETE FROM office_questions WHERE room=?',room);
  db.run('DELETE FROM office_groups WHERE room=?',room);
  if(wipeMembers)db.run('DELETE FROM office_members WHERE room=?',room);
  else db.run('DELETE FROM office_members WHERE room=? AND blocked=0 AND muted=0 AND reported=0',room);
}
export function leaveOffice(db:Database,actor:string) {
  for(const {room,id,owner} of db.all<{room:string;id:string;owner:string}>(`SELECT m.room,m.id,r.owner FROM office_members m
       JOIN office_rooms r ON r.id=m.room WHERE m.actor=?`,actor)){
    for(const q of db.all<{id:string}>('SELECT id FROM office_questions WHERE room=? AND member=?',room,id))removeQuestion(db,room,q.id,id);
    db.bump(owner);
  }
  db.run('DELETE FROM office_members WHERE actor=?',actor);
  db.run('DELETE FROM office_receipts WHERE actor=?',actor);
  db.run('DELETE FROM office_rooms WHERE owner=?',actor);
}
export function sweepOffice(db:Database,now=Date.now()){
  const dirty=new Set<string>();
  for(const r of db.all<Room>(`SELECT r.* FROM office_rooms r LEFT JOIN project_settings p ON r.space=p.space AND r.owner=p.owner
        WHERE (r.state IN ('active','paused') AND r.expires<=?) OR (r.state='active' AND coalesce(p.state,'active')!='active')`,now)) {
    const ended=r.expires<=now;
    if(ended)retireContent(db,r.id,false);
    db.run('UPDATE office_rooms SET code=NULL,state=?,version=version+1 WHERE id=?',ended?'expired':'paused',r.id);
    dirty.add(r.owner);
  }
  for(const q of db.all<{id:string;room:string;owner:string}>(`SELECT q.id,q.room,r.owner FROM office_questions q
    JOIN office_rooms r ON r.id=q.room WHERE q.expires<=?`,now)){
    removeQuestion(db,q.room,q.id);dirty.add(q.owner);
  }
  if(dirty.size){
    db.run(`DELETE FROM office_members WHERE muted=0 AND reported=0 AND blocked=0
      AND NOT EXISTS(SELECT 1 FROM office_questions WHERE member=office_members.id)`);
    for(const owner of dirty)db.bump(owner);
  }
  db.run('DELETE FROM office_receipts WHERE at<?',now-91*day);
}
export function officeHeld(db:Database,owner:string,now:number) {
  const row=db.one<{data:string}>('SELECT data FROM focus_sessions WHERE owner=? AND ended=0',owner);
  if(!row)return false;
  const f=JSON.parse(row.data) as FocusRecord;
  return f.phase==='work'&&!f.released&&!f.paused&&(f.limit===0||focusElapsed(f,now)<f.limit);
}
export function officeUpdates(db:Database,owner:string,now:number) {
  return db.all<{id:string;revision:number;space:string;expires:number}>(`SELECT g.id,g.revision,r.space,min(q.expires) expires
    FROM office_groups g JOIN office_rooms r ON r.id=g.room JOIN office_questions q ON q.team=g.id
    JOIN office_members m ON m.id=q.member
    WHERE r.owner=? AND r.state='active' AND r.expires>? AND q.state='queued' AND q.expires>?
    AND m.blocked=0 AND m.muted=0 GROUP BY g.id`,owner,now,now);
}

function recent(db:Database,actor:string,c:Mutation) {
  const row=db.one<{room:string;fingerprint:string}>('SELECT room,fingerprint FROM office_receipts WHERE actor=? AND operation=?',actor,c.operation);
  if(row&&row.fingerprint!==digest(canonical(c)))stale();
  return row?.room;
}
function remember(db:Database,actor:string,c:Mutation,r:Room,now:number) {
  db.run('INSERT INTO office_receipts VALUES(?,?,?,?,?)',actor,c.operation,r.id,digest(canonical(c)),now);
  db.bump(r.owner);
}
function publish(db:Database,owner:string,c:Extract<OfficeCommand,{kind:'publish'}>,now:number) {
  if(!allowedSpace(db,owner,c.space))missing();
  const r=db.one<Room>('SELECT * FROM office_rooms WHERE id=?',c.room);
  if((r?.version??0)!==c.version||r&&(r.owner!==owner||r.space!==c.space||r.state==='revoked'))stale();
  if(c.value.expires<=now+60_000||c.value.expires>now+90*day)
    throw new CarryError(422,'expiry','Choose a time between one minute and 90 days from now.');
  if(!r&&db.one<{n:number}>("SELECT count(*) n FROM office_rooms WHERE owner=? AND state!='revoked'",owner)!.n>=30)
    throw new CarryError(409,'limit','Withdraw an earlier publication before starting another.');
  const board=JSON.stringify({...c.value,edition:(r?.edition??0)+1});
  if(!r){
    db.run("INSERT INTO office_rooms VALUES(?,?,?,1,1,'active',?,?,?)",c.room,owner,c.space,c.value.expires,randomUUID(),board);
  }else{
    retireContent(db,r.id,false);
    db.run(`UPDATE office_rooms SET version=version+1,edition=edition+1,state='active',expires=?,code=?,board=? WHERE id=?`,
      c.value.expires,randomUUID(),board,c.room);
  }
  return roomFor(db,owner,c.room);
}

function newGroup(db:Database,room:string,c:Ask) {
  const key=digest(JSON.stringify([c.personal,phrase(c.question)]));
  const similar=db.one<{id:string}>(`SELECT g.id FROM office_groups g
    WHERE g.room=? AND g.fingerprint=? AND g.state='open' AND
    (SELECT count(*) FROM office_questions q WHERE q.team=g.id)<50 ORDER BY g.rowid DESC LIMIT 1`,room,key);
  if(similar){
    db.run('UPDATE office_groups SET revision=revision+1 WHERE id=?',similar.id);
    return similar.id;
  }
  const id=randomUUID();
  db.run("INSERT INTO office_groups(id,room,fingerprint,revision,state) VALUES(?,?,?,1,'open')",id,room,key);
  return id;
}
function ask(db:Database,r:Room,board:Published,actor:string,member:string,c:Ask,now:number) {
  const direct=answerFrom(board,c.question,c.personal);
  const recentCopy=db.one<{body:string;state:string}>(`SELECT body,state FROM office_questions WHERE room=? AND member=?
    AND received>? ORDER BY received DESC,rowid DESC LIMIT 1`,r.id,member,now-45_000);
  if(recentCopy?.body===c.question&&recentCopy.state===(direct?'cited':'queued'))return;
  if(db.one<{n:number}>('SELECT count(*) n FROM office_receipts WHERE room=? AND actor=? AND at>?',r.id,actor,now-60_000)!.n>=6)
    throw new CarryError(429,'rate','Keep this question here. Try again in one minute.');
  if(db.one<{n:number}>('SELECT count(*) n FROM office_questions WHERE room=?',r.id)!.n>=250)
    throw new CarryError(429,'full','Keep this question. Try again after the owner makes room.');
  const expires=Math.min(r.expires,now+Math.min(c.days,board.days)*day);
  db.run(`INSERT INTO office_questions(id,room,member,received,expires,body,team,state,reply,source,fact,sent)
          VALUES(?,?,?,?,?,?,?,?,?,?,?,?)`,randomUUID(),r.id,member,now,expires,c.question,
    direct?null:newGroup(db,r.id,c),direct?'cited':'queued',direct?.statement??null,direct?.source??null,direct?.id??null,direct?now:null);
}
function visit(db:Database,actor:string,c:Visitor,now:number):VisitorPage {
  const r=db.one<Room>('SELECT * FROM office_rooms WHERE code=?',c.code);
  if(!r||r.owner===actor||!allowedSpace(db,r.owner,r.space))missing();
  const board=active(r,now);
  let member=db.one<{id:string;blocked:number}>('SELECT id,blocked FROM office_members WHERE room=? AND actor=?',r.id,actor);
  if(member?.blocked)missing();
  if(c.kind!=='visit'){
    if(c.edition!==board.edition)stale();
    const prior=recent(db,actor,c);
    if(prior&&prior!==r.id)stale();
    if(!prior){
      if(c.kind==='ask'){
        if(!member){
          const id=randomUUID();
          db.run("INSERT INTO office_members VALUES(?,?,?,1,?,0,0,0)",r.id,actor,id,'Visitor '+id.slice(0,8));
          member={id,blocked:0};
        }
        ask(db,r,board,actor,member.id,c,now);
      } else {
        if(!member)missing();
        if(c.kind==='forget')removeQuestion(db,r.id,c.question,member.id);
        else {
          const result=db.run('UPDATE office_questions SET flag=1 WHERE room=? AND id=? AND member=?',r.id,c.question,member.id);
          if(!result.changes)missing();
        }
      }
      remember(db,actor,c,r,now);
    }
  }
  return {code:c.code,board,own:member?myQuestions(db,r.id,member.id):[]};
}
export function officeAction(db:Database,client:Session,req:OfficeRequest,now=Date.now()):OfficeReply {
  const {owner,device}=client,c=req.command;
  if(owner!==req.owner||client.label==='Web')missing();
  const out:OfficeReply={owner,device,at:now,operation:'operation' in c?c.operation:undefined};
  if('code' in c)return {...out,visit:visit(db,owner,c,now)};
  if(c.kind==='list'){
    const rows=db.all<Room>("SELECT * FROM office_rooms WHERE owner=? AND state!='revoked' ORDER BY rowid DESC",owner);
    return {...out,rooms:rows.filter(r=>allowedSpace(db,owner,r.space)).map(r=>listItem(db,r))};
  }
  if(c.kind==='locate'){
    const g=db.one<{room:string}>('SELECT room FROM office_groups WHERE id=? AND revision=?',c.group,c.revision);
    if(!g||!officeUpdates(db,owner,now).some(x=>x.id===c.group&&x.revision===c.revision))missing();
    return {...out,studio:studio(db,roomFor(db,owner,g.room),now)};
  }
  if(c.kind==='studio')return {...out,studio:studio(db,roomFor(db,owner,c.room),now)};
  const old=recent(db,owner,c);
  if(old)return {...out,studio:studio(db,roomFor(db,owner,old),now)};
  const r=c.kind==='publish'?publish(db,owner,c,now):roomFor(db,owner,c.room);
  if(c.kind!=='publish'){
    if(r.version!==c.version||r.state==='revoked')stale();
    if(c.kind==='revoke'){
      retireContent(db,r.id,true);
      db.run("UPDATE office_rooms SET state='revoked',version=version+1,code=NULL,board=NULL WHERE id=?",r.id);
    }else if(c.kind==='pause'){
      active(r,now);
      db.run("UPDATE office_rooms SET state='paused',version=version+1,code=NULL WHERE id=?",r.id);
    }else if(c.kind==='remove')removeQuestion(db,r.id,c.question);
    else if(c.kind==='moderate')moderate(db,r.id,c);
    else review(db,r.id,active(r,now),c,now);
  }
  remember(db,owner,c,r,now);
  return {...out,studio:studio(db,roomFor(db,owner,r.id),now)};
}
