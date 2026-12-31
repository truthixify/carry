import {usageReport} from './usage.ts';
import {canonical} from './document.ts';
import {reconcileBoxAccess} from './box-store.ts';
import {availableForCopy,copyPart,discardCopy,makePersonalCopy,verifiedUntil} from './personal-archive.ts';
import {leaveOffice} from './office-store.ts';
import {retireMemory} from './memory-store.ts';
import {beginCleanup,receiptFor,sweepRemovals} from './removal.ts';
import { randomUUID } from 'node:crypto';
import type { Database } from './database.ts';
import { authorize,digest,revoke,type Session,type Identity } from './identity.ts';
import { CarryError,stale } from './problem.ts';
import { responseLanguages,transcriptionLanguages } from './settings.ts';
import type { AccountChange,AccountInfo,Preferences,RemovalReceipt } from './settings.ts';
import type { Result } from './workspace.ts';
import type { Device } from './contract.ts';

const minute=60_000;
export const receiptKey=(reference:string)=>digest('account removal:'+reference);
function accountInfo(db:Database,client:Session,personal=false):AccountInfo {
  const {owner,device,identity}=client;
  const profile=db.one<{version:number;detail:string}>('SELECT version,detail FROM profiles WHERE owner=?',owner);
  const detail:Preferences=profile?JSON.parse(profile.detail):{
    displayName:client.name,language:'en',zone:'UTC',weekStarts:'Monday',dateFormat:'medium',
  };
  const count=(sql:string)=>db.one<{n:number}>('SELECT count(*) n FROM '+sql,owner)!.n;
  const devices=db.all<Device>('SELECT id,label,seen FROM devices WHERE owner=? AND expires>? ORDER BY seen DESC',owner,Date.now());
  const shared=db.all<{detail:string}>("SELECT detail FROM project_shares WHERE owner=? AND state IN ('invited','joined') AND expires>?",owner,Date.now());
  const usage={
    projects:count('spaces WHERE owner=?'),notes:count('notes WHERE owner=? AND deleted=0'),
    versions:count('versions WHERE owner=?'),files:count('source_files WHERE owner=?'),
    fileBytes:db.one<{n:number}>('SELECT coalesce(sum(length(original)),0) n FROM source_versions WHERE owner=?',owner)!.n,
    clips:count('captures WHERE owner=? AND original IS NOT NULL'),
    reviews:count('reviews WHERE owner=?'),transfers:count('project_transfers WHERE owner=?'),
    pending:count("worker_jobs WHERE owner=? AND state IN ('waiting','running')")+
      count("preparations WHERE owner=? AND state IN ('waiting','running','scheduled')"),
    shared:shared.length,guest:count("project_shares WHERE recipient=? AND state IN ('invited','joined')"),
    offers:shared.filter(g=>JSON.parse(g.detail)?.plan?.scope?.role==='transfer').length,
    connections:count('box_connections WHERE owner=?'),
  };
  const revision=db.one<{sequence:number}>('SELECT sequence FROM owners WHERE id=?',owner)!.sequence;
  const result:AccountInfo={responseLanguages,transcriptionLanguages,owner,device,identity,devices,revision,profile:detail,version:profile?.version??0,usage,
    available:availableForCopy(db,owner),verifiedUntil:verifiedUntil(db,device)};
  if(personal) {
    const spaces=db.all<{title:string;notes:number}>(`SELECT s.title,count(n.id) notes FROM spaces s
      LEFT JOIN notes n ON s.owner=n.owner AND s.id=n.space AND n.deleted=0
      WHERE s.owner=? GROUP BY s.id ORDER BY s.title`,owner);
    const files=db.all<{name:string;bytes:number;mime:string}>(`SELECT json_extract(v.meta,'$.name') name,
      length(v.original) bytes,json_extract(v.meta,'$.mime') mime FROM source_versions v
      JOIN source_files f ON f.owner=v.owner AND v.file=f.id AND f.revision=v.revision
      WHERE v.owner=? AND f.access='active'`,owner);
    result.personal={createdAt:new Date().toISOString(),spaces,files};
  }
  return result;
}

