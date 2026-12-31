// Operator-only maintenance. Never import this entry point in an API route.
// No file names, locations, grants, account IDs or item titles in reports.
import {DatabaseSync} from 'node:sqlite';
import {createHash,randomUUID} from 'node:crypto';
import {closeSync,mkdtempSync,openSync,readFileSync,rmdirSync,unlinkSync,writeFileSync} from 'node:fs';
import {dirname,join,resolve} from 'node:path';
import {pathToFileURL} from 'node:url';
import {appendFrame,attach,control,initial,next,openFrame,position,privatePath,recoveryKey,sealFrame,verifyPosition,
  type Position,type Protection,type Frame} from '../lib/carry/recovery-log.ts';
import {mergeSchema,removalSchema} from '../lib/carry/database.ts';
import {holdDispatch} from './restore-hold.ts';

function check(value:unknown):asserts value{
  if(!value)throw new Error('Recovery validation failed. Keep the original, isolate the candidate and check the current receipt.');
}
function config(log:string,keyFile:string){return {log:resolve(log),keyFile:resolve(keyFile)}}
function fingerprint(db:DatabaseSync,sql:string){
  const sum=createHash('sha256');
  for(const row of db.prepare(sql).iterate()){
    for(const [name,value] of Object.entries(row)){
      const bytes=value instanceof Uint8Array?value:Buffer.from(JSON.stringify(value));
      sum.update(name+'/'+typeof value+'/'+bytes.byteLength+'/').update(bytes);
    }
    sum.update('\n');
  }
  return sum.digest('hex');
}
const tableName=(value:string)=>'"'+value.replaceAll('"','""')+'"';
function snapshotDigest(db:DatabaseSync) {
  const sum=createHash('sha256');
  const tables=db.prepare(`SELECT name FROM sqlite_master WHERE type='table'
    AND name NOT LIKE 'sqlite_%' AND name!='carry_recovery' ORDER BY name`).all();
  for(const row of tables){
    const table=tableName(String(row.name));
    const keys=db.prepare('SELECT name FROM pragma_table_info(?) WHERE pk>0 ORDER BY pk').all(row.name)
      .map(k=>tableName(String(k.name)));
    check(keys.length>0);
    sum.update(table).update(fingerprint(db,'SELECT * FROM '+table+' ORDER BY '+keys.join(',')));
  }
  return sum.digest('hex');
}
export function inventory(db:DatabaseSync) {
  check(db.prepare('PRAGMA integrity_check').get()?.integrity_check==='ok');
  check(!db.prepare('PRAGMA foreign_key_check').get());
  const n=(source:string)=>Number(db.prepare('SELECT count(*) n FROM '+source).get()!.n);
  check(n(`notes n LEFT JOIN versions v ON v.owner=n.owner AND v.note=n.id AND v.revision=n.revision
    WHERE v.note IS NULL OR json_extract(v.content,'$.id')!=n.id OR json_extract(v.content,'$.revision')!=n.revision`)===0);
  check(n(`source_files f LEFT JOIN source_versions v ON v.owner=f.owner AND v.file=f.id
    AND v.revision=f.revision WHERE v.file IS NULL`)===0);
  for(const row of db.prepare('SELECT original,meta,file,revision FROM source_versions').iterate()){
    const file=JSON.parse(String(row.meta));
    check(row.original instanceof Uint8Array&&file.digest===createHash('sha256').update(row.original).digest('hex'));
    check(file.file===row.file&&file.revision===row.revision&&file.bytes===row.original.byteLength);
  }
  const hash=fingerprint(db,'SELECT owner,id,fingerprint,receipt FROM operations ORDER BY owner,id');
  return {owners:n("owners WHERE identity!='retired'"),versions:n('versions'),originals:n('source_versions'),
    decisions:n('decisions'),checkpoints:n('worker_jobs WHERE checkpoint IS NOT NULL'),
    receipts:n('operations'),receiptDigest:hash,removals:n('removal_followup'),tombstones:n('retired'),digest:snapshotDigest(db)};
}
function privateSnapshot(db:DatabaseSync,folder:string){
  const scratch=mkdtempSync(join(folder,'.snapshot-'));
  const file=join(scratch,'base.sqlite');
  try{
    db.prepare('VACUUM main INTO ?').run(file);
    return readFileSync(file);
  }finally{
    try{unlinkSync(file)}catch(e){if((e as NodeJS.ErrnoException).code!=='ENOENT')throw e}
    rmdirSync(scratch);
  }
}
function transaction<T>(db:DatabaseSync,run:()=>T):T{
  db.exec('BEGIN IMMEDIATE');
  try{const r=run();db.exec('COMMIT');return r}
  catch(e){if(db.isTransaction)db.exec('ROLLBACK');throw e}
}
function openMain(path:string) {
  const db=new DatabaseSync(privatePath(path));
  db.exec('PRAGMA foreign_keys=ON; PRAGMA synchronous=FULL; PRAGMA busy_timeout=1500');
  return db;
}
export function protect(path:string,p:Protection,previous?:Protection) {
  const key=recoveryKey(p.keyFile);
  const db=openMain(path);
  try{
    db.exec('PRAGMA locking_mode=EXCLUSIVE; PRAGMA journal_mode=DELETE; BEGIN EXCLUSIVE; COMMIT');
    if(previous){
      check(db.prepare('PRAGMA user_version').get()?.user_version===2);
      attach(db,previous.log);
      const old=verifyPosition(db);
      check(old.phase==='active');
      const proof=db.prepare('SELECT proof FROM recovery_log.check_key').get()?.proof as Uint8Array;
      check(openFrame(initial('access/'+old.series),{position:0,body:proof},recoveryKey(previous.keyFile)).toString()===old.series);
      db.exec('DETACH DATABASE recovery_log');
      db.prepare('ATTACH DATABASE ? AS previous_log').run(privatePath(previous.log));
      db.exec('PRAGMA previous_log.synchronous=FULL');
    }else check(db.prepare('PRAGMA user_version').get()?.user_version===1);
    check(!!db.prepare("SELECT 1 FROM sqlite_master WHERE type='table' AND name='personal_copies'").get());
    // A rotated snapshot must include the new tables before any tracked changes.
    db.exec(removalSchema);
    db.exec(mergeSchema);
    // This optional ledger must already exist when the snapshot is taken.
    db.exec(`CREATE TABLE IF NOT EXISTS worker_allocations(
      binding TEXT PRIMARY KEY,owner TEXT NOT NULL REFERENCES owners,name TEXT UNIQUE NOT NULL,
      amount INTEGER NOT NULL,reserved INTEGER NOT NULL,through_ms INTEGER NOT NULL,retired INTEGER,released INTEGER)`);
    const before=inventory(db);
    const base=privateSnapshot(db,dirname(path));
    closeSync(openSync(p.log,'wx',0o600));
    attach(db,p.log);
    const series=randomUUID();
    const first=initial(series);
    const frame=sealFrame(first,base,key);
    const proof=sealFrame(initial('access/'+series),Buffer.from(series),key);
    return transaction(db,()=>{
      if(!previous)db.exec(control);
      else {
        const old=position(db);
        check(old&&db.prepare('UPDATE previous_log.head SET retired=? WHERE singleton=1 AND series=? AND position=? AND seal=? AND retired IS NULL')
          .run(Date.now(),old.series,old.position,old.seal).changes===1);
      }
      db.exec(`CREATE TABLE recovery_log.head(singleton INTEGER PRIMARY KEY,series TEXT,position INTEGER,seal TEXT,retired INTEGER);
        CREATE TABLE recovery_log.frames(position INTEGER PRIMARY KEY,body BLOB NOT NULL);
        CREATE TABLE recovery_log.check_key(singleton INTEGER PRIMARY KEY,created INTEGER,proof BLOB NOT NULL);
        PRAGMA user_version=2`);
      db.prepare('INSERT INTO recovery_log.check_key VALUES(1,?,?)').run(Date.now(),proof.body);
      appendFrame(db,first,frame);
      return {phase:'active',position:0,seal:next(first,frame).seal,inventory:before};
    });
  }finally{db.close()}
}

