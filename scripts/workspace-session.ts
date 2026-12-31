// Execute on the account Sprite. No API surface, bearer token, or access
// to the cloud control plane. A grant never enables the owner's preference.
import {isAbsolute} from 'node:path';
import {lstatSync} from 'node:fs';
import {Database} from '../lib/carry/database.ts';
import {workspaceGrant} from '../lib/carry/workspace-sprite.ts';
import {allowWorkspacePreparations,allowPreparations,authority} from '../lib/carry/preparation-store.ts';
import {dispatchWorkspaceSession} from '../lib/carry/preparation-run.ts';

async function main() {
  const [action]=process.argv.slice(2);
  const owner=process.env.CARRY_WORKER_OWNER,dbPath=process.env.CARRY_ACCOUNTS_DB;
  if(!owner||!workspaceGrant(owner)||!dbPath||!isAbsolute(dbPath)||!dbPath.endsWith('.sqlite')||
      dbPath===process.env.CARRY_DB||!lstatSync(dbPath).isFile()||process.argv.length!==3)throw Error();
  const db=new Database(dbPath);
  try {
    if(action==='--grant') {
      allowWorkspacePreparations(db,owner);
      console.log('Authorized workspace. Scheduling is controlled in Carry.');
    }else if(action==='--withdraw') {
      if(authority(db,owner)?.mode!=='workspace')throw Error();
      allowPreparations(db,owner);
      console.log('Workspace preparation disabled.');
    }else if(action==='--dispatch') {
      console.log('Workspace preparation · '+await dispatchWorkspaceSession(db,owner));
    }else throw Error();
  } finally {db.close()}
}
main().catch(()=>{
  console.error('Check the configured workspace and Sprite grant. No result confirmed.');
  process.exitCode=1;
});
