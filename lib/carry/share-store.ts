import { randomUUID } from 'node:crypto';
import type { Database } from './database.ts';
import type { Receipt, Review, Write } from './contract.ts';
import type { Session } from './identity.ts';
import type { Collaboration, Command } from './sharing.ts';
import { comment } from './feedback.ts';
import { isText } from './document.ts';
import { logActivity, requireActive } from './library-store.ts';
import { badge, grant, grants, noteRevision, openScope, permission, planShare, storeGrant, threadsFor, type Grant } from './share-scope.ts';
import { takeOwnership } from './ownership.ts';
import { CarryError, stale } from './problem.ts';

type MemberCommand=Extract<Command,{kind:'invite'|'respond'|'role'|'withdraw'|'leave'}>;
function membership(db:Database,client:Session,c:MemberCommand,seq:number,info:Receipt) {
  const actor=client.owner;
  let g:Grant;
  let label:string;
  if(c.kind==='invite') {
    const {plan,contact,existing}=planShare(db,client,c.scope);
    if(plan.proof!==c.proof) stale();
    const {role,space,expires,note}=c.scope;
    const related=grants(db,actor,space).filter(row=>row.owner===actor&&['invited','joined'].includes(row.state));
    if(related.some(row=>role==='transfer'?row.plan.scope.role==='transfer':
       row.recipient===contact&&row.plan.scope.role!=='transfer'&&
       (!note||!row.plan.scope.note||row.plan.scope.note===note)))
      throw new CarryError(409,'already_shared','Review existing invitations and access before adding another.');
    if(related.length>=100) throw new CarryError(409,'share_limit','Review earlier invitations before adding another.');
    g={id:randomUUID(),owner:actor,recipient:contact,space,state:'invited',expires,version:1,plan,since:info.at,existing};
    label=role==='transfer'?'Offered project ownership':'Invited '+role+' · awaiting acceptance';
    db.bump(contact);
  } else {
    g=grant(db,c.access,actor);
    const sender=g.owner===actor;
    const ownerSeq=sender?seq:db.bump(g.owner);
    if(sender) db.bump(g.recipient);
    switch(c.kind) {
      case 'respond':
        if(sender) permission();
        if(g.state!=='invited') stale();
        if(c.choice==='decline') {
          g.state='declined';label='Declined invitation';
        } else if(c.choice==='takeOwnership') {
          takeOwnership(db,client,g,seq,ownerSeq,info.at);
          g.state='transferred';label='Accepted ownership · previous access ended';
        } else {
          if(g.plan.scope.role==='transfer') permission();
          requireActive(db,g.owner,g.space);
          g.state='joined';label='Joined as '+g.plan.scope.role;
        }
        break;
      case 'role':
        if(!sender||g.state!=='joined'||g.plan.scope.role==='transfer') permission();
        if(c.role===g.plan.scope.role) stale();
        g.plan.scope.role=c.role;
        label='Changed role to '+c.role;
        break;
      case 'leave':
        if(sender) throw new CarryError(409,'needs_owner','Transfer ownership to an accepting recipient before leaving.');
        if(g.state!=='joined') stale();
        g.state='left';label='Left shared project';
        break;
      case 'withdraw':
        if(!sender) permission();
        label=g.state==='joined'?'Removed project access':'Withdrew invitation';
        g.state='withdrawn';
        break;
    }
    g.version++;
  }
  storeGrant(db,g);
  const owner=g.state==='transferred'?actor:g.owner;
  const receipt={...info,invitation:g.id,space:g.space};
  logActivity(db,owner,g.space,{...receipt,operation:randomUUID()},client.label,label+' · '+badge(owner,g.space,g.recipient));
  return receipt;
}

type Save=(client:Session,write:Write,sequence:number)=>Receipt;
export function collaborate(db:Database,client:Session,input:Collaboration,seq:number,info:Receipt,save:Save) {
  const c=input.command;
  if(!('space' in c)) return membership(db,client,c,seq,info);
  const s=openScope(db,client.owner,c.space,c.access,c.note);
  const {owner,role,space,me,g}=s;
  const current=s.notes.find(n=>n.id===c.note)!;
  const ownerSeq=g?db.bump(owner):seq;
  const record=(receipt:Receipt,label:string)=>{
    logActivity(db,owner,space,{...receipt,operation:randomUUID()},client.label,label+' · '+me);
    return receipt;
  };
  if(c.kind==='edit') {
    if(!g||role!=='editor') permission();
    const first=g.plan.items.find(n=>n.id===c.note)!.revision;
    if(c.base<first||c.base>current.revision) stale();
    const base=noteRevision(db,s,c.note,c.base);
    const block=base.blocks.find(b=>b.id===c.block);
    if(!block||!isText(block)||block.text===c.text) stale();
    const result=save({...client,owner},{action:'save',owner,operation:randomUUID(),note:c.note,
      space,block:c.block,text:c.text,base:c.base,title:base.title},ownerSeq);
    if(result.review) {
      db.run(`UPDATE reviews SET detail=json_set(detail,'$.member',?,'$.invitation',?,'$.accessVersion',?)
        WHERE owner=? AND id=?`,me,g.id,g.version,owner,result.review);
    } else if(result.revision&&result.revision>current.revision) {
      db.run('INSERT INTO contributions VALUES(?,?,?,?)',owner,c.note,result.revision,me);
    }
    return record({...info,space,note:c.note,revision:result.revision,review:result.review},
      result.review?'Kept competing paragraph for review':'Edited paragraph');
  }
  if(role==='viewer'||role==='transfer'||(role==='commenter'&&c.kind==='status')) permission();
  const {receipt,label}=comment(db,owner,me,current,threadsFor(db,s,c.note),c,info,!g);
  return record(receipt,label);
}

export function checkContributor(db:Database,owner:string,review:Review) {
  if(!review.invitation||!review.accessVersion) return;
  const g=grant(db,{invitation:review.invitation,version:review.accessVersion},owner);
  if(g.state!=='joined'||g.owner!==owner||g.plan.scope.role!=='editor'||
     !g.plan.items.some(n=>n.id===review.write.note)) permission();
}
