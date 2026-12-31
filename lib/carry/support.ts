import { randomUUID } from 'node:crypto';
import { z } from 'zod';
import type { Database } from './database.ts';
import { checkAttempts, digest } from './identity.ts';
import { CarryError } from './problem.ts';

import type { contact, ContactStatus } from './contact.ts';
type Entry={id:string;at_ms:number;until_ms:number;topic:string;body:string;response:string|null};

export function clearOldReports(db:Database) {
  db.run('DELETE FROM support_requests WHERE until_ms<=?',Date.now());
}

// The private reference is generated once by the client. Only its digest is
// kept. Status never reflects the original message, account existence or email.
export function support(db:Database,request:z.infer<typeof contact>):ContactStatus {
  const key=digest('report:'+request.reference);
  const now=Date.now();
  clearOldReports(db);
  const find=()=>db.one<Entry>('SELECT * FROM support_requests WHERE access_key=?',key);
  let row=find();
  if(!row&&request.message) {
    checkAttempts(db,'support:new',24);
    const {topic,body}=request.message;
    db.run('INSERT OR IGNORE INTO support_requests(id,access_key,at_ms,until_ms,topic,body) VALUES(?,?,?,?,?,?)',
      randomUUID(),key,now,now+30*86400000,topic,body);
    row=find();
  }
  if(!row) throw new CarryError(404,'report','That reference is unavailable or expired. Check it or open another request.');
  if(request.message&&(request.message.body!==row.body||request.message.topic!==row.topic))
    throw new CarryError(409,'report','An earlier message was already received. Check its reference or start a new request.');
  return {at:row.at_ms,until:row.until_ms,...row.response&&{response:row.response}};
}

export function answerReport(db:Database,id:string,text:string) {
  const response=z.string().trim().min(1).max(2000).parse(text);
  if(!db.run('UPDATE support_requests SET response=? WHERE id=? AND response IS NULL AND until_ms>?',response,id,Date.now()).changes)
    throw new Error('This request has already been answered or is unavailable.');
}
