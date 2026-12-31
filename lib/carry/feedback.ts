import { randomUUID } from 'node:crypto';
import type { Database } from './database.ts';
import type { Note, Receipt } from './contract.ts';
import type { Anchor, Command, Thread } from './sharing.ts';
import { isText, shifted } from './document.ts';
import { CarryError, missing, stale } from './problem.ts';

export function noteThreads(db:Database,owner:string,note:string) {
  return db.all<{detail:string}>('SELECT detail FROM feedback_threads WHERE owner=? AND note=? ORDER BY rowid',owner,note)
    .map(row=>JSON.parse(row.detail) as Thread);
}
function store(db:Database,owner:string,t:Thread) {
  db.run(`INSERT INTO feedback_threads VALUES(?,?,?,?) ON CONFLICT(owner,note,id)
    DO UPDATE SET detail=excluded.detail`,owner,t.note,t.id,JSON.stringify(t));
}
function validate(note:Note,a:Anchor) {
  const block=note.blocks.find(b=>b.id===a.block);
  if(note.revision!==a.revision||!block||!isText(block)||a.start>=a.end||a.end>block.text.length||
    block.text.slice(a.start,a.end)!==a.quote||!a.quote.trim()||!a.quote.isWellFormed())
    throw new CarryError(409,'passage_changed','The selected passage changed. Read the current version and select it again.');
  return a;
}
export function moveThreads(db:Database,owner:string,before:Note|undefined,next:Note,at:number) {
  if(!before) return;
  for(const thread of noteThreads(db,owner,next.id)) {
    const old=thread.anchor;
    if(thread.space!==next.space) {
      thread.space=next.space;
      thread.publish=false;
    }
    if(!old.detached) {
      const previous=before.blocks.find(b=>b.id===old.block);
      const current=next.blocks.find(b=>b.id===old.block);
      const range=previous&&isText(previous)&&current&&isText(current)&&
        shifted(previous.text,current.text,old.start,old.end);
      if(range) thread.anchor={...old,...range,revision:next.revision};
      else {
        thread.anchor={...old,detached:true};
        thread.version++;
        thread.history.push({by:'Carry',at,label:'Wording changed · choose a new passage'});
      }
    }
    store(db,owner,thread);
  }
}
type Change=Extract<Command,{kind:'question'|'reply'|'correct'|'status'|'reattach'}>;
export function comment(db:Database,owner:string,by:string,note:Note,visible:Thread[],cmd:Change,info:Receipt,isOwner:boolean) {
  const {at}=info;
  const denied=()=>new CarryError(403,'thread_role','Only the project owner can do this. Your own replies are still editable.');
  const event=(label:string)=>({at,by,label});
  let thread:Thread;
  let label:string;
  if(cmd.kind==='question') {
    if(!isOwner&&(cmd.imported||!cmd.publish)) throw denied();
    if(cmd.imported?.when&&cmd.imported.when>at+60_000)
      throw new CarryError(400,'timestamp','Choose the original date or leave it unknown.');
    const anchor=validate(note,cmd.anchor);
    label=cmd.imported?'Imported a question':'Asked a question';
    thread={id:randomUUID(),note:note.id,space:note.space,anchor,version:1,resolved:false,publish:cmd.publish,
      messages:[{id:randomUUID(),at,by,text:cmd.text,imported:cmd.imported}],
      history:[{...event(label),anchor}]};
  } else {
    const current=visible.find(t=>t.id===cmd.thread);
    if(!current) missing();
    thread=current;
    if('version' in cmd && thread.version!==cmd.version)
      throw new CarryError(409,'thread_changed','Another participant updated this thread. Read the latest decision before trying again.');
    switch(cmd.kind) {
      case 'reply':
        label='Replied to a question';
        thread.messages.push({id:randomUUID(),at,by,text:cmd.text});
        break;
      case 'correct': {
        const message=thread.messages.find(m=>m.id===cmd.message);
        if(!message||message.by!==by||message.imported) throw denied();
        (message.corrections??=[]).push({at,text:cmd.text});
        label='Corrected own message';
        break;
      }
      case 'status':
        if(thread.resolved===cmd.resolved) stale();
        thread.resolved=cmd.resolved;
        label=cmd.resolved?'Resolved question':'Reopened question';
        break;
      case 'reattach':
        if(!isOwner) throw denied();
        thread.anchor=validate(note,cmd.anchor);
        label='Reattached question';
        break;
    }
    thread.history.push({...event(label),...(cmd.kind==='reattach'&&{anchor:thread.anchor})});
    thread.version++;
  }
  store(db,owner,thread);
  return {receipt:{...info,note:note.id,space:note.space,thread:thread.id},label};
}