type Challenge={owner:string;device:string;created:number;expires:number};
function fresh(db:Database,client:Session,key:string,now:number) {
  const proof=db.one<Challenge>('SELECT * FROM removal_checks WHERE proof=?',key);
  const auth=db.one<{verified_at:number}>('SELECT verified_at FROM device_auth WHERE device=?',client.device);
  return !!proof&&proof.owner===client.owner&&proof.device!==client.device&&proof.expires>now&&!!auth&&
    auth.verified_at>=Math.floor(proof.created/1000)*1000&&auth.verified_at<=now+30_000&&auth.verified_at>=now-5*minute;
}
function erase(db:Database,client:Session,key:string,now:number):Result {
  const {owner}=client;
  const subject=db.one<{subject:string}>('SELECT subject FROM owners WHERE id=?',owner)!.subject;
  const ledger=!!db.one("SELECT 1 FROM sqlite_master WHERE type='table' AND name='worker_allocations'");
  const booked=ledger?db.all<{name:string}>('SELECT name FROM worker_allocations WHERE owner=? AND released IS NULL',owner):[];
  const worker=db.one<{name:string}>('SELECT name FROM workers WHERE owner=?',owner);
  const workers=[...new Set([...booked.map(w=>w.name),...(worker?[worker.name]:[])])];
  const provider=client.identity==='workos'?subject:null;
  const removal:RemovalReceipt={removedAt:now,expires:now+90*86400_000,workerReview:workers.length>0,
    providerReview:!!provider,backupReview:true};
  const peers=db.all<{peer:string}>(`SELECT DISTINCT CASE WHEN owner=? THEN recipient ELSE owner END peer
    FROM project_shares WHERE owner=? OR recipient=?`,owner,owner,owner);
  for(const device of db.all<{token:string}>('SELECT token FROM devices WHERE owner=?',owner)){
    // The check cannot be used to authenticate. A revoked device can find
    // out only whether its own account was actually removed.
    const check=digest('carry-device-removal:'+owner+':'+device.token);
    db.run('INSERT INTO removal_devices VALUES(?,?)',digest(check),removal.expires);
  }
  const sessions=revoke(db,client);
  if(provider) db.run("DELETE FROM handoffs WHERE json_valid(payload) AND json_extract(payload,'$.verified.subject')=?",provider);
  db.run('DELETE FROM project_shares WHERE owner=? OR recipient=?',owner,owner);
  for(const {peer} of peers) if(peer!==owner) db.bump(peer);
  db.run('DELETE FROM contributions WHERE author=?',owner);
  // Delete children before parent revisions. Other owners' project copies stay independent.
  const index=retireMemory(db,owner);
  leaveOffice(db,owner);
  for(const table of ['practice_cards','lecture_markers','memory_commands','memory_policy','text_checks','worker_jobs','text_grants','workers','delivery_grants','decisions',
      'alert_settings','alert_windows','alert_schedules','alert_marks','alert_inbox',
      'voice_turns','voice_commands','preparations','preparation_policy','project_transfers','box_connections','calendar_entries','focus_sessions','captures','checkpoints',
      'capture_receipts','visitor_inboxes','share_addresses','reviews','operations','activity','item_trash','project_settings',
      'versions','source_files','notes','spaces','retired','profiles','removal_checks']) {
    db.run('DELETE FROM '+table+' WHERE owner=?',owner);
  }
  if(ledger){
    db.run('UPDATE worker_allocations SET retired=? WHERE owner=? AND released IS NULL AND retired IS NULL',now,owner);
    db.run('DELETE FROM worker_allocations WHERE owner=? AND released IS NOT NULL AND through_ms<=?',owner,now);
  }
  const retained=ledger&&db.one('SELECT 1 FROM worker_allocations WHERE owner=?',owner);
  if(retained) {
    // Keep credit reservations charged to a disabled record until operator verification.
    db.run("UPDATE owners SET subject=?,name='',identity='retired',passphrase=NULL,recovery=NULL,generation=?,sequence=0 WHERE id=?",
      randomUUID(),randomUUID(),owner);
  } else db.run('DELETE FROM owners WHERE id=?',owner);
  db.run('INSERT INTO removal_followup(proof,owner_marker,requested,worker,provider) VALUES(?,?,?,?,?)',
    key,digest('removed:'+owner),now,workers.length?JSON.stringify(workers):null,provider);
  db.run('INSERT INTO removal_receipts(proof,expires,detail) VALUES(?,?,?)',key,removal.expires,JSON.stringify(removal));
  beginCleanup(db,key,removal,index);
  return {reply:{removal:receiptFor(db,key)},signedOut:true,revokeSessions:sessions};
}

