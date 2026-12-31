import {storageLimits} from './resource-limits.ts';
import {createHash,randomUUID} from 'node:crypto';
import {authorize,digest,type Identity,type Session} from './identity.ts';
import {canonical} from './document.ts';
import {requireActive} from './library-store.ts';
import {CarryError,missing,stale} from './problem.ts';
import {clipRequest,type ClipRequest,type UploadRequest,type UploadStatus} from './capture.ts';
import type {Receipt} from './contract.ts';
import type {Database} from './database.ts';
import {partLimit} from './offline.ts';

type Row={device:string;owner:string;transfer:string;clip:string;scope:string|null;fingerprint:string;
  size:number;expires:number;stamp:string};
export type UploadLock=Pick<Row,'owner'|'device'|'transfer'|'clip'|'stamp'|'fingerprint'>;
type Step={status:UploadStatus}|{accepted:Receipt}|{request:ClipRequest;lock:UploadLock};
const hash=(b:Buffer)=>createHash('sha256').update(b).digest('hex');
const duration=24*3600_000;
function mismatch():never {throw new CarryError(409,'id_reused','Another file already uses this action. Check the local original.');}
function expired():never {throw new CarryError(409,'upload_expired','This transfer expired. Retry to check the original and start a fresh transfer.');}
function interrupted():never {throw new CarryError(409,'interrupted','These bytes do not match the last verified part. Retry from this device.');}

function prefix(db:Database,device:string,transfer:string) {
  const parts=db.all<{bytes:Uint8Array;offset:number;digest:string}>(
    'SELECT bytes,offset,digest FROM capture_parts WHERE device=? AND transfer=? ORDER BY offset',device,transfer);
  const data:Buffer[]=[];
  let offset=0;
  for(const part of parts){
    const b=Buffer.from(part.bytes);
    if(part.offset!==offset||part.digest!==hash(b))interrupted();
    offset+=b.length;data.push(b);
  }
  return Buffer.concat(data);
}

