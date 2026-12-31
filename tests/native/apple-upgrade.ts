// Upgrade the existing simulator-only Carry Test in place. Neither build
// may point to an external service or change the development app.
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {existsSync,readFileSync,readdirSync,writeFileSync,unlinkSync} from 'node:fs';
import {join,resolve} from 'node:path';
import {firstText,type Note,type Reply,type Write} from '../../lib/carry/contract.ts';
import {Database} from '../../lib/carry/database.ts';
import {checkApp,container,freshStore,isolatedRun,sim,store,testID,type AppleTarget} from './apple-simulators.ts';
import {Devices} from './devices.ts';
import {RecoveryRelay,origin} from './relay.ts';

process.umask(0o077);
const previous=resolve(process.env.CARRY_PREVIOUS_XCTESTRUN||''),current=resolve(process.env.CARRY_RECOVERY_XCTESTRUN||'');
const from=isolatedRun(previous),to=isolatedRun(current);
assert(to>from,'Supply a newer simulator build using the same Carry Test identity.');
const resume=process.argv[2];
const older=new Devices(previous,resume),newer=new Devices(current,older.run);
await older.check();
await newer.check();
const devices={iPhone:process.env.CARRY_RECOVERY_PHONE!,iPad:process.env.CARRY_RECOVERY_PAD!};
const statePath=join(older.directory,'upgrade.json');
const relay=new RecoveryRelay(older.directory);
const first='The first reading was clear.',second=first+' A heron arrived.';
type Proof={operation:string;device:string;note:string;one?:string;two?:string};
type State={stage:number;devices:typeof devices;from:number;to:number;user:typeof older.user;phone?:Proof;pad?:Proof};
const state:State=resume?JSON.parse(readFileSync(statePath,'utf8')):{stage:0,devices,from,to,user:older.user};
assert.deepEqual(state.devices,devices);
assert(state.from===from&&state.to===to&&Number.isInteger(state.stage)&&state.stage>=0&&state.stage<=9);
older.user=newer.user=state.user;
const advance=()=>writeFileSync(statePath,JSON.stringify({...state,stage:++state.stage}),{mode:0o600});
const digest=(bytes:Buffer|string)=>createHash('sha256').update(bytes).digest('hex');
function version(label:AppleTarget) {
  return checkApp(sim('get_app_container',devices[label],testID,'app'),'isolated');
}
function manifest(id:string) {
  const root=container(id,testID);
  assert(root);
  const files=new Map<string,string>();
  function add(folder:string) {
    if(!existsSync(join(root!,folder)))return;
    for(const entry of readdirSync(join(root!,folder),{withFileTypes:true})) {
      const name=join(folder,entry.name);
      assert(!entry.isSymbolicLink());
      if(entry.isDirectory())add(name);
      else if(entry.isFile())files.set(name,digest(readFileSync(join(root!,name))));
    }
  }
  add('Documents');add('Library/Application Support');
  assert(files.size>0);
  return files;
}
function upgrade(label:AppleTarget) {
  const id=devices[label];
  assert.equal(version(label),from);
  const before=manifest(id);
  sim('install',id,resolve(current,'..','Debug-iphonesimulator','Carry.app'));
  assert.equal(version(label),to);
  assert.deepEqual(manifest(id),before);
  console.log(label,'upgraded',from,'to',to,'with all',before.size,'stored files intact');
}
function queue(label:AppleTarget):Proof {
  const root=store(devices[label],older.run);
  assert(root);
  assert.equal(JSON.parse(readFileSync(join(root,'entry.json'),'utf8')),'account');
  const file=readdirSync(root).filter(f=>/^[0-9a-f]{64}\.json$/.test(f));
  assert.equal(file.length,1);
  const book=JSON.parse(readFileSync(join(root,file[0]),'utf8'));
  const draft=book.drafts.find((edit:{pending?:Write})=>edit.pending);
  assert(draft&&draft.pending.owner===book.account.owner&&draft.pending.note===book.selected);
  const pending:Write=draft.pending;
  assert(draft.queuedBy===book.account.device&&draft.write.operation===pending.operation);
  assert.equal(pending.text,second);
  assert.equal(pending.base,label==='iPhone'?1:2);
  const result={operation:pending.operation,device:draft.queuedBy,note:pending.note};
  if(label==='iPhone')return result;
  const one=pending.pages?.[0],two=draft.write.pages?.[0];
  assert(one?.drawing&&two?.drawing&&one.id===two.id&&one.drawing!==two.drawing);
  return {...result,one:digest(one.drawing),two:digest(two.drawing)};
}
function verify(revision:number) {
  const db=new Database(join(older.directory,'accounts.sqlite'));
  try {
    const rows=db.all<{content:string}>('SELECT content FROM versions ORDER BY revision').map(r=>JSON.parse(r.content) as Note);
    assert.equal(rows.length,revision);
    assert.equal(db.all('SELECT id FROM reviews').length,0);
    const receipts=db.all<{receipt:string}>('SELECT receipt FROM operations').map(r=>JSON.parse(r.receipt))
      .filter(r=>r.action==='save');
    assert.equal(receipts.length,revision);
    for(const [i,row] of rows.entries()){
      assert.equal(row.id,rows[0].id);
      assert.equal(row.revision,i+1);
      assert.equal(firstText(row),i===0?first:second);
      const op=receipts.find(item=>item.revision===row.revision);
      assert(op&&op.device===row.device);
      if(i===0)continue;
      const proof=i===1?state.phone:state.pad;
      assert(proof&&proof.device===row.device&&proof.note===row.id);
      if(i!==3)assert.equal(op.operation,proof.operation);
      if(i>=2){
        const page=row.pages?.[0];
        assert(row.pages?.length===1&&page?.preview&&page.id===rows[2].pages?.[0].id);
        assert.equal(digest(page.drawing),i===2?proof.one:proof.two);
      }
    }
  }finally{db.close()}
}
async function post(body:object,token?:string) {
  const response=await fetch(origin+'/api/carry',{method:'POST',redirect:'error',body:JSON.stringify(body),
    headers:{'x-carry-client':'native','x-carry':'v1','content-type':'application/json',...(token&&{authorization:'Bearer '+token})}});
  assert.equal(response.status,200);
  return await response.json() as Reply;
}