export function accountAction(db:Database,identity:Identity,token:string,change:AccountChange):Result {
  // A revoked binding must stay revoked even if the caller's pending
  // download is rejected. Commit that change before reading any payload.
  if(['read','export','personalCopy','copyBytes'].includes(change.kind)){
    db.atomic(()=>{
      const client=authorize(db,token,identity);
      if(change.kind==='read'||('owner' in change&&change.owner===client.owner))reconcileBoxAccess(db,client);
    });
  }
  return db.atomic(()=>{
    const now=Date.now();
    db.run('DELETE FROM removal_checks WHERE expires<=?',now);
    db.run('DELETE FROM personal_copies WHERE expires<=?',now);
    sweepRemovals(db,now);
    if(change.kind==='deviceRemoval')return {reply:{deviceRemoved:!!db.one(
      'SELECT 1 FROM removal_devices WHERE proof=? AND expires>?',digest(change.check),now)}};

    if(change.kind==='status'||change.kind==='remove') {
      const removal=receiptFor(db,receiptKey(change.reference));
      if(removal) return {reply:{removal}};
      if(change.kind==='status') throw new CarryError(404,'unknown','No completed request found for this reference.');
    }
    const client=authorize(db,token,identity);
    const {owner}=client;
    if(change.kind!=='read'&&change.owner!==owner) throw new CarryError(403,'wrong_owner','Return to the original account to continue.');
    switch(change.kind) {
      case 'read':case 'export': {
        const details=accountInfo(db,client,change.kind==='export');
        if(change.kind==='read'&&['iPhone','iPad'].includes(client.label))details.limits=usageReport(db,client,now);
        return {reply:{accountInfo:details}};
      }
      case 'personalCopy':return {reply:{personalCopy:makePersonalCopy(db,client,change,accountInfo(db,client))}};
      case 'copyBytes':return {reply:{personalPart:copyPart(db,client,change)}};
      case 'discardCopy':
        discardCopy(db,client,change.copy);
        return {reply:{}};
      case 'save': {
        const old=db.one<{version:number;detail:string}>('SELECT version,detail FROM profiles WHERE owner=?',owner);
        // Older clients omit the reply preference when changing unrelated settings.
        const previous:Preferences|undefined=old && JSON.parse(old.detail);
        const detail=canonical({...change.profile,
          responseLanguage:change.profile.responseLanguage??previous?.responseLanguage});
        if(!previous||canonical(previous)!==detail) {
          if((old?.version??0)!==change.version) stale();
          db.run(`INSERT INTO profiles(owner,version,detail) VALUES(?,?,?) ON CONFLICT(owner) DO UPDATE SET
            version=excluded.version,detail=excluded.detail`,owner,change.version+1,detail);
          db.run('UPDATE owners SET name=? WHERE id=?',change.profile.displayName,owner);
          db.bump(owner);
        }
        return {reply:{accountInfo:accountInfo(db,client)}};
      }
      case 'prepare': {
        const key=receiptKey(change.reference);
        if(receiptFor(db,key)) stale();
        db.run('DELETE FROM removal_checks WHERE owner=? AND device=?',owner,client.device);
        db.run('INSERT INTO removal_checks VALUES(?,?,?,?,?)',key,owner,client.device,now,now+15*minute);
        return {reply:{accountInfo:accountInfo(db,client)}};
      }
      case 'cancel':
        db.run('DELETE FROM removal_checks WHERE proof=? AND owner=?',receiptKey(change.reference),owner);
        return {reply:{accountInfo:accountInfo(db,client)}};
      case 'review':
        return {reply:{accountInfo:{...accountInfo(db,client),fresh:fresh(db,client,receiptKey(change.reference),now)}}};
      case 'remove': {
        const key=receiptKey(change.reference);
        if(!fresh(db,client,key,now)) throw new CarryError(403,'verify','Sign in again to confirm this request.');
        if(accountInfo(db,client).revision!==change.revision) stale();
        return erase(db,client,key,now);
      }
    }
  });
}
