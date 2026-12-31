import { readFileSync,writeFileSync } from 'node:fs';
import { Database } from '../lib/carry/database.ts';
import { answerReport,clearOldReports } from '../lib/carry/support.ts';

const db=new Database();
try {
  clearOldReports(db);
  const [action,id,path]=process.argv.slice(2);
  if(action==='list') {
    console.table(db.all("SELECT id,topic,datetime(at_ms/1000,'unixepoch') AS received FROM support_requests WHERE response IS NULL ORDER BY at_ms"));
  } else if(action==='read'&&id&&path) {
    const row=db.one<{topic:string;body:string}>('SELECT topic,body FROM support_requests WHERE id=?',id);
    if(!row) throw new Error('Request unavailable.');
    writeFileSync(path,row.topic+'\n\n'+row.body+'\n',{mode:0o600,flag:'wx'});
  } else if(action==='reply'&&id&&path) {
    answerReport(db,id,readFileSync(path,'utf8'));
  } else {
    throw new Error('Use list, read ID NEW_PRIVATE_FILE, or reply ID REPLY_FILE.');
  }
} finally {db.close()}