console.log('Isolated upgrade',older.run);
let closed=false;
try {
  if(!resume)for(const label of ['iPhone','iPad'] as const) {
    freshStore(devices[label],older.run);
    if(container(devices[label],testID))assert(version(label)<=from,'Refusing to downgrade a newer app.');
  }
  await relay.startServiceOnly();
  if(state.stage===0){
    const registered=await post({action:'register',label:'iPhone',...older.user});
    assert(registered.data?.identity==='development'&&registered.token);
    await post({action:'signOut',everywhere:false},registered.token);
    advance();
  }
  if(state.stage===1){
    await older.apple('iPhone','testCreateOnPhone');
    assert.equal(version('iPhone'),from);
    verify(1);advance();
  }
  if(state.stage===2||state.stage===3){
    await relay.close();
    if(state.stage===2){
      await older.apple('iPhone','testOfflinePhone');
      state.phone=queue('iPhone');
      verify(1);
      upgrade('iPhone');advance();
    }
    await newer.apple('iPhone','testPendingTextAfterUpgrade');
    assert.deepEqual(queue('iPhone'),state.phone);
    verify(1);advance();
    await relay.startServiceOnly();
  }
  if(state.stage===4){
    await newer.apple('iPhone','testRecoveredPhone');
    verify(2);advance();
  }
  if(state.stage===5){
    relay.faults.set('iPad','drop');
    await older.apple('iPad','testQueueInk');
    assert.equal(relay.faults.get('iPad'),'offline');
    const dropped=relay.saves.find(s=>s.fault==='drop'&&s.receipt?.revision===3);
    state.pad=queue('iPad');
    assert.equal(dropped?.write.operation,state.pad.operation);
    verify(3);
    upgrade('iPad');advance();
  }
  if(state.stage===6){
    await relay.close();
    await newer.apple('iPad','testRelaunchWaitingForInk');
    assert.deepEqual(queue('iPad'),state.pad);
    verify(3);advance();
    relay.faults.delete('iPad');
    await relay.startServiceOnly();
  }
  if(state.stage===7){
    await newer.apple('iPad','testSaveRemainingInk');
    verify(4);advance();
  }
  if(state.stage===8){
    await newer.apple('iPad','testInkIsEditableAfterUpgrade');
    verify(4);advance();
  }
  if(state.stage===9){
    verify(4);
    assert.equal(version('iPad'),to);
    assert.equal(version('iPhone'),to);
    const account=await post({action:'signIn',label:'iPhone',...older.user});
    assert(account.token&&account.data?.identity==='development');
    await post({action:'signOut',everywhere:true},account.token);
    await relay.close();closed=true;
    assert.equal(relay.watching,0);
    assert.deepEqual(relay.errors,[]);
    unlinkSync(statePath);
    console.log('Two in-place upgrades, one queued text save, one lost ink receipt, two editable strokes and four unique accepted revisions. Test sessions revoked.');
  }
} finally {if(!closed)await relay.close()}
