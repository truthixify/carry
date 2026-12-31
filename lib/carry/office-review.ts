import {randomUUID} from 'node:crypto';
import type {Database} from './database.ts';
import {digest} from './identity.ts';
import {CarryError,missing,stale} from './problem.ts';
import type {OfficeCommand,OfficeGroup,OfficeQuestion,Participant,Published,VisitorAnswer} from './office.ts';

type Result={id:string;received:number;expires:number;body:string;state:VisitorAnswer['state'];
  reply:string|null;source:string|null;fact:string|null;sent:number|null;flag:number;member:string;team:string|null};
type Member={id:string;version:number;label:string;blocked:number;muted:number;reported:number};
type Team={id:string;revision:number;state:OfficeGroup['state'];answer:string|null;source:string|null;
  approved:number|null;approval:string|null;fingerprint:string};
export type Decision=Extract<OfficeCommand,{group:string;recipients:string[]}>;

export function ownAnswer(q:Result):VisitorAnswer {
  return {id:q.id,at:q.received,expires:q.expires,question:q.body,state:q.state,
    reply:q.reply??undefined,source:q.source??undefined,fact:q.fact??undefined,sent:q.sent??undefined,flag:!!q.flag};
}
export function inboxFor(db:Database,room:string) {
  const members:Participant[]=db.all<Member>('SELECT id,version,label,blocked,muted,reported FROM office_members WHERE room=? ORDER BY rowid',room)
    .map(m=>({id:m.id,version:m.version,label:m.label,blocked:!!m.blocked,muted:!!m.muted,reported:!!m.reported}));
  const groups:OfficeGroup[]=db.all<Team>('SELECT * FROM office_groups WHERE room=? ORDER BY rowid DESC',room)
    .map(g=>({id:g.id,revision:g.revision,state:g.state,answer:g.answer??undefined,source:g.source??undefined,
                 approved:g.approved??undefined,questions:[]}));
  const byID=new Map(groups.map(g=>[g.id,g])),individual:OfficeQuestion[]=[];
  for(const q of db.all<Result>('SELECT * FROM office_questions WHERE room=? ORDER BY received,rowid',room)){
    const item={...ownAnswer(q),member:q.member,group:q.team??undefined};
    if(q.team)byID.get(q.team)?.questions.push(item);else individual.push(item);
  }
  return {members,groups,individual};
}
export function myQuestions(db:Database,room:string,member:string) {
  return db.all<Result>('SELECT * FROM office_questions WHERE room=? AND member=? ORDER BY received DESC,rowid DESC',room,member)
      .map(ownAnswer);
}
function pending(db:Database,room:string,team:string){
  return db.all<{id:string;member:string;blocked:number;expires:number}>(`SELECT q.id,q.member,m.blocked,q.expires
    FROM office_questions q JOIN office_members m ON q.member=m.id AND q.room=m.room
    WHERE q.room=? AND q.team=? AND q.state='queued' ORDER BY q.id`,room,team);
}
export function recheck(db:Database,room:string,team:string) {
  const waiting=pending(db,room,team);
  if(!waiting.length){
    if(db.one('SELECT id FROM office_questions WHERE room=? AND team=?',room,team)){
      db.run("UPDATE office_groups SET revision=revision+1,state='sent',approval=NULL WHERE room=? AND id=? AND state!='declined'",room,team);
    }else db.run('DELETE FROM office_groups WHERE room=? AND id=?',room,team);
    return;
  }
  db.run(`UPDATE office_groups SET revision=revision+1,approved=NULL,approval=NULL,
    state=CASE WHEN answer IS NULL THEN 'open' ELSE 'draft' END WHERE room=? AND id=?`,room,team);
}
export function removeQuestion(db:Database,room:string,question:string,member?:string) {
  const row=db.one<{member:string;team:string|null}>('SELECT member,team FROM office_questions WHERE room=? AND id=?',room,question);
  if(!row||member!==undefined&&row.member!==member)missing();
  db.run('DELETE FROM office_questions WHERE room=? AND id=?',room,question);
  if(row.team)recheck(db,room,row.team);
}

