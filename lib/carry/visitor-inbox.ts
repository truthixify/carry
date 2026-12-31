import { z } from 'zod';
import type { Session } from './identity.ts';
import type { Database } from './database.ts';
import { CarryError, missing, stale } from './problem.ts';

// Visitor input is a separate service boundary. An active inbox must already
// exist. This function cannot publish one or accept an invitation or identity.
const submission=z.strictObject({
  inbox:z.uuid(),id:z.uuid(),question:z.string().trim().min(1).max(2000),
});
export function receiveQuestion(db:Database,value:unknown) {
  const input=submission.safeParse(value);
  if(!input.success) throw new CarryError(400,'question','Provide only the question and its submission reference.');
  const {inbox,id,question}=input.data;
  return db.atomic(()=>{
    if(!db.one('SELECT 1 FROM visitor_inboxes WHERE id=? AND active=1 AND expires>?',inbox,Date.now())) missing();
    const prior=db.one<{question:string}>('SELECT question FROM visitor_questions WHERE inbox=? AND id=?',inbox,id);
    if(prior&&prior.question!==question) stale();
    if(!prior) db.run('INSERT INTO visitor_questions VALUES(?,?,?,?)',inbox,id,Date.now(),question);
    return {id,received:true};
  });
}
export function visitorQueue(db:Database,session:Pick<Session,'owner'>) {
  return db.all<{id:string;received:number;question:string}>(`SELECT q.id,q.received,q.question
    FROM visitor_questions q JOIN visitor_inboxes i ON q.inbox=i.id WHERE i.owner=? ORDER BY q.received,q.rowid`,
    session.owner);
}
