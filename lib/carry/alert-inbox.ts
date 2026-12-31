import {toolNotices} from './tool-store.ts';
import {officeHeld,officeUpdates} from './office-store.ts';
import {randomUUID,createHash} from 'node:crypto';
import type {Database} from './database.ts';
import type {AlertMessage,AlertReference} from './alerts.ts';
import type {Thread} from './sharing.ts';
import type {BoxLink} from './box.ts';

export function alertKey(owner:string,r:AlertReference) {
  return createHash('sha256').update(['carry-alert-v1',owner,r.origin,r.id,r.version,r.index,r.lead].join('|')).digest('hex');
}
export function messageRef(m:AlertMessage):AlertReference {
  return {origin:'message',id:m.id,version:m.version,index:0,lead:0};
}
export function messages(db:Database,owner:string) {
  return db.all<{detail:string}>('SELECT detail FROM alert_inbox WHERE owner=? ORDER BY created DESC LIMIT 500',owner)
    .map(r=>JSON.parse(r.detail) as AlertMessage);
}

// Build a private, durable index of event references. The inbox and provider
// queue contain neither the paragraph nor the contents of a question.
export function reconcileInbox(db:Database,owner:string,now=Date.now()) {
  const dbItems=db.all<{handle:string;active:number}>('SELECT handle,active FROM alert_inbox WHERE owner=?',owner);
  const known=new Map(dbItems.map(i=>[i.handle,i.active]));
  const pending=new Set(dbItems.filter(i=>i.active).map(i=>i.handle));
  const active=new Set(db.all<{id:string}>(`SELECT s.id FROM spaces s LEFT JOIN project_settings p ON s.owner=p.owner AND s.id=p.space
    WHERE s.owner=? AND coalesce(p.state,'active')='active'`,owner).map(r=>r.id));
  let changed=false;
  function add(source:AlertMessage['source'],category:AlertMessage['category'],target:string,version:number,
      needed:boolean,space?:string,note?:string,expires=now+14*86400000,revision='') {
    if((space&&!active.has(space))||expires<=now)return;
    const handle=[source,target,version,revision].join('/');
    pending.delete(handle);
    if(known.has(handle))return;
    const m:AlertMessage={id:randomUUID(),category,source,target,space,note,version,created:now,expires,needed,active:true};
    db.run('INSERT INTO alert_inbox(owner,id,handle,created,expires,active,detail) VALUES(?,?,?,?,?,1,?)',
      owner,m.id,handle,now,expires,JSON.stringify(m));
    changed=true;
  }
  for(const t of toolNotices(db,owner))
    add('tool','job',t.id,t.version,true,t.space,undefined,t.updated+14*86400000,t.changed?'changed':'preview');
  const held=officeHeld(db,owner,now);
  for(const g of officeUpdates(db,owner,now)){
    if(!held||known.get('office/'+g.id+'/'+g.revision+'/')===1)
      add('office','question',g.id,g.revision,true,g.space,undefined,g.expires);
  }
  const devices=db.all<{id:string}>('SELECT id FROM devices WHERE owner=? AND expires>?',owner,now);
  if(devices.length>1)for(const d of devices)add('device','access',d.id,1,false);
  for(const row of db.all<{id:string;space:string;version:number;expires:number}>(
    "SELECT id,space,version,expires FROM project_shares WHERE recipient=? AND state='invited'",owner))
    add('invitation','access',row.id,row.version,true,undefined,undefined,row.expires);
  for(const row of db.all<{id:string;space:string;version:number;expires:number;source:string;warning:number}>(`SELECT id,space,
      json_extract(detail,'$.item.version') version,expires,source,json_extract(detail,'$.item.evidence') IS NOT NULL warning
      FROM decisions WHERE owner=? AND state IN ('open','changed','unknown')`,owner))
    add('decision',row.warning?'sync':'job',row.id,row.version,true,row.space,row.source,row.expires);
  for(const row of db.all<{id:string;space:string;note:string}>(`SELECT id,json_extract(detail,'$.write.space') space,
      json_extract(detail,'$.write.note') note FROM reviews WHERE owner=?`,owner))
    add('review','sync',row.id,1,true,row.space,row.note);
  for(const row of db.all<{id:string;space:string;state:string}>(
    "SELECT id,space,state FROM preparations WHERE owner=? AND state IN ('review','blocked','failed','finished')",owner))
    add('preparation','job',row.id,1,row.state!=='finished',row.space,undefined,undefined,row.state);
  for(const row of db.all<{id:string;note:string;space:string;revision:number;state:string}>(`SELECT j.operation id,j.note,n.space,j.revision,j.state
      FROM worker_jobs j JOIN notes n ON n.owner=j.owner AND n.id=j.note
      WHERE j.owner=? AND j.state IN ('done','failed') AND n.deleted=0`,owner))
    add('worker','job',row.id,row.revision,row.state==='failed',row.space,row.note,undefined,row.state);
  for(const row of db.all<{detail:string}>(`SELECT t.detail FROM feedback_threads t JOIN notes n ON t.owner=n.owner AND t.note=n.id
      WHERE t.owner=? AND n.deleted=0 AND NOT json_extract(t.detail,'$.resolved')`,owner)){
    const thread:Thread=JSON.parse(row.detail);
    add('thread','question',thread.id,thread.version,true,thread.space,thread.note);
  }
  for(const row of db.all<{id:string;space:string;detail:string}>('SELECT id,space,detail FROM box_connections WHERE owner=?',owner)) {
    const b:BoxLink=JSON.parse(row.detail);
    if(['expired','revoked','unavailable'].includes(b.status))add('connector','access',row.id,1,true,row.space,undefined,undefined,b.status);
  }
  for(const r of db.all<{id:string;space:string;note:string;version:number;due:number;last:string;deadline:number|null}>(`
    SELECT c.id,c.space,c.note,c.version,c.due,
      CASE WHEN json_extract(c.detail,'$.item.attempts[#-1].edition')=json_extract(c.detail,'$.item.edition')
        THEN json_extract(c.detail,'$.item.attempts[#-1].outcome') END last,
      json_extract(c.detail,'$.item.deadline') deadline
    FROM practice_cards c JOIN notes n ON n.owner=c.owner AND n.id=c.note AND n.space=c.space
    WHERE c.owner=? AND c.state='active' AND n.deleted=0 AND c.due<=? AND c.due>?`,owner,now,now-86400000))
    add('practice','practice',r.id,r.version,r.last==='missed'||r.last==='compare',r.space,r.note,
      Math.min(r.deadline??Infinity,r.due+86400000));
  for(const row of db.all<{id:string;space:string;note:string;state:string;version:number;at:number}>(`
    SELECT m.id,m.space,m.note,m.version,m.state,json_extract(m.detail,'$.item.updated') at
    FROM lecture_markers m JOIN notes n ON n.owner=m.owner AND n.id=m.note AND n.space=m.space
    WHERE m.owner=? AND n.deleted=0 AND m.state IN ('ready','attention','changed')
      AND (m.state!='ready' OR coalesce(json_extract(m.detail,'$.item.attempts[#-1].edition'),0)!=json_extract(m.detail,'$.item.edition'))`,owner))
    add('lecture','practice',row.id,row.version,row.state!=='ready',row.space,row.note,row.at+14*86400000,row.state);
  for(const row of db.all<{id:string;space:string;note:string;state:string;version:number;expires:number}>(`
    SELECT t.id,t.space,t.note,json_extract(t.detail,'$.state') state,json_extract(t.detail,'$.version') version,t.expires
    FROM voice_turns t JOIN notes n ON n.owner=t.owner AND n.id=t.note AND n.space=t.space
    WHERE t.owner=? AND n.deleted=0 AND t.expires>? AND json_extract(t.detail,'$.state') IN ('ready','failed','uncertain','changed')
    AND (json_extract(t.detail,'$.state')!='ready' OR json_extract(t.detail,'$.transcripts[0].by')='Deepgram')
    AND coalesce(json_array_length(json_extract(t.detail,'$.transcripts')),0)<=1`,owner,now))
    add('voice','job',row.id,1,row.state!=='ready',row.space,row.note,row.expires,row.state);
  for(const handle of pending) {
    db.run(`UPDATE alert_inbox SET active=0,detail=json_set(detail,'$.active',json('false')) WHERE owner=? AND handle=?`,owner,handle);
    changed=true;
  }
  if(db.one('SELECT id FROM alert_inbox WHERE owner=? AND active=1 AND expires<=?',owner,now)){
    db.run(`UPDATE alert_inbox SET active=0,detail=json_set(detail,'$.active',json('false')) WHERE owner=? AND active=1 AND expires<=?`,owner,now);
    changed=true;
  }
  if(changed)db.bump(owner);
}