export function moderate(db:Database,room:string,c:Extract<OfficeCommand,{kind:'moderate'}>) {
  const m=db.one<Member>('SELECT * FROM office_members WHERE room=? AND id=?',room,c.member);
  if(!m)missing();
  if(m.version!==c.base)stale();
  switch(c.choice){
    case 'block':m.blocked=1;break;
    case 'unblock':m.blocked=0;break;
    case 'mute':m.muted=1;break;
    case 'unmute':m.muted=0;break;
    case 'report':m.reported=1;break;
    case 'clear':m.reported=0;break;
  }
  db.run('UPDATE office_members SET version=version+1,blocked=?,muted=?,reported=? WHERE room=? AND id=?',
    m.blocked,m.muted,m.reported,room,c.member);
  for(const q of db.all<{team:string}>(`SELECT DISTINCT team FROM office_questions
       WHERE room=? AND member=? AND team IS NOT NULL AND state='queued'`,room,m.id))recheck(db,room,q.team);
}

function same(ids:string[],other:string[]) {return ids.length===other.length&&ids.every(id=>other.includes(id))}
function approval(g:Team,board:Published,targets:{id:string;member:string}[]) {
  return digest(JSON.stringify([board.edition,g.id,g.answer,g.source,targets.map(t=>[t.id,t.member])]));
}

export function review(db:Database,room:string,board:Published,c:Decision,now:number) {
  const g=db.one<Team>('SELECT * FROM office_groups WHERE room=? AND id=?',room,c.group);
  if(!g)missing();
  if(g.revision!==c.revision)stale();
  const all=pending(db,room,g.id);
  const choice=all.filter(q=>c.recipients.includes(q.id));
  if(choice.length!==c.recipients.length||choice.some(q=>q.expires<=now))stale();
  const whole=same(all.map(q=>q.id),c.recipients);
  if(!whole&&(c.kind==='approve'||c.kind==='send'))stale();
  if(c.kind==='split'&&whole)throw new CarryError(422,'scope','Select a smaller group to split.');
  if(c.kind==='split'||c.kind==='draft'||c.kind==='decline'){
    if(c.kind==='draft'&&c.source&&!board.facts.some(f=>f.id===c.source))stale();
    const hasSent=db.one("SELECT 1 FROM office_questions WHERE room=? AND team=? AND state!='queued'",room,g.id);
    const split=!whole||!!hasSent;
    const id=split?randomUUID():g.id;
    if(split){
      db.run("INSERT INTO office_groups(id,room,fingerprint,revision,state) VALUES(?,?,?,0,'open')",id,room,'split/'+id);
      for(const q of choice)db.run('UPDATE office_questions SET team=? WHERE room=? AND id=?',id,room,q.id);
      recheck(db,room,g.id);
    }
    const status=c.kind==='decline'?'declined':c.kind==='draft'?'draft':'open';
    db.run('UPDATE office_groups SET state=?,answer=?,source=?,approved=NULL,approval=NULL,revision=revision+1 WHERE room=? AND id=?',
        status,c.kind==='draft'?c.answer:null,c.kind==='draft'?c.source??null:null,room,id);
    if(c.kind==='decline')db.run("UPDATE office_questions SET state='declined',sent=? WHERE room=? AND team=? AND state='queued'",now,room,id);
    return;
  }
  if(!g.answer||choice.some(q=>q.blocked))throw new CarryError(409,'scope','Review the recipients. Separate blocked questions before approving.');
  const source=g.source?board.facts.find(f=>f.id===g.source):undefined;
  if(g.source&&!source)stale();
  if(c.kind==='approve'){
    if(g.state!=='draft')stale();
    db.run("UPDATE office_groups SET state='approved',revision=revision+1,approved=?,approval=? WHERE room=? AND id=?",
        now,approval(g,board,all),room,g.id);return;
  }
  if((g.state!=='approved'&&g.state!=='partial')||g.approval!==approval(g,board,all))stale();
  // The visitor's signed-in inbox is the delivery endpoint. Conditional
  // writes and the exact approved set prevent a retry sending a second copy.
  for(const q of all){
    db.run(`UPDATE office_questions SET state='answered',sent=?,reply=?,source=?,fact=? WHERE id=? AND team=? AND room=?
      AND state='queued' AND expires>? AND EXISTS(
        SELECT 1 FROM office_members m JOIN office_rooms r ON r.id=m.room
        WHERE m.id=office_questions.member AND m.room=office_questions.room AND m.blocked=0
        AND r.state='active' AND r.edition=? AND r.expires>?)`,
      now,g.answer,source?.source??'Reply from the owner',source?.id??null,q.id,g.id,room,now,board.edition,now);
  }
  const remaining=pending(db,room,g.id);
  db.run('UPDATE office_groups SET state=?,approval=?,revision=revision+1 WHERE room=? AND id=?',
    remaining.length?'partial':'sent',remaining.length?approval(g,board,remaining):null,room,g.id);
}
