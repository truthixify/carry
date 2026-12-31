import type { Database } from './database.ts';
import type { Note, Receipt } from './contract.ts';
import type { Session } from './identity.ts';
import { type Checkpoint, type CheckpointRequest, type Position, type ResumeRequest, type ReturnPoint, excerpt } from './navigation.ts';
import { isAnnotation, isText, shifted } from './document.ts';
import { project, requireActive, logActivity } from './library-store.ts';
import { passage,requirePassage } from './passages.ts';
import { noteThreads } from './feedback.ts';
import { latestText } from './sharing.ts';
import { CarryError, stale, missing } from './problem.ts';

type Marker=Pick<Checkpoint,'id'|'device'|'at'|'space'>&{position:Position};
function current(db:Database,owner:string,space:string,note:string) {
  const row=db.one<{content:string}>(`SELECT content FROM versions v JOIN notes n
    ON n.owner=v.owner AND n.id=v.note AND n.revision=v.revision
    WHERE n.owner=? AND n.space=? AND n.id=? AND n.deleted=0`,owner,space,note);
  if(row) return JSON.parse(row.content) as Note;
}
function valid(text:string,start:number,end:number) {
  return start<=end&&end<=text.length&&end-start<=16000&&text.slice(0,start).isWellFormed()&&text.slice(start,end).isWellFormed();
}
function ask(db:Database,owner:string,n:Note,ref:Position['question']) {
  if(!ref) return;
  if(ref.kind==='annotation') {
    const q=n.blocks.find(b=>b.id===ref.id);
    if(q&&isAnnotation(q)&&q.style==='question'&&!q.resolved&&!q.detached) return q.text;
  } else {
    const thread=noteThreads(db,owner,n.id).find(t=>t.id===ref.id&&!t.resolved&&!t.anchor.detached);
    if(thread) return latestText(thread.messages[0]);
  }
}

export function mark(db:Database,client:Session,input:CheckpointRequest,seq:number,info:Receipt) {
  const {owner,space,position:pos}=input;
  requireActive(db,owner,space);
  const previous=db.one<{id:string}>('SELECT id FROM checkpoints WHERE owner=? AND space=?',owner,space);
  if(previous?.id!==input.previous)
    throw new CarryError(409,'checkpoint_changed','Another device saved a newer place. Check it before replacing it.');
  if(!pos) {
    if(!previous) stale();
    db.run('DELETE FROM checkpoints WHERE owner=? AND space=?',owner,space);
    logActivity(db,owner,space,info,client.label,'Cleared saved place');
    return {...info,space};
  }
  const n=current(db,owner,space,pos.note);
  if(!n) missing();
  const block=n.blocks.find(b=>b.id===pos.block);
  if(n.revision!==pos.revision||!block||!isText(block)||!valid(block.text,pos.start,pos.end))
    throw new CarryError(409,'section_changed','Choose a section from the latest saved note. Your unsent text stays on this device.');
  const p=project(db,owner,space);
  if(pos.task&&!p.details.tasks.some(t=>t.id===pos.task&&!t.done&&(!t.note||t.note===pos.note))) stale();
  if(pos.question&&!ask(db,owner,n,pos.question)) stale();
  if(pos.source) requirePassage(db,owner,space,pos.source);
  const stored:Marker={id:info.operation,device:client.label,at:info.at,space,position:pos};
  db.run(`INSERT INTO checkpoints VALUES(?,?,?,?,?,?) ON CONFLICT(owner,space)
    DO UPDATE SET id=excluded.id,note=excluded.note,sequence=excluded.sequence,detail=excluded.detail`,
    owner,space,info.operation,n.id,seq,JSON.stringify(stored));
  const receipt={...info,space,note:n.id,revision:n.revision};
  logActivity(db,owner,space,receipt,client.label,'Saved a place to continue');
  return receipt;
}

function resolve(db:Database,owner:string,stored:Marker,full=false):ReturnPoint {
  const {id,at,device,space,position}=stored;
  const p=project(db,owner,space);
  const basic={id,device,space,at,project:p.title};
  const gone=(state:Checkpoint['state'],reason:string):ReturnPoint=>({checkpoint:{...basic,state,reason}});
  if(p.state!=='active') return gone(p.state==='archived'?'archived':'removed',
    'This project is closed. Restore it in Archive & Trash to continue.');
  const n=current(db,owner,space,position.note);
  if(!n) return gone('removed','This note moved or was removed. Open its project or recover a draft in Sync & drafts.');
  const block=n.blocks.find(b=>b.id===position.block);
  const changed=()=>gone('changed','The passage changed. Open the project to review the latest note or recover a saved draft.');
  if(!block||!isText(block)) return changed();
  let range={start:position.start,end:position.end};
  if(n.revision!==position.revision) {
    const original=db.one<{content:string}>('SELECT content FROM versions WHERE owner=? AND note=? AND revision=?',
      owner,n.id,position.revision);
    const old=original&&JSON.parse(original.content) as Note|undefined;
    const then=old?.blocks.find(b=>b.id===position.block);
    if(!then||old?.space!==space||!isText(then)) return changed();
    const {start,end}=position;
    // A bare cursor has no quoted text to compare. Preserve it only when
    // the surrounding prefix or suffix still locates the same boundary.
    const moved=start!==end?shifted(then.text,block.text,start,end):
      then.text===block.text||start>0&&block.text.startsWith(then.text.slice(0,start))?{start,end}:
      end<then.text.length&&block.text.endsWith(then.text.slice(end))?
        {start:block.text.length-then.text.length+start,end:block.text.length-then.text.length+end}:undefined;
    if(!moved) return changed();
    range=moved;
  }
  if(!valid(block.text,range.start,range.end)) return changed();
  const task=position.task&&p.details.tasks.find(t=>t.id===position.task&&!t.done)?.title;
  const question=ask(db,owner,n,position.question);
  const reason=[position.task&&!task?'The task ended or was removed.':'',
    position.question&&!question?'The question closed or changed.':''].filter(Boolean).join(' ')||'Ready to continue.';
  const result:ReturnPoint={checkpoint:{...basic,state:'ready',reason,task,question,title:n.title,
    section:block.text.slice(0,100),position:{...position,...range,revision:n.revision}}};
  if(full) {
    result.excerpt=excerpt(block.text,range.start,range.end,150);
    if(position.source) result.passage=passage(db,owner,space,position.source);
  }
  return result;
}
export function checkpoints(db:Database,owner:string) {
  const rows=db.all<{detail:string}>(`SELECT c.detail FROM checkpoints c LEFT JOIN project_settings p
    ON c.owner=p.owner AND c.space=p.space WHERE c.owner=? AND coalesce(p.state,'active')='active'
    ORDER BY c.sequence DESC`,owner);
  return rows.map(r=>resolve(db,owner,JSON.parse(r.detail)).checkpoint);
}
export function resume(db:Database,request:ResumeRequest) {
  const {owner,space,checkpoint}=request;
  const marker=db.one<{detail:string}>('SELECT detail FROM checkpoints WHERE owner=? AND space=? AND id=?',owner,space,checkpoint);
  if(!marker) throw new CarryError(409,'checkpoint_changed','This place changed. Refresh the project to see the latest saved place.');
  return resolve(db,owner,JSON.parse(marker.detail),true);
}
