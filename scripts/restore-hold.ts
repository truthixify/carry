import {randomUUID} from 'node:crypto';
import type {DatabaseSync} from 'node:sqlite';
import type {Stored} from '../lib/carry/preparation-store.ts';
import type {Decision} from '../lib/carry/decisions.ts';

// The log is already reconciled. Only retire capabilities, never replay
// a dispatch. Retain checkpoints, cost reservations, tombstones and receipts.
export function holdDispatch(db:DatabaseSync,now=Date.now()){
  db.exec(`DELETE FROM devices;
    DELETE FROM invitations;
    DELETE FROM handoffs;
    DELETE FROM removal_checks;
    DELETE FROM project_transfers;
    DELETE FROM delivery_grants;
    DELETE FROM text_grants;
    DELETE FROM share_addresses;
    UPDATE project_shares SET state='withdrawn',version=version+1 WHERE state IN ('joined','invited');
    UPDATE visitor_inboxes SET active=0;
    UPDATE office_rooms SET state='paused',version=version+1,code=NULL WHERE state='active';
    UPDATE alert_inbox SET active=0;
    UPDATE alert_settings SET version=version+1,detail=json_set(detail,'$.devices',json('[]'),'$.sound',json('false'),'$.badge',json('false'));
    UPDATE box_connections SET detail=json_set(detail,'$.status','revoked','$.statusText','Restore complete. Reconnect and verify this source.')
      WHERE json_extract(detail,'$.status') NOT IN ('revoked','disconnected');
    UPDATE source_files SET access='revoked' WHERE provider='box' AND access='active';
    UPDATE workers SET status='retired',checked=NULL,lease=NULL,until_ms=NULL;
    UPDATE text_checks SET lease=NULL,until_ms=NULL;
    UPDATE worker_jobs SET state='cancelled' WHERE state IN ('waiting','running');
    UPDATE preparation_policy SET enabled=0,version=version+1,mode=NULL,until_ms=NULL,ceiling=NULL;
    UPDATE memory_policy SET detail=json_set(detail,'$.paused',json('true'),'$.version',json_extract(detail,'$.version')+1);
    UPDATE voice_turns SET detail=json_set(detail,'$.state','uncertain','$.issue','Check the last receipt before requesting another turn.')
      WHERE json_extract(detail,'$.state') IN ('queued','processing');
    UPDATE voice_turns SET detail=json_set(detail,'$.spoken','uncertain')
      WHERE json_extract(detail,'$.spoken') IN ('queued','processing')`);
  db.prepare('UPDATE worker_allocations SET retired=? WHERE retired IS NULL').run(now);
  db.prepare('DELETE FROM voice_turns WHERE expires<=?').run(now);
  if(db.prepare("SELECT 1 FROM sqlite_master WHERE type='table' AND name='removal_devices'").get())
    db.prepare('DELETE FROM removal_devices WHERE expires<=?').run(now);
  db.prepare('DELETE FROM removal_receipts WHERE expires<=?').run(now);
  db.prepare('DELETE FROM support_requests WHERE until_ms<=?').run(now);
  for(const row of db.prepare("SELECT owner,id,detail FROM preparations WHERE state IN ('waiting','running')").all()){
    const item=JSON.parse(String(row.detail)) as Stored;
    const last=item.attempts.at(-1);
    const message='Recovered from a checkpoint. Verify access and confirm a retry before continuing.';
    if(last&&['running','prepared'].includes(last.state))Object.assign(last,{state:'stopped',ended:now,message});
    delete item.internal.lease;
    delete item.next;
    item.state='blocked';item.progress=message;item.retryable=false;item.version++;
    db.prepare("UPDATE preparations SET detail=?,state='blocked' WHERE owner=? AND id=?")
      .run(JSON.stringify(item),row.owner,row.id);
  }
  for(const row of db.prepare("SELECT owner,id,detail FROM decisions WHERE state IN ('approved','applying')").all()){
    const saved=JSON.parse(String(row.detail)) as {item:Decision;approval?:unknown;delivery?:unknown};
    const decision=saved.item;
    const unknown=decision.state==='applying'||!!saved.delivery;
    decision.state=unknown?'unknown':'changed';
    decision.version++;
    decision.outcome=unknown?'The result needs confirmation. Do not repeat the action.':'Review again after recovery.';
    delete saved.approval;
    db.prepare('UPDATE decisions SET state=?,detail=? WHERE owner=? AND id=?')
      .run(decision.state,JSON.stringify(saved),row.owner,row.id);
  }
  for(const row of db.prepare('SELECT id FROM owners').all()){
    db.prepare('UPDATE owners SET generation=?,sequence=sequence+1 WHERE id=?').run(randomUUID(),row.id);
  }
}