export function stageUpload(db:Database,mode:Identity,token:string,input:UploadRequest,now=Date.now()):Step {
  return db.atomic(()=>{
    const client=authorize(db,token,mode);
    const {device,owner,transfer,clip,command:c}=input;
    if(client.device!==device||client.owner!==owner||!['iPhone','iPad'].includes(client.label))missing();
    db.run('DELETE FROM capture_uploads WHERE expires<=?',now);
    let row=db.one<Row>('SELECT * FROM capture_uploads WHERE device=? AND transfer=? AND owner=?',device,transfer,owner);
    if(row&&row.clip!==clip)mismatch();
    if(c.kind==='release'){
      // Releasing a reviewed reservation may race a resumed upload. Never
      // release a new reservation, a changed prefix or an accepted capture.
      if(db.one('SELECT 1 FROM operations WHERE owner=? AND id=?',owner,transfer))stale();
      if(row){
        if(row.stamp!==c.stamp)stale();
        const {received}=db.one<{received:number}>(`SELECT coalesce(sum(length(bytes)),0) received
          FROM capture_parts WHERE device=? AND transfer=?`,device,transfer)!;
        if(received!==c.received)stale();
      }
    }
    if(c.kind==='discard'||c.kind==='release') {
      db.run('DELETE FROM capture_uploads WHERE device=? AND transfer=? AND owner=?',device,transfer,owner);
      return {status:{transfer,device,clip,offset:0,prefix:hash(Buffer.alloc(0)),expires:now}};
    }
    const stamp='metadata' in c ? digest(canonical({owner,clip,transfer,metadata:c.metadata})):undefined;
    const previous=db.one<{receipt:string;fingerprint:string|null}>(`SELECT o.receipt,r.fingerprint
      FROM operations o LEFT JOIN capture_receipts r ON r.owner=o.owner AND r.transfer=o.id WHERE o.owner=? AND o.id=?`,owner,transfer);
    if(previous){
      if(!stamp||stamp!==previous.fingerprint)mismatch();
      const accepted:Receipt=JSON.parse(previous.receipt);
      if(accepted.clip!==clip||accepted.action!=='clip')mismatch();
      return {accepted};
    }
    if(row&&stamp&&row.fingerprint!==stamp)mismatch();
    if(c.kind==='begin'&&!row) {
      const {space,file}=c.metadata;
      if(space)requireActive(db,owner,space);
      if(db.one('SELECT id FROM captures WHERE owner=? AND id=?',owner,clip))stale();
      const used=db.one<{total:number;count:number}>('SELECT coalesce(sum(size),0) total,count(*) count FROM capture_uploads WHERE owner=?',owner)!;
      if(used.total+file.bytes>storageLimits.uploads||used.count>=storageLimits.transfers)
        throw new CarryError(409,'quota','Finish another transfer or clear its waiting copy first. Your original stays on the device.');
      db.run(`INSERT INTO capture_uploads(owner,device,transfer,clip,scope,fingerprint,size,expires,stamp)
        VALUES(?,?,?,?,?,?,?,?,?)`,owner,device,transfer,clip,space??null,stamp!,file.bytes,now+duration,randomUUID());
      row=db.one<Row>('SELECT * FROM capture_uploads WHERE device=? AND transfer=?',device,transfer);
    }
    if(!row)expired();
    if(row.scope)requireActive(db,owner,row.scope);
    let bytes=prefix(db,device,transfer);
    if(c.kind==='part') {
      const data=Buffer.from(c.data,'base64');
      if(data.length===0||data.length!==Math.min(partLimit,row.size-c.offset)||c.offset%partLimit!==0||
         c.offset>bytes.length||hash(data)!==c.hash||data.toString('base64')!==c.data)interrupted();
      if(c.offset<bytes.length) {
        if(!bytes.subarray(c.offset,c.offset+data.length).equals(data))interrupted();
      } else {
        db.run('INSERT INTO capture_parts(device,transfer,offset,digest,bytes) VALUES(?,?,?,?,?)',device,transfer,c.offset,c.hash,data);
        bytes=Buffer.concat([bytes,data]);
      }
    }
    if(c.kind==='finish') {
      const {file,text,...meta}=c.metadata;
      if(bytes.length!==row.size||hash(bytes)!==file.sha256)interrupted();
      const request=clipRequest.parse({owner,operation:transfer,clip,action:'clip',command:{kind:'capture',...meta,
        body:{kind:'file',text,original:{...file,data:bytes.toString('base64')}}}});
      return {request,lock:row};
    }
    return {status:{transfer,device,clip,offset:bytes.length,prefix:hash(bytes),expires:row.expires}};
  });
}

// Called in the same transaction as the accepted capture and parent note.
// A concurrent discard, revocation or expiry rolls the whole commit back.
export function acceptUpload(db:Database,client:Session,lock:UploadLock,receipt:Receipt) {
  const {device,owner,transfer,stamp,fingerprint,clip}=lock;
  if(client.owner!==owner||client.device!==device||transfer!==receipt.operation||clip!==receipt.clip||receipt.action!=='clip')missing();
  const prior=db.one<{fingerprint:string}>('SELECT fingerprint FROM capture_receipts WHERE owner=? AND transfer=?',owner,transfer);
  if(prior) {
    if(prior.fingerprint!==fingerprint)mismatch();
    return;
  }
  const removed=db.run('DELETE FROM capture_uploads WHERE owner=? AND device=? AND transfer=? AND stamp=? AND fingerprint=? AND expires>?',
    owner,device,transfer,stamp,fingerprint,Date.now());
  if(!removed.changes)expired();
  db.run('INSERT INTO capture_receipts(owner,transfer,fingerprint) VALUES(?,?,?)',owner,transfer,fingerprint);
  db.run('DELETE FROM capture_uploads WHERE owner=? AND transfer=?',owner,transfer);
}
