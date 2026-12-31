import {createHash,createCipheriv,createDecipheriv,randomBytes} from 'node:crypto';
import {lstatSync,readFileSync,realpathSync} from 'node:fs';
import {isAbsolute} from 'node:path';
import type {DatabaseSync} from 'node:sqlite';

export type Protection={log:string;keyFile:string};
export type Position={series:string;position:number;seal:string;phase:'active'|'held'};
export type Frame={position:number;body:Uint8Array};
export const control=`CREATE TABLE carry_recovery(
  singleton INTEGER PRIMARY KEY CHECK(singleton=1),series TEXT NOT NULL,
  position INTEGER NOT NULL,seal TEXT NOT NULL,phase TEXT NOT NULL)`;
const stop=()=>new Error('Recovery protection needs operator attention. No change was confirmed.');
export function privatePath(path:string){
  if(!isAbsolute(path))throw stop();
  const s=lstatSync(path);
  if(!s.isFile()||s.nlink!==1||(s.mode&0o077)!==0||s.uid!==process.getuid?.())throw stop();
  return realpathSync(path);
}
export function recoveryKey(path:string){
  const source=privatePath(path);
  if(lstatSync(source).size!==32)throw stop();
  return readFileSync(source);
}
export function position(db:DatabaseSync){
  return db.prepare('SELECT series,position,seal,phase FROM carry_recovery WHERE singleton=1').get() as Position|undefined;
}

export function signature(body:Uint8Array) {
  return createHash('sha256').update(body).digest('hex');
}
function context(parent:Position){
  return Buffer.from(['Carry recovery 1',parent.series,parent.position+1,parent.seal].join('/'));
}
export function sealFrame(parent:Position,payload:Uint8Array,key:Buffer):Frame {
  const iv=randomBytes(12);
  const seal=createCipheriv('aes-256-gcm',key,iv);
  seal.setAAD(context(parent));
  const encrypted=Buffer.concat([seal.update(payload),seal.final()]);
  return {position:parent.position+1,body:Buffer.concat([iv,seal.getAuthTag(),encrypted])};
}
export function openFrame(parent:Position,frame:Frame,key:Buffer){
  if(frame.position!==parent.position+1||frame.body.length<28)throw stop();
  const d=createDecipheriv('aes-256-gcm',key,frame.body.subarray(0,12));
  d.setAuthTag(frame.body.subarray(12,28));
  d.setAAD(context(parent));
  return Buffer.concat([d.update(frame.body.subarray(28)),d.final()]);
}
export function next(parent:Position,frame:Frame):Position {
  return {...parent,position:frame.position,seal:signature(frame.body)};
}
export function initial(series:string):Position {
  return {series,position:-1,seal:'',phase:'active'};
}

export function attach(db:DatabaseSync,path:string){
  db.prepare('ATTACH DATABASE ? AS recovery_log').run(privatePath(path));
  // The super-journal must cover BOTH files. WAL would only make each
  // individual file atomic after an interruption.
  for(const schema of ['main','recovery_log']){
    const mode=db.prepare('PRAGMA '+schema+'.journal_mode=DELETE').get()?.journal_mode;
    if(mode!=='delete')throw stop();
    db.exec('PRAGMA '+schema+'.synchronous=FULL');
  }
}
export function verifyPosition(db:DatabaseSync){
  const head=position(db);
  const record=db.prepare('SELECT position,seal,series FROM recovery_log.head WHERE singleton=1 AND retired IS NULL').get();
  if(!head||!record||head.series!==record.series||head.position!==record.position||head.seal!==record.seal)
    throw stop();
  return head;
}
export function appendFrame(db:DatabaseSync,parent:Position,frame:Frame) {
  const head=next(parent,frame);
  db.prepare('INSERT INTO recovery_log.frames(position,body) VALUES(?,?)').run(frame.position,frame.body);
  db.prepare('INSERT OR REPLACE INTO recovery_log.head(singleton,series,position,seal) VALUES(1,?,?,?)').run(head.series,head.position,head.seal);
  db.prepare('INSERT OR REPLACE INTO carry_recovery VALUES(1,?,?,?,?)').run(head.series,head.position,head.seal,head.phase);
}

// The account database opts in explicitly, while stopped. Every process
// opening a protected store must present its current log and separate key.
export class RecoveryLog {
  private key:Buffer;
  private database:DatabaseSync;
  constructor(db:DatabaseSync,config?:Protection){
    const head=position(db);
    if(!head||head.phase!=='active')throw new Error('Recovered store is isolated pending operator verification.');
    const path=config?.log??process.env.CARRY_RECOVERY_LOG;
    const file=config?.keyFile??process.env.CARRY_RECOVERY_KEY_FILE;
    if(!file||!path)throw stop();
    this.database=db;
    this.key=recoveryKey(file);
    attach(db,path);
    const proof=db.prepare('SELECT proof FROM recovery_log.check_key WHERE singleton=1').get()?.proof;
    if(!(proof instanceof Uint8Array))throw stop();
    const auth=openFrame(initial('access/'+head.series),{position:0,body:proof},this.key);
    if(auth.toString()!==head.series)throw stop();
    verifyPosition(db);
  }
  capture(){
    const db=this.database;
    const head=verifyPosition(db);
    if(head.phase!=='active')throw stop();
    if(db.prepare('SELECT 1 FROM recovery_log.frames WHERE position=?').get(head.position)===undefined)throw stop();
    const changes=db.createSession({db:'main'});
    return {
      save:()=>{
        const update=changes.changeset();
        if(update.length)appendFrame(db,head,sealFrame(head,update,this.key));
      },
      close:()=>changes.close(),
    };
  }
}
