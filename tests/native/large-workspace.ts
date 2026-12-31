// The HTTP ledger and Apple simulator performance checks use identical
// invented collections. Keep all additions within this disposable store.
import {randomUUID as id} from 'node:crypto';
import {note,type Account} from '../../lib/carry/contract.ts';
import {Database} from '../../lib/carry/database.ts';
import {emptyOrganization} from '../../lib/carry/projects.ts';
import {saveOriginal} from '../../lib/carry/source-store.ts';
import {inspectFile} from '../../lib/carry/inspect.ts';

export async function seedLargeWorkspace(store:string,account:Account) {
  const file=await inspectFile('Observation.txt',Buffer.from('Temperature 18 C'));
  const large=await inspectFile('Readings.txt',Buffer.from('Observe the west bank.\n'.repeat(20000)));
  const {owner,device}=account,now=Date.now();
  const db=new Database(store);
  try {db.atomic(()=>{
    const sequence=db.bump(owner);
    for(let p=0;p<10;p++){
      const space=id(),project=emptyOrganization();
      db.run('INSERT INTO spaces VALUES(?,?,?,?)',owner,space,'Field course '+p,sequence);
      for(let n=0;n<100;n++){
        const key=id(),block=id(),revisions=p===0&&n===0?100:1;
        db.run('INSERT INTO notes(owner,id,space,revision,sequence) VALUES(?,?,?,?,?)',owner,key,space,revisions,sequence);
        for(let revision=1;revision<=revisions;revision++){
          const data=note.parse({id:key,space,title:'Ọ̀sán observation '+n,revision,device,updatedBy:'iPad',updatedAt:now,
            blocks:[{id:block,kind:'text',text:('River '+revision+' · 水 · نهر ').padEnd(2000,'x')}]});
          db.run('INSERT INTO versions VALUES(?,?,?,?)',owner,key,revision,JSON.stringify(data));
        }
        for(let j=0;j<10;j++)project.tasks.push({id:id(),note:key,title:'Read '+n+' section '+j,done:j%3===0,due:'2027-02-'+String(1+n%28).padStart(2,'0')});
        if(n<10)saveOriginal(db,{owner,space,file:id()},p===0&&n===0?large:file,sequence,now);
      }
      db.run('INSERT INTO project_settings VALUES(?,?,?,?,?,?)',owner,space,p,'active',now,JSON.stringify(project));
    }
  })} finally {db.close()}
}