function head(db:DatabaseSync){
  const current=db.prepare('SELECT * FROM head WHERE singleton=1 AND retired IS NULL').get() as Position;
  const latest=db.prepare('SELECT max(position) last,count(*) n FROM frames').get()!;
  check(current&&current.position===latest.last&&latest.n===current.position+1);
  return current;
}
export function readHead(p:Protection){
  const db=new DatabaseSync(privatePath(p.log),{readOnly:true});
  try{
    const current=head(db);
    const proof=db.prepare('SELECT created,proof FROM check_key WHERE singleton=1').get()!;
    check(openFrame(initial('access/'+current.series),{position:0,body:proof.proof as Uint8Array},recoveryKey(p.keyFile))
      .toString()===current.series);
    return {created:proof.created,position:current.position,seal:current.seal};
  }finally{db.close()}
}

// A candidate is never a live database. Both the final receipt and the
// independent verification below are required before admitting sessions.
export function recover(path:string,p:Protection,expectedSeal:string){
  const key=recoveryKey(p.keyFile);
  const log=new DatabaseSync(privatePath(p.log),{readOnly:true});
  const scratch=mkdtempSync(join(dirname(path),'.recover-'));
  const candidate=join(scratch,'candidate.sqlite');
  try{
    log.exec('BEGIN');
    const expected=head(log);
    check(expected.seal===expectedSeal);
    let prior=initial(expected.series);
    const base=log.prepare('SELECT * FROM frames WHERE position=0').get() as Frame;
    const data=openFrame(prior,base,key);
    prior=next(prior,base);
    writeFileSync(candidate,data,{flag:'wx',mode:0o600});
    const db=openMain(candidate);
    try{
      // Changesets contain the effects of triggers and cascades. Firing
      // these again could lose rows or advance a version a second time.
      db.exec('PRAGMA foreign_keys=OFF; PRAGMA journal_mode=DELETE; PRAGMA secure_delete=ON');
      const triggers=db.prepare("SELECT name,sql FROM sqlite_master WHERE type='trigger' ORDER BY name").all();
      const before=inventory(db);
      transaction(db,()=>{
        for(const t of triggers)db.exec('DROP TRIGGER '+tableName(String(t.name)));
        for(const frame of log.prepare('SELECT * FROM frames WHERE position>0 ORDER BY position').iterate()){
          const delta=openFrame(prior,frame as Frame,key);
          check(db.applyChangeset(delta));
          prior=next(prior,frame as Frame);
        }
        check(prior.position===expected.position&&prior.seal===expected.seal);
        for(const t of triggers)db.exec(String(t.sql));
        if(!db.prepare("SELECT 1 FROM sqlite_master WHERE type='table' AND name='carry_recovery'").get())db.exec(control);
        db.prepare("INSERT OR REPLACE INTO carry_recovery VALUES(1,?,?,?,'held')").run(expected.series,expected.position,expected.seal);
        db.exec('PRAGMA user_version=2');
      });
      db.exec('PRAGMA foreign_keys=ON; VACUUM');
      const after=inventory(db);
      db.close();
      writeFileSync(path,readFileSync(candidate),{flag:'wx',mode:0o600});
      return {phase:'held',position:prior.position,seal:prior.seal,before,after};
    }finally{if(db.isOpen)db.close()}
  }finally{
    log.close();
    try{unlinkSync(candidate)}catch(e){if((e as NodeJS.ErrnoException).code!=='ENOENT')throw e}
    rmdirSync(scratch);
  }
}
export function admit(path:string,p:Protection,expectedDigest:string){
  const key=recoveryKey(p.keyFile);
  const db=openMain(path);
  try{
    check(position(db)?.phase==='held');
    attach(db,p.log);
    return transaction(db,()=>{
      const current=verifyPosition(db);
      check(current.phase==='held');
      const proof=db.prepare('SELECT proof FROM recovery_log.check_key').get()!.proof as Uint8Array;
      check(openFrame(initial('access/'+current.series),{position:0,body:proof},key).toString()===current.series);
      const before=inventory(db);
      check(before.digest===expectedDigest);
      const changes=db.createSession();
      try{
        holdDispatch(db);
        const after=inventory(db);
        check(before.receiptDigest===after.receiptDigest&&before.versions===after.versions&&before.originals===after.originals);
        const frame=sealFrame(current,changes.changeset(),key);
        appendFrame(db,{...current,phase:'active'},frame);
        return {phase:'active',position:frame.position,seal:next(current,frame).seal,inventory:after};
      }finally{changes.close()}
    });
  }finally{db.close()}
}
if(process.argv[1]&&import.meta.url===pathToFileURL(process.argv[1]).href){
  process.umask(0o077);
  const [action,path,log,key,proof,other]=process.argv.slice(2);
  try{
    const p=config(log,key);
    const result=action==='protect'?protect(resolve(path),p):
      action==='rotate'?protect(resolve(path),p,config(proof,other)):
      action==='head'?readHead(p):action==='recover'?recover(resolve(path),p,proof):
      action==='admit'?admit(resolve(path),p,proof):undefined;
    check(result);
    console.log(JSON.stringify(result));
  }catch{
    console.error('Recovery stopped. Check the private key file, approved paths, current receipt and free storage. Keep dispatch paused.');
    process.exitCode=1;
  }
}
